# CLAUDE.md

Guidance for working in this repo. Read this before editing.

## What this is

A standalone, **fully declarative** NixOS + Home Manager config for a Hyprland
desktop (Quickshell styled from eight Omarchy themes)
plus a headless home server. Two hosts:
`thinkpad-x1-carbon-g12` (Gen 12, 21KC —
Intel Core Ultra 5 125U / Meteor Lake, btrfs root), desktop; and
`homeserver` (Gigabyte H81M-HD2, i5-4460 Haswell, RTX 3070) — headless, runs the
Docker Compose media stack (Traefik, Jellyfin, *arr, qBittorrent+PIA VPN,
SABnzbd, Homepage) unchanged on NixOS-provided Docker + NVIDIA container
toolkit. Every host imports `hosts/common.nix`; graphical hosts also import
`hosts/desktop.nix` and get `home/home.nix`, headless hosts get the minimal
`home/server.nix` (chosen by the `desktop` flag per host in `flake.nix`).
Migrated from an Arch/Hyprland dotfiles repo and rewritten as pure Nix.
See `README.md` for install steps and the full module map.

## Hard rule — verify library/option specifics before stating them

Before asserting any **Nix / nixpkgs / Home Manager / Hyprland / Waybar** specifics
(package attribute names, option paths, module schemas, defaults, renames), look
them up — don't rely on memory:
- Home Manager options → Context7 (`/nix-community/home-manager`) or
  <https://home-manager-options.extranix.com>.
- nixpkgs packages → `nix search nixpkgs <name>` or <https://search.nixos.org>.
- Flake inputs (zen-browser, hyprland, …) → the input's own `flake.nix` outputs.

This config was first authored **without a Nix evaluator**, so attribute names may
have drifted. Always `nix flake check` after changes (see below). The README's
"Verify on first build" list is the known-suspect set.

## Layout & conventions

```
flake.nix                         # inputs + per-user vars + `hosts` set ({ desktop = bool; }) → nixosConfigurations (mapAttrs)
hosts/common.nix                  # role-agnostic NixOS system options (imported by every host)
hosts/desktop.nix                 # desktop-only system options — Hyprland, greetd, PipeWire, fonts, laptop peripherals (graphical hosts only)
hosts/<hostname>/configuration.nix         # imports ../common.nix (+ ../desktop.nix if graphical) + disko.nix + hardware + host-specific overrides
hosts/<hostname>/disko.nix                 # declarative disk layout (disko) — partitioning AND fileSystems.* come from here
hosts/<hostname>/hardware-configuration.nix # detected hardware ONLY (no filesystems) — regenerated at install with --no-filesystems, never hand-edit to "fix"
home/*.nix                        # Home Manager modules (home.nix = desktop profile; server.nix = minimal headless profile — both import shell.nix)
home/starship.toml                # imported via lib.importTOML
home/files/                       # opaque blobs (QML, CSS, scripts, icons, backgrounds, kanata)
```

**Identity is parameterized.** `username` and `fullName` are defined once in the
`let` block of `flake.nix`; hosts are a `hosts` list there, and `mkHost` builds one
`nixosConfigurations.<name>` per entry via `lib.genAttrs`, threading `hostname`
(the list entry) down via `specialArgs` / `extraSpecialArgs`. Nothing else
hard-codes the user, `/home/<user>`, or the machine name — `home.homeDirectory` is
`"/home/${username}"`, the NixOS account is `users.users.${username}`,
`networking.hostName = hostname` (in `common.nix`), and the flake reads
`./hosts/${hostname}/`. To add a machine: add its name to `hosts`, create a
matching `hosts/<name>/` dir (copy an existing one), and regenerate its
`hardware-configuration.nix` on the box. To re-home entirely: change `username` /
`fullName` and rename the host entries + dirs. Do not reintroduce a literal
`maxime` / `/home/maxime` / host name anywhere else — derive from the args
(`username` is passed to `home/home.nix`, `common.nix`, and each
`configuration.nix`; runtime paths use `~` or `config.home.homeDirectory`).

