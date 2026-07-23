@{
    Components = @(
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
