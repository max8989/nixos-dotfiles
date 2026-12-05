{
  pkgs,
  self,
  system,
  username,
}:
let
  desktop = self.nixosConfigurations.thinkpad-x1-carbon-g12.config;
  home = desktop.home-manager.users.${username};
  server = self.nixosConfigurations.homeserver.config.home-manager.users.${username};
  bundle = self.packages.${system}.quickshell-config;
in
{
  desktop-launch =
    pkgs.runCommand "desktop-launch-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.bash
        ];
      }
      ''
        python3 ${./desktop-launch.py} ${../home/files/scripts/desktop-launch.sh} ${
          (import ../home/desktop-launch.nix {
            inherit pkgs;
            inherit (pkgs) lib;
          }).app2unit
        }/bin/app2unit
          touch "$out"
      '';
  recording-runtime =
    pkgs.runCommand "recording-runtime-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.bash
          pkgs.jq
          pkgs.coreutils
          pkgs.util-linux
          pkgs.sway
          pkgs.dbus
          pkgs.wf-recorder
          pkgs.pulseaudio
          pkgs.ffmpeg
        ];
      }
      ''
        python3 ${./screen-record-runtime.py} ${../home/files/scripts/screen_record.sh} "$TMPDIR/recording"
        mkdir -p "$out"
        cp "$TMPDIR/recording/"*.mp4 "$TMPDIR/recording/result.json" "$out/"
      '';
  ticktick =
    pkgs.runCommand "ticktick-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.nodejs
        ];
      }
      ''
        python3 ${./ticktick.py} ${../home/files/scripts/quickshell-ticktick.py} ${../home/files/scripts/quickshell-ticktick-import.mjs}
        touch "$out"
      '';
  workspace-activity =
    pkgs.runCommand "workspace-activity-check"
      {
        nativeBuildInputs = [
          pkgs.quickshell
          pkgs.qt6.qtdeclarative
          pkgs.python3
          pkgs.nodejs
          pkgs.sway
          pkgs.grim
          pkgs.wtype
          pkgs.dbus
          pkgs.systemd
          pkgs.libnotify
          pkgs.bash
        ];
        QML_IMPORT_PATH = "${pkgs.quickshell}/lib/qt-6/qml:${pkgs.qt6.qtdeclarative}/lib/qt-6/qml";
      }
      ''
        node ${./window-activity.mjs} ${../home/files/quickshell/services/WindowActivity.js}
        python3 ${./workspace-activity.py} ${bundle} "$TMPDIR/activity"
        mkdir -p "$out"
        cp "$TMPDIR/activity/workspace-attention.png" "$TMPDIR/activity/attention-state.json" "$out/"
        cp "$TMPDIR/activity/kitty-window-source.png" "$TMPDIR/activity/kitty-window-source.json" "$out/"
      '';
  dictation =
    pkgs.runCommand "dictation-check"
      {
        nativeBuildInputs = [
          pkgs.kanata
          pkgs.lua
          home.services.voxtype.package
        ];
      }
      ''
        kanata --check --cfg ${../home/files/kanata/config.kbd}
        lua ${./dictation-bindings.lua} ${../home/files/hypr/dictation_bindings.lua}
        mkdir -p "$out"
        voxtype --config ${home.xdg.configFile."voxtype/config.toml".source} config > "$out/config.toml"
        # Exercise the real OSD launcher with its production assets and PATH.
        # A headless qs stand-in verifies the launcher reaches a complete QML
        # tree, resolves its style, and can execute the waveform audio bridge.
        mkdir -p "$TMPDIR/bin" "$TMPDIR/runtime"
        cat > "$TMPDIR/bin/qs" <<'SH'
        #!${pkgs.bash}/bin/bash
        set -euo pipefail
        test "$1" = -p
        test -f "$2/shell.qml"
        test -f "$2/OsdSurface.qml"
        test -f "$2/voxtype-shared/AudioBridge.qml"
        test -s "$VOXTYPE_OSD_STYLE_FILE"
        voxtype-audio-bridge --help > /dev/null
        SH
        chmod +x "$TMPDIR/bin/qs"
        export XDG_RUNTIME_DIR="$TMPDIR/runtime"
        export VOXTYPE_OSD_QML_PATH=${home.services.voxtype.environment.VOXTYPE_OSD_QML_PATH}
        export PATH="$TMPDIR/bin:${home.services.voxtype.environment.PATH}"
        voxtype-osd-quickshell --no-daemonize --config ${home.xdg.configFile."voxtype/config.toml".source}
      '';
  quickshell =
    pkgs.runCommand "quickshell-check"
      {
        nativeBuildInputs = [
          pkgs.qt6.qtdeclarative
          pkgs.python3
          pkgs.nodejs
          pkgs.lua
          pkgs.jq
        ];
      }
      ''
        python3 ${./quickshell-lint.py} ${bundle} ${pkgs.quickshell}/lib/qt-6/qml ${pkgs.qt6.qtdeclarative}/lib/qt-6/qml lint.json
        node ${./quickshell-logic.mjs} ${../home/files/quickshell/Logic.js}
        node ${./window-history.mjs} ${../home/files/quickshell/panels/WindowHistory.js}
        node ${./window-activity.mjs} ${../home/files/quickshell/services/WindowActivity.js}
        node ${./fingerprint-model.mjs} ${../home/files/quickshell/lock/FingerprintModel.js}
        python3 ${./fingerprint-helper.py} ${../home/files/scripts/desktop-fingerprint.sh}
        python3 ${./quickshell-settings.py} ${../home/files/scripts/quickshell-settings.py}
        python3 ${./wallpaper-import.py} ${../home/files/scripts/quickshell-wallpaper-import.sh}
        luac -p ${../home/files/hypr/hyprland.lua} ${../home/files/hypr/keybindings.lua} ${../home/files/hypr/capture_bindings.lua} ${../home/files/hypr/dictation_bindings.lua}
        luac -p ${home.xdg.configFile."hypr/shell_commands.lua".source}
        lua ${./capture-bindings.lua} ${../home/files/hypr/capture_bindings.lua}
        mkdir -p "$out"
        cp lint.json "$out/"
      '';
  shell-integration =
    assert home.programs.quickshell.enable;
    assert home.home.sessionVariables.EDITOR == "nvim";
    assert home.home.sessionVariables.VISUAL == "nvim";
    assert !home.programs.waybar.enable;
    assert !home.services.swaync.enable;
    assert !home.programs.hyprlock.enable;
    assert !home.programs.wofi.enable;
    assert !home.services.hyprshell.enable;
    assert !server.programs.quickshell.enable;
    assert desktop.security.pam.services.quickshell.enable;
    assert !desktop.security.pam.services.quickshell.fprintAuth;
    assert !desktop.security.pam.services.quickshell-fingerprint.unixAuth;
    assert desktop.security.pam.services.quickshell-fingerprint.fprintAuth;
    assert desktop.security.pam.services.sudo.fprintAuth;
    assert desktop.security.pam.services.polkit-1.fprintAuth;
    assert !self.nixosConfigurations.homeserver.config.services.fprintd.enable;
    assert home.programs.kitty.font.name == "JetBrainsMono Nerd Font";
    assert home.programs.kitty.font.size == 10;
    assert home.programs.btop.settings.color_theme == "active";
    assert home.programs.btop.settings.vim_keys;
    assert
      (builtins.head home.services.hyprpaper.settings.wallpaper).path
      == "${home.localTheme.stateDir}/wallpaper.png";
    assert home.programs.fzf.colors == { };
    assert home.programs.starship.settings == { };
    assert server.programs.starship.settings.palette == "jade";
    assert server.programs.fzf.colors.bg == "#0c191e";
    assert !server.programs.btop.enable;
    assert !(builtins.hasAttr "thinkpad-x1-carbon-g7" self.nixosConfigurations);
    pkgs.runCommand "quickshell-integration-check"
      {
        nativeBuildInputs = [
          pkgs.jq
          pkgs.lua
          pkgs.bash
          pkgs.util-linux
          pkgs.glib
          pkgs.python3
          home.programs.starship.package
          home.programs.kitty.package
          pkgs.imagemagick
        ];
      }
      ''
        test -f ${bundle}/generated.json
        test -x ${pkgs.quickshell}/bin/quickshell
        test -x ${pkgs.quickshell}/bin/qs
        jq -e '
          (.themes | keys) == ["catppuccin", "catppuccin-latte", "flexoki-light", "gruvbox", "nord", "osaka-jade", "tokyo-night", "white"] and
          .themes["tokyo-night"].background == "#1a1b26" and
          .themes["catppuccin-latte"].mode == "light" and
          .themes["flexoki-light"].mode == "light" and
          .themes["flexoki-light"].background == "#FFFCF0" and
          .themes.white.mode == "light" and
          .themes.white.background == "#ffffff" and
          .themes["osaka-jade"].background == "#111c18" and
          .themes.catppuccin.background == "#1e1e2e" and
          .themes.gruvbox.background == "#282828" and
          .themes.nord.background == "#2e3440"
        ' ${bundle}/generated.json
        export DESKTOP_THEME_ROOT=${home.localTheme.themeRoot}
        export DESKTOP_THEME_STATE="$TMPDIR/theme-state"
        # Exercise the actual packaged schema path without changing desktop
        # settings or relying on a login session's schema search paths.
        export GSETTINGS_SCHEMA_DIR=$(sed -n 's/^export GSETTINGS_SCHEMA_DIR=//p' ${pkgs.lib.getExe home.localTheme.switcher})
        test -s "$GSETTINGS_SCHEMA_DIR/gschemas.compiled"
        export GSETTINGS_BACKEND=memory
        export DBUS_SESSION_BUS_ADDRESS="unix:path=$TMPDIR/no-session-bus"
        unset HYPRLAND_INSTANCE_SIGNATURE
        mkdir -p "$TMPDIR/bin"
        printf '#!/bin/sh\nexit 0\n' > "$TMPDIR/bin/quickshell"
        cp "$TMPDIR/bin/quickshell" "$TMPDIR/bin/notify-send"
        chmod +x "$TMPDIR/bin/quickshell" "$TMPDIR/bin/notify-send"
        export PATH="$TMPDIR/bin:$PATH"
        test "$(readlink ${
          home.xdg.configFile."starship.toml".source
        })" = "${home.localTheme.currentDir}/starship.toml"
        # Keep the same config path across switches, as an already open shell does.
        export STARSHIP_CONFIG="$TMPDIR/starship.toml"
        ln -s "$DESKTOP_THEME_STATE/current/starship.toml" "$STARSHIP_CONFIG"
        themeScript=${../home/files/scripts/desktop-theme.sh}
        test "$(bash "$themeScript" current)" = tokyo-night
        test "$(bash "$themeScript" list)" = $'tokyo-night\ncatppuccin-latte\nflexoki-light\nwhite\ncatppuccin\ngruvbox\nnord\nosaka-jade'
        while IFS= read -r theme; do
          test -s "$DESKTOP_THEME_ROOT/$theme/wallpaper.png"
          test -s "$DESKTOP_THEME_ROOT/$theme/nmtui.colors"
          grep -Eq '^root=#[0-9A-Fa-f]{6},#[0-9A-Fa-f]{6}$' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors"
          grep -Eq '^border=#[0-9A-Fa-f]{6},#[0-9A-Fa-f]{6}$' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors"
          test "$(sed -n 's/^button=//p' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors")" != "$(sed -n 's/^compactbutton=//p' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors")"
          test "$(sed -n 's/^actsellistbox=//p' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors")" != "$(sed -n 's/^actlistbox=//p' "$DESKTOP_THEME_ROOT/$theme/nmtui.colors")"
          luac -p "$DESKTOP_THEME_ROOT/$theme/hypr-theme.lua"
          bash "$themeScript" set "$theme"
          test "$(bash "$themeScript" current)" = "$theme"
          test "$(readlink "$DESKTOP_THEME_STATE/current")" = "$DESKTOP_THEME_ROOT/$theme"
          bash "$themeScript" reconcile
          test "$(bash "$themeScript" current)" = "$theme"
          starship module directory --path "$TMPDIR" > "$TMPDIR/directory-prompt"
          python3 - "$STARSHIP_CONFIG" "$TMPDIR/directory-prompt" <<'PY'
        import sys
        import tomllib
        from pathlib import Path

        config = tomllib.loads(Path(sys.argv[1]).read_text())
        colors = config["palettes"][config["palette"]]
        prompt = Path(sys.argv[2]).read_text()
        for key, code in [("s2", 48), ("cyan", 38)]:
            color = colors[key].removeprefix("#")
            rgb = ";".join(str(int(color[i:i + 2], 16)) for i in (0, 2, 4))
            assert f"{code};2;{rgb}" in prompt, f"Stale {key} prompt color for {config['palette']}"
        PY
        done < <(bash "$themeScript" list)
        # Preserve Osaka Jade's distinct normal/bright yellows from upstream.
        grep -Fx 'color3 #459451' "$DESKTOP_THEME_ROOT/osaka-jade/kitty.conf"
        grep -Fx 'color11 #E5C736' "$DESKTOP_THEME_ROOT/osaka-jade/kitty.conf"
        grep -Fx 'theme[main_bg]="#111c18"' "$DESKTOP_THEME_ROOT/osaka-jade/btop.theme"
        grep -Fx 'root=#C1C497,#111c18' "$DESKTOP_THEME_ROOT/osaka-jade/nmtui.colors"
        jq -e --arg nmtui ${pkgs.lib.escapeShellArg (pkgs.lib.getExe home.localTheme.nmtui)} '.bin.nmtui == $nmtui' ${bundle}/generated.json
        test -x ${pkgs.lib.getExe home.localTheme.nmtui}
        test -x ${home.localTheme.nmtui}/bin/nmtui-connect
        test -x ${home.localTheme.nmtui}/bin/nmtui-edit
        test -x ${home.localTheme.nmtui}/bin/nmtui-hostname
        test "$(readlink ${
          home.xdg.configFile."kitty/dark-theme.auto.conf".source
        })" = "${home.localTheme.stateDir}/kitty.conf"
        kitty +runpy 'import runpy, sys; path = sys.argv.pop(1); runpy.run_path(path, run_name="__main__")' ${./desktop-theme-kitty.py} "$themeScript"
        python3 ${./desktop-theme-wallpaper.py} "$themeScript"
        if bash "$themeScript" set unknown; then exit 1; fi
        if bash "$themeScript" set ../; then exit 1; fi
        # A failed appearance update must not report a successful theme switch.
        printf '#!/bin/sh\nexit 1\n' > "$TMPDIR/bin/gsettings"
        chmod +x "$TMPDIR/bin/gsettings"
        if bash "$themeScript" set tokyo-night; then exit 1; fi
        touch "$out"
      '';
  capture =
    pkgs.runCommand "capture-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.bash
          pkgs.jq
          pkgs.coreutils
          pkgs.util-linux
          (pkgs.tesseract.override {
            enableLanguages = [
              "eng"
              "fra"
              "chi_tra"
            ];
          })
          pkgs.zbar
          pkgs.imagemagick
          pkgs.qrencode
        ];
      }
      ''
        python3 ${./capture.py} ${../home/files/scripts}
        # Keep the fixture import alongside its real-decoder integration check.
        cp ${./capture.py} "$TMPDIR/capture.py"
        cp ${./capture-extraction-runtime.py} "$TMPDIR/capture-extraction-runtime.py"
        python3 "$TMPDIR/capture-extraction-runtime.py" ${../home/files/scripts} ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf
        python3 ${./screen-record.py} ${../home/files/scripts}
        touch "$out"
      '';
}
