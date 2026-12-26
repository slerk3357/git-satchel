#!/usr/bin/env bash
# stash-sync の動作テスト。一時ディレクトリに「本リポジトリ」「submodule 用リポジトリ」「バックアップ用の個人リポジトリ」
# 「環境 A / B / C」を作って確かめる (実際のリポジトリやネットワークには触れない)。
# 使い方: bash test/run-tests.sh
set -euo pipefail

TOOL=$(cd "$(dirname "${BASH_SOURCE[0]}")/../git-scripts/stash-sync" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export HOME=$WORK/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
git config --global user.name tester
git config --global user.email tester@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false
git config --global protocol.file.allow always
git config --global alias.stash-sync-init "!bash '$TOOL/init.sh'"
git config --global alias.sync "!bash '$TOOL/sync.sh'"
git config --global alias.backup "!bash '$TOOL/backup.sh'"
git config --global alias.stash-sync-restore "!bash '$TOOL/restore.sh'"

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
mstree() { git -C "$WORK/backup.git" ls-tree -r --name-only "${2:-manage-stash}" | grep -c -- "$1" || true; }
# Windows の git.exe は /dev/fd/... (プロセス置換) を開けないので、いったんファイルに書き出す
cfgget() { git -C "$WORK/backup.git" show "manage-stash:hosts/$1/snapshot.gitconfig" >"$WORK/cfgget.tmp" && git config -f "$WORK/cfgget.tmp" "$2"; }

# ---- 用意: submodule の入れ子 (本リポジトリ ← lib ← deep) ---------------------------
for r in deep lib origin backup; do git init -q --bare "$WORK/$r.git"; done
git clone -q "$WORK/deep.git" "$WORK/seed-deep" 2>/dev/null
(cd "$WORK/seed-deep" && echo d >d.txt && git add . && git commit -qm deep && git push -q origin main)
git clone -q "$WORK/lib.git" "$WORK/seed-lib" 2>/dev/null
(cd "$WORK/seed-lib" && echo l >l.txt && git submodule -q add "$WORK/deep.git" deep && git add . && git commit -qm lib && git push -q origin main)
git clone -q "$WORK/origin.git" "$WORK/seed" 2>/dev/null
(cd "$WORK/seed" && echo base >a.txt && echo keep >b.txt && git submodule -q add "$WORK/lib.git" lib &&
  git submodule -q update --init --recursive && git add . && git commit -qm init && git push -q origin main)

setup_machine() { # $1 = 名前 (ディレクトリ)
  git clone -q --recurse-submodules "$WORK/origin.git" "$WORK/$1" 2>/dev/null
  git -C "$WORK/$1" remote add backup "$WORK/backup.git"
  git -C "$WORK/$1" config stashsync.remote backup
  git -C "$WORK/$1" config stashsync.branch manage-stash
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
HOSTNAME=machineA git stash-sync-init >/dev/null
HOSTNAME=machineA git backup >/dev/null
check "main の作業ツリーとインデックスはそのまま" [ "$before_main" = "$(state .)" ]
check "2 つ目の worktree もそのまま" [ "$before_wt2" = "$(state "$WORK/A wt2")" ]
check "submodule lib・deep もそのまま" [ "$before_sub" = "$(git -C lib status --porcelain; git -C lib diff; git -C lib/deep diff)" ]
check "スタッシュ一覧は増えない (1 件のまま)" [ "$(git stash list | wc -l)" -eq 1 ]
check "本リポジトリ (origin) には何も push していない" [ "$(git -C "$WORK/origin.git" for-each-ref | wc -l)" -eq 1 ]
check "未プッシュの main を記録 (1 件)" [ "$(cfgget machineA branch.main.unpushed)" = 1 ]
check "未 publish の feature を記録" [ "$(cfgget machineA branch.feature.published)" = false ]
check "main worktree の変更を記録" cfgget machineA worktree.@main.changes
check "2 つ目の worktree の変更を記録" cfgget machineA worktree.A-wt2.changes
check "submodule lib を入れ子で保存" [ "$(mstree 'hosts/machineA/worktrees/@main/submodules/lib/snapshot.gitconfig')" -eq 1 ]
check "lib の中の deep も入れ子で保存" [ "$(mstree 'submodules/lib/worktrees/@main/submodules/deep/snapshot.gitconfig')" -eq 1 ]

echo "== 2. 変化が無ければコミットは増えない"
n=$(git -C "$WORK/backup.git" rev-list --count manage-stash)
HOSTNAME=machineA git backup >/dev/null
check "2 回目の backup で manage-stash のコミット数は同じ" [ "$(git -C "$WORK/backup.git" rev-list --count manage-stash)" -eq "$n" ]
echo more >>untracked.txt
HOSTNAME=machineA git backup >/dev/null
check "変更すればコミットが 1 つ増える" [ "$(git -C "$WORK/backup.git" rev-list --count manage-stash)" -eq "$((n + 1))" ]

echo "== 3. スタッシュチェーンの形式 (git stash export / import と同じ)"
tip=$(git rev-parse refs/stash-sync/export-stashes)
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
HOSTNAME=machineB git stash-sync-init >/dev/null
check "B にスタッシュが届く" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]
check "一覧に machineA が出る" bash -c "HOSTNAME=machineB git stash-sync-restore | grep -q machineA"
HOSTNAME=machineB git stash-sync-restore machineA >"$WORK/restore.log"
check "未プッシュの main が届く" [ "$(git rev-parse stash-sync/machineA/main)" = "$(git -C "$WORK/A" rev-parse main)" ]
check "未 publish の feature が届く" [ "$(git rev-parse stash-sync/machineA/feature)" = "$(git -C "$WORK/A" rev-parse feature)" ]
check "2 つ目の worktree の topic ブランチも届く" git rev-parse -q --verify stash-sync/machineA/topic
w=refs/stash-sync/hosts/machineA/worktrees/@main
git checkout -q "$w^1" && git stash apply -q --index "$w"
check "main worktree の変更を再現できる (ignore 対象以外)" [ "$(state "$WORK/B")" = "$(cd "$WORK/A" && mv ignored.log "$WORK/ig" && state . ; mv "$WORK/ig" ignored.log)" ]
git reset -q --hard && git clean -qfd && git switch -q main
check "submodule lib に lib-work ブランチが届く" [ "$(git -C lib rev-parse stash-sync/machineA/lib-work)" = "$(git -C "$WORK/A/lib" rev-parse lib-work)" ]
check "submodule lib のスタッシュが届く" bash -c "git -C lib stash list --format=%s | grep -q 'lib のスタッシュ'"
check "submodule lib の未コミットの変更が届く" git -C lib rev-parse -q --verify refs/stash-sync/hosts/machineA/worktrees/@main
d=refs/stash-sync/hosts/machineA/worktrees/@main
git -C lib/deep checkout -q "$d^1" && git -C lib/deep stash apply -q --index "$d"
check "deep の変更を戻すと A と同じ内容" diff -q lib/deep/d.txt "$WORK/A/lib/deep/d.txt"
git -C lib/deep checkout -q -- .

echo "== 5. 両環境でスタッシュを追加・削除してから同期すると統合される"
echo b-work >>b.txt && git stash push -qm "B の作業" -- b.txt
git stash drop -q 'stash@{1}'
HOSTNAME=machineB git backup >/dev/null
cd "$WORK/A"
git stash push -qm "A の新しい作業" -- untracked.txt 2>/dev/null || { echo a-work >>b.txt && git stash push -qm "A の新しい作業" -- b.txt; }
HOSTNAME=machineA git backup >/dev/null
names=$(git stash list --format=%s | sed 's/^On [^:]*: //' | sort | paste -sd'|' -)
check "A: drop が反映され、両方の追加が残る ($names)" [ "$names" = "$(printf '%s\n' 'A の新しい作業' 'B の作業' | sort | paste -sd'|' -)" ]
cd "$WORK/B"
HOSTNAME=machineB git sync >/dev/null
check "B も同じ一覧になる" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]
check "置き換え前の一覧を保険の ref に残している" git rev-parse -q --verify refs/stash-sync/previous-stashes
check "B の状態は hosts/machineB に別に保存される" [ "$(mstree 'hosts/machineB/snapshot.gitconfig')" -eq 1 ]

