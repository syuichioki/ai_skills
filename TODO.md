# TODO

## Cursor実行のキャンセル

Cursor CLIが安全な中断要求、終了コード、成果物整合性を明確に提供することを確認した後、WPFビューアに確認ダイアログ付きの中断要求を追加する。強制終了は行わず、CLI・stdout・`cursor-result.md`・`progress-test-result.json` の結果を一致させる。

## SVN委譲方式

- SVN対応は今回の実装対象外とする。
- 現行クライアントで`svn shelve`が使用可能か未確定。
- 次回、SVNサーバのあるPCで以下を比較する。
  - タスク単位の別checkout＋`svn diff`/patch
  - SVNブランチへのcheckpoint commit＋merge
  - 同一working copyの退避・復元
- 自動revertや未確認の作業コピー上書きは行わない。
- 方式確定後、Gitと共通のRepositoryAdapterへ接続する。
