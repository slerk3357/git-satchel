# git-satchel: まだ本リポジトリに入れられない分を、自分用にまるごとバックアップする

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
- stash は、Gemini との会話で決めた「スタッシュチェーンを毎回 1 から作り直す」方式です。チェーンは Git 2.51 以降なら `git stash export` で作り、`git stash import` で stash 一覧に戻します。それより古い Git では、同じ形式のチェーンを自分で作ります。どちらで作っても同じコミット ID になるので、Git の版が違う PC どうしでも混ぜて使えます。
- 状態が変わっていなければ同じコミット ID になるので、何度バックアップしてもコミットは増えません。

## 動作環境

- **Windows**: Git for Windows に付属の Git Bash (bash 5)。git のエイリアスなので、PowerShell やコマンドプロンプトの `git satchel backup` からも動きます。submodule の入れ子でパスが長くなるため、`git satchel init` がそのリポジトリの `core.longpaths` を `true` にします。
- **Linux (Debian 系)**: bash と git だけで動きます (既定の awk である mawk で確認済み)。
- **macOS**: bash 3.2 と BSD 系のコマンドでも動くように書いています。
- git 2.25 以降。Git 2.51 以降では `git stash export` / `import` を使います。Debian 13 の git は 2.47、Ubuntu 24.04 の git は 2.43 なので、そこでは同じ形式を自分で作ります。
- GitHub Actions で Windows・Ubuntu・macOS の 3 つでテストが走ります (`.github/workflows/test.yml`)。

## 入れ方 (PC ごとに 1 回)

バックアップ先は、自分だけが読める (非公開の) リポジトリにします。stash や未プッシュのコミットがそこに入るためです。入れ方は 2 通りあります。どちらも、取り出したものは入れたら消して構いません。

**テンプレートから自分用のリポジトリを作る (おすすめ):** GitHub の git-satchel のページで「Use this template」から、自分用の非公開リポジトリを作ります。そこから取り出して `install.sh` を実行すると、そのリポジトリがそのままバックアップ先になります。

```bash
git clone --depth 1 <自分用の非公開リポジトリの URL> ~/.git-satchel-tmp && bash ~/.git-satchel-tmp/install.sh && rm -rf ~/.git-satchel-tmp
```

**バックアップ先を指定する:** git-satchel から取り出し、`install.sh` にバックアップ先の URL を渡します。

```bash
git clone --depth 1 https://github.com/slerk3357/git-satchel.git ~/.git-satchel-tmp && bash ~/.git-satchel-tmp/install.sh <自分用の非公開リポジトリの URL> && rm -rf ~/.git-satchel-tmp
```

誰でも読めるリポジトリ (git-satchel そのものなど) は、バックアップ先にしません。`install.sh` は、そのリポジトリを認証なしで読めるかを試し、読めれば何も変えずに止まります。公開してよい場合だけ `--allow-public` を付けてください。`git satchel remote add` と `set-url` も同じです。

`install.sh` がすること:

- `~/.git-scripts/satchel/` にスクリプトをコピーする
- `git satchel` を登録する
- 短縮形 `git backup` (`git satchel backup`) と `git sync` (`git satchel pull`) を登録する。ただし同じ名前の別名をすでに使っているときや、git-extras の `git sync` のような同じ名前のコマンドがあるときは登録しない
- **バックアップ先 `backup` を登録する**。引数の URL を、省略したときは取り出し元のリポジトリの origin を使います。`backup` は既定のバックアップ先です
- **この PC の名前を `satchel.host` に固定する**。そのときの `HOSTNAME` (無ければ `hostname`) を書き込みます。ネットワークなどで hostname が変わっても同じ PC として扱われます。すでに設定してあれば、その名前を使います。どちらの場合も、バックアップ先の登録簿を読み、別の端末がその名前を使っていれば `<名前>-2` のように空いている名前に変えます。install はバックアップ先を読むだけで、何も push しません (PC 名の登録は最初の `git satchel init` か `backup` で行います)
- 入力補完を使えるように、`~/.bashrc` に読み込みの行を 1 行足す (すでにあれば足さない。「入力補完」を参照)
- 最後に、設定した内容 (`~/.gitconfig` の git-satchel 関係の値) とスクリプトの置き場所を表示する

