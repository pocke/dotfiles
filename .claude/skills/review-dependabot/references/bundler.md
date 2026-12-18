# bundler (RubyGems) の PR で読む補足

手順 4 の `fetch_gem.sh` と、手順 5・6 の bundler 固有の説明。

## CHECKSUMS

`CHECKSUMS` 節は Bundler 4.0 以降の既定で、それ以前は `bundle lock --add-checksums` で追加したときだけ入る。節があっても値の無い行がある。`fetch_gem.sh` が `lockfile CHECKSUMS: none` と出したときは registry の値だけで照合したことを、コメントに書く。

## .gem の構造

.gem は tar の中に `data.tar.gz` と `metadata.gz` がある二重構造なので、外側と内側の両方に `safe_tar.sh` を通す (`fetch_gem.sh` が通す)。`metadata.yaml` (gemspec) は YAML のまま読む。ruby で load しない。

## 差分

差分は `diff -ruN "$OLD/src" "$NEW/src"` と `diff -u "$OLD/metadata.yaml" "$NEW/metadata.yaml"`。reproducible build で作られた gem は metadata の `date` が `1980-01-02` になるが、これは正常。

## registry のメタ情報

- owner: `curl -fsSL https://rubygems.org/api/v1/gems/<name>/owners.json | jq -r '.[].handle'`。旧版の公開時点の owner は取れない。upstream リポジトリの直近のリリースのタグ作成者・コミッタと見比べ、どちらにも出てこない handle があれば「owner の変更」として扱う
- 公開日時: `curl -fsSL "https://rubygems.org/api/v2/rubygems/<name>/versions/<version>.json?platform=<platform>" | jq -r .created_at`
- advisory 付きの更新なら、新版が advisory の修正版にあたるかを確かめ、あたらなければ「条件付き」以下にする

## 外部情報の調査 (手順 5)

- GHSA の `$ECO`: `rubygems`
- OSV の `$OSV_ECO`: `RubyGems`
- 公開日時と owner: 上の「registry のメタ情報」
- yank: `https://rubygems.org/api/v1/versions/<name>.json` に新版が無いことで判断する。yank された版は .gem の取得も 403 / 404 になり、通信の失敗と見分けられない
