#!/bin/bash
set -euo pipefail

repo="${1:?usage: dotfiles-autoupdate.sh <repo-path>}"
export GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0

# coi コンテナは <repo>/.git/config と .git/commondir を書き換えられる。
# core.fsmonitor、core.hooksPath、filter.*.smudge などを置かれると、git を呼んだ時点でホストでコマンドが実行される。
# 許可したキー以外を含む config は読まない。
if [ ! -d "$repo/.git" ] || [ -L "$repo/.git" ] || [ -e "$repo/.git/commondir" ]; then
  echo "error: $repo/.git is not a plain git directory" >&2
  exit 1
fi
unexpected="$(command git config --file "$repo/.git/config" --name-only --list |
  grep -Ev '^(core\.(repositoryformatversion|filemode|bare|logallrefupdates|ignorecase|precomposeunicode|symlinks)|remote\.origin\.(url|fetch)|branch\..+\.(remote|merge))$' || true)"
if [ -n "$unexpected" ]; then
  echo "error: unexpected keys in $repo/.git/config: $(echo "$unexpected" | tr '\n' ' ')" >&2
  exit 1
fi

# 上の検査と git の読み込みの間に config を差し替える競合は防げない。fsmonitor、hooksPath、credential helper、ext プロトコルだけは -c で config によらず無効にする
git() {
  command git -c core.hooksPath=/dev/null -c core.fsmonitor=false -c credential.helper= -c protocol.ext.allow=never \
    -C "$repo" "$@"
}

git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch --quiet origin master

branch="$(git symbolic-ref --quiet --short HEAD || true)"
if [ -n "$branch" ] && [ "$branch" != master ]; then
  echo "skip: on branch $branch"
  exit 0
fi

# rebase と bisect の最中は HEAD が detached になるので、detached かどうかだけでは途中の作業を見分けられない
for name in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
  if [ -e "$repo/.git/$name" ]; then
    echo "skip: $name exists (operation in progress)"
    exit 0
  fi
done

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "skip: uncommitted changes in tracked files"
  exit 0
fi

head="$(git rev-parse HEAD)"
target="$(git rev-parse refs/remotes/origin/master)"

[ "$head" != "$target" ] || exit 0

if ! git merge-base --is-ancestor "$head" "$target"; then
  echo "skip: HEAD ${head:0:7} is not an ancestor of origin/master"
  exit 0
fi

if [ -n "$branch" ]; then
  git merge --quiet --ff-only refs/remotes/origin/master
else
  git switch --quiet --detach refs/remotes/origin/master
fi
echo "updated: ${head:0:7} -> ${target:0:7}"
