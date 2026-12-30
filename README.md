# satchel: まだ本リポジトリに入れられない分を、自分用にまるごとバックアップする

本リポジトリにはまだコミット・プッシュできない分を、自分用の別リポジトリにまとめて保存し、ほかの PC で取り出せるようにする git のサブコマンド `git satchel` です。Gemini との 8 件の会話で決めた設計を土台にしています。

## バックアップするもの

| 対象 | 他の PC との関係 |
| --- | --- |
| stash | **全 PC でマージ**。どの PC で作ったものも同じ一覧になり、消せば全 PC から消える |
| 未プッシュのコミット | PC ごとに保存 |
| 未 publish のブランチ | PC ごとに保存 |
| 未コミットの変更 (ステージ済み・未ステージ・未追跡) | PC ごと・worktree ごとに保存 |
| submodule | 上の 4 つを、親と同じブランチの中に worktree ごとの入れ子で保存 (submodule の stash は PC ごと)。初期化されていない submodule は保存するものが無いので記録しない |
| チェックアウト外に残った submodule のリポジトリ | submodule の無いブランチに切り替えたあとなどに `.git/modules` に残ったもの。未プッシュのコミットと stash があれば PC ごとに保存 |

同じ PC に同じリモートの clone が複数あれば、worktree と同じように clone ごとに並べて保存します。

`.gitignore` の対象は含みません。バックアップしても作業ツリー・インデックス・ブランチ・stash 一覧は一切変わりません。

## 保存のされ方

バックアップ先リポジトリのブランチ `satchel-<名前>` (孤児ブランチ) に、次のファイルが入ります。

```
.gitattributes
stash.gitconfig        … 全 PC 共通の stash 一覧 (古い順)
stashes.bundle         … stash の中身
hosts/<PC名>/clones/<clone名>/
  snapshot.gitconfig   … ブランチ・worktree・submodule の一覧
  snapshot.bundle      … 未プッシュのコミット・未 publish のブランチ・未コミットの変更の中身
  worktrees/<worktree>/submodules/<パス>/
    snapshot.gitconfig … submodule の同じ内容 (さらに入れ子の submodule も同じ形で続く)
    snapshot.bundle
  orphans/<.git からのパス>/
    snapshot.gitconfig … チェックアウト外に残った submodule のリポジトリのブランチと stash
    snapshot.bundle
```

- clone 名は main の worktree のフォルダ名です。同じ PC で重なったら `-2`、`-3` を付けます。clone の見分けには `.git/satchel/clone-id` を使うので、どの worktree から backup しても同じ clone になります。
- PC から消した clone の記録は、その PC で次に `git satchel backup` したときに片付けます。記録したパスに同じ clone-id の clone が無ければ、消えたと判断します。PC 名は端末ごとに 1 つなので (下の「PC 名」を参照)、ほかの端末の clone を消してしまうことはありません。片付けた記録もバックアップ先ブランチの履歴には残るので、そこから取り出せます。

- bundle には、リモート追跡ブランチ (`origin/...`) にあるコミットは入れず ID だけを参照します。そのため本リポジトリの履歴がまるごと個人用リポジトリに複製されることはありません。取り出す側は先に本リポジトリを `git fetch` しておく必要があります。
- stash は、Gemini との会話で決めた「スタッシュチェーンを毎回 1 から作り直す」方式です。チェーンは `git stash export` と同じ形式 (空ツリー、`git stash: ` で始まるメッセージ、固定のルート) です。
- 状態が変わっていなければ同じコミット ID になるので、何度バックアップしてもコミットは増えません。

## 動作環境

- **Windows**: Git for Windows に付属の Git Bash (bash 5)。git のエイリアスなので、PowerShell やコマンドプロンプトの `git satchel backup` からも動きます。submodule の入れ子でパスが長くなるため、`git satchel init` がそのリポジトリの `core.longpaths` を `true` にします。
- **Linux (Debian 系)**: bash と git だけで動きます (既定の awk である mawk で確認済み)。
- **macOS**: bash 3.2 と BSD 系のコマンドでも動くように書いています。
- git 2.25 以降。Git 2.51 以降の `git stash export` / `import` とは形式を合わせています。
- GitHub Actions で Windows・Ubuntu・macOS の 3 つでテストが走ります (`.github/workflows/test.yml`)。

