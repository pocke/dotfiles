#!/bin/bash
set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$src/.." && pwd)"
libexec="$HOME/.local/libexec/dotfiles-autoupdate"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if ! [[ "$repo" =~ ^[A-Za-z0-9_./+-]+$ ]]; then
  echo "unsupported characters in repository path: $repo" >&2
  exit 1
fi
if ! [[ "$HOME" =~ ^[A-Za-z0-9_./+-]+$ ]]; then
  echo "unsupported characters in HOME: $HOME" >&2
  exit 1
fi
if [ ! -d "$repo/.git" ]; then
  echo "$repo is not the main working tree of a clone (.git is not a directory; linked worktrees are not supported)" >&2
  exit 1
fi
if [ "$(uname)" = Linux ] && [ ! -d /run/systemd/system ]; then
  echo "systemd is not running. On WSL2, set [boot] systemd=true in /etc/wsl.conf and run 'wsl --shutdown' from Windows." >&2
  exit 1
fi

place() {
  local from="$1" to="$2" mode="${3:-644}" answer
  if [ ! -e "$to" ]; then
    mkdir -p "$(dirname "$to")"
    install -m "$mode" "$from" "$to"
    echo "installed: $to"
    return
  fi
  if [ -L "$to" ]; then
    echo "$to is a symlink to $(readlink "$to")"
  elif cmp -s "$from" "$to"; then
    [ "$mode" != 755 ] || [ -x "$to" ] || chmod +x "$to"
    echo "unchanged: $to"
    return
  fi
  diff -u "$to" "$from" | cat -v || true
  read -r -p "overwrite $to? [y/N] " answer || answer=
  if [ "$answer" = y ]; then
    install -m "$mode" "$from" "$to"
    echo "overwritten: $to"
  else
    echo "skipped: $to"
  fi
}

render() {
  sed -e "s|@REPO_PATH@|$repo|g" -e "s|@HOME@|$HOME|g" "$1" > "$2"
}

place "$src/dotfiles-autoupdate.sh" "$libexec/dotfiles-autoupdate.sh" 755

case "$(uname)" in
  Linux)
    render "$src/systemd/dotfiles-autoupdate.service" "$tmp/dotfiles-autoupdate.service"
    place "$tmp/dotfiles-autoupdate.service" "$HOME/.config/systemd/user/dotfiles-autoupdate.service"
    place "$src/systemd/dotfiles-autoupdate.timer" "$HOME/.config/systemd/user/dotfiles-autoupdate.timer"
    systemctl --user daemon-reload
    systemctl --user enable --now dotfiles-autoupdate.timer
    ;;
  Darwin)
    label=launched.dotfiles-autoupdate
    plist="$HOME/Library/LaunchAgents/$label.plist"
    render "$src/launchd/$label.plist" "$tmp/$label.plist"
    mkdir -p "$HOME/Library/Logs"
    place "$tmp/$label.plist" "$plist"
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    # bootout returns before the job is gone, and an immediate bootstrap can fail with "Input/output error"
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1 || break
      sleep 1
    done
    launchctl bootstrap "gui/$(id -u)" "$plist"
    ;;
  *)
    echo "unsupported OS: $(uname)" >&2
    exit 1
    ;;
esac
