@{
    Package = @{
        Id = 'mcp.context-mode'
        DisplayName = 'MCP: Context Mode'
        Tool = 'MCP'
        Prerequisites = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
            }
            @{
                Id = 'context-mode'
                DisplayName = 'context-mode'
                CheckCommand = 'context-mode'
                NpmPackage = 'context-mode'
            }
        )
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.context-mode-skill', 'component.cursor.context-mode-skill', 'component.codex.context-mode-guidance', 'component.cursor.context-mode-guidance', 'component.cursor.context-mode-rule', 'component.cursor.context-mode-mcp', 'component.cursor.context-mode-hooks', 'component.codex.context-mode-mcp', 'component.codex.context-mode-hooks')
    }
    Components = @(
        @{
            Id = 'component.codex.context-mode-skill'
            DisplayName = 'Codex Context Mode Skill'
            Kind = 'Directory'
            Source = '.codex/skills/context-mode'
            Destination = '.codex/skills/context-mode'
        }
        @{
            Id = 'component.cursor.context-mode-skill'
            DisplayName = 'Cursor Context Mode Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/context-mode'
            Destination = '.cursor/skills/context-mode'
        }
        @{
            Id = 'component.codex.context-mode-guidance'
            DisplayName = 'Codex Context Mode guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->'
        }
        @{
            Id = 'component.cursor.context-mode-guidance'
            DisplayName = 'Cursor Context Mode guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->'
        }
        @{
            Id = 'component.cursor.context-mode-rule'
            DisplayName = 'Cursor Context Mode rule'
            Kind = 'File'
            Source = '.cursor/rules/context-mode.mdc'
            Destination = '.cursor/rules/context-mode.mdc'
        }
        @{
            Id = 'component.cursor.context-mode-mcp'
            DisplayName = 'Cursor Context Mode MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/context-mode.cursor.mcp.json'
            Destination = '.cursor/mcp.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('context-mode')
        }
        @{
            Id = 'component.cursor.context-mode-hooks'
            DisplayName = 'Cursor Context Mode hooks'
            Kind = 'JsonMerge'
            Source = 'config/mcp/context-mode.cursor.hooks.json'
            Destination = '.cursor/hooks.json'
            MergeMode = 'HooksByCommand'
            ManagedCommandSubstring = 'context-mode hook cursor'
        }
        @{
            Id = 'component.codex.context-mode-mcp'
            DisplayName = 'Codex Context Mode MCP entry'
            Kind = 'TomlTableMerge'
            Source = 'config/mcp/context-mode.codex.toml'
            Destination = '.codex/config.toml'
            ManagedTables = @('mcp_servers.context-mode', 'mcp_servers.context-mode.env')
        }
        @{
            Id = 'component.codex.context-mode-hooks'
            DisplayName = 'Codex Context Mode hooks'
            Kind = 'JsonMerge'
            Source = 'config/mcp/context-mode.codex.hooks.json'
            Destination = '.codex/hooks.json'
            MergeMode = 'HooksByCommand'
            ManagedCommandSubstring = 'context-mode hook codex'
        }
    )
}
