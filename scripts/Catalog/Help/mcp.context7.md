# MCP: Context7

## 概要

Context7（Upstash）は、プログラミングライブラリ／フレームワークの最新かつ版に紐づくドキュメントとコード例を、エージェントのコンテキストへ直接取り込むための MCP です。学習データの古い知識に頼らず、ソースに近いドキュメントを参照できます。

## 詳細

このパッケージは次を導入します。

- Codex / Cursor / Antigravity の `context7` skill
- Remote HTTP MCP 設定（`https://mcp.context7.com/mcp`）
- Cursor rule と AGENTS 案内

典型的な流れ:

1. `resolve-library-id` でライブラリ名から Context7 ID を解決する
2. `query-docs` で版やトピックに応じたドキュメントを取得する

自リポジトリのコード探索には使いません。リポジトリ内シンボルは CodeGraph / Serena、巨大ログは Context Mode を使います。

## 効果

- 新しい API や版差分の取りこぼしを減らせる
- 「昔の書き方」を生成してしまうリスクを下げられる
- セットアップ手順や設定例を公式寄りの情報から引ける
- ライブラリ固有の質問に対する根拠を明示しやすい

## AIの内部動作の留意事項

- Node.js 不要（Remote HTTP MCP エンドポイントへ直接接続）
- 匿名利用は既定レート制限で動作。高レート制限が必要な場合のみ Context7 API キー（`CONTEXT7_API_KEY`）を環境変数・ヘッダー／`bearer_token_env_var` で指定
- ネットワーク接続が前提（オフラインでは使えない）
- リポジトリ固有の社内コードや非公開 API には無効
- ライブラリ ID の取り違えがあると的外れなドキュメントを返す

## 前提条件

- ネットワーク接続（`https://mcp.context7.com/mcp`）
- 必要に応じて Context7 API キー（または OAuth 連携）
- Codex / Cursor / Antigravity

## 向いている用途 / 向いていない用途

向いている用途:

- 外部ライブラリ／SDK の使い方確認
- バージョン固有の移行・設定手順
- 公式寄りのコード例の取得

向いていない用途:

- 自リポジトリの実装探索
- 巨大ログ解析
- オフライン環境での作業
