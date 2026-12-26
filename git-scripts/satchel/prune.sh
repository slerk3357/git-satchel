#!/usr/bin/env bash
# git satchel prune [<バックアップ先>] [-n | --dry-run] [--no-push]
#   この PC (satchel.host) の clone の記録のうち、この PC にもう無いローカルリポジトリのものを片付ける。
#   同じ PC 名の別の PC があると、そちらの clone もこの PC には無いので片付けの対象に見える。
#   そのため自動では片付けず、このコマンドで一覧を確かめてから実行する (-n で一覧だけ)。
#   片付けた記録も、バックアップ先ブランチの履歴には残る
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
dry=0
push=1
while [ $# -gt 0 ]; do
  case "$1" in
    -n | --dry-run) dry=1; shift ;;
    --no-push) push=0; shift ;;
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,7p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) sc_use_remote "$1"; shift ;;
  esac
done
sc_check_remote
do_sync

host=$(host_label)
me=$(sc_clone_id)
hostdir=$SC_WT/hosts/$(enc "$host")
gone=()
for d in "$hostdir"/clones/*/; do
  [ -f "$d/snapshot.gitconfig" ] || continue
  d=${d%/}
  id=$(git config -f "$d/snapshot.gitconfig" --get snapshot.cloneid || true)
  [ "$id" = "$me" ] && continue
  gd=$(git config -f "$d/snapshot.gitconfig" --get snapshot.gitdir || true)
  sc_clone_alive "$gd" "$id" && continue
  gone+=("$d")
  printf '  %s/%s (%s)\n' "$host" "$(dec "$(basename "$d")")" "$( [ -n "$gd" ] && dirname "$gd" || echo 場所不明)"
done
if [ "${#gone[@]}" -eq 0 ]; then
  log "この PC ($host) から無くなった clone の記録はありません"
  exit 0
fi
if [ "$dry" = 1 ]; then
  log "上の ${#gone[@]} 件が片付けの対象です (-n なしで実行すると片付けます)"
  exit 0
fi
for d in "${gone[@]}"; do rm -rf "$d"; done
git -C "$SC_WT" add -A -- hosts
git -C "$SC_WT" commit -q -m "prune: $host (${#gone[@]} 件, $(now))"
log "上の ${#gone[@]} 件の記録を片付けました"
[ "$push" = 0 ] || do_push
