#!/usr/bin/env bash
# git satchel merge [<バックアップ先>]
#   このリポジトリの分: 前回 fetch した追跡ブランチを satchel ブランチにマージし、
#   統合したスタッシュ一覧で refs/stash を作り直す
# git satchel merge <バックアップ先>/<PC名>[/<clone名>]
#   別の PC の clone のブランチ・未コミットの変更・submodule を refs/satchel/imported/ の下に取り込む
#   (<clone名> を省くと、その PC の clone すべて。一覧は git satchel branch -r)
# どちらもバックアップ先にはつながない (前回 fetch したものを使う。つないで取ってくるなら git satchel pull)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,9p' "${BASH_SOURCE[0]}"; exit 0 ;;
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
if [ -n "${pc_target:-}" ]; then exec bash "$(dirname "${BASH_SOURCE[0]}")/merge-pc.sh" "$SC_REMOTE_NAME" "$pc_target"; fi
require_worktree
ig rev-parse -q --verify "$SC_REMOTE_REF" >/dev/null ||
  log "$SC_REMOTE_NAME/$SC_BRANCH はまだ fetch していません。この環境のスタッシュ一覧だけを保存します"
do_merge
log "merge が完了しました"
