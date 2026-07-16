# ai_skills

CodexからCursor CLIへ実装を委譲するSkillと、その進捗を表示するローカルツールを管理します。

## セットアップ

Windows x64、.NET 10 SDK、.NET 10 Windows Desktop Runtimeが必要です。次の同期スクリプトは、C# CLIとWPFビューアをRelease公開してから、Skillとともに利用者プロファイルへ配置します。

```powershell
& 'C:\pg\ai_skills\scripts\Copy-CodexSkills.ps1'
```

配置先は次のとおりです。公開済みEXEはリポジトリへコミットしません。

- `%USERPROFILE%\.codex\skills\delegate-to-cursor`
- `%USERPROFILE%\.codex\tools\cursor-delegate`
- `%USERPROFILE%\.codex\AGENTS.md` 内のCursor実装委譲ルール
- `%USERPROFILE%\.cursor\AGENTS.md` 内のCodex委譲ルール

既存の同名Skillとツールは同期前に `%USERPROFILE%\.codex\backups\ai_skills\` へ退避します。CodexとCursorのグローバル `AGENTS.md` は全体を上書きせず、マーカー付きの管理ブロックだけを追加または更新します。Codex側の既存マーカーなし `Cursor implementation delegation` 節は、マーカー付きルールへ移行します。Cursor側のマーカーなし `Codex委譲モード` 記載はユーザー管理の内容として保持します。変更内容だけを確認する場合は `-WhatIf` を指定してください。

## 委譲と進捗表示

通常の委譲は従来どおりPowerShellスクリプトから起動します。PowerShellは引数互換と終了コードの中継だけを担い、C# CLIがCursor JSONLの解析、成果物保存、進捗配信を担当します。

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Invoke-CursorDelegate.ps1" `
  -Workspace 'C:\path\to\repository' `
  -BriefPath "$env:USERPROFILE\.codex\delegations\example\implementation-brief.md"
```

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
dotnet build .\tools\CursorDelegate\CursorDelegate.sln
dotnet test .\tools\CursorDelegate\CursorDelegate.sln --no-build
Invoke-Pester .\.codex\skills\delegate-to-cursor\tests
```

実Cursorを使う検証の前には `agent --version` と `agent status` を確認してください。読み取り専用の確認には、委譲スクリプトの `-Mode plan` または `-Mode ask` を使えます。
