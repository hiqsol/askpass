#!/bin/sh
# sudo-context.sh - PreToolUse(Bash) hook: keep the description of a command
# that uses sudo, so bin/askpass can show what the password is asked for.
# No fallback to Claude's last text: the transcript lags behind the tool call
in=$(cat)
case $in in *sudo*) ;; *) exit 0 ;; esac
command -v jq >/dev/null || exit 0
printf '%s' "$in" | jq -e '.tool_input.command // "" | test("\\bsudo\\b")' >/dev/null || exit 0
dir=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/askpass
[ -d "$dir" ] || mkdir -m 700 "$dir" || exit 0
# an empty file without a description, so a stale one is never shown
printf '%s' "$in" | jq -r '.tool_input.description // empty' \
    >"$dir/${HERDR_PANE_ID:-${TMUX_PANE:-tty}}"
exit 0
