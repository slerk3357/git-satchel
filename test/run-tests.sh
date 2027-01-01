#!/usr/bin/env bash
# satchel の動作テスト。一時ディレクトリに「本リポジトリ」「submodule 用リポジトリ」「バックアップ用の個人リポジトリ」
# 「環境 A / B / C」を作って確かめる (実際のリポジトリやネットワークには触れない)。
# 使い方: bash test/run-tests.sh
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TOOL=$REPO/git-scripts/satchel
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export HOME=$WORK/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
git config --global user.name tester
git config --global user.email tester@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false
git config --global protocol.file.allow always

pass=0
ok()   { pass=$((pass + 1)); printf '  ok  %s\n' "$*"; }
fail() { printf '  NG  %s\n' "$*" >&2; exit 1; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else fail "$d"; fi; }
stashes() { git -C "$1" stash list --format=%s; }
state() { # 作業ツリーとインデックスの状態 (ファイル内容込み, submodule の中は除く)
  (cd "$1" && git status --porcelain=v1 -uall --ignore-submodules=all && git diff --ignore-submodules=all &&
    git diff --cached --ignore-submodules=all &&
    find . \( -path ./.git -o -path ./lib \) -prune -o -type f -print | sort | while read -r f; do printf '%s ' "$f"; cksum <"$f"; done)
}
mstree() { git -C "$WORK/backup.git" ls-tree -r --name-only "${2:-satchel-main}" | grep -c -- "$1" || true; }
# Windows の git.exe は /dev/fd/... (プロセス置換) を開けないので、いったんファイルに書き出す
# 登録簿 (satchel-hosts の hosts.gitconfig) で、PC 名を登録している端末の ID
regid() { git -C "$WORK/backup.git" show satchel-hosts:hosts.gitconfig >"$WORK/reg.tmp" 2>/dev/null || : >"$WORK/reg.tmp"; git config -f "$WORK/reg.tmp" --get "host.$1.id" || true; }
cfgget() { git -C "$WORK/backup.git" show "satchel-main:hosts/${1%%/*}/clones/${1#*/}/snapshot.gitconfig" >"$WORK/cfgget.tmp" && git config -f "$WORK/cfgget.tmp" "$2"; }

# ---- 用意: submodule の入れ子 (本リポジトリ ← lib ← deep) ---------------------------
for r in deep lib origin backup; do git init -q --bare "$WORK/$r.git"; done

echo "== 0. install.sh: 取り出し元の origin をバックアップ先にし、git satchel を登録する"
git config --global alias.sync '!echo my-own-sync'
mkdir "$WORK/toolsrc"
cp -R "$REPO/install.sh" "$REPO/git-scripts" "$WORK/toolsrc/"
git -C "$WORK/toolsrc" init -q
git -C "$WORK/toolsrc" remote add origin "$WORK/backup.git"
bash "$WORK/toolsrc/install.sh" >"$WORK/install.log"
# Windows では git が /tmp/... を C:/... に直して保存するので、git が保存した値どうしで比べる
BK_URL=$(git -C "$WORK/toolsrc" config remote.origin.url)
check "取り出し元の origin がバックアップ先 backup になる" [ "$(git config --global satchel.remote-names.backup.url)" = "$BK_URL" ]
check "git satchel remote -v に backup が既定として出る" bash -c 'git satchel remote -v | grep -q "^backup	.*(既定)"'
check "git satchel が使える" bash -c 'git satchel help | grep -q "git satchel"'
check "知らないサブコマンドはエラーになる" bash -c '! git satchel nope 2>/dev/null'
check "sync はなくした (pull を使う)" bash -c '! git satchel sync 2>/dev/null'
check "短縮形 git backup が登録される" [ "$(git config --global alias.backup)" = '!git satchel backup' ]
check "自分で決めた git sync は上書きしない" [ "$(git config --global alias.sync)" = '!echo my-own-sync' ]
check "install 時に satchel.host を固定する" [ -n "$(git config --global satchel.host)" ]
check "install はバックアップ先に何も push しない" [ -z "$(git -C "$WORK/backup.git" for-each-ref)" ]
check "install は設定した内容を表示する" bash -c 'grep -q "設定した内容" "$1" && grep -q "satchel.remote-names.backup.url" "$1" && grep -q "satchel.host" "$1"' _ "$WORK/install.log"
git config --global satchel.host fixed-name
bash "$WORK/toolsrc/install.sh" >/dev/null
check "install し直しても satchel.host は変えない" [ "$(git config --global satchel.host)" = fixed-name ]
git config --global --unset alias.sync
mkdir -p "$WORK/fakebin" && printf '#!/bin/sh\necho other-sync\n' >"$WORK/fakebin/git-sync" && chmod +x "$WORK/fakebin/git-sync"
PATH="$WORK/fakebin:$PATH" bash "$WORK/toolsrc/install.sh" >"$WORK/install.log"
check "git-sync というコマンドがあれば短縮形を登録しない" bash -c '! git config --global --get alias.sync'
# 誰でも読めるリポジトリをバックアップ先にしない (テストでは $WORK/public.git だけを「公開」とみなす)
git init -q --bare "$WORK/public.git"
printf '#!/bin/sh\ncase "$1" in *public.git) exit 0 ;; esac\nexit 1\n' >"$WORK/probe" && chmod +x "$WORK/probe"
export SATCHEL_PUBLIC_PROBE=$WORK/probe
mkdir "$WORK/toolpub" && cp -R "$REPO/install.sh" "$REPO/git-scripts" "$WORK/toolpub/"
git -C "$WORK/toolpub" init -q && git -C "$WORK/toolpub" remote add origin "$WORK/public.git"
if bash "$WORK/toolpub/install.sh" >"$WORK/install.log" 2>&1; then fail "公開リポジトリの origin から入れられてしまった"; else ok "公開リポジトリの origin はバックアップ先にせず、install を止める"; fi
check "止めた理由を表示する" grep -q '誰でも読めるリポジトリなので、バックアップ先にしません' "$WORK/install.log"
check "止めたときは設定を何も変えない" [ "$(git config --global satchel.remote-names.backup.url)" = "$BK_URL" ]
mkdir -p "$WORK/private.git" && git init -q --bare "$WORK/private.git"
bash "$WORK/toolpub/install.sh" "$WORK/private.git" >"$WORK/install.log" 2>&1 || { cat "$WORK/install.log" >&2; fail "URL を指定して入れられない"; }
git config -f "$WORK/expect.cfg" x.url "$WORK/private.git"   # Windows でも git が保存する形で比べる
check "install.sh <URL> でそのリポジトリをバックアップ先にする" [ "$(git config --global satchel.remote-names.backup.url)" = "$(git config -f "$WORK/expect.cfg" x.url)" ]
check "公開リポジトリを URL に指定しても止める" bash -c '! bash "$1/toolpub/install.sh" "$1/public.git" >/dev/null 2>&1' _ "$WORK"
check "--allow-public を付ければ公開リポジトリでも入れられる" bash -c 'bash "$1/toolpub/install.sh" --allow-public >/dev/null 2>&1' _ "$WORK"
check "git satchel remote add も公開リポジトリを断る" bash -c '! git satchel remote add pub "$1/public.git" 2>/dev/null' _ "$WORK"
check "git satchel remote set-url も公開リポジトリを断る" bash -c '! git satchel remote set-url backup "$1/public.git" 2>/dev/null' _ "$WORK"
bash "$WORK/toolsrc/install.sh" >/dev/null 2>&1
check "取り出し元から入れ直すと元のバックアップ先に戻る" [ "$(git config --global satchel.remote-names.backup.url)" = "$BK_URL" ]
git config --global --unset satchel.host   # 以降のテストは HOSTNAME で PC を分ける
git clone -q "$WORK/deep.git" "$WORK/seed-deep" 2>/dev/null
(cd "$WORK/seed-deep" && echo d >d.txt && git add . && git commit -qm deep && git push -q origin main)
git clone -q "$WORK/lib.git" "$WORK/seed-lib" 2>/dev/null
(cd "$WORK/seed-lib" && echo l >l.txt && git submodule -q add "$WORK/deep.git" deep && git add . && git commit -qm lib && git push -q origin main)
git clone -q "$WORK/origin.git" "$WORK/seed" 2>/dev/null
(cd "$WORK/seed" && echo base >a.txt && echo keep >b.txt && git submodule -q add "$WORK/lib.git" lib &&
  git submodule -q update --init --recursive && git add . && git commit -qm init && git push -q origin main)

