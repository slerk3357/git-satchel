#!/usr/bin/env bash
# PC 名 (satchel.host) の登録簿。lib.sh と install.sh から source して使う。
#   同じ PC 名を複数の端末で使うと、それぞれの clone の記録が混ざって見分けにくくなるので禁じる。
#   バックアップ先リポジトリの satchel-hosts ブランチ (孤児ブランチ) に 1 つのファイル hosts.gitconfig を置き、
#   PC 名ごとに、それを使っている端末の ID と登録日時を記録する:
#     [host "<PC名>"]
#       id = <端末の ID>
#       registered = <登録日時>
#   端末の ID は OS の機械 ID (Linux の /etc/machine-id、macOS の IOPlatformUUID、Windows の MachineGuid)
#   をハッシュにしたもの。取れない環境では ~/.git-scripts/satchel/device-id に作った乱数を使う。
#   元の機械 ID はバックアップ先に出さない。~/.gitconfig を別の端末にコピーしても同じ ID にはならない。

SC_REG_BRANCH=satchel-hosts
SC_REG_REF=refs/satchel/hosts-registry

SC_REG_FILE=hosts.gitconfig

# reg_read <出力先>: 登録簿 (hosts.gitconfig) を書き出す (無ければ空のファイル)
reg_read() {
  git cat-file blob "$SC_REG_REF:$SC_REG_FILE" >"$1" 2>/dev/null || : >"$1"
}

# reg_names_of <端末の ID>: その端末が登録している PC 名を並べる (リネーム前の古い名前も含む)
reg_names_of() {
  local tmp entry key
  git rev-parse -q --verify "$SC_REG_REF" >/dev/null || return 0
  tmp=$(mktemp)
  reg_read "$tmp"
  while IFS= read -r -d '' entry; do
    key=${entry%%$'\n'*}
    [ "${entry#*$'\n'}" = "$1" ] || continue
    key=${key#host.}; printf '%s\n' "${key%.id}"
  done < <(git config -f "$tmp" --null --get-regexp '^host\..*\.id$' 2>/dev/null || true)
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
  reg_read "$tmp"
  git config -f "$tmp" --get "host.$1.id" || true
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
  local remote=$1 host=$2 me=$3 try rc owner tmp blob tree parent commit
  for try in 1 2 3; do
    rc=0; reg_fetch "$remote" || rc=$?
    [ "$rc" != 2 ] || return 2
    owner=$(reg_owner "$host")
    [ "$owner" != "$me" ] || return 0
    [ -z "$owner" ] || return 3
    tmp=$(mktemp)
    reg_read "$tmp"
    git config -f "$tmp" "host.$host.id" "$me"
    git config -f "$tmp" "host.$host.registered" "$(date '+%Y-%m-%d %H:%M:%S')"
    blob=$(git hash-object -w "$tmp"); rm -f "$tmp"
    parent=$(git rev-parse -q --verify "$SC_REG_REF" || true)
    tree=$(printf '100644 blob %s\t%s\n' "$blob" "$SC_REG_FILE" | git mktree)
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

# reg_list: 登録簿の中身を「PC名<TAB>端末の ID<TAB>登録日時」で並べる
reg_list() {
  local tmp entry key name
  git rev-parse -q --verify "$SC_REG_REF" >/dev/null || return 0
  tmp=$(mktemp)
  reg_read "$tmp"
  while IFS= read -r -d '' entry; do
    key=${entry%%$'\n'*}; name=${key#host.}; name=${name%.id}
    printf '%s\t%s\t%s\n' "$name" "${entry#*$'\n'}" "$(git config -f "$tmp" --get "host.$name.registered" || true)"
  done < <(git config -f "$tmp" --null --get-regexp '^host\..*\.id$' 2>/dev/null || true)
  rm -f "$tmp"
  return 0
}

# reg_release <リモート> <PC名> <自分の ID>: この端末の PC 名を登録簿から外して push する。
# 0 = 外した, 3 = この端末のものではない (または登録されていない), 2 = つながらない・push できない
reg_release() {
  local remote=$1 host=$2 me=$3 try rc tmp blob tree parent commit
  for try in 1 2 3; do
    rc=0; reg_fetch "$remote" || rc=$?
    [ "$rc" != 2 ] || return 2
    [ "$(reg_owner "$host")" = "$me" ] || return 3
    tmp=$(mktemp)
    reg_read "$tmp"
    git config -f "$tmp" --remove-section "host.$host"
    blob=$(git hash-object -w "$tmp"); rm -f "$tmp"
    parent=$(git rev-parse -q --verify "$SC_REG_REF")
    tree=$(printf '100644 blob %s\t%s\n' "$blob" "$SC_REG_FILE" | git mktree)
    commit=$(printf 'hosts: release %s\n' "$host" |
      GIT_AUTHOR_NAME=satchel GIT_AUTHOR_EMAIL=satchel@localhost GIT_COMMITTER_NAME=satchel GIT_COMMITTER_EMAIL=satchel@localhost \
      git commit-tree "$tree" -p "$parent")
    if git push -q "$remote" "$commit:refs/heads/$SC_REG_BRANCH" 2>/dev/null; then
      git update-ref "$SC_REG_REF" "$commit"
      return 0
    fi
  done
  return 2
}

# sc_url_public <URL>: 誰でも (認証なしで) 読めるリポジトリなら 0。読めない・つながらない・確かめられない URL は 1
#   https / ssh の URL を、認証情報を一切使わずに https で ls-remote してみる。手元のパスなどは調べない
#   (テスト用: SATCHEL_PUBLIC_PROBE にコマンドがあれば、それに URL を渡して決める)
sc_url_public() {
  local url=$1 u host path
  if [ -n "${SATCHEL_PUBLIC_PROBE:-}" ]; then "$SATCHEL_PUBLIC_PROBE" "$url"; return; fi
  case "$url" in
    https://* | http://*) u=$url ;;
    ssh://*) u=${url#ssh://}; u=${u#*@}; host=${u%%/*}; host=${host%%:*}; path=${u#*/}; u=https://$host/$path ;;
    *@*:*) u=${url#*@}; host=${u%%:*}; path=${u#*:}; u=https://$host/$path ;;
    *) return 1 ;;
  esac
  # URL に書かれたユーザー名・トークンは使わない
  case "$u" in https://*@* | http://*@*) u="${u%%://*}://${u#*@}" ;; esac
  GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=true SSH_ASKPASS=true GCM_INTERACTIVE=never \
    git -c credential.helper= -c core.askPass=true -c http.lowSpeedLimit=1 -c http.lowSpeedTime=15 \
    ls-remote --heads "$u" >/dev/null 2>&1
}
sc_public_message() { # <URL>
  printf '%s は誰でも読めるリポジトリなので、バックアップ先にしません。\n' "$1"
  printf '  バックアップ先には stash や未プッシュのコミットが入ります。自分だけが読める (非公開の) リポジトリを指定してください。\n'
  printf '  公開してよい場合だけ --allow-public を付けてください\n'
}
