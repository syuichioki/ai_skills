# ai_skills

CodexからCursor CLIへ実装を委譲するSkillと、その進捗を表示するローカルツール、および Codex / Cursor / Antigravity 向け MCP 開発ツール（Serena / Context Mode / Context7 / CodeGraph）を管理します。

### 配布された方の最短手順（3 ステップ）

1. 起動中の AI アプリ（Antigravity / Cursor / Codex）を閉じる（ファイルロック防止のため）
2. 初回導入は `Manage-Skills.bat`、更新は `Update-AiEnvironment.bat` をダブルクリックで実行する
3. 最後に画面へ表示された「**最後に手動で行うこと（該当分のみ）**」だけ実施する（表示が無ければ完了）

## セットアップ

Windows x64、.NET 10 SDK、.NET 10 Windows Desktop Runtimeが必要です（委譲 CLI / WPF ビューア用）。次の同期スクリプトは、C# CLIとWPFビューアをRelease公開してから、カタログ上の**必須パッケージ**（委譲・WPF・MCP）を利用者プロファイルへ配置します。MCP パッケージを含むため、不足している `uv` / Node.js / Git などは winget（必要に応じて npm）で自動導入されます。MCP や任意アドオンを選択的に導入したい場合は後述の `Manage-Skills.ps1` を使用し、`-SkipBootstrap` を付けると前提導入も避けられます。

```powershell
& 'C:\pg\ai_skills\scripts\Copy-CodexSkills.ps1'
```

配置先の例:

- `%USERPROFILE%\.codex\skills\delegate-to-cursor` / `wpf-*` / `serena` / `context-mode` / `context7` / `codegraph`
- `%USERPROFILE%\.ai-skills\ai-runner`
- `%USERPROFILE%\.codex\AGENTS.md` 内の委譲・WPF・MCP ルーティングブロック
- `config/AGENTS.common.md` を元にした共通AGENTSルーティングブロック（Codex/Cursor双方）
- `%USERPROFILE%\.codex\config.toml` 内の管理対象 `mcp_servers.*`（キー単位マージ）
- `%USERPROFILE%\.cursor\AGENTS.md` / `skills\` / `rules\`
- `%USERPROFILE%\.cursor\mcp.json` / `hooks.json`（キー単位マージ）
- `%USERPROFILE%\.gemini\config\skills\serena` / `context-mode` / `context7` / `codegraph`
- `%USERPROFILE%\.gemini\config\mcp_config.json` 内の管理対象 `mcpServers.*`（キー単位マージ）
- `%USERPROFILE%\.gemini\GEMINI.md` 内の管理対象 MCP 利用規則（マーカー単位マージ）

既存の同名Skill、Cursorルール、ツールは同期前に `%USERPROFILE%\.codex\backups\ai_skills\` へ退避します。CodexとCursorのグローバル `AGENTS.md` および MCP 設定は全体を上書きせず、管理ブロック / 管理キーだけを追加または更新します。

共通エージェント方針は `config/AGENTS.common.md` で英語管理し、インストーラが `%USERPROFILE%\.codex\AGENTS.md` と `%USERPROFILE%\.cursor\AGENTS.md` の共通管理ブロックへ反映します。指示文は英語、ユーザー向け回答・作業報告・レビュー結果は日本語です。`delegate-to-cursor`、WPF、各MCPの実行詳細はそれぞれのツール固有ブロックで管理します。

### Skillの個別管理

引数なしで実行すると、左／右矢印で対象 AI（Codex / Cursor / Antigravity）を切り替え、上下矢印で一覧を移動します。Space で希望状態（導入／維持／削除）を切り替え、`R` で再導入マーク、`I` でパッケージ説明（Unix 風テキストウィンドウ）、Enter で変更のある全 AI の差分を確認・実行、`Q` で終了します。導入済みは最初から `[*]`、再導入は `[R]` です。確認画面には不足前提と導入手段（winget / npm）も表示されます。

```powershell
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1'
```

自動化や確認画面を使わない場合は、カタログのPackage IDを`-SkillId`で指定します。

```powershell
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId codex.wpf-polish

& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId mcp.serena,mcp.codegraph

& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Uninstall -SkillId cursor.wpf-app-design -WhatIf

& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId mcp.serena,mcp.context-mode,mcp.context7,mcp.codegraph `
  -Target Antigravity
```

`-SkipBootstrap` を付けると、不足前提があっても winget / npm による自動導入を行いません（上級者・CI 用）。

管理状態は、AGENTSの管理ブロックをマーカーと正規化ハッシュで、Skill本体とCursorの`.mdc`をファイル構成とSHA-256で、MCP JSON/TOML を管理キー単位で判定します。手編集や破損が検出された対象は通常操作を停止し、内容を確認したうえで明示的に`-Force`を指定した場合だけ置換・削除します。バックアップは既定で `%USERPROFILE%\.codex\backups\ai_skills\` に作成され、不要な場合だけ`-NoBackup`を指定します。

利用者向けの個別項目は、外部AIレビュー、Codexの`delegate-to-cursor`、Codex/CursorのWPF Skill、任意導入のWPF視覚確認アドオンとCodex向けModern Web Guidance、およびMCP統合4種（`mcp.serena` / `mcp.context-mode` / `mcp.context7` / `mcp.codegraph`）です。共有資材は選択したパッケージの依存項目として自動処理されます。

WPF視覚確認アドオンは、対話画面では`wpf-polish`の直下にインデント表示されます。アドオンを選択すると対応する`wpf-polish`も導入計画へ自動的に含まれますが、`wpf-polish`だけを選択してもアドオンは導入されません。通常の全体同期では任意項目として除外されます。

```powershell
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId codex.wpf-polish.visual-check

& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId cursor.wpf-polish.visual-check
```

Codex向けModern Web Guidanceは、HTML・CSS・ブラウザー API の設計や互換性を調べるための任意スキルです。公式 CLI（`modern-web-guidance@latest`）の実行には Node.js 22 以上が必要です。CLI を呼び出すシェル内でテレメトリを無効化します。

```powershell
.\scripts\Manage-Skills.ps1 -Action Install -SkillId codex.modern-web-guidance
```

### 外部AIレビュー

`Manage-Skills.ps1` で依頼元のアプリに切り替え、`外部AIレビュー` を選択します。Install／ReInstall の確認時に、残り2つの AI から依頼先を1つ選びます。設定はアプリごとに保存され、一覧には現在の依頼先が表示されます。

```powershell
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId ai.peer-review -Target Codex -Reviewer Cursor
```

レビューするときは Codex で `$ai-peer-review`、Cursor または Antigravity で `/ai-peer-review` を明示的に呼び出します。依頼元は現在のチャットから変更の目的・経緯・制約を要約し、Git 作業ツリーの未コミット差分と一緒に選択済みの AI に渡します。必要に応じてレビュー対象ファイルや比較元コミットを依頼文に含めます。依頼元が指摘を修正した場合は、修正内容と理由を要約に追記して、同じ AI に1回だけ再レビューを依頼します。

Install／ReInstall 時に依頼先の CLI（`codex`、`cursor-agent`／`agent`、または `agy`）がなければ、公式インストーラーで自動導入します。初回認証が必要な場合は認証画面を開き、インストールログにも案内を表示します。`-NonInteractive` ではログに認証コマンドを表示し、`-SkipBootstrap` では CLI の自動導入と認証確認を省略します。

レビューの実行には PowerShell 7、Git、.NET 10 SDK、.NET 10 Windows Desktop Runtime が必要です。実行時は共通の `AiRunner.Cli.exe` と常時最前面の WPF 進捗ビューア（`AiRunner.Progress.exe`）が起動し、Antigravity / Codex / Cursor いずれの実行状況もリアルタイムに表示されます。モデルは依頼先 CLI の設定を使います。Codex のモデルが ChatGPT アカウントで利用できない場合は、同じ認証で CLI 標準のモデルを使って1回だけ再試行します。

## MCP 開発ツール（素の Windows 向け）

| Package ID | 内容 | 自動導入する前提 |
|---|---|---|
| `mcp.serena` | Serena MCP統合（接続設定 + クライアント別方針 + 操作Skill） | `uv`（winget `astral-sh.uv`、失敗時は Astral 公式スクリプト）、`git` |
| `mcp.context-mode` | Context Mode MCP統合（接続設定 + 操作Skill、v2.2 以降は Cursor フック廃止） | Node.js 24.15.0 以上、`npm i -g context-mode` |
| `mcp.context7` | Context7 Remote HTTP MCP統合（接続設定 + クライアント別方針 + 操作Skill） | なし（`https://mcp.context7.com/mcp` へ直接接続） |
| `mcp.codegraph` | CodeGraph MCP統合（接続設定 + クライアント別方針 + 操作Skill、v1.6.7 以降は Codex プロンプトフック対応） | Node.js LTS、`npm i -g @colbymchenry/codegraph` |

