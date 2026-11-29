# Claude Code hook -> tmux status colour. Called as a hook command with the
# hook JSON on stdin; the event comes from its hook_event_name field.
# Outside tmux, or when tmux is unreachable, it does nothing: a hook must
# never block or fail Claude.
[ -n "${TMUX_PANE:-}" ] || exit 0

input="$(cat || true)"
field() { jq -r "$1 // empty" <<<"$input" 2>/dev/null || true; }

event="$(field .hook_event_name)"
tool="$(field .tool_name)"
notification="$(field .notification_type)"
# Events fired from inside a subagent carry agent_id; they must not overwrite
# the parent's "agent" state with their own tool activity.
agent_id="$(field .agent_id)"

pane="$TMUX_PANE"
get() { tmux show-options -pqv -t "$pane" "$1" 2>/dev/null || true; }
agents="$(get @claude_agents)"
agents="${agents:-0}"
# "1" while the main conversation turn runs (UserPromptSubmit .. Stop).
turn="$(get @claude_turn)"

# The state to show when nothing more specific is happening.
busy() {
  if [ "$agents" -gt 0 ]; then
    echo agent
  elif [ "$turn" = 1 ]; then
    echo working
  else
    echo idle
  fi
}

state=""
case "$event" in
  SessionStart)
    agents=0
    turn=0
    state="idle"
    ;;
  UserPromptSubmit)
    turn=1
    state="working"
    ;;
  SubagentStart)
    agents=$((agents + 1))
    state="agent"
    ;;
  SubagentStop)
    agents=$((agents > 0 ? agents - 1 : 0))
    state="$(busy)"
    ;;
  PreToolUse)
    [ -z "$agent_id" ] || exit 0
    turn=1
    case "$tool" in
      Bash) state="script" ;;
      Agent) state="agent" ;;
      *) state="$(busy)" ;;
    esac
    ;;
  PostToolUse | PostToolUseFailure)
    [ -z "$agent_id" ] || exit 0
    state="$(busy)"
    ;;
  PermissionRequest) state="waiting" ;;
  Notification)
    case "$notification" in
      permission_prompt | elicitation_dialog) state="waiting" ;;
      *) exit 0 ;;
    esac
    ;;
  Stop | StopFailure)
    # Background subagents may still be running after the main turn ends.
    turn=0
    state="$(busy)"
    ;;
  SessionEnd) state="" ;;
  *) exit 0 ;;
esac

case "$state" in
  waiting) color="@waiting@" ;;
  working) color="@working@" ;;
  agent) color="@agent@" ;;
  script) color="@script@" ;;
  *) color="" ;;
esac

# "idle" shows no tag: only active/blocked Claude sessions are coloured.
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
  tmux set-option -q -p -t "$pane" @claude_agents "$agents"
  tmux set-option -q -p -t "$pane" @claude_turn "${turn:-0}"
  for scope in -p -w; do
    set_opt "$scope" @claude_state "$state"
    set_opt "$scope" @claude_color "$color"
  done
  tmux refresh-client -S
} >/dev/null 2>&1 || true
exit 0
