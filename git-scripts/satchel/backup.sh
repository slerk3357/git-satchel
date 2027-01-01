#!/usr/bin/env bash
# git satchel backup [<バックアップ先>] [--no-snapshot] [--no-push]
#   バックアップ先: その回だけ使うバックアップ先の名前 (-r / --backup-remote でも同じ)。省略時は init で決めたもの
#   1. pull (スタッシュ一覧を他の環境と統合)
#   2. この環境の状態を satchel ブランチの hosts/<PC名>/clones/<clone名>/ に書き出す
#      (同じ PC に同じリモートの clone が複数あれば、clone ごとに並べる。clone 名は main の worktree のフォルダ名)
#      未プッシュのコミット・未 publish のブランチ・各 worktree の未コミットの変更 (ステージ済み・未ステージ・未追跡)
#      submodule は worktrees/<id>/submodules/<パス>/ に入れ子で同じものを書き出す (submodule の stash も含む)
#      チェックアウト外に残った submodule のリポジトリは orphans/<.git からのパス>/ にブランチと stash を書き出す
#   3. satchel ブランチをプッシュ
#   作業ツリー・インデックス・ブランチ・スタッシュ一覧は変更しない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

snapshot=1
push=1
while [ $# -gt 0 ]; do
  case "$1" in
    --no-snapshot) snapshot=0; shift ;;
    --no-push) push=0; shift ;;
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) sc_use_remote "$1"; shift ;;   # git push <remote> と同じく、バックアップ先の名前
  esac
done
sc_check_remote
sc_check_host_name "$push"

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
  hostdir=$SC_WT/hosts/$(enc "$host")
  mkdir -p "$hostdir/clones"

  # この PC の clone の記録から自分 (clone-id が同じもの) を探し、この PC から無くなった clone の記録は片付ける。
  # PC 名は端末ごとに 1 つ (登録簿で確かめる) なので、記録したパスに同じ clone-id の clone が無ければ消えたと分かる。
  # この端末がリネーム前に使っていた PC 名 (登録簿でこの端末のもの) の記録も同じように見て、自分の記録は新しい名前の下へ移す。
  # 登録簿で確かめられなかったとき (つながらないなど) は、今の PC 名の下だけを見て、片付けもしない
  mine="" old_mine=""
  dirs=("$hostdir")
  if [ "$SC_HOST_CONFIRMED" = 1 ]; then
    while IFS= read -r o; do
      [ -n "$o" ] && [ "$o" != "$host" ] && [ -d "$SC_WT/hosts/$(enc "$o")/clones" ] && dirs+=("$SC_WT/hosts/$(enc "$o")")
    done < <(cd "$SC_IREPO" && reg_names_of "$(sc_device_id)")
  fi
  for hd in "${dirs[@]}"; do
    for d in "$hd"/clones/*/; do
      [ -f "$d/snapshot.gitconfig" ] || continue
      d=${d%/}
      id=$(git config -f "$d/snapshot.gitconfig" --get snapshot.cloneid || true)
      if [ "$id" = "$me" ]; then
        if [ "$hd" = "$hostdir" ]; then mine=$d; else old_mine=$d; fi
        continue
      fi
      [ "$SC_HOST_CONFIRMED" = 1 ] || continue
      if ! sc_clone_alive "$(git config -f "$d/snapshot.gitconfig" --get snapshot.gitdir || true)" "$id"; then
        rm -rf "$d"
        log "この PC から無くなった clone $(dec "$(basename "$d")") の記録を片付けました"
      fi
    done
  done
  if [ -n "$mine" ] && [ -n "$old_mine" ]; then rm -rf "$old_mine"; old_mine=""; fi   # 移し終わっている古い記録
  if [ -z "$mine" ] && [ -n "$old_mine" ]; then   # リネーム前の名前の下にあった自分の記録を引き継ぐ
    base=$(sc_clone_basename); name=$base; n=1   # 新しい PC 名の下で、フォルダ名から付け直す
    while [ -e "$hostdir/clones/$(enc "$name")" ]; do n=$((n + 1)); name=$base-$n; done
    mkdir -p "$hostdir/clones"
    mv "$old_mine" "$hostdir/clones/$(enc "$name")"
    mine=$hostdir/clones/$(enc "$name")
    log "PC 名が変わったので、$(dec "$(basename "$(dirname "$(dirname "$old_mine")")")")/$(dec "$(basename "$old_mine")") の記録を $host/$name に移しました"
  fi
  # 空になった古い PC 名のフォルダを消す
  for hd in "${dirs[@]}"; do
    [ "$hd" = "$hostdir" ] && continue
    [ -n "$(ls -A "$hd/clones" 2>/dev/null)" ] || rm -rf "$hd"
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
