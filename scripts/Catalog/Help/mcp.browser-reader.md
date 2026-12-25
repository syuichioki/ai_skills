# MCP: Browser Reader

## 概要

Browser Reader は、Cloudflare 等の人間確認で通常の HTTP 取得がブロックされるページや、普段使いの Chrome / Edge でログイン済み・他拡張（Infy Scroll 等）適用後の**生きた DOM 構造**を、**読み取り専用**で AI（Codex / Cursor / Antigravity）へ共有するためのローカル MCP ＋ Chrome 拡張機能（MV3）パッケージです。

**網羅的・大量のデータ取得には使用しません。特定の 1〜数ページを取得・調査する際のみ利用してください。**

## 詳細

このパッケージは次を導入します（任意導入パッケージ：`Manage-Skills.ps1` から個別選択）。

- ローカル MCP サーバーと `127.0.0.1` ブリッジ（`%USERPROFILE%\.ai-skills\browser-reader\server\`、Node.js 22 標準モジュールのみ・外部 npm 依存ゼロ）
- Chrome / Edge 向け Manifest V3 拡張機能（`%USERPROFILE%\.ai-skills\browser-reader\extension\`）
- Codex / Cursor / Antigravity の `browser-reader` Skill、MCP 設定、ガイダンスブロック（Cursor は互換 `.mdc` ルール含む）
- ランダム 256-bit 共有トークンとポート設定の自動生成（`runtime\bridge-config.json` / `extension\config.local.json`）

安全設計:

- クリック・入力・フォーム送信などの操作系ツールは一切持たない（読み取りと AI オープンタブのクローズのみ）
- 普段開いている未共有タブは AI から一切見えない
- AI が新規タブで初回ドメインを開いた場合は、ページ上部に `[このタブだけ許可 / このドメインを今後自動許可 / 拒否]` の確認バーを表示
- 同時 AI オープン上限は既定 3 タブ（オプション画面で変更可）
- 機密ドメイン（メール・パスワードマネージャ等）は既定の拒否リストで常にブロック

## 効果

- DevTools の Console スニペット実行・コピペ往復なしで、実レンダリング後の DOM 構造やリンク形式をそのまま AI が確認できる
- 普段使いの Chrome / Edge のログイン状態や既存拡張の適用結果を維持したまま調査できる
- 自動化フラグ（`--enable-automation`）が付かないため、Cloudflare 確認画面が人間操作で自然に通る
- 共有タブの再利用と別オリジン遷移時の自動解除により、誤読取やタブ乱立を防げる

## Chrome 拡張の初回読み込みと削除

公式 Google Chrome はセキュリティ制約により、Chrome Web Store 外のローカル拡張をレジストリや `--load-extension` でサイレント追加することを禁止しています。そのため Chrome 側の UI 操作のみ初回 1 回だけ必要です。

1. `Manage-Skills.ps1 -Action Install -SkillId mcp.browser-reader -Target <AI>` を実行（配置パスがクリップボードへコピーされます）
2. Chrome（または Edge）で `chrome://extensions/`（`edge://extensions/`）を開く
3. 右上の「デベロッパー モード」を ON にする
4. 「パッケージ化されていない拡張機能を読み込む」を押して `%USERPROFILE%\.ai-skills\browser-reader\extension` を選択する

更新（Reinstall）時はファイルが上書きされ（トークンは維持）、Chrome 側で「再読み込み」を押すだけで反映されます。Uninstall 時はブリッジ停止・トークン削除・配置フォルダ削除が自動で行われます（拡張一覧のカード自体を消す場合のみ Chrome 側で「削除」を押します）。

## AIの内部動作の留意事項

- **網羅的・大量のデータ収集やサイト巡回には絶対に使用しない**（特定の 1〜数ページ限定）
- Cloudflare 確認画面（`needs_human_verification`）や初回ドメイン許可バー（`awaiting_user_consent`）が返ったら、自動再試行ループや回避を試みず、必ずユーザー操作を待つ
- ユーザーが開いた既存タブを AI から閉じることはできない
- 拡張機能は `127.0.0.1` と共有トークン、`Origin` 検証で保護されたローカルブリッジのみへ接続する

## 前提条件

- Node.js LTS（Node.js 22 推奨）
- Google Chrome または Microsoft Edge
- Codex / Cursor / Antigravity のいずれか

## 向いている用途 / 向いていない用途

向いている用途:

- Cloudflare 等の人間確認で弾かれた特定の 1〜数ページの本文・DOM 調査
- 普段使いブラウザでログイン済み、または Infy Scroll 等の拡張適用後の実 DOM 構造確認
- すでにブラウザで開いている 1 タブをワンクリック共有しての反復的なセレクタ調査

向いていない用途:

- **網羅的なデータ取得・大量ページの巡回・スクレイピング**
- ブラウザ上のボタンクリックやフォーム入力などの自動操作
- 通常の公開 URL で通常の HTTP 取得や Web 検索だけで完結する調査