### MCPの利用方針

MCPは単一の検索順位ではなく、タスクの種類に応じて利用します。利用可能な場合は積極的に使い、未導入または失敗時はスコープを絞ったローカル手段へフォールバックします。

MCP統合は、接続設定、利用判断、操作手順を分離して管理します。Codexの接続設定は`%USERPROFILE%\.codex\config.toml`、Cursorの接続設定は`%USERPROFILE%\.cursor\mcp.json`、Antigravityの接続設定は`%USERPROFILE%\.gemini\config\mcp_config.json`へ管理キー単位でマージされます。Antigravityの利用判断は`%USERPROFILE%\.gemini\GEMINI.md`へ共通の MCP 適用ルールとMCPごとの管理ブロックとして追加され、操作手順は各MCPの`skills/<mcp>/SKILL.md`で管理します。Antigravity向けには既存Codex/Cursor用のContext Mode hooksを流用しません。イベントと入出力形式が異なるため、MCP設定・利用規則・操作Skillまでを導入します。

- リポジトリ構造・依存関係・影響範囲: CodeGraph
- シンボル定義・参照・安全なリネーム: Serena
- 大量ファイル・大きなログ・大量出力: Context Mode
- 外部ライブラリ・フレームワーク文書: Context7
- Web検索: MCPで解決できない場合、公式情報が必要な場合、または明示的に依頼された場合

### winget が無い場合

Node.js / Git の自動導入には winget（App Installer）が必要です。

- Microsoft Store: `ms-windows-store://pdp/?productid=9NBLGGH4NNS1`
- Web: https://apps.microsoft.com/detail/9nblggh4nns1

`uv` だけは winget 失敗時に Astral の公式 PowerShell インストーラへフォールバックします。

### Context7 API キー