setup_machine() { # $1 = 名前 (ディレクトリ)
  git clone -q --recurse-submodules "$WORK/origin.git" "$WORK/$1" 2>/dev/null
  git -C "$WORK/$1" config satchel.branch satchel-main
}

echo "== 1. 環境 A: stash・未プッシュ・未 publish・worktree ごとの変更・submodule を保存"
setup_machine A
cd "$WORK/A"
echo old-stash >>b.txt && git stash push -qm "A の古いスタッシュ"
echo local >c.txt && git add c.txt && git commit -qm "main の未プッシュ"
git switch -q -c feature && echo f >f.txt && git add f.txt && git commit -qm "未 publish" && git switch -q main
echo staged >>a.txt && git add a.txt
echo unstaged >>a.txt
echo "new file" >untracked.txt
mkdir -p dir && echo deep >"dir/space name.txt"
echo ignored >ignored.log && echo '*.log' >.git/info/exclude
git worktree add -q "$WORK/A wt2" -b topic
echo wt2-change >>"$WORK/A wt2/b.txt"
(cd lib && git switch -q -c lib-work && echo l2 >>l.txt && git commit -qam "lib の未プッシュ" &&
  echo s >>l.txt && git stash push -qm "lib のスタッシュ" && echo lib-change >>l.txt)
echo deep-change >>lib/deep/d.txt
before_main=$(state .); before_wt2=$(state "$WORK/A wt2")
before_sub=$(git -C lib status --porcelain; git -C lib diff; git -C lib/deep diff)
HOSTNAME=machineA git satchel init >/dev/null
HOSTNAME=machineA git satchel backup >/dev/null
check "main の作業ツリーとインデックスはそのまま" [ "$before_main" = "$(state .)" ]
check "2 つ目の worktree もそのまま" [ "$before_wt2" = "$(state "$WORK/A wt2")" ]
check "submodule lib・deep もそのまま" [ "$before_sub" = "$(git -C lib status --porcelain; git -C lib diff; git -C lib/deep diff)" ]
check "スタッシュ一覧は増えない (1 件のまま)" [ "$(git stash list | wc -l)" -eq 1 ]
check "本リポジトリ (origin) には何も push していない" [ "$(git -C "$WORK/origin.git" for-each-ref | wc -l)" -eq 1 ]
check "未プッシュの main を記録 (1 件)" [ "$(cfgget machineA/A branch.main.unpushed)" = 1 ]
check "未 publish の feature を記録" [ "$(cfgget machineA/A branch.feature.published)" = false ]
check "main worktree の変更を記録" cfgget machineA/A worktree.@main.changes
check "2 つ目の worktree の変更を記録" cfgget machineA/A worktree.A-wt2.changes
check "submodule lib を入れ子で保存" [ "$(mstree 'hosts/machineA/clones/A/worktrees/@main/submodules/lib/snapshot.gitconfig')" -eq 1 ]
check "lib の中の deep も入れ子で保存" [ "$(mstree 'submodules/lib/worktrees/@main/submodules/deep/snapshot.gitconfig')" -eq 1 ]

echo "== 2. 変化が無ければコミットは増えない"
n=$(git -C "$WORK/backup.git" rev-list --count satchel-main)
HOSTNAME=machineA git backup >/dev/null
check "2 回目の backup (短縮形の git backup) で satchel-main のコミット数は同じ" [ "$(git -C "$WORK/backup.git" rev-list --count satchel-main)" -eq "$n" ]
echo more >>untracked.txt
HOSTNAME=machineA git satchel backup >/dev/null
check "変更すればコミットが 1 つ増える" [ "$(git -C "$WORK/backup.git" rev-list --count satchel-main)" -eq "$((n + 1))" ]

echo "== 3. スタッシュチェーンの形式 (git stash export / import と同じ)"
tip=$(git rev-parse refs/satchel/export-stashes)
empty=$(git mktree </dev/null)
c=$tip; k=0
while p=$(git rev-parse -q --verify "$c^1" 2>/dev/null); do
  [ "$(git rev-parse "$c^{tree}")" = "$empty" ] || fail "チェーンのツリーが空でない"
  [ "$(git cat-file commit "$c" | grep -c '^parent ')" -eq 2 ] || fail "親が 2 つでない"
  git cat-file commit "$c" | sed '1,/^$/d' | head -n 1 | grep -q '^git stash: ' || fail "接頭辞が無い"
  body=$(git rev-parse "$c^2")
  [ "$(git cat-file commit "$c" | grep '^author ')" = "$(git cat-file commit "$body" | grep '^author ')" ] || fail "作者情報が本体と違う"
  c=$p; k=$((k + 1))
done
check "チェーンは 1 段 (スタッシュ 1 件)" [ "$k" -eq 1 ]
check "ルートは git stash export と同じ固定の作者・日時" bash -c "git cat-file commit $c | grep -qx 'author git stash <git@stash> 1000684800 +0000'"

