#!/usr/bin/env bash
# git satchel config: satchel の設定を git config と同じ使い方で読む・変える
#
#   git satchel config list [--local | --global] [--show-scope] [--show-origin] [--name-only]
#   git satchel config get [--local | --global] [--all] [--show-scope] [--show-origin] <名前>
#   git satchel config set [--local | --global] <名前> <値>
#   git satchel config unset [--local | --global] <名前>
#
# 古い形も使える: <名前> / <名前> <値> / --get / --get-all / --unset / --unset-all / -l (--list)
#
# <名前> は satchel. を付けても付けなくてもよく、大文字・小文字は区別しない (例: host, satchel.defaultRemote)
#   host / remote / defaultRemote / branch / baseExclude   読む・変える
#   remote-names.<バックアップ先>.url                       読むだけ (変えるのは git satchel remote)
#   location / backupPath / remoteUrl / deviceId / cloneId / cloneName
#                                                          satchel が求める値。読むだけ
#
# satchel の操作は、satchel の対象のリポジトリ (submodule の中にいても、いちばん外側) で git config --get した値を使う。
# get --all は、その値を決める候補を、優先度の低いものから順にすべて出す (最後の行が使われる値。git config と同じ)。
#   submodule / superproject  今いる場所から見た、対象より内側・外側のリポジトリの設定 (satchel は使わない)
#   default                   どこにも設定が無いときの既定の値
#   system / global / local / worktree / command
#                             対象のリポジトリから見た git config のスコープ (git config --show-scope と同じ)
# set / unset は git config と同じく、指定が無ければ --local (対象のリポジトリ) に書く
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$dir/registry.sh"
source "$dir/locate.sh"
log()  { printf '[satchel] %s\n' "$*"; }
die()  { printf '[satchel] エラー: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,/^set /p' "${BASH_SOURCE[0]}" | grep '^#' | sed 's/^# \{0,1\}//'; }

sc_clear_git_env
IN_REPO=0 T=""
if sc_locate; then IN_REPO=1; T=${LOC_PATH[LOC_TARGET]}; fi
need_repo() { [ "$IN_REPO" = 1 ] || die "${1:-ここ} はリポジトリの中で実行してください"; }
tgit() { if [ "$IN_REPO" = 1 ]; then git -C "$T" "$@"; else git "$@"; fi; }

# 名前を正規化して「種類<TAB>satchel.<名前>」を出す。種類: rw / url / ro
canon() {
  local k=$1 low
  case "$k" in [Ss][Aa][Tt][Cc][Hh][Ee][Ll].*) k=${k#*.} ;; esac
  case "$k" in
    [Rr][Ee][Mm][Oo][Tt][Ee]-[Nn][Aa][Mm][Ee][Ss].*.[Uu][Rr][Ll])
      local n=${k#*.}; n=${n%.*}; printf 'url\tsatchel.remote-names.%s.url\n' "$n"; return ;;
  esac
  low=$(printf '%s' "$k" | tr 'A-Z' 'a-z' | tr -d '-')
  case "$low" in
    host) printf 'rw\tsatchel.host\n' ;; remote) printf 'rw\tsatchel.remote\n' ;;
    defaultremote) printf 'rw\tsatchel.defaultRemote\n' ;; branch) printf 'rw\tsatchel.branch\n' ;;
    baseexclude) printf 'rw\tsatchel.baseExclude\n' ;;
    location) printf 'ro\tlocation\n' ;; backuppath) printf 'ro\tbackupPath\n' ;; remoteurl) printf 'ro\tremoteUrl\n' ;;
    deviceid) printf 'ro\tdeviceId\n' ;; cloneid) printf 'ro\tcloneId\n' ;; clonename) printf 'ro\tcloneName\n' ;;
    *) return 1 ;;
  esac
}

