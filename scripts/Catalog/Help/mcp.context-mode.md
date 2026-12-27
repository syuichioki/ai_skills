# MCP: Context Mode

## 概要

Context Mode は、大きなログ・コマンド出力・複数ファイル／Web 文書などを、コンテキスト窓を埋め尽くさずに分析・索引・検索するための MCP です。生の巨大出力をそのまま返す代わりに、導出した要約や根拠だけを返す使い方を推奨します。

## 詳細

このパッケージは次を導入します。

- Codex / Cursor / Antigravity 向けの `context-mode` Skill とガイダンス
- Cursor / Antigravity の MCP 設定（`context-mode server`）。Codex はプラグイン管理、または standalone で `context-mode server --agent codex` と `context-mode hook --agent codex` を利用
- `context-mode` v2.2 以降では Cursor フック（`context-mode hook cursor`）が廃止されたため、Cursor には MCP と Skill・rule のみ導入
- Cursor 向け rule（`context-mode.mdc`）

主なツール例:

- `ctx_execute`: 大きなコマンド出力から答えを導出。単一ファイルの分析には `file` 引数を使う
- `ctx_batch`: 複数の関連コマンドを実行し、索引化された出力を 1 回で検索
- `ctx_index` / `ctx_search`: 索引化して後から関連箇所を検索
- `ctx_resume` / `ctx_stats` / `ctx_doctor` / `ctx_upgrade` / `ctx_purge`: 再開・統計・診断・更新・削除

旧 1.x の `ctx_batch_execute`・`ctx_execute_file`・`ctx_fetch_and_index` は廃止されています。小さな単一ファイル読みや単純なリポジトリ検索には無理に使わず、CodeGraph / Serena / 通常のシェルへ任せます。

## 効果

- 巨大ログやビルド出力でコンテキストを圧迫しにくい
- 複数関連コマンドをまとめて処理しやすい
- 索引化した文書を後から横断検索できる
- エージェントの「全部貼り付け」癖を抑制できる

## AIの内部動作の留意事項

- Cursor / Antigravity の単独構成には Node.js 24.15.0 以上と `context-mode` npm パッケージが必要（旧 Node.js では `ctx_doctor` のみの degraded mode）
- 小さな作業に使うと手順が増えて逆に遅くなる
- CPU 負荷の高いビルド／テストは並列度に注意が必要
- リポジトリ記号の正確な関係追跡は Serena / CodeGraph の方が向く
- 外部ライブラリの版付き公式ドキュメント取得は Context7 の領域

## 前提条件

- Codex では有効化済みの Context Mode プラグイン
- Cursor / Antigravity では Node.js 24.15.0 以上と npm で導入される `context-mode`

## 向いている用途 / 向いていない用途

向いている用途:

- 大きいログ・ダンプ・テスト出力の要約
- 複数ファイル／複数 URL の索引と検索
- コンテキスト節約が重要な調査

向いていない用途:

- 小さなファイル 1 つの確認
- シンボル参照の厳密追跡
- ライブラリ API の最新仕様確認
