#!/usr/bin/env bash
# git satchel <サブコマンド> : 本リポジトリにまだ入れられない分を、自分用のバックアップ先に退避・同期する
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

usage() {
  cat <<'USAGE'
使い方: git satchel <サブコマンド> [引数・オプション]

  init [-r <名前>]            このリポジトリで使えるようにする (PC ごと・リポジトリごとに 1 回)
                              -r, --backup-remote でバックアップ先を名前で選ぶ (省略時は既定のバックアップ先)
  backup [<名前>] [--no-snapshot] [--no-push]
                              stash 一覧を他の PC と統合し、この PC の状態を保存してプッシュする
                              <名前> でその回だけバックアップ先を選ぶ (git push <remote> と同じ)
  sync [<名前>]               stash 一覧を他の PC と統合するだけ (プッシュしない)
  restore [-r <名前>] [<PC名>[/<clone名>]]
                              PC 名なしで一覧、ありでその PC (の clone) の状態を取り込む
  prune [<名前>] [-n]         この PC から無くなった clone の記録を片付ける (-n で一覧だけ)
  remote [-v]                 バックアップ先の一覧。add / rename / remove / get-url / set-url / set-default で管理する
  host [rename <新しい名前>]  この PC の名前を表示する・変える (記録は次の backup で新しい名前へ移す)
  help                        この説明を表示する

worktree や submodule の中で実行しても、親のリポジトリ (いちばん外側) を対象にします。
短縮形 (install.sh が、同じ名前の別名やコマンドが無いときだけ登録): git backup / git sync
短縮形にも同じ引数・オプションを渡せます (例: git backup work --no-push)
USAGE
}

# submodule の中で実行されたら、親のリポジトリ (いちばん外側) に移る。
# ただし途中に、それ自体で git satchel init 済みのリポジトリがあり、その外側が未設定なら、そこで止まる
goto_top() {
  local top sp found=""
  # git がエイリアスに渡す GIT_DIR などがあると、ほかのフォルダを git -C で調べても同じリポジトリを見てしまう。
  # エイリアスはカレントのリポジトリの最上位で動くので、外してもそのリポジトリを指すことは変わらない
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX
  top=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  [ -z "$(git -C "$top" config --local --get satchel.remote 2>/dev/null || true)" ] || found=$top
  while sp=$(git -C "$top" rev-parse --show-superproject-working-tree 2>/dev/null) && [ -n "$sp" ]; do
    top=$sp
    [ -z "$(git -C "$top" config --local --get satchel.remote 2>/dev/null || true)" ] || found=$top
  done
  [ -n "$found" ] || found=$top
  if [ "$found" != "$(git rev-parse --show-toplevel)" ]; then
    printf '[satchel] submodule の中なので、親のリポジトリ %s を対象にします\n' "$found" >&2
  fi
  cd "$found"
}

cmd=${1:-help}
[ $# -eq 0 ] || shift
case "$cmd" in
  init | sync | backup | restore | prune) goto_top; exec bash "$dir/$cmd.sh" "$@" ;;
  remote) exec bash "$dir/remote.sh" "$@" ;;
  host) exec bash "$dir/host.sh" "$@" ;;
  help | -h | --help) usage ;;
  *) printf '[satchel] エラー: 知らないサブコマンドです: %s\n\n' "$cmd" >&2; usage >&2; exit 1 ;;
esac
