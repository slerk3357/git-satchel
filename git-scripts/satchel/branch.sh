#!/usr/bin/env bash
# git satchel branch -r [<バックアップ先>] : fetch 済みの追跡ブランチにある <バックアップ先>/<PC名>/<clone名> を並べる
#   git satchel merge <バックアップ先>/<PC名>/<clone名> で取り込める。バックアップ先にはつながない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
remote_flag=0 only=""
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --remotes) remote_flag=1; shift ;;
    -h | --help) sed -n '2,3p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) only=$1; shift ;;
  esac
done
[ "$remote_flag" = 1 ] || die "使い方: git satchel branch -r [<バックアップ先>] (satchel のブランチは追跡ブランチの一覧だけ表示できます)"
sc_ensure_irepo
found=0
while IFS= read -r ref; do
  rk=${ref#refs/remotes/}; rk=${rk%/"$SC_BRANCH"}
  [ -z "$only" ] || [ "$rk" = "$(printf '%s' "$only" | tr -c 'A-Za-z0-9._@-' '-')" ] || continue
  while IFS= read -r h; do
    while IFS= read -r c; do
      printf '  %s/%s/%s\n' "$rk" "$(dec "$h")" "$(dec "$c")"; found=1
    done < <(ig ls-tree --name-only "$ref:hosts/$h/clones" 2>/dev/null || true)
  done < <(ig ls-tree --name-only "$ref:hosts" 2>/dev/null || true)
done < <(ig for-each-ref --format='%(refname)' "refs/remotes/*/$SC_BRANCH" 2>/dev/null || true)
[ "$found" = 1 ] || log "まだ何もありません。git satchel fetch でバックアップ先の最新を取ってきてください"
exit 0
