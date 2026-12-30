#!/usr/bin/env bash
# git satchel remote : バックアップ先リポジトリを git remote と同じように名前と URL で管理する
#   バックアップ先は全体の設定 (git config --global) の satchel.remote-names.<名前>.url に置き、
#   既定のバックアップ先の名前は satchel.defaultRemote (無ければ backup)
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/registry.sh"
log()  { printf '[satchel] %s\n' "$*"; }
warn() { printf '[satchel] 警告: %s\n' "$*" >&2; }
die()  { printf '[satchel] エラー: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
使い方: git satchel remote [-v | --verbose]
        git satchel remote add <名前> <URL> [--allow-public]
        git satchel remote rename <古い名前> <新しい名前>
        git satchel remote remove <名前>
        git satchel remote get-url <名前>
        git satchel remote set-url <名前> <URL> [--allow-public]
  誰でも読めるリポジトリは、--allow-public を付けない限りバックアップ先にしない
        git satchel remote set-default <名前>
USAGE
}

g() { git config --global "$@"; }
names() { g --get-regexp '^satchel\.remote-names\..*\.url$' 2>/dev/null | sed -e 's/^satchel\.remote-names\.//' -e 's/\.url .*$//' || true; }
url_of() { g --get "satchel.remote-names.$1.url" 2>/dev/null; }
exists() { url_of "$1" >/dev/null; }
default_name() { g --get satchel.defaultRemote 2>/dev/null || echo backup; }
take_allow_public() { allow_public=0; rest=(); local a; for a in "$@"; do if [ "$a" = --allow-public ]; then allow_public=1; else rest+=("$a"); fi; done; }
check_public() {
  [ "$allow_public" = 0 ] || return 0
  if sc_url_public "$1"; then sc_public_message "$1" >&2; exit 1; fi
}
check_name() {
  case "$1" in
    '' | *[!A-Za-z0-9._-]* | -*) die "名前に使えるのは英数字と . _ - だけです: '$1'" ;;
  esac
}
in_repo() { git rev-parse --git-dir >/dev/null 2>&1; }

cmd=${1:-list}
[ $# -eq 0 ] || shift
case "$cmd" in
  list | -v | --verbose)
    verbose=0
    [ "$cmd" = list ] || verbose=1
    [ "${1:-}" = -v ] || [ "${1:-}" = --verbose ] && verbose=1
    def=$(default_name)
    names | while IFS= read -r n; do
      mark=""; [ "$n" = "$def" ] && mark=" (既定)"
      if [ "$verbose" = 1 ]; then printf '%s\t%s%s\n' "$n" "$(url_of "$n")" "$mark"; else printf '%s%s\n' "$n" "$mark"; fi
    done
    ;;
  add)
    take_allow_public "$@"; set -- ${rest[@]+"${rest[@]}"}
    [ $# -eq 2 ] || { usage >&2; exit 1; }
    check_public "$2"
    check_name "$1"
    exists "$1" && die "バックアップ先 $1 はすでにあります ($(url_of "$1"))。変えるなら git satchel remote set-url $1 <URL>"
    g "satchel.remote-names.$1.url" "$2"
    log "バックアップ先 $1 を追加しました: $2"
    ;;
  set-url)
    take_allow_public "$@"; set -- ${rest[@]+"${rest[@]}"}
    [ $# -eq 2 ] || { usage >&2; exit 1; }
    check_public "$2"
    exists "$1" || die "バックアップ先 $1 がありません"
    g "satchel.remote-names.$1.url" "$2"
    log "バックアップ先 $1 の URL を変えました: $2"
    ;;
  get-url)
    [ $# -eq 1 ] || { usage >&2; exit 1; }
    url_of "$1" || die "バックアップ先 $1 がありません"
    ;;
  rename)
    [ $# -eq 2 ] || { usage >&2; exit 1; }
    exists "$1" || die "バックアップ先 $1 がありません"
    check_name "$2"
    exists "$2" && die "バックアップ先 $2 はすでにあります"
    g --rename-section "satchel.remote-names.$1" "satchel.remote-names.$2"
    [ "$(default_name)" = "$1" ] && g satchel.defaultRemote "$2"
    if in_repo && [ "$(git config --local --get satchel.remote 2>/dev/null || true)" = "$1" ]; then
      git config --local satchel.remote "$2"
    fi
    log "バックアップ先 $1 を $2 に名前を変えました"
    warn "$1 を使っているほかのリポジトリでは、git satchel init -r $2 で付け直してください"
    ;;
  remove | rm)
    [ $# -eq 1 ] || { usage >&2; exit 1; }
    exists "$1" || die "バックアップ先 $1 がありません"
    g --remove-section "satchel.remote-names.$1"
    log "バックアップ先 $1 を外しました (バックアップ先のリポジトリの中身はそのままです)"
    if [ "$(default_name)" = "$1" ]; then
      warn "$1 は既定のバックアップ先でした。git satchel remote set-default <名前> で決め直してください"
    fi
    warn "$1 を使っているリポジトリでは、git satchel init -r <名前> で付け直してください"
    ;;
  set-default)
    [ $# -eq 1 ] || { usage >&2; exit 1; }
    exists "$1" || die "バックアップ先 $1 がありません"
    g satchel.defaultRemote "$1"
    log "既定のバックアップ先を $1 にしました (これから git satchel init するリポジトリで使われます)"
    ;;
  -h | --help | help) usage ;;
  *) usage >&2; exit 1 ;;
esac
