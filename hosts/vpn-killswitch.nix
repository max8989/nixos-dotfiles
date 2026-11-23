###############################################################################
# VPN kill switch — every packet this laptop sends leaves through the
# `<username>-server` OpenVPN tunnel, or not at all.
#
# Threat model: the physical network (Wi-Fi, hotel/conference Ethernet, a
# compromised LAN) is hostile. So, on any interface that is not the tunnel:
#
#   OUT   only the OpenVPN handshake/data (UDP 1194) and DHCP may leave.
#         No DNS, no LAN, no IPv6, no captive-portal probes. Everything
#         else is REJECTed so apps fail fast instead of hanging.
#   IN    nothing new is accepted — not even the ports common.nix opens
#         (SSH, HTTP/S, LocalSend, mDNS) or per-host ones like 8788. Only
#         replies to the two flows above, and DHCP, get in.
#   FWD   containers (docker) and hotspot guests can only be forwarded out
#         through tun+. Done in `mangle`, which Docker never rewrites, so
#         Docker's own FORWARD rules cannot route around it.
#
# Because the rules key on the *output interface*, not on routes, nothing that
# changes the routing table (a rogue DHCP/RA, a crashed NM, the VPN dropping
# mid-session, a process pushing its own routes) can make traffic leak: with
# tun0 gone the packets simply have nowhere allowed to go. Fail closed.
#
# Still allowed, deliberately:
#   - lo, tun+, docker0/br-* (host <-> container traffic stays on the box)
#   - the VPN hotspot subnets (vpn-hotspot.nix) — those are links this
#     laptop *serves*; their traffic is itself forced onto tun0.
#
# Consequences you will notice:
#   - No internet at all until the VPN is up. The dispatcher below brings
#     it up automatically on every new uplink.
#   - Captive portals (hotel/airport Wi-Fi) cannot be completed. To get
#     through one, run `vpn-killswitch-pause`, log in, then
#     `sudo systemctl restart firewall` — that window is unprotected.
#   - Stopping the firewall does NOT lift the kill switch (fail closed).
#   - The LAN Attic cache (attic-client.nix) and SSH to/from LAN machines
#     only work if they're reachable through the tunnel.
#
# Imported by ./desktop.nix; the headless homeserver never sees it.
###############################################################################
{
  lib,
  pkgs,
  username,
  ...
}:
let
  # NetworkManager profile name of the OpenVPN connection (the same profile
  # vpn-hotspot.nix shares; tun0 is its interface).
  vpnProfile = "${username}-server";

  # OpenVPN transport. Must match `proto` / `remote <host> <port>` in the
  # profile (`nmcli -g vpn.data con show <profile>`).
  vpnProto = "udp";
  vpnPort = 1194;

  # IPv4 address(es) of the VPN server. Strongly recommended: with this empty
  # UDP/1194 is allowed to *any* host, which a hostile LAN or local malware
  # could use as an egress channel. Fill it in to pin the handshake to your
  # server only, e.g. [ "203.0.113.7" ].
  vpnServers = [ ];

  # Must stay in sync with vpn-hotspot.nix.
  guestSubnets = [
    "10.55.0.0/24"
    "10.56.0.0/24"
  ];

  # Interfaces that never touch the physical network.
  localIfaces = [
    "lo"
    "tun+"
    "docker0"
    "br-+"
  ];

  vpnRules =
    if vpnServers == [ ] then
      [ "-p ${vpnProto} --dport ${toString vpnPort}" ]
    else
      map (ip: "-d ${ip} -p ${vpnProto} --dport ${toString vpnPort}") vpnServers;

  chains = {
    out = "vpn-ks-out";
    "in" = "vpn-ks-in";
    fwd = "vpn-ks-fwd";
  };

  # Idempotent teardown: also runs at the top of start, so a reload or a
  # half-applied previous run never leaves duplicate jumps behind.
  teardown = ''
    for cmd in iptables ip6tables; do
      $cmd -w -D OUTPUT -j ${chains.out} 2>/dev/null || true
      $cmd -w -D INPUT -j ${chains."in"} 2>/dev/null || true
      $cmd -w -t mangle -D FORWARD -j ${chains.fwd} 2>/dev/null || true
      $cmd -w -F ${chains.out} 2>/dev/null || true
      $cmd -w -X ${chains.out} 2>/dev/null || true
      $cmd -w -F ${chains."in"} 2>/dev/null || true
      $cmd -w -X ${chains."in"} 2>/dev/null || true
      $cmd -w -t mangle -F ${chains.fwd} 2>/dev/null || true
      $cmd -w -t mangle -X ${chains.fwd} 2>/dev/null || true
    done
  '';

  guard = "-m comment --comment vpn-ks-guard";
  guardOn = ''
    for cmd in iptables ip6tables; do
      $cmd -w -I OUTPUT 1 ! -o lo ${guard} -j REJECT
      $cmd -w -I INPUT 1 ! -i lo ${guard} -j DROP
      $cmd -w -t mangle -I FORWARD 1 ${guard} -j DROP
    done
  '';
  guardOff = ''
    for cmd in iptables ip6tables; do
      while $cmd -w -D OUTPUT ! -o lo ${guard} -j REJECT 2>/dev/null; do :; done
      while $cmd -w -D INPUT ! -i lo ${guard} -j DROP 2>/dev/null; do :; done
      while $cmd -w -t mangle -D FORWARD ${guard} -j DROP 2>/dev/null; do :; done
    done
  '';

  forBoth =
    f:
    lib.concatMapStrings (cmd: f cmd) [
      "iptables"
      "ip6tables"
    ];
  forIfaces = f: lib.concatMapStrings f localIfaces;
