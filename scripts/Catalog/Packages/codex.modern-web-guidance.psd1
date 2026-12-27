@{
    Package = @{
        Id = 'codex.modern-web-guidance'
        DisplayName = 'Skill: modern-web-guidance'
        Tool = 'Codex'
        Optional = $true
        Prerequisites = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
                MinVersion = '22.0.0'
            }
        )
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