## 入れ方 (PC ごとに 1 回)

このツールを置いた自分用のリポジトリを一時的に取り出して `install.sh` を実行します。取り出したものは、入れたら消して構いません。

```bash
git clone --depth 1 <このリポジトリの URL> ~/.git-satchel-tmp && bash ~/.git-satchel-tmp/install.sh && rm -rf ~/.git-satchel-tmp
```

`install.sh` がすること:

- `~/.git-scripts/satchel/` にスクリプトをコピーする
- `git satchel` を登録する
- 短縮形 `git backup` と `git sync` を登録する。ただし同じ名前の別名をすでに使っているときや、git-extras の `git sync` のような同じ名前のコマンドがあるときは登録しない
- **取り出し元のリポジトリの origin を、バックアップ先 `backup` として登録する**。`backup` は既定のバックアップ先なので、このツールを置いたリポジトリがそのままバックアップ先になります
- **この PC の名前を `satchel.host` に固定する**。そのときの `HOSTNAME` (無ければ `hostname`) を書き込みます。ネットワークなどで hostname が変わっても同じ PC として扱われます。すでに設定してあれば、その名前を使います。どちらの場合も、バックアップ先の登録簿を読み、別の端末がその名前を使っていれば `<名前>-2` のように空いている名前に変えます。install はバックアップ先を読むだけで、何も push しません (PC 名の登録は最初の `git satchel init` か `backup` で行います)
- マージドライバ `satchel-take-theirs` を登録する
- 入力補完を使えるように、`~/.bashrc` に読み込みの行を 1 行足す (すでにあれば足さない。「入力補完」を参照)
- 最後に、設定した内容 (`~/.gitconfig` の satchel 関係の値) とスクリプトの置き場所を表示する

手で設定する場合は `gitconfig.snippet` の内容を `~/.gitconfig` に追記してください。スクリプトは LF 改行が必要です (同梱の `.gitattributes` で指定済み)。

## 使い始める (リポジトリごと・PC ごとに 1 回)

```bash
git satchel init                       # 既定のバックアップ先 (最初は backup) に保存する
git satchel init -r <名前>             # バックアップ先を名前で選ぶ (--backup-remote <名前> と同じ)
```

使ったバックアップ先の名前は、そのリポジトリの `satchel.remote` に記録されます。あとから `git satchel init -r <名前>` で変えられます。

ほかの設定は要りません。ブランチ名は origin の URL から `satchel-<持ち主>-<リポジトリ名>` を自動で作ります。たとえば `https://github.com/you/app.git` も `git@github.com:you/app.git` も `satchel-you-app` です。1 つのバックアップ先に複数のリポジトリが入り、submodule は親と一緒に保存されます。

このツールは本リポジトリに入れられない分を退避するためのものなので、バックアップ先が本リポジトリ (origin) と同じ URL になっていると、何もせずにエラーで止まります。

`satchel.branch` は、バックアップ先リポジトリの中でこのリポジトリ用に使うブランチ名です。1 つのバックアップ先に複数のリポジトリを入れるために、リポジトリごとに別のブランチを使います。ふだんは上の自動の名前で足り、設定は要りません。名前を自分で決めたいときだけ、先に設定します。

```bash
git config satchel.branch satchel-<名前>
```

ブランチ名は `satchel-<名前>` のようにハイフンでつないでください (`satchel/<名前>` は `satchel` という名前のブランチと同時に作れません)。

## 普段の操作

| コマンド | 短縮形 | すること |
| --- | --- | --- |
| `git satchel backup [<名前>]` | `git backup [<名前>]` | stash 一覧を他の PC と統合 → この PC の状態を保存 → プッシュ |
| `git satchel backup --no-snapshot` | `git backup --no-snapshot` | stash 一覧の同期とプッシュだけ |
| `git satchel backup --no-push` | `git backup --no-push` | プッシュしない |
| `git satchel sync [<名前>]` | `git sync [<名前>]` | stash 一覧を他の PC と統合するだけ (プッシュしない) |
| `git satchel prune [<名前>] [-n]` | | この PC から無くなった clone の記録を片付ける。backup でも自動で片付けるので、先に一覧だけ見たいとき (`-n`) に使う |
| `git satchel remote` | | バックアップ先の一覧と管理 (下を参照) |
| `git satchel host [rename \| list \| release]` | | この PC の名前を表示する・変える。登録簿の一覧と、古い名前の手放し (「PC 名」を参照) |
| `git satchel config [<キー> [<値>]]` | | 今いる場所と、効いている設定を表示する・変える (「設定」を参照) |
| `git satchel help` | | 使い方を表示 |

