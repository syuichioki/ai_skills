@{
    Version = 1

    Packages = @(
        @{
            Id = 'codex.delegate-to-cursor'
            DisplayName = 'Codex: delegate-to-cursor'
            Tool = 'Codex'
            Components = @(
                'component.common.codex-guidance'
                'component.common.cursor-guidance'
                'component.codex.delegate-skill'
                'component.codex.delegation-guidance'
                'component.cursor.delegation-guidance'
                'component.cursor.delegate-tools'
            )
        }
        @{
            Id = 'codex.wpf-app-design'
            DisplayName = 'Codex: wpf-app-design'
            Tool = 'Codex'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-app-design', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'codex.wpf-polish'
            DisplayName = 'Codex: wpf-polish'
            Tool = 'Codex'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-polish', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'cursor.wpf-app-design'
            DisplayName = 'Cursor: wpf-app-design'
            Tool = 'Cursor'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-app-design', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
            Id = 'cursor.wpf-polish'
            DisplayName = 'Cursor: wpf-polish'
            Tool = 'Cursor'
            Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-polish', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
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
                }
                @{
                    Id = 'git'
                    DisplayName = 'Git'
                    CheckCommand = 'git'
                    WingetId = 'Git.Git'
                }
            )
            Components = @(
                'component.common.codex-guidance'
                'component.common.cursor-guidance'
                'component.codex.serena-skill'
                'component.cursor.serena-skill'
                'component.codex.serena-guidance'
                'component.cursor.serena-guidance'
                'component.cursor.serena-mcp'
                'component.codex.serena-mcp'
            )
        }
        @{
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
            Components = @(
                'component.common.codex-guidance'
                'component.common.cursor-guidance'
                'component.codex.context-mode-skill'
                'component.cursor.context-mode-skill'
                'component.codex.context-mode-guidance'
                'component.cursor.context-mode-guidance'
                'component.cursor.context-mode-rule'
                'component.cursor.context-mode-mcp'
                'component.cursor.context-mode-hooks'
                'component.codex.context-mode-mcp'
                'component.codex.context-mode-hooks'
            )
        }
        @{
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
            Components = @(
                'component.common.codex-guidance'
                'component.common.cursor-guidance'
                'component.codex.context7-skill'
                'component.cursor.context7-skill'
                'component.codex.context7-guidance'
                'component.cursor.context7-guidance'
                'component.cursor.context7-rule'
                'component.cursor.context7-mcp'
                'component.codex.context7-mcp'
            )
        }
        @{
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
            Components = @(
                'component.common.codex-guidance'
                'component.common.cursor-guidance'
                'component.codex.codegraph-skill'
                'component.cursor.codegraph-skill'
                'component.codex.codegraph-guidance'
                'component.cursor.codegraph-guidance'
                'component.cursor.codegraph-mcp'
                'component.codex.codegraph-mcp'
            )
        }
    )

    Components = @(
        @{
            Id = 'component.common.codex-guidance'
            DisplayName = 'Common agent guidance for Codex'
            Kind = 'GuidanceBlock'
            Source = 'config/AGENTS.common.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_START -->'
            EndMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_END -->'
        }
        @{
            Id = 'component.common.cursor-guidance'
            DisplayName = 'Common agent guidance for Cursor'
            Kind = 'GuidanceBlock'
            Source = 'config/AGENTS.common.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_START -->'
            EndMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_END -->'
        }
        @{
            Id = 'component.codex.delegate-skill'
            DisplayName = 'Codex delegate-to-cursor Skill'
            Kind = 'Directory'
            Source = '.codex/skills/delegate-to-cursor'
            Destination = '.codex/skills/delegate-to-cursor'
        }
        @{
            Id = 'component.codex.delegation-guidance'
            DisplayName = 'Codex cursor delegation guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->'
            EndMarker = '<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->'
        }
        @{
            Id = 'component.cursor.delegation-guidance'
            DisplayName = 'Cursor Codex delegation guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->'
            EndMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->'
        }
        @{
            Id = 'component.cursor.delegate-tools'
            DisplayName = 'Cursor delegation CLI and WPF viewer'
            Kind = 'PublishedDirectory'
            Destination = '.codex/tools/cursor-delegate'
            ManifestName = '.ai-skills-manifest.json'
            RequiredFiles = @('CursorDelegate.Cli.exe', 'CursorDelegate.Progress.exe')
            Projects = @(
                'tools/CursorDelegate/src/CursorDelegate.Cli/CursorDelegate.Cli.csproj'
                'tools/CursorDelegate/src/CursorDelegate.Progress/CursorDelegate.Progress.csproj'
            )
        }
        @{
            Id = 'component.codex.wpf-app-design'
            DisplayName = 'Codex wpf-app-design Skill'
            Kind = 'Directory'
            Source = '.codex/skills/wpf-app-design'
            Destination = '.codex/skills/wpf-app-design'
        }
        @{
            Id = 'component.codex.wpf-polish'
            DisplayName = 'Codex wpf-polish Skill'
            Kind = 'Directory'
            Source = '.codex/skills/wpf-polish'
            Destination = '.codex/skills/wpf-polish'
        }
        @{
            Id = 'component.codex.wpf-guidance'
            DisplayName = 'Codex WPF guidance block'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_WPF_CODEX_RULES_START -->'
            EndMarker = '<!-- AI_SKILLS_WPF_CODEX_RULES_END -->'
        }
        @{
            Id = 'component.cursor.wpf-app-design'
            DisplayName = 'Cursor wpf-app-design Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/wpf-app-design'
            Destination = '.cursor/skills/wpf-app-design'
        }
        @{
            Id = 'component.cursor.wpf-polish'
            DisplayName = 'Cursor wpf-polish Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/wpf-polish'
            Destination = '.cursor/skills/wpf-polish'
        }
        @{
            Id = 'component.cursor.wpf-guidance'
            DisplayName = 'Cursor WPF guidance block'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->'
            EndMarker = '<!-- AI_SKILLS_WPF_CURSOR_RULES_END -->'
        }
        @{
            Id = 'component.cursor.wpf-rule'
            DisplayName = 'Cursor WPF project rule'
            Kind = 'File'
            Source = '.cursor/rules/wpf-development.mdc'
            Destination = '.cursor/rules/wpf-development.mdc'
        }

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
