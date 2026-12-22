#!/bin/sh
# tests/run.sh - bin/askpass and the Claude hooks against a fake herdr that
# shellcheck disable=SC2016,SC2034 # check() evals its quoted test later
# logs its calls and answers the prompt itself (no terminal, no real herdr)
set -u
unset HC_TERMINAL_ID # these tests may run in a herdr-app terminal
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
    "plugin list "*) [ -n "${FAKE_UNLISTED:-}" ] || echo "- hiqsol.askpass (Askpass) enabled [local:x]" ;;
    "plugin pane open")
        [ -z "${FAKE_NOPANE:-}" ] || exit 1
        for a; do case $a in ASKPASS_DIR=*) d=${a#*=} ;; esac; done
        cp "$d/info" "$FAKE_LOG.info"
        cp "$d/prompt" "$FAKE_LOG.prompt"
        (printf '%s\n' "$FAKE_ANSWER" >"$d/pw") >/dev/null 2>&1 &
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
check "herdr: prompt reworded" '[ "$(cat "$t/log.prompt")" = "Password for $(id -un): " ]'
check "herdr: who and where shown" 'grep -q "^who:  .* on $(hostname) in " "$t/log.info"'

: >"$t/log"
FAKE_ANSWER='' env_herdr "$root/bin/askpass" "x" >/dev/null
rc=$?
check "herdr: cancel fails" '[ $rc -ne 0 ]'
check "herdr: split closed on cancel" 'grep -q "pane close p9" "$t/log"'

# a plain clone gets linked into herdr on first use; no pane to split (a
# plugin command): the manifest's popup; no pane opened: an error, no hang
: >"$t/log"
out=$(FAKE_ANSWER=pw FAKE_UNLISTED=1 env_herdr "$root/bin/askpass" x)
check "herdr: plain clone linked" '[ "$out" = pw ] && grep -qxF "plugin link $root" "$t/log"'
: >"$t/log"
out=$(FAKE_ANSWER=pw env_herdr env -u HERDR_PANE_ID "$root/bin/askpass" x)
check "herdr: no caller pane, popup" '[ "$out" = pw ] && grep -q "plugin pane open" "$t/log" && ! grep -q -- "--placement split" "$t/log"'
err=$(FAKE_NOPANE=1 env_herdr "$root/bin/askpass" x 2>&1 >/dev/null)
rc=$?
check "herdr: no pane, error" '[ $rc -ne 0 ] && [ "$err" = "askpass: herdr could not open the prompt pane" ]'

out=$(env -u HERDR_SOCKET_PATH -u TMUX "$root/bin/askpass" --backend)
rc=$?
check "no backend: --backend fails" '[ $rc -ne 0 ] && [ -z "$out" ]'
out=$(env_herdr "$root/bin/askpass" --backend)
check "herdr: --backend" '[ "$out" = herdr ]'
out=$(env -u HERDR_SOCKET_PATH TMUX=x "$root/bin/askpass" --backend)
check "tmux: --backend" '[ "$out" = tmux ]'

# herdr-app: a fake hc and herdr-app on PATH. t2 is a sub-agent without a place
# in the window, its parent t1 has one; the prompt is /bin/sh prompt.sh DIR
mkdir "$t/hbin"
cat >"$t/hbin/hc" <<'EOF'
#!/bin/sh
echo "hc $*" >>"$FAKE_LOG"
case $1:$2 in
    get:t1) printf '{\n  "address": "t1",\n  "labels": {"herdr.space": "sp1", "herdr.tab": "tb1"},\n  "parent": null\n}\n' ;;
    get:t2) echo '{"address":"t2","labels":{},"parent":"t1"}' ;;
    # the prompt answered and ended by itself, unless FAKE_LIVE
    get:t9) [ -z "${FAKE_LIVE:-}" ] || echo '{"state": "live"}' ;;
    kill:* | rm:*) exit 3 ;; # not found: the prompt ended by itself
    run:*)
        [ -z "${FAKE_NORUN:-}" ] || exit 1
        for d; do :; done
        echo '{"address":"t8","labels":{}}'
        (printf '%s\n' "$FAKE_ANSWER" >"$d/pw") >/dev/null 2>&1 &
        ;;