**Shared vs. desktop vs. host-specific system config.** Anything host- AND
role-agnostic goes in `hosts/common.nix` (boot, zram, nix settings, network,
firewall, user, SSH, Docker, earlyoom). Anything that only makes sense with a
graphical session goes in `hosts/desktop.nix` (Hyprland + its cachix, greetd,
PipeWire, fcitx5, fonts, bluetooth, fprintd, udisks2/flatpak, uinput/kanata) —
the server must never import it. Genuinely per-machine bits go per host: **disk layout and
filesystems in `disko.nix`** (the disko module derives `fileSystems.*` from it —
never define `fileSystems` in `hardware-configuration.nix`, that's a conflicting
definition), kernel modules/microcode in `hardware-configuration.nix`
(regenerated with `--no-filesystems`), and everything that must survive a
`nixos-generate-config` regen in `configuration.nix` (e.g. the Gen 12's
`hardware.graphics.extraPackages` = `intel-media-driver` + `vpl-gpu-rt` and
`LIBVA_DRIVER_NAME = "iHD"`). Installs go through disko + nixos-anywhere — see
README "Install".

**This closure is too big to build in a live ISO's RAM store.** Both
`nixos-anywhere` (run from a second NixOS USB) and `disko-install` stage the
build in the installer's tmpfs `/nix/.rw-store` (~half RAM) *before* writing to
the target disk, and die with `No space left on device`. Use `--build-on-remote`,
or the two-step `disko --mode destroy,format,mount` + `nixos-install --root /mnt`
(the latter passes `--store /mnt`, so it downloads onto the disk). The Gen 12 was
installed with the two-step route; README "Install from the target itself" has
it, plus the signature scrub needed when reinstalling over LVM.

**Two-tier rule for configs:**
1. **Structured config → native Nix attribute sets.** Desktop settings,
   hypridle/hyprpaper, kitty, starship and Quickshell settings all live as
   `settings = { … }` / list-of-attrs in the `.nix` files. New config of this
   kind goes here, not into a raw file. **Hyprland is the exception** — see
   below.
