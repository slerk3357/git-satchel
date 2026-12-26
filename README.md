# stash-sync: まだ本リポジトリに入れられない分をまるごとバックアップする

本リポジトリにはまだコミット・プッシュできない分を、個人用の別リポジトリにまとめて保存し、ほかの PC で取り出せるようにするツールです。Gemini との 8 件の会話で決めた設計を土台にしています。

## バックアップするもの

| 対象 | 他の PC との関係 |
| --- | --- |
| stash | **全 PC でマージ**。どの PC で作ったものも同じ一覧になり、消せば全 PC から消える |
| 未プッシュのコミット | PC ごとに保存 |
| 未 publish のブランチ | PC ごとに保存 |
| 未コミットの変更 (ステージ済み・未ステージ・未追跡) | PC ごと・worktree ごとに保存 |
| submodule | 上の 4 つを、親と同じブランチの中に入れ子で保存 (submodule の stash は PC ごと) |

`.gitignore` の対象は含みません。バックアップしても作業ツリー・インデックス・ブランチ・stash 一覧は一切変わりません。

## 保存のされ方

バックアップ先リポジトリのブランチ `manage-stash-<名前>` (孤児ブランチ) に、次のファイルが入ります。

```
.gitattributes
stash.gitconfig        … 全 PC 共通の stash 一覧 (古い順)
stashes.bundle         … stash の中身
hosts/<PC名>/
  snapshot.gitconfig   … ブランチ・worktree・submodule の一覧
  snapshot.bundle      … 未プッシュのコミット・未 publish のブランチ・未コミットの変更の中身
  worktrees/<worktree>/submodules/<パス>/
    snapshot.gitconfig … submodule の同じ内容 (さらに入れ子の submodule も同じ形で続く)
    snapshot.bundle
```

- bundle には、リモート追跡ブランチ (`origin/...`) にあるコミットは入れず ID だけを参照します。そのため本リポジトリの履歴がまるごと個人用リポジトリに複製されることはありません。取り出す側は先に本リポジトリを `git fetch` しておく必要があります。
- stash は、Gemini との会話で決めた「スタッシュチェーンを毎回 1 から作り直す」方式です。チェーンは `git stash export` と同じ形式 (空ツリー、`git stash: ` で始まるメッセージ、固定のルート) です。
- 状態が変わっていなければ同じコミット ID になるので、何度バックアップしてもコミットは増えません。

## 動作環境

- **Windows**: Git for Windows に付属の Git Bash (bash 5)。エイリアス経由なら PowerShell やコマンドプロンプトの `git backup` からも動きます。submodule の入れ子でパスが長くなるため、`git stash-sync-init` がそのリポジトリの `core.longpaths` を `true` にします。
- **Linux (Debian 系)**: bash と git だけで動きます (既定の awk である mawk で確認済み)。
- **macOS**: bash 3.2 と BSD 系のコマンドでも動くように書いています (GitHub Actions の macOS で 46 項目のテストが通っています)。
- git 2.25 以降。Git 2.51 以降の `git stash export` / `import` とは形式を合わせています。
- `.github/workflows/test.yml` を置いたリポジトリでは、GitHub Actions で Windows・Ubuntu・macOS の 3 つでテストが走ります。

## 入れ方 (Windows の Git Bash / Linux / macOS)

PC ごとに 1 回だけ実行します。local-sync を手元に置いておく必要はなく、入れたら消して構いません。

```bash
git clone --depth 1 https://github.com/slerk3357/local-sync.git ~/local-sync-tmp && bash ~/local-sync-tmp/install.sh && rm -rf ~/local-sync-tmp
```

`~/.git-scripts/stash-sync/` にスクリプトをコピーし、`~/.gitconfig` にエイリアス (`git stash-sync-init` / `git sync` / `git backup` / `git stash-sync-restore`) とマージドライバ `take-theirs` を登録します。手で書く場合は `gitconfig.snippet` の内容を追記してください。スクリプトは LF 改行が必要です (同梱の `.gitattributes` で指定済み)。

## 使い始める (リポジトリごと・PC ごとに 1 回)

```bash
git stash-sync-init
```

設定は要りません。バックアップ先は既定で `https://github.com/slerk3357/local-sync.git` になり、ブランチ名は origin の URL から `manage-stash-<持ち主>-<リポジトリ名>` を自動で作ります。たとえば `https://github.com/slerk3357/fish-lang.git` も `git@github.com:slerk3357/fish-lang.git` も `manage-stash-slerk3357-fish-lang` です。1 つの local-sync に複数のリポジトリが入り、submodule は親と一緒に保存されます。

