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
cp -f "$src"/*.sh "$src"/completion.bash "$dest"/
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
# 同じ PC 名を複数の端末で使うことはできないので、バックアップ先 backup の登録簿で確かめ、
# 別の端末が使っていれば <名前>-2 のように空いている名前にする。
# install はバックアップ先を読むだけで、何も push しない (登録は最初の git satchel init か backup で行う)
source "$src/registry.sh"
host=$(git config --global --get satchel.host || echo "${HOSTNAME:-$(hostname 2>/dev/null || echo unknown)}")
me=$(sc_device_id)
if [ -n "$remote" ]; then
  rc=0
  (cd "$here" && reg_fetch origin) || rc=$?
  if [ "$rc" = 2 ]; then
    echo "バックアップ先 backup につながらないため、PC 名 $host が別の端末と重なっていないか確かめられませんでした (最初の git satchel init で確かめます)"
  else
    free=$(cd "$here" && reg_free_name "$host" "$me")
    if [ "$free" != "$host" ]; then
      echo "PC 名 $host は別の端末が使っているので、この端末は $free にします"
      host=$free
    fi
  fi
fi
old=$(git config --global --get satchel.host || true)
git config --global satchel.host "$host"
if [ -z "$old" ]; then echo "この PC の名前: $host"
elif [ "$old" = "$host" ]; then echo "この PC の名前: $host (前回の設定のまま)"
else echo "この PC の名前: $old → $host"; fi
echo "PC 名はまだバックアップ先に登録していません (最初の git satchel init か backup で登録します)"
echo "この端末の ID: $(printf '%s' "$me" | cut -c1-12)… (PC 名の重なりを調べるのに使う)"
# 入力補完 (bash): ~/.bashrc から読み込むようにする (すでに書いてあれば何もしない)
rc_line='[ -f ~/.git-scripts/satchel/completion.bash ] && . ~/.git-scripts/satchel/completion.bash   # git satchel の入力補完'
if grep -qF '.git-scripts/satchel/completion.bash' "$HOME/.bashrc" 2>/dev/null; then
  echo "入力補完: ~/.bashrc に読み込みの行があります"
else
  printf '\n%s\n' "$rc_line" >>"$HOME/.bashrc"
  echo "入力補完: ~/.bashrc に次の行を足しました (新しく開いた bash から効きます)"
  echo "  $rc_line"
fi

echo
echo "設定した内容 (~/.gitconfig):"
git config --global --get-regexp '^(satchel\.|alias\.(satchel|backup|sync)$|merge\.satchel-take-theirs\.)' | sed 's/^/  /'
echo "  (satchel.defaultRemote が無ければ、既定のバックアップ先は backup)"
echo "スクリプトの置き場所: $dest"
echo
echo "使うリポジトリで: git satchel init"
