#!/usr/bin/env bash
# satchel 共通ライブラリ (Windows の Git Bash / Linux 共通)
#
# 用語 (Gemini との会話で決めたもの):
#   スタッシュ本体コミット     : refs/stash の各エントリ (W コミット。^2 が index, ^3 が untracked)
#   スタッシュチェーンコミット : ^1 が 1 つ前のチェーン, ^2 がスタッシュ本体のラッパー
#                                (git stash export と同じ形式。空ツリー・"git stash: " 接頭辞)
#   satchel ブランチ           : stash.gitconfig・stashes.bundle・hosts/ を持つ孤児ブランチ
#   内部リポジトリ             : <.git>/satchel/repo。satchel ブランチ・バックアップ先の追跡ブランチ・PC 名の登録簿を置く。
#                                本リポジトリにはブランチ・worktree・リモートを作らない (refs/satchel/ と satchel.* の設定だけ)

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/registry.sh"
source "$(dirname "${BASH_SOURCE[0]}")/locate.sh"

SC_LOG_PREFIX="[satchel]"
log()  { printf '%s %s\n' "$SC_LOG_PREFIX" "$*"; }
warn() { printf '%s 警告: %s\n' "$SC_LOG_PREFIX" "$*" >&2; }
die()  { printf '%s エラー: %s\n' "$SC_LOG_PREFIX" "$*" >&2; exit 1; }

git rev-parse --git-dir >/dev/null 2>&1 || die "git リポジトリの中で実行してください"

# ---- 設定 (git config で変更可。リポジトリごとの設定が全体の設定より優先) ----------------
# バックアップ先: git remote と同じように名前と URL で管理する (git satchel remote で確認・変更)
#   satchel.remote-names.<名前>.url : バックアップ先リポジトリの URL (全体の設定に置く)
#   satchel.defaultRemote     : 既定のバックアップ先の名前 (無ければ backup)
#   satchel.remote            : このリポジトリが使うバックアップ先の名前 (git satchel init が記録する)
# install.sh は、install.sh を取り出したリポジトリの origin を backup という名前で登録する

