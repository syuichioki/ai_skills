# ai_skills

![Platform: Windows 10/11 x64](https://img.shields.io/badge/platform-Windows%2010%2F11%20x64-0078D4?logo=windows&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

**Windows x64（Windows 10 バージョン 1809 以降または Windows 11）** 環境で **Codex / Cursor / Antigravity** のスキル、MCP 開発ツール（Serena / Context Mode / Context7 / CodeGraph / Browser Reader）、および外部 AI ピアレビュー（WPF 進捗ビューア付き）を一元管理するローカルツールセットです。

> A Windows x64 (Windows 10 1809+ or Windows 11) toolkit for managing skills, MCP integrations (Serena, Context Mode, Context7, CodeGraph, Browser Reader), and external AI peer reviews with a live WPF progress viewer across Codex, Cursor, and Antigravity. Personal toolkit shared as-is; issues are open (no guarantee of response or fix), while external pull requests are not accepted (feel free to fork under the MIT License).

## 利用前の注意・免責

- **Windows x64 専用（Windows 10 バージョン 1809 以降または Windows 11）**です。32 ビット版 Windows、Windows 7 / 8 / 8.1、Linux / macOS には対応していません（動作検証も行っていません）。
- **個人および知人向け共有**を目的とした公開リポジトリであり、**現状有姿（AS-IS）・無保証**で提供しています（詳細は [LICENSE](LICENSE) を参照）。
- **外部からの Pull Request および個別サポートは受け付けていません**。バグ報告や要望などは GitHub Issues から投稿できますが、返信や対応の保証はありません。変更やカスタマイズが必要な場合は、MIT License の範囲でご自身で **Fork** してご利用ください（[CONTRIBUTING.md](CONTRIBUTING.md)）。
- 連携する外部 AI CLI や MCP サーバーの仕様変更・バージョン差異により、期待どおり動作しない場合があります。導入時は自動でバックアップを作成しますが、必要に応じて `-WhatIf` や `-SkipBootstrap` を併用してください。

## 目次

- [クイックスタート](#クイックスタート)
- [前提環境](#前提環境)
- [収録パッケージ一覧](#収録パッケージ一覧)
- [セットアップと個別管理](#セットアップと個別管理)
  - [一括同期（必須パッケージ）](#一括同期必須パッケージ)
  - [配置先とマージ・バックアップ方針](#配置先とマージバックアップ方針)
  - [Manage-Skills.bat の使い方（対話 UI / CLI）](#manage-skillsbat-の使い方対話-ui--cli)
  - [一括環境更新と自動整備](#一括環境更新と自動整備)
- [主要機能ガイド](#主要機能ガイド)
  - [外部 AI レビュー](#外部-ai-レビュー)
  - [WPF スキル群と Modern Web Guidance](#wpf-スキル群と-modern-web-guidance)
  - [MCP 開発ツール](#mcp-開発ツール)
  - [Browser Reader（任意導入）](#browser-reader任意導入)
- [セキュリティと権限](#セキュリティと権限)
- [開発とテスト](#開発とテスト)
- [サードパーティ帰属（Attribution）](#サードパーティ帰属attribution)
- [関連ドキュメント・ライセンス](#関連ドキュメントライセンス)

## クイックスタート

```powershell
git clone https://github.com/syuichioki/ai_skills.git
cd ai_skills
```

最短導入手順（2 ステップ）:

1. 初回導入は `Manage-Skills.bat`、更新は `Update-AiEnvironment.bat` をダブルクリックで実行する
   - `Manage-Skills.bat` の対話画面では、左右矢印キー（`←` / `→`）で対象 AI（Codex / Cursor / Antigravity）を切り替えてパッケージを選び、`Enter` で反映できます（詳細は [Manage-Skills.bat の使い方（対話 UI / CLI）](#manage-skillsbat-の使い方対話-ui--cli)）。
   - 起動中の AI アプリ（Antigravity / Cursor / Codex のデスクトップアプリ本体）が検出された場合は、**事前確認のうえ終了し、完了後に終了したデスクトップアプリのみ自動で再起動**できます（ファイルロック防止のため。事前に手動で閉じておいても構いません）。
2. 最後に画面へ表示された「**最後に手動で行うこと（該当分のみ）**」だけ実施する（表示が無ければ完了）

## 前提環境

| 項目 | 要件・備考 |
|---|---|
| OS | Windows 10（バージョン 1809 以降）または Windows 11 の x64 版（winget / .NET 10 / PowerShell 7 / Node.js 24 の要件上、Windows 8.1 以前は非対応） |
| PowerShell | Windows PowerShell 5.1 または PowerShell 7（外部 AI レビュー実行には PowerShell 7 必須） |
| Git | 必須（`mcp.serena` 導入時は自動導入対象） |
| .NET | .NET 10 以降の SDK および Windows Desktop Runtime（外部 AI レビュー CLI / WPF 進捗ビューア用） |
| Node.js | `mcp.context-mode` v2.2 以降は **24.15.0 以上**、`mcp.codegraph` / `codex.modern-web-guidance` は **22.0.0 以上** |
| パッケージ管理 | winget（App Installer） |

### winget が無い場合

Node.js / Git の自動導入には winget（App Installer）が必要です。

- Microsoft Store: `ms-windows-store://pdp/?productid=9NBLGGH4NNS1`
- Web: https://apps.microsoft.com/detail/9nblggh4nns1

`uv` だけは winget 失敗時に Astral の公式 PowerShell インストーラへフォールバックします。

## 収録パッケージ一覧

カタログ（[scripts/SkillCatalog.psd1](scripts/SkillCatalog.psd1)）に登録されている全 13 パッケージは以下のとおりです。共有資材は選択したパッケージの依存項目として自動処理されます。

| Package ID | 対象 AI | 種別 | 概要 | 主な前提・備考 |
|---|---|---|---|---|
| `codex.wpf-app-design` | Codex | 必須 | WPF アプリの設計・基盤構築 | なし |
| `codex.wpf-polish` | Codex | 必須 | WPF 画面の UI 改善・レビュー | なし |
| `codex.wpf-polish.visual-check` | Codex | 任意 | WPF 画面の実表示を確認するアドオン | `codex.wpf-polish` 依存 |
| `codex.modern-web-guidance` | Codex | 任意 | HTML・CSS・ブラウザー API の設計ガイド | Node.js 22.0.0 以上 |
| `cursor.wpf-app-design` | Cursor | 必須 | WPF アプリの設計・基盤構築 | なし |
| `cursor.wpf-polish` | Cursor | 必須 | WPF 画面の UI 改善・レビュー | なし |
| `cursor.wpf-polish.visual-check` | Cursor | 任意 | WPF 画面の実表示を確認するアドオン | `cursor.wpf-polish` 依存 |
| `mcp.serena` | Codex / Cursor / Antigravity | 必須 | Serena MCP 統合（セマンティックなコード調査・編集） | `uv`、`git` |
| `mcp.context-mode` | Codex / Cursor / Antigravity | 必須 | Context Mode MCP 統合（大量出力・複数ファイルの解析） | Node.js 24.15.0 以上、`context-mode` |
| `mcp.context7` | Codex / Cursor / Antigravity | 必須 | Context7 Remote HTTP MCP 統合（外部ライブラリ最新文書） | なし（`https://mcp.context7.com/mcp` 接続） |
| `mcp.codegraph` | Codex / Cursor / Antigravity | 必須 | CodeGraph MCP 統合（呼出関係・影響範囲の解析） | Node.js 22.0.0 以上、`@colbymchenry/codegraph` |
| `mcp.browser-reader` | Codex / Cursor / Antigravity | 任意 | 実ブラウザ経由の読み取り専用ページ読取・DOM 調査 | Node.js LTS、Google Chrome または Microsoft Edge |
| `ai.peer-review` | Codex / Cursor / Antigravity | 任意 | 選んだ別 AI に作業中の差分をレビュー依頼 | PowerShell 7、Git、.NET 10 以降の SDK / Desktop Runtime、依頼先 CLI |

## セットアップと個別管理

### 一括同期（必須パッケージ）

次の同期スクリプトは、カタログ上の**必須パッケージ**（WPF・MCP）を利用者プロファイルへ配置します。MCP パッケージを含むため、不足している `uv` / Node.js / Git などは winget（必要に応じて npm）で自動導入されます。任意パッケージ（`ai.peer-review` / `mcp.browser-reader` / `codex.modern-web-guidance` / WPF 視覚確認アドオン）を導入したい場合は後述の `Manage-Skills.ps1` を使用し、`-SkipBootstrap` を付けると前提導入も避けられます（`ai.peer-review` 導入時には `AiRunner.Cli` / `AiRunner.Progress` も自動ビルド・配置されます）。

```powershell
.\scripts\Copy-CodexSkills.ps1
```

### 配置先とマージ・バックアップ方針

配置先の例:

- `%USERPROFILE%\.codex\skills\wpf-*` / `serena` / `context-mode` / `context7` / `codegraph`
- `%USERPROFILE%\.ai-skills\ai-runner`（`ai.peer-review` 導入時）
- `%USERPROFILE%\.codex\AGENTS.md` 内の共通・WPF・MCP ルーティングブロック
- `config/AGENTS.common.md` を元にした共通 AGENTS ルーティングブロック（Codex / Cursor 双方）
- `%USERPROFILE%\.codex\config.toml` 内の管理対象 `mcp_servers.*`（キー単位マージ）
- `%USERPROFILE%\.cursor\AGENTS.md` / `skills\` / `rules\`
- `%USERPROFILE%\.cursor\mcp.json` / `hooks.json`（キー単位マージ）
- `%USERPROFILE%\.gemini\config\skills\serena` / `context-mode` / `context7` / `codegraph`
- `%USERPROFILE%\.gemini\config\mcp_config.json` 内の管理対象 `mcpServers.*`（キー単位マージ）
- `%USERPROFILE%\.gemini\GEMINI.md` 内の管理対象 MCP 利用規則（マーカー単位マージ）

既存の同名 Skill、Cursor ルール、ツールは同期前に `%USERPROFILE%\.codex\backups\ai_skills\` へ退避します。Codex と Cursor のグローバル `AGENTS.md` および MCP 設定は全体を上書きせず、管理ブロック / 管理キーだけを追加または更新します。

共通エージェント方針は [config/AGENTS.common.md](config/AGENTS.common.md) で英語管理し、インストーラが `%USERPROFILE%\.codex\AGENTS.md` と `%USERPROFILE%\.cursor\AGENTS.md` の共通管理ブロックへ反映します。指示文は英語、ユーザー向け回答・作業報告・レビュー結果は日本語です。WPF や各 MCP の実行詳細はそれぞれのツール固有ブロックで管理します。

管理状態は、AGENTS の管理ブロックをマーカーと正規化ハッシュで、Skill 本体と Cursor の `.mdc` をファイル構成と SHA-256 で、MCP JSON / TOML を管理キー単位で判定します。手編集や破損が検出された対象は通常操作を停止し、内容を確認したうえで明示的に `-Force` を指定した場合だけ置換・削除します。バックアップは既定で `%USERPROFILE%\.codex\backups\ai_skills\` に作成され、不要な場合だけ `-NoBackup` を指定します。

### Manage-Skills.bat の使い方（対話 UI / CLI）

#### 起動方法

エクスプローラーからリポジトリ直下の **`Manage-Skills.bat`** をダブルクリックするか、ターミナルから引数なしで実行すると、対話画面（Skill Manager）が起動します。

`Manage-Skills.bat` は内部で PowerShell 7（`pwsh.exe`）を優先して使用し、未導入環境では Windows PowerShell 5.1 へ自動でフォールバックしながら `-ExecutionPolicy Bypass` 付きで `scripts\Manage-Skills.ps1` を起動します。

```powershell
# 対話画面を起動（バッチ / PowerShell どちらでも可）
.\Manage-Skills.bat
.\scripts\Manage-Skills.ps1

# 初期表示の対象 AI を指定して対話画面を起動
.\Manage-Skills.bat -Target Antigravity
```

#### 基本の操作手順（対話画面）

1. **左右矢印キー（`←` / `→`）で対象 AI を移動・切り替え**します（`Codex` / `Cursor` / `Antigravity` を循環切替、画面上部に `AI: < Codex >` のように表示）。別の AI へ移動しても、それまでに選択した変更マークは保持されます。
2. **上下矢印キー（`↑` / `↓`）** でパッケージ一覧を移動し、**`Space`** で希望状態（導入／維持 `[*]`・削除／未導入 `[ ]`）を切り替えます（導入済みは最初から `[*]`）。必要に応じて **`R`** で再導入マーク（`[R]`）、**`I`** でパッケージ説明を確認します。
3. **`Enter`** を押すと、変更のある全 AI 分の差分（変更概要・対象パッケージ・依存項目）がまとめて表示されます。`外部AIレビュー` の導入／再導入を含む場合は、この直後に依頼先 AI を選択します。その後、確認プロンプト（`Execute for ...? [y/N]`）で `y` を入力すると処理が始まり、不足している前提（winget / npm 等の導入手段）がある場合は実行中に表示されて導入されます（`-SkipBootstrap` 指定時を除く）。

#### キー操作一覧

| キー | 操作 |
|---|---|
| `←` / `→`（左右矢印キー） | 対象 AI（`Codex` / `Cursor` / `Antigravity`）を左右に移動・切り替え（他 AI の選択状態は保持） |
| `↑` / `↓`（上下矢印キー） | 一覧を移動 |
| `Space` | 希望状態（導入／維持 `[*]`・削除／未導入 `[ ]`）を切り替え（導入済みは最初から `[*]`） |
| `R` | 再導入マーク（`[R]`）を切り替え |
| `I` | パッケージ説明（Unix 風テキストウィンドウ。ウィンドウ内は `↑` / `↓` / `PageUp` / `PageDown` でスクロール、`Esc` または `I` で閉じる） |
| `Enter` | 変更のある全 AI の差分を確認し、`y` で一括実行 |
| `Q` | 終了 |

#### CLI での個別実行（自動化向け）

自動化や確認画面を使わない場合は、カタログの Package ID を `-SkillId` で指定します。

> **注意:** `Manage-Skills.bat` 経由（`-File ... %*`）ではカンマ区切りの複数 `-SkillId` が配列ではなく単一文字列として渡されるため、複数 `-SkillId` を指定する CLI 自動化には `.\Manage-Skills.bat` ではなく `.\scripts\Manage-Skills.ps1` を使用してください。

```powershell
.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId codex.wpf-polish

.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId mcp.serena,mcp.codegraph

.\scripts\Manage-Skills.ps1 `
  -Action Uninstall -SkillId cursor.wpf-app-design -WhatIf

.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId mcp.serena,mcp.context-mode,mcp.context7,mcp.codegraph `
  -Target Antigravity
```

`-SkipBootstrap` を付けると、不足前提があっても winget / npm による自動導入を行いません（上級者・CI 用）。

#### 起動中 AI アプリの事前確認・終了・自動再起動

`Manage-Skills.bat`（`Manage-Skills.ps1`）、`Update-AiEnvironment.bat`（`Update-AiEnvironment.ps1`）、`Copy-CodexSkills.ps1` では、開始前に変更対象となる起動中の AI アプリ本体（Antigravity / Antigravity IDE / Cursor / Codex のデスクトップアプリ）を検出すると、日本語で確認メッセージを表示します。

- `Y`（終了して続行）を選ぶと、穏やかな終了を試み、残存している本体プロセスは自動で強制終了します。処理完了後は、**閉じる対象になり実際に終了したデスクトップアプリのみ自動で再起動**します。
- `S`（終了せず続行）を選ぶと、プロセスに触れずそのまま続行します。
- `C`（中止／既定）を選ぶと、何も変更せずに処理を終了します。
- 誤終了を避けるため、実行中の CLI や子プロセス（`node.exe` / `python.exe` 等）の個別終了は行いません。ファイルロックが残った場合は既存の警告・最終チェックリストへ残件表示します。
- 現在のスクリプトを実行している親アプリ（例: Antigravity / Cursor 内の統合ターミナルから実行した場合の親アプリ）は、安全のため自動終了対象から除外して警告表示します。
- `-CloseRunningApps`: 非対話実行時に確認なしで対象アプリを終了・再起動します。
- `-SkipCloseApps`: 起動中アプリの検出・終了確認そのものをスキップします。

### 一括環境更新と自動整備

`Manage-Skills.ps1` の `Install` / `Reinstall` には以下の自動整備が組み込まれています（`-WhatIf` では計画表示のみ、`-NonInteractive` では UAC 昇格ポップアップを抑止します）。

- **Node.js バージョン検証・昇格**: `context-mode`（`>= 24.15.0`）、`codegraph` / `modern-web-guidance`（`>= 22.0.0`）の不足バージョンを検出し、`nvm`（導入・切替）または `winget` で自動更新
- **Reinstall 時の CLI 最新化**: `context-mode`、`@colbymchenry/codegraph`、`uv`（＋ `serena-agent`）を自動更新（稼働中プロセスによるファイルロック時は強制終了せず警告として残件表示）
- **旧 Cursor フック自動除去**: `mcp.context-mode` 導入・再導入時に `.cursor/hooks.json` から廃止済みの `context-mode hook cursor` を自動削除
- **Codex CodeGraph フック自動追加**: `mcp.codegraph` 導入・再導入時に `.codex/hooks.json` へ `codegraph.cmd prompt-hook`（`UserPromptSubmit`）を冪等に追加（初回のみターミナルから Codex CLI（`codex`）を起動して `/hooks` で承認が必要。承認状態は `~/.codex/config.toml` 経由でアプリ版にも反映）
- **MCP 平文シークレット自動保護（Cursor / Codex / Antigravity）**: GitHub PAT 全種（`ghp_` / `github_pat_` / `gho_` / `ghu_` / `ghs_` / `ghr_`）および Context7 キー（`ctx7sk-*`）を検出し、値を表示せずユーザー環境変数へ退避。クライアント仕様に合わせて Cursor は `${env:...}`、Codex は `bearer_token_env_var` / `env_http_headers` / `env_vars`、Antigravity stdio `env` はキー削除へ変換します（Antigravity HTTP `headers` は `${env:...}` 非対応のため非破壊で警告のみ）。さらに汎用 API キーを含む平文シークレットを検出した 3 ファイルは永続バックアップへコピーしません。
- **Context Mode Codex セットアップ連携**: 実プロファイルかつ Node.js `>= 24.15.0` のとき、`context-mode setup --yes --agents codex` を実行して接続・フックを検証

他の PC への展開や日常の一括更新には、ルートの **`Update-AiEnvironment.bat`**（または `.\scripts\Update-AiEnvironment.ps1`）を実行できます。Node.js 24 確認、CLI / MCP / Skill 一括更新、導入済みパッケージ自動再同期、CodeGraph 索引同期、ヘルスチェックまでを 1 コマンドで行います。

```powershell
# ドライラン確認
.\scripts\Update-AiEnvironment.ps1 -WhatIf

# 実行（バッチからも実行可）
.\Update-AiEnvironment.bat
```

導入・更新後の確認手順:

1. Codex / Cursor / Antigravity を再起動する
2. Cursor または Antigravity の MCP 管理画面で `serena` / `context-mode` / `context7` / `codegraph` の接続を確認する
3. Codex で新しいフックを追加した場合は、ターミナルで Codex CLI（`codex`）を起動して `/hooks` を実行し承認する（`/hooks` は CLI 専用コマンド。承認後にデスクトップアプリを再起動すると反映）
4. Context Mode と CodeGraph は、各 Skill に記載された操作手順で初期化・状態確認する

## 主要機能ガイド

> このセクションに記載しているコマンド例は、対話画面（`Manage-Skills.bat`）を使わずに各機能を **CLI から個別に導入・削除する場合のコマンド** です。通常は [Manage-Skills.bat](#manage-skillsbat-の使い方対話-ui--cli) の対話画面から一覧で選択して導入できます。

### 外部 AI レビュー

`Manage-Skills.ps1` で依頼元のアプリに切り替え、`外部AIレビュー` を選択します。Install／Reinstall の確認時に、残り 2 つの AI から依頼先を 1 つ選びます。設定はアプリごとに保存され、一覧には現在の依頼先が表示されます。

コマンドで個別に導入する場合:

```powershell
.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId ai.peer-review -Target Codex -Reviewer Cursor
```

レビューするときは Codex で `$ai-peer-review`、Cursor または Antigravity で `/ai-peer-review` を明示的に呼び出します。依頼元は現在のチャットから変更の目的・経緯・制約を要約し、Git 作業ツリーの未コミット差分と一緒に選択済みの AI に渡します。必要に応じてレビュー対象ファイルや比較元コミットを依頼文に含めます。依頼元が指摘を修正した場合は、修正内容と理由を要約に追記して、同じ AI に 1 回だけ再レビューを依頼します。

外部AIレビュー専用セッションは、認証情報の可能性がある差分・ファイル名・要約を検出すると送信前に中止します。MCP は既定で禁止し、通常の開発用 MCP は変更しません。明示的な拒否ルールに非対応の旧 Cursor CLI ではレビューを中止します（対応 CLI または別の依頼先を選択してください）。詳細と制限は [SECURITY.md](SECURITY.md) を参照してください。

Install／Reinstall 時に依頼先の CLI（`codex`、`cursor-agent`／`agent`、または `agy`）がなければ、公式インストーラーで自動導入します。初回認証が必要な場合は認証画面を開き、インストールログにも案内を表示します。`-NonInteractive` ではログに認証コマンドを表示し、`-SkipBootstrap` では CLI の自動導入と認証確認を省略します。

レビューの実行には PowerShell 7、Git、.NET 10 以降の SDK、.NET 10 以降の Windows Desktop Runtime が必要です。実行時は共通の `AiRunner.Cli.exe` と常時最前面の WPF 進捗ビューア（`AiRunner.Progress.exe`）が起動し、Antigravity / Codex / Cursor いずれの実行状況もリアルタイムに表示されます。モデルは依頼先 CLI の設定を使います。Codex のモデルが ChatGPT アカウントで利用できない場合は、同じ認証で CLI 標準のモデルを使って 1 回だけ再試行します。

### WPF スキル群と Modern Web Guidance

WPF 視覚確認アドオンは、対話画面では `wpf-polish` の直下にインデント表示されます。アドオンを選択すると対応する `wpf-polish` も導入計画へ自動的に含まれますが、`wpf-polish` だけを選択してもアドオンは導入されません。通常の全体同期では任意項目として除外されます。

コマンドで個別に導入する場合:

```powershell
.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId codex.wpf-polish.visual-check

.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId cursor.wpf-polish.visual-check
```

Codex 向け Modern Web Guidance は、HTML・CSS・ブラウザー API の設計や互換性を調べるための任意スキルです。公式 CLI（`modern-web-guidance@latest`）の実行には Node.js 22 以上が必要です。CLI を呼び出すシェル内でテレメトリを無効化します。

コマンドで個別に導入する場合:

```powershell
.\scripts\Manage-Skills.ps1 -Action Install -SkillId codex.modern-web-guidance
```

### MCP 開発ツール

| Package ID | 内容 | 自動導入する前提 |
|---|---|---|
| `mcp.serena` | Serena MCP 統合（接続設定 + クライアント別方針 + 操作 Skill） | `uv`（winget `astral-sh.uv`、失敗時は Astral 公式スクリプト）、`git` |
| `mcp.context-mode` | Context Mode MCP 統合（接続設定 + 操作 Skill、v2.2 以降は Cursor フック廃止） | Node.js 24.15.0 以上、`npm i -g context-mode` |
| `mcp.context7` | Context7 Remote HTTP MCP 統合（接続設定 + クライアント別方針 + 操作 Skill） | なし（`https://mcp.context7.com/mcp` へ直接接続） |
| `mcp.codegraph` | CodeGraph MCP 統合（接続設定 + クライアント別方針 + 操作 Skill、v1.6.7 以降は Codex プロンプトフック対応） | Node.js LTS、`npm i -g @colbymchenry/codegraph` |

#### MCP の利用方針

MCP は単一の検索順位ではなく、タスクの種類に応じて利用します。利用可能な場合は積極的に使い、未導入または失敗時はスコープを絞ったローカル手段へフォールバックします。

MCP 統合は、接続設定、利用判断、操作手順を分離して管理します。Codex の接続設定は `%USERPROFILE%\.codex\config.toml`、Cursor の接続設定は `%USERPROFILE%\.cursor\mcp.json`、Antigravity の接続設定は `%USERPROFILE%\.gemini\config\mcp_config.json` へ管理キー単位でマージされます。Antigravity の利用判断は `%USERPROFILE%\.gemini\GEMINI.md` へ共通の MCP 適用ルールと MCP ごとの管理ブロックとして追加され、操作手順は各 MCP の `skills/<mcp>/SKILL.md` で管理します。Antigravity 向けには既存 Codex / Cursor 用の Context Mode hooks を流用しません。イベントと入出力形式が異なるため、MCP 設定・利用規則・操作 Skill までを導入します。

- リポジトリ構造・依存関係・影響範囲: CodeGraph
- シンボル定義・参照・安全なリネーム: Serena
- 大量ファイル・大きなログ・大量出力: Context Mode
- 外部ライブラリ・フレームワーク文書: Context7
- Web 検索: MCP で解決できない場合、公式情報が必要な場合、または明示的に依頼された場合

#### Context7 API キー / OAuth

このリポジトリが配布する Context7 設定は、公式の Remote HTTP MCP エンドポイント（`https://mcp.context7.com/mcp`）に接続します。既定レート制限の匿名利用は API キー不要です。高レート制限のため API キーで認証する場合は、ユーザー環境変数 `CONTEXT7_API_KEY` に設定したうえで各クライアントの HTTP 認証設定（例: Codex の `bearer_token_env_var = "CONTEXT7_API_KEY"` や HTTP ヘッダー）へ反映し、クライアントを再起動してください。キーはリポジトリや設定ファイルに書きません。クライアントに [公式の OAuth 連携](https://context7.com/docs/installation) を設定済みの場合は、クライアントからサインインでき、API キーは不要です。

#### Context Mode（v2.2 以降・Codex hooks）

`context-mode` v2.2 以降は **Node.js 24.15.0 以上が必須**です（旧 Node.js では `ctx_doctor` のみの degraded mode で起動します）。公開ツールは `ctx_execute`（単一ファイルは `file` 引数）・`ctx_batch`・`ctx_index`・`ctx_search` 等に統一されています。また、Cursor 用フック（`context-mode hook cursor`）は廃止されたため、Cursor には MCP（`context-mode server`）と Skill / rule のみを同期します。

Codex では有効化済みの Context Mode プラグインを MCP と hooks の管理元にします。`%USERPROFILE%\.codex\config.toml` で `[features] hooks = true`（環境により `plugin_hooks` も）を確認してください。Codex 向けパッケージ導入では Skill とガイダンスだけを同期します。standalone で運用する場合は `context-mode server --agent codex` と `context-mode hook --agent codex`（`config/mcp/context-mode.codex.*`）を使用します。

### Browser Reader（任意導入）

`mcp.browser-reader` は、Cloudflare 等の人間確認で弾かれたページや、普段使いの Chrome / Edge 上でログイン済み・他拡張適用後の**生きた DOM** を読み取り専用で確認するための任意パッケージです（`Copy-CodexSkills.ps1` の一括同期には含めず、`Manage-Skills.ps1` から個別導入します）。**網羅的・大量のデータ収集には使用せず、特定の 1〜数ページ限定**で利用します。

コマンドで個別に導入・削除する場合:

```powershell
# Antigravity / Codex / Cursor を個別に指定して導入
.\scripts\Manage-Skills.ps1 `
  -Action Install -SkillId mcp.browser-reader -Target Antigravity

# 削除（ブリッジ停止・トークン・拡張ファイルを自動削除）
.\scripts\Manage-Skills.ps1 `
  -Action Uninstall -SkillId mcp.browser-reader -Target Antigravity
```

安全設計の概要:

- クリック・入力・フォーム送信などの操作系ツールを持たない読み取り専用設計
- `127.0.0.1` バインド、256-bit 共有トークン、`Origin` 検証でローカルブリッジを保護
- 初回ドメイン確認バー（自動許可ドメイン登録済みを除く）、未共有タブの非公開、編集可能な既定拒否リスト（一部ドメインのみ）、同時 AI オープンタブ上限（既定 3）

公式 Google Chrome はセキュリティ制約によりローカル拡張のサイレント追加を禁止しているため、**初回導入時のみ**以下の操作が必要です（配置パスはインストール時にクリップボードへ自動コピーされ、認証トークンとポートも `config.local.json` へ自動連携されます）。

1. Chrome（または Edge）で `chrome://extensions/`（`edge://extensions/`）を開く
2. 右上の「デベロッパー モード」を ON にする
3. 「パッケージ化されていない拡張機能を読み込む」を押して `%USERPROFILE%\.ai-skills\browser-reader\extension` を選択する

更新（Reinstall）時はファイルが上書きされるため、Chrome 側で「再読み込み」を押すだけで反映されます。

## セキュリティと権限

本ツールはローカル設定ファイルへのマージ、読み取り専用の外部 AI レビュー、およびローカルブリッジ経由のブラウザ読取を扱います。利用上の注意や信頼モデルの詳細は [SECURITY.md](SECURITY.md) を参照してください。

- Browser Reader は読み取り専用・`127.0.0.1` + 共有トークン + `Origin` 検証・ドメイン許可制で保護されます。
- API キーやアクセストークンはリポジトリや設定ファイルへ直接書き込まないでください（Cursor / Codex / Antigravity の MCP 設定内の平文 GitHub PAT・Context7 キーは自動退避し、汎用 API キー含む平文入り設定の永続バックアップを抑止します）。

## 開発とテスト

```powershell
# Pester の旧記法を使用しているため、両方の PowerShell に Pester 4.10.1 を導入
# Install-Module Pester -RequiredVersion 4.10.1 -Scope CurrentUser -Force
# 全必須テスト（pwsh / PS 5.1 / .NET / Node.js）を一括実行（未実行・失敗は終了コード1）
.\scripts\Invoke-AllTests.ps1

# 個別実行
dotnet build .\tools\AiRunner\AiRunner.sln
dotnet test .\tools\AiRunner\AiRunner.sln --no-build
Invoke-Pester .\scripts\Tests
```

## サードパーティ帰属（Attribution）

- 本リポジトリの `wpf-app-design` および `wpf-polish` スキルは、christian289 氏による [WPF Dev Pack](https://github.com/christian289/dotnet-with-claudecode)（MIT License）の知見を参考に独自構成したものです（各 `SKILL.md` にも記載。実行時に同リポジトリや専用 MCP サーバーは不要です）。
- 連携・自動導入する外部ツール（Serena、Context Mode、Context7、CodeGraph、Modern Web Guidance 等）は、それぞれの提供元のライセンスおよび利用規約に従います。

## 関連ドキュメント・ライセンス

- ライセンス: [LICENSE](LICENSE)（MIT License）
- セキュリティと利用上の注意: [SECURITY.md](SECURITY.md)
- コントリビューション方針（外部 PR 非受付）: [CONTRIBUTING.md](CONTRIBUTING.md)
