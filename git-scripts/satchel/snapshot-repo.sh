#!/usr/bin/env bash
# 内部用 (git satchel backup から呼ばれる): カレントのリポジトリの「この環境にしか無いもの」を書き出す
#   snapshot-repo.sh <出力先> <前回の出力先> <stash も含める 0|1> [gitdir-only]
#   gitdir-only: 作業ツリーの無いリポジトリ (チェックアウト外に残った submodule。GIT_DIR で指定) 用。
#                ブランチと stash だけを書き出し、worktree と submodule は見ない
#
# 出力先に作るもの:
#   snapshot.gitconfig : ブランチ・worktree・submodule・(stash) の一覧
#   snapshot.bundle    : 未プッシュのコミット・未 publish のブランチ・各 worktree の未コミットの変更・(stash) の中身
#                        (リモート追跡ブランチにあるコミットは前提として ID だけ参照する)
#   worktrees/<id>/submodules/<パス>/ : 初期化済みの submodule ごとに同じ形で入れ子に作る
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

out=$1 prev=$2 with_stash=${3:-0} mode=${4:-}
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mkdir -p "$out" "$SC_STATE_DIR"
cfg=$out/snapshot.gitconfig
: >"$cfg"
plist=$(mktemp "$SC_STATE_DIR/parents.XXXXXX")
trap 'rm -f "$plist"' EXIT

published=("--exclude=$SC_RESTORED_NS/*" --remotes)
unpushed_count() { git rev-list --count "$1" --not "${published[@]}"; }

# ---- ブランチ (未プッシュ・未 publish) -------------------------------------------
while IFS=$'\t' read -r ref sha upstream; do
  name=${ref#refs/heads/}
  case "$name" in "$SC_BRANCH") continue ;; esac
  n=$(unpushed_count "$sha")
  git config -f "$cfg" "branch.$name.commit" "$sha"
  git config -f "$cfg" "branch.$name.unpushed" "$n"
  if [ -n "$upstream" ] && git rev-parse -q --verify "$upstream" >/dev/null; then
    git config -f "$cfg" "branch.$name.upstream" "$upstream"
  else
    git config -f "$cfg" "branch.$name.published" false
  fi
  [ "$n" -eq 0 ] || printf '%s\n' "$sha" >>"$plist"
done < <(git for-each-ref --format='%(refname)%09%(objectname)%09%(upstream)' refs/heads)

# ---- origin の URL (取り込む側で URL が変わっていないか比べる。URL に書かれた認証情報は残さない) ----
origin_url=$(git config --get remote.origin.url 2>/dev/null | sed 's#://[^/@]*@#://#' || true)
[ -z "$origin_url" ] || git config -f "$cfg" repo.origin "$origin_url"

# ---- 作業ツリーの無いリポジトリ: どのブランチにも無い HEAD (detached) のコミットも残す ------
if [ "$mode" = gitdir-only ] && head=$(git rev-parse -q --verify HEAD 2>/dev/null) && [ "$(unpushed_count "$head")" -ne 0 ]; then
  git config -f "$cfg" head.commit "$head"
  printf '%s\n' "$head" >>"$plist"
fi