- **push の前の取り込み:** バックアップ先に push する操作 (`backup`・`prune`・PC 名の登録) は、いつも先にバックアップ先の最新を取り込んで反映してから push します。取り込んだあとに別の端末が先に push していて断られたときは、自動でもう一度取り込んでから push し直します。
- **短縮形:** `git backup` と `git sync` は `git satchel backup` と `git satchel sync` の短縮形で、同じ引数・オプションをすべてそのまま受け取ります (例: `git backup work --no-push`)。
- **対象のリポジトリ:** カレントディレクトリから自動で決まります。worktree の中ならそのリポジトリを、submodule の中なら親のリポジトリ (いちばん外側) を対象にします。submodule は親と一緒に保存されるためです。
- **`<名前>`:** `git push <remote>` と同じように、その回だけ使うバックアップ先の名前です (`-r <名前>` / `--backup-remote <名前>` でも同じ)。省略すると `git satchel init` で決めたバックアップ先を使います。

## バックアップ先を管理する

バックアップ先は複数持てます。`git remote` と同じように、名前と URL で管理します。設定は全体 (`~/.gitconfig`) に置かれ、すべてのリポジトリで共通です。

| コマンド | すること |
| --- | --- |
| `git satchel remote` / `-v` | 一覧 (`-v` で URL も)。既定のものに「(既定)」と付く |
| `git satchel remote add <名前> <URL>` | 追加する |
| `git satchel remote rename <古い名前> <新しい名前>` | 名前を変える (いるリポジトリの記録も変える。ほかのリポジトリは `init -r` で付け直す) |
| `git satchel remote remove <名前>` | 外す (バックアップ先のリポジトリの中身は消えない) |
| `git satchel remote get-url <名前>` / `set-url <名前> <URL>` | URL を見る・変える |
| `git satchel remote set-default <名前>` | 既定のバックアップ先を変える (これから `init` するリポジトリで使われる) |

## 別の PC で取り出す

```bash
git fetch                              # 前提となる本リポジトリのコミットを取得
git submodule update --init --recursive
git satchel restore                     # バックアップのある PC名/clone名 の一覧
git satchel restore <PC名>              # その PC の clone すべての状態を取り込む
git satchel restore <PC名>/<clone名>    # その clone だけ取り込む
git satchel restore -r <名前> <PC名>    # 別のバックアップ先から取り込む
```

取り込むと、次のように見えるようになります。ローカルのブランチや作業ツリーは変わりません。

- ブランチ: `satchel/<PC名>/<clone名>/<ブランチ>` (`git branch -r` で一覧)。続きをするなら `git switch -c <名前> satchel/<PC名>/<clone名>/<ブランチ>`
- 未コミットの変更: `refs/satchel/hosts/<PC名>/<clone名>/worktrees/<worktree>`。表示されるコマンド (`git checkout <元のコミット> && git stash apply --index <ref>`) で戻せます。main の worktree は `@main` です
- submodule: この PC で初期化済みの同じパスの submodule に、同じように取り込みます。submodule の stash は、まだ無いものだけ stash 一覧に追加します。この PC で初期化されていない submodule は飛ばして案内を出すので、`git submodule update --init --recursive` のあと、もう一度 `git satchel restore` を実行すれば取り込めます (何度実行しても同じものは重ねて追加しません)
- チェックアウト外に残っていた submodule のリポジトリ: この PC の同じ submodule のリポジトリ (`.git/modules/...`) に、ブランチと stash を取り込みます

## 設定

