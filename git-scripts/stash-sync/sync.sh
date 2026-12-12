#!/usr/bin/env bash
# git sync : リモートの manage-stash と、この環境のスタッシュ一覧を同期する (プッシュはしない)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
log "同期を開始します"
do_sync
log "同期が完了しました"