echo "== 4. 環境 B: A の状態を取り込んで作業を再開できる"
setup_machine B
cd "$WORK/B"
HOSTNAME=machineB git satchel init >/dev/null
check "B にスタッシュが届く" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]
HOSTNAME=machineB git satchel fetch >/dev/null
check "git satchel branch -r に backup/machineA/A が出る" bash -c "git satchel branch -r | grep -qx '  backup/machineA/A'"
check "merge する前は branch --no-merged に出る" bash -c "git satchel branch -r --no-merged | grep -qx '  backup/machineA/A'"
check "merge <バックアップ先>/<PC名> はつながずに fetch 済みのものから取り込む" bash -c 'HOSTNAME=machineB git satchel merge backup/machineA >"$1" 2>&1' _ "$WORK/restore.log"
check "取り込んだブランチは refs/ を省いた名前でそのままマージできる" bash -c 'git merge-base --is-ancestor main satchel/imported/backup/branches/machineA/A/main && git switch -q -c from-a satchel/imported/backup/branches/machineA/A/feature && git switch -q main && git branch -q -D from-a'
check "branch --merged に取り込んだ PC の clone が出る" bash -c 'git satchel branch -r --merged | grep -qx "  backup/machineA/A"'
check "branch -v でそのバックアップの最後のコミットも出る" bash -c 'git satchel branch -r -v --list "backup/machineA/*" | grep -q "^  backup/machineA/A [0-9a-f]\{7,\} "'
check "branch -a では追跡ブランチの分に remotes/ が付く" bash -c 'git satchel branch -a | grep -qx "  remotes/backup/machineA/A"'
check "branch -d は使えない (prune を案内)" bash -c 'git satchel branch -d x 2>&1 | grep -q "git satchel prune"'
check "git branch には何も増えない (取り込んだものは refs/satchel/imported の下)" [ "$(git branch -a --format='%(refname)' | grep -c satchel || true)" -eq 0 ]
check "git worktree list にも増えない" [ "$(git worktree list | wc -l | tr -d ' ')" -eq 1 ]
check "git remote にも増えない" [ "$(git remote)" = origin ]
check "未プッシュの main が届く" [ "$(git rev-parse refs/satchel/imported/backup/branches/machineA/A/main)" = "$(git -C "$WORK/A" rev-parse main)" ]
check "未 publish の feature が届く" [ "$(git rev-parse refs/satchel/imported/backup/branches/machineA/A/feature)" = "$(git -C "$WORK/A" rev-parse feature)" ]
check "2 つ目の worktree の topic ブランチも届く" git rev-parse -q --verify refs/satchel/imported/backup/branches/machineA/A/topic
w=refs/satchel/imported/backup/worktrees/machineA/A/@main
git checkout -q "$w^1" && git stash apply -q --index "$w"
check "main worktree の変更を再現できる (ignore 対象以外)" [ "$(state "$WORK/B")" = "$(cd "$WORK/A" && mv ignored.log "$WORK/ig" && state . ; mv "$WORK/ig" ignored.log)" ]
git reset -q --hard && git clean -qfd && git switch -q main
check "submodule lib に lib-work ブランチが届く" [ "$(git -C lib rev-parse refs/satchel/imported/backup/branches/machineA/A/lib-work)" = "$(git -C "$WORK/A/lib" rev-parse lib-work)" ]
check "submodule lib のスタッシュが届く" bash -c "git -C lib stash list --format=%s | grep -q 'lib のスタッシュ'"
check "submodule lib の未コミットの変更が届く" git -C lib rev-parse -q --verify refs/satchel/imported/backup/worktrees/machineA/A/@main
d=refs/satchel/imported/backup/worktrees/machineA/A/@main
git -C lib/deep checkout -q "$d^1" && git -C lib/deep stash apply -q --index "$d"
check "deep の変更を戻すと A と同じ内容" diff -q lib/deep/d.txt "$WORK/A/lib/deep/d.txt"
git -C lib/deep checkout -q -- .

echo "== 5. 両環境でスタッシュを追加・削除してから同期すると統合される"
echo b-work >>b.txt && git stash push -qm "B の作業" -- b.txt
git stash drop -q 'stash@{1}'
HOSTNAME=machineB git satchel backup >/dev/null
cd "$WORK/A"
git stash push -qm "A の新しい作業" -- untracked.txt 2>/dev/null || { echo a-work >>b.txt && git stash push -qm "A の新しい作業" -- b.txt; }
HOSTNAME=machineA git satchel backup >/dev/null
names=$(git stash list --format=%s | sed 's/^On [^:]*: //' | sort | paste -sd'|' -)
check "A: drop が反映され、両方の追加が残る ($names)" [ "$names" = "$(printf '%s\n' 'A の新しい作業' 'B の作業' | sort | paste -sd'|' -)" ]
cd "$WORK/B"
HOSTNAME=machineB git satchel pull >/dev/null
[ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ] || { echo "--- B:"; git -C "$WORK/B" stash list --format='%H %ct %s'; echo "--- A:"; git -C "$WORK/A" stash list --format='%H %ct %s'; } >&2
check "B も同じ一覧になる" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]
check "置き換え前の一覧を保険の ref に残している" git rev-parse -q --verify refs/satchel/previous-stashes
check "B の状態は hosts/machineB に別に保存される" [ "$(mstree 'hosts/machineB/clones/B/snapshot.gitconfig')" -eq 1 ]
echo b-race >>b.txt && git stash push -qm "B の競合用" -- b.txt
HOSTNAME=machineB git satchel backup --no-push >/dev/null
(cd "$WORK/A" && echo race >race.txt && HOSTNAME=machineA git satchel backup >/dev/null)
a_tip=$(git -C "$WORK/backup.git" rev-parse satchel-main)
b_tip=$(git -C .git/satchel/repo rev-parse satchel-main)
HOSTNAME=machineB bash -c 'source "$1/lib.sh"; do_push' _ "$TOOL" >"$WORK/out" 2>&1 || { cat "$WORK/out" >&2; fail "先に更新されたバックアップ先に push し直せない"; }
check "push が断られたら取り込み直して push し直す" grep -q '取り込み直してからプッシュし直します' "$WORK/out"
check "A の更新も B の更新もバックアップ先に入る" bash -c 'git -C "$1" merge-base --is-ancestor "$2" satchel-main && git -C "$1" merge-base --is-ancestor "$3" satchel-main' _ "$WORK/backup.git" "$a_tip" "$b_tip"
check "取り込み直した B のスタッシュ一覧も A と同じ" bash -c 'cd "$1" && HOSTNAME=machineA git satchel pull >/dev/null 2>&1; [ "$(git -C "$1" stash list --format=%s)" = "$(git -C "$2" stash list --format=%s)" ]' _ "$WORK/A" "$WORK/B"
git stash drop -q 'stash@{0}'
HOSTNAME=machineB git satchel backup >/dev/null 2>&1
(cd "$WORK/A" && rm -f race.txt && HOSTNAME=machineA git satchel backup >/dev/null 2>&1)

echo "== 6. 未プッシュのコミットの上で作ったスタッシュ"
check "A のスタッシュ (未プッシュの main の上) が B で取り出せる" git -C "$WORK/B" stash show -p 'stash@{0}'
cd "$WORK/A"
git config satchel.baseExclude all
git switch -q -c only-local && git commit -q --allow-empty -m "only-local" && echo x >>b.txt && git stash push -qm "all モード" -- b.txt
HOSTNAME=machineA git satchel backup --no-snapshot >/dev/null
cd "$WORK/B"
if HOSTNAME=machineB git satchel pull >/dev/null 2>"$WORK/err"; then fail "baseExclude=all で前提が無いのに成功した"; fi
check "baseExclude=all だと B で分かりやすく止まる" grep -q 'bundle を取り込めません' "$WORK/err"
check "止まった B の satchel-main 作業ツリーは汚れていない" bash -c '[ -z "$(git -C .git/satchel/repo status --porcelain)" ]'
git -C "$WORK/A" config --unset satchel.baseExclude
(cd "$WORK/A" && HOSTNAME=machineA git satchel backup >/dev/null)
HOSTNAME=machineB git satchel pull >/dev/null
[ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ] || { echo "--- B:"; stashes "$WORK/B"; echo "--- A:"; stashes "$WORK/A"; } >&2
check "既定 (remotes) に戻すと届く" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]

echo "== 7. 空白を含むパス・サブディレクトリ・detached HEAD・接続できないリモート"
setup_machine "C dir"
cd "$WORK/C dir"
mkdir -p sub && cd sub
HOSTNAME=machineC git satchel init >/dev/null
check "空白入りのパスでも初期化でき、スタッシュが届く" [ "$(stashes "$WORK/C dir")" = "$(stashes "$WORK/A")" ]
git checkout -q --detach
echo detached >>../a.txt
HOSTNAME=machineC git satchel backup >/dev/null
check "detached HEAD・サブディレクトリからでも保存できる" [ "$(cfgget "machineC/C dir" worktree.@main.branch)" = detached ]
check "その変更も記録される" cfgget "machineC/C dir" worktree.@main.changes
check "保存後も変更は作業ツリーに残っている" grep -qx detached ../a.txt
n=$(git stash list | wc -l)
git config satchel.remote "$WORK/存在しない.git"
if HOSTNAME=machineC git satchel backup >/dev/null 2>"$WORK/err"; then fail "接続できないのに push が成功した"; fi
check "リモートに届かないときは失敗として終わる (終了コード)" grep -q 'エラー' "$WORK/err"
check "それでもローカルのスタッシュは失われない" [ "$(git stash list | wc -l)" -eq "$n" ]

