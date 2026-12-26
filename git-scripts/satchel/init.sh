#!/usr/bin/env bash
# git satchel init : このリポジトリで satchel を使えるようにする (各環境で 1 回)
#   - バックアップ用の satchel ブランチ (孤児ブランチ) を用意する。リモートにあればそれを使う
#   - <.git>/satchel/worktree に worktree として展開する (作業ツリーを汚さない)
#   - リモートにあるスタッシュとローカルのスタッシュを合わせて refs/stash を作り直す
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
sc_check_remote
sc_check_host_owner

mkdir -p "$SC_STATE_DIR"
ensure_merge_driver
# Windows: submodule の入れ子で 260 文字を超えるパスになることがあるため長いパスを許可 (このリポジトリだけ)
if is_windows && [ "$(git config --get core.longpaths || true)" != true ]; then
  git config core.longpaths true
  log "Windows のため、このリポジトリで core.longpaths を true にしました"
fi

if [ -n "$(find_worktree)" ]; then
  log "すでに設定済みです (worktree: $(find_worktree))"
  exit 0
fi

have_remote=0
if fetch_remote_branch; then have_remote=1; fi

if git rev-parse -q --verify "refs/heads/$SC_BRANCH" >/dev/null; then
  log "既存の $SC_BRANCH ブランチを使います"
elif [ "$have_remote" = 1 ]; then
  git branch -q "$SC_BRANCH" "$SC_REMOTE_REF"
  log "リモートの $SC_BRANCH から作成しました"
else
  attr=$(printf '%s\n' \
    'stash.gitconfig merge=union text eol=lf' \
    'stashes.bundle merge=satchel-take-theirs -text -diff' \
    '*.bundle merge=satchel-take-theirs -text -diff' \
    'snapshot.gitconfig text eol=lf' | git hash-object -w --stdin)
  tmp=$(mktemp)
  : | write_list "$tmp"
  list=$(git hash-object -w "$tmp")
  printf '# v2 git bundle\n\n' >"$tmp"
  bundle=$(git hash-object -w "$tmp")
  rm -f "$tmp"
  tree=$(printf '100644 blob %s\t.gitattributes\n100644 blob %s\tstash.gitconfig\n100644 blob %s\tstashes.bundle\n' \
    "$attr" "$list" "$bundle" | git mktree)
  commit=$(printf 'satchel: init (%s)\n' "$(host_label)" | git commit-tree "$tree")
  git branch -q "$SC_BRANCH" "$commit"
  log "新しい孤児ブランチ $SC_BRANCH を作成しました"
fi

git worktree add -q "$SC_DEFAULT_WT" "$SC_BRANCH"
SC_WT=$SC_DEFAULT_WT
log "worktree: $SC_WT"

# リモート側のスタッシュ + この環境にしか無いスタッシュ (初回は削除として扱わない)
fetch_bundle "$SC_WT/$SC_BUNDLE_FILE"
merged=$({ read_list "$SC_WT/$SC_LIST_FILE"; local_stash_list; } | awk 'NF && !seen[$0]++')
printf '%s\n' "$merged" | restore_stash
printf '%s\n' "$merged" | write_state "init: $(host_label) のスタッシュを追加 ($(now))"
git update-ref -d "$SC_IMPORT_REF" 2>/dev/null || true
log "完了。git satchel backup でバックアップ・プッシュできます (他の環境の状態は git satchel restore で取り出せます)"