手で設定する場合は `gitconfig.snippet` の内容を `~/.gitconfig` に追記してください。スクリプトは LF 改行が必要です (同梱の `.gitattributes` で指定済み)。

## 使い始める (リポジトリごと・PC ごとに 1 回)

```bash
git satchel init                       # 既定のバックアップ先 (最初は backup) に保存する
git satchel init -r <名前>             # バックアップ先を名前で選ぶ (--backup-remote <名前> と同じ)
```

使ったバックアップ先の名前は、そのリポジトリの `satchel.remote` に記録されます。あとから `git satchel init -r <名前>` で変えられます。

ほかの設定は要りません。ブランチ名は origin の URL から `satchel-<持ち主>-<リポジトリ名>` を自動で作り、`git satchel init` が `satchel.branch` に書いて固定します。あとで origin の URL が変わっても、同じブランチに保存し続けます。たとえば `https://github.com/you/app.git` も `git@github.com:you/app.git` も `satchel-you-app` です。1 つのバックアップ先に複数のリポジトリが入り、submodule は親と一緒に保存されます。

このツールは本リポジトリに入れられない分を退避するためのものなので、バックアップ先が本リポジトリ (origin) と同じ URL になっていると、何もせずにエラーで止まります。

`satchel.branch` は、バックアップ先リポジトリの中でこのリポジトリ用に使うブランチ名です。1 つのバックアップ先に複数のリポジトリを入れるために、リポジトリごとに別のブランチを使います。ふだんは上の自動の名前で足り、設定は要りません。名前を自分で決めたいときだけ、先に設定します。

```bash
git config satchel.branch satchel-<名前>
```

ブランチ名は `satchel-<名前>` のようにハイフンでつないでください (`satchel/<名前>` は `satchel` という名前のブランチと同時に作れません)。

## 普段の操作

git の `fetch`・`merge`・`pull`・`branch` と同じ分け方です。`<名前>` はバックアップ先の名前で、`git push <remote>` の `<remote>` にあたります (`-r <名前>` / `--backup-remote <名前>` でも同じ)。省略すると `git satchel init` で決めたバックアップ先を使います。

| コマンド | 短縮形 | すること |
| --- | --- | --- |
| `git satchel backup [<名前>]` | `git backup [<名前>]` | pull してから、この PC の状態を保存してプッシュする |
| `git satchel backup --no-snapshot` | `git backup --no-snapshot` | stash 一覧の統合とプッシュだけ |
| `git satchel backup --no-push` | `git backup --no-push` | プッシュしない |
| `git satchel fetch [<名前>]` | | バックアップ先の最新を、内部リポジトリの追跡ブランチに取ってくるだけ。stash 一覧もブランチも変えない |
| `git satchel merge [<名前>]` | | fetch したものを取り込み、stash 一覧を他の PC と統合する。バックアップ先にはつながない |
| `git satchel merge <名前>/<PC名>[/<clone名>]` | | 別の PC の clone のブランチ・未コミットの変更を取り込む (「別の PC で取り出す」を参照) |
| `git satchel pull [<名前>[/<PC名>[/<clone名>]]]` | `git sync [<名前>]` | fetch と merge を続けて行う (プッシュしない) |
| `git satchel branch [-r \| -a] [--list <パターン>]` | | バックアップの一覧を `git branch` と同じ使い方で並べる (下を参照) |
| `git satchel prune [<名前>] [-n]` | | この PC から無くなった clone の記録を片付ける。backup でも自動で片付けるので、先に一覧だけ見たいとき (`-n`) に使う |
| `git satchel remote` | | バックアップ先の一覧と管理 (下を参照) |
| `git satchel host [rename \| list \| release]` | | この PC の名前を表示する・変える。登録簿の一覧と、古い名前の手放し (「PC 名」を参照) |
| `git satchel config list \| get \| set \| unset` | | git-satchel の設定を `git config` と同じ使い方で読む・変える。`get --all --show-scope` で今いる場所から見た重なりを出す (「設定」を参照) |
| `git satchel deinit [-n]` | | このリポジトリから git-satchel が作ったものをすべて消す (「やめるとき」を参照) |
| `git satchel help` | | 使い方を表示 |

