#!/usr/bin/env bash
set -u
[ $# -eq 4 ] || { echo "usage: fetch_npm.sh <package> <version> <head.lock> <outdir>" >&2; exit 64; }
PKG=$1; VER=$2; HL=$3; W=${4%/}
HERE=$(dirname "$0")
[ -d "$W" ] || { echo "not a directory: $W" >&2; exit 64; }
[ -f "$HL" ] || { echo "not a file: $HL" >&2; exit 64; }
ENC=${PKG/\//%2F}
curl -fsSL "https://registry.npmjs.org/$ENC/$VER" > "$W/meta.json" || { echo "FETCH FAILED meta"; exit 3; }
URL=$(jq -r '.dist.tarball // empty' "$W/meta.json"); INTEG=$(jq -r '.dist.integrity // empty' "$W/meta.json")
[ -n "$URL" ] && [ -n "$INTEG" ] || { echo "FETCH FAILED meta"; exit 3; }
curl -fsSL --proto '=https' --max-filesize 104857600 -o "$W/pkg.tgz" "$URL" || { echo "FETCH FAILED tarball"; exit 3; }
CALC="sha512-$(openssl dgst -sha512 -binary "$W/pkg.tgz" | openssl base64 -A)"
# 入れ子の node_modules にある版も拾うため、パスではなく版で引く
LOCK=$(jq -r --arg k "node_modules/$PKG" --arg v "$VER" '[.packages | to_entries[] | select((.key == $k or (.key | endswith("/" + $k))) and .value.version == $v) | .value.integrity] | first // empty' "$HL")
[ "$CALC" = "$INTEG" ] || { echo "MISMATCH registry"; exit 1; }
NOT_FOUND=0
if [ -z "$LOCK" ]; then echo "NOT FOUND in lockfile"; NOT_FOUND=1
elif [ "$CALC" != "$LOCK" ]; then echo "MISMATCH lockfile"; exit 1; fi

bash "$HERE/safe_tar.sh" "$W/pkg.tgz" || exit 1
mkdir "$W/src" || exit 1
tar --no-same-owner --no-same-permissions -xf "$W/pkg.tgz" -C "$W/src" || { echo "EXTRACT FAILED" >&2; exit 1; }
[ "$NOT_FOUND" -eq 0 ] || exit 2
