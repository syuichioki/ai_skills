# セキュリティと利用上の注意

## 方針・サポート

本リポジトリは個人および知人向けに**現状有姿（AS-IS）・無保証**で公開しています。個別サポートや継続的なセキュリティ修正の保証は行っていません（通常のバグ報告や要望は GitHub Issues から投稿できますが、対応の保証はありません）。

仮に重大な脆弱性や秘密情報の混入にお気づきの場合は、公開の場へ投稿せず、GitHub の Private Vulnerability Reporting から共有いただけます（対応の保証はありません）。

- 共有フォーム: https://github.com/syuichioki/ai_skills/security/advisories/new

## セキュリティモデルと利用上の注意

本リポジトリのツールはローカル環境の設定ファイル、外部 CLI プロセス、およびブラウザ拡張機能を扱います。利用にあたっては以下を理解・遵守してください。

### 1. Browser Reader（MCP ＋ Chrome/Edge 拡張機能）

- **読み取り専用設計**: クリック・入力・フォーム送信などの操作系ツールは提供しません。
- **ローカル通信保護**: ブリッジサーバーは `127.0.0.1` のみにバインドし、自動生成された 256-bit 共有トークンと `Origin` 検証で接続を制限します。
- **ユーザー同意と隔離**: 未共有タブは AI から見えません。AI が新規タブで未許可のドメインを開く場合は確認バーを表示します（ただし、拡張機能の設定画面で自動許可ドメインに登録済みのサイトでは確認バーは表示されません）。既定の拒否リストは主要なメール・認証・パスワードマネージャの一部ドメイン（`mail.google.com`、`*.1password.com`、`vault.bitwarden.com` など）のみを対象としており、設定画面から追加・削除が可能です。機密情報を扱うその他のサイトは利用者自身で拒否リストへ追加してください。
- **利用制限**: 網羅的・大量のデータ収集や人間確認（CAPTCHA 等）の回避には使用せず、特定の 1〜数ページの確認に限定してください。

### 2. 秘密情報・API キーの取り扱い

- API キーやアクセストークン（`CONTEXT7_API_KEY`、`GITHUB_PERSONAL_ACCESS_TOKEN` など）は、リポジトリや追跡対象ファイルへ**絶対に直接記述しないでください**。
- `Manage-Skills.ps1` / `Update-AiEnvironment.ps1` は、**Cursor (`.cursor/mcp.json`) / Codex (`.codex/config.toml`) / Antigravity (`.gemini/config/mcp_config.json`)** に平文の GitHub PAT 全種（`ghp_` / `github_pat_` / `gho_` / `ghu_` / `ghs_` / `ghr_`）や Context7 API キー（`ctx7sk-*`）を検出した場合、値を画面やログへ表示せずユーザー環境変数へ退避します。
  - **Cursor**: `headers` / `env` を `${env:<VAR>}` 参照へ置換します。
  - **Codex**: HTTP `Authorization` を `bearer_token_env_var`、カスタムヘッダーを `env_http_headers`、stdio `env` を `env_vars` へ変換します。
  - **Antigravity**: stdio `env` は退避後に平文キー自体を削除（OS 環境変数を継承）します。HTTP `headers` は `${env:...}` 展開に非対応のため自動置換せず保持し、警告通知のみ行います（公式 OAuth 連携または stdio＋OS 環境変数方式への移行を推奨）。
  - 既存のユーザー環境変数に異なる値が設定されている場合は、無断上書き・削除せず警告を出してスキップします。
  - 上記に加えて汎用 API キー等の高信頼平文シークレット（`sk-ant-*`、`sk-proj-*`、`AKIA...`、`xoxb-*` 等）を検出した 3 ファイルは、永続バックアップ（`%USERPROFILE%\.codex\backups\ai_skills\`）へコピーしません。
- 認証情報を含むログを外部へ共有する場合は、必ず事前にマスクしてください。