echo "== 6. 未プッシュのコミットの上で作ったスタッシュ"
check "A のスタッシュ (未プッシュの main の上) が B で取り出せる" git -C "$WORK/B" stash show -p 'stash@{0}'
cd "$WORK/A"
git config stashsync.baseExclude all
git switch -q -c only-local && git commit -q --allow-empty -m "only-local" && echo x >>b.txt && git stash push -qm "all モード" -- b.txt
HOSTNAME=machineA git backup --no-snapshot >/dev/null
cd "$WORK/B"
if HOSTNAME=machineB git sync >/dev/null 2>"$WORK/err"; then fail "baseExclude=all で前提が無いのに成功した"; fi
check "baseExclude=all だと B で分かりやすく止まる" grep -q 'bundle を取り込めません' "$WORK/err"
check "止まった B の manage-stash 作業ツリーは汚れていない" bash -c '[ -z "$(git -C .git/stash-sync/worktree status --porcelain)" ]'
git -C "$WORK/A" config --unset stashsync.baseExclude
(cd "$WORK/A" && HOSTNAME=machineA git backup >/dev/null)
HOSTNAME=machineB git sync >/dev/null
check "既定 (remotes) に戻すと届く" [ "$(stashes "$WORK/B")" = "$(stashes "$WORK/A")" ]