- **push の前の取り込み:** バックアップ先に push する操作 (`backup`・`prune`・PC 名の登録) は、いつも先に pull してから push します。そのあとで別の端末が先に push していて断られたときは、自動でもう一度 pull してから push し直します。
- **短縮形:** `git backup` は `git satchel backup`、`git sync` は `git satchel pull` の短縮形で、同じ引数・オプションをすべてそのまま受け取ります (例: `git backup work --no-push`)。
- **対象のリポジトリ:** カレントディレクトリから自動で決まります。worktree の中ならそのリポジトリを、submodule の中なら親のリポジトリ (いちばん外側) を対象にします。submodule は親と一緒に保存されるためです。

### バックアップの一覧 (`git satchel branch`)

`git branch` と同じオプションで、バックアップを並べます。バックアップ先にはつながりません。

| コマンド | 並べるもの |
| --- | --- |
| `git satchel branch` | 手元の satchel ブランチにある `<PC名>/<clone名>`。この clone のものに `*` が付く |
| `git satchel branch -r` | fetch 済みの追跡ブランチにある `<名前>/<PC名>/<clone名>`。`git satchel merge` に渡す名前 |
| `git satchel branch -a` | 両方。追跡ブランチの分は `remotes/<名前>/<PC名>/<clone名>` |
| `--list <パターン>...` (`-l`) | ワイルドカードで絞り込む (例: `git satchel branch -r --list 'backup/desktop/*'`)。`git branch` と同じく、`-r`・`-a` で絞るときも `--list` を付ける |
| `-v` / `-vv` / `--verbose` | そのバックアップを最後に変えたコミットの ID と件名も出す |
| `--merged` / `--no-merged` | このリポジトリに取り込み済みのもの / まだのもの |
| `--show-current` | この clone のバックアップの `<PC名>/<clone名>` |

バックアップの記録を消したり名前を変えたりするオプション (`-d`・`-m` など) はありません。この PC から無くなった clone の記録は `git satchel prune` で片付けます。

### 本リポジトリに作るもの

git-satchel は、本リポジトリにブランチ・worktree・リモートを作りません。`git branch`・`git worktree list`・`git remote` の表示は変わらず、git-satchel のものには `git satchel` のコマンドからだけ触れます。

| 場所 | 中身 |
| --- | --- |
| `<.git>/satchel/repo` | 内部リポジトリ。satchel ブランチ、バックアップ先の追跡ブランチ (`refs/remotes/<名前>/<ブランチ>`)、PC 名の登録簿、マージドライバ `satchel-take-theirs` の設定 (Windows では `core.longpaths` も) を置く。バックアップ先とのやりとりはここで行う |
| `<.git>/satchel/` のほかのファイル | この clone の ID (`clone-id`) など |
| `refs/satchel/` | stash チェーンの先端・置き換え前の stash 一覧の保険・別の PC から取り込んだもの (`refs/satchel/imported/`) |
| このリポジトリの設定 | `satchel.remote`・`satchel.branch` など `satchel.*` だけ |