このツールは本リポジトリに入れられない分を退避するためのものなので、バックアップ先が本リポジトリ (origin) と同じ URL になっていると、何もせずにエラーで止まります。

別の場所に保存したいときだけ、先に設定します。

```bash
git config stashsync.remote <リモート名か URL>
git config stashsync.branch manage-stash-<名前>    # 自動の名前を変えたいとき
```

ブランチ名は `manage-stash-<名前>` のようにハイフンでつないでください (`manage-stash/<名前>` は `manage-stash` と同時に作れません)。

## 普段の操作

| コマンド | すること |
| --- | --- |
| `git backup` | stash 一覧を他の PC と統合 → この PC の状態を保存 → プッシュ |
| `git backup --no-snapshot` | stash 一覧の同期とプッシュだけ |
| `git backup --no-push` | プッシュしない |
| `git sync` | stash 一覧を他の PC と統合するだけ (プッシュしない) |

## 別の PC で取り出す

```bash
git fetch                              # 前提となる本リポジトリのコミットを取得
git submodule update --init --recursive
git stash-sync-restore                 # バックアップのある PC の一覧
git stash-sync-restore <PC名>          # その PC の状態を取り込む
```

取り込むと、次のように見えるようになります。ローカルのブランチや作業ツリーは変わりません。

- ブランチ: `stash-sync/<PC名>/<ブランチ>` (`git branch -r` で一覧)。続きをするなら `git switch -c <名前> stash-sync/<PC名>/<ブランチ>`
- 未コミットの変更: `refs/stash-sync/hosts/<PC名>/worktrees/<worktree>`。表示されるコマンド (`git checkout <元のコミット> && git stash apply --index <ref>`) で戻せます。main の worktree は `@main` です
- submodule: この PC で初期化済みの同じパスの submodule に、同じように取り込みます。submodule の stash は、まだ無いものだけ stash 一覧に追加します

## 設定

| 設定 | 既定 | 意味 |
| --- | --- | --- |
| `stashsync.remote` | `https://github.com/slerk3357/local-sync.git` | バックアップ先。リモート名か URL。本リポジトリ (origin) と同じものは使えない |
| `stashsync.branch` | `manage-stash-<持ち主>-<リポジトリ名>` | バックアップ先のブランチ名。origin が無ければ `manage-stash-<フォルダ名>` |
| `stashsync.baseExclude` | `remotes` | stash の bundle から除くコミット。`all` にすると手元のどの ref にあるコミットも除く (小さくなるが、受け取る側に同じコミットが必要) |

PC 名は環境変数 `HOSTNAME` (無ければ `hostname`) です。

## 消えたときの戻し方

- stash 一覧を置き換える直前の状態は `refs/stash-sync/previous-stashes` と `.git/stash-sync/previous-stash-list.txt` に残ります。
- バックアップ先ブランチの履歴に、過去のすべての状態が残っています。

## 会話の設計から直したところ

- `refs/stash` をチェーンの先端に向けていた → `git stash store` で本体を並べ直す (Git 2.51 未満でも動く)。
- チェーンのメッセージに `git stash: ` が無く `git stash import` が失敗する → 付けた。
- rootId が PC ごとに違う → `git stash export` と同じ固定のルートに。
- `stash.gitconfig` の union マージだけだと、隣り合う行の削除が復活することがある → 基点と両側を比べる 3-way の集合マージに。
- 未コミットの変更を `git stash push` → `apply` していた (変更が無いと古い stash を適用してしまう) → 作業ツリーに触れない方式で、stash 一覧とは別に保存。
- 新しい PC での初回同期で、リモートの stash を消してしまう → 初回は和集合に。

## テスト

```bash
bash test/run-tests.sh
```

一時ディレクトリに本リポジトリ・submodule 2 段・バックアップ用リポジトリ・PC 4 台分の clone を作り、46 項目を確かめます (実際のリポジトリやネットワークには触れません)。

## まだ試せていないこと

- Git 2.51 以降の `git stash import` との組み合わせ (形式は git のソースに合わせてあります)。
- 手元の Windows・macOS の PC での実行 (GitHub Actions の Windows・Ubuntu・macOS、Git 2.56 ではテストが通っています)。
