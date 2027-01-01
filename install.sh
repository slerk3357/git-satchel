#!/usr/bin/env bash
# git-satchel を ~/.git-scripts/satchel にコピーし、~/.gitconfig に git satchel と関連の設定を登録する。
# Windows は Git Bash から、Linux・macOS は bash から実行する。
#
#   bash install.sh [<バックアップ先の URL>] [--allow-public]
#
# バックアップ先: <バックアップ先の URL> を backup として登録する。省略すると、この install.sh を取り出した
# リポジトリの origin を使う (テンプレートから作った自分用の非公開リポジトリから入れると、そこがバックアップ先になる)。
# 誰でも読めるリポジトリは、--allow-public を付けない限りバックアップ先にしない
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
allow_public=0 remote=""
while [ $# -gt 0 ]; do
  case "$1" in
    --allow-public) allow_public=1 ;;
    -h | --help) sed -n '2,10p' "$0"; exit 0 ;;
    -*) echo "不明なオプション: $1" >&2; exit 1 ;;
    *) [ -z "$remote" ] || { echo "バックアップ先の URL は 1 つだけ指定してください" >&2; exit 1; }; remote=$1 ;;
  esac
  shift
done
source "$here/git-scripts/satchel/registry.sh"
from=引数
if [ -z "$remote" ]; then remote=$(git -C "$here" config --get remote.origin.url 2>/dev/null || true); from=origin; fi
if [ -n "$remote" ] && [ "$allow_public" = 0 ] && sc_url_public "$remote"; then
  sc_public_message "$remote" >&2
  if [ "$from" = origin ]; then
    echo "  (この install.sh を取り出したリポジトリの origin です。bash install.sh <非公開のリポジトリの URL> のように指定するか、" >&2
    echo "   テンプレートから自分用の非公開リポジトリを作り、そこから取り出して入れてください)" >&2
  fi
  echo "何も変えずに終わりました" >&2
  exit 1
fi
src=$here/git-scripts/satchel
dest=$HOME/.git-scripts/satchel
mkdir -p "$dest"
cp -f "$src"/*.sh "$src"/completion.bash "$dest"/
echo "インストールしました: $dest"

# 以前の版が全体の設定に書いたマージドライバは、内部リポジトリに移したので消す
git config --global --remove-section merge.satchel-take-theirs 2>/dev/null || true
git config --global alias.satchel '!bash ~/.git-scripts/satchel/satchel.sh'
echo "登録しました: git satchel"

# 短縮形は、同じ名前の別名やコマンドがまだ無いときだけ登録する
# (自分で決めた git backup / git sync を上書きしない。git-extras の git sync のような
#  git-<名前> のコマンドがあると git はそちらを先に使うので、その場合も登録しない)
# git backup = git satchel backup、git sync = git satchel pull
for pair in backup:backup sync:pull; do
  sub=${pair%%:*} to=${pair#*:}
  want="!git satchel $to"
  have=$(git config --global --get "alias.$sub" || true)
  [ "$have" != "!git satchel $sub" ] || have=$want   # 以前の版が登録した短縮形は書き換える
  if [ -z "$have" ] && { command -v "git-$sub" >/dev/null 2>&1 || [ -e "$(git --exec-path)/git-$sub" ]; }; then
    echo "git $sub は同じ名前のコマンドがあるため登録しませんでした。git satchel $to を使ってください"
  elif [ -z "$have" ] || [ "$have" = "$want" ]; then
    git config --global "alias.$sub" "$want"
    echo "登録しました: git $sub (git satchel $to の短縮形)"
  else
    echo "git $sub は別の別名 ($have) があるため登録しませんでした。git satchel $to を使ってください"
  fi
done

# バックアップ先 backup を登録する (引数の URL か、この install.sh を取り出したリポジトリの origin)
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
host=$(git config --global --get satchel.host || echo "${HOSTNAME:-$(hostname 2>/dev/null || echo unknown)}")
me=$(sc_device_id)
if [ -n "$remote" ]; then
  rc=0
  # 登録簿は一時的なリポジトリに取り込んで読む (取り出したものが git のリポジトリでなくてもよいように)
  regtmp=$(mktemp -d)
  git init -q --bare "$regtmp/reg.git"
  (export GIT_DIR=$regtmp/reg.git; reg_fetch "$remote") || rc=$?
  if [ "$rc" = 2 ]; then
    echo "バックアップ先 backup につながらないため、PC 名 $host が別の端末と重なっていないか確かめられませんでした (最初の git satchel init で確かめます)"
  else
    free=$(export GIT_DIR=$regtmp/reg.git; reg_free_name "$host" "$me")
    if [ "$free" != "$host" ]; then
      echo "PC 名 $host は別の端末が使っているので、この端末は $free にします"
      host=$free
    fi
  fi
  rm -rf "$regtmp"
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
git config --global --get-regexp '^(satchel\.|alias\.(satchel|backup|sync)$)' | sed 's/^/  /'
echo "  (satchel.defaultRemote が無ければ、既定のバックアップ先は backup)"
echo "スクリプトの置き場所: $dest"
echo
echo "使うリポジトリで: git satchel init"
