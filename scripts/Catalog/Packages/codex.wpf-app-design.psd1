@{
    Package = @{
        Id = 'codex.wpf-app-design'
        DisplayName = 'Codex: wpf-app-design'
        Tool = 'Codex'
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.codex.wpf-app-design', 'component.codex.wpf-guidance')
    }
    Components = @(
        @{
            Id = 'component.codex.wpf-app-design'
            DisplayName = 'Codex wpf-app-design Skill'
            Kind = 'Directory'
            Source = '.codex/skills/wpf-app-design'
            Destination = '.codex/skills/wpf-app-design'
        }
    )
}