echo "== 7. 空白を含むパス・サブディレクトリ・detached HEAD・接続できないリモート"
setup_machine "C dir"
cd "$WORK/C dir"
mkdir -p sub && cd sub
HOSTNAME=machineC git stash-sync-init >/dev/null
check "空白入りのパスでも初期化でき、スタッシュが届く" [ "$(stashes "$WORK/C dir")" = "$(stashes "$WORK/A")" ]
git checkout -q --detach
echo detached >>../a.txt
HOSTNAME=machineC git backup >/dev/null
check "detached HEAD・サブディレクトリからでも保存できる" [ "$(cfgget machineC worktree.@main.branch)" = detached ]
check "その変更も記録される" cfgget machineC worktree.@main.changes
check "保存後も変更は作業ツリーに残っている" grep -qx detached ../a.txt
n=$(git stash list | wc -l)
git config stashsync.remote "$WORK/存在しない.git"
if HOSTNAME=machineC git backup >/dev/null 2>"$WORK/err"; then fail "接続できないのに push が成功した"; fi
check "リモートに届かないときは失敗として終わる (終了コード)" grep -q 'エラー' "$WORK/err"
check "それでもローカルのスタッシュは失われない" [ "$(git stash list | wc -l)" -eq "$n" ]

echo "== 8. 1 つの個人用リポジトリに複数のリポジトリを相乗りさせる (ブランチ名を manage-stash-<名前> で分ける)"
git init -q --bare "$WORK/other-origin.git"
git clone -q "$WORK/other-origin.git" "$WORK/D" 2>/dev/null
cd "$WORK/D"
echo x >x.txt && git add x.txt && git commit -qm init && git push -q origin main
git remote add backup "$WORK/backup.git"
git config stashsync.remote backup
git config stashsync.branch manage-stash-other
echo wip >>x.txt
HOSTNAME=machineD git stash-sync-init >/dev/null
HOSTNAME=machineD git backup >/dev/null
check "別ブランチ manage-stash-other に保存される" git -C "$WORK/backup.git" rev-parse -q --verify refs/heads/manage-stash-other
check "既存の manage-stash には混ざらない" [ "$(mstree machineD)" -eq 0 ]

echo "== 9. 既定のバックアップ先と、本リポジトリへの保存の防止"
before_refs=$(git -C "$WORK/other-origin.git" for-each-ref)
git config stashsync.remote origin
if HOSTNAME=machineD git backup >/dev/null 2>"$WORK/err"; then fail "origin をバックアップ先にできてしまった"; fi
check "バックアップ先が origin なら止まる" grep -q '本リポジトリ (origin) と同じ' "$WORK/err"
git remote add same "$WORK/other-origin.git/"
git config stashsync.remote same
if HOSTNAME=machineD git backup >/dev/null 2>"$WORK/err"; then fail "origin と同じ URL をバックアップ先にできてしまった"; fi
check "別名でも origin と同じ URL なら止まる" grep -q '本リポジトリ (origin) と同じ' "$WORK/err"
check "本リポジトリには何も push していない" [ "$before_refs" = "$(git -C "$WORK/other-origin.git" for-each-ref)" ]
defaults() { (cd "$1" && bash -c 'source "$1/lib.sh"; printf "%s %s\n" "$SS_REMOTE" "$SS_BRANCH"' _ "$TOOL"); }
git init -q "$WORK/E"
git -C "$WORK/E" remote add origin https://github.com/Slerk3357/Fish-Lang.git
check "設定が無ければ local-sync に、manage-stash-<持ち主>-<名前> で保存する" \
  [ "$(defaults "$WORK/E")" = "https://github.com/slerk3357/local-sync.git manage-stash-slerk3357-fish-lang" ]
git -C "$WORK/E" remote set-url origin git@github.com:slerk3357/fish-lang.git
check "ssh の URL でも同じブランチ名になる" [ "$(defaults "$WORK/E")" = "https://github.com/slerk3357/local-sync.git manage-stash-slerk3357-fish-lang" ]

echo
echo "すべて成功 ($pass 項目)"