echo "== 8. 1 つの個人用リポジトリに複数のリポジトリを相乗りさせる (ブランチ名を satchel-<名前> で分ける)"
git init -q --bare "$WORK/other-origin.git"
git clone -q "$WORK/other-origin.git" "$WORK/D" 2>/dev/null
cd "$WORK/D"
echo x >x.txt && git add x.txt && git commit -qm init && git push -q origin main
git config satchel.remote backup
git config satchel.branch satchel-other
echo wip >>x.txt
HOSTNAME=machineD git satchel init >/dev/null
HOSTNAME=machineD git satchel backup >/dev/null
check "別ブランチ satchel-other に保存される" git -C "$WORK/backup.git" rev-parse -q --verify refs/heads/satchel-other
check "既存の satchel-main には混ざらない" [ "$(mstree machineD)" -eq 0 ]

echo "== 9. 既定のバックアップ先と、本リポジトリへの保存の防止"
before_refs=$(git -C "$WORK/other-origin.git" for-each-ref)
git config satchel.remote origin
if HOSTNAME=machineD git satchel backup >/dev/null 2>"$WORK/err"; then fail "origin をバックアップ先にできてしまった"; fi
check "バックアップ先が origin なら止まる" grep -q '本リポジトリ (origin) と同じ' "$WORK/err"
git satchel remote add same "$WORK/other-origin.git/" >/dev/null
git config satchel.remote same
if HOSTNAME=machineD git satchel backup >/dev/null 2>"$WORK/err"; then fail "origin と同じ URL をバックアップ先にできてしまった"; fi
check "別名でも origin と同じ URL なら止まる" grep -q '本リポジトリ (origin) と同じ' "$WORK/err"
check "本リポジトリには何も push していない" [ "$before_refs" = "$(git -C "$WORK/other-origin.git" for-each-ref)" ]
defaults() { (cd "$1" && bash -c 'source "$1/lib.sh"; printf "%s %s\n" "$SC_REMOTE" "$SC_BRANCH"' _ "$TOOL"); }
git init -q "$WORK/E"
git -C "$WORK/E" remote add origin https://github.com/Slerk3357/Fish-Lang.git
check "設定が無ければ install 時のバックアップ先に、satchel-<持ち主>-<名前> で保存する" \
  [ "$(defaults "$WORK/E")" = "$BK_URL satchel-slerk3357-fish-lang" ]
git -C "$WORK/E" remote set-url origin git@github.com:slerk3357/fish-lang.git
check "ssh の URL でも同じブランチ名になる" [ "$(defaults "$WORK/E")" = "$BK_URL satchel-slerk3357-fish-lang" ]

echo "== 10. 同じ PC にある同じリモートの clone を clones/<フォルダ名>/ に並べる"
head_a=$(cfgget machineA/A snapshot.head)
setup_machine A2
cd "$WORK/A2"
echo second-clone >>a.txt
HOSTNAME=machineA git satchel init >/dev/null
HOSTNAME=machineA git satchel backup >/dev/null
check "2 つ目の clone もエラーにならず clones/A2 に保存される" [ "$(mstree 'hosts/machineA/clones/A2/snapshot.gitconfig')" -eq 1 ]
check "1 つ目の clone の保存は上書きされない" [ "$(cfgget machineA/A snapshot.head)" = "$head_a" ]
check "一覧に machineA/A と machineA/A2 が出る" bash -c 'git satchel fetch >/dev/null 2>&1; out=$(git satchel branch -r); echo "$out" | grep -qx "  backup/machineA/A" && echo "$out" | grep -qx "  backup/machineA/A2"'
setup_machine other/A
cd "$WORK/other/A"
echo same-folder-name >>a.txt
HOSTNAME=machineA git satchel init >/dev/null
HOSTNAME=machineA git satchel backup >/dev/null
check "フォルダ名が重なる clone は A-2 になる" [ "$(mstree 'hosts/machineA/clones/A-2/snapshot.gitconfig')" -eq 1 ]
HOSTNAME=machineA git satchel backup >/dev/null
check "2 回目も同じ A-2 に保存される (A-3 は作らない)" [ "$(mstree 'hosts/machineA/clones/A-3/')" -eq 0 ]
git config satchel.host machineX
HOSTNAME=machineA git satchel backup >/dev/null
check "satchel.host を設定するとその PC 名で保存される" [ "$(mstree 'hosts/machineX/clones/A/snapshot.gitconfig')" -eq 1 ]
check "前の PC 名の下の記録は新しい名前の下へ移る" [ "$(mstree 'hosts/machineA/clones/A-2/')" -eq 0 ]

echo "== 11. チェックアウト外に残った submodule のリポジトリ"
cd "$WORK/A2"
git -C lib switch -q -c lib-left
git -C lib commit -q --allow-empty -m "lib に残す未プッシュ"
echo left >lib/left.txt && git -C lib add left.txt && git -C lib stash push -qm "取り残しの stash"
git switch -q -c nosub
git rm -q -f lib && git commit -qm "submodule を外す"
check "外したあとも .git/modules/lib は残っている" test -d .git/modules/lib
HOSTNAME=machineA git satchel backup >/dev/null
check "チェックアウト外の lib が orphans に保存される" [ "$(mstree 'hosts/machineA/clones/A2/orphans/modules%2Flib/snapshot.gitconfig')" -eq 1 ]
check "そのブランチの未プッシュを記録" [ "$(cfgget 'machineA/A2/orphans/modules%2Flib' branch.lib-left.unpushed)" = 1 ]
check "その stash も記録" cfgget 'machineA/A2/orphans/modules%2Flib' stash.id
check "保存するものが無い deep は保存しない" [ "$(mstree 'orphans/modules%2Flib%2Fmodules%2Fdeep/')" -eq 0 ]
git -C "$WORK/other/A" submodule deinit -q -f lib
(cd "$WORK/other/A" && HOSTNAME=machineA git satchel backup >/dev/null)
cfgget machineX/A snapshot.host >/dev/null
check "初期化されていない submodule は記録しない" bash -c '! git config -f "$1" --get-regexp "submodule|uninitialized" >/dev/null' _ "$WORK/cfgget.tmp"
check "deinit で残った lib も、保存するものが無ければ保存しない" [ "$(mstree 'hosts/machineX/clones/A/orphans/')" -eq 0 ]
cd "$WORK/B"
HOSTNAME=machineB git satchel pull backup/machineA/A2 >/dev/null
check "別の PC の同じ submodule に、残っていたブランチが届く" [ "$(git -C lib rev-parse refs/satchel/imported/backup/branches/machineA/A2/lib-left)" = "$(git --git-dir="$WORK/A2/.git/modules/lib" --work-tree="$WORK/A2/.git/modules/lib" rev-parse lib-left)" ]
check "残っていた stash も届く" bash -c "git -C lib stash list --format=%s | grep -q '取り残しの stash'"
mv "$WORK/A2" "$WORK/A2-moved"
cd "$WORK/A"
HOSTNAME=machineA git satchel prune -n >"$WORK/out" 2>&1
check "prune -n で片付けの対象が分かる (消さない)" bash -c 'grep -q "machineA/A2" "$1" && ! grep -q "machineA/A-2" "$1"' _ "$WORK/out"
check "prune -n では消えない" [ "$(mstree 'hosts/machineA/clones/A2/snapshot.gitconfig')" -eq 1 ]
HOSTNAME=machineA git satchel backup >"$WORK/out" 2>&1
check "backup で、この PC から消えた clone の記録を片付ける" [ "$(mstree 'hosts/machineA/clones/A2/')" -eq 0 ]
check "片付けたことを表示する" grep -q 'A2 の記録を片付けました' "$WORK/out"
check "残っている clone の記録はそのまま" [ "$(mstree 'hosts/machineX/clones/A/snapshot.gitconfig')" -eq 1 ]
check "片付けた記録も履歴からは取り出せる" bash -c 'git -C "$1" log --format=%H satchel-main -- "hosts/machineA/clones/A2/snapshot.gitconfig" | grep -q .' _ "$WORK/backup.git"

