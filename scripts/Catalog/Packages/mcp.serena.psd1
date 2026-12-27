@{
    Package = @{
        Id = 'mcp.serena'
        DisplayName = 'MCP: Serena'
        Tool = 'MCP'
        Prerequisites = @(
            @{
                Id = 'uv'
                DisplayName = 'uv (uvx)'
                CheckCommand = 'uv'
                AlternateCommands = @('uvx')
                WingetId = 'astral-sh.uv'
                Fallback = 'AstralUvScript'
                UpgradeOnReinstall = $true
                SelfUpgrade = 'UvSelfUpdate'
            }
            @{
                Id = 'git'
                DisplayName = 'Git'
                CheckCommand = 'git'
                WingetId = 'Git.Git'
            }
        )
        LegacyComponents = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.serena-skill', 'component.cursor.serena-skill', 'component.codex.serena-guidance', 'component.cursor.serena-guidance', 'component.cursor.serena-mcp', 'component.codex.serena-mcp')
        TargetComponents = @{
            Codex = @('component.common.codex-guidance', 'component.codex.serena-skill', 'component.codex.serena-guidance', 'component.codex.serena-mcp')
            Cursor = @('component.common.cursor-guidance', 'component.cursor.serena-skill', 'component.cursor.serena-guidance', 'component.cursor.serena-mcp')
            Antigravity = @('component.antigravity.common-guidance', 'component.antigravity.serena-skill', 'component.antigravity.serena-guidance', 'component.antigravity.serena-mcp')
        }
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.serena-skill', 'component.cursor.serena-skill', 'component.codex.serena-guidance', 'component.cursor.serena-guidance', 'component.cursor.serena-mcp', 'component.codex.serena-mcp', 'component.antigravity.common-guidance', 'component.antigravity.serena-skill', 'component.antigravity.serena-guidance', 'component.antigravity.serena-mcp')
    }
    Components = @(
        @{
            Id = 'component.codex.serena-skill'
            DisplayName = 'Codex Serena Skill'
            Kind = 'Directory'
            Source = '.codex/skills/serena'
            Destination = '.codex/skills/serena'
        }
        @{
            Id = 'component.cursor.serena-skill'
            DisplayName = 'Cursor Serena Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/serena'
            Destination = '.cursor/skills/serena'
        }
        @{
            Id = 'component.codex.serena-guidance'
            DisplayName = 'Codex Serena guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_SERENA_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_SERENA_END -->'
        }
        @{
            Id = 'component.cursor.serena-guidance'
            DisplayName = 'Cursor Serena guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_SERENA_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_SERENA_END -->'
        }
        @{
            Id = 'component.cursor.serena-mcp'
            DisplayName = 'Cursor Serena MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/serena.cursor.mcp.json'
            Destination = '.cursor/mcp.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('serena')
        }
        @{
            Id = 'component.codex.serena-mcp'
            DisplayName = 'Codex Serena MCP entry'
            Kind = 'TomlTableMerge'
            Source = 'config/mcp/serena.codex.toml'
            Destination = '.codex/config.toml'
            ManagedTables = @('mcp_servers.serena')
        }
        @{
            Id = 'component.antigravity.serena-skill'
            DisplayName = 'Antigravity Serena Skill'
            Kind = 'Directory'
            Source = '.antigravity/skills/serena'
            Destination = '.gemini/config/skills/serena'
        }
        @{
            Id = 'component.antigravity.serena-guidance'
            DisplayName = 'Antigravity Serena guidance'
            Kind = 'GuidanceBlock'
            Source = '.antigravity/GEMINI.md'
            Destination = '.gemini/GEMINI.md'
            StartMarker = '<!-- AI_SKILLS_MCP_SERENA_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_SERENA_END -->'
        }
        @{
            Id = 'component.antigravity.serena-mcp'
            DisplayName = 'Antigravity Serena MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/serena.antigravity.mcp.json'
            Destination = '.gemini/config/mcp_config.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('serena')
        }
    )
}
