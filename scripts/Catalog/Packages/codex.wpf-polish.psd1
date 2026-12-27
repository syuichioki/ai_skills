@{
    Package = @{
        Id = 'codex.wpf-polish'
        DisplayName = 'Skill: wpf-polish'
        Tool = 'Codex'
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-polish', 'component.codex.wpf-guidance')
    }
    Components = @(
        @{
            Id = 'component.codex.wpf-polish'
            DisplayName = 'Codex wpf-polish Skill'
            Kind = 'Directory'
            Source = '.codex/skills/wpf-polish'
            Destination = '.codex/skills/wpf-polish'
        }
    )
}
