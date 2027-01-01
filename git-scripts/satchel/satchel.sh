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
  fetch [<名前>]              バックアップ先の最新を、内部リポジトリの追跡ブランチに取ってくるだけ
  merge [<名前>]              fetch したものを取り込み、stash 一覧を他の PC と統合する (つながない)
  merge <名前>/<PC名>[/<clone名>]
                              別の PC の clone のブランチや未コミットの変更を refs/satchel/imported/ の下に取り込む
  pull [<名前>[/<PC名>[/<clone名>]]]
                              fetch と merge を続けて行う (プッシュはしない)
  branch [-r | -a] [--list] [-v] [--merged | --no-merged] [<パターン>...]
                              手元のバックアップ <PC名>/<clone名> (-r で fetch 済みの <名前>/<PC名>/<clone名>) を並べる
                              (git branch と同じ使い方。--show-current でこの clone のバックアップの名前)
  prune [<名前>] [-n]         この PC から無くなった clone の記録を片付ける (-n で一覧だけ)
  remote [-v]                 バックアップ先の一覧。add / rename / remove / get-url / set-url / set-default で管理する
  host [rename | list | release]
                              この PC の名前を表示する・変える (記録は次の backup で新しい名前へ移す)。
                              list で登録簿の一覧、release でこの端末の古い名前を手放す
  config list | get | set | unset [--local | --global] [--show-scope] [--show-origin] ...
                              satchel の設定を git config と同じ使い方で読む・変える
                              get --all で、今いる場所から見た設定の重なりをすべて出す
  deinit [-n]                 このリポジトリから git-satchel が作ったものをすべて消す (-n で一覧だけ)
  help                        この説明を表示する

worktree や submodule の中で実行しても、親のリポジトリ (いちばん外側) を対象にします。
git-satchel が本リポジトリに作るのは <.git>/satchel・refs/satchel/・satchel.* の設定だけです。
短縮形 (install.sh が、同じ名前の別名やコマンドが無いときだけ登録): git backup / git sync (= git satchel pull)
短縮形にも同じ引数・オプションを渡せます (例: git backup work --no-push)
USAGE
}

source "$dir/locate.sh"

# submodule の中で実行されたら、親のリポジトリ (いちばん外側) に移る。
# ただし途中に、それ自体で git satchel init 済みのリポジトリがあり、その外側が未設定なら、そこで止まる
goto_top() {
  sc_clear_git_env
  sc_locate || return 0
  local found=${LOC_PATH[LOC_TARGET]}
  if [ "$LOC_TARGET" -gt 0 ]; then
    printf '[satchel] submodule の中なので、親のリポジトリ %s を対象にします\n' "$found" >&2
  fi
  cd "$found"
}

cmd=${1:-help}
[ $# -eq 0 ] || shift
case "$cmd" in
  init | backup | fetch | merge | pull | branch | prune | deinit) goto_top; exec bash "$dir/$cmd.sh" "$@" ;;
  remote) exec bash "$dir/remote.sh" "$@" ;;
  host) goto_top; exec bash "$dir/host.sh" "$@" ;;
  config) exec bash "$dir/config.sh" "$@" ;;   # 今いる場所を見るので、移らない
  __complete) exec bash "$dir/complete.sh" "$@" ;;
  help | -h | --help) usage ;;
  *) printf '[satchel] エラー: 知らないサブコマンドです: %s\n\n' "$cmd" >&2; usage >&2; exit 1 ;;
esac