# 既定のブランチ名: satchel-<持ち主>-<リポジトリ名>
# (1 つのバックアップ先に複数のリポジトリをまとめるので、origin の URL からリポジトリごとの名前を作る。
#  https://github.com/o/r.git も git@github.com:o/r.git も satchel-o-r になる。origin が無ければフォルダ名)
sc_default_branch() { sc_default_branch_in .; }
SC_BRANCH=$(git config --get satchel.branch || sc_default_branch)
sc_default_remote() { git config --get satchel.defaultRemote 2>/dev/null || echo backup; }
# SC_REMOTE_NAME (名前) と SC_REMOTE (URL) を設定から決める。
# satchel.remote に名前でなく URL やパスが直接書かれていれば、それをそのまま使う
sc_load_remote() {
  SC_REMOTE_NAME=$(git config --get satchel.remote 2>/dev/null || sc_default_remote)
  SC_REMOTE=$(git config --get "satchel.remote-names.$SC_REMOTE_NAME.url" 2>/dev/null || true)
  if [ -z "$SC_REMOTE" ]; then
    case "$SC_REMOTE_NAME" in */* | *:* | *\\*) SC_REMOTE=$SC_REMOTE_NAME ;; esac
  fi
  sc_set_tracking_ref
}
# バックアップ先の追跡ブランチ (内部リポジトリの refs/remotes/<バックアップ先>/<ブランチ>)
sc_set_tracking_ref() {
  SC_REMOTE_KEY=$(printf '%s' "$SC_REMOTE_NAME" | tr -c 'A-Za-z0-9._@-' '-')
  SC_REMOTE_REF=refs/remotes/$SC_REMOTE_KEY/$SC_BRANCH
}
sc_load_remote

# その回だけ使うバックアップ先を名前で選ぶ (git push <remote> と同じ使い方)
sc_use_remote() {
  local url
  url=$(git config --get "satchel.remote-names.$1.url" 2>/dev/null) ||
    die "バックアップ先 $1 がありません。git satchel remote -v で確認し、git satchel remote add $1 <URL> で追加してください"
  SC_REMOTE_NAME=$1 SC_REMOTE=$url
  sc_set_tracking_ref
}

# このツールは「本リポジトリにプッシュできない分」の退避用なので、バックアップ先が本リポジトリ (origin) と
# 同じなら止める。https / ssh / 末尾の .git や / の違いは同じものとして比べる
sc_norm_url() {
  local u=${1//\\//}
  case "$u" in *://*) u=${u#*://} ;; *@*:*) u=${u#*@}; u=${u/://} ;; esac
  u=${u#*@}; u=${u%/}; u=${u%.git}
  printf '%s\n' "$u" | tr 'A-Z' 'a-z'
}
# バックアップ先を使うコマンド (init / fetch / pull / backup / merge) の最初に呼ぶ
sc_check_remote() {
  local origin_url
  origin_url=$(git config --get remote.origin.url 2>/dev/null || true)
  if [ "$SC_REMOTE_NAME" = origin ] && [ -z "$SC_REMOTE" ]; then
    die "バックアップ先 (origin) が本リポジトリ (origin) と同じです。git satchel init -r <バックアップ先の名前> で別のリポジトリを指定してください"
  fi
  [ -n "$SC_REMOTE" ] || die "バックアップ先 $SC_REMOTE_NAME がありません。git satchel remote -v で確認し、git satchel remote add $SC_REMOTE_NAME <URL> で追加してください"
  if [ -n "$origin_url" ] && [ "$(sc_norm_url "$SC_REMOTE")" = "$(sc_norm_url "$origin_url")" ]; then
    die "バックアップ先 $SC_REMOTE_NAME ($SC_REMOTE) が本リポジトリ (origin) と同じです。git satchel init -r <バックアップ先の名前> で別のリポジトリを指定してください"
  fi
}
# スタッシュの bundle からベースとして除外する範囲:
#   remotes (既定): リモート追跡ブランチにあるコミットだけ除外 (未プッシュのコミットの上のスタッシュも丸ごと届く)
#   all           : 手元のどこかの ref にあるコミットはすべて除外 (bundle は小さいが、受け取る側に同じコミットが必要)
SC_BASE_EXCLUDE=$(git config --get satchel.baseExclude || echo remotes)

SC_LIST_FILE=stash.gitconfig
SC_BUNDLE_FILE=stashes.bundle
SC_REF_NS=refs/satchel
SC_EXPORT_REF=$SC_REF_NS/export-stashes      # 再構成したスタッシュチェーンの先端 (GC 保護も兼ねる)
SC_PREV_REF=$SC_REF_NS/previous-stashes      # 直前のローカルスタッシュ一覧のチェーン (上書き前の保険)
SC_IMPORT_REF=$SC_REF_NS/bundle-import      # bundle から取り込んだチェーン (一時的)
SC_SNAPSHOT_REF=$SC_REF_NS/snapshot          # この環境の状態のスナップショット (git satchel backup で更新)
SC_RESTORED_NS=$SC_REF_NS/imported           # 他の環境から取り込んだもの (git satchel import)

# スナップショット用の固定の作者・日時 (状態が同じなら同じコミット ID になり、無駄なコミットが増えない)
SC_SNAP_IDENT="satchel <satchel@localhost> 0 +0000"

SC_COMMON_DIR=$(cd "$(git rev-parse --git-common-dir)" && pwd)
SC_STATE_DIR=$SC_COMMON_DIR/satchel
SC_IREPO=$SC_STATE_DIR/repo                 # 内部リポジトリ (作業ツリーも兼ねる)
SC_WT=$SC_IREPO
ig() { git -C "$SC_IREPO" "$@"; }

# git stash export が作るルートコミットと同じ (固定の作者・日時なので全環境で同じ ID になる)
SC_ROOT_IDENT="git stash <git@stash> 1000684800 +0000"

# ---- 小物 ---------------------------------------------------------------------
empty_tree() { git mktree </dev/null; }

# PC 名: satchel.host の設定 → 環境変数 HOSTNAME → hostname コマンドの順に使う
# (同じ PC に同じリモートの clone が 2 つあるときや、macOS でネットワークによって名前が変わるときに設定する)
host_label() {
  local h
  h=$(git config --get satchel.host 2>/dev/null || true)
  printf '%s' "${h:-$(sc_default_host)}"
}

now() { date '+%Y-%m-%d %H:%M:%S'; }

# このローカルリポジトリを見分ける ID (<.git>/satchel/clone-id。worktree どうしは同じ ID)
sc_clone_id() {
  local f=$SC_STATE_DIR/clone-id
  if [ ! -s "$f" ]; then
    mkdir -p "$SC_STATE_DIR"
    printf '%s %s %s\n' "$SC_COMMON_DIR" "$(date +%s)" "$RANDOM$RANDOM$RANDOM" | git hash-object --stdin >"$f"
  fi
  cat "$f"
}

# 同じ PC 名 (satchel.host) を複数の端末で使っていないか、バックアップ先の登録簿で調べる。
# sc_check_host_name <登録もする 0|1>: 1 なら、まだ誰も使っていない PC 名をこの端末の名前として登録する
SC_HOST_CONFIRMED=0   # 1 = この PC 名がこの端末のものだと登録簿で確かめた
sc_check_host_name() {
  local reg=$1 host me rc=0 owner
  host=$(host_label)
  me=$(sc_device_id)
  sc_ensure_irepo
  (cd "$SC_IREPO" && reg_fetch "$SC_REMOTE") || rc=$?
  if [ "$rc" = 2 ]; then
    warn "バックアップ先 $SC_REMOTE_NAME につながらないため、PC 名 $host が別の端末と重なっていないか確かめられませんでした"
    return 0
  fi
  owner=$(cd "$SC_IREPO" && reg_owner "$host")
  if [ -n "$owner" ] && [ "$owner" != "$me" ]; then
    die "PC 名 $host は別の端末が使っています。同じ PC 名を複数の端末で使うことはできません。
  この端末の名前を変えてから、もう一度実行してください:
    git config --global satchel.host $(cd "$SC_IREPO" && reg_free_name "$host" "$me")"
  fi
  [ "$owner" != "$me" ] || { SC_HOST_CONFIRMED=1; return 0; }
  [ "$reg" = 1 ] || return 0
  rc=0
  (cd "$SC_IREPO" && reg_register "$SC_REMOTE" "$host" "$me") || rc=$?
  case $rc in
    0) SC_HOST_CONFIRMED=1; log "PC 名 $host をこの端末の名前としてバックアップ先 $SC_REMOTE_NAME に登録しました" ;;
    3) die "PC 名 $host はたった今、別の端末が登録しました。git config --global satchel.host <別の名前> で変えてから、もう一度実行してください" ;;
    *) warn "PC 名 $host を登録できませんでした (次の backup でもう一度試します)" ;;
  esac
}

# このローカルリポジトリ (main の worktree) のフォルダ名。clone 名の元にする
sc_clone_basename() {
  local d=$SC_COMMON_DIR
  if [ "$(basename "$d")" = .git ]; then basename "$(dirname "$d")"; else basename "$d" .git; fi
}

# 記録した clone がまだこの PC にあるか: sc_clone_alive <gitdir> <clone-id>
sc_clone_alive() { [ -n "$1" ] && [ "$(cat "$1/satchel/clone-id" 2>/dev/null || true)" = "$2" ]; }

# パスをファイル名 1 つに収める (/ と %、Windows でファイル名に使えない文字をエスケープ)
enc() {
  printf '%s' "$1" | sed -e 's/%/%25/g' -e 's|/|%2F|g' -e 's/\\/%5C/g' -e 's/:/%3A/g' -e 's/\*/%2A/g' \
    -e 's/?/%3F/g' -e 's/"/%22/g' -e 's/</%3C/g' -e 's/>/%3E/g' -e 's/|/%7C/g'
}
dec() {
  printf '%s' "$1" | sed -e 's|%2F|/|g' -e 's/%5C/\\/g' -e 's/%3A/:/g' -e 's/%2A/*/g' -e 's/%3F/?/g' \
    -e 's/%22/"/g' -e 's/%3C/</g' -e 's/%3E/>/g' -e 's/%7C/|/g' -e 's/%25/%/g'
}
# Windows (Git for Windows) かどうか
is_windows() { case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; *) return 1 ;; esac; }
# ref 名に使えるように (英数字と . _ @ - 以外を - に)
ref_safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._@-' '-'; }

