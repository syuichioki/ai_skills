@{
    Package = @{
        Id = 'ai.peer-review'
        DisplayName = '外部AIレビュー'
        Tool = 'AI'
        Optional = $true
        Components = @('component.ai-runner.tools', 'component.ai-review.runner', 'component.codex.ai-review', 'component.cursor.ai-review', 'component.antigravity.ai-review')
        TargetComponents = @{
            Codex = @('component.ai-runner.tools', 'component.ai-review.runner', 'component.codex.ai-review')
            Cursor = @('component.ai-runner.tools', 'component.ai-review.runner', 'component.cursor.ai-review')
            Antigravity = @('component.ai-runner.tools', 'component.ai-review.runner', 'component.antigravity.ai-review')
        }
    }
    Components = @(
        @{
            Id = 'component.codex.ai-review'
            DisplayName = 'Codex 外部AIレビュー'
            Kind = 'Directory'
            Source = '.codex/skills/ai-peer-review'
            Destination = '.codex/skills/ai-peer-review'
            ReviewSource = 'Codex'
            IgnoreFiles = @('reviewer.txt')
        }
        @{
            Id = 'component.cursor.ai-review'
            DisplayName = 'Cursor 外部AIレビュー'
            Kind = 'Directory'
            Source = '.cursor/skills/ai-peer-review'
            Destination = '.cursor/skills/ai-peer-review'
            ReviewSource = 'Cursor'
            IgnoreFiles = @('reviewer.txt')
        }
        @{
            Id = 'component.antigravity.ai-review'
            DisplayName = 'Antigravity 外部AIレビュー'
            Kind = 'Directory'
            Source = '.antigravity/skills/ai-peer-review'
            Destination = '.gemini/config/skills/ai-peer-review'
            ReviewSource = 'Antigravity'
            IgnoreFiles = @('reviewer.txt')
        }
    )
}
