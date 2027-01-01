#!/usr/bin/env bash
# git satchel restore                      : バックアップのある環境 (PC名/clone名) を一覧表示
# git satchel restore <PC名>               : その PC の clone すべての状態をこのリポジトリに取り込む
# git satchel restore <PC名>/<clone名>     : その clone だけ取り込む
#   -r <名前> / --backup-remote <名前>      : その回だけ別のバックアップ先から取り込む
#   - ブランチ           → refs/remotes/satchel/<PC名>/<clone名>/<ブランチ>  (git branch -r で見える)
#   - 未コミットの変更   → refs/satchel/hosts/<PC名>/<clone名>/worktrees/<worktree>  (git stash apply --index で戻す)
#   - submodule          → ローカルで初期化済みの同じパスの submodule に、同じものを入れ子で取り込む
#                          (submodule のスタッシュは、まだ無いものだけ git stash store で追加する)。
#                          この PC で初期化されていなければ取り込まないので、git submodule update --init のあと再実行する
#   - チェックアウト外に残っていた submodule のリポジトリ
#                        → この PC の同じ submodule のリポジトリ (<.git>/modules/...) に、ブランチと stash を取り込む
#   作業ツリー・インデックス・ローカルブランチは変更しない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; sc_use_remote "$2"; shift 2 ;;
    --backup-remote=*) sc_use_remote "${1#*=}"; shift ;;
    -h | --help) sed -n '2,15p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) args+=("$1"); shift ;;
  esac
done
[ "${#args[@]}" -le 1 ] || die "PC名/clone名 は 1 つだけ指定してください"
set -- ${args[@]+"${args[@]}"}
sc_check_remote

mkdir -p "$SC_STATE_DIR"
if fetch_remote_branch; then
  src=$SC_REMOTE_REF
elif git rev-parse -q --verify "refs/heads/$SC_BRANCH" >/dev/null; then
  src=refs/heads/$SC_BRANCH
  warn "リモートを読めないため、手元の $SC_BRANCH から復元します"
else
  die "$SC_BRANCH がありません。git satchel init を実行するか、git satchel remote -v でバックアップ先を確認してください"
fi
top=$(git rev-parse --show-toplevel)

list_clones() { # <PC名 (enc 済み)> の clone 名 (enc 済み) を並べる
  git ls-tree --name-only "$src:hosts/$1/clones" 2>/dev/null || true
}