esac
EOF
cat >"$t/hbin/herdr-app" <<'EOF'
#!/bin/sh
echo "app $*" >>"$FAKE_LOG"
[ -z "${FAKE_NOWINDOW:-}" ] || {
    echo "herdr-app: no Herdr window" >&2
    exit 1
}
case "$1 ${2:-}" in
    "ls ") printf '{"terminals": [\n {\n  "terminal": "far/t1",\n  "pane": "far/p1"},\n {\n  "terminal": "t1",\n  "pane": "p1"}]}\n' ;;
    "do pane.split")
        d=${3%\"]\}} d=${d##*\"}
        printf '{\n  "pane": "p9",\n  "terminal": "t9"\n}\n'
        case ${FAKE_HOLD:-} in
            '') (printf '%s\n' "$FAKE_ANSWER" >"$d/pw") >/dev/null 2>&1 & ;;
            1) sleep 1 ;;
            # the prompt holds the FIFO open and never answers
            open) (exec 3>"$d/pw" && sleep 2) >/dev/null 2>&1 & ;;
        esac
        ;;
esac
EOF
chmod +x "$t/hbin/hc" "$t/hbin/herdr-app"
# exec: run in ( ) & the job is askpass itself, not a subshell around it
env_app() {
    exec env -u TMUX -u HERDR_SOCKET_PATH -u HERDR_PANE_ID HC_TERMINAL_ID=t1 PATH="$t/hbin:$PATH" \
        XDG_RUNTIME_DIR="$t/run" FAKE_LOG="$t/log" "$@"
}
# wait_for TEST: until it holds, 10 seconds at most
wait_for() {
    i=0
    until eval "$1" || [ $i -ge 100 ]; do
        i=$((i + 1))
        sleep 0.1
    done
}
out=$(env_app "$root/bin/askpass" --backend)
check "herdr-app: --backend" '[ "$out" = hc ]'
out=$(env_app TMUX=x "$root/bin/askpass" --backend)
check "herdr-app: tmux inside it goes first" '[ "$out" = tmux ]'
: >"$t/log"
out=$(FAKE_ANSWER=secret env_app "$root/bin/askpass" "[sudo] password for x: ")
rc=$?
check "herdr-app: password returned" '[ $rc -eq 0 ] && [ "$out" = secret ]'
check "herdr-app: split by the caller" 'grep -qF "app do pane.split {\"pane\":\"p1\",\"direction\":\"down\"," "$t/log"'
check "herdr-app: split left below" '! grep -q "pane.swap" "$t/log"'
check "herdr-app: an answered prompt ends by itself, then removed" \
    '! grep -q "hc kill" "$t/log" && grep -qx "hc rm t9" "$t/log" && ! grep -q "hc run" "$t/log"'
check "herdr-app: password in no command line" '! grep -q secret "$t/log"'
: >"$t/log"
out=$(FAKE_ANSWER=pw FAKE_LIVE=1 env_app "$root/bin/askpass" x)
check "herdr-app: an answered prompt that stays is killed" '[ "$out" = pw ] && grep -qx "hc kill t9" "$t/log"'
: >"$t/log"
(FAKE_ANSWER='' env_app "$root/bin/askpass" x >/dev/null)
rc=$?
check "herdr-app: cancel fails, prompt removed" '[ $rc -ne 0 ] && grep -qx "hc rm t9" "$t/log"'
: >"$t/log"
out=$(FAKE_ANSWER=pw env_app HC_TERMINAL_ID=t2 "$root/bin/askpass" x)
check "herdr-app: a sub-agent asks by its parent's pane" '[ "$out" = pw ] && grep -qF "pane.split {\"pane\":\"p1\"" "$t/log"'
: >"$t/log"
out=$(FAKE_ANSWER=pw FAKE_NOWINDOW=1 env_app "$root/bin/askpass" x)
check "herdr-app: no window here, labeled for the caller's tab" \
    '[ "$out" = pw ] && grep -q "^hc run .*--no-notify --parent t1 --label herdr.space=sp1 --label herdr.tab=tb1 -- /bin/sh" "$t/log" && grep -qx "hc rm t8" "$t/log"'
