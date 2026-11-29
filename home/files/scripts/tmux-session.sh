# Short tmux session commands; the shell aliases ta/td/tl/tw/tk/tka/trn call
# `tmux-session <command>`. Works inside and outside tmux.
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
EOF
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
  *)
    usage
    [ -z "$cmd" ] || [ "$cmd" = help ] || exit 1
    ;;
esac
