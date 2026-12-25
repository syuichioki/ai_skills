@{
    Package = @{
        Id = 'mcp.browser-reader'
        DisplayName = 'MCP: Browser Reader'
        Tool = 'MCP'
        Optional = $true
        Prerequisites = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
            }
        )
        LegacyComponents = @(
            'component.common.codex-guidance'
            'component.common.cursor-guidance'
            'component.browser-reader.server'
            'component.browser-reader.extension'
            'component.codex.browser-reader-skill'
            'component.cursor.browser-reader-skill'
            'component.codex.browser-reader-guidance'
            'component.cursor.browser-reader-guidance'
            'component.cursor.browser-reader-rule'
            'component.cursor.browser-reader-mcp'
            'component.codex.browser-reader-mcp'
        )
        TargetComponents = @{
            Codex = @(
                'component.common.codex-guidance'
                'component.browser-reader.server'
                'component.browser-reader.extension'
                'component.codex.browser-reader-skill'
                'component.codex.browser-reader-guidance'
                'component.codex.browser-reader-mcp'
            )
            Cursor = @(
                'component.common.cursor-guidance'
                'component.browser-reader.server'
                'component.browser-reader.extension'
                'component.cursor.browser-reader-skill'
                'component.cursor.browser-reader-guidance'
                'component.cursor.browser-reader-rule'
                'component.cursor.browser-reader-mcp'
            )
            Antigravity = @(
                'component.antigravity.common-guidance'
                'component.browser-reader.server'
                'component.browser-reader.extension'
                'component.antigravity.browser-reader-skill'
                'component.antigravity.browser-reader-guidance'
                'component.antigravity.browser-reader-mcp'
            )
        }
        Components = @(
            'component.common.codex-guidance'
            'component.common.cursor-guidance'
            'component.browser-reader.server'
            'component.browser-reader.extension'
            'component.codex.browser-reader-skill'
            'component.cursor.browser-reader-skill'
            'component.codex.browser-reader-guidance'
            'component.cursor.browser-reader-guidance'
            'component.cursor.browser-reader-rule'
            'component.cursor.browser-reader-mcp'
            'component.codex.browser-reader-mcp'
            'component.antigravity.common-guidance'
            'component.antigravity.browser-reader-skill'
            'component.antigravity.browser-reader-guidance'
            'component.antigravity.browser-reader-mcp'
        )
    }
    Components = @(
        @{
            Id = 'component.browser-reader.server'
            DisplayName = 'Browser Reader MCP server and local bridge'
            Kind = 'Directory'
            Source = 'tools/BrowserReader/server'
            Destination = '.ai-skills/browser-reader/server'
        }
        @{
            Id = 'component.browser-reader.extension'
            DisplayName = 'Browser Reader Chrome/Edge MV3 extension'
            Kind = 'Directory'
            Source = 'tools/BrowserReader/extension'
            Destination = '.ai-skills/browser-reader/extension'
            IgnoreFiles = @('config.local.json')
            RequireBrowserReaderRuntime = $true
        }
        @{
            Id = 'component.codex.browser-reader-skill'
            DisplayName = 'Codex Browser Reader Skill'
            Kind = 'Directory'
            Source = '.codex/skills/browser-reader'
            Destination = '.codex/skills/browser-reader'
        }
        @{
            Id = 'component.cursor.browser-reader-skill'
            DisplayName = 'Cursor Browser Reader Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/browser-reader'
            Destination = '.cursor/skills/browser-reader'
        }
        @{
            Id = 'component.codex.browser-reader-guidance'
            DisplayName = 'Codex Browser Reader guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_END -->'
        }
        @{
            Id = 'component.cursor.browser-reader-guidance'
            DisplayName = 'Cursor Browser Reader guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_END -->'
        }
        @{
            Id = 'component.cursor.browser-reader-rule'
            DisplayName = 'Cursor Browser Reader rule'
            Kind = 'File'
            Source = '.cursor/rules/browser-reader.mdc'
            Destination = '.cursor/rules/browser-reader.mdc'
        }
        @{
            Id = 'component.cursor.browser-reader-mcp'
            DisplayName = 'Cursor Browser Reader MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/browser-reader.cursor.mcp.json'
            Destination = '.cursor/mcp.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('browser-reader')
        }
        @{
            Id = 'component.codex.browser-reader-mcp'
            DisplayName = 'Codex Browser Reader MCP entry'
            Kind = 'TomlTableMerge'
            Source = 'config/mcp/browser-reader.codex.toml'
            Destination = '.codex/config.toml'
            ManagedTables = @('mcp_servers.browser-reader')
        }
        @{
            Id = 'component.antigravity.browser-reader-skill'
            DisplayName = 'Antigravity Browser Reader Skill'
            Kind = 'Directory'
            Source = '.antigravity/skills/browser-reader'
            Destination = '.gemini/config/skills/browser-reader'
        }
        @{
            Id = 'component.antigravity.browser-reader-guidance'
            DisplayName = 'Antigravity Browser Reader guidance'
            Kind = 'GuidanceBlock'
            Source = '.antigravity/GEMINI.md'
            Destination = '.gemini/GEMINI.md'
            StartMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_BROWSER_READER_END -->'
        }
        @{
            Id = 'component.antigravity.browser-reader-mcp'
            DisplayName = 'Antigravity Browser Reader MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/browser-reader.antigravity.mcp.json'
            Destination = '.gemini/config/mcp_config.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('browser-reader')
        }
    )
}