in
{
  networking.firewall.extraCommands = lib.mkAfter ''
    # Block everything (except loopback) while the rules are rebuilt, so a
    # reload never opens a leak window. The script runs under `sh -e`: if
    # anything below fails, the guards stay and the box is offline rather
    # than exposed.
    ${guardOn}
    ${teardown}

    ##### Outgoing ##########################################################
    ${forBoth (cmd: ''
      ${cmd} -w -N ${chains.out}
      ${forIfaces (i: ''
        ${cmd} -w -A ${chains.out} -o ${i} -j RETURN
      '')}
    '')}
    # IPv4-only exceptions on the physical uplink.
    ${lib.concatMapStrings (r: ''
      iptables -w -A ${chains.out} ${r} -j RETURN
    '') vpnRules}
    iptables -w -A ${chains.out} -p udp --sport 68 --dport 67 -j RETURN   # DHCP client
    iptables -w -A ${chains.out} -p udp --sport 67 --dport 68 -j RETURN   # DHCP server (hotspot)
    ${lib.concatMapStrings (s: ''
      iptables -w -A ${chains.out} -d ${s} -j RETURN
    '') guestSubnets}
    iptables  -w -A ${chains.out} -j REJECT --reject-with icmp-admin-prohibited
    ip6tables -w -A ${chains.out} -j REJECT --reject-with icmp6-adm-prohibited

    ##### Incoming ##########################################################
    # RETURN hands the packet on to nixos-fw (normal port policy); DROP
    # means the physical network can't reach any listening service at all.
    ${forBoth (cmd: ''
      ${cmd} -w -N ${chains."in"}
      ${forIfaces (i: ''
        ${cmd} -w -A ${chains."in"} -i ${i} -j RETURN
      '')}
      ${cmd} -w -A ${chains."in"} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    '')}
    iptables -w -A ${chains."in"} -p udp --sport 67 --dport 68 -j RETURN   # DHCP offers to us
    iptables -w -A ${chains."in"} -p udp --sport 68 --dport 67 -j RETURN   # guest DHCP requests
    ${lib.concatMapStrings (s: ''
      iptables -w -A ${chains."in"} -s ${s} -j RETURN
    '') guestSubnets}
    iptables  -w -A ${chains."in"} -j DROP
    ip6tables -w -A ${chains."in"} -j DROP

    ##### Forwarded (docker, hotspot guests) ################################
    ${forBoth (cmd: ''
      ${cmd} -w -t mangle -N ${chains.fwd}
      ${forIfaces (i: ''
        ${cmd} -w -t mangle -A ${chains.fwd} -o ${i} -j RETURN
      '')}
    '')}
    ${lib.concatMapStrings (s: ''
      iptables -w -t mangle -A ${chains.fwd} -d ${s} -j RETURN
    '') guestSubnets}
    iptables  -w -t mangle -A ${chains.fwd} -j DROP
    ip6tables -w -t mangle -A ${chains.fwd} -j DROP

    ##### Hook in first, ahead of nixos-fw and Docker #######################
    ${forBoth (cmd: ''
      ${cmd} -w -I OUTPUT 1 -j ${chains.out}
      ${cmd} -w -I INPUT 1 -j ${chains."in"}
      ${cmd} -w -t mangle -I FORWARD 1 -j ${chains.fwd}
    '')}

    ${guardOff}
  '';

  # Deliberately NO extraStopCommands: `systemctl stop firewall`, a failed
  # reload, or a crash leaves the kill switch in place. Only the explicit
  # `vpn-killswitch-pause` below lifts it.
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "vpn-killswitch-pause" ''
      # Lift the kill switch — e.g. to log in to a captive portal.
      # Re-arm with: sudo systemctl restart firewall
      [ "$(id -u)" = 0 ] || exec sudo "$0" "$@"
      ${teardown}
      echo "VPN kill switch is OFF — traffic can now leak to the local network."
      echo "Re-enable with: sudo systemctl restart firewall"
    '')
  ];

  ##########################################################################
  ## Don't identify ourselves to the hostile network
  ##########################################################################
  # New random MAC on every connection, and no hostname in DHCP requests —
  # otherwise the LAN learns this laptop's name before the tunnel is up.
  networking.networkmanager.wifi.macAddress = "random";
  networking.networkmanager.ethernet.macAddress = "random";
  networking.networkmanager.wifi.scanRandMacAddress = true;
  networking.networkmanager.settings.connection = {
    "ipv4.dhcp-send-hostname" = false;
    "ipv6.dhcp-send-hostname" = false;
  };

  ##########################################################################
  ## Auto-connect the VPN on every uplink
  ##########################################################################
  # With the kill switch nothing works until the tunnel is up, so bring it up
  # whenever a physical connection comes up. Needs the profile's secrets to be
  # stored system-wide (or none — cert auth); agent-owned passwords can't be
  # supplied from here, and you'll have to click connect yourself.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeShellScript "vpn-autoconnect" ''
        nmcli=${pkgs.networkmanager}/bin/nmcli
        grep=${pkgs.gnugrep}/bin/grep
        case "$1" in lo|tun*|docker*|br-*|veth*|tbnet*) exit 0 ;; esac
        case "$2" in
          up|connectivity-change)
            if ! "$nmcli" -t -f NAME connection show --active | "$grep" -qxF '${vpnProfile}'; then
              "$nmcli" --wait 30 connection up id '${vpnProfile}' >/dev/null 2>&1 &
            fi
            ;;
        esac
      '';
    }
  ];
}
