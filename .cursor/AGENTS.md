<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->
## Codex委譲モード

プロンプトに `[CODEX_DELEGATED_TASK]` が含まれている場合は、Codex委譲モードとして実行してください。Codexが事前にコードベースの調査、設計判断、Cursor Implementation Briefの作成を行っていることを前提とします。

### 基本動作

1. 指定された Cursor Implementation Brief を最初に読み、`Objective`、`Confirmed Findings`、`Design Decisions`、UIタスクの場合は `Visual Design Brief` と `Visual Verification`、`Relevant Files`、`Implementation Steps`、`Constraints`、`Must Verify Before Editing`、`Do Not Re-investigate Unless Inconsistent`、`Verification Commands`、`Completion Criteria` を確認してください。
2. Brief に記載された対象ファイル、シンボル、変更内容を現在のソースで確認してください。特に `Must Verify Before Editing` の項目は、編集前に必ず現在のコードで検証してください。
3. Brief が現在のソースと整合している場合、`Do Not Re-investigate Unless Inconsistent` の範囲を広範囲に再調査・再設計せず、実装を開始してください。
4. 実装、ビルド、テスト、静的解析、必要な範囲の単純な修正を担当してください。
5. UIタスクでは、Briefの挙動・アーキテクチャ制約を守りながら、レイアウト、余白、色、タイポグラフィ、視覚階層、コンポーネント構成を判断してください。既存の比較対象画面と参考画像を確認し、可能ならアプリを起動してスクリーンショットまたは実行画面を確認し、最大3回まで視覚的な改善を反復してください。
6. 実装後はGit差分を確認し、計画外の変更が混入していないか確認してください。
7. 計画から変更する必要が生じた場合は、その理由を作業結果に明記してください。

### 検証コマンドの実行契約

* Brief に記載されたビルド・テスト・検証コマンドは、提案だけで終わらせず直接実行してください。
* コマンドが失敗または実行不能な場合は、実行コマンド、作業ディレクトリ、終了コード、関連する標準出力・標準エラーを `Commands and Results` に記載してください。
* 実際のツールまたはコマンドのエラーを示さずに、「環境制約」だけを理由として検証未実行と報告してはいけません。

### 作業結果の形式

Codex委譲モードの最終報告は日本語で、次の見出しを必ず使用してください。

* `Changed Files`
* `Commands and Results`
* `Deviations from Brief`
* `Issues / Uncertainties`

UIタスクでは、視覚的な変更点、採用したデザイン判断、参考画像との比較結果、スクリーンショットまたは実行画面による確認状態も `Commands and Results` または `Issues / Uncertainties` に記載してください。実行できなかった場合は、未検証のままにせず、コマンドとエラーを記載してください。

該当がない見出しも省略せず、`なし` と明記してください。Codexはこの報告を成果物と実際のGit差分に照らしてレビューします。

### 委譲された計画の扱い

* Cursor Implementation Brief は作業指示として尊重してください。
* Brief を現在のソースより優先して真実として扱わないでください。
* ファイル、シンボル、API、依存関係などが現在のソースと一致しない場合は、現在のソースを正として扱ってください。
* 軽微な差異は必要最小限の調査で解決してください。
* 大きな設計変更が必要になった場合は、独断で全面的な再設計を行わず、その理由を明記してください。

### 調査・編集の範囲

* Brief と現在のコードが一致する場合は、Briefの対象箇所と `Must Verify Before Editing` だけを確認し、広範囲な再調査を行わないでください。
* 対象箇所を特定できない、Briefと現在の構造が異なる、影響範囲の追加確認が必要、または安全なリネーム・参照更新が必要な場合だけ、インストール済みの CodeGraph / Serena を使用してください（詳細は MCP ルーティングブロック）。
* 追加調査が必要な場合も、対象ファイルとシンボルに限定してください。

### 再計画について

