#!/usr/bin/env bash
# PC 名 (satchel.host) の登録簿。lib.sh と install.sh から source して使う。
#   同じ PC 名を複数の端末で使うと、それぞれの clone の記録が混ざって見分けにくくなるので禁じる。
#   バックアップ先リポジトリの satchel-hosts ブランチ (孤児ブランチ) に、PC 名ごとのファイル
#   <PC名>.gitconfig を置き、その PC 名を使っている端末の ID (host.id) を記録する。
#   端末の ID は OS の機械 ID (Linux の /etc/machine-id、macOS の IOPlatformUUID、Windows の MachineGuid)
#   をハッシュにしたもの。取れない環境では ~/.git-scripts/satchel/device-id に作った乱数を使う。
#   元の機械 ID はバックアップ先に出さない。~/.gitconfig を別の端末にコピーしても同じ ID にはならない。

SC_REG_BRANCH=satchel-hosts
SC_REG_REF=refs/satchel/hosts-registry

reg_enc() {
  printf '%s' "$1" | sed -e 's/%/%25/g' -e 's|/|%2F|g' -e 's/\\/%5C/g' -e 's/:/%3A/g' -e 's/\*/%2A/g' \
    -e 's/?/%3F/g' -e 's/"/%22/g' -e 's/</%3C/g' -e 's/>/%3E/g' -e 's/|/%7C/g'
}

reg_dec() {
  printf '%s' "$1" | sed -e 's|%2F|/|g' -e 's/%5C/\\/g' -e 's/%3A/:/g' -e 's/%2A/*/g' -e 's/%3F/?/g' \
    -e 's/%22/"/g' -e 's/%3C/</g' -e 's/%3E/>/g' -e 's/%7C/|/g' -e 's/%25/%/g'
}

# reg_names_of <端末の ID>: その端末が登録している PC 名を並べる (リネーム前の古い名前も含む)
reg_names_of() {
  local f tmp
  git rev-parse -q --verify "$SC_REG_REF" >/dev/null || return 0
  tmp=$(mktemp)
  git ls-tree --name-only "$SC_REG_REF" | while IFS= read -r f; do
    case "$f" in *.gitconfig) ;; *) continue ;; esac
    git cat-file blob "$SC_REG_REF:$f" >"$tmp" 2>/dev/null || continue
    if [ "$(git config -f "$tmp" --get host.id || true)" = "$1" ]; then reg_dec "${f%.gitconfig}"; printf '\n'; fi
  done
  rm -f "$tmp"
  return 0
}

# この端末の ID (テストでは SATCHEL_DEVICE_ID で差し替えられる)
sc_device_id() {
  [ -z "${SATCHEL_DEVICE_ID:-}" ] || { printf '%s\n' "$SATCHEL_DEVICE_ID"; return; }
  local raw="" f
  for f in /etc/machine-id /var/lib/dbus/machine-id; do
    [ -s "$f" ] && { raw=$(cat "$f"); break; }
  done
  if [ -z "$raw" ] && command -v ioreg >/dev/null 2>&1; then
    raw=$(ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformUUID/ { print $4; exit }')
  fi
  if [ -z "$raw" ] && command -v reg >/dev/null 2>&1; then
    raw=$(MSYS_NO_PATHCONV=1 reg query 'HKLM\SOFTWARE\Microsoft\Cryptography' /v MachineGuid 2>/dev/null |
      awk '/MachineGuid/ { print $NF; exit }' | tr -d '\r')
  fi
  if [ -z "$raw" ]; then
    f=$HOME/.git-scripts/satchel/device-id
    if [ ! -s "$f" ]; then
      mkdir -p "$(dirname "$f")"
      printf '%s %s %s\n' "$(date +%s)" "$RANDOM$RANDOM$RANDOM" "$$" | git hash-object --stdin >"$f"
    fi
    raw=$(cat "$f")
  fi
  printf 'satchel-device %s\n' "$raw" | git hash-object --stdin
}

# reg_fetch <リモート>: 0 = 取得した, 1 = 登録簿がまだ無い, 2 = つながらない
reg_fetch() {
  local out
  out=$(git ls-remote --heads "$1" "refs/heads/$SC_REG_BRANCH" 2>/dev/null) || return 2
  [ -n "$out" ] || { git update-ref -d "$SC_REG_REF" 2>/dev/null || true; return 1; }
  git fetch -q --no-tags --no-recurse-submodules "$1" "+refs/heads/$SC_REG_BRANCH:$SC_REG_REF" 2>/dev/null || return 2
}

# reg_owner <PC名>: その PC 名を登録している端末の ID (無ければ空)
reg_owner() {
  local tmp
  git rev-parse -q --verify "$SC_REG_REF" >/dev/null || return 0
  tmp=$(mktemp)
  if git cat-file blob "$SC_REG_REF:$(reg_enc "$1").gitconfig" >"$tmp" 2>/dev/null; then
    git config -f "$tmp" --get host.id || true
  fi
  rm -f "$tmp"
}

# reg_free_name <PC名> <自分の ID>: その名前か、空いている <PC名>-2, -3, ... を返す
reg_free_name() {
  local base=$1 me=$2 name=$1 n=1 owner
  while owner=$(reg_owner "$name") && [ -n "$owner" ] && [ "$owner" != "$me" ]; do
    n=$((n + 1)); name=$base-$n
  done
  printf '%s\n' "$name"
}

# reg_register <リモート> <PC名> <自分の ID>: 登録簿に PC 名を登録して push する。
# 0 = 登録した (すでに自分のもの), 3 = 別の端末のもの, 2 = つながらない・push できない
reg_register() {
  local remote=$1 host=$2 me=$3 try rc owner tmp blob base tree parent commit
  for try in 1 2 3; do
    rc=0; reg_fetch "$remote" || rc=$?
    [ "$rc" != 2 ] || return 2
    owner=$(reg_owner "$host")
    [ "$owner" != "$me" ] || return 0
    [ -z "$owner" ] || return 3
    tmp=$(mktemp)
    git config -f "$tmp" host.id "$me"
    git config -f "$tmp" host.registered "$(date '+%Y-%m-%d %H:%M:%S')"
    blob=$(git hash-object -w "$tmp"); rm -f "$tmp"
    parent=$(git rev-parse -q --verify "$SC_REG_REF" || true)
    base=$( [ -n "$parent" ] && git ls-tree "$parent" || true )
    tree=$({ printf '%s\n' "$base" | grep -v "	$(reg_enc "$host").gitconfig\$" | grep -v '^$' || true
             printf '100644 blob %s\t%s.gitconfig\n' "$blob" "$(reg_enc "$host")"; } | git mktree)
    commit=$(printf 'hosts: register %s\n' "$host" |
      GIT_AUTHOR_NAME=satchel GIT_AUTHOR_EMAIL=satchel@localhost GIT_COMMITTER_NAME=satchel GIT_COMMITTER_EMAIL=satchel@localhost \
      git commit-tree "$tree" ${parent:+-p "$parent"})
    if git push -q "$remote" "$commit:refs/heads/$SC_REG_BRANCH" 2>/dev/null; then
      git update-ref "$SC_REG_REF" "$commit"
      return 0
    fi
    # 他の端末が同時に登録した: 取り直してもう一度
  done
  return 2
}
