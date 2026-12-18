# npm の PR で読む補足

手順 4 の `fetch_npm.sh` と、手順 5・6 の npm 固有の説明。

## 照合

registry の `dist.integrity`・計算値・lockfile の `integrity` の 3 つが一致すること。`NOT FOUND in lockfile` (exit 2) は不一致ではない。lockfileVersion 1 (`.packages` が無く jq が失敗する)、`sha1-` の integrity、npm alias、bundled dependency などで起きる。その場合は registry の値だけで照合したことをコメントに書き、判定は「条件付き」以下にする。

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
