@{
    Package = @{
        Id = 'mcp.codegraph'
        DisplayName = 'MCP: CodeGraph'
        Tool = 'MCP'
        PreferInstaller = 'CodeGraph'
        Prerequisites = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
            }
            @{
                Id = 'codegraph'
                DisplayName = 'codegraph'
                CheckCommand = 'codegraph'
                NpmPackage = '@colbymchenry/codegraph'
            }
        )
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.codegraph-skill', 'component.cursor.codegraph-skill', 'component.codex.codegraph-guidance', 'component.cursor.codegraph-guidance', 'component.cursor.codegraph-mcp', 'component.codex.codegraph-mcp')
    }
    Components = @(
        @{
            Id = 'component.codex.codegraph-skill'
            DisplayName = 'Codex CodeGraph Skill'
            Kind = 'Directory'
            Source = '.codex/skills/codegraph'
            Destination = '.codex/skills/codegraph'
        }
        @{
            Id = 'component.cursor.codegraph-skill'
            DisplayName = 'Cursor CodeGraph Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/codegraph'
            Destination = '.cursor/skills/codegraph'
        }
        @{
            Id = 'component.codex.codegraph-guidance'
            DisplayName = 'Codex CodeGraph guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CODEGRAPH_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CODEGRAPH_END -->'
        }
        @{
            Id = 'component.cursor.codegraph-guidance'
            DisplayName = 'Cursor CodeGraph guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_MCP_CODEGRAPH_START -->'
            EndMarker = '<!-- AI_SKILLS_MCP_CODEGRAPH_END -->'
        }
        @{
            Id = 'component.cursor.codegraph-mcp'
            DisplayName = 'Cursor CodeGraph MCP entry'
            Kind = 'JsonMerge'
            Source = 'config/mcp/codegraph.cursor.mcp.json'
            Destination = '.cursor/mcp.json'
            RootKey = 'mcpServers'
            ManagedKeys = @('codegraph')
            SkipIfInstallerSucceeded = $true
        }
        @{
            Id = 'component.codex.codegraph-mcp'
            DisplayName = 'Codex CodeGraph MCP entry'
            Kind = 'TomlTableMerge'
            Source = 'config/mcp/codegraph.codex.toml'
            Destination = '.codex/config.toml'
            ManagedTables = @('mcp_servers.codegraph')
            SkipIfInstallerSucceeded = $true
        }
    )
}
