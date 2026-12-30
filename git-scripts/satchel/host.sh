#!/usr/bin/env bash
# git satchel host                              : この PC の名前 (satchel.host) と、その出どころを表示する
# git satchel host rename <新しい名前> [--local | --global]
#                                               : この PC の名前を変える
#   新しい名前が別の端末のものでないかを、登録してあるバックアップ先すべての登録簿で確かめてから書き換える。
#   書き換えるのは、今の名前が書いてある所 (このリポジトリに書いてあればリポジトリの設定、無ければ全体の設定)。
#   --local / --global で選べる。バックアップ先には何も push しない。
#   各リポジトリで次に backup したとき、新しい名前を登録し、古い名前で保存していた記録を新しい名前の下へ移す。
#   古い名前は、移し終わっていないリポジトリがあるうちに別の端末に取られないよう、この端末のものとして残す
# git satchel host list [-r <バックアップ先>]    : 登録簿の PC 名をすべて表示する (この端末のものに印を付ける)
# git satchel host release <PC名> [-r <バックアップ先>]
#                                               : この端末の古い PC 名を登録簿から外して、別の端末が使えるようにする
#   今使っている名前は外せない。外した名前の下に残っている記録は、その名前を次に使う端末の backup で片付く
#   (片付けた記録もバックアップ先ブランチの履歴には残る)
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$dir/registry.sh"
source "$dir/locate.sh"
log()  { printf '[satchel] %s\n' "$*"; }
warn() { printf '[satchel] 警告: %s\n' "$*" >&2; }
die()  { printf '[satchel] エラー: %s\n' "$*" >&2; exit 1; }

in_repo() { git rev-parse --git-dir >/dev/null 2>&1; }
# satchel の操作と同じく git config --get で読む (リポジトリ・全体・git -c のどれでも)
host_scope() { git config --show-scope --get satchel.host 2>/dev/null | tail -n 1 | cut -f1 || true; }
current() { git config --get satchel.host 2>/dev/null || sc_default_host; }
origin() {
  case "$(host_scope)" in
    local | worktree) echo "このリポジトリの設定 ($(git rev-parse --show-toplevel))" ;;
    global) echo "全体の設定" ;;
    system) echo "システムの設定" ;;
    command) echo "git -c で指定" ;;
    *) echo "設定が無いので HOSTNAME / hostname" ;;
  esac
}
check_name() { case "$1" in '' | *[!A-Za-z0-9._-]* | -*) die "PC 名に使えるのは英数字と . _ - だけです: '$1'" ;; esac; }

# 登録簿は一時的なリポジトリに取り込んで読む (どのリポジトリの中で実行しても同じ結果にする)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
use_tmp_repo() { git init -q --bare "$tmp/reg.git" 2>/dev/null || true; export GIT_DIR=$tmp/reg.git; }
leave_tmp_repo() { unset GIT_DIR; }
remotes() { # 名前<TAB>URL。-r で 1 つに絞る
  local key url name
  git config --global --get-regexp '^satchel\.remote-names\..*\.url$' 2>/dev/null | while read -r key url; do
    name=${key#satchel.remote-names.}; name=${name%.url}
    [ -z "$only" ] || [ "$name" = "$only" ] || continue
    printf '%s\t%s\n' "$name" "$url"
  done
}
parse_r() { only=""; rest=(); while [ $# -gt 0 ]; do case "$1" in -r | --backup-remote) only=${2:?}; shift 2 ;; *) rest+=("$1"); shift ;; esac; done; }

cmd=${1:-show}
[ $# -eq 0 ] || shift
case "$cmd" in
  show)
    printf '%s\n' "$(current)"
    printf '  (%s)\n' "$(origin)" >&2
    ;;
  rename)
    scope=""; args=()
    for a in "$@"; do case "$a" in --local) scope=local ;; --global) scope=global ;; *) args+=("$a") ;; esac; done
    [ "${#args[@]}" -eq 1 ] || die "使い方: git satchel host rename <新しい名前> [--local | --global]"
    new=${args[0]} old=$(current)
    check_name "$new"
    if [ -z "$scope" ]; then case "$(host_scope)" in local | worktree) scope=local ;; *) scope=global ;; esac; fi
    [ "$scope" = global ] || in_repo || die "--local はリポジトリの中で実行してください"
    [ "$new" != "$old" ] || { log "PC 名はすでに $new です"; exit 0; }
    me=$(sc_device_id)
    only=""
    use_tmp_repo
    while IFS=$'\t' read -r name url; do
      rc=0; reg_fetch "$url" || rc=$?
      if [ "$rc" = 2 ]; then warn "バックアップ先 $name につながらないため確かめられませんでした (次の backup で確かめます)"; continue; fi
      owner=$(reg_owner "$new")
      [ -z "$owner" ] || [ "$owner" = "$me" ] ||
        die "PC 名 $new はバックアップ先 $name で別の端末が使っています。空いている名前の例: $(reg_free_name "$new" "$me")"
    done < <(remotes)
    leave_tmp_repo
    git config "--$scope" satchel.host "$new"
    log "この PC の名前を $old から $new に変えました ($( [ "$scope" = local ] && echo このリポジトリの設定 || echo 全体の設定))"
    log "各リポジトリで次に git satchel backup したとき、$new を登録し、$old の記録を $new の下へ移します"
    ;;
  list)
    parse_r "$@"
    me=$(sc_device_id) cur=$(current)
    use_tmp_repo
    while IFS=$'\t' read -r name url; do
      rc=0; reg_fetch "$url" || rc=$?
      printf 'バックアップ先 %s:\n' "$name"
      case $rc in
        2) printf '  (つながらないため読めませんでした)\n'; continue ;;
        1) printf '  (まだ何も登録されていません)\n'; continue ;;
      esac
      reg_list | sort | while IFS=$'\t' read -r h id when; do
        mark=""
        [ "$id" != "$me" ] || mark=" この端末"
        [ "$h" != "$cur" ] || [ "$id" != "$me" ] || mark=" この端末・今の名前"
        printf '  %-24s %s  %s%s\n' "$h" "$(printf '%s' "$id" | cut -c1-12)" "$when" "$mark"
      done
    done < <(remotes)
    ;;
  release)
    parse_r "$@"
    [ "${#rest[@]}" -eq 1 ] || die "使い方: git satchel host release <PC名> [-r <バックアップ先>]"
    h=${rest[0]}
    [ "$h" != "$(current)" ] || die "$h は今使っている PC 名なので外せません。先に git satchel host rename で名前を変えてください"
    me=$(sc_device_id) done_any=0
    use_tmp_repo
    while IFS=$'\t' read -r name url; do
      rc=0; reg_release "$url" "$h" "$me" || rc=$?
      case $rc in
        0) log "バックアップ先 $name の登録簿から $h を外しました"; done_any=1 ;;
        3) ;;
        *) warn "バックアップ先 $name に push できませんでした" ;;
      esac
    done < <(remotes)
    [ "$done_any" = 1 ] || die "$h はどのバックアップ先でもこの端末の名前として登録されていません"
    ;;
  -h | --help | help) sed -n '2,17p' "${BASH_SOURCE[0]}" ;;
  *) die "使い方: git satchel host [rename <新しい名前> | list | release <PC名>]" ;;
esac