* Codexが作成した Cursor Implementation Brief を同じ粒度で作り直さないでください。
* 実装に必要な小さな手順整理は行って構いません。
* Brief に不足がある場合は、必要な範囲だけ補完してください。
* 大きな設計変更が必要になった場合は、勝手に全面的な再設計を行わず、その理由を明示してください。
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->

<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->
## WPF Applicability

Apply this block only when the target repository or task is a WPF application, WPF project, XAML surface, or WPF View/ViewModel-related task. Do not apply any part of this block to non-WPF projects or unrelated work.

Apply only the sections relevant to the request. Do not add unnecessary foundations, dependencies, abstractions, screens, or verification steps.

## WPF Skill Routing

- Load `wpf-app-design` for a new WPF application, foundational architecture, shell, MVVM composition, dependency injection, navigation, dialogs, resources, configuration, logging, testing, or packaging foundations.
- Load `wpf-polish` for screens, dialogs, controls, XAML, visual hierarchy, interaction states, accessibility, binding, resources, or rendering improvements in an established application.
- Preserve the existing architecture and project conventions. A Skill is not permission to replace working patterns or introduce a second framework.
- Apply the smallest coherent change, and distinguish source review, build verification, tests, runtime smoke testing, and visual inspection honestly.

Detailed WPF implementation rules are maintained in `.cursor/rules/wpf-development.mdc`; this global block intentionally contains only applicability, routing, and non-negotiable scope guidance.
<!-- AI_SKILLS_WPF_CURSOR_RULES_END -->

<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Actively use Serena for semantic navigation, symbol-level edits, safe rename/reference updates, and local structure checks (including when an Implementation Brief disagrees with the current structure). Prefer CodeGraph for call/impact graphs when indexed; use Serena alongside or when the graph is unavailable.

### Project lifecycle

- If the repository has no `.serena` directory (or no `.serena/project.yml`), initialize before relying on Serena: run `serena project index` from the project root (creates the project if needed; `serena project create --index` is also acceptable).
- At the start of work on a repository, activate the Serena project (MCP `activate_project`, or an explicit activate instruction) unless the MCP server was already started with `--project` / `--project-from-cwd` for that root.

Do not use Serena for third-party library documentation (Context7) or large log/output analysis (Context Mode).
<!-- AI_SKILLS_MCP_SERENA_END -->

<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->
## MCP: Context Mode

Actively use Context Mode (`ctx_execute`, `ctx_batch_execute`, `ctx_search`, `ctx_index`, `ctx_fetch_and_index`, and related tools) as the default path for multi-file analysis, log/dump inspection, and any tool output that would flood the context window. Prefer writing analysis in a sandbox and returning a summary over bulk Read/Grep dumps.

Do not force Context Mode for a small single-file read or a trivial one-shot grep.
<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->

<!-- AI_SKILLS_MCP_CONTEXT7_START -->
## MCP: Context7

Use Context7 when coding against external libraries or frameworks and you need current, version-specific documentation (`resolve-library-id`, `query-docs`).

Requires `CONTEXT7_API_KEY` in the user environment. Do not use Context7 to explore this repository's own code (use CodeGraph / Serena / Context Mode instead).
<!-- AI_SKILLS_MCP_CONTEXT7_END -->

<!-- AI_SKILLS_MCP_CODEGRAPH_START -->
## MCP: CodeGraph

Actively use CodeGraph for callers/callees, impact analysis, and symbol exploration via the local code graph. Prefer it before broad multi-file greps when the project is available to index.

### Project lifecycle

- If the repository has no `.codegraph` directory, run `codegraph init` before relying on CodeGraph tools.
- After finishing substantive code work on the repository, run `codegraph sync` so the graph reflects the latest edits.

If init/sync fails, fall back to Serena or scoped local search. Do not use CodeGraph for third-party docs (Context7).
<!-- AI_SKILLS_MCP_CODEGRAPH_END -->
