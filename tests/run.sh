#!/bin/sh
# tests/run.sh - bin/askpass and the Claude hooks against a fake herdr that
# shellcheck disable=SC2016,SC2034 # check() evals its quoted test later
# logs its calls and answers the prompt itself (no terminal, no real herdr)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0
ok() { printf 'ok   %s\n' "$1"; }
fail() {
    printf 'FAIL %s\n' "$1"
    fails=$((fails + 1))
}
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

# the fake: `plugin pane open` writes $FAKE_ANSWER to the FIFO askpass passes
cat >"$t/herdr" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE_LOG"
case "$1 $2 $3" in
    "plugin list "*) echo "- hiqsol.askpass (Askpass) enabled [local:x]" ;;
    "plugin pane open")
        for a; do case $a in ASKPASS_FIFO=*) fifo=${a#*=} ;; ASKPASS_INFO=*) cp "${a#*=}" "$FAKE_LOG.info" ;; esac; done
        (printf '%s\n' "$FAKE_ANSWER" >"$fifo") >/dev/null 2>&1 &
        echo '{"result":{"pane":{"pane_id":"p9"}}}'
        ;;
esac
EOF
chmod +x "$t/herdr"
mkdir -m 700 "$t/run"
env_herdr() {
    env -u TMUX HERDR_SOCKET_PATH="$t/sock" HERDR_BIN_PATH="$t/herdr" HERDR_PANE_ID=p1 \
        XDG_RUNTIME_DIR="$t/run" FAKE_LOG="$t/log" "$@"
}

: >"$t/log"
out=$(FAKE_ANSWER=secret env_herdr "$root/bin/askpass" "[sudo] password for x: ")
check "herdr: password returned" '[ "$out" = secret ]'
check "herdr: split by the caller" 'grep -q -- "--placement split --target-pane p1 --direction down --focus" "$t/log"'
check "herdr: split marked blocked" 'grep -q "pane report-agent p9 --source askpass --agent sudo --state blocked" "$t/log"'
check "herdr: split closed after" 'grep -q "pane close p9" "$t/log"'
check "herdr: prompt reworded" 'grep -q "ASKPASS_PROMPT=Password for $(id -un): " "$t/log"'
check "herdr: who and where shown" 'grep -q "^who:  .* on $(hostname) in " "$t/log.info"'

: >"$t/log"
FAKE_ANSWER='' env_herdr "$root/bin/askpass" "x" >/dev/null
rc=$?
check "herdr: cancel fails" '[ $rc -ne 0 ]'
check "herdr: split closed on cancel" 'grep -q "pane close p9" "$t/log"'

out=$(env -u HERDR_SOCKET_PATH -u TMUX "$root/bin/askpass" --backend)
rc=$?
check "no backend: --backend fails" '[ $rc -ne 0 ] && [ -z "$out" ]'
out=$(env_herdr "$root/bin/askpass" --backend)
check "herdr: --backend" '[ "$out" = herdr ]'
out=$(env -u HERDR_SOCKET_PATH TMUX=x "$root/bin/askpass" --backend)
check "tmux: --backend" '[ "$out" = tmux ]'

# Claude's PreToolUse hook keeps the description, askpass shows it as why
hook() { env_herdr sh "$root/claude/sudo-context.sh"; }
echo '{"tool_input":{"command":"sudo ls /root","description":"List root home"}}' | hook
check "hook: description kept" '[ "$(cat "$t/run/askpass/p1")" = "List root home" ]'
: >"$t/log"
FAKE_ANSWER=pw env_herdr "$root/bin/askpass" x >/dev/null
check "askpass: why shown" 'grep -q "^why:  List root home" "$t/log.info"'
echo '{"tool_input":{"command":"sudo ls /root"}}' | hook
check "hook: no description, no stale one" '[ ! -s "$t/run/askpass/p1" ]'
echo '{"tool_input":{"command":"ls","description":"other"}}' | hook
check "hook: no sudo, file untouched" '[ ! -s "$t/run/askpass/p1" ]'

[ $fails -eq 0 ] && echo "all passed" || echo "$fails failed"
[ $fails -eq 0 ]