# 固定の作者・日時でコミットを作る: raw_commit <tree> <メッセージ> [<親>...]
raw_commit() {
  local tree=$1 msg=$2 p
  shift 2
  {
    printf 'tree %s\n' "$tree"
    for p in "$@"; do printf 'parent %s\n' "$p"; done
    printf 'author %s\ncommitter %s\n\n%s\n' "$SC_SNAP_IDENT" "$SC_SNAP_IDENT" "$msg"
  } | git hash-object -t commit -w --stdin
}

# 内部リポジトリを用意する (無ければ空で作る。satchel ブランチは git satchel init で作る)
sc_ensure_irepo() {
  if [ ! -d "$SC_IREPO/.git" ]; then
    mkdir -p "$SC_STATE_DIR"
    git init -q "$SC_IREPO"
    ig symbolic-ref HEAD "refs/heads/$SC_BRANCH"
  fi
  # bundle は常に相手側を採る。マージ用の設定は内部リポジトリにだけ置く
  if [ "$(ig config --get merge.satchel-take-theirs.driver || true)" != "cp -f %B %A" ]; then
    ig config merge.satchel-take-theirs.name "Always take theirs (satchel bundle)"
    ig config merge.satchel-take-theirs.driver "cp -f %B %A"
  fi
  # Windows: hosts/ の入れ子で 260 文字を超えるパスになることがあるため、内部リポジトリでだけ長いパスを許可
  if is_windows && [ "$(ig config --get core.longpaths || true)" != true ]; then ig config core.longpaths true; fi
  # コミットの作者は本リポジトリと同じにする
  local n e
  n=$(git config --get user.name || echo satchel); e=$(git config --get user.email || echo satchel@localhost)
  [ "$(ig config --get user.name || true)" = "$n" ] || ig config user.name "$n"
  [ "$(ig config --get user.email || true)" = "$e" ] || ig config user.email "$e"
}
sc_irepo_ready() {
  [ -d "$SC_IREPO/.git" ] && ig rev-parse -q --verify "refs/heads/$SC_BRANCH" >/dev/null 2>&1 &&
    [ "$(ig symbolic-ref -q HEAD || true)" = "refs/heads/$SC_BRANCH" ]
}
require_worktree() {
  sc_irepo_ready || die "このリポジトリではまだ git satchel を使う用意がありません。先に git satchel init を実行してください"
  sc_ensure_irepo
  if [ -n "$(ig status --porcelain)" ]; then
    die "内部リポジトリ $SC_IREPO に未コミットの変更があります。git -C \"$SC_IREPO\" status で確認してください"
  fi
}

