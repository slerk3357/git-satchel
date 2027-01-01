#!/usr/bin/env bash
# git satchel init : このリポジトリで satchel を使えるようにする (各環境で 1 回)
#   - <.git>/satchel/repo に内部リポジトリを作り、バックアップ用の satchel ブランチ (孤児ブランチ) を用意する。
#     リモートにあればそれを使う。本リポジトリにはブランチ・worktree・リモートを作らない
#   - リモートにあるスタッシュとローカルのスタッシュを合わせて refs/stash を作り直す
#   git satchel init [-r <名前> | --backup-remote <名前>]
#     バックアップ先を名前で指定する (git satchel remote で登録したもの)。省略すると既定のバックアップ先。
#     使ったバックアップ先の名前は、このリポジトリの satchel.remote に記録する
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

want=""
while [ $# -gt 0 ]; do
  case "$1" in
    -r | --backup-remote) [ $# -ge 2 ] || die "$1 にはバックアップ先の名前が必要です"; want=$2; shift 2 ;;
    --backup-remote=*) want=${1#*=}; shift ;;
    -h | --help) sed -n '2,9p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) die "不明な引数: $1" ;;
  esac
done
if [ -n "$want" ]; then
  git config --get "satchel.remote-names.$want.url" >/dev/null ||
    die "バックアップ先 $want がありません。git satchel remote -v で確認し、git satchel remote add $want <URL> で追加してください"
  old=$(git config --local --get satchel.remote || true)
  git config --local satchel.remote "$want"
  sc_load_remote
  [ -z "$old" ] || [ "$old" = "$want" ] || log "バックアップ先を $old から $want に変えました (次の backup から $want に保存します)"
elif ! git config --local --get satchel.remote >/dev/null; then
  git config --local satchel.remote "$SC_REMOTE_NAME"
fi
log "バックアップ先: $SC_REMOTE_NAME ($SC_REMOTE)"
sc_check_remote
sc_ensure_irepo
sc_check_host_name 1
# バックアップ先のブランチ名を固定する (origin の URL が変わっても、同じブランチに保存し続けるため)
if ! git config --local --get satchel.branch >/dev/null; then
  git config --local satchel.branch "$SC_BRANCH"
  log "バックアップ先のブランチ名を satchel.branch に記録しました: $SC_BRANCH"
fi

mkdir -p "$SC_STATE_DIR"
if sc_irepo_ready; then
  log "すでに設定済みです (内部リポジトリ: $SC_IREPO)"
  exit 0
fi

have_remote=0
if fetch_remote_branch; then have_remote=1; fi

if ig rev-parse -q --verify "refs/heads/$SC_BRANCH" >/dev/null; then
  start=refs/heads/$SC_BRANCH
  log "既存の $SC_BRANCH ブランチを使います"
elif [ "$have_remote" = 1 ]; then
  start=$SC_REMOTE_REF
  log "バックアップ先 $SC_REMOTE_NAME の $SC_BRANCH から作成しました"
else
  attr=$(printf '%s\n' \
    'stash.gitconfig merge=union text eol=lf' \
    'stashes.bundle merge=satchel-take-theirs -text -diff' \
    '*.bundle merge=satchel-take-theirs -text -diff' \
    'snapshot.gitconfig text eol=lf' | ig hash-object -w --stdin)
  tmp=$(mktemp)
  : | write_list "$tmp"
  list=$(ig hash-object -w "$tmp")
  printf '# v2 git bundle\n\n' >"$tmp"
  bundle=$(ig hash-object -w "$tmp")
  rm -f "$tmp"
  tree=$(printf '100644 blob %s\t.gitattributes\n100644 blob %s\tstash.gitconfig\n100644 blob %s\tstashes.bundle\n' \
    "$attr" "$list" "$bundle" | ig mktree)
  start=$(printf 'satchel: init (%s)\n' "$(host_label)" | ig commit-tree "$tree")
  log "新しい孤児ブランチ $SC_BRANCH を作成しました"
fi
ig checkout -q -B "$SC_BRANCH" "$start"
log "内部リポジトリ: $SC_IREPO"

# リモート側のスタッシュ + この環境にしか無いスタッシュ (初回は削除として扱わない)
fetch_bundle "$SC_WT/$SC_BUNDLE_FILE"
merged=$({ read_list "$SC_WT/$SC_LIST_FILE"; local_stash_list; } | awk 'NF && !seen[$0]++')
printf '%s\n' "$merged" | restore_stash
printf '%s\n' "$merged" | write_state "init: $(host_label) のスタッシュを追加 ($(now))"
git update-ref -d "$SC_IMPORT_REF" 2>/dev/null || true
log "完了。git satchel backup でバックアップ・プッシュできます (他の環境の状態は git satchel import で取り込めます)"
