# Skill: wpf-app-design (Cursor)

## 概要

新しい WPF アプリケーションの基盤設計・スキャフォールド・評価を行うための Cursor skill です。ソリューション構成、MVVM、DI、シェル／ナビゲーション、設定、ログ、例外処理、ResourceDictionary、テスト、パッケージングなど、最初の縦スライスまでを対象にします。

## 詳細

導入物の中心は `.cursor/skills/wpf-app-design` です。あわせて共通 AGENTS 案内、Cursor 向け WPF ガイダンス、および `.cursor/rules/wpf-development.mdc` が配置／更新されます。

skill は要求に応じて次のモードで動作します。

- assess: 既存基盤の過不足や矛盾を編集なしで評価
- plan: ファイル単位の基盤計画や実装 Brief を作成
- scaffold: 基盤を作成／改修し、代表的な縦スライスを実装

既存アプリでは現行アーキテクチャを尊重し、必要以上のフレームワーク追加や二重化を避けます。画面の見た目磨きや個別画面追加だけが目的の場合は `wpf-polish` を使います。Codex 版と同系統の内容ですが、導入先と Cursor Rules の有無が異なります。

## 効果

- Cursor 上でも一貫した WPF 基盤判断ができる
- `wpf-development.mdc` によりプロジェクトルールとして再利用しやすい
- 過剰設計を抑えつつ必要な基盤だけを段階導入できる
- polish / visual-check との役割分担が明確になる

## AIの内部動作の留意事項

- 小規模ツールに対して基盤一式を入れると過剰になることがある
- WinUI / MAUI / Avalonia / Web UI には適用しない
- 既存の独自構成がある場合、推奨パターンの押し込みに注意
- ドメイン設計・DB・API・セキュリティレビューの代替にはならない

## 前提条件

- Cursor が利用できること
- 対象が WPF（.NET）プロジェクトであること
- 大規模変更時は .NET SDK とソリューション構成の把握が必要

## 向いている用途 / 向いていない用途

向いている用途:

- Cursor 上での新規 WPF 立ち上げ
- 既存 WPF 基盤の評価と整理
- Cursor Rules 込みの WPF 開発標準化

向いていない用途:

- 既存画面の見た目改善だけ（`wpf-polish`）
- 実行画面の視覚確認だけ（`wpf-visual-check`）
- WPF 以外の UI フレームワーク
