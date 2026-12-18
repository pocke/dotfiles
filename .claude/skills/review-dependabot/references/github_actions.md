# github_actions の PR で読む手順

成果物は GitHub のリポジトリそのもの。ハッシュ照合の代わりに、PR が指す参照が本物の upstream のコミットであることを確かめる。

```sh
# PR のタグ参照 (uses: o/r@v1.2.3) の指し先を引く
gh api repos/$O/$R/git/ref/tags/$TAG --jq '.object | "\(.type) \(.sha)"'
# type が tag (annotated tag) なら commit まで辿る
gh api repos/$O/$R/git/tags/$TAG_SHA --jq '.object | "\(.type) \(.sha)"'
# 旧 SHA と新 SHA の差分
gh api repos/$O/$R/compare/$OLD_SHA...$NEW_SHA --jq '.files[] | "\(.status) \(.filename) +\(.additions) -\(.deletions)"'
gh api repos/$O/$R/compare/$OLD_SHA...$NEW_SHA -H 'Accept: application/vnd.github.diff'
```

- PR が SHA で pin している (`uses: o/r@<sha> # v1.2.3`) ときは、その SHA がコメントのタグの現在の指し先と一致することを確かめる。GitHub は fork のコミットも親リポジトリの API で返すので、`commits/<sha>` が取れただけでは upstream のコミットとは言えない。タグの指し先との一致で確かめる
- 差分は `dist/` も読む。`action.yml` の `runs.main` / `runs.pre` / `runs.post` が指すファイルが実際に実行され、`dist/` はビルド済みなのでソースの差分と食い違うことがある。`runs.using` が `composite` なら `runs.steps` の `run:` と `uses:` を読む
- compare API は `files` を 300 件までしか返さず、大きなファイルは `patch` を省く。`.files | length` が 300 か、`patch` の無いファイルがあれば、`git clone --no-checkout` を `mktemp -d` に作って `git --git-dir=<clone>/.git diff <旧> <新>` で読む (clone した先を cwd にしない)。それでも取れなければ、読めなかった範囲としてコメントに書く
- `runs.using` が `docker` で `image: docker://...` を指す action は、image の中身がリポジトリの差分に出ない。「読んでいない範囲」に書いて「条件付き」にする。`uses: o/r/.github/workflows/x.yml@ref` の reusable workflow は workflow ファイルの差分を読む
- タグ参照 (`@v4`) は後から付け替えられるので、レビューした中身と実行時の中身が一致する保証が無い。コメントにそう書き、SHA での pin を勧める。`# v4` のような移動タグのコメントが進んでいて SHA と合わないときは、不一致ではなく「タグが進んだ」と書き、フルバージョンのタグで確かめる