2. **Opaque blobs → `home/files/`,** referenced from Nix via
   `builtins.readFile` / `.source` / `lib.importTOML`. QML, CSS,
   kanata `.kbd`, shell scripts, and images have no meaningful attribute-set
   form — keep them as real files (still pure: they're inside the flake).

**Do not** reintroduce live-symlinked dotfiles or reach outside the repo root —
flakes only see git-tracked files inside the flake root.

## Gotchas specific to this repo

- **Hyprland config is Lua, in `home/files/hypr/`, not `settings`.**
  `configType = "lua"` (Home Manager's default from `stateVersion` 26.05) writes
  `~/.config/hypr/hyprland.lua`. `hyprland.lua` is appended via `extraConfig`;
  `keybindings.lua` goes in via `extraLuaFiles`, which is what emits the
  `package.path` setup and the `require("keybindings")` call — so `hyprland.lua`
  must **not** require it itself. `settings` is deliberately empty: under the Lua
  backend every attribute becomes an `hl.<name>(...)` call and would duplicate
  the Lua. Edit the `.lua` files, not `settings`. Syntax-check with
  `luac -p home/files/hypr/*.lua` before rebuilding — a parse error drops
  Hyprland into a bind-less emergency session.
  - Under the Lua backend, hyprlang `$variables` are invalid — `"$mainMod" =
    "SUPER"` renders as `hl.$mainMod("SUPER")` and Lua rejects it. Use Lua
    `local`s (as `keybindings.lua` does) or `settings.<name>._var`.
  - Shell action commands are generated in `shell_commands.lua` from Nix with
    absolute executable paths; import that table instead of embedding store paths.
- **Script shebangs must be `#!/usr/bin/env bash`.** NixOS has no `/bin/bash`
  and no `/bin/env` — `/bin` contains only `sh`, `/usr/bin` only `env`. A script
  in `home/files/**` with an Arch-style `#!/bin/bash` deploys fine and then dies
  at runtime with `bad interpreter`, which surfaces as a keybind
  that silently does nothing. Check with
  `grep -rn '^#!' home/files --include='*.sh' | grep -v '#!/usr/bin/env'`
  after copying anything in from the Arch dotfiles.
- **Scripts must create their own output dirs.** `$HOME` is not pre-populated on
  a fresh install (no `~/Pictures/Screenshots`, etc.), and the tools these
  scripts wrap generally do not `mkdir -p` for you.
- **Runtime desktop themes.** `home/theme-data.nix` preserves the captured
  Tokyo Night palette and maps Omarchy's Catppuccin Latte, Flexoki Light, White,
  Osaka Jade, Catppuccin Mocha, Gruvbox and Nord palettes.
  `home/theme.nix` builds immutable app assets and a shared catalog; `desktop-theme`
  selects one through XDG state, with Home Manager activation reconciling
  the selection after rebuilds. The default Starship config links to the
  selected asset so existing shells follow switches. Kitty's automatic color
  files link to a fresh snapshot in XDG state: its mtime cache cannot detect
  switches between immutable Nix assets with identical timestamps.
  Quickshell follows that state; the desktop
  flag keeps the headless server's original Jade palette. Preserve asset
  provenance and licenses in `home/files/omarchy/`. Neovim is owned by a
  separate repository and remains untouched.
- **Capture helpers are packaged.** `home/capture-tools.nix` supplies explicit
  runtime dependencies and is shared by Quickshell and generated Hyprland
  commands. Use the mode arguments, not the retired hyprshot flags. Captures
  copy image/png; their stdout contains the saved path. Runtime selection/PID
  files and locks are private to this helper, and temporary Lua bindings must
  be removed by handle after the last selection layer closes.
- **Quickshell owns the desktop shell.** `home/quickshell.nix` generates the
  immutable settings/QML bundle. Runtime state goes under XDG state/runtime
  directories. Never write into the bundle. Keep shared services in singletons
  with directory imports and qmldir entries; do not use `root:/` imports.
- **Desktop daemons are systemd user services.** Quickshell, hypridle, hyprpaper,
  and hyprsunset follow `graphical-session.target`; kanata follows `default.target`.
  Only clipboard capture is started in the compositor hook. Do not duplicate
  notification, polkit or tray ownership in a preview instance.
- **Locking is security-sensitive.** PAM success is the only unlock path. Never
  add an unlock IPC method or test credentials to the production bundle. Use the
  isolated VM test; never lock the developer's desktop for automated tests.
- **Validation:** `nix flake check` runs QML, Lua, pure-logic and integration
  checks. QML metadata exceptions are narrowly listed in `tests/quickshell-lint.py`
  for upstream 0.3.1 defects; do not disable import/property checks globally.
  `nix build .#quickshell-vm-test` tests authentication in an isolated NixOS VM.
- **Alt-Tab belongs to Quickshell.** `keybindings.lua` calls the `switcher`
  IPC target in `panels/WindowSwitcher.qml`. Its recent-window snapshot reads
  `hyprctl -j clients` and keeps focus-history order stable while open. Workspace
  names are labels, never numeric parser requirements. Keep the compositor's
  Alt release binding: it accepts quick taps before the popup gets focus.
  Hyprshell and its compatibility patch are removed.
- **Keep the Super + / cheat sheet current.** When you add, change, or remove
  a keybinding or shell alias — Hyprland (`keybindings.lua`), shell aliases
  (`shell.nix`), Herdr (`herdr.nix`), tmux (`tmux.nix`), or any other tool —
  update `home/files/quickshell/assets/aliases.txt` in the same change.
  Format: `## Section` starts a group; each entry is
  `<shortcut or command>   # <description>`. The parser splits on the first
  whitespace-surrounded ` # `, so never put ` # ` inside the shortcut itself.
- **Nix string interpolation:** in `''…''` and `"…"` strings only `${` triggers
  interpolation. Hyprlock/Waybar command strings contain `$(…)`, `$3`, `%`, `{…}`
  — all literal. If you ever need a literal `${`, escape it as `''${`.
- **Hyphenated keys are valid unquoted Nix attrs** (`on-click`, `format-wifi`);
  only keys with `/`, digits-first, or empty string need quotes (`"custom/cpu"`,
  `"1"`, `""`).

## Build / test / commit

```sh
nix flake check                                   # always run after edits (checks both hosts)
sudo nixos-rebuild switch --flake .#thinkpad-x1-carbon-g12   # apply on the machine
nix build .#nixosConfigurations.thinkpad-x1-carbon-g12.config.system.build.vm  # optional VM test
nixfmt **/*.nix                                   # formatting (RFC-style, 2-space; flake has no `formatter` output)
```

- Keep `system.stateVersion` / `home.stateVersion` in sync and **never bump them
  after install** to "get newer behavior".
- Match the existing formatting (2-space indent, trailing semicolons, one attr
  per line in long sets).
- Commit only git-tracked, evaluated changes; don't commit `result*` symlinks.
