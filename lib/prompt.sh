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
# shown text comes from the caller (Claude's description, $PWD): drop control
# characters, C0 and UTF-8 encoded C1, so no escape sequence fakes the frame
c1="$(printf '\302')[$(printf '\200')-$(printf '\237')]"
# and the invisible or reordering ones, so shown text can't hide or reverse a
# part of itself: zero width and bidi marks U+200B-U+200F, line and paragraph
# separators and bidi embeddings U+2028-U+202E, word joiner, invisible
# operators and bidi isolates U+2060-U+2069, ALM U+061C, BOM U+FEFF
x() { printf "\\$1"; }
inv="$(x 342)$(x 200)[$(x 213)-$(x 217)$(x 250)-$(x 256)]"
inv2="$(x 342)$(x 201)[$(x 240)-$(x 251)]"
inv3="$(x 330)$(x 234)"
bom="$(x 357)$(x 273)$(x 277)"
clean() {
    LC_ALL=C tr '\t' ' ' | LC_ALL=C tr -d '\000-\010\013-\037\177' |
        LC_ALL=C sed "s/$c1//g; s/$inv//g; s/$inv2//g; s/$inv3//g; s/$bom//g"
}
# a long line folds with its continuation indented, under the label: only the
# labels bin/askpass writes start a line, no "who:" from a folded description
info=$([ -z "$ASKPASS_INFO" ] || clean <"$ASKPASS_INFO" | while IFS= read -r l; do
    printf '%s\n' "$l" | fold -s -w $((width - 6)) | sed '2,$s/^/      /'
done)
cmd=$([ -z "$ASKPASS_CMD" ] || printf '%s\n' "$ASKPASS_CMD" | clean | fold -s -w "$width")
ASKPASS_PROMPT=$(printf '%s' "${ASKPASS_PROMPT:-Password: }" | clean | tr -d '\n')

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
        why:* | call:* | who:*) row "$label${l%%:*}:$off${l#*:}" ;;
        *) row "$l" ;;
    esac
done
row ''
printf '%s\n' "$cmd" | while IFS= read -r l; do row "$bold$l"; done
row ''
# the prompt row: draw its right border and the bottom, then back to the prompt
printf '%s│%s %s%s%s%s%s%s│%s\n' "$frame" "$off" "$ask" "$ASKPASS_PROMPT" \
    "$off" "${e}7" "${e}[$((cols - 1))G" "$frame" "$off"
printf '%s╰%s╯%s%s' "$frame" "$(line $((cols - 3)))" "$off" "${e}8"

stty -echo
# read in a foreground job of its own: herdr takes a pane whose foreground is
# still its shell for an idle prompt and drops the blocked state askpass reports
# and give up after 5 minutes, also closing a tmux popup, which outlives askpass
set -m
timeout 300 head -n 1 >"$ASKPASS_FIFO"
stty echo
