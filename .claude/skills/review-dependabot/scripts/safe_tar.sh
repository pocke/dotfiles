#!/usr/bin/env bash
# 使い方: safe_tar.sh <archive>
# tar を読めない、通常ファイルとディレクトリ以外 (symlink・hardlink・FIFO・デバイス)、
# ".." を含むパス、絶対パス、同名の重複があれば exit 1
set -u
unset -f grep find 2>/dev/null
[ $# -eq 1 ] || { echo "usage: safe_tar.sh <archive>" >&2; exit 64; }
v=$(tar -tvf "$1") || { echo "cannot list $1" >&2; exit 1; }
if [ -z "$v" ]; then echo "empty archive $1" >&2; exit 1; fi
if printf '%s\n' "$v" | awk '!/^[-d]/ {bad=1} END {exit !bad}'; then echo "non-regular entry in $1" >&2; exit 1; fi
n=$(tar -tf "$1") || exit 1
if printf '%s\n' "$n" | grep -qE '(^|/)\.\.(/|$)|^/'; then echo "unsafe path in $1" >&2; exit 1; fi
if [ -n "$(printf '%s\n' "$n" | sed 's#^\./##; s#/$##' | sort | uniq -d)" ]; then echo "duplicate entry in $1" >&2; exit 1; fi
