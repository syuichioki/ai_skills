@{
    Package = @{
        Id = 'codex.delegate-to-cursor'
        DisplayName = 'Codex: delegate-to-cursor'
        Tool = 'Codex'
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.delegate-skill', 'component.codex.delegation-guidance', 'component.cursor.delegation-guidance', 'component.cursor.delegate-tools')
    }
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
    )
}