| 設定 | 既定 | 意味 |
| --- | --- | --- |
| `satchel.remote-names.<名前>.url` | install 時に `backup` を登録 | バックアップ先リポジトリの URL。`git satchel remote` で管理する |
| `satchel.defaultRemote` | `backup` | 既定のバックアップ先の名前 |
| `satchel.remote` | `git satchel init` が記録 | このリポジトリが使うバックアップ先の名前。本リポジトリ (origin) と同じ URL のものは使えない |
| `satchel.branch` | `satchel-<持ち主>-<リポジトリ名>` | バックアップ先のブランチ名。origin が無ければ `satchel-<フォルダ名>` |
| `satchel.host` | install 時の `HOSTNAME` (無ければ `hostname`) | この PC の名前。`hosts/<PC名>/` に使う |
| `satchel.baseExclude` | `remotes` | stash の bundle から除くコミット。`all` にすると手元のどの ref にあるコミットも除く (小さくなるが、受け取る側に同じコミットが必要) |

リポジトリごとの設定が全体の設定より優先されます。

### `git satchel config` で確かめる・変える

`git satchel config` は、今いるディレクトリがリポジトリ・worktree・submodule のどこに当たるかを見分けて、設定を重ねて表示します。

```
$ cd ~/work/app/lib/deep
$ git satchel config
今いる場所 (内側から外側へ):
  /home/me/work/app/lib/deep  submodule deep (main の worktree)  ← 今いる場所
  /home/me/work/app/lib  submodule lib (main の worktree)
  /home/me/work/app  リポジトリ (main の worktree)  ← satchel の対象

設定 (この場所 → 外側 → 全体 → 既定 の順。* が satchel の操作で使われる値):
  host (satchel.host)
    desktop-home  [全体の設定] *
  remote (satchel.remote)
    backup  [外側 2 段目 /home/me/work/app] *
  ...

読むだけの値:
  remote-url   git@github.com:me/local-sync.git
  device-id    0acbc45f301b...
  clone-id     ...
  clone-name   app (保存済み)
  backup-path  backup:satchel-me-app:hosts/desktop-home/clones/app/worktrees/@main/submodules/lib/worktrees/@main/submodules/deep/  (worktree @main)
```

- **重ね方:** この場所の設定、外側のリポジトリの設定、全体の設定 (`~/.gitconfig`)、既定の順に並べます。satchel の操作で使われるのは「satchel の対象」(いちばん外側のリポジトリ) から見た値で、`*` が付きます。対象より内側の submodule に書いた設定は使われないので、そう表示します。
- **`backup-path`:** 今いる場所が、バックアップ先のどのブランチのどこに保存されるかです。
- **値を 1 つ読む:** `git satchel config <キー>` で効いている値だけを出します。キーの一覧は `git satchel config --keys` です。
- **変える:** `git satchel config [--local | --global] <キー> <値>`、外すときは `--unset <キー>` です。`--local` は satchel の対象のリポジトリ、`--global` は全体の設定です。

| キー | 変えられる所 | 変えるときにすること |
| --- | --- | --- |
| `host` | 全体 (既定)・リポジトリ | `git satchel host rename` と同じく、登録簿で確かめてから変える |
| `remote` | リポジトリ | 登録してあるバックアップ先の名前か確かめる |
| `default-remote` | 全体 | `git satchel remote set-default` と同じ |
| `branch` | リポジトリ | ブランチ名として使えるか確かめ、手元の satchel ブランチの名前も変える。バックアップ先の古いブランチは残り、次の backup で新しい名前で push する |
| `base-exclude` | リポジトリ (既定)・全体 | `remotes` か `all` だけ受け付ける |

読むだけのキーは `location`・`backup-path`・`remote-url`・`device-id`・`clone-id`・`clone-name` です。

## 入力補完

`git satchel` のサブコマンド・オプション・バックアップ先の名前・`config` のキーと値・`restore` の `PC名/clone`・`host release` で手放せる名前を、Tab で補完します。

- **対応:** bash です。Windows の Git Bash と、Debian 系の bash (bash-completion を入れたもの) で動きます。git 自身の補完が `git satchel` のところで `_git_satchel` を呼ぶ仕組みを使っています。zsh と PowerShell には対応していません。
- **入れ方:** install.sh が `~/.bashrc` に次の 1 行を足します。新しく開いた bash から効きます。

  ```bash
  [ -f ~/.git-scripts/satchel/completion.bash ] && . ~/.git-scripts/satchel/completion.bash   # git satchel の入力補完
  ```

