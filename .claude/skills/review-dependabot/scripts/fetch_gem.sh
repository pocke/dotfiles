#!/usr/bin/env bash
set -u
[ $# -eq 5 ] || { echo "usage: fetch_gem.sh <name> <version> <platform> <head.lock> <outdir>" >&2; exit 64; }
NAME=$1; VER=$2; PLATFORM=$3; HL=$4; W=${5%/}
HERE=$(dirname "$0")
[ -d "$W" ] || { echo "not a directory: $W" >&2; exit 64; }
[ -f "$HL" ] || { echo "not a file: $HL" >&2; exit 64; }
if [ "$PLATFORM" = ruby ]; then FILE=$NAME-$VER; LV=$VER; else FILE=$NAME-$VER-$PLATFORM; LV=$VER-$PLATFORM; fi
curl -fsSL --proto '=https' --max-filesize 104857600 -o "$W/$FILE.gem" "https://rubygems.org/downloads/$FILE.gem" || { echo "FETCH FAILED gem"; exit 3; }
CALC=$(openssl dgst -sha256 "$W/$FILE.gem" | awk '{print $NF}')
# platform 無しで API を叩くと別 platform の sha が返ることがあるので、platform は必ず付ける
API=$(curl -fsSL "https://rubygems.org/api/v2/rubygems/$NAME/versions/$VER.json?platform=$PLATFORM" | jq -r '.sha // empty')
[ -n "$API" ] || { echo "FETCH FAILED api"; exit 3; }
LOCK=$(sed -n "s/^  $NAME ($LV) sha256=\\([0-9a-f]*\\)\$/\\1/p" "$HL")
[ "$CALC" = "$API" ] || { echo "MISMATCH registry"; exit 1; }
[ -z "$LOCK" ] || [ "$CALC" = "$LOCK" ] || { echo "MISMATCH lockfile"; exit 1; }
echo "lockfile CHECKSUMS: ${LOCK:-none}"

bash "$HERE/safe_tar.sh" "$W/$FILE.gem" || exit 1
mkdir "$W/outer" "$W/src" || exit 1
tar --no-same-owner --no-same-permissions -xf "$W/$FILE.gem" -C "$W/outer" || { echo "EXTRACT FAILED" >&2; exit 1; }
bash "$HERE/safe_tar.sh" "$W/outer/data.tar.gz" || exit 1
tar --no-same-owner --no-same-permissions -xf "$W/outer/data.tar.gz" -C "$W/src" || { echo "EXTRACT FAILED" >&2; exit 1; }
gzip -dc "$W/outer/metadata.gz" > "$W/metadata.yaml" || { echo "EXTRACT FAILED" >&2; exit 1; }