# file:<相対パス> を、そのリポジトリからの絶対パスにする (どこから実行しても分かるように)
abs_origin() { # <基準のディレクトリ> <origin>
  local base=$1 o=$2 q="" p
  case "$o" in file:*) ;; *) printf '%s' "$o"; return ;; esac
  p=${o#file:}
  case "$p" in '"'*) q='"'; p=${p#\"} ;; esac
  case "$p" in /* | [A-Za-z]:*) ;; *) p="$base/$p" ;; esac
  printf 'file:%s%s' "$q" "$p"
}

# 既定の値: 「origin<TAB>値」
default_of() {
  case "$1" in
    satchel.host) if [ -n "${HOSTNAME:-}" ]; then printf 'default:HOSTNAME\t%s\n' "$HOSTNAME"; else printf 'default:hostname\t%s\n' "$(hostname)"; fi ;;
    satchel.remote) printf 'default:satchel.defaultRemote\t%s\n' "$(effective satchel.defaultRemote)" ;;
    satchel.defaultRemote) printf 'default:satchel\tbackup\n' ;;
    satchel.baseExclude) printf 'default:satchel\tremotes\n' ;;
    satchel.branch)
      [ "$IN_REPO" = 1 ] || return 0
      if git -C "$T" config --get remote.origin.url >/dev/null 2>&1; then printf 'default:remote.origin.url\t%s\n' "$(sc_default_branch_in "$T")"
      else printf 'default:folder\t%s\n' "$(sc_default_branch_in "$T")"; fi ;;
  esac
}

# 候補を「スコープ<TAB>origin<TAB>値」で、優先度の低い順に出す。$2 = all / local / global
layers() {
  local key=$1 filter=$2 i line scope o v
  if [ "$filter" = all ] && [ "$IN_REPO" = 1 ]; then
    for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do
      [ "$i" != "$LOC_TARGET" ] || continue
      if [ "$i" -lt "$LOC_TARGET" ]; then scope=submodule; else scope=superproject; fi
      git -C "${LOC_PATH[i]}" config --local --show-origin --get-all "$key" 2>/dev/null | while IFS=$'\t' read -r o v; do
        printf '%s\t%s\t%s\n' "$scope" "$(abs_origin "${LOC_PATH[i]}" "$o")" "$v"
      done || true
    done
  fi
  if [ "$filter" = all ]; then
    line=$(default_of "$key")
    [ -z "$line" ] || printf 'default\t%s\n' "$line"
  fi
  local opt=()
  [ "$filter" = all ] || opt=("--$filter")
  tgit config ${opt[@]+"${opt[@]}"} --show-scope --show-origin --get-all "$key" 2>/dev/null | while IFS=$'\t' read -r scope o v; do
    printf '%s\t%s\t%s\n' "$scope" "$(abs_origin "${T:-.}" "$o")" "$v"
  done || true
  return 0
}
effective() { layers "$1" all | tail -n 1 | cut -f3-; }

# ---- satchel が求める値 ----
common_dir() { (cd "$1" && sc_abs_dir "$(git rev-parse --git-common-dir)"); }
irepo() { printf '%s/satchel/repo\n' "$(common_dir "$T")"; }
clone_id() { local f; f=$(common_dir "$T")/satchel/clone-id; [ -s "$f" ] && cat "$f" || true; }
clone_name() { # 手元の satchel ブランチから、この clone の名前を探す (無ければ次に付く名前)
  local id ref host c f cd
  id=$(clone_id); host=$(effective satchel.host)
  ref=refs/heads/$(effective satchel.branch)
  local ir; ir=$(irepo)
  if [ -n "$id" ] && [ -d "$ir/.git" ] && git -C "$ir" rev-parse -q --verify "$ref" >/dev/null; then
    f=$(mktemp)
    while IFS= read -r c; do
      git -C "$ir" cat-file blob "$ref:hosts/$(sc_enc "$host")/clones/$c/snapshot.gitconfig" >"$f" 2>/dev/null || continue
      if [ "$(git config -f "$f" --get snapshot.cloneid || true)" = "$id" ]; then rm -f "$f"; sc_dec "$c"; echo; return; fi
    done < <(git -C "$ir" ls-tree --name-only "$ref:hosts/$(sc_enc "$host")/clones" 2>/dev/null || true)
    rm -f "$f"
  fi
  cd=$(common_dir "$T")
  if [ "$(basename "$cd")" = .git ]; then basename "$(dirname "$cd")"; else basename "$cd" .git; fi
}
computed() {
  local i p
  case "$1" in
    location) need_repo location
      for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do
        p="${LOC_PATH[i]}	$(sc_loc_kind "$i")"
        [ "$i" != 0 ] || p="$p	(今いる場所)"
        [ "$i" != "$LOC_TARGET" ] || p="$p	(satchel の対象)"
        printf '%s\n' "$p"
      done ;;
    backupPath) need_repo backupPath
      p="hosts/$(sc_enc "$(effective satchel.host)")/clones/$(sc_enc "$(clone_name)")"
      i=$LOC_TARGET
      while [ "$i" -gt 0 ]; do p="$p/worktrees/$(sc_enc "${LOC_WT[i]}")/submodules/$(sc_enc "${LOC_SUB[i - 1]}")"; i=$((i - 1)); done
      printf '%s:%s:%s/worktrees/%s/\n' "$(effective satchel.remote)" "$(effective satchel.branch)" "$p" "$(sc_enc "${LOC_WT[0]}")" ;;
    remoteUrl) tgit config --get "satchel.remote-names.$(effective satchel.remote).url" || return 1 ;;
    deviceId) sc_device_id ;;
    cloneId) need_repo cloneId; p=$(clone_id); [ -n "$p" ] || return 1; printf '%s\n' "$p" ;;
    cloneName) need_repo cloneName; clone_name ;;
  esac
}

# ---- 引数 ----
mode="" scope="" all=0 show_scope=0 show_origin=0 name_only=0 args=()
case "${1:-}" in list | get | set | unset) mode=$1; shift ;; esac
while [ $# -gt 0 ]; do
  case "$1" in
    --local) scope=local ;;
    --global) scope=global ;;
    --all) all=1 ;;
    --show-scope) show_scope=1 ;;
    --show-origin) show_origin=1 ;;
    --name-only) name_only=1 ;;
    --get) mode=get ;;
    --get-all) mode=get; all=1 ;;
    --unset | --unset-all) mode=unset ;;
    -l | --list) mode=list ;;
    -h | --help) usage; exit 0 ;;
    --) shift; args+=("$@"); break ;;
    -*) die "不明なオプション: $1" ;;
    *) args+=("$1") ;;
  esac
  shift
done
if [ -z "$mode" ]; then
  case ${#args[@]} in
    0) usage >&2; exit 129 ;;
    1) mode=get ;;
    2) mode=set ;;
    *) die "引数が多すぎます" ;;
  esac
fi
case "$mode" in
  list) [ "${#args[@]}" -eq 0 ] || die "list に名前は付けません" ;;
  get | unset) [ "${#args[@]}" -eq 1 ] || die "$mode には名前を 1 つ指定してください" ;;
  set) [ "${#args[@]}" -eq 2 ] || die "set には名前と値を指定してください" ;;
esac

prefix() { # <scope> <origin>
  local s=""
  [ "$show_scope" = 0 ] || s="$s$1	"
  [ "$show_origin" = 0 ] || s="$s$2	"
  printf '%s' "$s"
}

if [ "$mode" = list ]; then
  [ "$scope" != local ] || need_repo --local
  filter=${scope:-all}
  {
    if [ "$filter" = all ] && [ "$IN_REPO" = 1 ]; then
      for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do
        [ "$i" != "$LOC_TARGET" ] || continue
        if [ "$i" -lt "$LOC_TARGET" ]; then s=submodule; else s=superproject; fi
        git -C "${LOC_PATH[i]}" config --local --show-origin --get-regexp '^satchel\.' 2>/dev/null | while IFS=$'\t' read -r o kv; do
          printf '%s\t%s\t%s\n' "$s" "$(abs_origin "${LOC_PATH[i]}" "$o")" "$kv"
        done || true
      done
    fi
    opt=(); [ "$filter" = all ] || opt=("--$filter")
    tgit config ${opt[@]+"${opt[@]}"} --show-scope --show-origin --get-regexp '^satchel\.' 2>/dev/null | while IFS=$'\t' read -r s o kv; do
      printf '%s\t%s\t%s\n' "$s" "$(abs_origin "${T:-.}" "$o")" "$kv"
    done || true
  } | while IFS=$'\t' read -r s o kv; do
    k=${kv%% *}; v=${kv#* }; [ "$v" != "$kv" ] || v=""
    if [ "$name_only" = 1 ]; then printf '%s%s\n' "$(prefix "$s" "$o")" "$k"
    else printf '%s%s=%s\n' "$(prefix "$s" "$o")" "$k" "$v"; fi
  done
  exit 0
fi

c=$(canon "${args[0]}") || die "知らない名前です: ${args[0]} (git satchel config --help で一覧)"
kind=${c%%	*} key=${c#*	}

if [ "$mode" = get ]; then
  if [ "$kind" = ro ]; then
    [ -z "$scope" ] && [ "$all" = 0 ] || die "$key は satchel が求める値なので、--local・--global・--all は使えません"
    out=$(computed "$key") || exit 1
    printf '%s\n' "$out" | while IFS= read -r line; do printf '%s%s\n' "$(prefix computed computed:)" "$line"; done
    exit 0
  fi
  [ "$scope" != local ] || need_repo --local
  lines=$(layers "$key" "${scope:-all}")
  [ -n "$lines" ] || exit 1
  [ "$all" = 1 ] || lines=$(printf '%s\n' "$lines" | tail -n 1)
  printf '%s\n' "$lines" | while IFS=$'\t' read -r s o v; do printf '%s%s\n' "$(prefix "$s" "$o")" "$v"; done
  exit 0
fi

# ---- set / unset ----
[ "$kind" != ro ] || die "$key は satchel が求める値なので変えられません"
[ "$kind" != url ] || die "バックアップ先の URL は git satchel remote set-url / add / remove で変えてください"
[ "$show_scope$show_origin$all$name_only" = 0000 ] || die "$mode では --show-scope・--show-origin・--all は使えません"
scope=${scope:-local}
[ "$scope" = global ] || need_repo "--local の設定"
cfg() { if [ "$scope" = local ]; then git -C "$T" config --local "$@"; else git config --global "$@"; fi; }
where() { [ "$scope" = local ] && echo "このリポジトリ ($T)" || echo "全体の設定"; }
val=${args[1]:-}

case "$key" in
  satchel.host)
    if [ "$mode" = unset ]; then
      [ "$scope" = local ] || die "全体の PC 名は外せません。git satchel host rename で変えてください"
      git -C "$T" config --local --unset-all "$key" 2>/dev/null || { log "このリポジトリには PC 名が設定されていません"; exit 0; }
      log "このリポジトリの PC 名を外しました。今の PC 名は $(effective "$key") です (次の backup で記録を移します)"
    else
      [ "$IN_REPO" = 0 ] || cd "$T"
      exec bash "$dir/host.sh" rename "$val" "--$scope"
    fi ;;
  satchel.remote | satchel.defaultRemote)
    if [ "$mode" = unset ]; then
      cfg --unset-all "$key" 2>/dev/null || true
      log "$key を外しました ($(where))。今の値は $(effective "$key") です"
    else
      git config --get "satchel.remote-names.$val.url" >/dev/null ||
        die "バックアップ先 $val がありません。git satchel remote -v で確認し、git satchel remote add $val <URL> で追加してください"
      cfg "$key" "$val"
      log "$key を $val にしました ($(where))"
    fi ;;
  satchel.branch)
    [ "$scope" = local ] || die "branch はリポジトリごとに分ける名前なので、--global には書けません"
    old=$(effective "$key")
    if [ "$mode" = unset ]; then new=$(sc_default_branch_in "$T"); else new=$val; fi
    git check-ref-format --branch "$new" >/dev/null 2>&1 || die "ブランチ名として使えません: $new"
    case "$new" in */*) die "ブランチ名に / は使えません。satchel-<名前> のようにハイフンでつないでください" ;; esac
    ir=$(irepo)
    if [ "$new" != "$old" ] && [ -d "$ir/.git" ] && git -C "$ir" rev-parse -q --verify "refs/heads/$old" >/dev/null; then
      git -C "$ir" rev-parse -q --verify "refs/heads/$new" >/dev/null && die "手元にブランチ $new がすでにあります"
      git -C "$ir" branch -m "$old" "$new"   # 内部リポジトリの HEAD も新しい名前のブランチを指す
      log "手元の satchel ブランチ $old を $new に変えました"
      log "バックアップ先の $old はそのまま残ります。次の backup で $new として push します"
    fi
    if [ "$mode" = unset ]; then cfg --unset-all "$key" 2>/dev/null || true; else cfg "$key" "$new"; fi
    log "branch: $new" ;;
  satchel.baseExclude)
    if [ "$mode" = unset ]; then
      cfg --unset-all "$key" 2>/dev/null || true
      log "$key を外しました ($(where))。今の値は $(effective "$key") です"
    else
      case "$val" in remotes | all) ;; *) die "baseExclude は remotes か all です" ;; esac
      cfg "$key" "$val"
      log "$key を $val にしました ($(where))"
    fi ;;
esac
