#!/usr/bin/env bash
# git satchel sync [<バックアップ先>] : バックアップ先の satchel ブランチと、この環境のスタッシュ一覧を同期する (プッシュはしない)
#   バックアップ先: その回だけ使うバックアップ先の名前 (-r / --backup-remote でも同じ)。省略時は init で決めたもの
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,3p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) sc_use_remote "$1"; shift ;;
  esac
done
sc_check_remote
sc_check_host_name 0
log "同期を開始します"
do_sync
log "同期が完了しました"