echo "== 12. 複数のバックアップ先を名前で管理する (git satchel remote / init -r)"
git init -q --bare "$WORK/work.git"
git satchel remote add work "$WORK/work.git" >/dev/null
check "remote add で追加され一覧に出る" bash -c 'git satchel remote | grep -qx work'
check "同じ名前は追加できない" bash -c '! git satchel remote add work x 2>/dev/null'
check "おかしな名前は追加できない" bash -c '! git satchel remote add "a b" x 2>/dev/null'
setup_machine F
cd "$WORK/F"
git config --unset satchel.branch
echo f-wip >>a.txt
if HOSTNAME=machineF git satchel init -r nothing >/dev/null 2>"$WORK/err"; then fail "無いバックアップ先で init できてしまった"; fi
check "無いバックアップ先を指定するとエラー" grep -q 'nothing がありません' "$WORK/err"
HOSTNAME=machineF git satchel init -r work >/dev/null
check "init -r で選んだ名前が記録される" [ "$(git config --local satchel.remote)" = work ]
HOSTNAME=machineF git satchel backup >/dev/null
br=$(git -C "$WORK/work.git" for-each-ref --format='%(refname:short)' refs/heads | grep -vx satchel-hosts)
check "選んだバックアップ先に保存される" [ -n "$br" ]
check "既定の backup には保存されない" bash -c "! git -C '$WORK/backup.git' rev-parse -q --verify 'refs/heads/$br'"
git satchel remote rename work work2 >/dev/null 2>&1
check "rename でこのリポジトリの記録も変わる" [ "$(git config --local satchel.remote)" = work2 ]
check "rename 後も保存できる" bash -c 'HOSTNAME=machineF git satchel backup >/dev/null 2>&1'
git satchel remote set-url work2 "$WORK/work.git/" >/dev/null
check "get-url で URL が分かる" [ "$(git satchel remote get-url work2)" = "$(git config --global satchel.remote-names.work2.url)" ]
git satchel remote set-default work2 >/dev/null
setup_machine G
cd "$WORK/G"
HOSTNAME=machineG git satchel init >/dev/null
check "省略時は既定のバックアップ先が使われ、記録される" [ "$(git config --local satchel.remote)" = work2 ]
git satchel remote set-default backup >/dev/null
git satchel remote remove same >/dev/null 2>&1
check "remove で一覧から消える" bash -c '! git satchel remote | grep -qx same'
check "--backup-remote の長い形も使える" bash -c 'cd "$1" && HOSTNAME=machineG git satchel init --backup-remote backup >/dev/null && [ "$(git config --local satchel.remote)" = backup ]' _ "$WORK/G"

echo "== 13. 引数の省略と、短縮形への引数"
cd "$WORK/A/lib"
HOSTNAME=machineA git satchel backup >/dev/null 2>"$WORK/err" || { cat "$WORK/err" >&2; fail "submodule の中から backup できない"; }
check "submodule の中で実行すると親のリポジトリが対象になる" grep -q "親のリポジトリ" "$WORK/err"
cd "$WORK/A/lib/deep"
check "入れ子の submodule の中からでも同じ" bash -c 'HOSTNAME=machineA git satchel pull 2>&1 >/dev/null | grep -q "親のリポジトリ"'
cd "$WORK/A wt2"
git submodule update -q --init --recursive 2>/dev/null
cd "$WORK/A wt2/lib/deep"
HOSTNAME=machineA git satchel backup >/dev/null 2>"$WORK/err" || { cat "$WORK/err" >&2; fail "worktree の中の submodule から backup できない"; }
check "worktree の中の入れ子の submodule からは、その worktree を対象にする" grep -q "A wt2 を対象" "$WORK/err"
check "その worktree は A と同じ clone として保存される (clone は増えない)" [ "$(git -C "$WORK/backup.git" ls-tree --name-only satchel-main:hosts/machineA/clones | grep -c 'wt2')" -eq 0 ]
check "その worktree の submodule も worktree ごとに保存される" [ "$(mstree 'hosts/machineA/clones/A/worktrees/A-wt2/submodules/lib/worktrees/@main/submodules/deep/snapshot.gitconfig')" -eq 1 ]
cd "$WORK/F"
HOSTNAME=machineF git satchel backup backup >/dev/null 2>"$WORK/err" || cat "$WORK/err" >&2
check "backup <名前> でその回だけ別のバックアップ先に保存する" git -C "$WORK/backup.git" rev-parse -q --verify "refs/heads/$br"
check "記録したバックアップ先は変わらない" [ "$(git config --local satchel.remote)" = work2 ]
check "短縮形 git backup にも引数が渡る" bash -c 'HOSTNAME=machineF git backup nothing 2>&1 | grep -q "nothing がありません"'
check "短縮形 git backup にオプションも渡る" bash -c 'HOSTNAME=machineF git backup --no-snapshot --no-push >/dev/null 2>&1'
check "branch -r --list <パターン> で別のバックアップ先の一覧を読む" bash -c 'HOSTNAME=machineF git satchel fetch backup >/dev/null 2>&1 && git satchel branch -r --list "backup/*" | grep -q "backup/machineF/F"'
check "branch -r <名前> は git branch と同じくエラー (--list を案内)" bash -c 'git satchel branch -r backup 2>&1 | grep -q -- "--list"'

echo "== 14. 同じ PC 名を複数の端末で使わせない"
check "PC 名の登録簿がバックアップ先にできている" git -C "$WORK/backup.git" rev-parse -q --verify refs/heads/satchel-hosts
cd "$WORK/A"
n=$(git -C "$WORK/backup.git" rev-parse satchel-main)
if SATCHEL_DEVICE_ID=other-device HOSTNAME=machineA git satchel backup >/dev/null 2>"$WORK/err"; then fail "別の端末が同じ PC 名で backup できてしまった"; fi
check "別の端末が同じ PC 名を使うとエラーになる" grep -q '別の端末が使っています' "$WORK/err"
check "空いている名前を案内する" grep -q 'git config --global satchel.host machineA-2' "$WORK/err"
check "そのときは何も push しない" [ "$(git -C "$WORK/backup.git" rev-parse satchel-main)" = "$n" ]
check "pull でも調べる" bash -c 'SATCHEL_DEVICE_ID=other-device HOSTNAME=machineA git satchel pull 2>&1 | grep -q "別の端末が使っています"'
check "名前を変えれば使える" bash -c 'SATCHEL_DEVICE_ID=other-device HOSTNAME=machineA-2 git satchel backup >/dev/null 2>&1'
check "変えた名前は別の端末のものとして登録される" bash -c '! HOSTNAME=machineA-2 git satchel pull >/dev/null 2>&1'
git config --global satchel.host machineA
SATCHEL_DEVICE_ID=third-device bash "$WORK/toolsrc/install.sh" >"$WORK/install.log" 2>&1
check "install では重ならない名前を選んで設定する" [ "$(git config --global satchel.host)" = machineA-3 ]
check "選び直したことを表示する" grep -q 'machineA は別の端末が使っているので、この端末は machineA-3 にします' "$WORK/install.log"
check "install だけではバックアップ先に何も登録しない" [ -z "$(regid machineA-3)" ]
(cd "$WORK/G" && SATCHEL_DEVICE_ID=third-device git satchel init >/dev/null 2>&1) || true
check "最初の init で登録する" [ -n "$(regid machineA-3)" ]
check "登録簿は hosts.gitconfig 1 つのファイルにまとまる" [ "$(git -C "$WORK/backup.git" ls-tree --name-only satchel-hosts)" = hosts.gitconfig ]
check "PC 名ごとに登録日時も入る" bash -c 'git config -f "$1" --get-regexp "^host\..*\.registered$" | grep -q .' _ "$WORK/reg.tmp"
git config --global --unset satchel.host

