#!/usr/bin/env bash
# git stash-sync-restore            : バックアップのある環境 (ホスト名) を一覧表示
# git stash-sync-restore <ホスト名> : その環境の状態をこのリポジトリに取り込む
#   - ブランチ           → refs/remotes/stash-sync/<ホスト名>/<ブランチ>  (git branch -r で見える)
#   - 未コミットの変更   → refs/stash-sync/hosts/<ホスト名>/worktrees/<worktree>  (git stash apply --index で戻す)
#   - submodule          → ローカルで初期化済みの同じパスの submodule に、同じものを入れ子で取り込む
#                          (submodule のスタッシュは、まだ無いものだけ git stash store で追加する)
#   作業ツリー・インデックス・ローカルブランチは変更しない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$SS_STATE_DIR"
if fetch_remote_branch; then
  src=$SS_REMOTE_REF
elif git rev-parse -q --verify "refs/heads/$SS_BRANCH" >/dev/null; then
  src=refs/heads/$SS_BRANCH
  warn "リモートを読めないため、手元の $SS_BRANCH から復元します"
else
  die "$SS_BRANCH がありません。git stash-sync-init を実行するか、stashsync.remote を確認してください"
fi
top=$(git rev-parse --show-toplevel)

list_hosts() {
  git ls-tree --name-only "$src:hosts" 2>/dev/null | while IFS= read -r h; do dec "$h"; printf '\n'; done
}

if [ $# -eq 0 ]; then
  hosts=$(list_hosts)
  [ -n "$hosts" ] || { log "まだどの環境のバックアップもありません"; exit 0; }
  log "バックアップのある環境:"
  printf '%s\n' "$hosts" | sed 's/^/  /'
  log "取り込むには: git stash-sync-restore <ホスト名>"
  exit 0
fi

host=$1
hdir=hosts/$(enc "$host")
git cat-file -e "$src:$hdir/snapshot.gitconfig" 2>/dev/null || die "$host のバックアップがありません (git stash-sync-restore で一覧を確認できます)"
hostref=$(ref_safe "$host")

# restore_repo <リポジトリ> <manage-stash 内のディレクトリ> <ref 用の名前> <表示用の名前>
restore_repo() {
  local repo=$1 dir=$2 name=$3 label=$4
  local cfg bundle
  cfg=$(mktemp "$SS_STATE_DIR/restore-cfg.XXXXXX")
  bundle=$(mktemp "$SS_STATE_DIR/restore-bundle.XXXXXX")
  git cat-file blob "$src:$dir/snapshot.gitconfig" >"$cfg"
  git cat-file blob "$src:$dir/snapshot.bundle" >"$bundle" 2>/dev/null || : >"$bundle"

  log "[$label]"
  if git -C "$repo" bundle list-heads "$bundle" >/dev/null 2>&1 &&
     [ -n "$(git -C "$repo" bundle list-heads "$bundle" 2>/dev/null)" ]; then
    if ! git -C "$repo" fetch -q --no-tags --no-recurse-submodules "$bundle" "+$SS_SNAPSHOT_REF:refs/stash-sync/hosts/$name/snapshot" 2>"$SS_STATE_DIR/fetch-error.log"; then
      cat "$SS_STATE_DIR/fetch-error.log" >&2
      git -C "$repo" bundle verify "$bundle" >&2 || true
      warn "$label: 前提となるコミットがありません。先に git fetch (submodule なら git -C <パス> fetch) してから再実行してください"
      rm -f "$cfg" "$bundle"
      return 1
    fi
  fi

  local key val bname sha n
  while read -r key sha; do
    bname=${key#branch.}; bname=${bname%.commit}
    if git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null; then
      git -C "$repo" update-ref "$SS_RESTORED_NS/$name/$bname" "$sha"
      n=$(git config -f "$cfg" "branch.$bname.unpushed" || echo 0)
      printf '  ブランチ %-24s 未プッシュ %s 件%s\n' "$bname" "$n" \
        "$( [ "$(git config -f "$cfg" "branch.$bname.published" || true)" = false ] && echo ' (未 publish)' )"
    fi
  done < <(git config -f "$cfg" --get-regexp '^branch\..*\.commit$' || true)

  local id path wref
  while read -r key val; do
    id=${key#worktree.}; id=${id%.changes}
    path=$(git config -f "$cfg" "worktree.$id.path" || true)
    wref=refs/stash-sync/hosts/$name/worktrees/$(ref_safe "$id")
    git -C "$repo" update-ref "$wref" "$val"
    printf '  未コミットの変更 (%s): git checkout %s && git stash apply --index %s\n' \
      "$path" "$(git -C "$repo" rev-parse --short "$val^1")" "$wref"
  done < <(git config -f "$cfg" --get-regexp '^worktree\..*\.changes$' || true)

  local have added=0
  have=$(git -C "$repo" log -g --format=%H refs/stash -- 2>/dev/null || true)
  while read -r key val; do
    if ! printf '%s\n' "$have" | grep -qx "$val"; then
      git -C "$repo" stash store -m "$(git -C "$repo" log -1 --format=%s "$val")" "$val"
      added=$((added + 1))
    fi
  done < <(git config -f "$cfg" --get-regexp '^stash\.id$' || true)
  [ "$added" -eq 0 ] || printf '  スタッシュを %s 件追加しました\n' "$added"

  local sub subrepo subname
  while read -r key sub; do
    id=${key#worktree.}; id=${id%.submodule}
    subname=$name
    [ "$id" = @main ] || subname=$name@$(ref_safe "$id")
    subrepo=$(git -C "$repo" rev-parse --show-toplevel)/$sub
    if [ -e "$subrepo/.git" ]; then
      restore_repo "$subrepo" "$dir/worktrees/$(enc "$id")/submodules/$(enc "$sub")" "$subname" "$label/$sub" || true
    else
      warn "$label/$sub: この環境では submodule が初期化されていません (git submodule update --init してから再実行してください)"
    fi
  done < <(git config -f "$cfg" --get-regexp '^worktree\..*\.submodule$' || true)
  rm -f "$cfg" "$bundle"
}

restore_repo "$top" "$hdir" "$hostref" "$host"
log "取り込みました。ブランチは stash-sync/$hostref/<ブランチ> として見えます (例: git switch -c <名前> stash-sync/$hostref/<ブランチ>)"
