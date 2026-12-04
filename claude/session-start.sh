#!/bin/sh
# session-start.sh - SessionStart hook: tell Claude how sudo asks for the
# password here (its stdout becomes context), when askpass can show a prompt
command -v sudo >/dev/null || exit 0
askpass=$(dirname "$(command -v sudo)")/askpass
[ -x "$askpass" ] && "$askpass" --backend >/dev/null 2>&1 || exit 0
cat <<'TXT'
sudo works without a tty here: the password prompt opens in a herdr split (or a tmux popup) for the user. Just run `sudo`, never `sudo -S` or `sudo -n`. Always give a Bash call that uses sudo a description: the prompt shows it as why.
TXT
