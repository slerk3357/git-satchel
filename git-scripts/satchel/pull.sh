#!/usr/bin/env bash
# git satchel pull [<バックアップ先>]                    : fetch と merge を続けて行う (プッシュはしない)
# git satchel pull <バックアップ先>/<PC名>[/<clone名>]  : fetch してから、その PC の clone の状態を取り込む
#   バックアップ先: その回だけ使うバックアップ先の名前 (-r / --backup-remote でも同じ)。省略時は init で決めたもの
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,4p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    */*) pc_target=$1; shift ;;   # <バックアップ先>/<PC名>[/<clone名>]
    *) sc_use_remote "$1"; shift ;;
  esac
done
if [ -n "${pc_target:-}" ]; then
  sc_use_remote "${pc_target%%/*}"
  pc_target=${pc_target#*/}
  [ -n "$pc_target" ] || die "PC 名を指定してください (git satchel branch -r で一覧を確認できます)"
fi
sc_check_remote
sc_check_host_name 0
if [ -n "${pc_target:-}" ]; then
  sc_ensure_irepo
  fetch_remote_branch || true
  exec bash "$(dirname "${BASH_SOURCE[0]}")/merge-pc.sh" "$SC_REMOTE_NAME" "$pc_target"
fi
do_sync
log "pull が完了しました"