# ---- スタッシュ一覧 (古い順) ----------------------------------------------------
# 現在のローカルの refs/stash (stash@{N} ... stash@{0} の順)
local_stash_list() {
  git rev-parse -q --verify refs/stash >/dev/null || return 0
  git log -g --no-color --format=%H refs/stash -- | awk '{ a[n++] = $0 } END { for (i = n - 1; i >= 0; i--) print a[i] }'
}

# stash.gitconfig の stash.id (古い順・重複除去)
read_list() { # $1 = ファイル
  [ -f "$1" ] || return 0
  { git config -f "$1" --get-all stash.id || true; } | awk 'NF && !seen[$0]++'
}

# コミット (ファイルではなく satchel ブランチの任意のコミット) の stash.gitconfig を読む
read_list_at() { # $1 = commit-ish
  local tmp
  tmp=$(mktemp)
  if ig cat-file -e "$1:$SC_LIST_FILE" 2>/dev/null; then
    ig cat-file blob "$1:$SC_LIST_FILE" >"$tmp"
  fi
  read_list "$tmp"
  rm -f "$tmp"
}

root_commit() {
  local et
  et=$(empty_tree)
  printf 'tree %s\nauthor %s\ncommitter %s\n\n' "$et" "$SC_ROOT_IDENT" "$SC_ROOT_IDENT" |
    git hash-object -t commit -w --stdin
}

write_list() { # $1 = ファイル, 標準入力 = ID (古い順)
  local root
  root=$(root_commit)
  {
    printf '[stash]\n'
    printf '\trootId = %s\n' "$root"
    awk 'NF { printf "\tid = %s\n", $0 }'
  } >"$1"
}

# スタッシュ本体として成立しているか (git stash の check_stash_topology と同じ条件)
is_stash_commit() {
  local c=$1 p1 p2 p3
  git cat-file -e "$c^{commit}" 2>/dev/null || return 1
  p1=$(git rev-parse -q --verify "$c^1" 2>/dev/null) || return 1
  p2=$(git rev-parse -q --verify "$c^2" 2>/dev/null) || return 1
  [ "$(git rev-parse -q --verify "$p2^1" 2>/dev/null || true)" = "$p1" ] || return 1
  ! git rev-parse -q --verify "$p2^2" >/dev/null 2>&1 || return 1
  if p3=$(git rev-parse -q --verify "$c^3" 2>/dev/null); then
    ! git rev-parse -q --verify "$p3^1" >/dev/null 2>&1 || return 1
    ! git rev-parse -q --verify "$c^4" >/dev/null 2>&1 || return 1
  fi
  return 0
}

# スタッシュチェーンコミットを 1 つ作る (git stash export の write_commit_with_parents と同じ内容)
chain_commit() { # $1 = 親チェーン, $2 = スタッシュ本体, $3 = 空ツリー
  {
    printf 'tree %s\nparent %s\nparent %s\n' "$3" "$1" "$2"
    git cat-file commit "$2" | awk 'NR == 1, /^$/ { if ($0 ~ /^(author|committer) /) print }'
    printf '\ngit stash: '
    git cat-file commit "$2" | awk 'body { print } /^$/ && !body { body = 1 }'
  } | git hash-object -t commit -w --stdin
}

