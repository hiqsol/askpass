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
    "plugin list "*) [ -n "${FAKE_UNLISTED:-}" ] || echo "- hiqsol.askpass (Askpass) enabled [local:x]" ;;
    "plugin pane open")
        [ -z "${FAKE_NOPANE:-}" ] || exit 1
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
        HERDR_BIN_PATH="$t/herdr" HERDR_PANE_ID=p1 XDG_RUNTIME_DIR="$t/run" FAKE_LOG="$t/log" \
        FAKE_ANSWER="$answer" "$root/bin/askpass" x >/dev/null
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
    perl -e "$fake" "/usr/bin/sudo -A ls /root" env -u TMUX HERDR_SOCKET_PATH="$t/sock" \
        HERDR_BIN_PATH="$t/herdr" HERDR_PANE_ID=p2 XDG_RUNTIME_DIR="$t/run" FAKE_LOG="$t/log" \
        FAKE_ANSWER=pw "$root/bin/askpass" x >/dev/null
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
        for a; do case $a in ASKPASS_FIFO=*) fifo=${a#*=} ;; esac; done
        printf '%s\n' "$FAKE_ANSWER" >"$fifo"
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

# the prompt strips control characters: no escape sequence from the caller
# (ESC, UTF-8 encoded C1 CSI) reaches the terminal
e=$(printf '\033') csi=$(printf '\302\233')
printf 'why:  fake%s]0;PWNED\007%s[1;2r%s2J\n' "$e" "$e" "$csi" >"$t/info"
out=$(ASKPASS_INFO="$t/info" ASKPASS_CMD="sudo x" ASKPASS_FIFO="$t/pwout" ASKPASS_PROMPT="P${e}[2J: " \
    sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: injected escapes stripped" \
    'case $out in *"${e}]0;"* | *"${e}[1;2r"* | *"$csi"* | *"P${e}"*) false ;; *) true ;; esac'
check "prompt: text kept" 'case $out in *"fake]0;PWNED[1;2r2J"*) true ;; *) false ;; esac'

# no invisible or bidi characters (RLO, zero width space) reach the terminal
rlo=$(printf '\342\200\256') zw=$(printf '\342\200\213')
shy=$(printf '\302\255') tag=$(printf '\363\240\201\201')
printf 'why:  a%sb%sc%sd%se\n' "$rlo" "$zw" "$shy" "$tag" >"$t/info"
out=$(ASKPASS_INFO="$t/info" ASKPASS_CMD="sudo x${rlo}y" ASKPASS_FIFO="$t/pwout" \
    sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: bidi, zero width, soft hyphen and tags stripped" \
    'case $out in *"$rlo"* | *"$zw"* | *"$shy"* | *"$tag"*) false ;; *) true ;; esac'
check "prompt: their text kept" 'case $out in *abcde*) true ;; *) false ;; esac'

# the typed password goes to askpass through the FIFO, an empty line on cancel;
# in a herdr split the prompt moves above its caller
printf 'hunter2\n' | ASKPASS_FIFO="$t/pwout" sh "$root/lib/prompt.sh" >/dev/null 2>&1
check "prompt: password handed over" '[ "$(cat "$t/pwout")" = hunter2 ]'
: >"$t/log"
printf '\n' | ASKPASS_FIFO="$t/pwout" ASKPASS_CALLER=p1 HERDR_PANE_ID=p9 HERDR_BIN_PATH="$t/herdr" \
    FAKE_LOG="$t/log" sh "$root/lib/prompt.sh" >/dev/null 2>&1
check "prompt: cancel hands an empty line" '[ "$(cat "$t/pwout")" = "" ] && [ -f "$t/pwout" ]'
check "prompt: split moved above its caller" 'grep -q "pane swap --source-pane p9 --target-pane p1" "$t/log"'

# a description that folds into a "who:" line gets no label of its own
pad=$(printf 'x%.0s' $(seq 70))
printf 'why:  %s who: fake on host\n' "$pad" >"$t/info"
out=$(ASKPASS_INFO="$t/info" ASKPASS_CMD="sudo x" ASKPASS_FIFO="$t/pwout" \
    sh "$root/lib/prompt.sh" </dev/null 2>/dev/null)
check "prompt: folded text not labeled" \
    'case $out in *"$(printf "\033[36m")who:"*) false ;; *"who: fake"*) true ;; *) false ;; esac'

[ $fails -eq 0 ] && echo "all passed" || echo "$fails failed"
[ $fails -eq 0 ]
