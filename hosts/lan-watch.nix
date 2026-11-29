###############################################################################
# LAN watch — alert when the local network this laptop is on gets tampered with.
#
# Trust on first use, per NetworkManager connection (so the Starlink Wi-Fi, a
# hotel and home each get their own baseline). The first time a network is
# seen, its state is recorded; afterwards every check compares against it:
#
#   CRITICAL  gateway MAC changed / several MACs answer for the gateway IP
#             (ARP spoofing, someone in the middle)
#   CRITICAL  DHCP server identity changed (rogue DHCP)
#   CRITICAL  a new IPv6 router is advertising itself (rogue RA)
#   WARNING   DNS servers handed out by DHCP changed (DNS hijack)
#   INFO      a device never seen before answered the ARP sweep
#
# Alerts go to the desktop (notify-send) and the journal
# (`journalctl -t lan-watch`). Each distinct alert fires once; it fires again
# only after it has cleared and come back.
#
# Runs every 2 minutes and on every new uplink (NM dispatcher). The ARP sweep
# is link-layer, so it still works with vpn-killswitch.nix active: iptables
# never sees ARP, and nothing here sends IP traffic onto the LAN.
#
# Limits, deliberately not hidden:
#   - TOFU: if the network is already compromised the first time you join,
#     that compromised state becomes the baseline. Check `lan-watch status`
#     on first join (Starlink's router answers as vendor "TIBRO Corp.").
#   - Phones with private/random MACs show up as "new device" again whenever
#     they rotate their address.
#   - It sees the LAN, not the Starlink dish or the router's firmware.
#
# Commands (self-elevate with sudo):
#   lan-watch status          baselines, known devices, active alerts
#   lan-watch accept          re-baseline the current network after a
#                             legitimate change (e.g. replaced router)
#   lan-watch forget <uuid>   drop a network's baseline entirely
###############################################################################
{
  lib,
  pkgs,
  username,
  ...
}:
let
  lanWatch = pkgs.writeShellApplication {
    name = "lan-watch";
    runtimeInputs = with pkgs; [
      arp-scan
      coreutils
      diffutils # cmp
      gawk
      gnugrep
      gnused
      iproute2
      libnotify
      networkmanager
      util-linux # logger, runuser
    ];
    text = ''
      state_root=''${LAN_WATCH_STATE:-/var/lib/lan-watch}
      user=${username}

      if [ "$(id -u)" != 0 ]; then
        exec sudo "$0" "$@"
      fi
      umask 077
      mkdir -p "$state_root"

      # notify <low|normal|critical> <title> <body>
      notify() {
        local prio=notice uid bus
        [ "$1" = critical ] && prio=crit
        logger -t lan-watch -p "auth.$prio" -- "$2: $3"
        uid=$(id -u "$user" 2>/dev/null) || return 0
        bus=/run/user/$uid/bus
        [ -S "$bus" ] || return 0
        runuser -u "$user" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" \
          notify-send --app-name "LAN watch" --urgency "$1" \
          --icon network-error -- "$2" "$3" || true
      }

      # Physical uplinks NetworkManager has up: "device<TAB>connection-name".
      uplinks() {
        nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device |
          awk -F: '($2 == "wifi" || $2 == "ethernet") && $3 == "connected" {
            print $1 "\t" $4 }'
      }

      # nmcli -g joins multi-values with " | "; one value per line, sorted.
      nm_list() {
        nmcli -g "$1" device show "$2" | tr '|' '\n' |
          sed 's/^ *//; s/ *$//; s/\\:/:/g' | grep -v '^$' | sort -u || true
      }

      # Record everything about the network on <dev> into <dir>.
      snapshot() {
        local dev=$1 dir=$2 gw
        mkdir -p "$dir"
        gw=$(nm_list IP4.GATEWAY "$dev" | head -n1)
        printf '%s\n' "$gw" >"$dir/gateway_ip"

        nmcli -g DHCP4 device show "$dev" | tr '|' '\n' |
          sed -n 's/^.*dhcp_server_identifier = *//p' | sed 's/ *$//' \
          >"$dir/dhcp"
        nm_list IP4.DNS "$dev" >"$dir/dns"

        ip -6 route show default dev "$dev" |
          { grep -o 'via [^ ]*' || true; } | awk '{ print $2 }' | sort -u >"$dir/routers6"

        # ip<TAB>mac<TAB>vendor; duplicates kept on purpose (spoof detection).
        arp-scan --interface="$dev" --localnet --plain --retry=2 \
          --format="\''${ip}\t\''${mac}\t\''${vendor}" 2>/dev/null |
          sort -u >"$dir/scan" || true

        if [ -n "$gw" ]; then
          {
            awk -F'\t' -v g="$gw" '$1 == g { print $2 }' "$dir/scan"
            # What this laptop will actually send to — a poisoned cache matters
            # even if the real router also answered the sweep.
            ip neigh show "$gw" dev "$dev" |
              awk '{ for (i = 1; i < NF; i++) if ($i == "lladdr") print $(i + 1) }'
          } | tr 'A-F' 'a-f' | sort -u >"$dir/gateway_mac"
        else
          : >"$dir/gateway_mac"
        fi
      }

      check_dev() {
        local dev=$1 name=$2 uuid net cur base
        uuid=$(nmcli -g GENERAL.CON-UUID device show "$dev")
        [ -n "$uuid" ] || return 0
        net=$state_root/$uuid
        cur=$net/current
        base=$net/baseline
        snapshot "$dev" "$cur"
        printf '%s\n' "$name" >"$net/name"

        if [ ! -d "$base" ]; then
          cp -r "$cur" "$base"
          awk -F'\t' '{ print $2 "\t" $1 "\t" $3 }' "$cur/scan" | sort -u -k1,1 \
            >"$net/known"
          notify low "Trusting network \"$name\"" \
            "Baseline: gateway $(cat "$cur/gateway_ip") at $(paste -sd, "$cur/gateway_mac"), $(wc -l <"$cur/scan") device(s). Verify with: lan-watch status"
          : >"$net/alerts"
          return 0
        fi

        local alerts=$net/alerts.new
        : >"$alerts"
        # alert <urgency> <key> <title> <body>
        alert() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$alerts"; }

        local gw macs
        gw=$(cat "$cur/gateway_ip")
        macs=$(paste -sd, "$cur/gateway_mac")
        if [ "$(wc -l <"$cur/gateway_mac")" -gt 1 ]; then
          alert critical "gwdup:$macs" "Possible ARP spoofing on \"$name\"" \
            "Several MACs claim the gateway $gw: $macs"
        fi
        if [ -s "$cur/gateway_mac" ] && [ -s "$base/gateway_mac" ] &&
          grep -vqxFf "$base/gateway_mac" "$cur/gateway_mac"; then
          alert critical "gwmac:$macs" "Gateway MAC changed on \"$name\"" \
            "$gw is now $macs, baseline $(paste -sd, "$base/gateway_mac"). Man-in-the-middle, or a replaced router (then: lan-watch accept)."
        fi
        if [ "$gw" != "$(cat "$base/gateway_ip")" ]; then
          alert critical "gwip:$gw" "Gateway changed on \"$name\"" \
            "Now $gw, baseline $(cat "$base/gateway_ip")"
        fi
        if [ -s "$cur/dhcp" ] && ! cmp -s "$cur/dhcp" "$base/dhcp"; then
          alert critical "dhcp:$(cat "$cur/dhcp")" "DHCP server changed on \"$name\"" \
            "Lease from $(cat "$cur/dhcp"), baseline $(cat "$base/dhcp"). Possible rogue DHCP."
        fi
        if [ -s "$cur/dns" ] && ! cmp -s "$cur/dns" "$base/dns"; then
          alert normal "dns:$(paste -sd, "$cur/dns")" "DNS servers changed on \"$name\"" \
            "Now $(paste -sd, "$cur/dns"), baseline $(paste -sd, "$base/dns")"
        fi
        local r
        while read -r r; do
          [ -n "$r" ] || continue
          grep -qxF "$r" "$base/routers6" ||
            alert critical "ra:$r" "New IPv6 router on \"$name\"" \
              "$r is advertising a default route. Possible rogue router advertisement."
        done <"$cur/routers6"

        # New devices: inform once, then remember them.
        local ip mac vendor new=""
        while IFS=$'\t' read -r ip mac vendor; do
          [ -n "$mac" ] || continue
          if ! awk -F'\t' -v m="$mac" '$1 == m { f = 1 } END { exit !f }' "$net/known"; then
            printf '%s\t%s\t%s\n' "$mac" "$ip" "$vendor" >>"$net/known"
            new+="$ip  $mac  $vendor"$'\n'
          fi
        done <"$cur/scan"
        if [ -n "$new" ]; then
          notify normal "New device on \"$name\"" "''${new%$'\n'}"
        fi

        # Notify only alerts that were not already active last run.
        local urg key title body
        while IFS=$'\t' read -r urg key title body; do
          grep -qF -- $'\t'"$key"$'\t' "$net/alerts" 2>/dev/null ||
            notify "$urg" "$title" "$body"
        done <"$alerts"
        mv "$alerts" "$net/alerts"
      }

      cmd=''${1:-check}
      case "$cmd" in
        check)
          uplinks | while IFS=$'\t' read -r dev name; do
            check_dev "$dev" "$name" || logger -t lan-watch "check failed on $dev"
          done
          ;;
        status)
          for net in "$state_root"/*/; do
            [ -d "$net/baseline" ] || continue
            echo "== $(cat "$net/name" 2>/dev/null) ($(basename "$net"))"
            echo "  gateway   $(cat "$net/baseline/gateway_ip") $(paste -sd, "$net/baseline/gateway_mac")"
            echo "  dhcp      $(cat "$net/baseline/dhcp")"
            echo "  dns       $(paste -sd, "$net/baseline/dns")"
            echo "  ipv6 rtr  $(paste -sd, "$net/baseline/routers6")"
            echo "  known devices:"
            sed 's/^/    /' "$net/known"
            if [ -s "$net/alerts" ]; then
              echo "  ACTIVE ALERTS:"
              cut -f3,4 "$net/alerts" | sed 's/\t/: /; s/^/    /'
            fi
          done
          ;;
        accept)
          uplinks | while IFS=$'\t' read -r dev name; do
            uuid=$(nmcli -g GENERAL.CON-UUID device show "$dev")
            rm -rf "''${state_root:?}/$uuid/baseline"
            echo "Re-baselining \"$name\""
            check_dev "$dev" "$name"
          done
          ;;
        forget)
          [ -n "''${2:-}" ] || { echo "usage: lan-watch forget <uuid>" >&2; exit 2; }
          rm -rf "''${state_root:?}/$2"
          ;;
        *)
          echo "usage: lan-watch [check|status|accept|forget <uuid>]" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  environment.systemPackages = [ lanWatch ];

  systemd.services.lan-watch = {
    description = "Detect tampering on the local network";
    after = [ "NetworkManager.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe lanWatch} check";
      StateDirectory = "lan-watch";
      ProtectSystem = "strict";
      PrivateTmp = true;
    };
  };

  systemd.timers.lan-watch = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "2min";
    };
  };

  # Check right away on every new uplink, not just at the next timer tick.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeShellScript "lan-watch-trigger" ''
        case "$1" in lo|tun*|docker*|br-*|veth*|tbnet*) exit 0 ;; esac
        case "$2" in
          up|dhcp4-change)
            ${pkgs.systemd}/bin/systemctl start --no-block lan-watch.service
            ;;
        esac
      '';
    }
  ];
}
