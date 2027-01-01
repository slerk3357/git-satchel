#!/usr/bin/env bash
# git satchel deinit [-n | --dry-run] : このリポジトリから git-satchel が作ったものをすべて消す
#   消すもの: <.git>/satchel (内部リポジトリ・clone-id など)、refs/satchel/ の下の ref
#             (submodule とチェックアウト外の submodule のリポジトリの分も)、このリポジトリの satchel.* の設定
#   消さないもの: stash 一覧 (refs/stash)・ブランチ・作業ツリー・バックアップ先のデータ・全体の設定 (~/.gitconfig)
#   取り込んだ別の PC のブランチ (refs/satchel/imported) も消えるので、要るものは先に git branch で残しておく
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    -n | --dry-run) dry=1; shift ;;
    -h | --help) sed -n '2,6p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) die "不明な引数: $1" ;;
  esac
done

# 本リポジトリと、その下の submodule のリポジトリ (<.git>/modules・<.git>/worktrees/*/modules の下) の git dir
gitdirs() {
  printf '%s\n' "$SC_COMMON_DIR"
  { find "$SC_COMMON_DIR/modules" "$SC_COMMON_DIR"/worktrees/*/modules -type f -name HEAD 2>/dev/null || true; } |
    while IFS= read -r f; do d=$(dirname "$f"); [ -d "$d/objects" ] && printf '%s\n' "$d"; done
}
n_refs=0
while IFS= read -r gd; do
  refs=$(git --git-dir="$gd" for-each-ref --format='%(refname)' refs/satchel/ 2>/dev/null || true)
  [ -n "$refs" ] || continue
  c=$(printf '%s\n' "$refs" | wc -l | tr -d ' ')
  n_refs=$((n_refs + c))
  printf '  %s: refs/satchel/ の ref %s 個\n' "${gd#"$SC_COMMON_DIR"}" "$c" | sed 's/^  : /  (本リポジトリ): /'
  if [ "$dry" = 0 ]; then
    printf '%s\n' "$refs" | while IFS= read -r r; do git --git-dir="$gd" update-ref -d "$r"; done
  fi
done < <(gitdirs)
cfg=$(git config --local --get-regexp '^satchel\.' 2>/dev/null || true)
[ -z "$cfg" ] || printf '  このリポジトリの設定: %s\n' "$(printf '%s\n' "$cfg" | awk '{ print $1 }' | tr '\n' ' ')"
[ ! -d "$SC_STATE_DIR" ] || printf '  %s\n' "$SC_STATE_DIR"
if [ "$dry" = 1 ]; then
  log "上のものが消す対象です (-n なしで実行すると消します。stash 一覧・ブランチ・バックアップ先のデータは残ります)"
  exit 0
fi
[ -z "$cfg" ] || git config --local --remove-section satchel 2>/dev/null || true
case "$SC_STATE_DIR" in */satchel) rm -rf "$SC_STATE_DIR" ;; esac
log "このリポジトリから git-satchel の記録を消しました。stash 一覧・ブランチ・バックアップ先のデータはそのままです"
