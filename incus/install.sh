#!/bin/bash
set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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

place "$src/coi/config.toml" "$HOME/.coi/config.toml"
place "$src/coi/profiles/my-dev/config.toml" "$HOME/.coi/profiles/my-dev/config.toml"
place "$src/coi/profiles/my-dev/build.sh" "$HOME/.coi/profiles/my-dev/build.sh"
place "$src/bin/claude-rc" "$HOME/bin/claude-rc" 755
place "$src/bin/coi-set-hostname" "$HOME/bin/coi-set-hostname" 755
place "$src/claude/CLAUDE.md" "$HOME/.claude/CLAUDE.md"
place "$src/bash/coi.bash" "$HOME/.bashrc.d/coi.bash"
place "$src/systemd/coi-build.service" "$HOME/.config/systemd/user/coi-build.service"
place "$src/systemd/coi-build.timer" "$HOME/.config/systemd/user/coi-build.timer"

source_line='[ -f ~/.bashrc.d/coi.bash ] && . ~/.bashrc.d/coi.bash'
touch "$HOME/.bashrc"
if grep -qxF "$source_line" "$HOME/.bashrc"; then
  echo "unchanged: $HOME/.bashrc"
else
  [ ! -s "$HOME/.bashrc" ] || [ -z "$(tail -c1 "$HOME/.bashrc")" ] || echo >> "$HOME/.bashrc"
  echo "$source_line" >> "$HOME/.bashrc"
  echo "appended source line: $HOME/.bashrc"
fi
