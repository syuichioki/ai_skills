<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->
## Cursor への実装委譲

### 委譲方針

- 意味のあるコード編集、複数ファイルの変更、ビルドまたはテストを伴う実装は、利用可能な場合に `delegate-to-cursor` Skill への委譲を検討する。
- 一行の単純な修正や、Codexが直接変更する方が明確かつ効率的な作業は、無理に委譲しない。
- プロダクト要件、挙動、アーキテクチャ制約、影響範囲の整理、Cursorへ渡すImplementation Briefの作成、実装後レビューはCodexが担当する。UIタスクでは、制約内のレイアウト、余白、色、タイポグラフィ、視覚階層などの視覚設計判断をCursorに委譲してよい。
- Cursorへ委譲しても、最終成果物の確認責任はCodexに残る。
- ユーザーによる計画承認が必要な作業では、承認前に実装やCursorへの委譲を開始しない。

### 委譲タスクの識別

Cursorへ渡す実装タスクのプロンプトは、次のマーカーで開始する。

```text
[CODEX_DELEGATED_TASK]
```

### Implementation Brief

委譲前に、調査済みの内容をImplementation Briefとして整理する。必要に応じて、次を含める。

- `Objective`
- `Confirmed Findings`
- `Root Cause`
- `Design Decisions`
- `Visual Design Brief`（UIタスクの場合）
- `Relevant Files and Symbols`
- `Implementation Steps`
- `Constraints and Out-of-Scope Items`
- `Reference Code`
- `Visual Verification`（UIタスクの場合）
- `Must Verify Before Editing`
- `Do Not Re-investigate Unless Inconsistent`
- `Verification Commands`
- `Completion Criteria`

Briefには、対象ファイルとシンボル、現在と期待する動作、設計判断、検証方法を判明している範囲で具体的に記載する。UIタスクでは、既存画面、参考画像、Cursorが決定してよい視覚範囲、維持すべき挙動、視覚的な受け入れ基準も記載する。確認済み事項と推測を区別し、「調査して修正してください」だけの曖昧な依頼を渡さない。Briefと現在のソースが矛盾する場合は、現在のソース、設定、差分、ビルド、テストを正とする。

### 同時編集の防止

- CodexとCursorは、同じ作業コピーの同じファイルを同時に編集しない。
- 委譲中、Codexは原則として実装対象ファイルを変更しない。
- 委譲前に既存差分を確認し、Cursorの変更とユーザーの既存変更を区別できる状態にする。

### Cursorから取得する結果

Cursorには、変更したファイル、実装内容、実行コマンド、ビルド・テスト・静的解析・フォーマット結果、UIタスクでの視覚的な変更点、スクリーンショットまたは実行画面の確認結果、実行できなかったコマンドと理由、残る問題・仮定・不確実性を報告させる。

### 委譲後のCodexレビュー

Cursorの完了報告だけで完了と判断しない。使用中のバージョン管理システムのステータスと差分を確認し、Briefとの一致、設計判断、無関係な変更、既存変更の保持、生成物や一時ファイルの混入、報告された検証結果との一致、必要な検証の実施を確認する。

問題があれば、Codexが直接修正するか、問題点を限定した追加Briefを作成して再委譲する。

### 作業報告

作業完了時は必要に応じて、調査結果または原因、実施した変更、変更ファイル、実行した検証と結果、実行できなかった確認、残る問題や注意点を簡潔に報告する。
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->

<!-- AI_SKILLS_WPF_CODEX_RULES_START -->
## WPF Applicability

Apply this block only when the target repository or task is a WPF application, WPF project, XAML surface, or WPF View/ViewModel-related task. Do not apply any part of this block to non-WPF projects or unrelated work.

Apply only the sections relevant to the request. Do not add unnecessary foundations, dependencies, abstractions, screens, or verification steps.

## WPF Skill Routing

- Use `$wpf-app-design` for a new WPF application, foundational architecture, shell, MVVM composition, dependency injection, navigation, dialogs, resources, configuration, logging, testing, or packaging foundations.
- Use `$wpf-polish` for screens, dialogs, controls, XAML, visual hierarchy, interaction states, accessibility, binding, resources, or rendering improvements in an established application.
- Preserve the existing architecture and project conventions. A Skill is not permission to replace working patterns or introduce a second framework.
- Apply the smallest coherent change, and distinguish source review, build verification, tests, runtime smoke testing, and visual inspection honestly.
<!-- AI_SKILLS_WPF_CODEX_RULES_END -->
