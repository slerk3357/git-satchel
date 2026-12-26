#!/usr/bin/env bash
# git satchel <サブコマンド> : 本リポジトリにまだ入れられない分を、自分用のバックアップ先に退避・同期する
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

usage() {
  cat <<'USAGE'
使い方: git satchel <サブコマンド> [オプション]

  init [-r <名前>]     このリポジトリで使えるようにする (PC ごと・リポジトリごとに 1 回)
                       -r, --backup-remote でバックアップ先を名前で選ぶ (省略時は既定のバックアップ先)
  backup [--no-snapshot] [--no-push]
                       stash 一覧を他の PC と統合し、この PC の状態を保存してプッシュする
  sync                 stash 一覧を他の PC と統合するだけ (プッシュしない)
  restore [<PC名>]     PC 名なしで一覧、PC 名ありでその PC の状態を取り込む
  remote [-v]          バックアップ先の一覧。add / rename / remove / get-url / set-url / set-default で管理する
  help                 この説明を表示する

短縮形 (install.sh が、同じ名前の別名が無いときだけ登録): git backup / git sync
USAGE
}

cmd=${1:-help}
[ $# -eq 0 ] || shift
case "$cmd" in
  init | sync | backup | restore | remote) exec bash "$dir/$cmd.sh" "$@" ;;
  help | -h | --help) usage ;;
  *) printf '[satchel] エラー: 知らないサブコマンドです: %s\n\n' "$cmd" >&2; usage >&2; exit 1 ;;
esac