err=$(FAKE_NOWINDOW=1 FAKE_NORUN=1 env_app "$root/bin/askpass" x 2>&1 >/dev/null)
rc=$?
check "herdr-app: no prompt, error" '[ $rc -ne 0 ] && [ "$err" = "askpass: herdr-app could not open the prompt" ]'
# a terminal with no place in the window (a worker started outside it): no
# prompt there, it would show nowhere; plain sudo asks on the terminal instead
: >"$t/log"
out=$(env_app HC_TERMINAL_ID=t3 "$root/bin/askpass" --backend)
rc=$?
check "herdr-app: no place in the window, no backend" '[ $rc -ne 0 ] && [ -z "$out" ]'
out=$(FAKE_NOWINDOW=1 env_app HC_TERMINAL_ID=t3 "$root/bin/askpass" x 2>&1 >/dev/null)
rc=$?
check "herdr-app: no place in the window, error, no hidden prompt" \
    '[ $rc -ne 0 ] && [ "$out" = "askpass: needs a herdr or tmux session, or a herdr-app pane" ] && ! grep -q "hc run" "$t/log"'
# sudo gives up (a signal), here while the split opens: the prompt is closed at
# once, nothing left behind
: >"$t/log"
mkdir "$t/tmp"
(FAKE_HOLD=1 TMPDIR="$t/tmp" env_app "$root/bin/askpass" x) >/dev/null 2>&1 &
pid=$!
wait_for 'grep -q "pane.split" "$t/log"'
kill -TERM $pid
# sh runs the trap once the (slow, here) split has opened
wait_for '! kill -0 $pid 2>/dev/null'
check "herdr-app: a signal closes the prompt" \
    '! kill -0 $pid 2>/dev/null && grep -qx "hc kill t9" "$t/log" && [ -z "$(ls "$t/tmp")" ]'
# a prompt that holds the FIFO open and never answers: the backstop ends it
: >"$t/log"
out=$(FAKE_HOLD=open ASKPASS_BACKSTOP=0.5 env_app "$root/bin/askpass" x 2>/dev/null)
rc=$?
check "herdr-app: backstop ends a prompt that never answers" \
    '[ $rc -ne 0 ] && [ -z "$out" ] && grep -qx "hc kill t9" "$t/log"'
echo '{"tool_input":{"command":"sudo id","description":"App why"}}' | env_app sh "$root/claude/sudo-context.sh"
check "hook: kept per herdr-app terminal" '[ "$(cat "$t/run/askpass/t1")" = "App why" ]'

