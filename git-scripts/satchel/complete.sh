#!/usr/bin/env bash
# git satchel __complete <引数...> : 入力補完の候補を 1 行に 1 つずつ出す (completion.bash から呼ばれる)
#   最後の引数が入力中の語 (空のこともある)。候補はその語で始まるものに絞って出す
set -uo pipefail
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$dir/locate.sh"
source "$dir/registry.sh"
sc_clear_git_env

args=("$@")
[ "${#args[@]}" -gt 0 ] || args=("")
cur=${args[${#args[@]} - 1]}
prev=""; [ "${#args[@]}" -lt 2 ] || prev=${args[${#args[@]} - 2]}
sub=${args[0]}
words=("${args[@]:1:${#args[@]}-2}")   # サブコマンドと入力中の語のあいだ

out() { local w; for w in "$@"; do case "$w" in "$cur"*) printf '%s\n' "$w" ;; esac; done; }
remote_names() { git config --global --get-regexp '^satchel\.remote-names\..*\.url$' 2>/dev/null | sed -e 's/^satchel\.remote-names\.//' -e 's/\.url .*$//'; }
# satchel の対象のリポジトリ (いちばん外側) の手元のデータだけを読む。ネットワークにはつながない
target() { sc_locate && printf '%s\n' "${LOC_PATH[LOC_TARGET]}"; }
pc_clones() {
  local t br ref h c
  t=$(target) || return 0
  br=$(git -C "$t" config --get satchel.branch 2>/dev/null || sc_default_branch_in "$t")
  for ref in "refs/satchel/remote" "refs/heads/$br"; do
    git -C "$t" rev-parse -q --verify "$ref" >/dev/null || continue
    git -C "$t" ls-tree --name-only "$ref:hosts" 2>/dev/null | while IFS= read -r h; do
      printf '%s\n' "$(sc_dec "$h")"
      git -C "$t" ls-tree --name-only "$ref:hosts/$h/clones" 2>/dev/null | while IFS= read -r c; do
        printf '%s/%s\n' "$(sc_dec "$h")" "$(sc_dec "$c")"
      done
    done
    break
  done
}
own_old_names() {   # 手元に取り込んである登録簿から、この端末の名前 (今の名前を除く)
  local t me cur_host
  t=$(target) || return 0
  me=$(sc_device_id)
  cur_host=$(git -C "$t" config --get satchel.host 2>/dev/null || sc_default_host)
  (cd "$t" && reg_names_of "$me") | grep -vxF -- "$cur_host" || true
}
has_word() { local w x=$1; for w in ${words[@]+"${words[@]}"}; do [ "$w" = "$x" ] && return 0; done; return 1; }
positional_count() { local w n=0 skip=0; for w in ${words[@]+"${words[@]}"}; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case "$w" in -r | --backup-remote) skip=1 ;; -*) ;; *) n=$((n + 1)) ;; esac
  done; echo "$n"; }

if [ "${#args[@]}" -eq 1 ]; then
  out init backup sync restore prune remote host config help
  exit 0
fi

case "$prev" in
  -r | --backup-remote) out $(remote_names); exit 0 ;;
esac

case "$sub" in
  init) out -r --backup-remote --help ;;
  backup)
    case "$cur" in -*) out --no-snapshot --no-push -r --backup-remote --help ;;
      *) [ "$(positional_count)" -ge 1 ] || out $(remote_names) ;; esac ;;
  sync)
    case "$cur" in -*) out -r --backup-remote --help ;;
      *) [ "$(positional_count)" -ge 1 ] || out $(remote_names) ;; esac ;;
  prune)
    case "$cur" in -*) out -n --dry-run --no-push -r --backup-remote --help ;;
      *) [ "$(positional_count)" -ge 1 ] || out $(remote_names) ;; esac ;;
  restore)
    case "$cur" in -*) out -r --backup-remote --help ;;
      *) [ "$(positional_count)" -ge 1 ] || { IFS=$'\n'; out $(pc_clones); } ;; esac ;;
  remote)
    if [ "${#words[@]}" -eq 0 ]; then out -v --verbose add rename remove rm get-url set-url set-default help; exit 0; fi
    case "$cur" in -*) case "${words[0]}" in add | set-url) out --allow-public ;; esac; exit 0 ;; esac
    case "${words[0]}" in
      rename | remove | rm | get-url | set-url | set-default) [ "${#words[@]}" -ge 2 ] || out $(remote_names) ;;
    esac ;;
  host)
    if [ "${#words[@]}" -eq 0 ]; then out show rename list release help; exit 0; fi
    case "${words[0]}" in
      rename) case "$cur" in -*) out --local --global ;; esac ;;
      list) case "$cur" in -*) out -r --backup-remote ;; esac ;;
      release) case "$cur" in -*) out -r --backup-remote ;; *) [ "$(positional_count)" -ge 2 ] || out $(own_old_names) ;; esac ;;
    esac ;;
  config)
    mode="" key="" npos=0
    for w in ${words[@]+"${words[@]}"}; do
      case "$w" in
        --get | --get-all) mode=get ;; --unset | --unset-all) mode=unset ;; -l | --list) mode=list ;;
        -*) ;;
        *) if [ -z "$mode" ] && [ "$npos" = 0 ] && [ -z "$key" ]; then
             case "$w" in list | get | set | unset) mode=$w; continue ;; esac
           fi
           npos=$((npos + 1)); [ -n "$key" ] || key=$w ;;
      esac
    done
    case "$cur" in
      -*)
        case "$mode" in
          list) out --local --global --show-scope --show-origin --name-only ;;
          get) out --local --global --all --show-scope --show-origin ;;
          set | unset) out --local --global ;;
          *) out --get --get-all --unset --unset-all --list --local --global --show-scope --show-origin --help ;;
        esac
        exit 0 ;;
    esac
    rw="host remote defaultRemote branch baseExclude"
    ro="location backupPath remoteUrl deviceId cloneId cloneName"
    if [ "$npos" = 0 ]; then
      case "$mode" in
        list) ;;
        set | unset) out $rw ;;
        get) out $rw $ro $(remote_names | sed 's/.*/remote-names.&.url/') ;;
        *) [ "${#words[@]}" -gt 0 ] || out list get set unset
           out $rw $ro ;;
      esac
      exit 0
    fi
    if [ "$npos" = 1 ] && { [ "$mode" = set ] || [ -z "$mode" ]; }; then
      case "$(printf '%s' "${key#satchel.}" | tr 'A-Z' 'a-z' | tr -d '-')" in
        remote | defaultremote) out $(remote_names) ;;
        baseexclude) out remotes all ;;
      esac
    fi ;;
esac
exit 0
