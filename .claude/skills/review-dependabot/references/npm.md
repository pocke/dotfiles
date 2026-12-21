# npm の PR で読む補足

手順 4 の `fetch_npm.sh` と、手順 5・6 の npm 固有の説明。

## 照合

`fetch_npm.sh` は、registry の `dist.integrity`、取得した tarball から計算した値、lockfile の integrity の 3 つを比べる。lockfile の種類は中身で判定し、次の値を読む。

- `package-lock.json`: `.packages` のうち、実名 (`name` があればそれ、無ければキーの最後の `node_modules/` より後ろ) が `<pkg>` で `version` が一致するエントリの `integrity`
- yarn v1 の `yarn.lock`: ヘッダ行の spec に `<pkg>@<range>` か `<alias>@npm:<pkg>@<range>` を含み、`version` が一致するブロックの `integrity`
- `pnpm-lock.yaml`: `packages:` 節の `<pkg>@<version>` (v6 は `/<pkg>@<version>`) の `resolution` の `integrity`
- yarn berry の `yarn.lock` (`__metadata:` がある): `checksum` は tarball ではなく yarn のキャッシュ zip のハッシュなので、比べない

`<pkg>@<version>` に当たるエントリが複数あるときは (yarn v1 は range ごとにブロックが分かれ、pnpm は peer 依存ごと、npm は入れ子ごと、alias ごとにエントリができる)、全部の integrity を計算値と比べる。1 つでも違えば `MISMATCH lockfile` (exit 1)。integrity は空白区切りで複数のトークンを持てるので、`sha512-` のトークンは全部が計算値と一致していなければ `MISMATCH lockfile` (exit 1) になる。どのトークンも `^(sha1|sha256|sha384|sha512)-[A-Za-z0-9+/]+={0,2}$` の形でなければ (別のアルゴリズム、形式違反、integrity が文字列でない値を含む) `MISMATCH lockfile` になる。形の正しい `sha1-` / `sha256-` / `sha384-` のトークンは、`sha512-` があるとき無視する。`sha512-` が無いエントリ (`sha1-` のみ、integrity 無し) は比べられない。

3 つが一致すれば、lockfile が指す tarball を確認できている。

exit 2 (`NOT FOUND in lockfile`、`NO COMPARABLE HASH in lockfile`、`NO TARBALL HASH in lockfile (yarn berry)`) は不一致ではない。lockfile 側のハッシュを取れなかっただけで、registry の値と計算値は一致している。berry のほか、lockfileVersion 1 の `package-lock.json` (`.packages` が無い)、pnpm の lockfileVersion 5.x (キーが `/<pkg>/<version>`)、`sha1-` だけの integrity、integrity の無いエントリ、bundled dependency で起きる。`ALIAS in lockfile` も exit 2 で、ハッシュは取れていても別名で別パッケージが入っているので、下の ALIAS の扱いに従う。bundled dependency は親パッケージの tarball に入っているので、親の差分で読む。`ALIAS in lockfile` と `LINK in lockfile` 以外の exit 2 では判定を下げず、次の 2 点を確かめる。

1. `<pkg>@<version>` に当たった lockfile のエントリすべてが、レビューした tarball を npm の公開 registry から取る形になっている
   - npm と yarn v1: `resolved` から `#` 以降を除いた URL が、`$W/meta.json` の `.dist.tarball` と一致する (yarn v1 の `registry.yarnpkg.com` は `registry.npmjs.org` に読み替える)。ホスト名だけ合っていても、同じホストの別パッケージの tarball を指せるので、ホストでは足りない
   - berry: `resolution: "<pkg>@npm:<version>"`
   - pnpm: `resolution` が `{integrity: ...}` だけで、`tarball:` / `type: git` / `directory:` を含まない
2. install する環境が registry を別のホストに向けていない。PR の head の次を見る。PR で変えたファイルは手順 2 の変更ファイルの確認で見つかる
   - `.npmrc`、`.yarnrc`、`.yarnrc.yml` (lockfile のあるディレクトリからリポジトリのルートまでの各階層)。`registry` / `npmRegistryServer` / scope ごとの registry
   - `.github/workflows/` の `actions/setup-node` の `registry-url` / `scope`、install の step の `env` の `NPM_CONFIG_REGISTRY` / `YARN_NPM_REGISTRY_SERVER`