# Git 2.51 以降の git stash export / import を使えるか (SATCHEL_STASH_EXPORT=0/1 で強制できる。テスト用)
sc_has_stash_export() {
  case "${SATCHEL_STASH_EXPORT:-}" in 0) return 1 ;; 1) return 0 ;; esac
  if [ -z "${SC_HAS_STASH_EXPORT:-}" ]; then
    local v major minor
    v=$(git version | sed -n 's/^git version \([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')
    read -r major minor <<<"$v"
    if [ "${major:-0}" -gt 2 ] || { [ "${major:-0}" -eq 2 ] && [ "${minor:-0}" -ge 51 ]; }; then SC_HAS_STASH_EXPORT=1; else SC_HAS_STASH_EXPORT=0; fi
  fi
  [ "$SC_HAS_STASH_EXPORT" = 1 ]
}

# 一覧 (標準入力, 古い順) からチェーンを 1 から作り直して先端を出力。
# Git 2.51 以降は git stash export を使い、それより古い Git では同じ形式のチェーンを自分で作る
# (作者・日時を固定したルートと、スタッシュ本体の作者・日時を写したチェーンなので、どちらでも同じコミット ID になる)
build_chain() {
  local ids et cur id
  ids=$(awk 'NF')
  if [ -z "$ids" ]; then root_commit; return; fi
  if sc_has_stash_export; then
    # export は新しい順 (stash@{0} から) に受け取る。数字だけの ID を stash@{n} と読まれないよう ^{commit} を付ける
    # shellcheck disable=SC2046
    git stash export --print $(printf '%s\n' "$ids" | awk '{ a[NR] = $0 } END { for (i = NR; i >= 1; i--) print a[i] "^{commit}" }')
    return
  fi
  et=$(empty_tree)
  cur=$(root_commit)
  while IFS= read -r id; do
    cur=$(chain_commit "$cur" "$id" "$et")
  done <<<"$ids"
  printf '%s\n' "$cur"
}

# 一覧どおりに refs/stash を作り直す (Git 2.51 以降は git stash import、古い Git では同じ結果になるよう stash store を使う)
restore_stash() { # 標準入力 = ID (古い順)
  local ids id msg current prev
  ids=$(cat)
  current=$(local_stash_list)
  [ "$ids" != "$current" ] || return 0

  while IFS= read -r id; do
    [ -n "$id" ] || continue
    is_stash_commit "$id" || die "$id はスタッシュ本体コミットとして読めません (オブジェクト不足の可能性)"
  done <<<"$ids"

  # 上書き前の一覧を保険として残す
  if [ -n "$current" ]; then
    prev=$(printf '%s\n' "$current" | build_chain)
    git update-ref -m "satchel: before restore" "$SC_PREV_REF" "$prev"
    printf '%s\n' "$current" >"$SC_STATE_DIR/previous-stash-list.txt"
  fi

  git update-ref -d refs/stash 2>/dev/null || true   # git stash clear と同じ
  if sc_has_stash_export; then
    [ -z "$(printf '%s' "$ids" | awk 'NF')" ] || git stash import "$(printf '%s\n' "$ids" | build_chain)"
  else
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      msg=$(git log -1 --format=%s "$id")
      git stash store -m "$msg" "$id"
    done <<<"$ids"
  fi
  log "ローカルのスタッシュ一覧を更新しました ($(printf '%s' "$ids" | awk 'NF' | wc -l | tr -d ' ') 件)"
}

# ---- bundle -------------------------------------------------------------------
# チェーン先端を bundle に書き出す。ベースとなる通常コミットは ID (前提条件) だけを記録する。
make_bundle() { # $1 = 出力ファイル
  local out=$1 tmp
  tmp=$(mktemp "$SC_STATE_DIR/bundle.XXXXXX")
  local -a base
  case "$SC_BASE_EXCLUDE" in
    all) base=("--exclude=$SC_REF_NS/*" --exclude=refs/stash --all) ;;
    *)   base=(--remotes) ;;
  esac
  if git bundle create -q "$tmp" "$SC_EXPORT_REF" --not "${base[@]}" 2>/dev/null; then
    mv -f "$tmp" "$out"
  else
    # 中身が無い場合でも git fetch できる空 bundle
    rm -f "$tmp"
    printf '# v2 git bundle\n\n' >"$out"
  fi
}

bundle_tip() { # $1 = ファイル -> bundle 内のチェーン先端 (無ければ空)
  [ -s "$1" ] || return 0
  git bundle list-heads "$1" 2>/dev/null |
    awk '$2 == "refs/satchel/export-stashes" || $2 == "refs/heads/export-stashes" { print $1; exit }'
}

