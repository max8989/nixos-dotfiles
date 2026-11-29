# Short tmux commands; the shell aliases (ta, td, tn, tz, ...) call
# `tmux-session <command>`. Session commands work inside and outside tmux;
# window/pane commands act on the pane the shell runs in.
tree_format='@tree_format@'
inside() { [ -n "${TMUX:-}" ]; }
running() { tmux has-session 2>/dev/null; }

usage() {
  cat <<'EOF'
tmux-session attach [name]   (ta)  attach to name, or the last session; creates it if missing
tmux-session detach          (td)  detach this terminal, everything keeps running
tmux-session list            (tl)  every window with its Claude state
tmux-session pick            (tw)  interactive picker of sessions/windows/panes
tmux-session kill [name]     (tk)  delete a session (current one, or pick with fzf)
tmux-session kill-all        (tka) delete every session (asks first)
tmux-session rename <name>   (trn) rename the current session
tmux-session new [name]      (tn)  new window in the current folder
tmux-session split-h         (tsh) split pane left/right (keeps folder)
tmux-session split-v         (tsv) split pane top/bottom (keeps folder)
tmux-session resize <h|j|k|l> [n]  (trs) resize the pane n cells (default 5)
tmux-session zoom            (tz)  zoom the pane (toggle)
tmux-session kill-pane       (tx)  kill the pane
tmux-session last            (tlw) go to the last window
tmux-session go <n>          (tj)  jump to window n
tmux-session rename-window <name>  (trw) rename the current window
tmux-session copy            (tcp) copy mode: v select, y yank, Esc cancel
tmux-session reload          (treload) reload the tmux config
tmux-session keys            (tkeys) list every tmux binding
EOF
}

# Window/pane commands only make sense from a shell inside tmux.
need_inside() {
  inside || {
    echo "Not inside tmux."
    exit 1
  }
}

pick_session() {
  tmux list-sessions -F '#{session_name}' | fzf --prompt="tmux session> " --height=40% --reverse
}

cmd="${1:-}"
shift || true
case "$cmd" in
  attach)
    if [ -n "${1:-}" ]; then
      if inside; then
        tmux has-session -t "=$1" 2>/dev/null || tmux new-session -d -s "$1"
        tmux switch-client -t "=$1"
      else
        tmux new-session -A -s "$1"
      fi
    elif inside; then
      echo "Already inside tmux (session: $(tmux display -p '#S'))."
    else
      # Config has new-session, so this creates one when none is running.
      tmux attach
    fi
    ;;
  detach)
    if inside; then tmux detach-client; else echo "Not inside tmux."; fi
    ;;
  list)
    running || {
      echo "No tmux sessions."
      exit 0
    }
    # Unit separator, not tab: read would merge consecutive tabs (empty fields).
    sep=$'\x1f'
    tmux list-windows -a -F "#{session_name}$sep#{window_index}$sep#{window_name}$sep#{?session_attached,attached,}$sep#{@claude_state}$sep#{@claude_color}" |
      while IFS="$sep" read -r session index name attached state color; do
        line=$(printf '%-16s %3s  %-20s %-9s' "$session" "$index" "$name" "$attached")
        if [ -n "$color" ]; then
          r=$((16#${color:1:2})) g=$((16#${color:3:2})) b=$((16#${color:5:2}))
          printf '%s \033[38;2;%d;%d;%dm● %s\033[0m\n' "$line" "$r" "$g" "$b" "$state"
        else
          printf '%s\n' "$line"
        fi
      done
    ;;
  pick)
    if inside; then
      tmux choose-tree -Zw -F "$tree_format"
    elif running; then
      tmux attach \; choose-tree -Zw -F "$tree_format"
    else
      echo "No tmux sessions."
    fi
    ;;
  kill)
    running || {
      echo "No tmux sessions."
      exit 0
    }
    target="${1:-}"
    if [ -z "$target" ]; then
      if inside; then target="$(tmux display -p '#S')"; else target="$(pick_session)" || exit 0; fi
    fi
    [ -n "$target" ] || exit 0
    tmux kill-session -t "=$target" && echo "Deleted session $target."
    ;;
  kill-all)
    running || {
      echo "No tmux sessions."
      exit 0
    }
    tmux list-sessions -F '  #{session_name} (#{session_windows} windows)'
    read -r -p "Delete ALL these tmux sessions? [y/N] " answer
    case "$answer" in
      y | Y | yes) tmux kill-server && echo "All sessions deleted." ;;
      *) echo "Cancelled." ;;
    esac
    ;;
  rename)
    [ -n "${1:-}" ] || {
      echo "usage: trn <new-name>"
      exit 1
    }
    if inside; then tmux rename-session "$1"; else echo "Not inside tmux."; fi
    ;;
  new)
    need_inside
    if [ -n "${1:-}" ]; then
      tmux new-window -c "$PWD" -n "$1"
    else
      tmux new-window -c "$PWD"
    fi
    ;;
  split-h)
    need_inside
    tmux split-window -h -c "$PWD"
    ;;
  split-v)
    need_inside
    tmux split-window -v -c "$PWD"
    ;;
  resize)
    need_inside
    case "${1:-}" in
      h) dir=-L ;;
      j) dir=-D ;;
      k) dir=-U ;;
      l) dir=-R ;;
      *)
        echo "usage: trs <h|j|k|l> [cells]"
        exit 1
        ;;
    esac
    tmux resize-pane "$dir" "${2:-5}"
    ;;
  zoom)
    need_inside
    tmux resize-pane -Z
    ;;
  kill-pane)
    need_inside
    tmux kill-pane
    ;;
  last)
    need_inside
    tmux last-window
    ;;
  go)
    need_inside
    [ -n "${1:-}" ] || {
      echo "usage: tj <window-number>"
      exit 1
    }
    tmux select-window -t ":$1"
    ;;
  rename-window)
    need_inside
    [ -n "${1:-}" ] || {
      echo "usage: trw <new-name>"
      exit 1
    }
    tmux rename-window "$1"
    ;;
  copy)
    need_inside
    tmux copy-mode
    ;;
  reload)
    running || {
      echo "No tmux sessions."
      exit 0
    }
    tmux source-file ~/.config/tmux/tmux.conf && echo "tmux.conf reloaded."
    ;;
  keys)
    tmux list-keys
    ;;
  *)
    usage
    [ -z "$cmd" ] || [ "$cmd" = help ] || exit 1
    ;;
esac
