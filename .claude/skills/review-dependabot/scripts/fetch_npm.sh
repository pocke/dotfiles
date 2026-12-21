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
# 各 lock_integrity_* は、<pkg>@<ver> に当たったエントリごとに integrity を 1 行で出す (integrity が無いエントリは -)。
# <pkg> の install パスに別名で入っている別パッケージ (npm alias) は `ALIAS in lockfile: <場所> -> <実名>@<版>` を出す
lock_integrity_npm() {
  jq -r --arg p "$PKG" --arg v "$VER" '
    .packages | to_entries[]
    | select(.value | type == "object")
    | select(.key | test("(^|/)node_modules/"))
    | (.value.name // (.key | sub("^.*node_modules/"; ""))) as $real
    | ((.key == "node_modules/" + $p) or (.key | endswith("/node_modules/" + $p))) as $path
    | if $real == $p and .value.version == $v then ((.value.integrity // "") | if . == "" then "-" else . end)
      elif $path and $real != $p then "ALIAS in lockfile: \(.key) -> \($real)@\(.value.version // "?")"
      else empty end' "$HL" 2>/dev/null
}

# yarn v1: ヘッダ行 (a@^1, "b@^2":) の spec が <pkg>@<range> または <alias>@npm:<pkg>@<range> で、version が一致するブロック
lock_integrity_yarn1() {
  PKG=$PKG VER=$VER awk '
    function name_of(s,   j) { for (j = length(s); j > 1; j--) if (substr(s, j, 1) == "@") return substr(s, 1, j - 1); return s }
    function flush() {
      if (hit && ver == v) print (integ == "" ? "-" : integ)
      if (alias != "") print "ALIAS in lockfile: " alias " -> " real "@" ver
      hit = 0; alias = ""; real = ""; ver = ""; integ = ""
    }
    BEGIN { p = ENVIRON["PKG"]; v = ENVIRON["VER"] }
    /^[^ #].*:$/ {
      flush()
      h = $0; sub(/:$/, "", h); n = split(h, specs, /, */)
      for (i = 1; i <= n; i++) {
        sp = specs[i]; gsub(/"/, "", sp)
        al = index(sp, "@npm:")
        if (al > 1) {
          target = name_of(substr(sp, al + 5))
          if (target == p) hit = 1
          else if (substr(sp, 1, al - 1) == p) { alias = sp; real = target }
        } else if (name_of(sp) == p) hit = 1
      }
      next
    }
    /^$/ { flush(); next }
    /^  version / { ver = $2; gsub(/"/, "", ver); next }
    /^  integrity / { integ = $0; sub(/^  integrity +/, "", integ); gsub(/"/, "", integ); next }
    END { flush() }
  ' "$HL"
}

# pnpm: packages: 節の <pkg>@<ver> (v9) または /<pkg>@<ver> (v6)。peer 依存の接尾辞 (...) は除く。キーは実名なので alias は検出しない
lock_integrity_pnpm() {
  PKG=$PKG VER=$VER awk '
    function flush() { if (hit && !done) print "-"; hit = 0; done = 0 }
    BEGIN { want = ENVIRON["PKG"] "@" ENVIRON["VER"] }
    /^[^ #]/ { flush(); sec = $0; next }
    sec != "packages:" { next }
    /^  [^ ].*:$/ {
      flush()
      k = $0; sub(/^  /, "", k); sub(/:$/, "", k); gsub(/["'"'"']/, "", k)
      sub(/^\//, "", k); sub(/\(.*$/, "", k)
      hit = (k == want)
      next
    }
    hit && /^    resolution:/ {
      if (match($0, /^    resolution: *\{ *integrity: +[^,}]+/)) {
        i = substr($0, RSTART, RLENGTH); sub(/^    resolution: *\{ *integrity: +/, "", i); sub(/ +$/, "", i); gsub(/["'"'"']/, "", i)
        print (i == "" ? "-" : i); done = 1
      }
    }
    END { flush() }
  ' "$HL"
}

LOCKS=""; NO_HASH_MSG="NOT FOUND in lockfile"
if jq -e '.packages' "$HL" >/dev/null 2>&1; then
  LOCKS=$(lock_integrity_npm) || { echo "lockfile parse failed" >&2; exit 1; }
elif grep -q '^__metadata:' "$HL"; then
  NO_HASH_MSG="NO TARBALL HASH in lockfile (yarn berry)"
elif grep -q '^lockfileVersion:' "$HL"; then
  LOCKS=$(lock_integrity_pnpm)
elif grep -q '^# yarn lockfile v1' "$HL"; then
  LOCKS=$(lock_integrity_yarn1)
fi
[ "$CALC" = "$INTEG" ] || { echo "MISMATCH registry"; exit 1; }

# integrity は空白区切りで複数のトークンを持てる。ssri は最も強いアルゴリズムのどれか 1 つが一致すれば受け入れるので、sha512 は全部が計算値と一致していなければならない
NOT_FOUND=0; HITS=0
if [ -n "$LOCKS" ]; then
  set -f
  while IFS= read -r line; do
    case $line in
      "ALIAS in lockfile: "*) echo "$line"; NOT_FOUND=1; continue ;;
    esac
    HITS=$((HITS + 1))
    n512=0
    if [ "$line" != "-" ]; then
      for t in $line; do
        case $t in
          sha512-*) n512=$((n512 + 1)); [ "$t" = "$CALC" ] || { echo "MISMATCH lockfile"; exit 1; } ;;
          sha1-* | sha256-* | sha384-*) ;;
          *) echo "MISMATCH lockfile"; exit 1 ;;
        esac
      done
    fi
    if [ "$n512" -eq 0 ]; then NOT_FOUND=1; NO_HASH_MSG="NO COMPARABLE HASH in lockfile"; fi
  done <<< "$LOCKS"
  set +f
fi
if [ "$HITS" -eq 0 ]; then echo "$NO_HASH_MSG"; NOT_FOUND=1
elif [ "$NOT_FOUND" -ne 0 ] && [ "$NO_HASH_MSG" = "NO COMPARABLE HASH in lockfile" ]; then echo "$NO_HASH_MSG"; fi

bash "$HERE/safe_tar.sh" "$W/pkg.tgz" || exit 1
mkdir "$W/src" || exit 1
tar --no-same-owner --no-same-permissions -xf "$W/pkg.tgz" -C "$W/src" || { echo "EXTRACT FAILED" >&2; exit 1; }
[ "$NOT_FOUND" -eq 0 ] || exit 2
