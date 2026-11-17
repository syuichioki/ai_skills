@{
    Package = @{
        Id = 'codex.modern-web-guidance'
        DisplayName = 'Codex: modern-web-guidance'
        Tool = 'Codex'
        Optional = $true
        Components = @('component.codex.modern-web-guidance')
    }
    Components = @(
        @{
            Id = 'component.codex.modern-web-guidance'
            DisplayName = 'Codex Modern Web Guidance Skill'
            Kind = 'Directory'
            Source = '.codex/skills/modern-web-guidance'
            Destination = '.codex/skills/modern-web-guidance'
        }
    )
}
