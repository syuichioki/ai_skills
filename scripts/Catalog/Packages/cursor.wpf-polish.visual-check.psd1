@{
    Package = @{
        Id = 'cursor.wpf-polish.visual-check'
        DisplayName = 'WPF visual verification addon'
        Tool = 'Cursor'
        Optional = $true
        ParentPackageId = 'cursor.wpf-polish'
        RequiresPackages = @('cursor.wpf-polish')
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-visual-check', 'component.cursor.wpf-polish-addon-guidance')
    }
    Components = @(
        @{
            Id = 'component.cursor.wpf-visual-check'
            DisplayName = 'Cursor WPF visual-check Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/wpf-visual-check'
            Destination = '.cursor/skills/wpf-visual-check'
        }
        @{
            Id = 'component.cursor.wpf-polish-addon-guidance'
            DisplayName = 'Cursor WPF polish visual-check guidance'
            Kind = 'GuidanceBlock'
            Source = '.cursor/AGENTS.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_WPF_POLISH_ADDON_START -->'
            EndMarker = '<!-- AI_SKILLS_WPF_POLISH_ADDON_END -->'
        }
    )
}
