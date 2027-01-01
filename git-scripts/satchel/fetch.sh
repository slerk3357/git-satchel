#!/usr/bin/env bash
# git satchel fetch [<バックアップ先>] : バックアップ先の satchel ブランチを、内部リポジトリの追跡ブランチに取ってくるだけ
#   スタッシュ一覧・satchel ブランチ・本リポジトリのブランチは変えない。取り込むには git satchel merge
#   バックアップ先: その回だけ使うバックアップ先の名前 (-r / --backup-remote でも同じ)。省略時は init で決めたもの
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,4p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) sc_use_remote "$1"; shift ;;
  esac
done
sc_check_remote
sc_ensure_irepo
sc_check_host_name 0
before=$(ig rev-parse -q --verify "$SC_REMOTE_REF" || true)
rc=0; remote_branch_exists || rc=$?
case $rc in
  1) log "バックアップ先 $SC_REMOTE_NAME に $SC_BRANCH はまだありません"; exit 0 ;;
  2) die "バックアップ先 $SC_REMOTE_NAME ($SC_REMOTE) に接続できません" ;;
esac
ig fetch -q --no-tags --no-recurse-submodules "$SC_REMOTE" "+refs/heads/$SC_BRANCH:$SC_REMOTE_REF"
after=$(ig rev-parse -q --verify "$SC_REMOTE_REF")
if [ "$before" = "$after" ]; then
  log "$SC_REMOTE_NAME/$SC_BRANCH は前回から変わっていません"
else
  log "$SC_REMOTE_NAME/$SC_BRANCH を取ってきました (${before:0:7}..${after:0:7})"
fi
if sc_irepo_ready && ! ig merge-base --is-ancestor "$SC_REMOTE_REF" "refs/heads/$SC_BRANCH" 2>/dev/null; then
  log "まだマージしていない変更があります。git satchel merge で取り込めます"
fi
