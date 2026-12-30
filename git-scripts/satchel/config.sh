#!/usr/bin/env bash
# git satchel config                                   : 今いる場所と、効いている設定をすべて表示する
# git satchel config <キー>                            : そのキーの効いている値を表示する
# git satchel config [--local | --global] <キー> <値>  : 設定する
# git satchel config [--local | --global] --unset <キー>: 設定を外して既定に戻す
# git satchel config --keys                            : キーの一覧
#
# 今いる場所 (リポジトリ・worktree・submodule) を見分け、この場所 → 親 → … → satchel の対象 → 全体の設定 → 既定
# の順に重ねて表示する。satchel の操作で使われるのは、対象のリポジトリから見た値 (対象 → 全体 → 既定)。
# --local は satchel の対象のリポジトリの設定、--global は全体 (~/.gitconfig) の設定。
#
# 変えられるキー:
#   host            この PC の名前 (satchel.host)。git satchel host rename と同じく、登録簿で確かめてから変える
#   remote          このリポジトリのバックアップ先の名前 (satchel.remote)。--local のみ
#   default-remote  既定のバックアップ先の名前 (satchel.defaultRemote)。--global のみ
#   branch          バックアップ先で使うブランチ名 (satchel.branch)。--local のみ。手元の satchel ブランチも名前を変える
#   base-exclude    stash の bundle から除くコミット (satchel.baseExclude): remotes か all
# 読むだけのキー:
#   location / backup-path / remote-url / device-id / clone-id / clone-name
set -euo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$dir/registry.sh"
source "$dir/locate.sh"
log()  { printf '[satchel] %s\n' "$*"; }
warn() { printf '[satchel] 警告: %s\n' "$*" >&2; }
die()  { printf '[satchel] エラー: %s\n' "$*" >&2; exit 1; }

KEYS_RW="host remote default-remote branch base-exclude"
KEYS_RO="location backup-path remote-url device-id clone-id clone-name"

sc_clear_git_env
IN_REPO=0
if sc_locate; then IN_REPO=1; T=${LOC_PATH[LOC_TARGET]}; fi
need_repo() { [ "$IN_REPO" = 1 ] || die "$1 はリポジトリの中で実行してください"; }

gitkey() {
  case "$1" in
    host) echo satchel.host ;; remote) echo satchel.remote ;; default-remote) echo satchel.defaultRemote ;;
    branch) echo satchel.branch ;; base-exclude) echo satchel.baseExclude ;;
    *) return 1 ;;
  esac
}
local_at() { git -C "$1" config --local --get "$2" 2>/dev/null || true; }
global_of() { git config --global --get "$1" 2>/dev/null || true; }

# effective <キー>: 「値<TAB>出どころ」(対象のリポジトリから見た値)
effective() {
  local k=$1 gk v
  gk=$(gitkey "$k")
  if [ "$IN_REPO" = 1 ] && [ "$k" != default-remote ]; then
    v=$(local_at "$T" "$gk"); [ -z "$v" ] || { printf '%s\t%s\n' "$v" "対象のリポジトリの設定"; return; }
  fi
  if [ "$k" != remote ] && [ "$k" != branch ]; then
    v=$(global_of "$gk"); [ -z "$v" ] || { printf '%s\t%s\n' "$v" "全体の設定"; return; }
  fi
  case "$k" in
    host) printf '%s\t%s\n' "$(sc_default_host)" "既定 (HOSTNAME / hostname)" ;;
    remote) printf '%s\t%s\n' "$(effective default-remote | cut -f1)" "既定 (default-remote)" ;;
    default-remote) printf '%s\t%s\n' backup "既定" ;;
    branch) need_repo branch; printf '%s\t%s\n' "$(sc_default_branch_in "$T")" "既定 (origin の URL から)" ;;
    base-exclude) printf '%s\t%s\n' remotes "既定" ;;
  esac
}

