#!/usr/bin/env bash
# git satchel sync : リモートの satchel ブランチと、この環境のスタッシュ一覧を同期する (プッシュはしない)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
sc_check_remote
sc_check_host_owner
log "同期を開始します"
do_sync
log "同期が完了しました"