echo "== 15. PC 名のリネーム"
cd "$WORK/A"
git config --global satchel.host machineA
HOSTNAME=whatever git satchel backup >/dev/null 2>&1
check "git satchel host で今の PC 名が分かる" [ "$(git satchel host)" = machineA ]
check "別の端末の名前にはリネームできない" bash -c 'git satchel host rename machineA-2 2>&1 | grep -q "別の端末が使っています"'
check "使えない文字の名前にはリネームできない" bash -c '! git satchel host rename "bad name" 2>/dev/null'
reg_before=$(git -C "$WORK/backup.git" rev-parse satchel-hosts)
git satchel host rename machineR >/dev/null
check "リネームすると全体の設定が変わる" [ "$(git config --global satchel.host)" = machineR ]
check "リネームだけでは何も push しない" [ "$(git -C "$WORK/backup.git" rev-parse satchel-hosts)" = "$reg_before" ]
git satchel backup >"$WORK/out" 2>&1
check "次の backup で記録が新しい名前の下へ移る" [ "$(mstree 'hosts/machineR/clones/A/snapshot.gitconfig')" -eq 1 ]
check "古い名前の下の自分の記録は無くなる" [ "$(mstree 'hosts/machineA/clones/A/')" -eq 0 ]
check "移したことを表示する" grep -q '記録を machineR/A に移しました' "$WORK/out"
check "ほかの PC 名の下の clone の記録はそのまま" [ "$(mstree 'hosts/machineX/clones/A/snapshot.gitconfig')" -eq 1 ]
check "新しい名前が登録される" [ -n "$(regid machineR)" ]
check "古い名前もこの端末のものとして残す" [ "$(regid machineA)" = "$(regid machineR)" ]
check "移す前の記録は履歴から取り出せる" bash -c 'git -C "$1" log --format=%H satchel-main -- hosts/machineA/clones/A/snapshot.gitconfig | grep -q .' _ "$WORK/backup.git"
check "一覧に新しい名前で出る" bash -c 'git satchel fetch >/dev/null 2>&1; git satchel branch -r | grep -qx "  backup/machineR/A"'
git config --global satchel.host machineS
git satchel backup >/dev/null 2>&1
check "git config で直接変えても次の backup で移る" [ "$(mstree 'hosts/machineS/clones/A/snapshot.gitconfig')" -eq 1 ]
check "直前の名前の下からも無くなる (空のフォルダも消す)" [ "$(mstree 'hosts/machineR/')" -eq 0 ]
git config --global --unset satchel.host

echo "== 16. git satchel config: git config と同じ使い方で、今いる場所から見た設定を出す"
git config --global satchel.host machineS
cd "$WORK/A/lib/deep"
check "get で使われる値を出す" [ "$(git satchel config get host)" = machineS ]
check "名前だけの古い形でも読める" [ "$(git satchel config host)" = machineS ]
check "satchel. を付けた名前・大文字小文字違いも読める" [ "$(git satchel config --get SATCHEL.Host)" = machineS ]
check "branch は satchel の対象 (いちばん外側) のリポジトリから読む" [ "$(git satchel config get branch)" = satchel-main ]
git config --local satchel.branch ignored-inner
git satchel config get --all --show-scope branch >"$WORK/out" 2>&1
check "get --all --show-scope で内側の submodule の設定もスコープ付きで出る" grep -qx 'submodule	ignored-inner' "$WORK/out"
check "get --all の最後の行が使われる値 (local)" [ "$(tail -n 1 "$WORK/out")" = "local	satchel-main" ]
check "get --all に既定の値も出る" grep -q '^default	satchel-' "$WORK/out"
check "--get-all も同じ" [ "$(git satchel config --get-all --show-scope branch)" = "$(cat "$WORK/out")" ]
git satchel config get --all --show-scope --show-origin host >"$WORK/out" 2>&1
check "--show-origin で設定ファイルが出る" bash -c 'grep -q "^global	file:.*\.gitconfig	machineS$" "$1"' _ "$WORK/out"
check "既定の値の出どころも出る" grep -q '^default	default:HOSTNAME	' "$WORK/out"
check "--global で全体の設定だけを読む" [ "$(git satchel config get --global host)" = machineS ]
check "--local に無ければ何も出さず失敗する (git config と同じ)" bash -c '! git satchel config get --local host'
check "list に satchel の設定が名前=値で並ぶ" bash -c 'git satchel config list | grep -qx "satchel.host=machineS"'
check "list --show-scope に内側の設定もスコープ付きで出る" bash -c 'git satchel config list --show-scope | grep -qx "submodule	satchel.branch=ignored-inner"'
check "-l も list と同じ" [ "$(git satchel config -l)" = "$(git satchel config list)" ]
check "list --global は全体の設定だけ" bash -c '! git satchel config list --global | grep -q ignored-inner'
git config --local --unset satchel.branch
check "location で今いる場所が入れ子の submodule と分かる" bash -c 'git satchel config get location | head -n 1 | grep -q "submodule deep (main の worktree)	(今いる場所)"'
check "location に satchel の対象が出る" bash -c 'git satchel config get location | tail -n 1 | grep -q "リポジトリ (main の worktree)	(satchel の対象)"'
check "backupPath に入れ子の submodule まで出る" [ "$(git satchel config get backupPath)" = "backup:satchel-main:hosts/machineS/clones/A/worktrees/@main/submodules/lib/worktrees/@main/submodules/deep/worktrees/@main/" ]
cd "$WORK/A wt2/lib"
check "追加の worktree の中の submodule も見分ける" bash -c 'git satchel config get location | grep -q "リポジトリ (追加の worktree A-wt2)"'
check "その保存先は worktree ごとのパスになる" bash -c 'git satchel config get backupPath | grep -q "clones/A/worktrees/A-wt2/submodules/lib/"'
check "clone 名は保存済みの記録から読む" [ "$(git satchel config get cloneName)" = A ]
check "clone-id を読める" [ "$(git satchel config get cloneId)" = "$(cat "$WORK/A/.git/satchel/clone-id")" ]
cd "$WORK/A"
check "satchel が求める値は変えられない" bash -c '! git satchel config set cloneId x 2>/dev/null'
check "知らない名前はエラー" bash -c '! git satchel config get nope 2>/dev/null'
check "引数なしは使い方を出して失敗する (git config と同じ)" bash -c '! git satchel config 2>/dev/null'
check "baseExclude は決まった値しか受けない" bash -c '! git satchel config set baseExclude foo 2>/dev/null'
git satchel config set baseExclude all >/dev/null
check "set は指定が無ければリポジトリの設定に書く (git config と同じ)" [ "$(git config --local satchel.baseExclude)" = all ]
git satchel config baseExclude remotes >/dev/null
check "名前と値の古い形でも書ける" [ "$(git config --local satchel.baseExclude)" = remotes ]
git satchel config set --global baseExclude all >/dev/null
check "set --global は全体の設定に書く" [ "$(git config --global satchel.baseExclude)" = all ]
check "リポジトリの設定が全体の設定より優先される" [ "$(git satchel config get baseExclude)" = remotes ]
git satchel config unset baseExclude >/dev/null
git satchel config --unset --global baseExclude >/dev/null
check "unset で既定に戻る" [ "$(git satchel config get baseExclude)" = remotes ]
check "既定の値は get --all --show-scope で default と出る" [ "$(git satchel config get --all --show-scope baseExclude)" = "default	remotes" ]
check "無いバックアップ先は remote にできない" bash -c '! git satchel config set remote nothing 2>/dev/null'
check "バックアップ先の URL は remote-names.<名前>.url で読める" [ "$(git satchel config get remote-names.backup.url)" = "$BK_URL" ]
check "バックアップ先の URL は config では変えない" bash -c '! git satchel config set remote-names.backup.url x 2>/dev/null'
check "branch は --global に書けない" bash -c '! git satchel config set --global branch x 2>/dev/null'
git satchel config set branch satchel-moved >/dev/null
check "branch を変えると手元の satchel ブランチの名前も変わる" git -C .git/satchel/repo rev-parse -q --verify refs/heads/satchel-moved
check "branch の設定も変わる" [ "$(git config --local satchel.branch)" = satchel-moved ]
git satchel backup >/dev/null 2>&1
check "変えたあとの backup は新しい名前で push する" git -C "$WORK/backup.git" rev-parse -q --verify refs/heads/satchel-moved
git satchel config set branch satchel-main >/dev/null
git satchel backup >/dev/null 2>&1
git satchel config set --global host machineT >/dev/null
check "set --global host は host rename と同じく全体の PC 名を変える" [ "$(git config --global satchel.host)" = machineT ]
git satchel config set host machineL >/dev/null
check "set host は指定が無ければこのリポジトリだけの PC 名にする" [ "$(git config --local satchel.host)" = machineL ]
check "git satchel host もリポジトリの設定を見る" [ "$(git satchel host 2>/dev/null)" = machineL ]
git satchel host rename machineL2 >/dev/null
check "リネームは今の名前が書いてある所 (リポジトリ) を変える" bash -c '[ "$(git config --local satchel.host)" = machineL2 ] && [ "$(git config --global satchel.host)" = machineT ]'
check "git -c で渡した値も git config と同じく使われる" [ "$(git -c satchel.host=cmdline satchel config get --show-scope host)" = "command	cmdline" ]
git satchel config unset host >/dev/null
check "unset host でリポジトリの PC 名を外す" [ "$(git satchel host 2>/dev/null)" = machineT ]
cd "$WORK"
check "リポジトリの外では全体の設定を読む" [ "$(git satchel config get host)" = machineT ]
check "リポジトリの外では --local に書けない" bash -c '! git satchel config set baseExclude all 2>/dev/null'

