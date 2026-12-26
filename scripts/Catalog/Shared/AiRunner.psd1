@{
    Components = @(
        @{
            Id = 'component.ai-runner.tools'
            DisplayName = 'AI runner CLI and WPF progress viewer'
            Kind = 'PublishedDirectory'
            Destination = '.ai-skills/ai-runner'
            ManifestName = '.ai-skills-manifest.json'
            RequiredFiles = @('AiRunner.Cli.exe', 'AiRunner.Progress.exe')
            Projects = @(
                'tools/AiRunner/src/AiRunner.Cli/AiRunner.Cli.csproj'
                'tools/AiRunner/src/AiRunner.Progress/AiRunner.Progress.csproj'
            )
        }
    )
}
