function Get-AiPeerReviewChoices {
    param([Parameter(Mandatory)][ValidateSet('Codex', 'Cursor', 'Antigravity')][string]$Source)

    @('Codex', 'Cursor', 'Antigravity') | Where-Object { $_ -ne $Source }
}

function Get-AiPeerReviewSetting {
    param(
        [Parameter(Mandatory)][ValidateSet('Codex', 'Cursor', 'Antigravity')][string]$Source,
        [Parameter(Mandatory)][string]$SkillDirectory
    )

    $path = Join-Path $SkillDirectory 'reviewer.txt'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $value = [IO.File]::ReadAllText($path).Trim()
        Get-AiPeerReviewChoices -Source $Source | Where-Object { $_ -eq $value }
    }
}

function Get-AiPeerReviewCli {
    param([Parameter(Mandatory)][ValidateSet('Codex', 'Cursor', 'Antigravity')][string]$Reviewer)

    switch ($Reviewer) {
        'Codex' {
            @{
                Commands = @('codex')
                LocalPaths = @('Programs/OpenAI/Codex/bin/codex.exe')
                Installer = 'https://chatgpt.com/codex/install.ps1'
                Status = @('login', 'status')
                Login = @('login')
            }
        }
        'Cursor' {
            @{
                Commands = @('cursor-agent', 'agent')
                LocalPaths = @('cursor-agent/cursor-agent.ps1', 'cursor-agent/agent.ps1')
                Installer = 'https://cursor.com/install?win32=true'
                Status = @('status', '--format', 'json')
                Login = @('login')
            }
        }
        'Antigravity' {
            @{
                Commands = @('agy')
                LocalPaths = @('agy/bin/agy.exe')
                Installer = 'https://antigravity.google/cli/install.ps1'
                Status = @('usage', '--json')
                Login = @('acp', '--login')
            }
        }
    }
}

function Find-AiPeerReviewCli {
    param([Parameter(Mandatory)][string]$Reviewer)

    $cli = Get-AiPeerReviewCli -Reviewer $Reviewer
    foreach ($name in $cli.Commands) {
        $command = Get-Command -Name $name -CommandType Application, ExternalScript -All -ErrorAction SilentlyContinue |
            Where-Object { [IO.Path]::GetExtension($_.Source) -in @('.exe', '.ps1') } | Select-Object -First 1
        if ($command) { return $command.Source }
    }
    if ($env:LOCALAPPDATA) {
        foreach ($path in $cli.LocalPaths) {
            $installed = Join-Path $env:LOCALAPPDATA $path
            if (Test-Path -LiteralPath $installed -PathType Leaf) { return $installed }
        }
    }
}