# ---- worktree ごとの未コミットの変更と submodule ------------------------------------
[ "$mode" = gitdir-only ] || while IFS=$'\t' read -r wt_path wt_head wt_branch; do
  [ "$wt_branch" = "refs/heads/$SC_BRANCH" ] && continue
  [ -d "$wt_path" ] || { warn "worktree $wt_path が見つからないため省略します"; continue; }
  # submodule では worktree list が .git/modules/... を返すので、実際の作業ツリーに直す
  wt_path=$(git -C "$wt_path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$wt_path")
  # main の worktree かどうかは git 自身の出力どうしで比べる
  # (Windows の Git Bash では git は C:/...、bash の pwd は /c/... とパスの書き方が違うため)
  gd=$(git -C "$wt_path" rev-parse --git-dir)
  if [ "$gd" = "$(git -C "$wt_path" rev-parse --git-common-dir)" ]; then id=@main; else id=$(basename "$gd"); fi
  git config -f "$cfg" "worktree.$id.path" "$wt_path"
  git config -f "$cfg" "worktree.$id.branch" "${wt_branch:-detached}"
  if [ -n "$wt_head" ]; then
    git config -f "$cfg" "worktree.$id.head" "$wt_head"
    [ "$(unpushed_count "$wt_head")" -eq 0 ] || printf '%s\n' "$wt_head" >>"$plist"
  fi
  w=$(cd "$wt_path" && make_wip)
  if [ -n "$w" ]; then
    git config -f "$cfg" "worktree.$id.changes" "$w"
    printf '%s\n' "$w" >>"$plist"
  fi

  # submodule (gitlink) を入れ子でバックアップ
  while IFS= read -r -d '' entry; do
    mode=${entry%% *}
    [ "$mode" = 160000 ] || continue
    sub=${entry#*$'\t'}
    # 初期化済みなら、その中で git が submodule 自身の最上位 (show-prefix が空) を返す
    if [ -e "$wt_path/$sub/.git" ] &&
       [ -n "$(git -C "$wt_path/$sub" rev-parse --show-superproject-working-tree 2>/dev/null)" ] &&
       [ -z "$(git -C "$wt_path/$sub" rev-parse --show-prefix 2>/dev/null)" ]; then
      rel=worktrees/$id/submodules/$(enc "$sub")
      git config -f "$cfg" --add "worktree.$id.submodule" "$sub"
      (cd "$wt_path/$sub" && bash "$script_dir/snapshot-repo.sh" "$out/$rel" "$prev/$rel" 1)
    fi   # 初期化されていない submodule は保存するものが無いので記録しない
  done < <(git -C "$wt_path" ls-files -s -z)
done < <(git worktree list --porcelain | awk '
  function flush() { if (path != "" && !bare) printf "%s\t%s\t%s\n", path, head, branch; path = ""; head = ""; branch = ""; bare = 0 }
  /^worktree / { flush(); path = substr($0, 10); next }
  /^HEAD /     { head = substr($0, 6); if (head ~ /^0+$/) head = ""; next }
  /^branch /   { branch = substr($0, 8); next }
  /^bare$/     { bare = 1; next }
  END          { flush() }')

# ---- stash (submodule のみ。最上位のリポジトリは stash.gitconfig で同期する) -----------
if [ "$with_stash" = 1 ]; then
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    git config -f "$cfg" --add stash.id "$id"
    printf '%s\n' "$id" >>"$plist"
  done < <(local_stash_list)
fi

# ---- スナップショットコミットと bundle ---------------------------------------------
parents=()   # mapfile は macOS の bash 3.2 に無いので while で読む
while IFS= read -r line; do parents+=("$line"); done < <(awk 'NF && !seen[$0]++' "$plist")
bundle=$out/snapshot.bundle
if [ "${#parents[@]}" -eq 0 ]; then
  git update-ref -d "$SC_SNAPSHOT_REF" 2>/dev/null || true
  printf '# v2 git bundle\n\n' >"$bundle"
  exit 0
fi
snap=$(raw_commit "$(empty_tree)" "satchel snapshot" "${parents[@]}")
git update-ref -m "satchel snapshot" "$SC_SNAPSHOT_REF" "$snap"
git config -f "$cfg" snapshot.head "$snap"

old=$(git config -f "$prev/snapshot.gitconfig" snapshot.head 2>/dev/null || true)
if [ "$old" = "$snap" ] && [ -s "$prev/snapshot.bundle" ]; then
  cp -f "$prev/snapshot.bundle" "$bundle"   # 前回と同じ状態: bundle を作り直さない
else
  git bundle create -q "$bundle" "$SC_SNAPSHOT_REF" --not "${published[@]}" 2>/dev/null ||
    die "$(git rev-parse --show-toplevel) の bundle を作れませんでした"
fi