このリポジトリが配布する Context7 設定は、公式の Remote HTTP MCP エンドポイント（`https://mcp.context7.com/mcp`）に接続します。既定レート制限の匿名利用は API キー不要です。高レート制限のため API キーで認証する場合は、ユーザー環境変数 `CONTEXT7_API_KEY` に設定したうえで各クライアントの HTTP 認証設定（例: Codex の `bearer_token_env_var = "CONTEXT7_API_KEY"` や HTTP ヘッダー）へ反映し、クライアントを再起動してください。キーはリポジトリや設定ファイルに書きません。クライアントに [公式の OAuth 連携](https://context7.com/docs/installation) を設定済みの場合は、クライアントからサインインでき、API キーは不要です。

### Context Mode（v2.2 以降・Codex hooks）

`context-mode` v2.2 以降は **Node.js 24.15.0 以上が必須**です（旧 Node.js では `ctx_doctor` のみの degraded mode で起動します）。公開ツールは `ctx_execute`（単一ファイルは `file` 引数）・`ctx_batch`・`ctx_index`・`ctx_search` 等に統一されています。また、Cursor 用フック（`context-mode hook cursor`）は廃止されたため、Cursor には MCP（`context-mode server`）と Skill / rule のみを同期します。

Codex では有効化済みの Context Mode プラグインを MCP と hooks の管理元にします。`%USERPROFILE%\.codex\config.toml` で `[features] hooks = true`（環境により `plugin_hooks` も）を確認してください。Codex 向けパッケージ導入では Skill とガイダンスだけを同期します。standalone で運用する場合は `context-mode server --agent codex` と `context-mode hook --agent codex`（`config/mcp/context-mode.codex.*`）を使用します。

### 導入後の確認・一括更新・自動整備

`Manage-Skills.ps1` の `Install` / `Reinstall` には以下の自動整備が組み込まれています（`-WhatIf` では計画表示のみ、`-NonInteractive` では UAC 昇格ポップアップを抑止します）。

- **Node.js バージョン検証・昇格**: `context-mode`（`>= 24.15.0`）、`codegraph` / `modern-web-guidance`（`>= 22.0.0`）の不足バージョンを検出し、`nvm`（導入・切替）または `winget` で自動更新
- **Reinstall 時の CLI 最新化**: `context-mode`、`@colbymchenry/codegraph`、`uv`（＋ `serena-agent`）を自動更新（稼働中プロセスによるファイルロック時は強制終了せず警告として残件表示）
- **旧 Cursor フック自動除去**: `mcp.context-mode` 導入・再導入時に `.cursor/hooks.json` から廃止済みの `context-mode hook cursor` を自動削除
- **Codex CodeGraph フック自動追加**: `mcp.codegraph` 導入・再導入時に `.codex/hooks.json` へ `codegraph.cmd prompt-hook`（`UserPromptSubmit`）を冪等に追加（初回のみターミナルから Codex CLI（`codex`）を起動して `/hooks` で承認が必要。承認状態は `~/.codex/config.toml` 経由でアプリ版にも反映）
- **Cursor GitHub PAT 自動保護**: `.cursor/mcp.json` に平文の GitHub PAT が含まれる場合、値を表示せずユーザー環境変数 `GITHUB_PERSONAL_ACCESS_TOKEN` へ退避して `${env:GITHUB_PERSONAL_ACCESS_TOKEN}` 参照へ書き換え
- **Context Mode Codex セットアップ連携**: 実プロファイルかつ Node.js `>= 24.15.0` のとき、`context-mode setup --yes --agents codex` を実行して接続・フックを検証

他の PC への展開や日常の一括更新には、ルートの **`Update-AiEnvironment.bat`**（または `scripts\Update-AiEnvironment.ps1`）を実行できます。Node.js 24 確認、CLI / MCP / Skill 一括更新、導入済みパッケージ自動再同期、CodeGraph 索引同期、ヘルスチェックまでを 1 コマンドで行います。

```powershell
# ドライラン確認
& 'C:\pg\ai_skills\scripts\Update-AiEnvironment.ps1' -WhatIf

# 実行（バッチからも実行可）
& 'C:\pg\ai_skills\Update-AiEnvironment.bat'
```

1. Codex / Cursor / Antigravity を再起動する
2. Cursor または Antigravity の MCP 管理画面で `serena` / `context-mode` / `context7` / `codegraph` の接続を確認する
3. Codex で新しいフックを追加した場合は、ターミナルで Codex CLI（`codex`）を起動して `/hooks` を実行し承認する（`/hooks` は CLI 専用コマンド。承認後にデスクトップアプリを再起動すると反映）
4. Context ModeとCodeGraphは、各Skillに記載された操作手順で初期化・状態確認する

### Browser Reader（任意導入・実ブラウザ読取 / DOM 調査）

`mcp.browser-reader` は、Cloudflare 等の人間確認で弾かれたページや、普段使いの Chrome / Edge 上でログイン済み・他拡張適用後の**生きた DOM** を読み取り専用で確認するための任意パッケージです（`Copy-CodexSkills.ps1` の一括同期には含めず、`Manage-Skills.ps1` から個別導入します）。**網羅的・大量のデータ収集には使用せず、特定の 1〜数ページ限定**で利用します。

```powershell
# Antigravity / Codex / Cursor を個別に指定して導入
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Install -SkillId mcp.browser-reader -Target Antigravity

# 削除（ブリッジ停止・トークン・拡張ファイルを自動削除）
& 'C:\pg\ai_skills\scripts\Manage-Skills.ps1' `
  -Action Uninstall -SkillId mcp.browser-reader -Target Antigravity
```

公式 Google Chrome はセキュリティ制約によりローカル拡張のサイレント追加を禁止しているため、**初回導入時のみ**以下の操作が必要です（配置パスはインストール時にクリップボードへ自動コピーされ、認証トークンとポートも `config.local.json` へ自動連携されます）。

1. Chrome（または Edge）で `chrome://extensions/`（`edge://extensions/`）を開く
2. 右上の「デベロッパー モード」を ON にする
3. 「パッケージ化されていない拡張機能を読み込む」を押して `%USERPROFILE%\.ai-skills\browser-reader\extension` を選択する

更新（Reinstall）時はファイルが上書きされるため、Chrome 側で「再読み込み」を押すだけで反映されます。

## 委譲と進捗表示

通常の委譲は従来どおりPowerShellスクリプトから起動します。PowerShellは引数互換と終了コードの中継だけを担い、C# CLIがCursor JSONLの解析、成果物保存、進捗配信を担当します。

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Invoke-CursorDelegate.ps1" `
  -Workspace 'C:\path\to\repository' `
  -BriefPath "$env:USERPROFILE\.codex\delegations\example\implementation-brief.md"
```

Gitリポジトリでは、既定の`IsolationMode Auto`が専用worktree方式を選択します。実行前にprimary workspaceがcleanでない場合は停止し、自動stash・revert・commitは行いません。Cursorはartifact配下の`worktree`へ実装し、Cursor自身のworktree生成やcommit/pushは使いません。既存の`-UseWorktree`は互換用に残り、`GitWorktree`として扱われます。`-IsolationMode InPlace`は明示指定時だけ利用してください。

Codexレビュー後の統合は、承認したファイルだけを対象に次のfinalizerを実行します。

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Complete-CursorDelegation.ps1" `
  -ArtifactPath "$env:USERPROFILE\.codex\delegations\<task-id>" `
  -AllowedPath @('src/approved-file.cs', 'tests/approved-file.Tests.cs') `
  -CommitMessage 'codex delegation: <task-id>' `
  -Approve
```

これはlocal checkpoint commitを作成し、SHAをartifactへ記録してprimaryへcherry-pickします。統合成功後だけworktreeを削除します。公開時にGitHub上の履歴を1コミットへまとめる場合は、PRのSquash and mergeを使用します。失敗・競合・レビュー不合格時はworktreeとartifactを保持します。

`-IdleTimeoutSeconds`の既定値は180秒です。Cursorから最初の有効なstdout/stderr出力を受信するまでは設定値の2倍（既定360秒）を適用し、その後は設定値へ戻します。起動前停滞は`StartupTimeout`、起動後停滞は`Stalled`としてartifactへ記録します。

CLIはCodex Appの統合端末へ簡潔な進捗をstdoutで出力し、同時に小型・常時最前面のWPFビューアを起動します。ビューアをクリックすると詳細表示へ切り替わります。ビューアを閉じてもCursor実行は継続し、通常実行の終了コードには影響しません。処理が完了・失敗・キャンセルのいずれかの終端状態になると、ビューアとタスクトレイアイコンは10秒後に自動終了します。

テストでは `-ProgressTestMode` を付けます。Cursorの成功・失敗を表示した後、ビューアは2秒で閉じます。CLIは最大10秒その終了を待ち、Cursor失敗時はその終了コードを、Cursor成功かつビューア終了確認失敗時は70を返します。成果物の `progress-test-result.json` で、Cursor結果とビューア終了確認を個別に判定できます。

### Cursor権限モード

委譲ラッパーは既定で `trusted` モードです。`--trust --force --sandbox disabled` をCursor CLIへ渡すため、信頼済みのローカルリポジトリでのみ使用してください。Cursorはファイル変更、ビルド、テストを確認なしで実行できます。

サンドボックスを維持する場合は `-PermissionMode sandboxed` を指定します。このモードは `--trust --force --sandbox enabled` を渡します。

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Invoke-CursorDelegate.ps1" `
  -Workspace 'C:\path\to\repository' `
  -BriefPath "$env:USERPROFILE\.codex\delegations\example\implementation-brief.md" `
  -PermissionMode sandboxed
```

既存の `-Force` と `-DisableSandbox` は互換性のため利用できます。`-PermissionMode sandboxed` と `-DisableSandbox` は同時に指定できません。

## 開発と検証

```powershell
# 全テスト（pwsh Pester / PS 5.1 Pester / dotnet test / BrowserReader node --test）を一括実行
& 'C:\pg\ai_skills\scripts\Invoke-AllTests.ps1'

# 個別実行
dotnet build .\tools\AiRunner\AiRunner.sln
dotnet test .\tools\AiRunner\AiRunner.sln --no-build
Invoke-Pester .\.codex\skills\delegate-to-cursor\tests
```

実Cursorを使う検証の前には `agent --version` と `agent status` を確認してください。読み取り専用の確認には、委譲スクリプトの `-Mode plan` または `-Mode ask` を使えます。
