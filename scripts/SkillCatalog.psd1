@{
    Version = 1

    Packages = @(
        @{
            Id = 'codex.delegate-to-cursor'
            DisplayName = 'Codex: delegate-to-cursor'
            Tool = 'Codex'
            Components = @(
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
            Components = @('component.codex.wpf-app-design', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'codex.wpf-polish'
            DisplayName = 'Codex: wpf-polish'
            Tool = 'Codex'
            Components = @('component.codex.wpf-polish', 'component.codex.wpf-guidance')
        }
        @{
            Id = 'cursor.wpf-app-design'
            DisplayName = 'Cursor: wpf-app-design'
            Tool = 'Cursor'
            Components = @('component.cursor.wpf-app-design', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
        @{
            Id = 'cursor.wpf-polish'
            DisplayName = 'Cursor: wpf-polish'
            Tool = 'Cursor'
            Components = @('component.cursor.wpf-polish', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
        }
    )

    Components = @(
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
    )
}
