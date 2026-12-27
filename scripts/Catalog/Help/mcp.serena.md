# MCP: Serena

## 概要

Serena（oraios/serena）は、コーディングエージェントに IDE に近い記号（シンボル）単位の検索・参照追跡・編集能力を与えるオープンソースの MCP サーバです。Language Server Protocol（LSP）を使い、単なるテキスト検索より正確なコード理解を目指します。

## 詳細

このパッケージは次をまとめて導入します。

- Codex / Cursor 双方の `serena` skill
- Codex（`config.toml`）と Cursor（`mcp.json`）の Serena MCP 設定
- AGENTS への Serena 利用案内

代表的な能力:

- シンボル検索（`find_symbol` など）
- 参照元の列挙（`find_referencing_symbols`）
- ファイル概要（`get_symbols_overview`）
- シンボル単位の安全な置換・挿入
- 必要に応じた diagnostics の参照

## Codex / Cursorの編集優先順位

Serenaの機能は両クライアントに配布されますが、ローカル編集の優先順位は異なります。

- Codex：部分編集、コメント、JSX、テスト、既存差分を含む変更は`apply_patch`を優先し、Serenaは定義・参照確認や構造的なリファクタリングに使います。
- Cursor：名前付きシンボルのリネーム・削除・本文置換・挿入・複数ファイル置換はSerenaを優先し、`apply_patch`はシンボルに対応しない小さな編集や非コードファイルへのフォールバックとします。

どちらの場合も、現在のソース、既存差分、コンパイラ、テスト結果を最終的な判断根拠とします。

エージェントはファイル全体を何度も読む代わりに、記号レベルのツールで必要な箇所へ到達しやすくなります。

## 効果

- 大規模コードベースでも参照関係を取りやすい
- リネームやシンボル単位編集の精度が上がりやすい
- grep 誤検出や文字列置換事故を減らせる
- トークン消費を抑えつつ構造理解を進めやすい

## AIの内部動作の留意事項

- `uv` / `uvx` と Git が必要（不足時はブートストラップで導入される場合あり）
- Codex / Cursor / Antigravity は `uvx --python 3.13` で起動する。PyYAML 6.0.2 には Python 3.14 向けの Windows wheel がなく、既定の 3.14 ではソースコンパイルに Microsoft Visual C++ が必要になるため
- Cursor は作業ディレクトリからプロジェクトを決める `--project-from-cwd` で起動し、`--open-web-dashboard false` で起動時のダッシュボード画面を開かない。廃止された context 名 `ide-assistant` は `claude-code` を使う
- Antigravity は `--context antigravity --open-web-dashboard false` で起動する（Serena v2 対応）。最初のチャットで Serena に対象プロジェクトを有効化させる
- 言語サーバの起動やインデックスに時間がかかることがある
- 言語／プロジェクトによっては LSP の精度にばらつきがある
- リポジトリ外ドキュメントや外部ライブラリ API の正本にはならない（Context7 の領域）
- 巨大ログ解析には向かない（Context Mode の領域）

## 前提条件

- uv（uvx）
- Git
- Codex および／または Cursor の MCP 対応クライアント

## 向いている用途 / 向いていない用途

向いている用途:

- シンボル定義・参照の追跡
- 安全なリネームや記号単位編集
- 大規模リポジトリの構造把握

向いていない用途:

- 外部ライブラリの最新ドキュメント取得（Context7）
- 巨大コマンド出力の要約（Context Mode）
- リポジトリ全体の事前グラフ索引が主目的（CodeGraph）
