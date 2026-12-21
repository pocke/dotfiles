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
# 各 lock_integrity_* は、<pkg>@<ver> に当たったエントリごとに 1 行を、タグを付けて出す。lockfile の値がタグを偽装できないよう、値はタブ・改行を含まないものだけを出す
#   I<TAB><integrity> / N (integrity 無し) / X (integrity が不正な値、または `node_modules/` 配下のいずれかのエントリの link が true / false / null 以外) / A<TAB><場所><TAB><実名>@<版> (<pkg> の install パスを別名で占める別パッケージ。npm alias) / L<TAB><場所><TAB><resolved> (<pkg> の install パスが link で別のディレクトリを指す)
lock_integrity_npm() {
  jq -r --arg p "$PKG" --arg v "$VER" '
    def ok: type == "string" and test("\\A[A-Za-z0-9@._~/+-]+\\z");
    def safe: if ok then . else "(invalid)" end;
    .packages | to_entries[]
    | select(.value | type == "object")
    | select(.key | test("(^|/)node_modules/"))
    | ((.value.name | if . == "" or . == 0 then null else . end) // (.key | sub("^.*node_modules/"; ""))) as $real
    | ((.key == "node_modules/" + $p) or (.key | endswith("/node_modules/" + $p))) as $path
    | .value.link as $link
    | if $link != null and $link != false and $link != true then "X"
      elif $path and $link == true then
        "L\t\(.key | safe)\t\(.value.resolved | if . == null then "?" else safe end)"
      elif $real == $p and .value.version == $v then
        (.value.integrity) as $i
        | if $i == null or $i == "" then "N"
          elif ($i | type) == "string" and ($i | test("[\t\n\r]") | not) then "I\t\($i)"
          else "X" end
      elif $path and $real != $p then
        "A\t\(.key | safe)\t\($real | safe)@\(.value.version | if . == null then "?" else safe end)"
      else empty end' "$HL" 2>/dev/null
}

# yarn v1: ヘッダ行 (a@^1, "b@^2":) の spec が <pkg>@<range> または <alias>@npm:<pkg>@<range> で、version が一致するブロック
lock_integrity_yarn1() {
  PKG=$PKG VER=$VER awk '
    function name_of(s,   b, k) { b = (substr(s, 1, 1) == "@") ? 1 : 0; k = index(substr(s, b + 1), "@"); return k ? substr(s, 1, b + k - 1) : s }
    function safe(s) { return (s ~ /^[A-Za-z0-9@._~\/+:^<>=|*? -]+$/) ? s : "(invalid)" }
    function flush() {
      if (hit && ver == v) { if (integ == "") print "N"; else if (integ ~ /[\t\r]/) print "X"; else print "I\t" integ }
      if (alias != "") print "A\t" safe(alias) "\t" safe(real) "@" safe(ver)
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
    function flush() { if (hit && !done) print "N"; hit = 0; done = 0 }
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
        if (i == "") print "N"; else if (i ~ /[\t\r]/) print "X"; else print "I\t" i
        done = 1
      }
    }
    END { flush() }
  ' "$HL"
}

[ "$CALC" = "$INTEG" ] || { echo "MISMATCH registry"; exit 1; }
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

# integrity は空白区切りで複数のトークンを持てる。ssri は最も強いアルゴリズムのどれか 1 つが一致すれば受け入れるので、sha512 は全部が計算値と一致していなければならない
TOKEN_RE='^(sha1|sha256|sha384|sha512)-[A-Za-z0-9+/]+={0,2}$'
NOT_FOUND=0; HITS=0; NO_COMPARABLE=0
if [ -n "$LOCKS" ]; then
  set -f
  while IFS=$'\t' read -r tag a b; do
    case $tag in
      A) echo "ALIAS in lockfile: $a -> $b"; NOT_FOUND=1; continue ;;
      L) echo "LINK in lockfile: $a -> $b"; NOT_FOUND=1; continue ;;
      N) HITS=$((HITS + 1)); NO_COMPARABLE=1; continue ;;
      I) [ -z "$b" ] || { echo "MISMATCH lockfile"; exit 1; } ;;
      *) echo "MISMATCH lockfile"; exit 1 ;;
    esac
    HITS=$((HITS + 1))
    n512=0
    for t in $a; do
      [[ $t =~ $TOKEN_RE ]] || { echo "MISMATCH lockfile"; exit 1; }
      case $t in
        sha512-*) n512=$((n512 + 1)); [ "$t" = "$CALC" ] || { echo "MISMATCH lockfile"; exit 1; } ;;
      esac
    done
    [ "$n512" -gt 0 ] || NO_COMPARABLE=1
  done <<< "$LOCKS"
  set +f
fi
if [ "$HITS" -eq 0 ]; then echo "$NO_HASH_MSG"; NOT_FOUND=1
elif [ "$NO_COMPARABLE" -ne 0 ]; then echo "NO COMPARABLE HASH in lockfile"; NOT_FOUND=1; fi

bash "$HERE/safe_tar.sh" "$W/pkg.tgz" || exit 1
mkdir "$W/src" || exit 1
tar --no-same-owner --no-same-permissions -xf "$W/pkg.tgz" -C "$W/src" || { echo "EXTRACT FAILED" >&2; exit 1; }
[ "$NOT_FOUND" -eq 0 ] || exit 2