common_dir() { (cd "$1" && sc_abs_dir "$(git rev-parse --git-common-dir)"); }
clone_id() { local f; f=$(common_dir "$T")/satchel/clone-id; [ -s "$f" ] && cat "$f" || true; }
# 対象のリポジトリの手元の satchel ブランチから、この clone の名前を探す (無ければ次に付く名前)
clone_name() {
  local id ref host c f
  id=$(clone_id); host=$(effective host | cut -f1)
  ref=refs/heads/$(effective branch | cut -f1)
  if [ -n "$id" ] && git -C "$T" rev-parse -q --verify "$ref" >/dev/null; then
    f=$(mktemp)
    while IFS= read -r c; do
      git -C "$T" cat-file blob "$ref:hosts/$(sc_enc "$host")/clones/$c/snapshot.gitconfig" >"$f" 2>/dev/null || continue
      if [ "$(git config -f "$f" --get snapshot.cloneid || true)" = "$id" ]; then rm -f "$f"; printf '%s\t%s\n' "$(sc_dec "$c")" "保存済み"; return; fi
    done < <(git -C "$T" ls-tree --name-only "$ref:hosts/$(sc_enc "$host")/clones" 2>/dev/null || true)
    rm -f "$f"
  fi
  local cd; cd=$(common_dir "$T")
  if [ "$(basename "$cd")" = .git ]; then c=$(basename "$(dirname "$cd")"); else c=$(basename "$cd" .git); fi
  printf '%s\t%s\n' "$c" "まだ保存されていません。次の backup でこの名前 (重なれば -2 など) になります"
}
backup_path() {
  local p i
  p="hosts/$(sc_enc "$(effective host | cut -f1)")/clones/$(sc_enc "$(clone_name | cut -f1)")"
  i=$LOC_TARGET
  while [ "$i" -gt 0 ]; do
    p="$p/worktrees/$(sc_enc "${LOC_WT[i]}")/submodules/$(sc_enc "${LOC_SUB[i - 1]}")"
    i=$((i - 1))
  done
  printf '%s/  (worktree %s)\n' "$p" "${LOC_WT[0]}"
}
remote_url() { git config --get "satchel.remote-names.$(effective remote | cut -f1).url" 2>/dev/null || echo "(未登録)"; }

get_ro() {
  case "$1" in
    location) need_repo location; local i; for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do printf '%s\t%s\n' "${LOC_PATH[i]}" "$(sc_loc_kind "$i")"; done ;;
    backup-path) need_repo backup-path; printf '%s:%s:%s\n' "$(effective remote | cut -f1)" "$(effective branch | cut -f1)" "$(backup_path)" ;;
    remote-url) remote_url ;;
    device-id) sc_device_id ;;
    clone-id) need_repo clone-id; local id; id=$(clone_id); printf '%s\n' "${id:-(まだありません。最初の backup で作られます)}" ;;
    clone-name) need_repo clone-name; clone_name | cut -f1 ;;
  esac
}

show_all() {
  local i k gk v line eff src
  if [ "$IN_REPO" = 1 ]; then
    echo "今いる場所 (内側から外側へ):"
    for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do
      line="  ${LOC_PATH[i]}  $(sc_loc_kind "$i")"
      [ "$i" != 0 ] || line="$line  ← 今いる場所"
      [ "$i" != "$LOC_TARGET" ] || line="$line  ← satchel の対象"
      printf '%s\n' "$line"
    done
    echo
  else
    echo "今いる場所: git リポジトリの外 (全体の設定だけを表示します)"
    echo
  fi
  echo "設定 (この場所 → 外側 → 全体 → 既定 の順。* が satchel の操作で使われる値):"
  for k in $KEYS_RW; do
    [ "$IN_REPO" = 1 ] || [ "$k" = host ] || [ "$k" = default-remote ] || [ "$k" = base-exclude ] || continue
    gk=$(gitkey "$k")
    eff=$(effective "$k"); src=${eff#*$'\t'}; eff=${eff%%$'\t'*}
    printf '  %s (%s)\n' "$k" "$gk"
    if [ "$IN_REPO" = 1 ] && [ "$k" != default-remote ]; then
      for ((i = 0; i < ${#LOC_PATH[@]}; i++)); do
        v=$(local_at "${LOC_PATH[i]}" "$gk"); [ -n "$v" ] || continue
        line="    $v  [$( [ "$i" = 0 ] && echo この場所 || echo "外側 $i 段目") ${LOC_PATH[i]}]"
        if [ "$i" = "$LOC_TARGET" ]; then line="$line *"; elif [ "$i" -lt "$LOC_TARGET" ]; then line="$line (対象より内側なので使われません)"; fi
        printf '%s\n' "$line"
      done
    fi
    if [ "$k" != remote ] && [ "$k" != branch ]; then
      v=$(global_of "$gk")
      [ -z "$v" ] || printf '    %s  [全体の設定]%s\n' "$v" "$( [ "$src" = 全体の設定 ] && echo ' *')"
    fi
    case "$src" in 既定*) printf '    %s  [%s] *\n' "$eff" "$src" ;; esac
  done
  echo
  echo "読むだけの値:"
  printf '  %-12s %s\n' remote-url "$(remote_url)"
  printf '  %-12s %s\n' device-id "$(sc_device_id)"
  if [ "$IN_REPO" = 1 ]; then
    printf '  %-12s %s\n' clone-id "$(get_ro clone-id)"
    v=$(clone_name); printf '  %-12s %s (%s)\n' clone-name "${v%%$'\t'*}" "${v#*$'\t'}"
    printf '  %-12s %s\n' backup-path "$(get_ro backup-path)"
  fi
}

scope="" unset=0 args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --local) scope=local; shift ;;
    --global) scope=global; shift ;;
    --unset) unset=1; shift ;;
    --keys) printf '%s\n' $KEYS_RW $KEYS_RO; exit 0 ;;
    -l | --list) shift ;;
    -h | --help) sed -n '2,22p' "${BASH_SOURCE[0]}"; exit 0 ;;
    -*) die "不明なオプション: $1" ;;
    *) args+=("$1"); shift ;;
  esac