# bundle のオブジェクトを取り込む (前提コミットが無ければ失敗させる)
fetch_bundle() { # $1 = ファイル
  local f=$1 ref
  [ -s "$f" ] || return 0
  ref=$(git bundle list-heads "$f" 2>/dev/null | awk '{ print $2; exit }')
  [ -n "$ref" ] || return 0
  if ! git fetch -q --no-tags --no-recurse-submodules "$f" "+$ref:$SC_IMPORT_REF" 2>"$SC_STATE_DIR/fetch-error.log"; then
    cat "$SC_STATE_DIR/fetch-error.log" >&2
    git bundle verify "$f" >&2 || true
    die "bundle を取り込めません。上の「requires」のコミットがこの環境にありません。
  本リポジトリで git fetch してから再実行するか、送り側で git config satchel.baseExclude remotes を設定して未プッシュのコミットも同梱してください"
  fi
}

# 一覧・チェーン・bundle を作業ツリー ($SC_WT) に書き出し、変化があればコミット
write_state() { # $1 = コミットメッセージ, 標準入力 = ID (古い順)
  local msg=$1 ids tip
  ids=$(cat)
  printf '%s\n' "$ids" | write_list "$SC_WT/$SC_LIST_FILE"
  tip=$(printf '%s\n' "$ids" | build_chain)
  git update-ref -m "satchel" "$SC_EXPORT_REF" "$tip"
  # チェーン先端か同梱範囲の設定 (satchel.baseExclude) が変わったときだけ bundle を作り直す
  local key_file="$SC_STATE_DIR/bundle-key" key
  key="$tip $SC_BASE_EXCLUDE"
  if [ "$(bundle_tip "$SC_WT/$SC_BUNDLE_FILE")" != "$tip" ] ||
     [ "$(cat "$key_file" 2>/dev/null)" != "$key" ]; then
    make_bundle "$SC_WT/$SC_BUNDLE_FILE"
    printf '%s\n' "$key" >"$key_file"
  fi
  git -C "$SC_WT" add -- "$SC_LIST_FILE" "$SC_BUNDLE_FILE"
  if ! git -C "$SC_WT" diff --cached --quiet; then
    git -C "$SC_WT" commit -q -m "$msg"
    log "satchel ブランチにコミット: $msg"
  fi
}

remote_branch_exists() { # 0: ある, 1: 無い, 2: 接続不可
  local out
  if ! out=$(ig ls-remote --heads "$SC_REMOTE" "refs/heads/$SC_BRANCH" 2>/dev/null); then
    return 2
  fi
  [ -n "$out" ]
}

fetch_remote_branch() { # 成功時 0, リモートに無い/接続不可なら 1
  local rc=0
  remote_branch_exists || rc=$?
  case $rc in
    0) ig fetch -q --no-tags --no-recurse-submodules "$SC_REMOTE" "+refs/heads/$SC_BRANCH:$SC_REMOTE_REF" ;;
    1) log "バックアップ先 $SC_REMOTE_NAME に $SC_BRANCH はまだありません"; return 1 ;;
    *) warn "バックアップ先 $SC_REMOTE_NAME ($SC_REMOTE) に接続できません。ローカルだけで処理します"; return 1 ;;
  esac
}

# ---- 作業中の変更をスタッシュと同じ形のコミットにする ---------------------------------
# カレントディレクトリの worktree について、git stash push -u と同じ形のコミット (W / I / U) を
# plumbing で作り、W の ID を出力する。作業ツリーもインデックスも一切変更しない。変更が無ければ何も出力しない。
# 状態が同じなら同じ ID になるよう、作者・日時は固定にしている (git stash apply --index で戻せる)。
make_wip() {
  local top gitdir head branch subj i_tree w_tree u_tree="" i_commit u_commit=""
  top=$(git rev-parse --show-toplevel)
  gitdir=$(git rev-parse --absolute-git-dir)
  head=$(git rev-parse -q --verify HEAD) || return 0   # まだコミットが無い
  if [ -n "$(git ls-files -u)" ]; then
    warn "$top にコンフリクト解消中のファイルがあるため、未コミットの変更は保存できません"
    return 0
  fi
  branch=$(git symbolic-ref -q --short HEAD || echo "(no branch)")
  subj=$(git log -1 --format='%h %s' HEAD)

  local idx_w idx_u
  idx_w=$(mktemp "$gitdir/satchel-index-w.XXXXXX")
  idx_u=$(mktemp "$gitdir/satchel-index-u.XXXXXX")

  i_tree=$(git write-tree)
  if [ -f "$gitdir/index" ]; then cp "$gitdir/index" "$idx_w"; else rm -f "$idx_w"; GIT_INDEX_FILE=$idx_w git read-tree HEAD; fi
  (cd "$top" && GIT_INDEX_FILE=$idx_w git add -u -- .)
  w_tree=$(GIT_INDEX_FILE=$idx_w git write-tree)

  rm -f "$idx_u"
  if [ -n "$(cd "$top" && git ls-files --others --exclude-standard | head -n 1)" ]; then
    (cd "$top" && git ls-files -z --others --exclude-standard |
      GIT_INDEX_FILE=$idx_u git update-index --add -z --stdin)
    u_tree=$(GIT_INDEX_FILE=$idx_u git write-tree)
  fi
  rm -f "$idx_w" "$idx_u"

  local head_tree
  head_tree=$(git rev-parse "HEAD^{tree}")
  if [ "$i_tree" = "$head_tree" ] && [ "$w_tree" = "$head_tree" ] && [ -z "$u_tree" ]; then
    return 0
  fi

  i_commit=$(raw_commit "$i_tree" "index on $branch: $subj" "$head")
  local -a parents=("$head" "$i_commit")
  if [ -n "$u_tree" ]; then
    u_commit=$(raw_commit "$u_tree" "untracked files on $branch: $subj")
    parents+=("$u_commit")
  fi
  raw_commit "$w_tree" "On $branch: satchel snapshot" "${parents[@]}"
}

