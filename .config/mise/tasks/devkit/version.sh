#!/bin/sh
# Managed by devkit (github.com/hiqdev/devkit): `devkit update` rewrites it, change the template instead.
#MISE description="the version in $DEVKIT_VERSION_FILE, its first line X.Y.Z, version = \"X.Y.Z\" or __version__ = \"X.Y.Z\""
#MISE hide=true
set -eu
f=${DEVKIT_VERSION_FILE:?devkit.toml sets it}
# the first line holding the version: X.Y.Z alone (VERSION), version = "X.Y.Z" (a TOML manifest) or
# __version__ = "X.Y.Z" (Python); bump.sh changes that line
v=$(sed -n -E 's/^((__version__|version) = "([0-9]+\.[0-9]+\.[0-9]+)"|([0-9]+\.[0-9]+\.[0-9]+))$/\3\4/p' "$f" | head -n 1)
[ -n "$v" ] || { echo "no version line in $f: X.Y.Z, version = \"X.Y.Z\" or __version__ = \"X.Y.Z\"" >&2; exit 1; }
echo "$v"
