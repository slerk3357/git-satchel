#!/usr/bin/env bash
# git satchel host                    : この PC の名前 (satchel.host) を表示する
# git satchel host rename <新しい名前> : この PC の名前を変える
#   新しい名前が別の端末のものでないかを、登録してあるバックアップ先すべての登録簿で確かめてから
#   全体の設定 (git config --global satchel.host) を書き換える。バックアップ先には何も push しない。
#   各リポジトリで次に backup したとき、新しい名前を登録し、古い名前で保存していた記録を新しい名前の下へ移す。
#   古い名前は、移し終わっていないリポジトリがあるうちに別の端末に取られないよう、この端末のものとして残す。
#   git config --global satchel.host <新しい名前> で直接変えても、backup での引き継ぎは同じように行われる
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$dir/registry.sh"
log()  { printf '[satchel] %s\n' "$*"; }
warn() { printf '[satchel] 警告: %s\n' "$*" >&2; }
die()  { printf '[satchel] エラー: %s\n' "$*" >&2; exit 1; }

current() { git config --global --get satchel.host 2>/dev/null || printf '%s\n' "${HOSTNAME:-$(hostname 2>/dev/null || echo unknown)}"; }

cmd=${1:-show}
[ $# -eq 0 ] || shift
case "$cmd" in
  show)
    printf '%s\n' "$(current)"
    ;;
  rename)
    [ $# -eq 1 ] || die "使い方: git satchel host rename <新しい名前>"
    new=$1 old=$(current)
    case "$new" in '' | *[!A-Za-z0-9._-]* | -*) die "PC 名に使えるのは英数字と . _ - だけです: '$new'" ;; esac
    [ "$new" != "$old" ] || { log "PC 名はすでに $new です"; exit 0; }
    me=$(sc_device_id)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    git init -q --bare "$tmp/reg.git"
    export GIT_DIR=$tmp/reg.git
    while read -r key url; do
      name=${key#satchel.remote-names.}; name=${name%.url}
      rc=0; reg_fetch "$url" || rc=$?
      if [ "$rc" = 2 ]; then warn "バックアップ先 $name につながらないため確かめられませんでした (次の backup で確かめます)"; continue; fi
      owner=$(reg_owner "$new")
      [ -z "$owner" ] || [ "$owner" = "$me" ] ||
        die "PC 名 $new はバックアップ先 $name で別の端末が使っています。空いている名前の例: $(reg_free_name "$new" "$me")"
    done < <(git config --global --get-regexp '^satchel\.remote-names\..*\.url$' 2>/dev/null || true)
    unset GIT_DIR
    git config --global satchel.host "$new"
    log "この PC の名前を $old から $new に変えました"
    log "各リポジトリで次に git satchel backup したとき、$new を登録し、$old の記録を $new の下へ移します"
    ;;
  -h | --help | help) sed -n '2,8p' "${BASH_SOURCE[0]}" ;;
  *) die "使い方: git satchel host [rename <新しい名前>]" ;;
esac
