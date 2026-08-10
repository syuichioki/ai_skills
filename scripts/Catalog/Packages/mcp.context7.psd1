@{
    Package = @{
        Id = 'mcp.context7'
        DisplayName = 'MCP: Context7'
        Tool = 'MCP'
        Prerequisites = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
            }
        )
        LegacyComponents = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.context7-skill', 'component.cursor.context7-skill', 'component.codex.context7-guidance', 'component.cursor.context7-guidance', 'component.cursor.context7-rule', 'component.cursor.context7-mcp', 'component.codex.context7-mcp')
        TargetComponents = @{
            Codex = @('component.common.codex-guidance', 'component.codex.context7-skill', 'component.codex.context7-guidance', 'component.codex.context7-mcp')
            Cursor = @('component.common.cursor-guidance', 'component.cursor.context7-skill', 'component.cursor.context7-guidance', 'component.cursor.context7-rule', 'component.cursor.context7-mcp')
            Antigravity = @('component.antigravity.common-guidance', 'component.antigravity.context7-skill', 'component.antigravity.context7-guidance', 'component.antigravity.context7-mcp')
        }
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.context7-skill', 'component.cursor.context7-skill', 'component.codex.context7-guidance', 'component.cursor.context7-guidance', 'component.cursor.context7-rule', 'component.cursor.context7-mcp', 'component.codex.context7-mcp', 'component.antigravity.common-guidance', 'component.antigravity.context7-skill', 'component.antigravity.context7-guidance', 'component.antigravity.context7-mcp')
    }
    Components = @(
        @{
            Id = 'component.codex.context7-skill'
            DisplayName = 'Codex Context7 Skill'
            Kind = 'Directory'
            Source = '.codex/skills/context7'
            Destination = '.codex/skills/context7'
        }
        @{
            Id = 'component.cursor.context7-skill'
            DisplayName = 'Cursor Context7 Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/context7'
            Destination = '.cursor/skills/context7'
        }
        @{
            Id = 'component.codex.context7-guidance'
            DisplayName = 'Codex Context7 guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_END -->'
        }
        @{
            Id = 'component.cursor.context7-guidance'
            DisplayName = 'Cursor Context7 guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_END -->'
        }
        @{
            Id = 'component.cursor.context7-rule'
            DisplayName = 'Cursor Context7 rule'
            Kind = 'File'
            Source = '.cursor/rules/context7.mdc'
            Destination = '.cursor/rules/context7.mdc'
        }
        @{
            Id = 'component.cursor.context7-mcp'
            DisplayName = 'Cursor Context7 MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/context7.cursor.mcp.json'
            Destination = '.cursor/mcp.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('context7')
        }
        @{
            Id = 'component.codex.context7-mcp'
            DisplayName = 'Codex Context7 MCP entry'
            Kind = 'TomlTableMerge'
            Source = 'config/mcp/context7.codex.toml'
            Destination = '.codex/config.toml'
            ManagedTables = @('mcp_servers.context7')
        }
        @{
            Id = 'component.antigravity.context7-skill'
            DisplayName = 'Antigravity Context7 Skill'
            Kind = 'Directory'
            Source = '.antigravity/skills/context7'
            Destination = '.gemini/config/skills/context7'
        }
        @{
            Id = 'component.antigravity.context7-guidance'
            DisplayName = 'Antigravity Context7 guidance'
            Kind = 'GuidanceBlock'
            Source = '.antigravity/GEMINI.md'
            Destination = '.gemini/GEMINI.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CONTEXT7_END -->'
        }
        @{
            Id = 'component.antigravity.context7-mcp'
            DisplayName = 'Antigravity Context7 MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/context7.antigravity.mcp.json'
            Destination = '.gemini/config/mcp_config.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('context7')
        }
    )
}