done

if [ "${#args[@]}" -eq 0 ]; then
  [ "$unset" = 0 ] || die "--unset にはキーが必要です"
  show_all; exit 0
fi
key=${args[0]}
case " $KEYS_RW $KEYS_RO " in *" $key "*) ;; *) die "知らないキーです: $key (git satchel config --keys で一覧)" ;; esac
case " $KEYS_RO " in
  *" $key "*)
    [ "${#args[@]}" -eq 1 ] && [ "$unset" = 0 ] || die "$key は読むだけの値です"
    get_ro "$key"; exit 0 ;;
esac
if [ "${#args[@]}" -eq 1 ] && [ "$unset" = 0 ]; then effective "$key" | cut -f1; exit 0; fi
[ "${#args[@]}" -le 2 ] || die "値は 1 つだけ指定してください"
val=${args[1]:-}
[ "$unset" = 0 ] || [ -z "$val" ] || die "--unset には値を付けません"
[ "$unset" = 1 ] || [ -n "$val" ] || die "値が必要です"
gk=$(gitkey "$key")

only_scope() { [ -z "$scope" ] || [ "$scope" = "$1" ] || die "$key は --$1 だけで設定できます"; scope=$1; }
case "$key" in
  host)
    if [ "$unset" = 1 ]; then
      [ "$scope" = global ] && die "全体の PC 名は外せません。git satchel host rename で変えてください"
      need_repo "--unset host"
      [ -n "$(local_at "$T" "$gk")" ] || { log "このリポジトリには PC 名が設定されていません"; exit 0; }
      git -C "$T" config --local --unset "$gk"
      log "このリポジトリの PC 名を外しました。今の PC 名は $(effective host | cut -f1) です (次の backup で記録を移します)"
    else
      [ "$IN_REPO" = 0 ] || cd "$T"
      exec bash "$dir/host.sh" rename "$val" ${scope:+"--$scope"}
    fi ;;
  remote)
    only_scope local; need_repo remote
    if [ "$unset" = 1 ]; then git -C "$T" config --local --unset "$gk" 2>/dev/null || true
      log "このリポジトリのバックアップ先を既定 ($(effective remote | cut -f1)) に戻しました"
    else
      git config --get "satchel.remote-names.$val.url" >/dev/null ||
        die "バックアップ先 $val がありません。git satchel remote -v で確認し、git satchel remote add $val <URL> で追加してください"
      git -C "$T" config --local "$gk" "$val"
      log "このリポジトリのバックアップ先を $val にしました (次の backup から $val に保存します)"
    fi ;;
  default-remote)
    only_scope global
    if [ "$unset" = 1 ]; then git config --global --unset "$gk" 2>/dev/null || true; log "既定のバックアップ先を backup に戻しました"
    else exec bash "$dir/remote.sh" set-default "$val"; fi ;;
  branch)
    only_scope local; need_repo branch
    old=$(effective branch | cut -f1)
    if [ "$unset" = 1 ]; then new=$(sc_default_branch_in "$T"); else new=$val; fi
    git check-ref-format --branch "$new" >/dev/null 2>&1 || die "ブランチ名として使えません: $new"
    case "$new" in */*) die "ブランチ名に / は使えません。satchel-<名前> のようにハイフンでつないでください" ;; esac
    if [ "$new" != "$old" ] && git -C "$T" rev-parse -q --verify "refs/heads/$old" >/dev/null; then
      git -C "$T" rev-parse -q --verify "refs/heads/$new" >/dev/null && die "手元にブランチ $new がすでにあります"
      git -C "$T" branch -m "$old" "$new"   # 作業用の worktree も新しい名前のブランチを指したままになる
      log "手元の satchel ブランチ $old を $new に変えました"
      log "バックアップ先の $old はそのまま残ります。次の backup で $new として push します"
    fi
    if [ "$unset" = 1 ]; then git -C "$T" config --local --unset "$gk" 2>/dev/null || true; else git -C "$T" config --local "$gk" "$new"; fi
    log "ブランチ名: $new" ;;
  base-exclude)
    [ -n "$scope" ] || scope=local
    [ "$scope" = global ] || need_repo base-exclude
    if [ "$unset" = 1 ]; then
      if [ "$scope" = local ]; then git -C "$T" config --local --unset "$gk" 2>/dev/null || true; else git config --global --unset "$gk" 2>/dev/null || true; fi
      log "base-exclude を外しました。今の値は $(effective base-exclude | cut -f1) です"
    else
      case "$val" in remotes | all) ;; *) die "base-exclude は remotes か all です" ;; esac
      if [ "$scope" = local ]; then git -C "$T" config --local "$gk" "$val"; else git config --global "$gk" "$val"; fi
      log "base-exclude を $val にしました ($( [ "$scope" = local ] && echo 対象のリポジトリの設定 || echo 全体の設定))"
    fi ;;
esac