# satchel ブランチの .gitattributes に必要な行を揃える (古い init で作った場合の追記も兼ねる)
ensure_attributes() { # $1 = worktree
  local f=$1/.gitattributes line
  for line in 'stash.gitconfig merge=union text eol=lf' 'stashes.bundle merge=satchel-take-theirs -text -diff' \
              '*.bundle merge=satchel-take-theirs -text -diff' 'snapshot.gitconfig text eol=lf'; do
    grep -qxF "$line" "$f" 2>/dev/null || printf '%s\n' "$line" >>"$f"
  done
}

# 3-way の集合マージ: merge_lists <基点> <自分> <相手> (各引数は改行区切りの ID)
# どちらかで消したものは消し、どちらかで足したものは残す。並びはスタッシュ本体の日時順 (古い順) にそろえる
merge_lists() {
  local ids
  # 片方が基点から何も変えていなければ、もう片方の一覧を並びごとそのまま使う
  if [ "$2" = "$1" ]; then printf '%s\n' "$3" | awk 'NF'; return 0; fi
  if [ "$3" = "$1" ]; then printf '%s\n' "$2" | awk 'NF'; return 0; fi
  # 改行を含む値は -v では渡せない awk (macOS など) があるので、環境変数経由で渡す
  ids=$(SC_ML_BASE=$1 SC_ML_OURS=$2 SC_ML_THEIRS=$3 awk 'BEGIN {
      nb = split(ENVIRON["SC_ML_BASE"], b, "\n"); no = split(ENVIRON["SC_ML_OURS"], o, "\n"); nt = split(ENVIRON["SC_ML_THEIRS"], t, "\n")
      for (i = 1; i <= nb; i++) if (b[i] != "") inb[b[i]] = 1
      for (i = 1; i <= no; i++) if (o[i] != "") ino[o[i]] = 1
      for (i = 1; i <= nt; i++) if (t[i] != "") int_[t[i]] = 1
      for (k in ino) if (!(k in inb) || (k in int_)) keep[k] = 1
      for (k in int_) if (!(k in inb) || (k in ino)) keep[k] = 1
      # 自分の並び → 相手の並び の順に番号を振る (同じ秒に作られたスタッシュの並びを保つため)
      r = 0
      for (i = 1; i <= no; i++) if ((o[i] in keep) && !(o[i] in done)) { done[o[i]] = 1; print ++r, o[i] }
      for (i = 1; i <= nt; i++) if ((t[i] in keep) && !(t[i] in done)) { done[t[i]] = 1; print ++r, t[i] }
    }')
  [ -n "$ids" ] || return 0
  # 並びはスタッシュ本体の日時順。同じ秒のものは上で振った番号順 (ハッシュ順だと PC ごとに並びが変わりうる)
  # shellcheck disable=SC2086
  git show -s --format='%H %ct' $(printf '%s\n' "$ids" | awk '{ print $2 }') |
    SC_ML_RANK=$ids awk 'BEGIN { n = split(ENVIRON["SC_ML_RANK"], l, "\n"); for (i = 1; i <= n; i++) { split(l[i], f, " "); rank[f[2]] = f[1] } }
                        { print $2, rank[$1], $1 }' |
    sort -k1,1n -k2,2n | awk '{ print $3 }'
}

# ---- 同期本体 -------------------------------------------------------------------
# 1. ローカルのスタッシュ一覧を satchel ブランチにコミット
# 2. リモートの satchel ブランチを取り込み、3-way マージ (stash.gitconfig は union, bundle は satchel-take-theirs)
# 3. マージ後の一覧からスタッシュチェーンを 1 から再構成し、refs/stash を上書き
# git satchel pull = fetch + merge
do_sync() {
  require_worktree
  mkdir -p "$SC_STATE_DIR"
  fetch_remote_branch || true
  do_merge
}

