# Skill: delegate-to-cursor (Codex)

## 概要

Codex が調査・設計・レビューを担当したうえで、境界の明確な実装作業だけを Cursor CLI（`agent`）へ委譲するための skill と支援ツール群です。同一チェックアウトを両方のエージェントが同時編集しない運用を前提にします。

## 詳細

導入後、Codex 側に `delegate-to-cursor` skill が配置され、Implementation Brief の作成・委譲・結果確認の手順が使えるようになります。あわせて Codex / Cursor 双方の AGENTS 案内、および公開済みの共通 AI 実行 CLI / 進捗ビューア（`AiRunner.Cli.exe` / `AiRunner.Progress.exe`）が利用者プロファイルへ配置されます。

主な流れは次のとおりです。

- Codex がコードベース調査と設計判断を完了する
- タスク用ディレクトリに Implementation Brief を書く
- Cursor CLI に Brief 範囲の実装だけを依頼する
- Codex が差分レビューと最終検証を行う

WPF など見た目が重要な作業では、Brief 内の制約の範囲で Cursor が視覚判断を持ち、可能な場合は実行画面での確認も行います。

## 効果

- 調査と実装の役割分担がはっきりし、手戻りを減らせる
- Codex のコンテキストを実装細部で消耗しにくくなる
- 委譲境界・完了条件・検証コマンドを Brief に固定できる
- 進捗ビューアで委譲状況を追いやすい

## AIの内部動作の留意事項

- Cursor CLI（`agent`）の導入と認証が別途必要
- Brief が曖昧だと Cursor が範囲外実装や再調査を行いやすい
- 同一 worktree での並行編集は禁止（競合・破壊的差分の原因）
- 委譲成果物や一時ディレクトリの管理が必要になる
- 認証情報や API キーを Brief / ログに書いてはならない

## 前提条件

- Windows x64
- .NET 10 SDK / Desktop Runtime（委譲ツール公開・実行用）
- Cursor CLI（`agent`）が利用可能でログイン済みであること

## 向いている用途 / 向いていない用途

向いている用途:

- 調査済みのバグ修正や限定的な機能追加
- Brief で境界を切れる WPF 画面実装
- Codex がレビュー責任を持ち続けたい委譲

向いていない用途:

- 要件が未決のまま丸投げする作業
- 大規模リファクタや横断的設計変更の一括委譲
- Cursor Desktop ランチャだけを前提にした運用
