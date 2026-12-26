#!/usr/bin/env bash
# satchel を ~/.git-scripts/satchel にコピーし、~/.gitconfig に git satchel と関連の設定を登録する。
# Windows は Git Bash から、Linux・macOS は bash から実行: bash install.sh
#
# バックアップ先: この install.sh を取り出したリポジトリの origin を satchel.remote として登録する
# (このツールを置いた個人用リポジトリが、そのままバックアップ先になる)
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src=$here/git-scripts/satchel
dest=$HOME/.git-scripts/satchel
mkdir -p "$dest"
cp -f "$src"/*.sh "$dest"/
echo "インストールしました: $dest"

git config --global merge.satchel-take-theirs.name "Always take theirs (satchel bundle)"
git config --global merge.satchel-take-theirs.driver "cp -f %B %A"
git config --global alias.satchel '!bash ~/.git-scripts/satchel/satchel.sh'
echo "登録しました: git satchel"

# 短縮形は、同じ名前の別名やコマンドがまだ無いときだけ登録する
# (自分で決めた git backup / git sync を上書きしない。git-extras の git sync のような
#  git-<名前> のコマンドがあると git はそちらを先に使うので、その場合も登録しない)
for sub in backup sync; do
  want="!git satchel $sub"
  have=$(git config --global --get "alias.$sub" || true)
  if [ -z "$have" ] && { command -v "git-$sub" >/dev/null 2>&1 || [ -e "$(git --exec-path)/git-$sub" ]; }; then
    echo "git $sub は同じ名前のコマンドがあるため登録しませんでした。git satchel $sub を使ってください"
  elif [ -z "$have" ] || [ "$have" = "$want" ]; then
    git config --global "alias.$sub" "$want"
    echo "登録しました: git $sub (git satchel $sub の短縮形)"
  else
    echo "git $sub は別の別名 ($have) があるため登録しませんでした。git satchel $sub を使ってください"
  fi
done

# この install.sh を取り出したリポジトリの origin を、バックアップ先 backup として登録する
remote=$(git -C "$here" config --get remote.origin.url 2>/dev/null || true)
if [ -n "$remote" ]; then
  old=$(git config --global --get satchel.remote-names.backup.url || true)
  git config --global satchel.remote-names.backup.url "$remote"
  if [ -n "$old" ] && [ "$old" != "$remote" ]; then
    echo "バックアップ先 backup の URL を変えました: $old → $remote"
  else
    echo "バックアップ先 backup: $remote"
  fi
elif current=$(git config --global --get satchel.remote-names.backup.url); then
  echo "バックアップ先 backup: $current (前回の設定のまま)"
else
  echo "バックアップ先を決められませんでした。git satchel remote add backup <個人用リポジトリの URL> で登録してください"
fi
# この PC の名前を固定する (ネットワークなどで hostname が変わっても同じ PC として扱うため)。
# すでに設定してあれば変えない
if host=$(git config --global --get satchel.host); then
  echo "この PC の名前: $host (前回の設定のまま。変えるなら git config --global satchel.host <名前>)"
else
  host=${HOSTNAME:-$(hostname 2>/dev/null || echo unknown)}
  git config --global satchel.host "$host"
  echo "この PC の名前: $host"
fi

echo
echo "設定した内容 (~/.gitconfig):"
git config --global --get-regexp '^(satchel\.|alias\.(satchel|backup|sync)$|merge\.satchel-take-theirs\.)' | sed 's/^/  /'
echo "  (satchel.defaultRemote が無ければ、既定のバックアップ先は backup)"
echo "スクリプトの置き場所: $dest"
echo
echo "使うリポジトリで: git satchel init"