if [ $# -eq 0 ]; then
  out=$(git ls-tree --name-only "$src:hosts" 2>/dev/null | while IFS= read -r h; do
      list_clones "$h" | while IFS= read -r c; do printf '%s/%s\n' "$(dec "$h")" "$(dec "$c")"; done
    done)
  [ -n "$out" ] || { log "まだどの環境のバックアップもありません"; exit 0; }
  log "バックアップのある環境 (PC名/clone名):"
  printf '%s\n' "$out" | sed 's/^/  /'
  log "取り込むには: git satchel restore <PC名> (その PC の clone すべて) または git satchel restore <PC名>/<clone名>"
  exit 0
fi

host=${1%%/*}
want=""
case "$1" in */*) want=${1#*/} ;; esac
hdir=hosts/$(enc "$host")
clones=$(list_clones "$(enc "$host")")
[ -n "$clones" ] || die "$host のバックアップがありません (git satchel restore で一覧を確認できます)"
if [ -n "$want" ]; then
  printf '%s\n' "$clones" | grep -qxF -- "$(enc "$want")" || die "$host/$want のバックアップがありません (git satchel restore で一覧を確認できます)"
  clones=$(enc "$want")
fi
hostref=$(ref_safe "$host")

# restore_repo <リポジトリ> <satchel ブランチ内のディレクトリ> <ref 用の名前> <表示用の名前> [<git dir>]
#   git dir を渡すと、作業ツリーの無いリポジトリ (チェックアウト外の submodule) として扱う
restore_repo() {
  local repo=$1 dir=$2 name=$3 label=$4 gd=${5:-}
  local cfg bundle
  rg() { if [ -n "$gd" ]; then git --git-dir="$gd" --work-tree="$gd" "$@"; else git -C "$repo" "$@"; fi; }
  cfg=$(mktemp "$SC_STATE_DIR/restore-cfg.XXXXXX")
  bundle=$(mktemp "$SC_STATE_DIR/restore-bundle.XXXXXX")
  git cat-file blob "$src:$dir/snapshot.gitconfig" >"$cfg"
  git cat-file blob "$src:$dir/snapshot.bundle" >"$bundle" 2>/dev/null || : >"$bundle"

  log "[$label]"
  # 保存した PC とこの PC で origin の URL が違えば、submodule の URL が変わった可能性を案内する
  local saved_url here_url url_hint=""
  saved_url=$(git config -f "$cfg" --get repo.origin || true)
  here_url=$(rg config --get remote.origin.url 2>/dev/null | sed 's#://[^/@]*@#://#' || true)
  if [ -n "$saved_url" ] && [ -n "$here_url" ] && [ "$saved_url" != "$here_url" ]; then
    warn "$label: origin の URL が、保存した PC では ${saved_url}、この PC では $here_url です"
    case "$label" in
      */*) url_hint="submodule の URL が変わったなら、親のリポジトリで git submodule sync --recursive を実行し、git -C <パス> fetch してから再実行してください"
           warn "$label: $url_hint" ;;
    esac
  fi
  if [ -n "$(rg bundle list-heads "$bundle" 2>/dev/null)" ]; then
    if ! rg fetch -q --no-tags --no-recurse-submodules "$bundle" "+$SC_SNAPSHOT_REF:refs/satchel/hosts/$name/snapshot" 2>"$SC_STATE_DIR/fetch-error.log"; then
      cat "$SC_STATE_DIR/fetch-error.log" >&2
      rg bundle verify "$bundle" >&2 || true
      warn "$label: 前提となるコミットがありません。先に git fetch (submodule なら git -C <パス> fetch) してから再実行してください"
      [ -z "$url_hint" ] || warn "$label: $url_hint"
      rm -f "$cfg" "$bundle"
      return 1
    fi
  fi

  local key val bname sha n
  while read -r key sha; do
    bname=${key#branch.}; bname=${bname%.commit}
    if rg cat-file -e "$sha^{commit}" 2>/dev/null; then
      rg update-ref "$SC_RESTORED_NS/$name/$bname" "$sha"
      n=$(git config -f "$cfg" "branch.$bname.unpushed" || echo 0)
      printf '  ブランチ %-24s 未プッシュ %s 件%s\n' "$bname" "$n" \
        "$( [ "$(git config -f "$cfg" "branch.$bname.published" || true)" = false ] && echo ' (未 publish)' )"
    fi
  done < <(git config -f "$cfg" --get-regexp '^branch\..*\.commit$' || true)

  local id path wref
  while read -r key val; do
    id=${key#worktree.}; id=${id%.changes}
    path=$(git config -f "$cfg" "worktree.$id.path" || true)
    wref=refs/satchel/hosts/$name/worktrees/$(ref_safe "$id")
    rg update-ref "$wref" "$val"
    printf '  未コミットの変更 (%s): git checkout %s && git stash apply --index %s\n' \
      "$path" "$(rg rev-parse --short "$val^1")" "$wref"
  done < <(git config -f "$cfg" --get-regexp '^worktree\..*\.changes$' || true)

  local have added=0
  have=$(rg log -g --format=%H refs/stash -- 2>/dev/null || true)
  while read -r key val; do
    if ! printf '%s\n' "$have" | grep -qx "$val"; then
      rg stash store -m "$(rg log -1 --format=%s "$val")" "$val"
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
      warn "$label/$sub: この環境では submodule が初期化されていません。git submodule update --init --recursive のあと、もう一度 git satchel restore を実行すると取り込めます"
    fi
  done < <(git config -f "$cfg" --get-regexp '^worktree\..*\.submodule$' || true)

  # チェックアウト外に残っていた submodule のリポジトリ: この PC の同じ submodule のリポジトリに取り込む
  local rel target oname common
  common=$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd)
  while read -r key rel; do
    oname=$name; target=$common/$rel
    case "$rel" in
      worktrees/*/modules/*)   # 別の worktree 用だったものは、main の worktree 用の同じ submodule に取り込む
        local wt=${rel#worktrees/}; wt=${wt%%/*}
        oname=$name@$(ref_safe "$wt")
        [ -d "$target/objects" ] || target=$common/modules/${rel#worktrees/*/modules/} ;;
    esac
    if [ -d "$target/objects" ]; then
      restore_repo "$repo" "$dir/orphans/$(enc "$rel")" "$oname" "$label/$rel (チェックアウト外)" "$target" || true
    else
      warn "$label/$rel: この環境には同じ submodule のリポジトリがありません。git submodule update --init で作ったあと、もう一度 git satchel restore を実行すると取り込めます"
    fi
  done < <([ -n "$gd" ] || git config -f "$cfg" --get-regexp '^snapshot\.orphan$' || true)
  rm -f "$cfg" "$bundle"
}

while IFS= read -r c; do
  [ -n "$c" ] || continue
  clone=$(dec "$c")
  restore_repo "$top" "$hdir/clones/$c" "$hostref/$(ref_safe "$clone")" "$host/$clone"
done <<<"$clones"
log "取り込みました。ブランチは satchel/$hostref/<clone名>/<ブランチ> として見えます (例: git switch -c <名前> satchel/$hostref/<clone名>/<ブランチ>)"
