# Antigravity CLI (agy) hook -> tmux status colour, the agy counterpart of
# tmux-claude-state. Registered in ~/.gemini/config/hooks.json as
# `tmux-agy-state <Event>`: agy's hook payload carries no event name, so it
# comes from argv; the JSON payload arrives on stdin (camelCase fields).
# Writes the same @claude_state / @claude_color options, so the status bar
# needs nothing agy-specific.
#
# Stdout is part of agy's hook contract: PreToolUse must print NOTHING (an
# empty object `{}` there means "deny"), every other event prints `{}`.
# Outside tmux, or when tmux is unreachable, it only prints that reply: a
# hook must never block or fail agy.
event="${1:-}"
reply() {
  [ "$event" = PreToolUse ] || echo '{}'
  exit 0
}
[ -n "${TMUX_PANE:-}" ] || reply

input="$(cat || true)"
field() { jq -r "$1 // empty" <<<"$input" 2>/dev/null || true; }

id="$(field .conversationId)"
tool="$(field .toolCall.name)"
idle="$(field .fullyIdle)"

pane="$TMUX_PANE"

# Subagents run concurrently in the same process: serialize every run for
# this pane so read-modify-write updates are not lost.
lock="${XDG_RUNTIME_DIR:-/tmp}/tmux-agy-state-${pane#%}.lock"
exec 9>"$lock" || reply
flock -w 3 9 || reply

get() { tmux show-options -pqv -t "$pane" "$1" 2>/dev/null || true; }
# The main conversation. Subagents fire the same hooks under their own
# conversationId, with nothing pointing back at the parent.
root="$(get @agy_root)"
# Every subagent id seen in this session / the ones currently running.
subs="$(get @agy_subs)"
agents="$(get @claude_agents)"
# invoke_subagent calls whose subagent has not fired SessionStart yet.
spawns="$(get @agy_spawns)"
case "$spawns" in '' | *[!0-9]*) spawns=0 ;; esac
# "1" while the main conversation's execution loop runs.
turn="$(get @claude_turn)"

has() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }
add() {
  if has "$1" "$2"; then echo "$1"; else echo "${1:+$1 }$2"; fi
}
del() {
  local out="" a
  for a in $1; do [ "$a" = "$2" ] || out="${out:+$out }$a"; done
  echo "$out"
}

# Which conversation fired this hook. An unknown id is a subagent while a
# spawn is pending or the main loop is running (a pane holds one agy, so a
# new main conversation cannot start mid-turn); otherwise it is a new main
# conversation (/clear, a resumed one, or the first event after install).
if [ -z "$id" ] || [ "$id" = "$root" ]; then
  sub=0
elif has "$subs" "$id"; then
  sub=1
elif [ "$spawns" -gt 0 ] || [ "$turn" = 1 ]; then
  sub=1
  subs="$(add "$subs" "$id")"
  [ "$spawns" -gt 0 ] && spawns=$((spawns - 1))
else
  sub=0
  root="$id"
  subs=""
  agents=""
  spawns=0
  turn=0
fi

busy() {
  if [ -n "$agents" ] || [ "$spawns" -gt 0 ]; then
    echo agent
  elif [ "$turn" = 1 ]; then
    echo working
  else
    echo idle
  fi
}

state=""
if [ "$sub" = 1 ]; then
  # Subagent activity only tracks whether it runs; its own tool calls must
  # not overwrite the main conversation's state.
  case "$event" in
    Stop) agents="$(del "$agents" "$id")" ;;
    PreToolUse)
      agents="$(add "$agents" "$id")"
      [ "$tool" = invoke_subagent ] && spawns=$((spawns + 1))
      ;;
    *) agents="$(add "$agents" "$id")" ;;
  esac
  state="$(busy)"
else
  case "$event" in
    SessionStart) state="$(busy)" ;;
    PreInvocation)
      turn=1
      state="$(busy)"
      ;;
    PreToolUse)
      turn=1
      case "$tool" in
        run_command | shell_exec | send_command_input) state="script" ;;
        invoke_subagent)
          spawns=$((spawns + 1))
          state="agent"
          ;;
        browser_subagent) state="agent" ;;
        *) state="$(busy)" ;;
      esac
      ;;
    PostToolUse) state="$(busy)" ;;
    Stop)
      turn=0
      # fullyIdle: every background task, subagents included, has finished.
      if [ "$idle" = true ]; then
        agents=""
        spawns=0
      fi
      state="$(busy)"
      ;;
    *) reply ;;
  esac
fi

case "$state" in
  working) color="@working@" ;;
  agent) color="@agent@" ;;
  script) color="@script@" ;;
  *) color="" ;;
esac

# "idle" shows no tag: only active agy sessions are coloured.
[ "$state" = idle ] && state=""

set_opt() {
  # $1 = scope flag (-p pane, -w window), $2 = option, $3 = value
  if [ -n "$3" ]; then
    tmux set-option -q "$1" -t "$pane" "$2" "$3"
  else
    tmux set-option -qu "$1" -t "$pane" "$2"
  fi
}

{
  set_opt -p @agy_root "$root"
  set_opt -p @agy_subs "$subs"
  set_opt -p @claude_agents "$agents"
  tmux set-option -q -p -t "$pane" @agy_spawns "$spawns"
  tmux set-option -q -p -t "$pane" @claude_turn "${turn:-0}"
  for scope in -p -w; do
    set_opt "$scope" @claude_state "$state"
    set_opt "$scope" @claude_color "$color"
  done
  tmux refresh-client -S
} >/dev/null 2>&1 || true
reply
