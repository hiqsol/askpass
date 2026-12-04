#!/bin/sh
# prompt.sh - show what sudo is asked for ($ASKPASS_INFO, $ASKPASS_CMD) in a
# colored frame, read a password with echo off, hand it to bin/askpass via
# $ASKPASS_FIFO (an empty line or EOF on cancel, so askpass never hangs)
# shellcheck disable=SC2153 # set by bin/askpass
trap 'stty echo; echo >"$ASKPASS_FIFO"; exit 1' INT HUP TERM
cols=$(stty size 2>/dev/null | cut -d' ' -f2)
cols=${cols:-80}
# the frame spans columns 1..cols-1 (the last one left free: no pending wrap)
width=$((cols - 5))
info=$([ -z "$ASKPASS_INFO" ] || fold -s -w "$width" "$ASKPASS_INFO")
cmd=$([ -z "$ASKPASS_CMD" ] || printf '%s\n' "$ASKPASS_CMD" | fold -s -w "$width")

# a herdr split below its caller: move above it, fit the height to the frame
if [ -n "$ASKPASS_CALLER" ] && [ -n "$HERDR_PANE_ID" ]; then
    herdr=${HERDR_BIN_PATH:-herdr}
    "$herdr" pane swap --source-pane "$HERDR_PANE_ID" --target-pane "$ASKPASS_CALLER" \
        >/dev/null 2>&1 || :
    rows=$(stty size 2>/dev/null | cut -d' ' -f1)
    other=$("$herdr" pane get "$ASKPASS_CALLER" 2>/dev/null |
        sed -n 's/.*"viewport_rows":\([0-9]*\).*/\1/p')
    # borders, blank lines and the prompt: 5, one more to spare
    need=$(($(printf '%s\n%s\n' "$info" "$cmd" | wc -l) + 6))
    if [ -n "$rows" ] && [ -n "$other" ] && [ "$rows" -gt "$need" ]; then
        amount=$(awk "BEGIN { printf \"%.3f\", ($rows - $need) / ($rows + $other + 1) }")
        "$herdr" pane resize --pane "$ASKPASS_CALLER" --direction up --amount "$amount" \
            >/dev/null 2>&1 || :
        sleep 0.2
    fi
fi

e=$(printf '\033')
frame="${e}[31m" title="${e}[1;31m" label="${e}[36m" bold="${e}[1m" ask="${e}[1;33m" off="${e}[0m"
line() { printf "%${1}s" '' | sed 's/ /─/g'; }
# row TEXT: a framed line, the right border placed by column, not by padding
row() { printf '%s│%s %s%s%s%s│%s\n' "$frame" "$off" "$1" "$off" "${e}[$((cols - 1))G" "$frame" "$off"; }

printf '\033[H\033[2J'
printf '%s╭─%s sudo %s%s╮%s\n' "$frame" "$title" "$frame" "$(line $((cols - 10)))" "$off"
printf '%s\n' "$info" | while IFS= read -r l; do
    case $l in
        why:* | who:*) row "$label${l%%:*}:$off${l#*:}" ;;
        *) row "$l" ;;
    esac
done
row ''
printf '%s\n' "$cmd" | while IFS= read -r l; do row "$bold$l"; done
row ''
# the prompt row: draw its right border and the bottom, then back to the prompt
printf '%s│%s %s%s%s%s%s%s│%s\n' "$frame" "$off" "$ask" "${ASKPASS_PROMPT:-Password: }" \
    "$off" "${e}7" "${e}[$((cols - 1))G" "$frame" "$off"
printf '%s╰%s╯%s%s' "$frame" "$(line $((cols - 3)))" "$off" "${e}8"

stty -echo
# read in a foreground job of its own: herdr takes a pane whose foreground is
# still its shell for an idle prompt and drops the blocked state askpass reports
set -m
head -n 1 >"$ASKPASS_FIFO"
stty echo
