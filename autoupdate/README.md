# dotfiles-autoupdate

dotfiles の clone を 30 分ごとに `git fetch` し、最新の `origin/master` に追従させる仕組み。
Ubuntu Server、WSL2 の Ubuntu、macOS、Windows (ネイティブ) で使える。

## 動作

1 回の実行で次の順に処理する。

1. (Linux / macOS のみ) `.git` が通常のディレクトリで (symlink や `commondir` を使っていない)、`.git/config` のキーが次のものだけであることを確かめる。外れていれば git を呼ばずに、該当キーを stderr に出して非 0 で終了する。coi コンテナから `~/dotfiles/.git/config` を書き換えられるので、`core.fsmonitor` や `core.hooksPath` を仕込まれると、この timer がホストでそのコマンドを実行してしまうため
   - `core.{repositoryformatversion,filemode,bare,logallrefupdates,ignorecase,precomposeunicode,symlinks}`
   - `remote.origin.{url,fetch}`
   - `branch.<名前>.{remote,merge}`

   検査から git が config を読むまでの間に差し替える競合は防げない。`core.fsmonitor`、`core.hooksPath`、credential helper、ext プロトコルは、git の呼び出しで `-c` を渡して config によらず無効にしている。上のキー以外 (`pull.rebase` など) を `.git/config` に書くとこの検査で止まる。止まったことは journal や macOS のログを見ないと分からない
2. `git fetch origin master` を実行する。作業ツリーを変えないので、ブランチの状態によらず毎回実行する。失敗したら非 0 で終了する
3. 次のどれかに当たるときは、何も変更せず理由を 1 行出力して終了する
   - HEAD が master 以外のブランチ上にある
   - rebase / merge / cherry-pick / revert / bisect の途中である (rebase と bisect の最中は HEAD が detached になるので、detached かどうかだけでは見分けられない)
   - 追跡しているファイルに未コミットの変更がある (untracked ファイルは見ない)
   - HEAD が `origin/master` の祖先でない (ローカルにしかないコミットを置き去りにしない)
4. HEAD が既に `origin/master` と同じなら何もしない
5. master ブランチ上なら `git merge --ff-only origin/master`、detached HEAD なら `git switch --detach origin/master` で進める。detached HEAD のときにブランチは作らない

マシンの停止中に過ぎた回は、起動後にまとめて実行しない。

