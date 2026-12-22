#!/bin/sh
# tests/e2e.sh - askpass end to end with the real sudo: a test user whose sudo
# wants a password, the password typed into a (fake) herdr split or a real
# tmux popup, bin/sudo picked from PATH as a shell, Claude or herdr's shims
# put it there. Changes the system (a user, a sudoers file, tmux installed):
# runs in CI, with passwordless sudo, or with ASKPASS_E2E=1; mise run e2e runs
# it in a container
# shellcheck disable=SC2016,SC2034 # check() evals its quoted test later
set -u
if [ -z "${ASKPASS_E2E:-${CI:-}}" ]; then
    echo "skip e2e: it adds a user and a sudoers file; CI runs it, so does mise run e2e"
    exit 0
fi
# no terminal to type a password into, as a coding agent has none
exec </dev/null
root=$(cd "$(dirname "$0")/.." && pwd)
fails=0
ok() { printf 'ok   %s\n' "$1"; }
fail() {
    printf 'FAIL %s\n' "$1"
    fails=$((fails + 1))
}
# check NAME TEST: a failure shows $out, what the test looked at
check() {
    if eval "$2"; then
        ok "$1"
    else
        fail "$1"
        printf '%s\n' "${out:-}" | sed 's/^/     out: /'
    fi
}
admin() { sudo -n "$@"; }
admin true || {
    echo "e2e: needs passwordless sudo to set up" >&2
    exit 1
}
for tool in tmux script perl jq; do
    command -v $tool >/dev/null && continue
    command -v apt-get >/dev/null || {
        echo "e2e: needs $tool" >&2
        exit 1
    }
    admin apt-get update -qq >/dev/null
    admin env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tmux util-linux perl jq >/dev/null
    break
done

# the user, its password and a sudo rule that asks for it
u=askpass-e2e
pw=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
d=/home/$u/t
w=
cleanup() {
    admin pkill -u $u >/dev/null 2>&1
    admin userdel -r $u >/dev/null 2>&1
    admin rm -f /etc/sudoers.d/askpass-e2e
    [ -z "$w" ] || admin rm -rf "$w"
}
cleanup
trap cleanup EXIT
w=$(mktemp -d /tmp/askpass-e2e.XXXXXX)
admin useradd -m -s /bin/sh $u
printf '%s:%s\n' $u "$pw" | admin chpasswd
printf '%s ALL=(ALL) ALL\nDefaults:%s !lecture\n' $u $u >"$w/sudoers"
admin visudo -qcf "$w/sudoers" >/dev/null && admin install -m 440 "$w/sudoers" /etc/sudoers.d/askpass-e2e

