#!/usr/bin/env bash
# git satchel branch [--list] [-v] [--merged | --no-merged] [<パターン>...]
#                                      : 手元の satchel ブランチにあるバックアップ <PC名>/<clone名> を並べる
#                                        (この clone のものに * を付ける)
# git satchel branch -r [--list] [-v] [--merged | --no-merged] [<パターン>...]
#                                      : fetch 済みの追跡ブランチにある <バックアップ先>/<PC名>/<clone名> を並べる
# git satchel branch -a [--list] ...  : 両方 (追跡ブランチの分は remotes/<バックアップ先>/<PC名>/<clone名>)
# git satchel branch --show-current    : この clone のバックアップの <PC名>/<clone名>
#   -l, --list       : <パターン> (シェルのワイルドカード) に合うものだけ並べる。-r・-a で絞るときは必ず付ける (git branch と同じ)
#   -v, -vv, --verbose : そのバックアップを最後に変えたコミットの ID と件名も出す
#   --merged / --no-merged : このリポジトリに取り込んだ (git satchel merge <バックアップ先>/<PC名>/<clone名>) もの / まだのもの
#   git satchel merge <バックアップ先>/<PC名>/<clone名> で取り込める。バックアップ先にはつながない
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mode=local list=0 verbose=0 merged="" show_current=0 patterns=()
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --remotes) mode=remote ;;
    -a | --all) mode=all ;;
    -l | --list) list=1 ;;
    -v | -vv | --verbose) verbose=1 ;;
    --merged) merged=yes ;;
    --no-merged) merged=no ;;
    --show-current) show_current=1 ;;
    -d | -D | --delete | -m | -M | --move | -c | -C | --copy)
      die "git satchel branch ではバックアップの記録を消したり名前を変えたりしません。この PC から無くなった clone の記録は git satchel prune で片付けます" ;;
    -h | --help) sed -n '2,13p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "対応していないオプションです: $1 (git satchel branch -h で一覧)" ;;
    *) patterns+=("$1") ;;
  esac
  shift
done
if [ "${#patterns[@]}" -gt 0 ] && [ "$list" = 0 ]; then
  [ "$mode" = local ] && die "git satchel branch ではバックアップを作りません。絞り込むなら git satchel branch --list <パターン>" ||
    die "-a と -r は名前を取りません。絞り込むなら -a|-r --list <パターン> (git branch と同じ)"
fi
sc_ensure_irepo

# この clone の <PC名>/<clone名> (手元の satchel ブランチに、同じ clone-id の記録があれば)
current() {
  local ref=refs/heads/$SC_BRANCH host id c f
  ig rev-parse -q --verify "$ref" >/dev/null || return 0
  host=$(host_label); id=$(cat "$SC_STATE_DIR/clone-id" 2>/dev/null || true)
  [ -n "$id" ] || return 0
  f=$(mktemp "$SC_STATE_DIR/branch-cfg.XXXXXX")
  while IFS= read -r c; do
    ig cat-file blob "$ref:hosts/$(enc "$host")/clones/$c/snapshot.gitconfig" >"$f" 2>/dev/null || continue
    if [ "$(git config -f "$f" --get snapshot.cloneid || true)" = "$id" ]; then printf '%s/%s\n' "$host" "$(dec "$c")"; break; fi
  done < <(ig ls-tree --name-only "$ref:hosts/$(enc "$host")/clones" 2>/dev/null || true)
  rm -f "$f"
}
if [ "$show_current" = 1 ]; then current; exit 0; fi

# <ref> の中の PC名<TAB>clone名 (enc 済み)
entries() {
  local h c
  while IFS= read -r h; do
    while IFS= read -r c; do printf '%s\t%s\n' "$h" "$c"; done < <(ig ls-tree --name-only "$1:hosts/$h/clones" 2>/dev/null || true)
  done < <(ig ls-tree --name-only "$1:hosts" 2>/dev/null || true)
}
matches() { # <名前>
  local p
  [ "${#patterns[@]}" -gt 0 ] || return 0
  for p in "${patterns[@]}"; do
    # shellcheck disable=SC2053
    [[ $1 == $p ]] && return 0
  done
  return 1
}
is_merged() { # <バックアップ先の key> <PC名> <clone名>
  local base=$SC_RESTORED_NS/$1 pc clone
  pc=$(ref_safe "$2"); clone=$(ref_safe "$3")
  [ -n "$(git for-each-ref --count=1 --format=x "$base/branches/$pc/$clone/" "$base/worktrees/$pc/$clone/" "$base/snapshots/$pc/$clone" 2>/dev/null)" ]
}
show() { # <ref> <表示の前置き> <取り込み先の key> <この clone の名前>
  local ref=$1 prefix=$2 key=$3 cur=$4 h c pc clone name mark
  while IFS=$'\t' read -r h c; do
    pc=$(dec "$h"); clone=$(dec "$c"); name=$prefix$pc/$clone
    matches "${name#remotes/}" || matches "$name" || continue
    case "$merged" in
      yes) is_merged "$key" "$pc" "$clone" || continue ;;
      no) is_merged "$key" "$pc" "$clone" && continue ;;
    esac
    mark=' '; [ -z "$prefix" ] && [ "$pc/$clone" = "$cur" ] && mark='*'
    if [ "$verbose" = 1 ]; then
      printf '%s %s %s\n' "$mark" "$name" "$(ig log -1 --format='%h %s' "$ref" -- "hosts/$h/clones/$c")"
    else
      printf '%s %s\n' "$mark" "$name"
    fi
  done < <(entries "$ref")
}

found=""
if [ "$mode" != remote ] && ig rev-parse -q --verify "refs/heads/$SC_BRANCH" >/dev/null; then
  found=$(show "refs/heads/$SC_BRANCH" "" "$SC_REMOTE_KEY" "$(current)")
  [ -z "$found" ] || printf '%s\n' "$found"
fi
if [ "$mode" != local ]; then
  while IFS= read -r ref; do
    rk=${ref#refs/remotes/}; rk=${rk%/"$SC_BRANCH"}
    out=$(show "$ref" "$( [ "$mode" = all ] && echo "remotes/")$rk/" "$rk" "")
    [ -z "$out" ] || { printf '%s\n' "$out"; found=1; }
  done < <(ig for-each-ref --format='%(refname)' "refs/remotes/*/$SC_BRANCH" 2>/dev/null || true)
fi
if [ -z "$found" ] && [ "${#patterns[@]}" -eq 0 ] && [ -z "$merged" ]; then
  if [ "$mode" = local ]; then log "手元の satchel ブランチにはまだバックアップがありません (git satchel pull または backup のあとに出ます)"
  else log "まだ何もありません。git satchel fetch でバックアップ先の最新を取ってきてください"; fi
fi
exit 0
