@{
    Package = @{
        Id = 'cursor.wpf-polish'
        DisplayName = 'Cursor: wpf-polish'
        Tool = 'Cursor'
        Components = @('component.common.codex-guidance', 'component.common.cursor-guidance', 'component.cursor.wpf-polish', 'component.cursor.wpf-guidance', 'component.cursor.wpf-rule')
    }
    Components = @(
        @{
            Id = 'component.cursor.wpf-polish'
            DisplayName = 'Cursor wpf-polish Skill'
            Kind = 'Directory'
            Source = '.cursor/skills/wpf-polish'
            Destination = '.cursor/skills/wpf-polish'
        }
    )
}
