#!/bin/sh
# session-start.sh - SessionStart hook: put this plugin's sudo first on the PATH
# of Claude's Bash calls, and tell Claude how sudo asks for the password here
# (its stdout becomes context), when askpass can show a prompt
root=${CLAUDE_PLUGIN_ROOT:-$(dirname "$(dirname "$(readlink -f "$0")")")}
askpass=$root/bin/askpass
[ -x "$askpass" ] && "$askpass" --backend >/dev/null 2>&1 || exit 0
# Claude Code puts a plugin's bin last on PATH, after the system sudo, which so
# wins: put ours first through the file Claude Code runs ahead of each Bash
# call; once, as resume and compact run this hook again
if [ -n "$CLAUDE_ENV_FILE" ]; then
    q=$(printf '%s' "$root/bin" | sed "s/'/'\\\\''/g")
    line="export PATH='$q':\"\$PATH\""
    grep -qxF -- "$line" "$CLAUDE_ENV_FILE" 2>/dev/null ||
        printf '%s\n' "$line" >>"$CLAUDE_ENV_FILE"
fi
cat <<'TXT'
sudo works without a tty here: the password prompt opens in a split by this pane (or a tmux popup) for the user. Just run `sudo`, never `sudo -S` or `sudo -n`. Always give a Bash call that uses sudo a description: the prompt shows it as why.
TXT
