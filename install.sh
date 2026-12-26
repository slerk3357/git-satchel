#!/usr/bin/env bash
# stash-sync を ~/.git-scripts にコピーし、~/.gitconfig にエイリアスとマージドライバを登録する。
# Windows は Git Bash から、Linux は bash から実行: bash install.sh
set -euo pipefail
src=$(cd "$(dirname "${BASH_SOURCE[0]}")/git-scripts/stash-sync" && pwd)
dest=$HOME/.git-scripts/stash-sync
mkdir -p "$dest"
cp -f "$src"/*.sh "$dest"/
git config --global merge.take-theirs.name "Always take theirs (stash-sync bundle)"
git config --global merge.take-theirs.driver "cp -f %B %A"
git config --global alias.stash-sync-init '!bash ~/.git-scripts/stash-sync/init.sh'
git config --global alias.sync '!bash ~/.git-scripts/stash-sync/sync.sh'
git config --global alias.backup '!bash ~/.git-scripts/stash-sync/backup.sh'
git config --global alias.stash-sync-restore '!bash ~/.git-scripts/stash-sync/restore.sh'
echo "インストールしました: $dest"
echo "使うリポジトリで: git stash-sync-init (バックアップ先は既定で https://github.com/slerk3357/local-sync.git)"
