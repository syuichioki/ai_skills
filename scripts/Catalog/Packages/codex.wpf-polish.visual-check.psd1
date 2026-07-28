@{
    Package = @{
        Id = 'codex.wpf-polish.visual-check'
        DisplayName = 'WPF visual verification addon'
        Tool = 'Codex'
        Optional = $true
        ParentPackageId = 'codex.wpf-polish'
        RequiresPackages = @('codex.wpf-polish')
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-visual-check', 'component.codex.wpf-polish-addon-guidance')
    }
    Components = @(
        @{
            Id = 'component.codex.wpf-visual-check'
            DisplayName = 'Codex WPF visual-check Skill'
            Kind = 'Directory'
            Source = '.codex/skills/wpf-visual-check'
            Destination = '.codex/skills/wpf-visual-check'
        }
        @{
            Id = 'component.codex.wpf-polish-addon-guidance'
            DisplayName = 'Codex WPF polish visual-check guidance'
            Kind = 'GuidanceBlock'
            Source = '.codex/AGENTS.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_WPF_POLISH_ADDON_START -->'
            EndMarker = '<!-- AI_SKILLS_WPF_POLISH_ADDON_END -->'
        }
    )
}
