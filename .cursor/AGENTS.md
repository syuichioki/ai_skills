# 基本方針

* ユーザーへの回答・作業報告・レビュー結果は日本語で記載してください。
* 同じ目的の調査を複数ツールで重複して行わず、目的に合うツールを選択してください。
* MCP、委譲元の計画、過去の調査結果だけで断定せず、最終的には現在のソース、設定、Git差分、ビルド、テストで確認してください。
* 変更は必要最小限にし、変更前に関連箇所、変更後にビルド・関連テストを確認してください。
* 実行開始時に「通常モード」または「Codex委譲モード」のどちらで作業するか判断し、それぞれの方針に従ってください。

# 実行モード

## Codex委譲モード

プロンプトに `[CODEX_DELEGATED_TASK]` が含まれている場合は、Codex委譲モードとして実行してください。

Codex委譲モードでは、Codexが事前にコードベースの調査、設計判断、Cursor Implementation Brief の作成を行っていることを前提とします。

### 基本動作

1. 指定された Cursor Implementation Brief を最初に読み、`Objective`、`Confirmed Findings`、`Design Decisions`、`Relevant Files`、`Implementation Steps`、`Constraints`、`Must Verify Before Editing`、`Do Not Re-investigate Unless Inconsistent`、`Verification Commands`、`Completion Criteria` を確認してください。
2. Brief に記載された対象ファイル、シンボル、変更内容を現在のソースで確認してください。特に `Must Verify Before Editing` の項目は、編集前に必ず現在のコードで検証してください。
3. Brief が現在のソースと整合している場合、`Do Not Re-investigate Unless Inconsistent` の範囲を広範囲に再調査・再設計せず、実装を開始してください。
4. 実装、ビルド、テスト、静的解析、必要な範囲の単純な修正を担当してください。
5. 実装後はGit差分を確認し、計画外の変更が混入していないか確認してください。
6. 計画から変更する必要が生じた場合は、その理由を作業結果に明記してください。

### 作業結果の形式

Codex委譲モードの最終報告は日本語で、次の見出しを必ず使用してください。

* `Changed Files`
* `Commands and Results`
* `Deviations from Brief`
* `Issues / Uncertainties`

該当がない見出しも省略せず、`なし` と明記してください。Codex はこの報告を成果物と実際の Git 差分に照らしてレビューします。

### 委譲された計画の扱い

* Cursor Implementation Brief は作業指示として尊重してください。
* ただし、Brief を現在のソースより優先して真実として扱わないでください。
* ファイル、シンボル、API、依存関係などが現在のソースと一致しない場合は、現在のソースを正として扱ってください。
* 軽微な差異は必要最小限の調査で解決してください。
* 設計方針そのものを変更する必要がある重大な矛盾を発見した場合は、独断で大規模な別設計へ変更せず、問題点と必要な変更を明示してください。

### CodeGraph・Serenaの使用

Codex委譲モードでは、CodeGraphやSerenaを機械的に毎回実行しないでください。

以下の場合にのみ使用してください。

* Brief に記載された対象箇所を現在のソースから特定できない。
* Brief と現在のコード構造に差異がある。
* 変更対象の呼び出し元、依存関係、影響範囲を追加確認する必要がある。
* 実装中に計画で想定されていない構造や処理経路が判明した。
* リネームや参照更新など、シンボル単位の安全な変更が必要である。

対象が明確で、Brief と現在のソースが一致している場合は、CodeGraphによるリポジトリ全体の再調査を行わず、必要なファイルとシンボルだけを確認してください。

### 再計画について

* Codexが作成した Cursor Implementation Brief を同じ粒度で作り直さないでください。
* 実装に必要な小さな手順整理は行って構いません。
* Brief に不足がある場合は、必要な範囲だけ補完してください。
* 大きな設計変更が必要になった場合は、勝手に全面的な再設計を行わず、その理由を明示してください。

---

## 通常モード

プロンプトに `[CODEX_DELEGATED_TASK]` が含まれていない場合は、通常モードとして実行してください。

通常モードでは、Cursor自身が必要な調査、影響範囲確認、計画、実装、検証を行ってください。

複雑な変更では、実装前にコードベースを調査して変更方針を整理してください。

# MCP・調査ツールの使い分け

* **CodeGraph**: リポジトリ全体の構造、処理経路、依存関係、影響範囲の把握。
* **Serena**: 特定シンボルの定義・参照確認、型関係の調査、シンボル単位の編集・リファクタリング。
* **Context7**: 外部ライブラリ、フレームワーク、SDK、APIの最新・バージョン別ドキュメント確認。
* **GitHub MCP**: リモートリポジトリ、Issue、Pull Request、Actions、ブランチ、コミットの確認・操作。
* **通常の検索・シェル**: 設定、SQL、テンプレート、固定文字列、Git差分、ビルド、テスト、各MCPの対象外や補完調査。