echo "== 17. 登録簿の一覧と、古い PC 名の解放"
cd "$WORK/A"
git satchel backup >/dev/null 2>&1
git satchel host list >"$WORK/out" 2>&1
check "一覧にこの端末の今の名前が出る" grep -q 'machineT .*この端末・今の名前' "$WORK/out"
check "一覧に古い名前もこの端末として出る" grep -q 'machineR .*この端末$' "$WORK/out"
check "一覧にほかの端末の名前も出る" bash -c 'grep "machineA-2 " "$1" | grep -vq "この端末"' _ "$WORK/out"
check "今の名前は解放できない" bash -c '! git satchel host release machineT 2>/dev/null'
check "ほかの端末の名前は解放できない" bash -c '! git satchel host release machineA-2 2>/dev/null'
git satchel host release machineR >/dev/null
check "古い名前を解放すると登録簿から消える" [ -z "$(regid machineR)" ]
check "解放した名前は別の端末が使える" bash -c 'SATCHEL_DEVICE_ID=other-device git -c satchel.host=machineR satchel pull >/dev/null 2>&1'
check "解放する前なら別の端末は使えない" bash -c '! SATCHEL_DEVICE_ID=other-device git -c satchel.host=machineS satchel pull >/dev/null 2>&1'

echo "== 18. 入力補完"
cd "$WORK/A/lib"
comp() { git satchel __complete "$@" 2>/dev/null; }
check "サブコマンドを補完する" bash -c '[ "$(git satchel __complete c | tr "\n" " ")" = "config " ]'
check "サブコマンドの一覧が全部出る" [ "$(comp "" | wc -l | tr -d ' ')" -eq 12 ]
check "backup のバックアップ先の名前を補完する" bash -c 'git satchel __complete backup "" | grep -qx backup'
check "-r のあとはバックアップ先の名前" bash -c 'git satchel __complete merge -r b | grep -qx backup'
check "backup のオプションを補完する" bash -c 'git satchel __complete backup --no- | grep -qx -- --no-push'
check "merge は <バックアップ先>/<PC名>/<clone名> を補完する" bash -c 'git satchel fetch >/dev/null 2>&1; git satchel __complete merge backup/machineT/ | grep -qx backup/machineT/A'
check "config の list / get / set / unset を補完する" bash -c '[ "$(git satchel __complete config "" | head -n 4 | tr "\n" " ")" = "list get set unset " ]'
check "config get の名前を補完する" bash -c 'git satchel __complete config get ba | grep -qx baseExclude && git satchel __complete config get ba | grep -qx backupPath'
check "config set には変えられる名前だけ出す" bash -c '! git satchel __complete config set ba | grep -qx backupPath'
check "config get のオプションを補完する" bash -c 'git satchel __complete config get --show- | grep -qx -- --show-scope'
check "config set の値を補完する" bash -c '[ "$(git satchel __complete config set baseExclude "" | tr "\n" " ")" = "remotes all " ]'
check "古い形の config <名前> <値> でも値を補完する" bash -c 'git satchel __complete config defaultRemote "" | grep -qx backup'
check "remote のサブコマンドを補完する" bash -c 'git satchel __complete remote set- | grep -qx set-default'
check "host release はこの端末の古い名前を補完する" bash -c 'git satchel __complete host release "" | grep -qx machineS'
check "host release に今の名前は出さない" bash -c '! git satchel __complete host release "" | grep -qx machineT'
gc=""
for f in /usr/share/bash-completion/completions/git /mingw64/share/git/completion/git-completion.bash \
  /usr/share/git/completion/git-completion.bash /opt/homebrew/etc/bash_completion.d/git-completion.bash \
  /usr/local/etc/bash_completion.d/git-completion.bash \
  "$(git --exec-path)/../../share/git/completion/git-completion.bash" \
  "$(git --exec-path)/../../share/git-core/contrib/completion/git-completion.bash"; do [ -f "$f" ] && { gc=$f; break; }; done
