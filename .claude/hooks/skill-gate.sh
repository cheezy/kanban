#!/bin/bash
# Claude Code skill gate for this repository: refuses an edit until the skills
# the edited file needs are loaded. docs/claude-skill-gate.md explains it.
# Usage (from .claude/settings.json): skill-gate.sh <event>, hook input on stdin.
# It always exits 0; without python3 or skill_gate.py it allows the call with a note.
# STRIDE_SKILL_GATE=off (for example in .claude/settings.local.json's env) turns it off;
# only the user does that.
#
# This file runs on every Edit, Write and Bash call while it is being edited:
# change it in one write, never in steps, or a half-done version can refuse the
# very edit that would finish it (W2971).

if [ "${STRIDE_SKILL_GATE:-}" = "off" ]; then
  cat > /dev/null
  exit 0
fi

event=${1:-}

allow() {
  case "$event" in
    post-edit) name=PostToolUse ;;
    session-start) name=SessionStart ;;
    *) name=PreToolUse ;;
  esac
  printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"Skill gate: %s, so the skills were not checked. docs/claude-skill-gate.md explains the gate."}}' "$name" "$1"
  exit 0
}

python=$(command -v python3)
[ -n "$python" ] || allow "python3 is not installed"

dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
[ -f "$dir/skill_gate.py" ] || allow "skill_gate.py was not found next to skill-gate.sh"

"$python" -I "$dir/skill_gate.py" "$event"
exit 0
