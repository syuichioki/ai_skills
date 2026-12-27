# Skill: wpf-polish (Cursor)

## 概要

既存 WPF アプリケーションの画面・ダイアログ・コントロールについて、見た目と操作の明瞭さを改善するための Cursor skill です。既存の MVVM、バインディング、コマンド、検証、ナビゲーション、ResourceDictionary を壊さずに磨きます。

## 詳細

導入物の中心は `.cursor/skills/wpf-polish` です。共通 AGENTS 案内、Cursor 向け WPF ガイダンス、`.cursor/rules/wpf-development.mdc` も更新されます。

主なモード:

- audit: 編集せずに問題を優先度付きで指摘
- plan: ファイル単位の改善計画や Brief を作成
- implement: 最小の一貫した変更で polish を実施

対象例はウィンドウ、ページ、ダイアログ、UserControl、設定画面、高密度フォーム、DataGrid、各種状態表示です。基盤づくりは `wpf-app-design`、実行時確認は任意アドオン `wpf-visual-check` を使います。Codex 版と同系統で、導入先と Cursor Rules が異なります。

## 効果

- Cursor 上で WPF 画面改善の判断基準を固定できる
- 既存パターンを保ったまま視覚品質を上げられる
- Rules 経由で継続的に polish 観点を適用しやすい
- visual-check アドオンと組み合わせて実行確認へつなげる

## AIの内部動作の留意事項

- 見た目変更でもバインディングやスタイル継承に影響し得る
- 広範囲テーマ刷新は差分が大きくなりやすい
- WinUI / MAUI / Avalonia / Web UI には使わない
- 実行確認なしでは実画面の崩れを見落とすことがある

## 前提条件

- Cursor が利用できること
- 対象が既存の WPF プロジェクトであること
- 実行確認まで行う場合はビルド可能な環境が必要

## 向いている用途 / 向いていない用途

向いている用途:

- Cursor での既存画面 polish
- XAML レビューと改善実装
- Cursor Rules 付きの WPF UI 標準化

向いていない用途:

- 新規アプリ基盤設計（`wpf-app-design`）
- 実行スクリーンショット確認そのもの（`wpf-visual-check`）
- UI 以外のアーキテクチャ刷新が主目的の作業
