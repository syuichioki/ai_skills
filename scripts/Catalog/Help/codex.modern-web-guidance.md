# Modern Web Guidance (Codex)

## 概要

HTML・CSS・ブラウザー API の設計やレビューで、Google Chrome の Modern Web Guidance を参照するための任意スキルです。

## 対象作業

フォームやダイアログの操作、レスポンシブレイアウト、アクセシビリティ、対応ブラウザーとフォールバックの確認に使います。React や MUI 固有の API は Context7 で調べます。

## 前提条件

公式 CLI（`@latest`）の実行には Node.js 22 以上と `npx.cmd` が必要です。初回取得には npm レジストリへの接続が必要です。

## 導入

Skill Manager で `Skill: modern-web-guidance` を選択するか、リポジトリのルートで次を実行します。

```powershell
.\scripts\Manage-Skills.ps1 -Action Install -SkillId codex.modern-web-guidance
```

## CLI の動作

実行シェルで `DISABLE_TELEMETRY=1` を設定します。CLI を利用できない場合は、[公式ガイドの一覧](https://developer.chrome.com/docs/modern-web-guidance/guides)を参照します。

## 削除

Skill Manager で選択を外すか、導入時の `-Action Install` を `-Action Uninstall` に変更して実行します。
