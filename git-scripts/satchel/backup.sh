#!/usr/bin/env bash
# git satchel backup [--no-snapshot] [--no-push]
#   1. sync (スタッシュ一覧を他の環境と統合)
#   2. この環境の状態を satchel ブランチの hosts/<PC名>/clones/<clone名>/ に書き出す
#      (同じ PC に同じリモートの clone が複数あれば、clone ごとに並べる。clone 名は main の worktree のフォルダ名)
#      未プッシュのコミット・未 publish のブランチ・各 worktree の未コミットの変更 (ステージ済み・未ステージ・未追跡)
#      submodule は worktrees/<id>/submodules/<パス>/ に入れ子で同じものを書き出す (submodule の stash も含む)
#      チェックアウト外に残った submodule のリポジトリは orphans/<.git からのパス>/ にブランチと stash を書き出す
#   3. satchel ブランチをプッシュ
#   作業ツリー・インデックス・ブランチ・スタッシュ一覧は変更しない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
sc_check_remote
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

# チェックアウト外に残った submodule のリポジトリ (<.git>/modules・<.git>/worktrees/*/modules の下) を探す。
# いまどこかの worktree で初期化されている submodule は worktree の下に保存するので除く。出力は <.git> からの相対パス
orphan_module_dirs() {
  local active d rel
  active=$(git worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r wt; do
      [ -d "$wt" ] || continue
      git -C "$wt" submodule foreach --quiet --recursive 'git rev-parse --absolute-git-dir' 2>/dev/null || true
    done | while IFS= read -r g; do (cd "$g" 2>/dev/null && pwd -P); done)
  { find "$SC_COMMON_DIR/modules" "$SC_COMMON_DIR"/worktrees/*/modules -type f -name HEAD 2>/dev/null || true; } |
    while IFS= read -r f; do
      d=$(dirname "$f")
      [ -d "$d/objects" ] && [ -f "$d/config" ] || continue
      d=$(cd "$d" && pwd -P)
      printf '%s\n' "$active" | grep -qxF -- "$d" && continue
      rel=${d#"$(cd "$SC_COMMON_DIR" && pwd -P)"/}
      printf '%s\n' "$rel"
    done | sort
}

if [ "$snapshot" = 1 ]; then
  host=$(host_label)
  me=$(sc_clone_id)
  machine=$(sc_machine_id)
  hostdir=$SC_WT/hosts/$(enc "$host")
  mkdir -p "$hostdir/clones"

  # このPCの clone の記録を見る: 自分の記録を探し、この PC から消えた clone の記録は片付ける
  mine=""
  for d in "$hostdir"/clones/*/; do
    [ -f "$d/snapshot.gitconfig" ] || continue
    d=${d%/}
    id=$(git config -f "$d/snapshot.gitconfig" --get snapshot.cloneid || true)
    if [ "$id" = "$me" ]; then mine=$d; continue; fi
    [ "$(git config -f "$d/snapshot.gitconfig" --get snapshot.machineid || true)" = "$machine" ] || continue
    if ! sc_clone_alive "$(git config -f "$d/snapshot.gitconfig" --get snapshot.gitdir || true)" "$id"; then
      rm -rf "$d"
      log "この PC から無くなった clone $(dec "$(basename "$d")") の記録を片付けました"
    fi
  done
  if [ -z "$mine" ]; then   # 初めての clone: フォルダ名を clone 名にし、重なったら -2, -3, ... を付ける
    base=$(sc_clone_basename); name=$base; n=1
    while [ -e "$hostdir/clones/$(enc "$name")" ]; do n=$((n + 1)); name=$base-$n; done
    mine=$hostdir/clones/$(enc "$name")
  fi
  clone=$(dec "$(basename "$mine")")

  new=$SC_STATE_DIR/snapshot-new
  rm -rf "$new"
  bash "$script_dir/snapshot-repo.sh" "$new" "$mine" 0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    odir=$new/orphans/$(enc "$rel")
    # 作業ツリーはもう無いことが多い (core.worktree の先が無いと git が止まる) ので、git dir 自身を仮に指す。
    # gitdir-only では作業ツリーには触れない
    (export GIT_DIR=$SC_COMMON_DIR/$rel GIT_WORK_TREE=$SC_COMMON_DIR/$rel; bash "$script_dir/snapshot-repo.sh" "$odir" "$mine/orphans/$(enc "$rel")" 1 gitdir-only) ||
      { warn "$rel を保存できませんでした"; continue; }
    if git config -f "$odir/snapshot.gitconfig" --get snapshot.head >/dev/null; then
      git config -f "$new/snapshot.gitconfig" --add snapshot.orphan "$rel"
    else
      rm -rf "$odir"   # 未プッシュのコミットも stash も無ければ保存しない
    fi
  done < <(orphan_module_dirs)
  git config -f "$new/snapshot.gitconfig" snapshot.host "$host"
  git config -f "$new/snapshot.gitconfig" snapshot.clone "$clone"
  git config -f "$new/snapshot.gitconfig" snapshot.cloneid "$me"
  git config -f "$new/snapshot.gitconfig" snapshot.machineid "$machine"
  git config -f "$new/snapshot.gitconfig" snapshot.gitdir "$SC_COMMON_DIR"
  rm -rf "$mine"
  mv "$new" "$mine"
  ensure_attributes "$SC_WT"
  git -C "$SC_WT" add -A -- .gitattributes hosts
  if ! git -C "$SC_WT" diff --cached --quiet; then
    git -C "$SC_WT" commit -q -m "backup: $host/$clone ($(now))"
    log "この環境 ($host/$clone) の状態を保存しました"
  else
    log "前回のバックアップから変化はありません"
  fi
fi

if [ "$push" = 1 ]; then
  do_push
fi
log "バックアップが完了しました"
