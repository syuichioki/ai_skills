@{
    Components = @(
        @{
            Id = 'component.common.codex-guidance'
            DisplayName = 'Common agent guidance for Codex'
            Kind = 'GuidanceBlock'
            Source = 'config/AGENTS.common.md'
            Destination = '.codex/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_START -->'
            EndMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_END -->'
        }
        @{
            Id = 'component.common.cursor-guidance'
            DisplayName = 'Common agent guidance for Cursor'
            Kind = 'GuidanceBlock'
            Source = 'config/AGENTS.common.md'
            Destination = '.cursor/AGENTS.md'
            StartMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_START -->'
            EndMarker = '<!-- AI_SKILLS_COMMON_GUIDANCE_END -->'
        }
    )
}