全体の設定 (`~/.gitconfig`) には、install.sh が登録する `alias.satchel`・短縮形・`satchel.*` だけが入ります。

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
git satchel fetch                       # バックアップ先の最新を取ってくる
git satchel branch -r                   # 取り込める <名前>/<PC名>/<clone名> の一覧 (--no-merged でまだのものだけ)
git satchel merge backup/<PC名>         # その PC の clone すべての状態を取り込む
git satchel merge backup/<PC名>/<clone名>   # その clone だけ取り込む
git satchel pull backup/<PC名>/<clone名>    # fetch と取り込みを続けて行う
```

clone は、一覧に出るフォルダ名 (clone 名) で指定します。取り込んだものは `refs/satchel/imported/<名前>/` の下に入り、`git branch` には出ません。ローカルのブランチや作業ツリーも変わりません。bundle を本リポジトリに展開してあるので、元の PC のブランチと同じコミットをそのまま使えます。

- ブランチ: `refs/satchel/imported/<名前>/branches/<PC名>/<clone名>/<ブランチ>`。git は `refs/` を省いた名前でも探すので、`git merge satchel/imported/<名前>/branches/<PC名>/<clone名>/<ブランチ>` や `git switch -c <ブランチ名> satchel/imported/...` がそのまま使えます
- 未コミットの変更: `refs/satchel/imported/<名前>/worktrees/<PC名>/<clone名>/<worktree>`。表示されるコマンド (`git checkout <元のコミット> && git stash apply --index <ref>`) で戻せます。main の worktree は `@main` です
- submodule: この PC で初期化済みの同じパスの submodule に、同じように取り込みます。submodule の stash は、まだ無いものだけ stash 一覧に追加します。この PC で初期化されていない submodule は飛ばして案内を出すので、`git submodule update --init --recursive` のあと、もう一度 `git satchel merge` を実行すれば取り込めます (何度実行しても同じものは重ねて追加しません)
- チェックアウト外に残っていた submodule のリポジトリ: この PC の同じ submodule のリポジトリ (`.git/modules/...`) に、ブランチと stash を取り込みます
- submodule の URL が変わったとき: 保存するときに各リポジトリの origin の URL も記録します。取り込む PC の URL と違えば知らせ、submodule なら `git submodule sync --recursive` のあと `git -C <パス> fetch` するよう案内します。submodule はパスで見分けて保存するので、URL が変わっても同じ場所に保存され続けます

## 設定

| 設定 | 既定 | 意味 |
| --- | --- | --- |
| `satchel.remote-names.<名前>.url` | install 時に `backup` を登録 | バックアップ先リポジトリの URL。`git satchel remote` で管理する |
| `satchel.defaultRemote` | `backup` | 既定のバックアップ先の名前 |
| `satchel.remote` | `git satchel init` が記録 | このリポジトリが使うバックアップ先の名前。本リポジトリ (origin) と同じ URL のものは使えない |
| `satchel.branch` | `git satchel init` が記録 (`satchel-<持ち主>-<リポジトリ名>`) | バックアップ先のブランチ名。origin が無ければ `satchel-<フォルダ名>` |
| `satchel.host` | install 時の `HOSTNAME` (無ければ `hostname`) | この PC の名前。`hosts/<PC名>/` に使う |
| `satchel.baseExclude` | `remotes` | stash の bundle から除くコミット。`all` にすると手元のどの ref にあるコミットも除く (小さくなるが、受け取る側に同じコミットが必要) |

リポジトリごとの設定が全体の設定より優先されます。

### `git satchel config` で確かめる・変える

`git satchel config` は `git config` と同じ使い方で、git-satchel の設定 (`satchel.*`) を読み書きします。

```
git satchel config list [--local | --global] [--show-scope] [--show-origin] [--name-only]
git satchel config get [--local | --global] [--all] [--show-scope] [--show-origin] <名前>
git satchel config set [--local | --global] <名前> <値>
git satchel config unset [--local | --global] <名前>
```

- **古い形:** `git config` の古い形も使えます。`<名前>` で読み、`<名前> <値>` で書きます。`--get`・`--get-all`・`--unset`・`--unset-all`・`-l` (`--list`) も同じ意味です。
- **名前:** `host`・`remote`・`defaultRemote`・`branch`・`baseExclude` です。`satchel.host` のように `satchel.` を付けてもよく、大文字・小文字は区別しません。`remote-names.<バックアップ先>.url` は読むだけで、変えるときは `git satchel remote` を使います。
- **書く場所:** `set`・`unset` は `git config` と同じく、指定が無ければ `--local` に書きます。`--local` は git-satchel の対象のリポジトリ、`--global` は `~/.gitconfig` です。`branch` はリポジトリごとに分ける名前なので、`--global` には書けません。

#### 今いる場所から見た設定の重なり

git-satchel の操作は、submodule の中にいても、git-satchel の対象のリポジトリ (いちばん外側) で `git config --get` した値を使います。`get --all` は、その値を決める候補を、優先度の低いものから順にすべて出します。最後の行が使われる値です (`git config` と同じ)。

```
$ cd ~/work/app/lib/deep
$ git satchel config get --all --show-scope --show-origin branch
submodule	file:/home/me/work/app/.git/modules/lib/modules/deep/config	satchel-deep
default	default:remote.origin.url	satchel-me-app
global	file:/home/me/.gitconfig	satchel-shared
local	file:/home/me/work/app/.git/config	satchel-me-app2
```

`--show-scope` で出るスコープ:

| スコープ | 意味 |
| --- | --- |
| `submodule` | 今いる場所から見て、git-satchel の対象より内側のリポジトリの設定。git-satchel は使わない |
| `superproject` | git-satchel の対象より外側のリポジトリの設定。git-satchel は使わない |
| `default` | どこにも設定が無いときの既定の値。`--show-origin` で、何から決めたかが出る |
| `system`・`global`・`local`・`worktree`・`command` | 対象のリポジトリから見た `git config` のスコープ (`git config --show-scope` と同じ)。`command` は `git -c` で渡した値 |

`list` も同じスコープで、すべての設定を `名前=値` で並べます。`get --local` や `list --global` のようにスコープを指定すると、そこだけを読みます (既定の値は出しません)。

#### git-satchel が求める値

次の名前は `get` で読むだけの値です。

| 名前 | 中身 |
| --- | --- |
| `location` | 今いる場所から外側へ、リポジトリ・worktree・submodule のどれに当たるか。今いる場所と git-satchel の対象に印が付く |
| `backupPath` | 今いる場所が保存される所 (`<バックアップ先>:<ブランチ>:hosts/<PC名>/clones/<clone名>/...`) |
| `remoteUrl` | 使われるバックアップ先の URL |
| `deviceId` | この端末の ID |
| `cloneId` | この clone の ID (最初の backup で作られる) |
| `cloneName` | この clone の名前 (まだ保存していなければ、次の backup で付く名前) |

## 入力補完

`git satchel` のサブコマンド・オプション・バックアップ先の名前・`config` のサブコマンド・オプション・名前・値・`merge` と `pull` の `<名前>/<PC名>/<clone名>`・`host release` で手放せる名前を、Tab で補完します。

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


- **調べるとき:** `git satchel init`・`fetch`・`pull`・`backup`・`prune` のたびに調べます。別の端末の PC 名だったら、何もせずにエラーで止まり、空いている名前を案内します (例: `git config --global satchel.host <PC名>-2`)。`satchel.host` をあとから変えた場合も、次に実行したときに調べます。
- **登録するとき:** push をする `init`・`backup`・`prune` で、まだ誰も使っていない PC 名をこの端末のものとして登録します。install では登録しません。バックアップ先ごとに登録簿があります。
- **端末の ID:** OS の機械 ID (Linux の `/etc/machine-id`、macOS の IOPlatformUUID、Windows の MachineGuid) をハッシュにしたものです。元の値はバックアップ先に出しません。取れない環境では `~/.git-scripts/satchel/device-id` に作った乱数を使います。`~/.gitconfig` を別の端末にコピーしても、端末の ID は同じになりません。
- **リネーム:** `git satchel host rename <新しい名前>` で変えます。新しい名前が別の端末のものでないかを、登録してあるバックアップ先すべてで確かめてから、全体の設定を書き換えます。この時点では何も push しません。`git config --global satchel.host <新しい名前>` で直接変えてもかまいません。
  - **記録の引き継ぎ:** どちらの場合も、各リポジトリで次に `git satchel backup` したときに、新しい名前を登録します。この端末が古い名前で保存していた clone の記録は、新しい名前の下へ移します。移す前の記録は履歴から取り出せます。
  - **古い名前:** 移し終わっていないリポジトリがあるうちに別の端末に取られないよう、この端末のものとして登録簿に残します。
- **一覧:** `git satchel host list [-r <バックアップ先>]` で、登録簿の PC 名・端末の ID の先頭・登録日時を表示します。この端末の名前には「この端末」、今使っている名前には「今の名前」と印を付けます。
- **古い名前を手放す:** `git satchel host release <PC名> [-r <バックアップ先>]` で、この端末の古い名前を登録簿から外し、別の端末が使えるようにします。外したらすぐに push します。今使っている名前と、別の端末の名前は外せません。外した名前の下に記録が残っていても、その名前を次に使う端末の backup で片付きます (履歴には残ります)。
- **リポジトリごとの PC 名:** `git satchel config set host <名前>` (`--local`) で、そのリポジトリだけ別の PC 名にできます。`git satchel host` と `host rename` も、リポジトリに書いてあればそちらを見て書き換えます。
- **つながらないとき:** バックアップ先につながらず登録簿を読めないときは、警告だけ出して続けます。そのときは、消えた clone の記録の片付けはしません。

## やめるとき

```bash
git satchel deinit -n    # 消すものを並べるだけ
git satchel deinit       # このリポジトリから git-satchel の記録を消す
```

`<.git>/satchel` (内部リポジトリ)、`refs/satchel/` の下の ref (submodule とチェックアウト外の submodule のリポジトリの分も)、このリポジトリの `satchel.*` の設定を消します。stash 一覧・ブランチ・作業ツリー・バックアップ先のデータ・全体の設定は残ります。別の PC から取り込んだもの (`refs/satchel/imported/`) も消えるので、要るブランチは先に `git switch -c` などで残してください。もう一度使うときは `git satchel init` からやり直せます。

すべての PC でやめるときは、各リポジトリで `git satchel deinit` したあと、`~/.gitconfig` の `alias.satchel`・短縮形・`satchel.*` と `~/.git-scripts/satchel` を消します。

## 消えたときの戻し方

- stash 一覧を置き換える直前の状態は `refs/satchel/previous-stashes` と `.git/satchel/previous-stash-list.txt` に残ります。
- バックアップ先ブランチの履歴に、過去のすべての状態が残っています。

## 会話の設計から直したところ

- `refs/stash` をチェーンの先端に向けていた → `git stash store` で本体を並べ直す (Git 2.51 未満でも動く)。
- チェーンのメッセージに `git stash: ` が無く `git stash import` が失敗する → 付けた。
- stash チェーンの根元のコミットを PC ごとに作っていて、作った日時などで ID が PC ごとに違った → `git stash export` と同じ、作者と日時 (2001-09-17) を固定した空のコミットを根元にした。どの PC でも同じ ID になる。
- `stash.gitconfig` の union マージだけだと、隣り合う行の削除が復活することがある → 基点と両側を比べる 3-way の集合マージに。
- 未コミットの変更を `git stash push` → `apply` していた (変更が無いと古い stash を適用してしまう) → 作業ツリーに触れない方式で、stash 一覧とは別に保存。
- 新しい PC での初回同期で、リモートの stash を消してしまう → 初回は和集合に。

## テスト

```bash
bash test/run-tests.sh
```

一時ディレクトリに本リポジトリ・submodule 2 段・バックアップ用リポジトリ・PC 4 台分の clone を作り、install.sh も一時的な HOME で試して、250 項目 (Git 2.51 以降では git stash export との比べ合わせを足して 253 項目) を確かめます (実際のリポジトリやネットワークには触れません)。

## まだ試せていないこと

- 手元の Windows・macOS の PC での実行 (GitHub Actions の Windows・Ubuntu・macOS、Git 2.56 ではテストが通っています)。

## ライセンス

MIT License です。全文は [LICENSE](LICENSE) にあります。