# a copy of the plugin the user can read, with a fake herdr that logs its
# calls and types $FAKE_ANSWER into the prompt (the real one is a TUI)
mkdir -p "$w/p" "$w/fake" "$w/planted"
cp -R "$root/bin" "$root/lib" "$root/claude" "$w/p/"
cat >"$w/fake/herdr" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE_LOG"
case "$1 $2 $3" in
    "plugin list "*) echo "- hiqsol.askpass (Askpass) enabled [local:x]" ;;
    "plugin pane open")
        for a; do case $a in ASKPASS_DIR=*) d=${a#*=} ;; esac; done
        cp "$d/info" "$FAKE_LOG.info"
        cp "$d/cmd" "$FAKE_LOG.cmd"
        (printf '%s\n' "$FAKE_ANSWER" >"$d/pw") >/dev/null 2>&1 &
        echo '{"result":{"pane":{"pane_id":"p9"}}}'
        ;;
esac
EOF
# a sudo planted earlier on PATH than the real one: not setuid, never run
printf '#!/bin/sh\necho planted >>"$FAKE_LOG"\n' >"$w/planted/sudo"
chmod -R a+rX "$w"
chmod 755 "$w/fake/herdr" "$w/planted/sudo"
admin install -d -o $u -m 700 $d $d/run

# as_user [VAR=VALUE...] CMD...: as the test user, in a herdr pane (fake),
# with no terminal and the plugin's bin first on PATH, as a herdr pane has it
as_user() {
    admin -u $u env -i HOME=/home/$u USER=$u LOGNAME=$u LANG=C.UTF-8 \
        PATH="$w/p/bin:$w/planted:/usr/bin:/bin" HERDR_SOCKET_PATH=$d/sock \
        HERDR_BIN_PATH="$w/fake/herdr" HERDR_PANE_ID=p1 XDG_RUNTIME_DIR=$d/run \
        FAKE_LOG=$d/log FAKE_ANSWER="$pw" "$@"
}
log() { admin cat $d/log 2>/dev/null; }
info() { admin cat $d/log.info 2>/dev/null; }
reset() { admin rm -f $d/log $d/log.info $d/log.cmd; }
prompts() { log | grep -c "plugin pane open"; }

reset
out=$(as_user setsid -w sudo -k id -u 2>&1)
check "herdr: sudo runs with the password typed" '[ "$out" = 0 ]'
check "herdr: asked once, in a split by the caller" \
    '[ "$(prompts)" = 1 ] && log | grep -q -- "--placement split --target-pane p1"'
check "herdr: split marked blocked and closed" \
    'log | grep -q "report-agent p9 .* --state blocked" && log | grep -q "pane close p9"'
check "herdr: the real sudo, not the planted one" '! log | grep -q planted'
check "herdr: the command shown" '[ "$(admin cat $d/log.cmd)" = "sudo -k id -u" ]'

reset
out=$(as_user FAKE_ANSWER=wrong setsid -w sudo -k id -u 2>&1)
rc=$?
check "herdr: wrong password refused, asked again" \
    '[ $rc -ne 0 ] && [ "$(prompts)" -ge 2 ] && case $out in *0) false ;; *) true ;; esac'

reset
out=$(as_user FAKE_ANSWER= setsid -w sudo -k id -u 2>&1)
rc=$?
check "herdr: cancel runs nothing" '[ $rc -ne 0 ] && case $out in *0) false ;; *) true ;; esac'

reset
out=$(as_user setsid -w sudo -k -u root sh -c 'id -u; echo "$1"' _ arg 2>&1)
check "herdr: options and arguments passed on" '[ "$out" = "0
arg" ]'

reset
out=$(printf '%s\n' "$pw" | admin -u $u env -i PATH="$w/p/bin:/usr/bin:/bin" \
    HERDR_SOCKET_PATH=$d/sock HERDR_BIN_PATH="$w/fake/herdr" HERDR_PANE_ID=p1 \
    FAKE_LOG=$d/log setsid -w sudo -S -k -p '' id -u 2>/dev/null)
# (stdout only: some sudo ends its empty -p prompt with a newline on stderr)
check "sudo -S: password from stdin, no prompt" '[ "$out" = 0 ] && [ "$(prompts)" = 0 ]'

out=$(as_user env -u HERDR_SOCKET_PATH setsid -w sudo -k id -u 2>&1)
rc=$?
check "no herdr, tmux or terminal: refused, said why" \
    '[ $rc -ne 0 ] && case $out in *"askpass: needs a herdr or tmux session, or a herdr-app pane"*) true ;; *) false ;; esac'

# Claude: its PreToolUse hook keeps the description, sudo asks with it as why;
# the SessionStart hook's PATH line puts bin/sudo before the system's
reset
call='sudo -k id -u'
printf '{"tool_input":{"command":"%s","description":"Who am I as root"}}' "$call" |
    as_user sh "$w/p/claude/sudo-context.sh"
as_user CLAUDE_PLUGIN_ROOT="$w/p" CLAUDE_ENV_FILE=$d/env sh "$w/p/claude/session-start.sh" >/dev/null
out=$(as_user PATH=/usr/bin:/bin setsid -w sh -c '. "$1"; command -v sudo; eval "$2"' _ $d/env "$call" 2>&1)
check "claude: plugin sudo first on PATH" '[ "$out" = "$w/p/bin/sudo
0" ]'
check "claude: description shown as why" 'info | grep -q "^why:  Who am I as root"'

# herdr: the startup hook's shims at a stable path run the plugin
reset
as_user HERDR_PLUGIN_STATE_DIR=$d/state HERDR_PLUGIN_ROOT="$w/p" sh "$w/p/lib/setup.sh" >/dev/null
out=$(as_user PATH=$d/state/bin:/usr/bin:/bin setsid -w sh -c 'command -v sudo; sudo -k id -u' 2>&1)
check "herdr shims: sudo through the plugin" '[ "$out" = "$d/state/bin/sudo
0" ] && [ "$(prompts)" = 1 ]'

# bin/sudo against a fake setuid sudo that prints what it gets: -A unless
# sudo is to read the password itself (-S) or only to drop the cached one (-k)
admin install -d "$w/real"
printf '#!/bin/sh\necho "$*"\n' >"$w/real.sh"
admin install -o root -m 4755 "$w/real.sh" "$w/real/sudo"
args() {
    env -i PATH="$w/p/bin:$w/planted:$w/real:/usr/bin:/bin" HERDR_SOCKET_PATH=x \
        FAKE_LOG=/dev/null setsid -w sudo "$@" </dev/null
}
check "bin/sudo: -A added" '[ "$(args ls -l)" = "-A ls -l" ]'
check "bin/sudo: option argument skipped" '[ "$(args -u root ls -S)" = "-A -u root ls -S" ]'
check "bin/sudo: -c's argument skipped" '[ "$(args -c S ls)" = "-A -c S ls" ]'
check "bin/sudo: -S kept as is" '[ "$(args -S ls)" = "-S ls" ]'
check "bin/sudo: bundled -S kept as is" '[ "$(args -kS ls)" = "-kS ls" ]'
check "bin/sudo: --stdin kept as is" '[ "$(args --stdin ls)" = "--stdin ls" ]'
check "bin/sudo: -k alone kept as is" '[ "$(args -k)" = "-k" ]'
check "bin/sudo: after --, all the command's" '[ "$(args -- ls -S)" = "-A -- ls -S" ]'
out=$(script -qec "env -i PATH='$w/p/bin:$w/real:/usr/bin:/bin' TERM=dumb sudo ls" /dev/null </dev/null | tr -d '\r')
check "bin/sudo: no herdr or tmux, a terminal: plain sudo" '[ "$out" = ls ]'

# tmux, for real: a 60x15 client, the popup fits it (tmux refuses a larger
# one), the password typed into the client's terminal reaches sudo
cat >"$w/tmux.sh" <<'EOF'
#!/bin/sh
# as the test user: tmux.sh PASSWORD DIR
pw=$1 d=$2
T="tmux -L e2e -f /dev/null"
rm -f "$d/in" "$d/out"
mkfifo "$d/in"
sleep 60 >"$d/in" &
hold=$!
$T new-session -d -s a -x 60 -y 15 sh
script -qfec "stty rows 15 cols 60; $T attach -t a" /dev/null <"$d/in" >/dev/null 2>&1 &
wait_for() {
    i=0
    while ! eval "$1"; do
        i=$((i + 1))
        [ $i -lt 100 ] || return 1
        sleep 0.1
    done
}
wait_for '[ -n "$($T list-clients)" ]'
long=$(printf 'word%.0s ' $(seq 60))
$T send-keys -t a "sudo -k sh -c 'id -u' '$long' >$d/out 2>&1; echo rc=\$? >>$d/out" Enter
wait_for 'pgrep -u "$(id -u)" -f lib/prompt.sh >/dev/null' || echo "no popup"
sleep 0.5
printf '%s\r' "$pw" >"$d/in"
wait_for 'grep -q rc= "$d/out" 2>/dev/null' || echo "no answer"
cat "$d/out"
kill $hold
$T kill-server
EOF
chmod a+r "$w/tmux.sh"
out=$(admin -u $u env -i HOME=/home/$u USER=$u LANG=C.UTF-8 TERM=xterm \
    PATH="$w/p/bin:/usr/bin:/bin" XDG_RUNTIME_DIR=$d/run sh "$w/tmux.sh" "$pw" $d 2>&1)
check "tmux: password typed into the popup, sudo runs" '[ "$out" = "0
rc=0" ]'

[ $fails -eq 0 ] && echo "e2e: all passed" || echo "e2e: $fails failed"
[ $fails -eq 0 ]
