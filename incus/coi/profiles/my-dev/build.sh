#!/bin/bash

apt update
mkdir -p ~/.claude/
ln -sfn /dotfiles/.claude/skills /home/code/.claude/skills

gh extension install github/gh-stack
gh extension install github/gh-actions-lock
git config --system credential.https://github.com.helper '!gh auth git-credential'

# coi-default cleans /tmp entries idle for 1h, which removes Claude Code's scratchpad under /tmp/claude-<uid>
echo 'x /tmp/claude-*' > /etc/tmpfiles.d/claude-scratchpad.conf