[ -n "$gc" ] || echo "  (探した場所: git --exec-path = $(git --exec-path))"
if [ -n "$gc" ]; then
  bash -c '
    . "$1"; . "$2"
    COMP_WORDS=(git satchel config set baseExclude ""); COMP_CWORD=5; COMP_LINE="git satchel config set baseExclude "; COMP_POINT=${#COMP_LINE}
    __git_wrap__git_main
    printf "%s\n" "${COMPREPLY[@]}"' _ "$gc" "$HOME/.git-scripts/satchel/completion.bash" >"$WORK/comp.out" 2>"$WORK/comp.err" || true
  if grep -qx "remotes " "$WORK/comp.out"; then ok "git の補完から git satchel の候補が出る ($gc)"
  else echo "補完スクリプト: $gc / bash $BASH_VERSION"; cat "$WORK/comp.out" "$WORK/comp.err" >&2
    bash -c '. "$1"; . "$2"; COMP_WORDS=(git satchel config set baseExclude ""); COMP_CWORD=5; COMP_LINE="git satchel config set baseExclude "; COMP_POINT=${#COMP_LINE}
      set -x; __git_wrap__git_main' _ "$gc" "$HOME/.git-scripts/satchel/completion.bash" 2>&1 | tail -60 >&2; fail "git の補完から git satchel の候補が出る"; fi
else
  echo "  (git の補完スクリプトが見つからないので、bash の補完への組み込みは試していません)"
fi
check "install は ~/.bashrc に補完の読み込みを足す" grep -q 'satchel/completion.bash' "$HOME/.bashrc"
bash "$WORK/toolsrc/install.sh" >/dev/null 2>&1
check "install し直しても読み込みの行は 1 つ" [ "$(grep -c 'satchel/completion.bash' "$HOME/.bashrc")" -eq 1 ]
git config --global --unset satchel.host

echo "== 19. Git 2.51 以降の git stash export / import"
cd "$WORK/A"
chain() { SATCHEL_STASH_EXPORT=$1 bash -c '. "$1/lib.sh"; local_stash_list | build_chain' _ "$TOOL" 2>/dev/null; }
if git stash export --print >/dev/null 2>&1; then
  check "git stash export と自前のチェーンが同じコミット ID になる (Git の版が混ざっても同じ形式)" [ "$(chain 1)" = "$(chain 0)" ]
  check "引数なしの git stash export とも同じ" [ "$(chain 1)" = "$(git stash export --print)" ]
  check "git stash import でチェーンを読める" bash -c 'git init -q "$1/imp" && git -C "$1/imp" fetch -q "$2" "$3:refs/x" && git -C "$1/imp" stash import refs/x && [ "$(git -C "$1/imp" stash list --format=%H)" = "$(git -C "$2" stash list --format=%H)" ]' _ "$WORK" "$WORK/A" "$(chain 1)"
else
  echo "  (この Git には git stash export が無いので、自前のチェーンだけを試しました: $(git version))"
fi

echo "== 20. ブランチ名の固定と、submodule の URL の変更"
git clone -q "$WORK/other-origin.git" "$WORK/H" 2>/dev/null
cd "$WORK/H"
git config satchel.remote backup
HOSTNAME=machineH git satchel init >/dev/null 2>&1
fixed=$(git config --local satchel.branch || true)
check "init でバックアップ先のブランチ名を satchel.branch に記録する" [ -n "$fixed" ]
git remote set-url origin "$WORK/renamed-origin.git"
check "origin の URL が変わってもブランチ名は変わらない" [ "$(git satchel config get branch)" = "$fixed" ]
cd "$WORK/B"
git -C lib config remote.origin.url "$WORK/moved-lib.git"
git satchel pull backup/machineT/A >"$WORK/out" 2>&1 || true
check "submodule の origin の URL が保存した PC と違えば知らせる" grep -q 'lib: origin の URL が、保存した PC では' "$WORK/out"
check "git submodule sync --recursive を案内する" grep -q 'git submodule sync --recursive' "$WORK/out"
git -C lib config remote.origin.url "$WORK/lib.git"
git satchel pull backup/machineT/A >"$WORK/out" 2>&1 || true
check "URL が同じなら知らせない" bash -c '! grep -q "origin の URL が" "$1"' _ "$WORK/out"

echo "== 21. fetch / merge / pull と、本リポジトリからの独立 (deinit)"
cd "$WORK/B"
HOSTNAME=machineB git satchel pull >/dev/null 2>&1
check "branch --show-current でこの clone のバックアップの名前が出る" [ "$(HOSTNAME=machineB git satchel branch --show-current)" = machineB/B ]
check "branch で手元のバックアップが並び、この clone に * が付く" bash -c 'HOSTNAME=machineB git satchel branch | grep -qx "\* machineB/B" && HOSTNAME=machineB git satchel branch | grep -qx "  machineT/A"'
check "branch --list <パターン> で絞り込む" bash -c '[ "$(HOSTNAME=machineB git satchel branch --list "machineT/*" | grep -c machineB || true)" -eq 0 ]'
(cd "$WORK/A" && echo fetch-test >>b.txt && git stash push -qm "fetch テスト用" -- b.txt && HOSTNAME=machineT git satchel backup >/dev/null 2>&1) || fail "A で backup できない"
before=$(git stash list --format=%H)
HOSTNAME=machineB git satchel fetch >"$WORK/out" 2>&1
check "fetch は追跡ブランチを進める" bash -c 'git -C .git/satchel/repo rev-parse -q --verify refs/remotes/backup/satchel-main >/dev/null && grep -q "を取ってきました" "$1"' _ "$WORK/out"
check "fetch はスタッシュ一覧を変えない" [ "$(git stash list --format=%H)" = "$before" ]
check "fetch はマージしていない変更があると知らせる" grep -q 'git satchel merge で取り込めます' "$WORK/out"
HOSTNAME=machineB git satchel merge >/dev/null 2>&1
check "merge で A のスタッシュが一覧に入る" bash -c 'git stash list --format=%s | grep -q "fetch テスト用"'
check "backup で push すると追跡ブランチも進む" [ "$(git -C "$WORK/A/.git/satchel/repo" rev-parse refs/remotes/backup/satchel-main)" = "$(git -C "$WORK/backup.git" rev-parse satchel-main)" ]
check "全体の設定にマージドライバを書かない" bash -c '! git config --global --get merge.satchel-take-theirs.driver'
check "マージドライバは内部リポジトリにだけある" git -C .git/satchel/repo config --get merge.satchel-take-theirs.driver
check "本リポジトリの設定には satchel.* のほか何も足さない" bash -c '! git config --local --get-regexp "^merge\.satchel|^core\.longpaths"'
git satchel deinit -n >"$WORK/out" 2>&1
check "deinit -n は消すものを並べるだけ" bash -c 'grep -q "消す対象です" "$1" && [ -d .git/satchel ]' _ "$WORK/out"
stash_before=$(git stash list --format=%H)
git satchel deinit >/dev/null 2>&1
check "deinit で <.git>/satchel が消える" [ ! -e .git/satchel ]
check "deinit で refs/satchel の下が消える (submodule の分も)" bash -c '[ -z "$(git for-each-ref refs/satchel/)" ] && [ -z "$(git -C lib for-each-ref refs/satchel/)" ]'
check "deinit で satchel.* の設定が消える" bash -c '! git config --local --get-regexp "^satchel\."'
check "deinit してもスタッシュ一覧は残る" [ "$(git stash list --format=%H)" = "$stash_before" ]
git config satchel.branch satchel-main
HOSTNAME=machineB git satchel init >/dev/null 2>&1
check "deinit のあと init し直せる" git -C .git/satchel/repo rev-parse -q --verify refs/heads/satchel-main

echo
echo "すべて成功 ($pass 項目)"
