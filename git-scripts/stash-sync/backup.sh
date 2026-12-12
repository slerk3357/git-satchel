#!/usr/bin/env bash
# git backup [--no-snapshot] [--no-push]
#   1. sync (スタッシュ一覧を他の環境と統合)
#   2. この環境の状態を manage-stash の hosts/<ホスト名>/ に書き出す
#      未プッシュのコミット・未 publish のブランチ・各 worktree の未コミットの変更 (ステージ済み・未ステージ・未追跡)
#      submodule は worktrees/<id>/submodules/<パス>/ に入れ子で同じものを書き出す (submodule の stash も含む)
#   3. manage-stash をプッシュ
#   作業ツリー・インデックス・ブランチ・スタッシュ一覧は変更しない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

snapshot=1
push=1
while [ $# -gt 0 ]; do
  case "$1" in
    --no-snapshot) snapshot=0; shift ;;
    --no-push) push=0; shift ;;
    -h|--help) sed -n '2,8p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) die "不明な引数: $1" ;;
  esac
done

log "バックアップ前に同期します"
do_sync

if [ "$snapshot" = 1 ]; then
  host=$(host_label)
  hostdir=$SS_WT/hosts/$(enc "$host")
  new=$SS_STATE_DIR/snapshot-new
  rm -rf "$new"
  bash "$script_dir/snapshot-repo.sh" "$new" "$hostdir" 0
  git config -f "$new/snapshot.gitconfig" snapshot.host "$host"
  rm -rf "$hostdir"
  mkdir -p "$SS_WT/hosts"
  mv "$new" "$hostdir"
  ensure_attributes "$SS_WT"
  git -C "$SS_WT" add -A -- .gitattributes hosts
  if ! git -C "$SS_WT" diff --cached --quiet; then
    git -C "$SS_WT" commit -q -m "backup: $host ($(now))"
    log "この環境 ($host) の状態を保存しました"
  else
    log "前回のバックアップから変化はありません"
  fi
fi

if [ "$push" = 1 ]; then
  do_push
fi
log "バックアップが完了しました"
