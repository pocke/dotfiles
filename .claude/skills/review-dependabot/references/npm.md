# npm の PR で読む補足

手順 4 の `fetch_npm.sh` と、手順 5・6 の npm 固有の説明。

## 照合

`fetch_npm.sh` は、registry の `dist.integrity`、取得した tarball から計算した値、lockfile の integrity を比べる。lockfile の種類は中身で判定し、次の値を読む。

- `package-lock.json`: `.packages` のうち、キーが `node_modules/<pkg>` に一致するか `/node_modules/<pkg>` で終わり、`version` が一致するエントリの `integrity`
- yarn v1 の `yarn.lock`: ヘッダ行の spec に `<pkg>@<range>` を含み、`version` が一致するブロックの `integrity`
- `pnpm-lock.yaml`: `packages:` 節の `<pkg>@<version>` (v6 は `/<pkg>@<version>`) の `resolution` の `integrity`
- yarn berry の `yarn.lock` (`__metadata:` がある): `checksum` は tarball ではなく yarn のキャッシュ zip のハッシュなので、比べない

`<pkg>@<version>` に当たるエントリが複数あれば (yarn v1 は range ごと、pnpm は peer 依存ごと、npm は入れ子ごと)、`sha512-` で始まる integrity をすべて計算値と文字列で比べる。1 つでも違えば `MISMATCH lockfile` (exit 1)。alias が同じ install パスと版を占めているときも `MISMATCH lockfile` になる。そのときも判定は「マージしない」のままで、コメントでは改ざんと断定せず、alias が占めていると書く。当たったエントリの `name` (yarn v1 はヘッダの `@npm:` の後ろ) で見分ける。

exit 2 (`NOT FOUND in lockfile`、`NO COMPARABLE HASH in lockfile`、`NO TARBALL HASH in lockfile (yarn berry)`) は、lockfile 側のハッシュを取れなかっただけで、registry の値と計算値は一致している。berry のほか、lockfileVersion 1 の `package-lock.json`、pnpm の lockfileVersion 5.x、当たったエントリのどれにも `sha512-` の integrity が無いとき (`sha1-` だけ、integrity の無いエントリ)、alias でしか入っていないパッケージ (pnpm を除く)、`resolved` が git のエントリ (integrity が無い。手順 6b で別に読む)、bundled dependency で起きる。bundled dependency は親パッケージの tarball に入っているので、親の差分で読む。exit 2 では tarball を registry の値とだけ比べたことをコメントの「Per-package details」に書く。判定は下げない。

## 差分

差分は `diff -ruN "$OLD/src" "$NEW/src"`。`package.json` の `scripts` (preinstall / install / postinstall / prepare)、`bin`、`dependencies` の変化を見る。旧版と新版の `meta.json` で `.dist.attestations` (provenance) と `_npmUser` を比べる。provenance が旧版にあって新版に無ければ「条件付き」以下にする。公開者 (`_npmUser`) が変わっていても判定は下げず、コメントに書く (手順 6c の深読みの条件)。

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
