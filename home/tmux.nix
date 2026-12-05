# tmux with the bindings documented in ~/repos/lazyvim-config/cheat-sheet.md,
# plus a Claude Code status colour on every window:
#   red    = waiting for your approval     green  = working
#   blue   = a subagent is running          purple = running a shell command
# Claude Code reports its state through hooks that call `tmux-claude-state`
# (registered in ~/repos/claude-config/.claude/settings.json); the script
# stores it as the @claude_state / @claude_color options of its pane+window.
# Antigravity CLI (agy) panes use the same options via `tmux-agy-state`.
{ pkgs, ... }:
let
  colors = {
    waiting = "#f7768e";
    working = "#9ece6a";
    agent = "#7aa2f7";
    script = "#bb9af7";
  };
  # Status bar background / text when the current window has no Claude state.
  bg = "#1a1b26";
  fg = "#a9b1d6";

  tmux-claude-state = pkgs.writeShellApplication {
    name = "tmux-claude-state";
    runtimeInputs = [
      pkgs.tmux
      pkgs.jq
      pkgs.coreutils
      pkgs.util-linux # flock
    ];
    text =
      builtins.replaceStrings
        [
          "@waiting@"
          "@working@"
          "@agent@"
          "@script@"
        ]
        [
          colors.waiting
          colors.working
          colors.agent
          colors.script
        ]
        (builtins.readFile ./files/scripts/tmux-claude-state.sh);
  };

  # The same status colours for Antigravity CLI (agy), driven by
  # ~/.gemini/config/hooks.json (in ~/repos/claude-config). agy hooks have no
  # permission-prompt event, so agy panes never turn red.
  tmux-agy-state = pkgs.writeShellApplication {
    name = "tmux-agy-state";
    runtimeInputs = [
      pkgs.tmux
      pkgs.jq
      pkgs.coreutils
      pkgs.util-linux # flock
    ];
    text =
      builtins.replaceStrings
        [
          "@working@"
          "@agent@"
          "@script@"
        ]
        [
          colors.working
          colors.agent
          colors.script
        ]
        (builtins.readFile ./files/scripts/tmux-agy-state.sh);
  };

  # Window label: "1:name ● working" with the dot/label in the state colour.
  claudeTag = "#{?@claude_state, #[fg=#{@claude_color}]● #{@claude_state},}";
  # choose-tree rows: pane command / window name / session summary + state.
  treeFormat = "#{?pane_format,#{pane_current_command}${claudeTag},#{?window_format,#{window_name}${claudeTag},#{session_windows} windows#{?session_attached, (attached),}}}";

  # Backs the tmux aliases below (sessions, windows and panes).
  tmux-session = pkgs.writeShellApplication {
    name = "tmux-session";
    runtimeInputs = [
      pkgs.tmux
      pkgs.fzf
    ];
    text = builtins.replaceStrings [ "@tree_format@" ] [ treeFormat ] (
      builtins.readFile ./files/scripts/tmux-session.sh
    );
  };
  sessionAliases = {
    ta = "tmux-session attach"; # attach / create: ta [name]
    td = "tmux-session detach";
    tl = "tmux-session list";
    tw = "tmux-session pick";
    tk = "tmux-session kill"; # delete a session: tk [name]
    tka = "tmux-session kill-all";
    trn = "tmux-session rename";
    tn = "tmux-session new"; # new window here: tn [name]
    tsh = "tmux-session split-h";
    tsv = "tmux-session split-v";
    trs = "tmux-session resize"; # trs h|j|k|l [cells]
    tz = "tmux-session zoom";
    tx = "tmux-session kill-pane";
    tlw = "tmux-session last";
    tj = "tmux-session go"; # tj <window>
    trw = "tmux-session rename-window";
    tcp = "tmux-session copy";
    treload = "tmux-session reload";
    tkeys = "tmux-session keys";
  };
in
{
  home.packages = [
    tmux-claude-state
    tmux-agy-state
    tmux-session
  ];
  programs.zsh.shellAliases = sessionAliases;
  programs.bash.shellAliases = sessionAliases;

  programs.tmux = {
    enable = true;
    prefix = "C-s";
    keyMode = "vi";
    mouse = true;
    baseIndex = 1;
    escapeTime = 10;
    historyLimit = 50000;
    focusEvents = true;
    terminal = "tmux-256color";
    # `tmux attach` (or `tmux a`) creates a session when none exists.
    newSession = true;
    plugins = with pkgs.tmuxPlugins; [
      # <C-h/j/k/l> moves between nvim splits and tmux panes without the prefix.
      vim-tmux-navigator
    ];
    extraConfig = ''
      set -ga terminal-overrides ",xterm-kitty:RGB,*256col*:RGB"
      set -g set-clipboard on
      # Let Claude Code's kitty notifications (preferredNotifChannel = "kitty")
      # reach kitty, so it raises a desktop notification and Quickshell gives
      # the kitty window its red attention border. "all" also passes them from
      # panes in windows you are not looking at.
      set -g allow-passthrough all
      set -g renumber-windows on
      set -g allow-rename off
      setw -g pane-base-index 1
      # Redraw the status line every few seconds as a fallback; hooks also
      # refresh it immediately when a Claude pane changes state.
      set -g status-interval 5

      bind r source-file ~/.config/tmux/tmux.conf \; display "tmux.conf reloaded"
      bind | split-window -h -c "#{pane_current_path}"
      bind - split-window -v -c "#{pane_current_path}"
      bind c new-window -c "#{pane_current_path}"
      bind -r H resize-pane -L 5
      bind -r J resize-pane -D 5
      bind -r K resize-pane -U 5
      bind -r L resize-pane -R 5
      bind Tab last-window
      bind x kill-pane

      bind -T copy-mode-vi v send -X begin-selection
      bind -T copy-mode-vi y send -X copy-selection-and-cancel
      bind -T copy-mode-vi Escape send -X cancel

      # Every session/window/pane with its Claude state (prefix w / prefix s).
      bind w choose-tree -Zw -F "${treeFormat}"
      bind s choose-tree -Zs -F "${treeFormat}"

      # Status bar
      set -g status-position bottom
      # The whole bar takes the Claude colour of the window you are looking at;
      # text turns dark on a coloured bar. Other windows show a coloured pill.
      set -g status-style "bg=#{?@claude_color,#{@claude_color},${bg}},fg=#{?@claude_color,${bg},${fg}}"
      set -g status-left "#[fg=${bg},bg=#7aa2f7,bold] #S #[default] "
      set -g status-left-length 30
      set -g status-right "#{?client_prefix,#[fg=${bg}#,bg=#e0af68#,bold] PREFIX #[default] ,}#{?@claude_state,#[bold]● #{@claude_state}  #[nobold],}%H:%M "
      set -g status-right-length 60
      setw -g window-status-format "#{?@claude_color,#[fg=${bg}#,bg=#{@claude_color}],} #I:#W#{?@claude_state, ● #{@claude_state},} #[default]"
      # On a Claude-coloured bar the current window stays in the bar colour (bold,
      # dark text) so the bar is solid; on the plain bar it is a reversed pill.
      setw -g window-status-current-format "#{?@claude_color,#[bold],#[bold#,reverse]} #I:#W #[default]"
      set -g pane-active-border-style "fg=#7aa2f7"
      set -g pane-border-style "fg=#3b4261"
    '';
  };
}
