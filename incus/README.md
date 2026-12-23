# incus / coi の環境構築

ホストマシンで動かす incus と [coi (Code on Incus)](https://github.com/coipond/coi) の設定をまとめたディレクトリ。マシンを立て直したときに、同じ環境を順番にたどって作り直せる。

リポジトリ直下の dotfiles はコンテナ内の開発環境用で、ここはホストにだけ適用する。性質が違うので `incus/` 配下に分けている。

## 再構築の手順

### 0. dotfiles を clone する

`coi/config.toml` が `/home/pocke/dotfiles` をコンテナにマウントするので、この場所に clone する。以降のコマンドはリポジトリ直下で実行する。

```bash
git clone https://github.com/pocke/dotfiles ~/dotfiles
cd ~/dotfiles
```

### 1. incus を入れる

incus は Zabbly の LTS 7.0 チャネルから入れる。先に入れておくと、手順 2 の coi の install.sh は incus をスキップする (未インストールのときだけ stable チャネルから入れるため)。

```bash
sudo mkdir -p /etc/apt/keyrings
sudo curl -fsSL https://pkgs.zabbly.com/key.asc -o /etc/apt/keyrings/zabbly.asc
gpg --show-keys --fingerprint /etc/apt/keyrings/zabbly.asc
```

表示された fingerprint が `4EFC 5906 96CB 15B8 7C73  A3AD 82CC 8797 C838 DCFD` と一致することを確かめてから続ける。

```bash
sudo cp incus/apt/zabbly-incus-lts-7.0.sources /etc/apt/sources.list.d/
sudo apt update
sudo apt install incus
```

sources ファイルの `Suites` は OS のコードネームで、今のホスト (Ubuntu 26.04) では `resolute`。OS が変わったら書き換える。

### 2. coi を入れる

```bash
curl -fsSL https://raw.githubusercontent.com/coipond/coi/master/install.sh | bash
```

install.sh は次をやる。

- `incus-admin` グループへの追加
- `/etc/sudoers.d/coi-nft` の作成 (nft をパスワードなしで実行できるようにする)
- 未初期化なら `incus admin init --auto` (ブリッジ `incusbr0` と dir の `default` ストレージプールができる)
- loop ファイルの `zfs-pool` を作り、default プロファイルの root をそこに向ける

途中で `[Y/n]` の確認が何度か出て、zfsutils-linux も apt で入る。グループへの追加は再ログインしないと反映されない。incus の設定 (preseed など) はこの install.sh の結果と同じなので、ここにはコミットしていない。

### 3. 設定を配置する

`incus/` はコンテナ内のエージェントからも書き換えられるので、実行する前に `git status` と `git diff origin/master` で `incus/` に見覚えのない変更がないことを確かめる。

```bash
incus/install.sh
```

次のファイルをホストにコピーする。

| コピー元 | 配置先 |
| --- | --- |
| `coi/config.toml` | `~/.coi/config.toml` |
| `coi/profiles/my-dev/config.toml` | `~/.coi/profiles/my-dev/config.toml` |
| `coi/profiles/my-dev/build.sh` | `~/.coi/profiles/my-dev/build.sh` |
| `bin/claude-rc` | `~/bin/claude-rc` (実行権限付き。`claude remote-control` を起動する。ワークスペースの `git remote get-url origin` からプロジェクト名 (末尾の `.git` を除いたもの) が取れれば `--remote-control-session-name-prefix` に渡し、Remote Control のセッション名をプロジェクト名で始める。取れない、または英数字と `.` `_` `-` 以外を含むときは付けない。付けないときは `coi-set-hostname` もホスト名を変えないので、prefix は `coi-<hash>-<slot>` になる。prefix が変えるのはセッション名だけで、マシン一覧にはホスト名が表示される) |
| `bin/coi-set-hostname` | `~/bin/coi-set-hostname` (実行権限付き。`coi/config.toml` の `pre_launch` が tool の起動前に `/hostbin/coi-set-hostname` として実行する。コンテナのホスト名を `coi-<hash>-<slot>` から `<プロジェクト名>-<slot>` に変え、Remote Control のマシン一覧でプロジェクトが分かるようにする。プロジェクト名は claude-rc と同じ方法で取り、`.` と `_` は `-` に置き換え、全体を 63 文字に収める。プロジェクト名か slot が取れないときは何もしない。incus のインスタンス名は coi が `<prefix><hash>-<slot>` に固定しているので変えられず、コンテナ内のホスト名だけを `sudo hostname` で変える) |
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` (`/dotfiles` はコンテナ内にだけあるので、中身の `@/dotfiles/...` はコンテナ内でだけ解決される) |
| `bash/coi.bash` | `~/.bashrc.d/coi.bash` |
| `systemd/coi-build.service` | `~/.config/systemd/user/coi-build.service` |
| `systemd/coi-build.timer` | `~/.config/systemd/user/coi-build.timer` |

`~/.bashrc` には `[ -f ~/.bashrc.d/coi.bash ] && . ~/.bashrc.d/coi.bash` を追記する (すでにあれば追記しない)。配置先がなければコピーし、同じ内容なら何もしない。違う内容のファイルや symlink があるときは `diff -u` を表示し、`y` と答えたときだけ上書きする。

`~/.coi/config.toml` はホストの `/home/pocke/dotfiles` と `/home/pocke/bin` をコンテナにマウントする。別のユーザー名やパスのマシンでは、`coi/config.toml` の `host` を直してから実行する。

### 4. イメージをビルドする

```bash
coi build
coi build --profile my-dev
```

1 つ目で coi の標準イメージ `coi-default` を作り、2 つ目で `coi-default` をベースに `my-dev-image` を作る (`coi/profiles/my-dev/build.sh` を実行する)。

### 5. イメージを毎日ビルドし直す

手順 3 で配置した systemd の user timer が、毎日日本時間の 4:45〜5:15 (`RandomizedDelaySec=30min` で散らす) に手順 4 のイメージをビルドし直す。マシンが止まっていて実行できなかった日は、次にマシンが起動したときに 1 回だけ実行する (`Persistent=true`)。ビルドが 2 時間で終わらなければ止める (`TimeoutStartSec=2h`)。

```bash
systemctl --user daemon-reload
systemctl --user enable --now coi-build.timer
sudo loginctl enable-linger "$USER"
```

`loginctl enable-linger` は、ログアウト中も user timer を動かすために要る。

`coi-build.service` は次の順に実行する。順番を逆にすると、my-dev-image が古い coi-default をベースに作られる。

1. `coi build --force` で coi-default を作り直す
2. `coi build --profile my-dev --force` で my-dev-image を作り直す
3. `coi image cleanup coi-default- --keep 3` と `coi image cleanup my-dev-image- --keep 3` で、ビルドのたびに残る `<alias>-YYYYMMDD-HHMMSS` の版付き alias が付いたイメージを、新しい順に 3 個 (今の版と戻せる版 2 つ) だけ残して削除する。1 個が 1.1〜1.3GiB あるので、毎日ビルドすると溜まる

作り直したイメージが使われるのは、新しく作るコンテナだけ。`persistent = true` のコンテナは使い回されるので、作り直すまで古いイメージのままになる。

毎日のビルドで新しくなるのは claude や gh extension などで、ベースの Ubuntu のパッケージは `build.sh` が upgrade しないので更新されない。

unit ファイルを書き換えて `incus/install.sh` で配置し直したら、`systemctl --user daemon-reload` を実行する。ビルドの状況は `systemctl --user list-timers coi-build.timer` と `journalctl --user -u coi-build.service` で見る。

### 6. リポジトリごとにプロファイルを作る

作業したいリポジトリのディレクトリで次を実行する。

```bash
coi-init
cs
```

`coi-init` は GitHub の fine-grained token の発行を案内し、`~/.secrets/github/<ディレクトリ名>.yml` と `~/.coi/profiles/<ディレクトリ名>/config.toml` (`my-dev` を継承し、alias と credentials を持つ) を作る。`cs` はカレントディレクトリ名のプロファイルがあればそれで `coi shell` を起動する。

token はバックアップしていないので、立て直したら `coi-init` で発行し直す。

## このマシンの現行環境から移行するとき

今の `~/.bashrc` には `cs` と `coi-init` が直接書いてある。`incus/install.sh` を実行したあと、`~/.bashrc` から `cs()` と `coi-init()` の定義を消す。install.sh が追記した `source` の行は `~/.bashrc` の末尾にあり、同じ関数をあとから読み込んで上書きする。残しても動くが、どちらの定義が効いているか分からなくなるので消す。

## コミットしていないもの

- `~/.coi/profiles/<リポジトリ名>/`: `coi-init` が生成するもので、手で足した設定は無かった。リポジトリが増えるたびにコミットするのは避けたいので、`coi-init` で作り直す
- `~/.coi/aliases.json`、`~/.coi/` 配下の sessions や logs など: coi が書く状態ファイル
- `~/.secrets/`: GitHub の token が入っている
- incus の `nesugoshi-runner` プロファイルと runner コンテナ: nesugoshi リポジトリ側で管理している

## symlink にしなかった理由

`~/.coi` や `~/.bashrc` から dotfiles へのシンボリックリンクや source は使わず、コピーにしている。coi の `dotfiles` プロファイルは `/home/pocke/dotfiles` を書き込み可能な workspace としてコンテナにマウントする。リンクにすると、コンテナ内のエージェントがリポジトリ経由でホストのシェル関数や coi の sandbox 設定 (mounts、protected_paths) を書き換えられる。コピーなら、install.sh が差分を見せて人が確認してから反映される。ただし install.sh 自体もコンテナから書き換えられるので、実行前に手順 3 のとおり差分を確かめる。
