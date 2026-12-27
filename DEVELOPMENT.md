# 開発・検証ガイド

テンプレート本体の設定・スクリプト・CI を変更する人向けのガイドです。本を作るための最小手順は [`README.md`](README.md)、執筆手順は [`AGENTS.md`](AGENTS.md) を参照してください。原稿の編集だけなら uv や追加の描画ツールは不要です。

## GitHub Actions の保守 CI を有効にする

保守 CI は opt-in です。実行するリポジトリで GitHub Actions の **Repository variable** を設定します。

1. GitHub の対象リポジトリで **Settings → Secrets and variables → Actions → Variables** を開く。
2. **New repository variable** を選び、Name を `ENABLE_DEV`、Value を `TRUE` にして **Add variable** を押す。
3. 次の push / PR 更新から保守 CI が有効になる。VRT の変更前後比較には、さらに PR の `vrt` ラベルが必要。
4. 無効に戻すときは値を `FALSE` にするか、このリポジトリ変数を削除する。

Secret、Environment variable、`.env`、workflow 内の `env:`、ローカルシェルの環境変数ではありません。[GitHub の設定変数](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-variables)を `vars.ENABLE_DEV` で読みます。未設定は空文字列となり無効です。GitHub の文字列比較は大文字小文字を区別しないため、`true` も有効ですが、設定例は `TRUE` に統一します。

設定値はソースコードには含めません。fork 先は別リポジトリの設定を使い、保守 CI を有効にする場合は fork 先で設定します。fork 元への PR と、fork 内の push / PR は実行先が異なります。実行先で `vars.ENABLE_DEV` が取得できなければ安全にスキップします。組織の変数にも同名の `ENABLE_DEV=TRUE` がある場合は継承されるため、執筆用の fork ではリポジトリ変数を `FALSE` にすると明示的に無効化できます。

| 処理 | `ENABLE_DEV` 未設定 / `FALSE` | `TRUE` |
| --- | --- | --- |
| Node.js 24 系のコード lint・型検査・Node/Python 回帰テスト | スキップ | 実行 |
| EPUB の追加リーダー／ストレス描画・Docker 互換ビルド試験 | スキップ | 実行 |
| EPUB VRT smoke | スキップ | 実行 |
| PR の PDF / EPUB VRT と信頼済みレポーター | スキップ | `vrt` ラベルなど既存条件を満たす場合に実行 |
| 原稿 textlint・PDF/印刷 PDF/EPUB ビルドと形式検証 | 継続 | 継続 |
| 成果物・リリース・PR 通知・closed PR の成果物清掃 | 継続 | 継続 |

原稿 textlint は引き続き PR で結果を通知し、指摘だけでは出版ビルドを失敗させません。保守ジョブは job の `if` でランナー起動前にスキップするため、uv・ShellCheck・追加リーダーなども準備しません。main の出版ビルドは保守テストのスキップを許可しますが、保守 CI 有効時の失敗・キャンセル・予期しないスキップでは出版しません。保守テストを無効化しても、本文や設定の誤りによる通常ビルドの失敗まで隠すことはありません。

ローカルの `npm test`・`npm run lint:code`・`npm run typecheck`・`npm run test:vrt` は従来どおり明示的に実行できます。この設定では無効化しません。

### CodeQL と Dependabot は別に設定する

これらは GitHub 側のサービス設定であり、`ENABLE_DEV` だけでは停止しません。このテンプレートの workflow に CodeQL 定義はありません。

