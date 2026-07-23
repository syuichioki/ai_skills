@{
    Package = @{
        Id = 'cursor.wpf-app-design'
        DisplayName = 'Cursor: wpf-app-design'
        Tool = 'Cursor'
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-app-design', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
    }
    Components = @(
        @{
            Id = 'component.cursor.wpf-app-design'
            DisplayName = 'Cursor wpf-app-design Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/wpf-app-design'
            Destination = '.cursor/skills/wpf-app-design'
        }
    )
}