- systemd timer: `Persistent=false` なので、timer が止まっていた間の回を起動後に実行しない。`OnBootSec` も使わない。`RandomizedDelaySec=5min` で実行時刻を散らす。スリープ復帰時の挙動は確かめていない
- launchd: `StartInterval` は、スリープ中に過ぎた回を飛ばす ([launchd.plist(5)](https://keith.github.io/xcode-man-pages/launchd.plist.5.html))。`RunAtLoad` は false なのでログイン直後には走らせない
- タスク スケジューラ: `StartWhenAvailable` を付けないので、実行できなかった回は飛ばす

## インストール

`incus/README.md` の「symlink にしなかった理由」と同じ方針で、更新スクリプト本体はリポジトリから直接実行せず、リポジトリ外にコピーして実行する。
`~/dotfiles` と `autoupdate/` 配下のファイルは coi コンテナから書き換えられるので、`install.sh` を実行する前に `git diff` などで差分を確かめる。
`install.sh` は、コピー先のファイルが違う内容で既にあるときに diff を表示して上書きするか聞く (`install.ps1` は聞かずに上書きする。Windows ネイティブの clone は coi にマウントしない前提)。
`install.sh` が対応するのは clone のメインの作業ツリーだけで、linked worktree からは実行できない。
origin は認証なしの https (公開リポジトリ) を前提にする。ssh の URL だと systemd / launchd のジョブに ssh-agent が渡らず、fetch が毎回失敗する。URL にトークンを埋め込むと、fetch 失敗時のエラーとしてログに残るので埋め込まない。
スクリプト本体 (`dotfiles-autoupdate.sh` / `.ps1`) を更新したら、`install.sh` / `install.ps1` を再実行してコピーし直す。

### Ubuntu Server / WSL2

clone 先のパスは `install.sh` の位置から求め、systemd unit に埋め込む。

```sh
~/dotfiles/autoupdate/install.sh
```

次のファイルを配置し、`systemctl --user enable --now dotfiles-autoupdate.timer` まで実行する。

- `~/.local/libexec/dotfiles-autoupdate/dotfiles-autoupdate.sh`
- `~/.config/systemd/user/dotfiles-autoupdate.service`
- `~/.config/systemd/user/dotfiles-autoupdate.timer`

systemd user unit はログアウト中は動かない。ログアウト中も動かすなら、次を 1 回実行する (`install.sh` は自動では実行しない)。

```sh
sudo loginctl enable-linger "$USER"
```

WSL2 では systemd を有効にする。`/etc/wsl.conf` に次を書き、Windows 側で `wsl --shutdown` してから開き直す。

```ini
[boot]
systemd=true
```

WSL2 の timer は、WSL の distro が起動している間だけ動く。

#### Windows 側から WSL 内の clone を symlink で使っている場合

`windows/README.md` の運用 (WSL 内の clone に symlink を張る) なら、clone は WSL 側の 1 本だけなので WSL 側に入れれば足りる。Windows 側の設定は不要。

### macOS

```sh
~/dotfiles/autoupdate/install.sh
```

次のファイルを配置し、`launchctl bootstrap` で読み込む。launchd のジョブは `/usr/bin/git` を使うので、Xcode Command Line Tools が要る。再実行すると `launchctl bootout` してから読み込み直す。

- `~/.local/libexec/dotfiles-autoupdate/dotfiles-autoupdate.sh`
- `~/Library/LaunchAgents/launched.dotfiles-autoupdate.plist`

plist は `~` を展開しないので、`install.sh` が絶対パスに置き換えて生成する。

### Windows (ネイティブ)

Git for Windows が必要。Windows PowerShell 5.1 で実行する。

```powershell
powershell -ExecutionPolicy Bypass -File $env:USERPROFILE\dotfiles\autoupdate\install.ps1
```

clone 先が `%USERPROFILE%\dotfiles` でないときは `-RepoPath` で渡す。

`dotfiles-autoupdate.ps1` を `%LOCALAPPDATA%\dotfiles-autoupdate\` にコピーし、タスク `dotfiles-autoupdate` を登録する (既にあれば置き換える)。

- ログオン中の現在ユーザーで実行する。管理者権限は要らない
- 次の :00 か :30 から 30 分間隔で繰り返す。バッテリー駆動でも実行する。1 回の実行は 5 分で打ち切り、前の回がまだ動いていれば新しい回は起動しない
- `conhost.exe --headless powershell.exe ...` で起動する。`powershell.exe` を直接起動すると、`-WindowStyle Hidden` を付けても 30 分ごとにコンソール窓が一瞬出るため ([参考](https://dev.to/alexdev13/hidden-is-not-hidden-on-windows-11-57ij)、[PowerShell/PowerShell#3028](https://github.com/PowerShell/PowerShell/issues/3028))。`conhost --headless` は Microsoft が文書化していない引数なので、Windows の更新で動作が変わっても互換性は保証されない。窓が出る場合は、タスクを「ユーザーがログオンしているかどうかにかかわらず実行する」に変えれば窓は出ないが、パスワードの保存が要る

登録後、タスク スケジューラでタスク `dotfiles-autoupdate` のトリガーを開き、「繰り返し間隔 30 分、継続時間 無期限」になっていることを確かめる。

## ログの見方

| 環境 | 確認方法 |
| --- | --- |
| Ubuntu / WSL2 | `journalctl --user -u dotfiles-autoupdate.service` / `systemctl --user list-timers dotfiles-autoupdate.timer` |
| macOS | `~/Library/Logs/dotfiles-autoupdate.log` |
| Windows | `%LOCALAPPDATA%\dotfiles-autoupdate\autoupdate.log` |

Windows のログには、更新したときとスキップ・失敗したときの理由を追記する。何もしなかった回は書かない。1MB を超えたら `autoupdate.log.old` に移す。
Linux と macOS は標準出力をそのままログに残すので、何もしなかった回は何も出ない。

## アンインストール

Ubuntu / WSL2:

```sh
systemctl --user disable --now dotfiles-autoupdate.timer
rm ~/.config/systemd/user/dotfiles-autoupdate.{service,timer}
rm -r ~/.local/libexec/dotfiles-autoupdate
systemctl --user daemon-reload
```

macOS:

```sh
launchctl bootout "gui/$(id -u)/launched.dotfiles-autoupdate"
rm ~/Library/LaunchAgents/launched.dotfiles-autoupdate.plist
rm -r ~/.local/libexec/dotfiles-autoupdate
```

Windows:

```powershell
Unregister-ScheduledTask -TaskName dotfiles-autoupdate -Confirm:$false
Remove-Item -Recurse $env:LOCALAPPDATA\dotfiles-autoupdate
```