- **CodeQL default setup**: 有効な場合は **Settings → Advanced Security → CodeQL analysis** のメニューから **Disable CodeQL** で停止できます。再開は **Set up → Default** です。停止すると脆弱性のコード解析が行われなくなります。組織のポリシーで変更できない場合は管理者へ確認してください。[公式の設定説明](https://docs.github.com/en/code-security/reference/code-scanning/troubleshoot-analysis-errors/results-different-than-expected)
- **Dependabot version updates**: `.github/dependabot.yml` の npm / uv 更新は Actions の `vars` 条件を使えません。[fork では設定ファイルがあっても自動で有効にならない](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/configure-version-updates)ため、執筆専用なら有効化は不要です。有効化済みのリポジトリで更新 PR を止める場合は、同ファイルの対象 ecosystem に `open-pull-requests-limit: 0` を追加します。再開はその行を削除します。[この指定はセキュリティ更新を無効にしません](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference#open-pull-requests-limit)。脆弱性アラートも別設定です。

保守元では依存更新とセキュリティ検査を継続することを推奨します。Actions 全体を無効にすると通常の執筆ビルドや成果物も停止するため、保守だけを止める目的では使いません。

### Node.js の実行環境

プロジェクトの実行環境は Node.js 24 系に統一します。CI は `node-version: '24'`、Docker は `node:24-bookworm-slim` / `node:24-trixie-slim` を使い、24 系の最新パッチを取り込みます。複数系列のテストマトリクスは設けません。通常・印刷用 PDF、EPUB、追加描画、VRT、型検査、lint、回帰テストを同じ系列で実行します。ローカルでも 24 系の最新パッチを使ってください。

`actions/checkout`・`actions/setup-node`・`actions/github-script` などの Action 本体は、それぞれが内蔵する Node で動きます。`setup-node` が切り替えるのは後続の `run` コマンド用 Node であり、Action 内蔵の実行環境は変えません。VRT の信頼済みレポーターや成果物通知・清掃に使う `github-script@v9` も Node.js 24 を使います。Action の内部ランタイムを揃えるために旧版へ戻したり、書き込み権限を持つジョブへ npm 依存の導入を追加したりしません。

CI のホスト側 npm 依存は共通 Action `.github/actions/npm-dependencies` で準備します。従来の npm ダウンロードキャッシュに加え、OS・CPU アーキテクチャ・Node.js/npm の実バージョン・`package.json`・`package-lock.json`・`.npmrc` が一致する `node_modules` を復元します。完全一致した場合のみ `npm ci` を省略し、不一致の場合は `npm ci --prefer-offline --no-audit --no-fund` を実行して直後に保存します。Playwright のブラウザーと OS 依存のインストール、型検査・テスト・ビルドはキャッシュの有無にかかわらず従来どおり実行します。Docker 内の依存ツリーとは共有しません。

### ランナーの選び方

原則 `ubuntu-slim` を使います。通常ビルド、コード lint・テスト、`test-vrt`、通知・清掃は slim です。[slim は 1 CPU の非特権コンテナーで、実行上限は 15 分](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#single-cpu-runners)のため、これらの `timeout-minutes` も 15 以下にします。通常の出版ビルドと `test-vrt` は共通の apt-fast キャッシュを使います。同じ Ubuntu・CPU アーキテクチャ・用途の最新キャッシュを復元し、署名済みの最新 APT インデックスに対して SHA-256 を照合します。各インストールで要求した deb のハッシュをキャッシュヒット分も含めて記録し、すべての OS 依存のインストールが成功した直後に、その和集合だけを保存します。保存キーはソート・重複除去したハッシュ一覧の SHA-256 で、復元したキーと同じならアップロードを省略します。要求のない旧版 deb は保存前に削除し、APT が何も要求しなかった場合は空のキャッシュを保存しません。ローカルの `scripts/setup.sh` の既定は `apt-get` です。

例外は Docker を使う `docker-build`（`ubuntu-latest`）と変更前後比較の `visual-regression`（`ubuntu-24.04`）です。slim は Docker-in-Docker に対応しないため、フル VM を維持します。長い原稿で通常ビルドや追加描画が 15 分を超える場合は、そのジョブだけフル VM へ変更してください。設定するタイムアウトだけを延長しても slim の上限は延びません。

## テンプレート本体を変更する

Node.js の回帰テストを実行し、PDF・EPUB の生成と検証を確認します。全形式のビルドには README に記載した印刷用ツールと EPUBCheck が必要です。

```sh
npm test
npm run build:all
npm run check:pdf -- output/pdf/book.pdf output/pdf/book_print.pdf
npm run check:epub
```

`npm run lint` は原稿の日本語校正です。コードブロック（Mermaid を含む）とブロック数式は対象外で、出版システムのコードを検査するコマンドではありません。

## scripts の構成

- `scripts/epub/`: EPUB の生成・検証・描画と、表示確認用の `fixtures/`。
- `scripts/pdf/`: PDF の検証・ページ画像化。
- `scripts/vrt/`: PDF / EPUB の画像比較、比較の実行と結果の集約。
- `scripts/ci/`: PR artifact の通知、VRT 結果の投稿、ワークフローと構成の回帰テスト。
- `scripts/mermaid.ts` と `scripts/setup.sh`: PDF / EPUB 共通の図の処理と環境セットアップ。

ユニットテストは対象のスクリプトと同じディレクトリに置き、`npm test` で `scripts/**/*.test.{js,ts}` をまとめて実行します。公開している npm コマンドは変わりません。

## scripts のコードを検査する

`npm run lint:code` は `scripts/` 配下の実装コードと既存テストコードを検査します。JavaScript / TypeScript は ESLint、シェルは ShellCheck を使います。独自のファイル探索やワークフロー解析は行いません。自動整形・修正もしません。

[uv の公式手順](https://docs.astral.sh/uv/getting-started/installation/)で uv 0.13.4 以上を導入し、`npm ci` の後に実行します。Linux・macOS・WSL・Windows PowerShell で同じコマンドを使えます。

```sh
npm run lint:code
npm run typecheck
```

Python は `.python-version` の 3.12 系、ShellCheck と PyMuPDF は `pyproject.toml` と `uv.lock` で管理します。npm の検証コマンドは `uv run --locked` を使い、必要な Python と依存関係を `.venv/` に自動で準備します。仮想環境を手動で有効にする必要はありません。

開発用の依存関係をまとめて準備する場合は `uv sync --locked` を使います。`lint` グループが ShellCheck、`vrt` グループが MuPDF 描画用です。依存を更新するときは `pyproject.toml` の変更後に `uv lock` を実行し、両ファイルをコミットしてください。CI は lockfile の不整合で失敗し、自動では更新しません。Dependabot の Python 依存更新にも `vrt` ラベルを付けて描画を検証します。

通常の PDF・EPUB ビルドには uv は不要です。`.venv/` はコミットしません。

- `lint:js`: ESLint が `scripts/` の `.js` / `.mjs` / `.cjs` / `.ts` を検査します。`*.test.ts`・`*.integration.ts` と、JavaScript の同名テストも含めます。lint 自体の動作確認テストは追加しません。`scripts/epub/fixtures/` の例と、`scripts/` 内の依存関係・生成物は除外します。
- `lint:shell`: `scripts/setup.sh`・`scripts/ci/install-apt-fast.sh`・`scripts/ci/install-playwright-deps.sh`・`scripts/pdf/render-pdf-pages.sh`・`scripts/vrt/run-epub-vrt.sh` を ShellCheck に直接渡します。シェルを追加したら、このコマンドの対象にも追加してください。Windows でもワイルドカード展開に依存しません。
- ルートの設定 JS・CSS、JSON・YAML、CI 内の埋め込みコード、Python は対象外です。原稿・文書・コード例・素材・生成物も対象にしません。Ruff は不要です。

TypeScript は `scripts/tsconfig.json` の strict / noEmit で実装とテストを検査します。移行中の JavaScript やルート設定は型検査の対象にしません。実行は tsx に任せ、事前コンパイルやグローバルインストールは不要です。型検査と実行テストは別々に維持します。TypeScript 7 の `tsc` は `@typescript/native`（npm alias）を使用します。`typescript-eslint` が従来のコンパイラ API を必要とするため、`typescript` は公式の互換パッケージ `@typescript/typescript6` にエイリアスします。これにより型検査は TypeScript 7、ESLint は TypeScript 6 を使用し、peer dependency のチェックも有効なままです。ルートの Vivliostyle 設定は編集しやすい JavaScript のまま維持します。`scripts/` の JavaScript は tsx を登録する `register-typescript.js` だけです。設定はこの共通入口を読み込んだ後、`await import()` で TypeScript 実装を直接読み込みます。個別の JS ラッパーは置きません。静的な TS import はローダー登録前に解決されるため使いません。`npx vivliostyle` に追加のローダー指定は不要で、Node.js 24 で同じ実装・モジュールキャッシュを共有します。

書き込み権限を持つVRTレポーターだけは、`actions/github-script@v9` のNode.js 24による型除去でヘルパーを直接読み込みます。信頼済みのworkflow SHAからscriptsだけを取得し、npm installやtsxを必要としない境界を維持します。TypeScriptは型除去可能な構文に制限し、この依存なし読み込みも回帰テストで検証します。

PR と main の CI は `ENABLE_DEV=TRUE` の場合に Node.js 24 系の `typecheck`・`lint:code`・回帰テストを実行します。ビルド・EPUB 描画・既存回帰テストは別に維持します。原稿校正の `npm run lint` は任意の別機能です。

## 依存関係のセキュリティ更新

`package.json` の対象範囲付き overrides は、影響する系列の `glob` を 14.0.3、`minimatch` を 11.0.4 に固定しています。対応する advisory は [glob の走査キャンセル不備](https://github.com/advisories/GHSA-3g3m-2fjr-6pw4) と [minimatch のパターン展開による DoS](https://github.com/advisories/GHSA-g3hv-75wg-m249) です。上流の依存指定が修正版を採用したら、overrides を外せるか確認してください。

以前対応していた Node.js 22.13.0 に同梱される npm 10.9.2 の Arborist は、overrides の対象範囲を置換後の `edge.spec` でも再評価します（npm 11.9.0 は置換前の `edge.rawSpec` を使います）。修正版が範囲外だと一部の依存で override が外れ、`npm ci` が lockfile 不整合になります。このため範囲の上限には固定先の 14.0.3 / 11.0.4 も含めています。脆弱性の影響範囲が広がったという意味ではなく、glob 7 と minimatch 3 / 5 は引き続き対象外です。

2026-11-04 更新の GitHub advisory は minimatch の影響範囲を `>=7.0.0 <11.0.1` に限定しています。このため `readdir-glob` の minimatch 5.1.9 と、`shelljs` の glob 7 経由の minimatch 3.1.5 は維持しています。旧 API を壊す一括更新や監査の抑制は行いません。更新後の npm audit は 0 件です。新しい advisory が出た場合は再評価してください。

PyMuPDF は 2.1 に更新しています。[CVE-2026-3029](https://github.com/advisories/GHSA-cxqh-p2w9-fmr7) の修正だけでなく、[公式変更履歴](https://pymupdf.readthedocs.io/en/latest/changes.html) が 2.0 での修正を示す CVE-2026-82035 も含めるためです。どちらも CLI のファイル抽出に関する問題で、このリポジトリの描画スクリプトはその機能を呼び出しません。描画エンジンも更新されるため、依存更新時は既存の EPUB VRT を実行します。

## EPUB の生成と表示を確認する

メタデータ・章順・表紙は `vivliostyle.config.js`、EPUB の出力設定は `vivliostyle.epub.config.js`、本文の体裁は `epub.css`、表紙の体裁は `epub-cover.css` で調整します。

- PDF・EPUB 共通の `scripts/mermaid.ts` は Playwright の Chromium で Mermaid 図を画像化します。README の初期インストールで導入済みなら、EPUB 用に入れ直す必要はありません。
- 表紙・裏表紙の SVG はビルド時に PNG へ変換します。編集するのは `assets/front-cover.svg`・`assets/back-cover.svg` などの元画像です。
- 数式は MathJax の TeX 字体を使った SVG に変換し、上付き文字・分数・根号・複数行の配置を保持します。長い単純な数式は演算子の位置で折り返せます。
- 本文用の Noto Sans JP、コード用の Noto Sans Mono と配色 CSS を同梱し、注釈は章末に表示します。読書時の数式表示には JavaScript や外部サービスへの接続は不要です。

生成される `assets/epub-generated/`・`output/`・`.vivliostyle/` と、依存関係の `node_modules/` は編集・コミットしません。

`npm run check:epub` は既定の EPUB を公式 EPUBCheck で検証し、エラーがあれば失敗します。別のファイルは `npm run check:epub -- path/to/book.epub` のように指定します。CI と `build:docker` は EPUBCheck を自動導入します。

### 全ページを画像で確認する

EPUB.js と Playwright で幅 600px・360px の全ページ画像と `report.json` を出力します。画像の読み込み失敗や、コード・数式のはみ出しなどを確認できます。Chromium は初期セットアップのものを使います。

```sh
npm run build:epub
npm run check:epub
npm run check:epub:render -- output/epub/book.epub output/epub-render
```

Linux / WSL で Chromium の OS 依存ライブラリが不足する場合は、`npx playwright install --with-deps chromium-headless-shell` を実行します。

WebKit でも確認する場合だけ、追加のブラウザーを導入します。

```sh
npx playwright install --with-deps webkit
npm run check:epub:render -- output/epub/book.epub output/epub-render-webkit --browser=webkit
```

MuPDF でも確認する場合は、uv を導入して次を実行します。PyMuPDF は lockfile のバージョンが自動で使われます。

```sh
npm run test:python
npm run check:epub:mupdf -- output/epub/book.epub output/epub-mupdf
```

これらは実機の読書アプリそのものの検証ではありません。EPUB は画面や文字サイズで本文が流れる形式で、数式・SVG・表・コード・フォント・CSS の表示にはリーダーごとの差があります。出力画像を目視確認し、配布前は対象リーダーでも目次・日本語・図表・数式を確認してください。

## PDF / EPUB のビジュアル回帰テスト

PDF は変更前後の PDF 同士、EPUB は変更前後の EPUB 同士を比較します。

保守 CI を有効にして PR に `vrt` ラベルを付けると、既存の PDF 比較と EPUB 比較を実行します。
ラベル付き PR の更新でも再実行します。他のラベルの追加では開始も実行中の比較のキャンセルもしません。
比較元は PR の base と head の merge-base です。それぞれのソースと lockfile で出版物を生成し、
EPUB の描画だけは head 側の同じスクリプト・依存関係・同じコンテナーで両方を処理します。

- EPUB.js 0.3.93 + lockfile の Playwright Chromium / WebKit: 600 × 780px と 360 × 780px、device scale factor 1。
- PyMuPDF 2.1 同梱の MuPDF（実際の両バージョンは report.json に記録）: 420 × 595pt と 240 × 595pt、font size 11pt、scale 2。
- ImageMagick で sRGB に正規化した AE 比較を行い、色差の fuzz 4%、各ページ 100 pixels 以下を許容します。異なるリーダー同士は比較しません。
- 完了レポート、リーダーバージョン、全ページ、PNG の実寸を検証します。ページ数変更は差分です。
  比較元に EPUB ビルド機能がない、描画が途中で止まった、画像が欠けた場合は失敗であり「差分なし」にはなりません。
  本文依存のはみ出し・コード配色の診断は描画レポートに残しますが、VRT は本文内容を固定する検査ではありません。

失敗時の画像 artifact に PDF と EPUB の before / after / diff、各リーダーの描画レポートを保存します。
EPUB の画像は `epub/{before,after,diff}/{chromium,webkit,mupdf}/{幅}x{高さ}/` にあります。
保持期間は 7 日、既存の PR artifact 削除規則も維持します。
コメント投稿は引き続き default branch の信頼済み reporter だけが行い、PR の実行には書き込み権限を付与しません。
workflow 名とコメント識別子は互換性のため旧 PDF 名を維持します。新しい EPUB のコメント表示対応は reporter の main へのマージ後に有効です。

PR の `test-vrt` ジョブは `ENABLE_DEV=TRUE` で通常の `test` が成功した場合にだけ動きます。`vrt` ラベルは不要で、main への push では実行しません。原稿とは独立した小さな EPUB を実際に Chromium・WebKit・MuPDF で描画し、
同一内容が成功すること、24px の検証用テキストの文字色を黒から赤へ意図的に変更した EPUB が画像差分で失敗することを確認します。
ローカルで実行する場合は uv、ImageMagick、Playwright の Chromium / WebKit を用意し、
`npm run test:vrt` を実行してください。CI の EPUB 比較コンテナーも同じ lockfile を使い、
ホストの `.venv/` と混ざらない一時環境で両方の EPUB を描画します。