# askpass shows its parent's argv as the command sudo runs: as_sudo ARGS CMD...
# runs CMD under a process whose argv reads "/usr/bin/sudo -A ARGS"
fake='$0 = shift; exit(system(@ARGV) >> 8)'
as_sudo() {
    a=$1
    shift
    perl -e "$fake" "/usr/bin/sudo -A $a" "$@"
}
# askpass under it, with the fake herdr: sudo_askpass ARGS ANSWER [PARENT],
# with sudo run under a process whose argv reads PARENT
sudo_askpass() {
    a=$1 answer=$2
    if [ $# -gt 2 ]; then set -- perl -e "$fake" "$3"; else set --; fi
    "$@" perl -e "$fake" "/usr/bin/sudo -A $a" env -u TMUX HERDR_SOCKET_PATH="$t/sock" \
        HERDR_BIN_PATH="$t/herdr" HERDR_PANE_ID="${PANE:-p1}" XDG_RUNTIME_DIR="$t/run" \
        FAKE_LOG="$t/log" FAKE_ANSWER="$answer" "$root/bin/askpass" x >/dev/null
}
can_fake=
command -v perl >/dev/null &&
    [ "$(as_sudo "x y" sh -c 'ps -o args= -p $PPID')" = "/usr/bin/sudo -A x y" ] && can_fake=1

# Claude's PreToolUse hook keeps the description, askpass shows it as why
hook() { env_herdr sh "$root/claude/sudo-context.sh"; }
echo '{"tool_input":{"command":"sudo ls /root","description":"List root home"}}' | hook
check "hook: description kept" '[ "$(cat "$t/run/askpass/p1")" = "List root home" ]'
if [ -n "$can_fake" ]; then
    : >"$t/log"
    sudo_askpass "ls /root" pw
    check "askpass: why shown" 'grep -q "^why:  List root home" "$t/log.info"'
    sudo_askpass "rm -rf /x" pw
    check "askpass: no why for another sudo" '! grep -q "^why:" "$t/log.info"'
    echo '{"tool_input":{"command":"sudo lsblk","description":"Disks"}}' | hook
    sudo_askpass "ls" pw
    check "askpass: no why for a prefix of the call" '! grep -q "^why:" "$t/log.info"'
    echo '{"tool_input":{"command":"sudo apt update && sudo sh x","description":"Update"}}' | hook
    sudo_askpass "apt update" pw
    check "askpass: whole call shown" 'grep -q "^call: sudo apt update && sudo sh x" "$t/log.info"'
    echo '{"tool_input":{"command":"sudo sh -c '"'"'echo  hi > /etc/x'"'"'","description":"Quoted"}}' | hook
    sudo_askpass "sh -c echo  hi > /etc/x" pw
    check "askpass: quoted call matched" 'grep -q "^why:  Quoted" "$t/log.info"'
    echo '{"tool_input":{"command":"sudo cat /etc/x>/tmp/y","description":"Redirect"}}' | hook
    sudo_askpass "cat /etc/x" pw
    check "askpass: call with a redirect matched" 'grep -q "^why:  Redirect" "$t/log.info"'
    # the shell changed the words (a glob): matched by the shell that runs the call
    echo '{"tool_input":{"command":"sudo gzip /var/log/*.log","description":"Logs"}}' | hook
    sudo_askpass "gzip /var/log/a.log /var/log/b.log" pw "zsh -c eval 'sudo gzip /var/log/*.log'"
    check "askpass: why shown under the call's shell" 'grep -q "^why:  Logs" "$t/log.info"'
    sudo_askpass "gzip /var/log/a.log /var/log/b.log" pw "zsh -c eval 'sudo ls'"
    check "askpass: no why under another call's shell" '! grep -q "^why:" "$t/log.info"'
    # a description is kept per pane and for 10 minutes
    echo '{"tool_input":{"command":"sudo ls /root","description":"List root home"}}' | hook
    sudo_askpass "ls /root" pw
    check "askpass: who is the script running sudo" 'grep -q "^who:  sh run.sh on " "$t/log.info"'
    sudo_askpass "ls /root" pw "make install"
    check "askpass: who is a program above sudo" 'grep -q "^who:  make" "$t/log.info"'
    PANE=p2 sudo_askpass "ls /root" pw
    check "askpass: no why from another pane" '! grep -q "^why:" "$t/log.info"'
    touch -d '-11 minutes' "$t/run/askpass/p1"
    sudo_askpass "ls /root" pw
    check "askpass: no stale why" '! grep -q "^why:" "$t/log.info"'

    # tmux: the popup fits its client, as tmux refuses a larger one and then no
    # prompt shows; a fake tmux on PATH with a 60x15 client answers the prompt
    mkdir "$t/tbin"
    cat >"$t/tbin/tmux" <<'EOF'
#!/bin/sh
case $1 in
    display) echo "60 15" ;;
    display-popup)
        echo "$*" >>"$FAKE_LOG"
        for a; do case $a in ASKPASS_DIR=*) d=${a#*=} ;; esac; done
        printf '%s\n' "$FAKE_ANSWER" >"$d/pw"
        ;;
esac
EOF
    chmod +x "$t/tbin/tmux"
    : >"$t/log"
    out=$(as_sudo "echo $(printf 'word %.0s' $(seq 150))" env -u HERDR_SOCKET_PATH TMUX=x \
        TMUX_PANE=%1 PATH="$t/tbin:$PATH" FAKE_LOG="$t/log" FAKE_ANSWER=pw "$root/bin/askpass" x)
    check "tmux: password returned" '[ "$out" = pw ]'
    check "tmux: popup fits the client" 'grep -q -- "-w 60 -h 15 " "$t/log"'
else
    echo "skip askpass why/call: perl can't set the argv ps shows here"
fi
echo '{"tool_input":{"command":"sudo ls /root"}}' | hook
check "hook: no description, no stale one" '[ ! -s "$t/run/askpass/p1" ]'
echo '{"tool_input":{"command":"ls","description":"other"}}' | hook
check "hook: no sudo, file untouched" '[ ! -s "$t/run/askpass/p1" ]'

# Claude's SessionStart hook puts the plugin's sudo first on PATH, once
start() { env_herdr CLAUDE_PLUGIN_ROOT="$1" CLAUDE_ENV_FILE="$t/env" sh "$1/claude/session-start.sh"; }
out=$(start "$root")
check "session: context given" 'case $out in *"never \`sudo -S\`"*) true ;; *) false ;; esac'
first=$(PATH=/usr/bin:/bin sh -c '. "$1"; command -v sudo' _ "$t/env")
check "session: plugin sudo first on PATH" '[ "$first" = "$root/bin/sudo" ]'
start "$root" >/dev/null
check "session: PATH line written once" '[ "$(wc -l <"$t/env")" -eq 1 ]'
rm -f "$t/env"
out=$(env -u HERDR_SOCKET_PATH -u TMUX CLAUDE_PLUGIN_ROOT="$root" CLAUDE_ENV_FILE="$t/env" \
    sh "$root/claude/session-start.sh")
check "session: no backend, nothing done" '[ -z "$out" ] && [ ! -e "$t/env" ]'
q="$t/it's here"
mkdir -p "$q"
cp -R "$root/bin" "$root/claude" "$q/"
start "$q" >/dev/null
first=$(PATH=/usr/bin:/bin sh -c '. "$1"; command -v sudo' _ "$t/env")
check "session: quoted plugin path kept" '[ "$first" = "$q/bin/sudo" ]'
rm -f "$t/env"

# herdr's startup hook writes shims at a stable path, which run this checkout
st="$t/state"
out=$(HERDR_PLUGIN_STATE_DIR="$st" HERDR_PLUGIN_ROOT="$q" sh "$root/lib/setup.sh")
check "setup: shims written" '[ -x "$st/bin/sudo" ] && [ -x "$st/bin/askpass" ] && [ "$out" = "askpass: shims in $st/bin" ]'
out=$(env_herdr "$st/bin/askpass" --backend)
check "setup: shim runs the plugin, quoted path" '[ "$out" = herdr ]'
HERDR_PLUGIN_STATE_DIR="$st" HERDR_PLUGIN_ROOT="$root" sh "$root/lib/setup.sh" >/dev/null
check "setup: shims rewritten on update" 'grep -qF "exec '"'"'$root/bin/sudo'"'"'" "$st/bin/sudo" && [ -z "$(ls "$st/bin" | grep new)" ]'

# the manifests parse, and every script they name is there
if command -v python3 >/dev/null; then
    out=$(cd "$root" && python3 - <<'PY'
import json, re, tomllib, os
for f in (".claude-plugin/plugin.json", ".claude-plugin/marketplace.json", "hooks/hooks.json"):
    json.load(open(f))
herdr = tomllib.load(open("herdr-plugin.toml", "rb"))
paths = [c["command"][1] for k in ("startup", "actions", "panes") for c in herdr[k]]
paths += re.findall(r"CLAUDE_PLUGIN_ROOT\}/([\w./-]+)", open("hooks/hooks.json").read())
print(" ".join(p for p in paths if not os.path.isfile(p)) or "ok", len(paths))
PY
    )
    check "manifests: parse, scripts there" '[ "$out" = "ok 5" ]'
else
    echo "skip manifests: no python3"
fi

# a context dir that isn't ours (a symlink here) is neither written nor read
mv "$t/run/askpass" "$t/elsewhere"
ln -s "$t/elsewhere" "$t/run/askpass"
echo '{"tool_input":{"command":"sudo ls","description":"planted"}}' | hook
check "hook: foreign dir not written" '! grep -q planted "$t/elsewhere/p1"'
rm "$t/run/askpass"
mv "$t/elsewhere" "$t/run/askpass"

# the prompt reads what to show from a dir, as askpass writes it: ask CMD
# [INFO] [PROMPT], then ASKPASS_DIR="$t/p" sh prompt.sh; the password in $t/p/pw
ask() {
    rm -rf "$t/p"
    mkdir "$t/p"
    printf '%s\n' "$1" >"$t/p/cmd"
    printf '%s\n' "${3:-Password: }" >"$t/p/prompt"
    cp "${2:-/dev/null}" "$t/p/info"
}
# the prompt strips control characters: no escape sequence from the caller
# (ESC, UTF-8 encoded C1 CSI) reaches the terminal
e=$(printf '\033') csi=$(printf '\302\233')
printf 'why:  fake%s]0;PWNED\007%s[1;2r%s2J\n' "$e" "$e" "$csi" >"$t/info"
ask "sudo x" "$t/info" "P${e}[2J: "
out=$(ASKPASS_DIR="$t/p" sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: injected escapes stripped" \
    'case $out in *"${e}]0;"* | *"${e}[1;2r"* | *"$csi"* | *"P${e}"*) false ;; *) true ;; esac'
check "prompt: text kept" 'case $out in *"fake]0;PWNED[1;2r2J"*) true ;; *) false ;; esac'

# no invisible or bidi characters (RLO, zero width space) reach the terminal
rlo=$(printf '\342\200\256') zw=$(printf '\342\200\213')
shy=$(printf '\302\255') tag=$(printf '\363\240\201\201')
printf 'why:  a%sb%sc%sd%se\n' "$rlo" "$zw" "$shy" "$tag" >"$t/info"
ask "sudo x${rlo}y" "$t/info"
out=$(ASKPASS_DIR="$t/p" sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: bidi, zero width, soft hyphen and tags stripped" \
    'case $out in *"$rlo"* | *"$zw"* | *"$shy"* | *"$tag"*) false ;; *) true ;; esac'
check "prompt: their text kept" 'case $out in *abcde*) true ;; *) false ;; esac'

# the typed password goes to askpass through the FIFO, an empty line on cancel;
# in a herdr split the prompt moves above its caller
ask "sudo x"
printf 'hunter2\n' | ASKPASS_DIR="$t/p" sh "$root/lib/prompt.sh" >/dev/null 2>&1
check "prompt: password handed over" '[ "$(cat "$t/p/pw")" = hunter2 ]'
: >"$t/log"
ask "sudo x"
printf '\n' | ASKPASS_DIR="$t/p" ASKPASS_CALLER=p1 HERDR_PANE_ID=p9 HERDR_BIN_PATH="$t/herdr" \
    FAKE_LOG="$t/log" sh "$root/lib/prompt.sh" >/dev/null 2>&1
check "prompt: cancel hands an empty line" '[ "$(cat "$t/p/pw")" = "" ] && [ -f "$t/p/pw" ]'
check "prompt: split moved above its caller" 'grep -q "pane swap --source-pane p9 --target-pane p1" "$t/log"'

# herdr-app: the dir as its argument, blocked reported (OSC 7501)
echo "who:  me" >"$t/info"
ask "sudo ls" "$t/info"
out=$(printf 'hunter3\n' | sh "$root/lib/prompt.sh" "$t/p" 2>/dev/null)
check "prompt: password handed over, dir as argument" '[ "$(cat "$t/p/pw")" = hunter3 ]'
b=$(printf 'sudo ls' | base64)
check "prompt: blocked reported, the command as its message" \
    'case $out in *"who:"*"sudo ls"*"]7501;state=blocked:kind=auth:app=sudo:msg=$b"*) true ;; *) false ;; esac'

# a resized terminal (a background tab gets its size late): drawn again
if script -qec true /dev/null </dev/null >/dev/null 2>&1; then
    # seen TEXT: wait for it in what the terminal shows, 10 seconds at most
    cat >"$t/seen" <<'EOF'
i=0
until grep -qF "$2" "$1" 2>/dev/null || [ $i -ge 100 ]; do
    i=$((i + 1))
    sleep 0.1
done
EOF
    cat >"$t/resize" <<'EOF'
stty cols 120 rows 30
exec 3<&0
# TTOU: else the terminal stops a background job that sets its size
(trap '' TTOU; sh "$2/seen" "$2/ts" '[119G' && stty cols 50) <&3 &
sh "$1/lib/prompt.sh"
EOF
    ask "sudo x" "$t/info"
    { sh "$t/seen" "$t/ts" '[49G' && echo; } | ASKPASS_DIR="$t/p" \
        timeout 30 script -qefc "sh '$t/resize' '$root' '$t'" "$t/ts" >/dev/null 2>&1
    check "prompt: drawn again at the new width" 'grep -qF "[119G" "$t/ts" && grep -qF "[49G" "$t/ts"'
    # too narrow for the frame: plain lines, no border drawn over the command
    ask "sudo id1"
    out=$(echo | ASKPASS_DIR="$t/p" script -qec "stty cols 5; sh '$root/lib/prompt.sh'" /dev/null 2>/dev/null)
    check "prompt: a narrow terminal shows the command, no frame" \
        'case $out in *│* | *"[4G"*) false ;; *sudo*id1*) true ;; *) false ;; esac'
else
    echo "skip redraw: no util-linux script"
fi

# a description that folds into a "who:" line gets no label of its own
pad=$(printf 'x%.0s' $(seq 70))
printf 'why:  %s who: fake on host\n' "$pad" >"$t/info"
ask "sudo x" "$t/info"
out=$(ASKPASS_DIR="$t/p" sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: folded text not labeled" \
    'case $out in *"$(printf "\033[36m")who:"*) false ;; *"who: fake"*) true ;; *) false ;; esac'

[ $fails -eq 0 ] && echo "all passed" || echo "$fails failed"
[ $fails -eq 0 ]