- **候補の出どころ:** 手元の設定と、手元に取り込んであるバックアップ先のデータだけを読みます。補完のたびにネットワークにはつなぎません。

## PC 名

PC 名は `satchel.host` の設定を使います。install.sh で入れていれば設定済みです。設定が無ければ、環境変数 `HOSTNAME`、`hostname` コマンドの順に使います。

**同じ PC 名を複数の端末で使うことはできません。** バックアップ先リポジトリの `satchel-hosts` ブランチに、PC 名の登録簿 `hosts.gitconfig` を 1 つ置きます。PC 名ごとに、それを使っている端末の ID と登録日時が入ります。

```
[host "desktop-home"]
	id = <端末の ID>
	registered = 2026-12-27 00:15:42
```


- **調べるとき:** `git satchel init`・`sync`・`backup`・`prune` のたびに調べます。別の端末の PC 名だったら、何もせずにエラーで止まり、空いている名前を案内します (例: `git config --global satchel.host <PC名>-2`)。`satchel.host` をあとから変えた場合も、次に実行したときに調べます。
- **登録するとき:** push をする `init`・`backup`・`prune` で、まだ誰も使っていない PC 名をこの端末のものとして登録します。install では登録しません。バックアップ先ごとに登録簿があります。
- **端末の ID:** OS の機械 ID (Linux の `/etc/machine-id`、macOS の IOPlatformUUID、Windows の MachineGuid) をハッシュにしたものです。元の値はバックアップ先に出しません。取れない環境では `~/.git-scripts/satchel/device-id` に作った乱数を使います。`~/.gitconfig` を別の端末にコピーしても、端末の ID は同じになりません。
- **リネーム:** `git satchel host rename <新しい名前>` で変えます。新しい名前が別の端末のものでないかを、登録してあるバックアップ先すべてで確かめてから、全体の設定を書き換えます。この時点では何も push しません。`git config --global satchel.host <新しい名前>` で直接変えてもかまいません。
  - **記録の引き継ぎ:** どちらの場合も、各リポジトリで次に `git satchel backup` したときに、新しい名前を登録します。この端末が古い名前で保存していた clone の記録は、新しい名前の下へ移します。移す前の記録は履歴から取り出せます。
  - **古い名前:** 移し終わっていないリポジトリがあるうちに別の端末に取られないよう、この端末のものとして登録簿に残します。
- **一覧:** `git satchel host list [-r <バックアップ先>]` で、登録簿の PC 名・端末の ID の先頭・登録日時を表示します。この端末の名前には「この端末」、今使っている名前には「今の名前」と印を付けます。
- **古い名前を手放す:** `git satchel host release <PC名> [-r <バックアップ先>]` で、この端末の古い名前を登録簿から外し、別の端末が使えるようにします。外したらすぐに push します。今使っている名前と、別の端末の名前は外せません。外した名前の下に記録が残っていても、その名前を次に使う端末の backup で片付きます (履歴には残ります)。
- **リポジトリごとの PC 名:** `git satchel config --local host <名前>` で、そのリポジトリだけ別の PC 名にできます。`git satchel host` と `host rename` も、リポジトリに書いてあればそちらを見て書き換えます。
- **つながらないとき:** バックアップ先につながらず登録簿を読めないときは、警告だけ出して続けます。そのときは、消えた clone の記録の片付けはしません。

## 消えたときの戻し方

- stash 一覧を置き換える直前の状態は `refs/satchel/previous-stashes` と `.git/satchel/previous-stash-list.txt` に残ります。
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

一時ディレクトリに本リポジトリ・submodule 2 段・バックアップ用リポジトリ・PC 4 台分の clone を作り、install.sh も一時的な HOME で試して、181 項目を確かめます (実際のリポジトリやネットワークには触れません)。

## まだ試せていないこと

- Git 2.51 以降の `git stash import` との組み合わせ (形式は git のソースに合わせてあります)。
- 手元の Windows・macOS の PC での実行 (GitHub Actions の Windows・Ubuntu・macOS、Git 2.56 ではテストが通っています)。
