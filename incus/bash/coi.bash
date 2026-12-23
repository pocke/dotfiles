cs() {
  local p
  p="$(basename "$PWD")"
  if [ -d "$HOME/.coi/profiles/$p" ]; then
    coi shell --profile "$p" "$@"
  else
    coi shell "$@"
  fi
}

coi-init() {
  local base_profile="${COI_INIT_BASE:-my-dev}"
  local name remote slug owner repo perms url token login
  local profile_dir secret_dir secret_file

  # --- 名前とパスの決定 ---
  name="$(basename "$PWD")"
  case "$name" in
    ''|*[!A-Za-z0-9._-]*)
      echo "coi-init: ディレクトリ名 '$name' はプロファイル名に使えません" >&2
      return 1 ;;
  esac
  profile_dir="$HOME/.coi/profiles/$name"
  secret_dir="$HOME/.secrets/github"
  secret_file="$secret_dir/$name.yml"

  # --- 既存チェック（あれば即終了）---
  if [ -e "$profile_dir" ]; then
    echo "coi-init: プロファイルが既にあります: $profile_dir" >&2
    return 1
  fi
  if [ -e "$secret_file" ]; then
    echo "coi-init: シークレットが既にあります: $secret_file" >&2
    return 1
  fi
  if [ ! -d "$HOME/.coi/profiles/$base_profile" ]; then
    echo "coi-init: 継承元プロファイル '$base_profile' がありません" >&2
    return 1
  fi

  # --- origin から owner/repo を取得 ---
  remote="$(git remote get-url origin 2>/dev/null)" || {
    echo "coi-init: git の origin が見つかりません" >&2
    return 1
  }
  case "$remote" in
    *github.com[:/]*) ;;
    *) echo "coi-init: origin が GitHub ではありません: $remote" >&2; return 1 ;;
  esac

  slug="${remote#*github.com[:/]}"
  while [ "${slug#/}" != "$slug" ]; do slug="${slug#/}"; done
  slug="${slug%/}"
  slug="${slug%.git}"
  owner="${slug%%/*}"
  repo="${slug#*/}"
  case "$owner/$repo" in
    */*/*|/*|*/) echo "coi-init: owner/repo を解釈できません: $slug" >&2; return 1 ;;
  esac

  # --- 権限の選択 ---
  perms="contents=write&pull_requests=write&issues=write&actions=read&statuses=read&workflows=write"

  url="https://github.com/settings/personal-access-tokens/new"
  url="$url?name=coi-${name:0:30}"
  url="$url&description=coi+sandbox+token+for+${owner}%2F${repo}"
  url="$url&target_name=${owner}&expires_in=90&${perms}"

  # --- 案内 ---
  cat <<EOF

=== GitHub fine-grained token の作成 ===
1. 次のURLをブラウザで開いてください（名前・権限・期限は入力済み）
   $url

2. "Repository access" で "Only select repositories" を選び、
   次のリポジトリだけを選択してください
     -> $owner/$repo

3. "Generate token" を押して、表示されたトークンをコピーしてください

EOF

  # --- トークン入力 ---
  printf 'トークンを貼り付けて Enter（画面には表示されません）: '
  read -rs token
  echo
  case "$token" in
    github_pat_*) ;;
    *) echo "coi-init: fine-grained token（github_pat_...）ではありません" >&2; return 1 ;;
  esac

  # --- トークンの検証（プロセス一覧に出ないよう標準入力でヘッダを渡す）---
  login="$(printf 'Authorization: Bearer %s\n' "$token" \
    | curl -fsS -H @- https://api.github.com/user \
    | sed -n 's/^ *"login": *"\([^"]*\)".*/\1/p')"
  if [ -z "$login" ]; then
    echo "coi-init: トークンが無効です" >&2
    return 1
  fi
  if ! printf 'Authorization: Bearer %s\n' "$token" \
      | curl -fsS -o /dev/null -H @- "https://api.github.com/repos/$owner/$repo"; then
    echo "coi-init: トークンで $owner/$repo にアクセスできません（リポジトリの選択を確認してください）" >&2
    return 1
  fi

  # --- シークレットの保存 ---
  mkdir -p "$secret_dir" && chmod 700 "$HOME/.secrets" "$secret_dir" || return 1
  ( umask 077
    printf 'github.com:\n    oauth_token: %s\n    user: %s\n    git_protocol: https\n' \
      "$token" "$login" > "$secret_file"
  ) || { echo "coi-init: シークレットの保存に失敗しました" >&2; return 1; }
  token=""

  # --- プロファイルの作成 ---
  if ! mkdir -p "$profile_dir" || ! cat > "$profile_dir/config.toml" <<EOF
inherits = "$base_profile"

[container]
alias = "$name"

[[credentials]]
host = "~/.secrets/github/$name.yml"
container = "/home/code/.config/gh/hosts.yml"
mode = "0600"
EOF
  then
    echo "coi-init: プロファイルの作成に失敗しました。シークレットを削除します" >&2
    rm -f "$secret_file"
    rm -rf "$profile_dir"
    return 1
  fi

  cat <<EOF

完了しました！
  シークレット : $secret_file
  プロファイル : $profile_dir/config.toml
  GitHubユーザー: $login / 対象: $owner/$repo

このディレクトリで 'cs' を実行するとコンテナが起動します。
EOF
}
