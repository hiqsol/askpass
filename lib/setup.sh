#!/bin/sh
# setup.sh - herdr startup hook and `setup` action: write shims for bin/sudo
# and bin/askpass to $HERDR_PLUGIN_STATE_DIR/bin, a path that stays the same
# across updates (each GitHub install lives in a new directory). Put that dir
# first on PATH
set -e
bin=${HERDR_PLUGIN_STATE_DIR:?}/bin
root=${HERDR_PLUGIN_ROOT:-$(pwd)}
# quoted for the shim: each ' closes, escapes and reopens the quote
q=$(printf '%s' "$root" | sed "s/'/'\\\\''/g")
mkdir -p "$bin"
for f in sudo askpass; do
    printf '#!/bin/sh\nexec '\''%s'\'' "$@"\n' "$q/bin/$f" >"$bin/$f.new"
    chmod 755 "$bin/$f.new"
    mv "$bin/$f.new" "$bin/$f"
done
echo "askpass: shims in $bin"