# 追跡ブランチ (前回 fetch したもの) を satchel ブランチにマージし、統合した一覧で stash 一覧を作り直す。
# ネットワークにはつながない
do_merge() {
  require_worktree
  mkdir -p "$SC_STATE_DIR"

  local local_ids merged
  local_ids=$(local_stash_list)
  printf '%s\n' "$local_ids" | write_state "stash: $(host_label) のスタッシュ一覧 ($(now))"

  if ig rev-parse -q --verify "$SC_REMOTE_REF" >/dev/null &&
     ! ig merge-base --is-ancestor "$SC_REMOTE_REF" "refs/heads/$SC_BRANCH" 2>/dev/null; then
    # リモート側 bundle のオブジェクトを先に本リポジトリへ取り込む (マージで bundle が相手側に置き換わる前に)
    local rb
    rb=$(mktemp "$SC_STATE_DIR/remote-bundle.XXXXXX")
    if ig cat-file -e "$SC_REMOTE_REF:$SC_BUNDLE_FILE" 2>/dev/null; then
      ig cat-file blob "$SC_REMOTE_REF:$SC_BUNDLE_FILE" >"$rb"
      fetch_bundle "$rb"
    fi
    rm -f "$rb"

    # 一覧は 3-way の集合として統合する (git の union マージだけだと、隣り合う行の削除が復活することがある)
    local base_ref ours theirs base_list
    base_ref=$(ig merge-base "refs/heads/$SC_BRANCH" "$SC_REMOTE_REF" 2>/dev/null || true)
    ours=$(read_list_at "refs/heads/$SC_BRANCH")
    theirs=$(read_list_at "$SC_REMOTE_REF")
    base_list=""
    [ -z "$base_ref" ] || base_list=$(read_list_at "$base_ref")
    SC_MERGED_LIST=$(merge_lists "$base_list" "$ours" "$theirs")

    local -a opts=(--no-edit -q)
    ig merge-base HEAD "$SC_REMOTE_REF" >/dev/null 2>&1 || opts+=(--allow-unrelated-histories)
    if ! ig merge "${opts[@]}" -m "merge: $SC_REMOTE_NAME/$SC_BRANCH をマージ ($(host_label))" "$SC_REMOTE_REF"; then
      ig merge --abort 2>/dev/null || true
      die "satchel ブランチのマージに失敗しました"
    fi
    log "バックアップ先 $SC_REMOTE_NAME の $SC_BRANCH をマージしました"
  fi

  if [ -n "${SC_MERGED_LIST+x}" ]; then
    merged=$SC_MERGED_LIST
    unset SC_MERGED_LIST
  else
    merged=$(read_list "$SC_WT/$SC_LIST_FILE")
  fi
  local id
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    git cat-file -e "$id^{commit}" 2>/dev/null || die "スタッシュ $id のオブジェクトがありません (bundle が不完全です)"
  done <<<"$merged"

  printf '%s\n' "$merged" | restore_stash
  # マージ後の一覧で bundle を作り直す (自分側にしか無いスタッシュも含めるため)
  printf '%s\n' "$merged" | write_state "merge: 一覧を再構成 ($(host_label), $(now))"
  git update-ref -d "$SC_IMPORT_REF" 2>/dev/null || true
}

# push は、いつもバックアップ先の最新を取り込んで (do_sync) から行う。
# 呼ぶ側 (backup / prune) は先に do_sync してあるが、そのあとで別の環境が先に push していて断られたら、
# もう一度取り込み直してから push し直す (最大 3 回)
do_push() {
  local try
  require_worktree
  for try in 1 2 3; do
    if ig push -q "$SC_REMOTE" "refs/heads/$SC_BRANCH:refs/heads/$SC_BRANCH" 2>"$SC_STATE_DIR/push-error.log"; then
      ig update-ref "$SC_REMOTE_REF" "refs/heads/$SC_BRANCH"   # URL へ push したので、追跡ブランチは自分で進める
      log "バックアップ先 $SC_REMOTE_NAME の $SC_BRANCH にプッシュしました"
      return 0
    fi
    [ "$try" -lt 3 ] || break
    log "バックアップ先 $SC_REMOTE_NAME が先に更新されていたので、取り込み直してからプッシュし直します"
    do_sync
  done
  cat "$SC_STATE_DIR/push-error.log" >&2
  die "バックアップ先 $SC_REMOTE_NAME にプッシュできませんでした (つながるか確かめて、もう一度実行してください)"
}