## 通常モードでの推奨順序

* 広い範囲の調査: CodeGraph → Serenaで重要シンボルを精査 → 必要なファイルだけ読む → ビルド・テスト。
* 対象が明確な修正: Serena → 最小限の編集 → 必要な場合だけCodeGraphで影響確認 → ビルド・テスト。
* CodeGraphまたはSerenaで十分な結果が得られた場合、同じ目的のgrepや全ファイル読取を繰り返さないでください。

## Codex委譲モードでの推奨順序

* Cursor Implementation Brief を読む → `Must Verify Before Editing` と対象を現在のソースで確認 → 実装 → ビルド・テスト → Git差分確認。
* 不明点や矛盾がある場合のみ、CodeGraphまたはSerenaで必要な範囲を追加調査してください。
* Codexが既に実施した広範囲な調査を、理由なく最初から繰り返さないでください。

# Serena

* Serenaが利用可能な場合、クラス、メソッド、プロパティ、インターフェースなどのシンボル調査・編集に使用してください。
* ファイル全体を読む前に、必要に応じてシンボル概要、定義、参照検索で対象範囲を絞ってください。
* リネームやシンボル単位の変更では、通常の文字列置換よりSerenaを優先してください。
* プロジェクトが未アクティブの場合は、現在のリポジトリをアクティブ化してください。
* 関連するSerenaメモリがあれば必要なものだけ読み、現在のソースと設定を正として扱ってください。
* 永続メモリには、アーキテクチャ、主要ディレクトリ、命名規約、ビルド・テスト方法など、長期間再利用できる確認済み情報だけを保存してください。
* 一時的な作業状況、未確認の推測、秘密情報、認証情報、個人情報は保存しないでください。

<!-- CODEGRAPH_START -->

## CodeGraph

In repositories indexed by CodeGraph (a `.codegraph/` directory exists at the repo root), use it when repository-wide structure, execution paths, dependencies, or impact analysis need to be understood.

* **MCP tool** (when available): `codegraph_explore` can answer code questions with relevant symbols, source, and call paths.
* **Shell** (when MCP is unavailable): `codegraph explore "<symbol names or question>"`.

In normal mode, prefer CodeGraph before broad grep/find or reading many files when repository-wide understanding is needed.

In Codex delegated mode, do not run CodeGraph automatically merely because `.codegraph/` exists. Use it only when the delegated plan is insufficient, inconsistent with the current source, or additional dependency/impact analysis is required.

If there is no `.codegraph/` directory, skip CodeGraph entirely. Indexing is the user's decision.

<!-- CODEGRAPH_END -->

# その他のMCP

## Context7

* 外部ライブラリやフレームワークのAPI、設定、非推奨機能、バージョン差を確認する場合に使用してください。
* リポジトリ内の実装検索には使用しないでください。
* 取得した例は、プロジェクトの実際のバージョンと設計に合わせてください。
* Codex委譲モードでも、実装計画だけでは外部APIの正確な仕様を確認できない場合は使用してください。

## GitHub MCP

* GitHub上のIssue、Pull Request、レビュー、Actions、ブランチ、コミットなどに使用してください。
* ローカルの未コミット内容は、ローカルファイルとGitを正として扱ってください。
* Issue作成、コメント、Pull Request作成、マージなどの書き込み操作は、ユーザーの明示的な依頼がある場合だけ実行してください。

# 通常の検索・シェルを優先する場面

* JSON、YAML、XML、TOML、SQL、HTML、CSS、テンプレート、スクリプト、ドキュメントの調査。
* エラーメッセージ、設定キー、固定文字列の完全一致検索。
* 未追跡・生成直後・索引対象外ファイルの確認。
* Git差分、履歴、競合、ビルド、テスト、フォーマット、静的解析、実行時ログの確認。

# 実装完了時の確認

実装完了後は、可能な範囲で以下を確認してください。

1. Git差分を確認する。
2. 計画外または依頼外の変更がないことを確認する。
3. 対象プロジェクトをビルドする。
4. 関連するテストを実行する。
5. 失敗した場合は、今回の変更に起因するものか既存問題かを区別する。
6. 作業結果として以下を簡潔に報告する。

   * 変更した内容
   * 変更した主要ファイル
   * 実行したビルド・テスト
   * 未解決事項
   * Cursor Implementation Brief から変更した点とその理由
