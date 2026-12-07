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
# and the invisible or reordering ones, so shown text can't hide or reverse a
# part of itself: Unicode's default ignorables (zero width, bidi marks,
# embeddings and isolates, fillers, variation selectors, tags) and the line and
# paragraph separators. Each a UTF-8 byte pattern, in octal
strip=
del() {
    # shellcheck disable=SC2059 # the pattern is the format: octal escapes
    strip="$strip
s/$(printf "$1")//g"
}
del '\302[\200-\237]'              # C1 controls U+0080-U+009F
del '\302\255'                     # soft hyphen U+00AD
del '\315\217'                     # combining grapheme joiner U+034F
del '\330\234'                     # arabic letter mark U+061C
del '\341\205[\237\240]'           # hangul fillers U+115F-U+1160
del '\341\236[\264\265]'           # khmer inherent vowels U+17B4-U+17B5
del '\341\240[\213-\217]'          # mongolian selectors U+180B-U+180F
del '\342\200[\213-\217\250-\256]' # U+200B-U+200F, U+2028-U+202E
del '\342\201[\240-\257]'          # word joiner, bidi isolates U+2060-U+206F
del '\343\205\244'                 # hangul filler U+3164
del '\357\270[\200-\217]'          # variation selectors U+FE00-U+FE0F
del '\357\273\277'                 # BOM U+FEFF
del '\357\276\240'                 # halfwidth hangul filler U+FFA0
del '\357\277[\260-\270]'          # U+FFF0-U+FFF8
del '\360\233\262[\240-\243]'      # shorthand format controls U+1BCA0-U+1BCA3
del '\360\235\205[\263-\272]'      # musical format controls U+1D173-U+1D17A
del '\363\240[\200-\277][\200-\277]' # tags, selectors U+E0000-U+E0FFF
clean() {
    LC_ALL=C tr '\t' ' ' | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed "$strip"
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
