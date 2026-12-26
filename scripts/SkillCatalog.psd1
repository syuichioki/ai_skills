@{
    Version = 2

    # The index intentionally contains only package metadata and references.
    # Full package/component definitions are loaded by SkillCatalogLoader.ps1.
    PackageFiles = @(
        @{
            Id = 'codex.delegate-to-cursor'
            File = 'Catalog/Packages/codex.delegate-to-cursor.psd1'
            DisplayName = 'Codex: delegate-to-cursor'
            Description = 'Cursor CLIへ実装作業を委譲'
            Tool = 'Codex'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.delegate-skill', 'component.codex.delegation-guidance', 'component.cursor.delegation-guidance', 'component.ai-runner.tools')
        }
        @{
            Id = 'codex.wpf-app-design'
            File = 'Catalog/Packages/codex.wpf-app-design.psd1'
            DisplayName = 'Codex: wpf-app-design'
            Description = 'WPFアプリの設計・基盤構築'
            Tool = 'Codex'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-app-design', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'codex.wpf-polish'
            File = 'Catalog/Packages/codex.wpf-polish.psd1'
            DisplayName = 'Codex: wpf-polish'
            Description = 'WPF画面のUI改善・レビュー'
            Tool = 'Codex'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-polish', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'codex.wpf-polish.visual-check'
            File = 'Catalog/Packages/codex.wpf-polish.visual-check.psd1'
            DisplayName = 'WPF visual verification addon'
            Description = 'WPF画面の実表示を確認'
            Tool = 'Codex'
            Optional = $true
            ParentPackageId = 'codex.wpf-polish'
            RequiresPackages = @('codex.wpf-polish')
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-visual-check', 'component.codex.wpf-polish-addon-guidance')
        }
        @{
            Id = 'codex.modern-web-guidance'
            File = 'Catalog/Packages/codex.modern-web-guidance.psd1'
            DisplayName = 'Codex: modern-web-guidance'
            Description = 'HTML・CSS・ブラウザー API の設計ガイド'
            Tool = 'Codex'
            Optional = $true
            Components = @('component.codex.modern-web-guidance')
        }
        @{
            Id = 'cursor.wpf-app-design'
            File = 'Catalog/Packages/cursor.wpf-app-design.psd1'
            DisplayName = 'Cursor: wpf-app-design'
            Description = 'WPFアプリの設計・基盤構築'
            Tool = 'Cursor'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-app-design', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
            Id = 'cursor.wpf-polish'
            File = 'Catalog/Packages/cursor.wpf-polish.psd1'
            DisplayName = 'Cursor: wpf-polish'
            Description = 'WPF画面のUI改善・レビュー'
            Tool = 'Cursor'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-polish', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
            Id = 'cursor.wpf-polish.visual-check'
            File = 'Catalog/Packages/cursor.wpf-polish.visual-check.psd1'
            DisplayName = 'WPF visual verification addon'
            Description = 'WPF画面の実表示を確認'
            Tool = 'Cursor'
            Optional = $true
            ParentPackageId = 'cursor.wpf-polish'
            RequiresPackages = @('cursor.wpf-polish')
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-visual-check', 'component.cursor.wpf-polish-addon-guidance')
        }
        @{
            Id = 'mcp.serena'
            File = 'Catalog/Packages/mcp.serena.psd1'
            DisplayName = 'MCP: Serena'
            Description = 'セマンティックなコード調査・編集'
            Tool = 'MCP'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.serena-skill', 'component.cursor.serena-skill', 'component.codex.serena-guidance', 'component.cursor.serena-guidance', 'component.cursor.serena-mcp', 'component.codex.serena-mcp', 'component.antigravity.common-guidance', 'component.antigravity.serena-skill', 'component.antigravity.serena-guidance', 'component.antigravity.serena-mcp')
        }
        @{
            Id = 'mcp.context-mode'
            File = 'Catalog/Packages/mcp.context-mode.psd1'
            DisplayName = 'MCP: Context Mode'
            Description = '大量出力・複数ファイルの解析'
            Tool = 'MCP'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.context-mode-skill', 'component.cursor.context-mode-skill', 'component.codex.context-mode-guidance', 'component.cursor.context-mode-guidance', 'component.cursor.context-mode-rule', 'component.cursor.context-mode-mcp', 'component.cursor.context-mode-hooks', 'component.codex.context-mode-mcp', 'component.codex.context-mode-hooks', 'component.antigravity.common-guidance', 'component.antigravity.context-mode-skill', 'component.antigravity.context-mode-guidance', 'component.antigravity.context-mode-mcp')
        }
        @{
            Id = 'mcp.context7'
            File = 'Catalog/Packages/mcp.context7.psd1'
            DisplayName = 'MCP: Context7'
            Description = '外部ライブラリの最新ドキュメント'
            Tool = 'MCP'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.context7-skill', 'component.cursor.context7-skill', 'component.codex.context7-guidance', 'component.cursor.context7-guidance', 'component.cursor.context7-rule', 'component.cursor.context7-mcp', 'component.codex.context7-mcp', 'component.antigravity.common-guidance', 'component.antigravity.context7-skill', 'component.antigravity.context7-guidance', 'component.antigravity.context7-mcp')
        }
        @{
            Id = 'mcp.codegraph'
            File = 'Catalog/Packages/mcp.codegraph.psd1'
            DisplayName = 'MCP: CodeGraph'
            Description = '呼出関係・影響範囲の解析'
            Tool = 'MCP'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.codegraph-skill', 'component.cursor.codegraph-skill', 'component.codex.codegraph-guidance', 'component.cursor.codegraph-guidance', 'component.cursor.codegraph-mcp', 'component.codex.codegraph-mcp', 'component.antigravity.common-guidance', 'component.antigravity.codegraph-skill', 'component.antigravity.codegraph-guidance', 'component.antigravity.codegraph-mcp')
        }
        @{
            Id = 'mcp.browser-reader'
            File = 'Catalog/Packages/mcp.browser-reader.psd1'
            DisplayName = 'MCP: Browser Reader'
            Description = '実ブラウザ経由のページ読取・DOM調査'
            Tool = 'MCP'
            Optional = $true
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.browser-reader.server', 'component.browser-reader.extension', 'component.codex.browser-reader-skill', 'component.cursor.browser-reader-skill', 'component.codex.browser-reader-guidance', 'component.cursor.browser-reader-guidance', 'component.cursor.browser-reader-rule', 'component.cursor.browser-reader-mcp', 'component.codex.browser-reader-mcp', 'component.antigravity.common-guidance', 'component.antigravity.browser-reader-skill', 'component.antigravity.browser-reader-guidance', 'component.antigravity.browser-reader-mcp')
        }
        @{
            Id = 'ai.peer-review'
            File = 'Catalog/Packages/ai.peer-review.psd1'
            DisplayName = '外部AIレビュー'
            Description = '選んだAIに作業中の差分をレビュー依頼'
            Tool = 'AI'
            Optional = $true
            Components = @('component.ai-runner.tools', 'component.ai-review.runner', 'component.codex.ai-review', 'component.cursor.ai-review', 'component.antigravity.ai-review')
        }
    )

    SharedComponentFiles = @(
        @{
            File = 'Catalog/Shared/Common.psd1'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.antigravity.common-guidance')
        }
        @{
            File = 'Catalog/Shared/Wpf.psd1'
            Components = @('component.codex.wpf-guidance', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
            File = 'Catalog/Shared/AiPeerReview.psd1'
            Components = @('component.ai-review.runner')
        }
        @{
            File = 'Catalog/Shared/AiRunner.psd1'
            Components = @('component.ai-runner.tools')
        }
    )
}
