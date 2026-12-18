#!/usr/bin/env bash
# 使い方: scan_diff.sh <旧版の展開先> <新版の展開先> [<旧版の metadata.yaml> <新版の metadata.yaml>]
# metadata.yaml を渡さないときは npm のパッケージとして扱う
(
  exec 2>&1
  unset -f grep find 2>/dev/null
  export LC_ALL=C
  O=${1%/}; N=${2%/}; OM=${3:-}; NM=${4:-}
  [ -d "$O" ] && [ -d "$N" ] || { echo "SCAN INCOMPLETE: not a directory"; exit 0; }
  T=$(mktemp -d) || { echo "SCAN INCOMPLETE: mktemp failed"; exit 0; }
  trap 'rm -rf "$T"' EXIT
  note() { echo "$*" >> "$T/notes"; }
  show() { awk -v max="$1" 'NR <= max { print } END { if (NR > max) print "(and " NR - max " more)" }'; }

  lst() {
    find "$1" -type f ! -name $'*\n*' ! -name $'*\t*' -print > "$T/raw" || note "find failed in $1"
    PRE="$1/" awk 'BEGIN { pre = ENVIRON["PRE"] } index($0, pre) == 1 { print substr($0, length(pre) + 1) }' "$T/raw" | sort
  }
  lst "$O" > "$T/ol"; lst "$N" > "$T/nl"
  sort -u "$T/ol" "$T/nl" > "$T/all"
  [ -z "$(find "$O" "$N" ! -type f ! -type d -print 2>/dev/null | head -1)" ] || note "non-regular file in the tree"
  nlc=$(find "$O" "$N" \( -name $'*\n*' -o -name $'*\t*' \) -print0 2>/dev/null | tr -cd '\0' | wc -c)
  [ "$nlc" -eq 0 ] || note "$nlc path(s) containing a newline or tab were skipped"

  # ファイルごとに diff を取り、@@FILE の行で区切って 1 本のストリームにする。
  # パス名は diff の出力に入れず (--label)、ここで決めた名前だけを使う
  while IFS= read -r p; do
    o="$O/$p"; n="$N/$p"
    if [ ! -f "$o" ]; then s=A; o=/dev/null
    elif [ ! -f "$n" ]; then s=D; n=/dev/null
    else s=M; fi
    for f in "$o" "$n"; do [ "$f" = /dev/null ] || [ -r "$f" ] || s=U; done
    if [ "$s" = U ]; then printf '@@FILE\tU\t0\t%s\n' "$p"; continue; fi
    if [ "$s" = M ] && cmp -s "$o" "$n"; then continue; fi
    b=0
    for f in "$o" "$n"; do if [ -s "$f" ] && [ "$(tr -cd '\0' < "$f" | head -c1 | wc -c)" -ne 0 ]; then b=1; fi; done
    printf '@@FILE\t%s\t%s\t%s\n' "$s" "$b" "$p"
    [ "$b" = 1 ] || diff -a -u --label old --label new -- "$o" "$n"
  done < "$T/all" > "$T/stream"

  awk -v A="$T/added" -v L="$T/loc" -v F="$T/files" '
    o > 0 || n > 0 {
      c = substr($0, 1, 1)
      if (c == "+") { n--; print substr($0, 2) > A; print p ":" nl > L; nl++; add[p]++ }
      else if (c == "-") { o--; del[p]++ }
      else if (c != "\\") { o--; n--; nl++ }
      next
    }
    /^@@FILE\t/ {
      p = $0; sub(/^@@FILE\t[^\t]*\t[^\t]*\t/, "", p)
      split($0, q, "\t"); st[p] = q[2]; bin[p] = q[3]; order[++cnt] = p
      next
    }
    /^@@ / {
      s = $0; sub(/^@@ -/, "", s); split(s, q, " ")
      split(q[1], ob, ","); nw = q[2]; sub(/^\+/, "", nw); split(nw, nb, ",")
      o = (2 in ob) ? ob[2] : 1; n = (2 in nb) ? nb[2] : 1; nl = nb[1]
      next
    }
    END {
      for (i = 1; i <= cnt; i++) {
        p = order[i]
        printf "%s\t%d\t%d\t%d\t%s\n", st[p], add[p], del[p], bin[p], p > F
      }
    }
  ' "$T/stream"
  touch "$T/added" "$T/loc" "$T/files"
  grep -q '^U' "$T/files" && note "unreadable file(s) were not scanned"

  echo "== files =="
  awk -F'\t' '{ a += $2; d += $3; s[$1]++ }
    END { printf "%d files (added %d, deleted %d, modified %d, unreadable %d), +%d -%d\n", NR, s["A"], s["D"], s["M"], s["U"], a, d }' "$T/files"
  awk -F'\t' '{ print (($1 == "M") ? 1 : 0) "\t" ($2 + $3) "\t" $1 " +" $2 " -" $3 " " $5 }' "$T/files" \
    | sort -t "$(printf '\t')" -k1,1n -k2,2nr | cut -f3- | show 30

  echo "== binary files =="
  awk -F'\t' '$4 == 1 || tolower($5) ~ /[.](so|bundle|dll|dylib|wasm|jar|node|exe|a|o|class|pyc)$/ { print $1 " " $5 }' "$T/files" | show 20

  echo "== install-time files =="
  awk -F'\t' '$5 ~ /(^|\/)ext\// || $5 ~ /(^|\/)(extconf\.rb|rubygems_plugin\.rb|binding\.gyp|build\.rs)$/ || $5 ~ /(^|\/)node_modules\/.*package\.json$/ { print $1 " " $5 }' "$T/files" | show 20
  refs() { # 標準入力のパス一覧を、変更されたファイルと突き合わせる
    awk -F'\t' -v why="$1" 'NR == FNR { want[$0] = 1; next } ($5 in want) { print $1 " " $5 "  (" why ")" }' - "$T/files"
  }

  ext() { awk '/^extensions:/ { if ($0 !~ /^extensions: *(\[ *\])? *$/) print; f = 1; next } f && /^ *- / { print; next } { f = 0 }' "$1"; }
  if [ -f "$OM" ] && [ -f "$NM" ]; then
    if [ "$(ext "$OM")" = "$(ext "$NM")" ]; then echo "gemspec extensions: unchanged ($(ext "$NM" | wc -l) entries)"
    else echo "gemspec extensions changed:"; ext "$OM" | sed 's/^/  old /' | show 10; ext "$NM" | sed 's/^/  new /' | show 10; fi
    ext "$NM" | sed 's/^extensions://' | grep -oE '[A-Za-z0-9_./-]+' | grep -v '^-$' | sed 's#^\./##' | refs "gemspec extension" | show 20
  elif [ -f "$NM" ]; then
    echo "gemspec extensions (no old metadata):"; ext "$NM" | show 10
  fi

  pkgfile() {
    if [ -n "$NM" ]; then echo "$1/package.json"; return; fi
    c=$(find "$1" -mindepth 1 -maxdepth 1 -print 2>/dev/null | wc -l)
    [ "$c" -le 1 ] || note "npm tarball has $c top-level entries (expected one directory)"
    find "$1" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | head -1 | sed 's#$#/package.json#'
  }
  OP=$(pkgfile "$O"); NP=$(pkgfile "$N")
  scripts() {
    [ -f "$1" ] || { echo '{}'; return; }
    jq -c '{preinstall: .scripts.preinstall, install: .scripts.install, postinstall: .scripts.postinstall, prepare: .scripts.prepare, gypfile: .gypfile} | with_entries(select(.value != null))' "$1" 2>/dev/null || echo unparseable
  }
  so=$(scripts "$OP"); sn=$(scripts "$NP")
  if [ "$so" = "$sn" ]; then echo "package.json install scripts: unchanged $(printf '%s' "$sn" | cut -c1-300)"
  else echo "package.json install scripts changed:"; echo "  old $(printf '%s' "$so" | cut -c1-300)"; echo "  new $(printf '%s' "$sn" | cut -c1-300)"; fi
  if [ -f "$NP" ]; then
    rel=${NP#"$N"/}; rel=${rel%package.json}
    jq -r '[.scripts.preinstall, .scripts.install, .scripts.postinstall, .scripts.prepare] | map(select(type == "string")) | .[]' "$NP" 2>/dev/null \
      | grep -oE '[A-Za-z0-9_@./-]+' | sed 's#^\./##' \
      | while IFS= read -r t; do for x in "" .js .cjs .mjs .json /index.js; do echo "$rel$t$x"; done; done \
      | refs "referenced by an install script" | show 20
  fi

  echo "== added-line hits (count; first 5 with content; then locations only) =="
  hits() {
    grep -anE -e "$2" "$T/added" | cut -d: -f1 > "$T/h"
    awk -v inc="$3" -v exc="$4" 'NR == FNR { h[$1] = 1; next }
      (FNR in h) { if (inc != "" && $0 !~ inc) next; if (exc != "" && $0 ~ exc) next; print FNR "\t" $0 }' "$T/h" "$T/loc" > "$T/h2"
    cnt=$(wc -l < "$T/h2")
    echo "$1: $cnt"
    head -5 "$T/h2" | while IFS=$'\t' read -r n l; do
      printf '  %s  %s\n' "$l" "$(sed -n "${n}p" "$T/added" | cut -c1-200)"
    done
    if [ "$cnt" -gt 5 ]; then
      echo "  others: $(tail -n +6 "$T/h2" | head -45 | cut -f2 | paste -sd' ' -)"
      [ "$cnt" -le 50 ] || echo "  (and $((cnt - 50)) more)"
    fi
  }
  DOC='((^|/)(CHANGELOG|NEWS|HISTORY|README|LICENSE|LICENCE)|[.](md|markdown|rdoc|rst|adoc|txt)):[0-9]+$'
  hits "line over 500 chars" '.{501,}' '' ''
  hits "base64-like 200+ chars" '[A-Za-z0-9+/]{200,}' '' ''
  hits "escape sequence run" '(\\x[0-9a-fA-F]{2}){8,}|(\\u[0-9a-fA-F]{4}){8,}|_0x[0-9a-f]{4,}' '' ''
  hits "invisible/PUA unicode" $'\xe2\x80[\x8b-\x8f\xaa-\xae]|\xef\xb8[\x80-\x8f]|\xf3\xa0[\x84-\x87]|\xee[\x80-\xbf][\x80-\xbf]|\xef[\x80-\xa3][\x80-\xbf]' '' ''
  KW='\b(eval|exec|execSync|execFile|system|spawn|spawnSync|popen[0-9]*|curl|wget|atob)\b|(instance|class|module)_eval|child_process|Net::HTTP|open-uri|Open3|URI\.open|Kernel\.open|fetch\(|https?([^[:alnum:]]{1,2})?\.(request|get)|XMLHttpRequest|[Ss]ocket|net\.connect|\bdns\b|\bvm\.|process\.binding|Function\(|(require|import)\([[:alpha:]_$`]|%x[^[:alnum:][:space:]]'
  CR='process\.env|ENV\[|homedir|[.]npmrc|[.]ssh|[.]aws|_TOKEN|_KEY\b|credentials'
  hits "network/exec/dynamic load keyword" "$KW" '' "$DOC"
  hits "credential/env access" "$CR" '' "$DOC"
  hits "keyword/credential in doc-named files" "$KW|$CR" "$DOC" ''
  hits "backtick (ruby only)" '`' '([.](rb|gemspec|rake|ru|erb)|(Rakefile|Gemfile)|(^|/)(exe|bin)/[^.]*):[0-9]+$' ''

  meta() { awk '/^(files|test_files):/ { skip = 1; next } skip && /^ *- / { next } { skip = 0; print }' "$1"; }
  showdiff() {
    diff -u --label old --label new -- "$1" "$2" | tail -n +3 > "$T/sd"
    tot=$(wc -l < "$T/sd"); head -150 "$T/sd"
    [ "$tot" -le 150 ] || echo "(truncated: $((tot - 150)) more lines)"
  }
  if [ -f "$OM" ] || [ -f "$NM" ]; then
    [ -f "$OM" ] && meta "$OM" > "$T/mo" || : > "$T/mo"; [ -f "$NM" ] && meta "$NM" > "$T/mn" || : > "$T/mn"
    echo "== metadata.yaml diff (files / test_files lists excluded; up to 150 lines) =="; showdiff "$T/mo" "$T/mn"
  fi
  if [ -f "$OP" ] || [ -f "$NP" ]; then
    [ -f "$OP" ] && a=$OP || a=/dev/null; [ -f "$NP" ] && b=$NP || b=/dev/null
    echo "== package.json diff (up to 150 lines) =="; showdiff "$a" "$b"
  fi

  echo "== scan status =="
  if [ -s "$T/notes" ]; then sed 's/^/SCAN INCOMPLETE: /' "$T/notes"; else echo complete; fi
) | LC_ALL=C tr -c '[:print:]\n\t' '?'
