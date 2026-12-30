#!/usr/bin/env bash
# 今いる場所の見分け方 (satchel.sh・config.sh・complete.sh から source する)
#   カレントディレクトリから外側へ、submodule の親を順にたどる。各段について
#     LOC_PATH[i] : その段のリポジトリの最上位 (作業ツリー)
#     LOC_WT[i]   : その段のリポジトリの中での worktree の id (main の worktree は @main)
#     LOC_SUB[i]  : 親の段から見た submodule のパス (いちばん外側は空)
#   を作る。i = 0 が今いる場所、i が大きいほど外側。
#   LOC_TARGET は satchel が対象にする段: いちばん外側。ただし途中にそれ自体で git satchel init 済みの
#   リポジトリがあり、その外側が未設定なら、そこで止まる。

# git がエイリアスに渡す GIT_DIR などがあると、ほかのフォルダを git -C で調べても同じリポジトリを見てしまう。
# エイリアスはカレントのリポジトリの最上位で動くので、外してもそのリポジトリを指すことは変わらない
sc_clear_git_env() { unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX; }

sc_abs_dir() { (cd "$1" 2>/dev/null && pwd); }

# sc_locate [<ディレクトリ>]: 0 = git リポジトリの中, 1 = 外
sc_locate() {
  local p sp gd cd n=0 found=-1
  LOC_PATH=() LOC_WT=() LOC_SUB=() LOC_TARGET=-1
  p=$(git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null) || return 1
  while :; do
    gd=$(cd "$p" && sc_abs_dir "$(git rev-parse --git-dir)")
    cd=$(cd "$p" && sc_abs_dir "$(git rev-parse --git-common-dir)")
    LOC_PATH[n]=$p
    if [ "$gd" = "$cd" ]; then LOC_WT[n]=@main; else LOC_WT[n]=$(basename "$gd"); fi
    [ -z "$(git -C "$p" config --local --get satchel.remote 2>/dev/null || true)" ] || found=$n
    sp=$(git -C "$p" rev-parse --show-superproject-working-tree 2>/dev/null || true)
    if [ -z "$sp" ]; then LOC_SUB[n]=""; break; fi
    LOC_SUB[n]=${p#"$sp"/}
    p=$sp; n=$((n + 1))
  done
  if [ "$found" -ge 0 ]; then LOC_TARGET=$found; else LOC_TARGET=$n; fi
  return 0
}

# その段の種類を言葉で表す
sc_loc_kind() {
  local i=$1 k
  if [ -n "${LOC_SUB[i]}" ]; then k="submodule ${LOC_SUB[i]}"; else k="リポジトリ"; fi
  if [ "${LOC_WT[i]}" = @main ]; then k="$k (main の worktree)"; else k="$k (追加の worktree ${LOC_WT[i]})"; fi
  printf '%s\n' "$k"
}

# sc_default_branch_in <ディレクトリ>: 既定のブランチ名 satchel-<持ち主>-<リポジトリ名>
# (1 つのバックアップ先に複数のリポジトリをまとめるので、origin の URL からリポジトリごとの名前を作る。
#  https://github.com/o/r.git も git@github.com:o/r.git も satchel-o-r になる。origin が無ければフォルダ名)
sc_default_branch_in() {
  local url s repo rest owner name
  url=$(git -C "$1" config --get remote.origin.url 2>/dev/null || true)
  if [ -n "$url" ]; then
    s=${url//\\//}; s=${s%/}; s=${s%.git}; s=${s//:/\/}
    repo=${s##*/}; rest=${s%/*}; owner=${rest##*/}
    if [ -n "$owner" ] && [ "$rest" != "$s" ]; then name=$owner-$repo; else name=$repo; fi
  else
    name=$(basename "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || (cd "$1" && pwd))")
  fi
  name=$(printf '%s' "$name" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9._-' '-')
  printf 'satchel-%s\n' "${name:-repo}"
}

# PC 名の既定: 環境変数 HOSTNAME、無ければ hostname
sc_default_host() { printf '%s\n' "${HOSTNAME:-$(hostname 2>/dev/null || echo unknown)}"; }

# パスをファイル名 1 つに収める (lib.sh の enc と同じ)
sc_enc() {
  printf '%s' "$1" | sed -e 's/%/%25/g' -e 's|/|%2F|g' -e 's/\\/%5C/g' -e 's/:/%3A/g' -e 's/\*/%2A/g' \
    -e 's/?/%3F/g' -e 's/"/%22/g' -e 's/</%3C/g' -e 's/>/%3E/g' -e 's/|/%7C/g'
}
sc_dec() {
  printf '%s' "$1" | sed -e 's|%2F|/|g' -e 's/%5C/\\/g' -e 's/%3A/:/g' -e 's/%2A/*/g' -e 's/%3F/?/g' \
    -e 's/%22/"/g' -e 's/%3C/</g' -e 's/%3E/>/g' -e 's/%7C/|/g' -e 's/%25/%/g'
}