npm の公開 registry は、同じ name@version を 2 度公開させない (unpublish した後も再利用できない。https://docs.npmjs.com/policies/unpublish)。registry の `dist.integrity` が取得した tarball の計算値と一致しているなら、公開 registry から name@version を取るクライアントは、今レビューした tarball を受け取る。

1 と 2 のどちらかが外れる、または確かめられなかったときは、判定を「条件付き」以下にし、理由をコメントに書く。

`ALIAS in lockfile: <場所> -> <実名>@<版>` は、`<pkg>` の install パス (package-lock.json は `node_modules/<pkg>`、入れ子なら末尾が `/node_modules/<pkg>`。yarn v1 は spec `<pkg>@npm:<実名>@<range>`) に、別名で別のパッケージが入っているときに出る。`require('<pkg>')` はそのパスのコードを読むので、レビューした `<pkg>` ではない。出力のうち lockfile 由来の文字列は、名前・版・range に使う文字だけを通し、それ以外は `(invalid)` にしてある。`(invalid)` が出たら、`<場所>` の周辺 (読めなければ head.lock 全体) を直接読んで実名と版を確かめる。確かめられなければ判定を「条件付き」以下にし、理由を書く。親は次のとおり扱う。

- `<実名>@<版>` が手順 3 の表に無ければ別の行として加える。PR で変わっていない alias は、旧版と新版を同じ版として、差分なしで扱い、「Not reviewed」には書かずに占有している事実だけをコメントに書く。変わっているなら、通常のパッケージと同じく旧版と新版を取得する
- `<実名>` を `fetch_npm.sh` に渡すと、package-lock.json は `name` で、yarn v1 は `@npm:` の後ろで、その alias のエントリを照合する。外部情報の調査と手順 6 のスキャンも同じ行にかける
- alias が `<pkg>` のどの install パスを占めているかをコメントに書く。alias があるだけでは、元の `<pkg>` の判定は下げない
- pnpm と berry は alias を検出しない。pnpm の `packages:` のキーは実名で、このスクリプトは alias のエントリを区別しない

`LINK in lockfile: <場所> -> <resolved>` は、package-lock.json の `<pkg>` の install パスが `{"link": true, "resolved": "<path>"}` で、別のディレクトリを指しているときに出る (`link` が `true` / `false` / 無し以外の値 (文字列や数値など) のエントリは、npm が真偽で読むので、`node_modules/` 配下のどのエントリでも `MISMATCH lockfile`。`null` は無しと同じ)。package-lock.json だけで検出し、yarn と pnpm の `link:` は検出しない。`require('<pkg>')` は `<path>` のコードを読むが、`fetch_npm.sh` はそれを照合しない。親は次を行う。

- `<resolved>` は lockfile のあるディレクトリからの相対パスなので、リポジトリのルートからのパスに直す。`<resolved>` が `?` か `(invalid)`、または `<場所>` が `(invalid)` のときは、head.lock の `<場所>` の周辺 (読めなければ head.lock 全体) を直接読んで確かめ、確かめられなければ「条件付き」以下にして理由を書く
- 直す前の `<resolved>` が `node_modules/` で始まるときは、head.lock の `.packages["<直す前の resolved>"]` の `name` (無ければキーの最後の `node_modules/` より後ろ) と `version` を読み、alias の対象と同じく手順 3 の表の行にして `fetch_npm.sh` にかける。エントリが無い、`version` が無い、そのエントリも link のどれかなら「条件付き」以下にして理由を書く
- それ以外は、ルートからのパスに直した `<resolved>` が、PR の head で中身を読める、このリポジトリ内のディレクトリであることを確かめる。`git ls-tree -r --full-tree <headRefOid> -- <dir>` でファイルの一覧を出し (出力が空ならそのディレクトリは head に無い)、出た各パスを `git show <headRefOid>:<出たパス>` で読む。リポジトリの外を指す、head に無いなど、読めなければ「条件付き」以下にして理由を書く
- LINK があること自体と、`<場所>` がどのディレクトリを指しているかをコメントに書く。元の `<pkg>` の判定は、link があるだけでは下げない

ハッシュの不一致は LINK より優先して exit 1 になる。

## 差分

差分は `diff -ruN "$OLD/src" "$NEW/src"`。`package.json` の `scripts` (preinstall / install / postinstall / prepare)、`bin`、`dependencies` の変化を見る。旧版と新版の `meta.json` で `.dist.attestations` (provenance) と `_npmUser` を比べ、旧版にあって新版に無い、または公開者が変わっていれば「条件付き」以下にする。

## registry のメタ情報

- 公開日時: `curl -fsSL "https://registry.npmjs.org/$ENC" | jq -r --arg v "<version>" '.time[$v]'`
- メンテナ: 同じ JSON の `.maintainers`
- `deprecated`: `fetch_npm.sh` が残した `$W/meta.json` の `.deprecated`

`$ENC` は scoped package の `/` を `%2F` にした名前。

## 外部情報の調査 (手順 5、yarn / pnpm を含む)

- GHSA の `$ECO`: `npm`
- OSV の `$OSV_ECO`: `npm`
- 公開日時・maintainer・`deprecated`: 上の「registry のメタ情報」
- unpublish (npm の yank にあたる): `https://registry.npmjs.org/$ENC` の `.time[<version>]` があって `.versions[<version>]` が無いことで判断する。unpublish された版は、`fetch_npm.sh` で版ごとの URL の取得に失敗し `FETCH FAILED` (exit 3) になる
