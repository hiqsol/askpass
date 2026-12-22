#!/bin/sh
# sudo-context.sh - PreToolUse(Bash) hook: keep the description and the whole
# command of a Bash call that uses sudo, so bin/askpass can show what the
# password is asked for. No fallback to Claude's last text: the transcript
# lags behind the tool call
in=$(cat)
case $in in *sudo*) ;; *) exit 0 ;; esac
command -v jq >/dev/null || exit 0
printf '%s' "$in" | jq -e '.tool_input.command // "" | test("\\bsudo\\b")' >/dev/null || exit 0
dir=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/askpass
# ours only: in a shared /tmp someone else may have made it first
[ -d "$dir" ] || mkdir -m 700 "$dir" 2>/dev/null || exit 0
[ -n "$(find "$dir" -prune -type d -user "$(id -u)" -perm 700)" ] || exit 0
f=$dir/${HERDR_PANE_ID:-${TMUX_PANE:-${HC_TERMINAL_ID:-tty}}}
# both always written (empty without a description), so a stale one is never shown
printf '%s' "$in" | jq -r '.tool_input.command // empty' >"$f.cmd"
printf '%s' "$in" | jq -r '.tool_input.description // empty' >"$f"
exit 0
