# npm の PR で読む補足

手順 4 の `fetch_npm.sh` と、手順 5・6 の npm 固有の説明。

## 照合

`fetch_npm.sh` は、registry の `dist.integrity`、取得した tarball から計算した値、lockfile の integrity の 3 つを比べる。lockfile の種類は中身で判定し、次の値を読む。

- `package-lock.json`: `.packages` のうち、キーが `node_modules/<pkg>` (入れ子なら末尾が `/node_modules/<pkg>`) で `version` が一致するエントリの `integrity`
- yarn v1 の `yarn.lock`: ヘッダ行の spec に `<pkg>@<range>` を含み、`version` が一致するブロックの `integrity`
- `pnpm-lock.yaml`: `packages:` 節の `<pkg>@<version>` (v6 は `/<pkg>@<version>`) の `resolution` の `integrity`
- yarn berry の `yarn.lock` (`__metadata:` がある): `checksum` は tarball ではなく yarn のキャッシュ zip のハッシュなので、比べない

3 つが一致すれば、lockfile が指す tarball を確認できている。

exit 2 (`NOT FOUND in lockfile` または `NO TARBALL HASH in lockfile (yarn berry)`) は不一致ではない。lockfile 側のハッシュを取れなかっただけで、registry の値と計算値は一致している。berry のほか、lockfileVersion 1 (`.packages` が無い)、`sha1-` の integrity、npm alias、bundled dependency で起きる。このとき判定は下げず、次の 2 点を確かめる。

1. lockfile のそのエントリが npm の公開 registry を指している。npm と yarn v1 は `resolved` の URL のホストが `registry.npmjs.org` か `registry.yarnpkg.com`。berry は `resolution: "<pkg>@npm:<version>"`
2. PR の head の `.npmrc`、`.yarnrc`、`.yarnrc.yml` (lockfile のあるディレクトリとリポジトリのルート) が、この package の `registry` / `npmRegistryServer` / scope ごとの registry を別のホストに向けていない。PR でこれらのファイルを変えていれば、手順 2 の変更ファイルの確認で見つかる

npm の公開 registry は、同じ name@version を 2 度公開させない (unpublish した後も再利用できない。https://docs.npmjs.com/policies/unpublish)。registry の `dist.integrity` が取得した tarball の計算値と一致しているなら、公開 registry から name@version を取るクライアントは、今レビューした tarball を受け取る。

1 と 2 のどちらかが外れる、または確かめられなかったときは、判定を「条件付き」以下にし、理由をコメントに書く。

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
