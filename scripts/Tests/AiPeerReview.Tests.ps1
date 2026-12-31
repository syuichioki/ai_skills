$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts/Private/SkillManager.ps1')

function Write-FakeAiRunnerFiles {
    param([string]$Destination, [string]$ComponentId = 'component.ai-runner.tools')
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $cliPath = Join-Path $Destination 'AiRunner.Cli.exe'
    $viewerPath = Join-Path $Destination 'AiRunner.Progress.exe'
    [IO.File]::WriteAllText($cliPath, 'fake-cli')
    [IO.File]::WriteAllText($viewerPath, 'fake-viewer')
    $entries = foreach ($file in @($cliPath, $viewerPath)) {
        [pscustomobject]@{ Path = [IO.Path]::GetFileName($file); Sha256 = Get-FileSha256 $file }
    }
    [pscustomobject]@{ Version = 1; ComponentId = $ComponentId; Files = @($entries) } |
        ConvertTo-Json -Depth 5 |
        Set-Content -LiteralPath (Join-Path $Destination '.ai-skills-manifest.json') -Encoding utf8
}

Describe 'External AI review installation' {
    It 'keeps one row and an independent reviewer through all six target and reviewer pairs' {
        Mock Publish-AiRunnerTools { Write-FakeAiRunnerFiles -Destination $Destination -ComponentId $Component.Id }
        $profile = Join-Path $TestDrive 'review-profile'
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $install = @{
            PackageIds = @('ai.peer-review'); RepositoryRoot = $repositoryRoot; DestinationRoot = $profile
            SkipBootstrap = $true; NoBackup = $true
        }
        foreach ($target in @('Codex', 'Cursor', 'Antigravity')) {
            $choices = @(Get-AiPeerReviewChoices -Source $target)
            $choices.Count | Should Be 2
            $choices -contains $target | Should Be $false
            Invoke-SkillManagerOperation @install -Target $target -Reviewer $choices[0] -Action Install
            $row = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target $target | Where-Object { $_.Package.Id -eq 'ai.peer-review' })
            $row.Count | Should Be 1
            $row[0].Reviewer | Should Be $choices[0]
            Invoke-SkillManagerOperation @install -Target $target -Reviewer $choices[1] -Action Reinstall
            $saved = Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target $target | Where-Object { $_.Package.Id -eq 'ai.peer-review' }
            $saved.Reviewer | Should Be $choices[1]
            Get-SkillConsoleRowText -Row $saved -Index 0 -Cursor 0 -Marks @{ 'ai.peer-review' = 'KeepOrInstall' } | Should Match ([regex]::Escape("依頼先 [$($choices[1])]"))
        }

        Invoke-SkillManagerOperation @install -Target Codex -Action Uninstall
        Test-Path -LiteralPath (Join-Path $profile '.codex/skills/ai-peer-review/reviewer.txt') | Should Be $false
        Test-Path -LiteralPath (Join-Path $profile '.cursor/skills/ai-peer-review/reviewer.txt') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profile '.codex/tools/ai-peer-review/Invoke-AiPeerReview.ps1') | Should Be $true
        Test-Path -LiteralPath (Join-Path $profile '.ai-skills/ai-runner/AiRunner.Cli.exe') | Should Be $true
        Invoke-SkillManagerOperation @install -Target Cursor -Action Uninstall
        Invoke-SkillManagerOperation @install -Target Antigravity -Action Uninstall
        Test-Path -LiteralPath (Join-Path $profile '.codex/tools/ai-peer-review/Invoke-AiPeerReview.ps1') | Should Be $false
        Test-Path -LiteralPath (Join-Path $profile '.ai-skills/ai-runner/AiRunner.Cli.exe') | Should Be $false
    }

    It 'does not write files for WhatIf or self-review selection' {
        Mock Publish-AiRunnerTools { Write-FakeAiRunnerFiles -Destination $Destination -ComponentId $Component.Id }
        $profile = Join-Path $TestDrive 'preview-profile'
        $install = @{
            PackageIds = @('ai.peer-review'); RepositoryRoot = $repositoryRoot; DestinationRoot = $profile
            Target = 'Codex'; SkipBootstrap = $true; NoBackup = $true
        }
        Invoke-SkillManagerOperation @install -Action Install -WhatIf
        $message = $null
        try { Invoke-SkillManagerOperation @install -Action Install -Reviewer Codex }
        catch { $message = $_.Exception.Message }
        $message | Should Match '依頼元と異なる AI'
        Test-Path -LiteralPath (Join-Path $profile '.codex/skills/ai-peer-review/reviewer.txt') | Should Be $false
    }

    It 'keeps uninstalled targets NotInstalled when the shared ai-peer-review runner is Changed' {
        Mock Publish-AiRunnerTools { Write-FakeAiRunnerFiles -Destination $Destination -ComponentId $Component.Id }
        $profile = Join-Path $TestDrive 'shared-runner-profile'
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        Invoke-SkillManagerOperation -PackageIds @('ai.peer-review') -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Codex -Reviewer Antigravity -Action Install -SkipBootstrap -NoBackup
        $deployedRunner = Join-Path $profile '.codex/tools/ai-peer-review/Invoke-AiPeerReview.ps1'
        [IO.File]::AppendAllText($deployedRunner, "`n# modified`n")
        $package = $catalog.PackageById['ai.peer-review']
        (Get-SkillPackageState -Package $package -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Codex).State | Should Be 'Changed'
        (Get-SkillPackageState -Package $package -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Cursor).State | Should Be 'NotInstalled'
        (Get-SkillPackageState -Package $package -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Antigravity).State | Should Be 'NotInstalled'
    }

    It 'preserves shared AiRunner tools when uninstalling ai.peer-review on Cursor while Codex ai.peer-review is installed' {
        Mock Publish-AiRunnerTools { Write-FakeAiRunnerFiles -Destination $Destination -ComponentId $Component.Id }
        $profile = Join-Path $TestDrive 'cross-target-profile'
        Invoke-SkillManagerOperation -PackageIds @('ai.peer-review') -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Codex -Reviewer Antigravity -Action Install -SkipBootstrap -NoBackup
        Invoke-SkillManagerOperation -PackageIds @('ai.peer-review') -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Cursor -Reviewer Codex -Action Install -SkipBootstrap -NoBackup
        Test-Path -LiteralPath (Join-Path $profile '.ai-skills/ai-runner/AiRunner.Cli.exe') | Should Be $true

        Invoke-SkillManagerOperation -PackageIds @('ai.peer-review') -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Cursor -Action Uninstall -SkipBootstrap -NoBackup
        Test-Path -LiteralPath (Join-Path $profile '.cursor/skills/ai-peer-review/reviewer.txt') | Should Be $false
        Test-Path -LiteralPath (Join-Path $profile '.ai-skills/ai-runner/AiRunner.Cli.exe') | Should Be $true

        Invoke-SkillManagerOperation -PackageIds @('ai.peer-review') -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Target Codex -Action Uninstall -SkipBootstrap -NoBackup
        Test-Path -LiteralPath (Join-Path $profile '.ai-skills/ai-runner/AiRunner.Cli.exe') | Should Be $false
    }
}

Describe 'External AI review runner' {
    It 'passes the chat summary and actual worktree diff to all adapters in repository cwd and stops for an identical diff' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git repo'
        $worktree = Join-Path $TestDrive 'git worktree'
        $profile = Join-Path $TestDrive 'runner-profile'
        $cliPath = Join-Path $TestDrive 'fake cli'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        & git -C $gitRoot config core.autocrlf false
        [IO.File]::WriteAllText((Join-Path $gitRoot 'tracked.txt'), "original`n")
        & git -C $gitRoot add tracked.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial
        & git -C $gitRoot worktree add --quiet --detach $worktree
        [IO.File]::WriteAllText((Join-Path $worktree 'tracked.txt'), "staged-change`n")
        & git -C $worktree add tracked.txt
        [IO.File]::WriteAllText((Join-Path $worktree 'tracked.txt'), "unstaged-change`n")
        [IO.File]::WriteAllText((Join-Path $worktree '日本語 file.txt'), "new-content`n")
        $fixture = @'
$ErrorActionPreference = 'Stop'
$name = [IO.Path]::GetFileNameWithoutExtension($PSCommandPath)
$cwd = [IO.Path]::GetFullPath((Get-Location).ProviderPath)
$expectedRoot = [IO.Path]::GetFullPath($env:AI_PEER_REVIEW_EXPECTED_ROOT)
if (-not [string]::Equals($cwd, $expectedRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Expected cwd $expectedRoot but got $cwd"
}
if ($name -eq 'agy') {
    [Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
    $request = [Console]::In.ReadLine() | ConvertFrom-Json
    if ($request.event -ne 'user') {
        throw 'Antigravity must receive a stream-json user event from standard input'
    }
    $context = $request.message.content[1].text
    $diff = $request.message.content[2].text
}
elseif ($name -eq 'codex') {
    [Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
    $payload = [Console]::In.ReadToEnd()
    if (-not $payload.Contains('Review context:') -or -not $payload.Contains('Git diff:')) {
        throw 'Codex must receive review context and diff from standard input'
    }
    $context = $payload
    $diff = $payload
}
else {
    if ($args -contains '--help') {
        if ($env:AI_PEER_REVIEW_CURSOR_HELP_MODE -eq 'stock') {
            Write-Output 'Usage: cursor-agent [options] [prompt]'
            Write-Output '  --print  Print response and exit'
            Write-Output '  --mode <mode>  Execution mode'
            Write-Output '  --approve-mcps  Auto-approve MCP servers'
        }
        else {
            Write-Output 'Usage: grok [OPTIONS] [PROMPT]'
            Write-Output '  --allow <RULE>  Permission allow rule'
            Write-Output '  --deny <RULE>   Permission deny rule'
        }
        exit 0
    }
    $addDirIndex = [Array]::IndexOf($args, '--add-dir')
    if ($addDirIndex -lt 0) { throw 'Missing Cursor --add-dir argument' }
    $inputDir = $args[$addDirIndex + 1]
    $diff = [IO.File]::ReadAllText((Join-Path $inputDir 'review.diff'))
    $context = [IO.File]::ReadAllText((Join-Path $inputDir 'review-context.md'))
    if (($args -join ' ') -notmatch 'review-context\.md') { throw 'Missing review context prompt instruction' }
}
if (-not $context.Contains('経緯「入力の順序を保つ」') -or
    -not $context.Contains('制約: 既存の形式を保つ $format')) {
    throw 'Missing review context or its prompt instruction'
}
if ($diff.Contains('revised-change') -and -not $context.Contains('再レビュー: 指摘を受けて順序を修正した')) {
    throw 'Missing updated context on re-review'
}
if ($env:AI_PEER_REVIEW_CHECK_SCOPE -eq 'full') {
    foreach ($marker in @('staged-change', 'unstaged-change', 'new-content', '日本語 file.txt')) {
        if (-not $diff.Contains($marker)) { throw "Missing $marker" }
    }
}
if ($env:AI_PEER_REVIEW_CHECK_SCOPE -eq 'tracked' -and $diff.Contains('new-content')) { throw 'Path restriction did not apply' }
$finding = @{ summary = $name; findings = @(@{ path = 'tracked.txt'; line = 1; title = 'Example'; detail = 'Example finding' }) }
$findingJson = $finding | ConvertTo-Json -Depth 5 -Compress
switch ($name) {
    'codex' {
        $execIndex = [Array]::IndexOf($args, 'exec')
        if ($execIndex -lt 0) { throw 'Missing Codex exec subcommand' }
        $webSearchIndex = [Array]::IndexOf($args, '--web-search')
        if ($webSearchIndex -le $execIndex -or $webSearchIndex -ge $args.Length - 1 -or $args[$webSearchIndex + 1] -ne 'live') {
            throw 'Codex review must pass exec --web-search live to enable live web search'
        }
        if ($args -contains '--search') { throw 'Codex review must not rely on root --search flag for exec' }
        if ($args -notcontains 'read-only') { throw 'Missing Codex read-only sandbox' }
        if ($args -contains 'mcp_servers={}') { throw 'Codex must keep MCP servers enabled during read-only review' }
        if ($args -notcontains '--json') { throw 'Missing Codex --json stream flag' }
        if ($args[-1] -ne '-') { throw 'Codex must read prompt from stdin via -' }
        $outputIndex = [Array]::IndexOf($args, '--output-last-message')
        if ($outputIndex -lt 0) { throw 'Missing Codex --output-last-message' }
        @{ type = 'thread.started'; thread_id = 'test-thread' } | ConvertTo-Json -Compress
        @{ type = 'turn.started' } | ConvertTo-Json -Compress
        @{ type = 'item.completed'; item = @{ type = 'agent_message'; text = $findingJson } } | ConvertTo-Json -Depth 5 -Compress
        @{ type = 'turn.completed'; usage = @{ input_tokens = 10; output_tokens = 5 } } | ConvertTo-Json -Depth 5 -Compress
        [IO.File]::WriteAllText($args[$outputIndex + 1], $findingJson)
    }
    'cursor-agent' {
        if ($args -notcontains 'ask') { throw 'Missing Cursor Ask mode' }
        if ($args -notcontains '--approve-mcps') { throw 'Cursor review must pass --approve-mcps to enable MCP tools' }
        $allowRules = @()
        for ($i = 0; $i -lt $args.Length - 1; $i++) {
            if ($args[$i] -eq '--allow') { $allowRules += $args[$i + 1] }
        }
        $denyRules = @()
        for ($i = 0; $i -lt $args.Length - 1; $i++) {
            if ($args[$i] -eq '--deny') { $denyRules += $args[$i + 1] }
        }
        if ($env:AI_PEER_REVIEW_CURSOR_HELP_MODE -eq 'stock') {
            if ($args -contains '--allow' -or $args -contains '--deny') {
                throw 'Stock Cursor CLI must not receive unsupported --allow/--deny flags'
            }
        }
        else {
            foreach ($requiredAllow in @('*__*', 'Fetch(*)', 'WebFetch(*)', 'WebSearch(*)')) {
                if ($allowRules -notcontains $requiredAllow) {
                    throw "Cursor review is missing required allow rule: $requiredAllow"
                }
            }
            foreach ($requiredDeny in @('*__write_*', '*__replace_*', '*__*_write', '*__send_*', 'context-mode__ctx_purge')) {
                if ($denyRules -notcontains $requiredDeny) {
                    throw "Cursor review is missing required MCP deny rule: $requiredDeny"
                }
            }
        }
        $promptArg = [string]$args[-1]
        if ($promptArg.Contains('invoke any MCP tools')) { throw 'Cursor review prompt must not forbid MCP tools' }
        if (-not $promptArg.Contains('read-only MCP tools')) { throw 'Cursor review prompt must permit read-only MCP tools' }
        if ($args -notcontains 'stream-json') { throw 'Missing Cursor stream-json output format' }
        $wsIndex = [Array]::IndexOf($args, '--workspace')
        if ($wsIndex -lt 0 -or -not [string]::Equals([IO.Path]::GetFullPath($args[$wsIndex + 1]), $expectedRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Cursor --workspace must point to the repository root'
        }
        @{ type = 'system'; subtype = 'init'; model = 'test-cursor' } | ConvertTo-Json -Compress
        @{ type = 'assistant'; message = @{ content = @(@{ text = $findingJson }) } } | ConvertTo-Json -Depth 6 -Compress
        @{ type = 'result'; subtype = 'success'; is_error = $false; result = $findingJson } | ConvertTo-Json -Compress
    }
    'agy' {
        if ($args -contains '--agent') { throw 'Antigravity should not use custom --agent anymore' }
        if ($args -contains '--disable-slash-commands') { throw 'Antigravity must keep slash commands and skills enabled' }
        $timeoutIndex = [Array]::IndexOf($args, '--print-timeout')
        if ($timeoutIndex -lt 0 -or $args[$timeoutIndex + 1] -ne '0s') { throw 'Antigravity must pass --print-timeout 0s' }
        $effortIndex = [Array]::IndexOf($args, '--effort')
        if ($env:AI_PEER_REVIEW_EXPECTED_EFFORT -eq 'none') {
            if ($effortIndex -ge 0) { throw 'Expected no --effort flag for default effort' }
        }
        else {
            $expectedEffort = if ($env:AI_PEER_REVIEW_EXPECTED_EFFORT) { $env:AI_PEER_REVIEW_EXPECTED_EFFORT } else { 'high' }
            if ($effortIndex -lt 0 -or $args[$effortIndex + 1] -ne $expectedEffort) {
                throw "Expected --effort $expectedEffort"
            }
        }
        $settingsIndex = [Array]::IndexOf($args, '--settings')
        if ($settingsIndex -lt 0 -or $args -notcontains '--input-format') { throw 'Missing Antigravity session options' }
        $settings = Get-Content -LiteralPath $args[($settingsIndex + 1)] -Raw | ConvertFrom-Json
        if ($settings.permissions.allow -notcontains 'read_file(*)' -or
            $settings.permissions.allow -notcontains 'read_url(*)' -or
            $settings.permissions.allow -notcontains 'mcp(*)' -or
            $settings.permissions.deny -contains 'mcp(*)' -or
            $settings.permissions.deny -contains 'read_url(*)' -or
            $settings.permissions.deny -notcontains 'execute_url(*)' -or
            $settings.permissions.deny -notcontains 'download_url(*)' -or
            $settings.permissions.deny -notcontains 'write_file(*)' -or
            $settings.permissions.deny -notcontains 'command(*)') {
            throw 'Missing Antigravity read-only permission limits, read_url allow rule, or MCP allow rule'
        }
        @{ event = 'init'; init = @{ tools = @('read_file', 'run_command'); cwd = $cwd } } | ConvertTo-Json -Depth 5 -Compress
        @{ event = 'step_update'; step_update = @{ step_type = 'tool'; tool_name = 'read_file'; state = 'ACTIVE' } } | ConvertTo-Json -Depth 5 -Compress
        @{ event = 'step_update'; step_update = @{ step_type = 'tool'; tool_name = 'read_file'; state = 'DONE' } } | ConvertTo-Json -Depth 5 -Compress
        @{ event = 'step_update'; step_update = @{ step_type = 'tool'; tool_name = 'call_mcp_tool'; state = 'ERROR' } } | ConvertTo-Json -Depth 5 -Compress
        if ($env:AI_PEER_REVIEW_CHECK_SCOPE -eq 'unexpected-write-tool') {
            $unexpectedTool = if ($env:AI_PEER_REVIEW_UNEXPECTED_TOOL) { $env:AI_PEER_REVIEW_UNEXPECTED_TOOL } else { 'write_file' }
            @{ event = 'step_update'; step_update = @{ step_type = 'tool'; tool_name = $unexpectedTool; state = 'DONE' } } | ConvertTo-Json -Depth 5 -Compress
        }
        @{ event = 'result'; result = @{ status = 'SUCCESS'; response = $findingJson } } | ConvertTo-Json -Depth 8 -Compress
    }
}
'@
        foreach ($command in @('codex', 'cursor-agent', 'agy')) {
            [IO.File]::WriteAllText((Join-Path $cliPath "$command.ps1"), $fixture)
        }
        $oldPath = $env:PATH
        $oldScope = $env:AI_PEER_REVIEW_CHECK_SCOPE
        $oldRoot = $env:AI_PEER_REVIEW_EXPECTED_ROOT
        $oldEffort = $env:AI_PEER_REVIEW_EXPECTED_EFFORT
        $oldNoViewer = $env:AI_RUNNER_NO_PROGRESS_VIEWER
        $reviewContext = @'
経緯「入力の順序を保つ」
制約: 既存の形式を保つ $format
'@
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $env:AI_PEER_REVIEW_CHECK_SCOPE = 'full'
            $env:AI_PEER_REVIEW_EXPECTED_ROOT = $worktree
            $env:AI_PEER_REVIEW_EXPECTED_EFFORT = 'high'
            $env:AI_RUNNER_NO_PROGRESS_VIEWER = '1'
            $inputs = @{ SkillDirectory = $profile; RepositoryPath = $worktree; TimeoutSeconds = 15; NoProgressViewer = $true }
            foreach ($target in @('Codex', 'Cursor', 'Antigravity')) {
                foreach ($reviewer in @(Get-AiPeerReviewChoices -Source $target)) {
                    [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), $reviewer)
                    $review = & $runner @inputs -Source $target -ReviewContext $reviewContext | ConvertFrom-Json
                    $review.status | Should Be 'reviewed'
                    $review.reviewer | Should Be $reviewer
                    $review.findings[0].path | Should Be 'tracked.txt'
                    @($review.targetPaths) -contains 'tracked.txt' | Should Be $true
                    @($review.targetPaths) -contains '日本語 file.txt' | Should Be $true
                    $review.elapsedSeconds -ge 0 | Should Be $true
                    $review.stage | Should Be 'completed'
                    $unchanged = & $runner @inputs -Source $target -PreviousHash $review.diffHash -ExpectedReviewer $reviewer | ConvertFrom-Json
                    $unchanged.status | Should Be 'unchanged'
                }
            }
            $env:AI_PEER_REVIEW_CHECK_SCOPE = 'tracked'
            [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Cursor')
            $oldHelpMode = $env:AI_PEER_REVIEW_CURSOR_HELP_MODE
            try {
                $env:AI_PEER_REVIEW_CURSOR_HELP_MODE = 'stock'
                $stockCursor = & $runner @inputs -Source Codex -Path @('tracked.txt') -Base HEAD -ReviewContext $reviewContext | ConvertFrom-Json
                $stockCursor.status | Should Be 'reviewed'
                $stockCursor.reviewer | Should Be 'Cursor'
            }
            finally { $env:AI_PEER_REVIEW_CURSOR_HELP_MODE = $oldHelpMode }
            $missingContext = $null
            try { & $runner @inputs -Source Codex -Path @('tracked.txt') -Base HEAD }
            catch { $missingContext = $_.Exception.Message }
            $missingContext | Should Match '-ReviewContext'
            $filtered = & $runner @inputs -Source Codex -Path @('tracked.txt') -Base HEAD -ReviewContext $reviewContext | ConvertFrom-Json
            $filtered.status | Should Be 'reviewed'
            @($filtered.targetPaths) -contains 'tracked.txt' | Should Be $true
            @($filtered.targetPaths) -contains '日本語 file.txt' | Should Be $false
            [IO.File]::WriteAllText((Join-Path $worktree 'tracked.txt'), "revised-change`n")
            $updatedContext = $reviewContext + "`n再レビュー: 指摘を受けて順序を修正した"
            $revised = & $runner @inputs -Source Codex -Path @('tracked.txt') -Base HEAD -ReviewContext $updatedContext -PreviousHash $filtered.diffHash -ExpectedReviewer Cursor | ConvertFrom-Json
            $revised.status | Should Be 'reviewed'
            $revised.diffHash -eq $filtered.diffHash | Should Be $false
            $empty = & $runner @inputs -Source Codex -Path @('no change.txt') | ConvertFrom-Json
            $empty.status | Should Be 'no_changes'
            $env:AI_PEER_REVIEW_CHECK_SCOPE = 'unexpected-write-tool'
            [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Antigravity')
            $oldUnexpectedTool = $env:AI_PEER_REVIEW_UNEXPECTED_TOOL
            try {
                foreach ($toolName in @('write_file', 'edit_file', 'run_command')) {
                    $env:AI_PEER_REVIEW_UNEXPECTED_TOOL = $toolName
                    $toolFailure = $null
                    try { & $runner @inputs -Source Codex -ReviewContext $updatedContext }
                    catch { $toolFailure = $_.Exception.Message }
                    $toolFailure | Should Match 'non-read-only tool'
                    $toolFailure | Should Match ([regex]::Escape($toolName))
                }
            }
            finally { $env:AI_PEER_REVIEW_UNEXPECTED_TOOL = $oldUnexpectedTool }
        }
        finally {
            $env:PATH = $oldPath
            $env:AI_PEER_REVIEW_CHECK_SCOPE = $oldScope
            $env:AI_PEER_REVIEW_EXPECTED_ROOT = $oldRoot
            $env:AI_PEER_REVIEW_EXPECTED_EFFORT = $oldEffort
            $env:AI_RUNNER_NO_PROGRESS_VIEWER = $oldNoViewer
        }
    }

    It 'fails on Antigravity DEADLINE_EXCEEDED even with exit code 0 and empty response' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git-deadline'
        $profile = Join-Path $TestDrive 'profile-deadline'
        $cliPath = Join-Path $TestDrive 'cli-deadline'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        [IO.File]::WriteAllText((Join-Path $gitRoot 'sample.txt'), "before`n")
        & git -C $gitRoot add sample.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial
        [IO.File]::WriteAllText((Join-Path $gitRoot 'sample.txt'), "after`n")
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Antigravity')
        $fixture = @'
$cwd = (Get-Location).ProviderPath
@{ event = 'init'; init = @{ cwd = $cwd } } | ConvertTo-Json -Compress
@{ event = 'result'; result = @{ status = 'SUCCESS'; response = '' } } | ConvertTo-Json -Compress
[Console]::Error.WriteLine('AGY_ERROR: {"status":"DEADLINE_EXCEEDED","reason":"print_timeout"}')
exit 0
'@
        [IO.File]::WriteAllText((Join-Path $cliPath 'agy.ps1'), $fixture)
        $oldPath = $env:PATH
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $message = $null
            try { & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'deadline regression test' -TimeoutSeconds 10 -NoProgressViewer }
            catch { $message = $_.Exception.Message }
            $message | Should Match 'タイムアウト'
            $message | Should Match '到達段階:'
            $message | Should Match '経過:'
            $message | Should Match 'sample\.txt'
        }
        finally { $env:PATH = $oldPath }
    }

    It 'reports reached stage and target paths on idle timeout and extends while progress events arrive' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git-idle'
        $profile = Join-Path $TestDrive 'profile-idle'
        $cliPath = Join-Path $TestDrive 'cli-idle'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        [IO.File]::WriteAllText((Join-Path $gitRoot 'target.txt'), "before`n")
        & git -C $gitRoot add target.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial
        [IO.File]::WriteAllText((Join-Path $gitRoot 'target.txt'), "after`n")
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Antigravity')
        $fixture = @'
$cwd = (Get-Location).ProviderPath
[Console]::Out.WriteLine((@{ event = 'init'; init = @{ cwd = $cwd } } | ConvertTo-Json -Compress))
[Console]::Out.WriteLine((@{ event = 'step_update'; step_update = @{ step_type = 'user_input'; state = 'DONE' } } | ConvertTo-Json -Compress))
[Console]::Out.Flush()
if ($env:AI_PEER_REVIEW_MODE -eq 'stall') {
    Start-Sleep -Seconds 10
    exit 0
}
for ($i = 0; $i -lt 3; $i++) {
    Start-Sleep -Milliseconds 900
    [Console]::Out.WriteLine((@{ event = 'step_update'; step_update = @{ step_type = 'tool'; tool_name = 'read_file'; state = 'ACTIVE' } } | ConvertTo-Json -Compress))
    [Console]::Out.Flush()
}
$finding = @{ summary = 'kept-alive'; findings = @() } | ConvertTo-Json -Compress
[Console]::Out.WriteLine((@{ event = 'result'; result = @{ status = 'SUCCESS'; response = $finding } } | ConvertTo-Json -Compress))
[Console]::Out.Flush()
'@
        [IO.File]::WriteAllText((Join-Path $cliPath 'agy.ps1'), $fixture)
        $oldPath = $env:PATH
        $oldMode = $env:AI_PEER_REVIEW_MODE
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $env:AI_PEER_REVIEW_MODE = 'stall'
            $stallMessage = $null
            try { & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'idle timeout test' -TimeoutSeconds 2 -NoProgressViewer }
            catch { $stallMessage = $_.Exception.Message }
            $stallMessage | Should Match 'user_input'
            $stallMessage | Should Match 'target\.txt'

            $env:AI_PEER_REVIEW_MODE = 'active'
            $active = & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'active heartbeat test' -TimeoutSeconds 2 -NoProgressViewer | ConvertFrom-Json
            $active.status | Should Be 'reviewed'
            $active.summary | Should Be 'kept-alive'
        }
        finally {
            $env:PATH = $oldPath
            $env:AI_PEER_REVIEW_MODE = $oldMode
        }
    }

    It 'forwards -Effort xhigh and omits --effort when -Effort default is requested' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git-effort'
        $profile = Join-Path $TestDrive 'profile-effort'
        $cliPath = Join-Path $TestDrive 'cli-effort'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        [IO.File]::WriteAllText((Join-Path $gitRoot 'a.txt'), "1`n")
        & git -C $gitRoot add a.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial
        [IO.File]::WriteAllText((Join-Path $gitRoot 'a.txt'), "2`n")
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Antigravity')
        $fixture = @'
$cwd = (Get-Location).ProviderPath
$effortIndex = [Array]::IndexOf($args, '--effort')
$seen = if ($effortIndex -ge 0) { $args[$effortIndex + 1] } else { 'none' }
@{ event = 'init'; init = @{ cwd = $cwd } } | ConvertTo-Json -Compress
$finding = @{ summary = "effort=$seen"; findings = @() } | ConvertTo-Json -Compress
@{ event = 'result'; result = @{ status = 'SUCCESS'; response = $finding } } | ConvertTo-Json -Compress
'@
        [IO.File]::WriteAllText((Join-Path $cliPath 'agy.ps1'), $fixture)
        $oldPath = $env:PATH
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $xhigh = & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'effort test' -Effort xhigh -TimeoutSeconds 10 -NoProgressViewer | ConvertFrom-Json
            $xhigh.summary | Should Be 'effort=xhigh'
            $xhigh.effort | Should Be 'xhigh'

            $default = & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'effort default test' -Effort default -TimeoutSeconds 10 -NoProgressViewer | ConvertFrom-Json
            $default.summary | Should Be 'effort=none'
            $default.effort | Should Be 'default'
        }
        finally { $env:PATH = $oldPath }
    }

    It 'falls back to default Codex model when a large diff triggers early stdout JSONL error before stdin is read' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git-codex-pipe'
        $profile = Join-Path $TestDrive 'profile-codex-pipe'
        $cliPath = Join-Path $TestDrive 'cli-codex-pipe'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        [IO.File]::WriteAllText((Join-Path $gitRoot 'large.txt'), "initial`n")
        & git -C $gitRoot add large.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial
        $largeContent = ('x' * 220000) + "`n"
        [IO.File]::WriteAllText((Join-Path $gitRoot 'large.txt'), $largeContent)
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Codex')
        $fixture = @'
$ErrorActionPreference = 'Stop'
if ($args -notcontains '--ignore-user-config') {
    [Console]::Out.WriteLine('{"type":"turn.failed","error":{"message":"model is not supported when using Codex with a ChatGPT account {\"subreason\":\"model_not_in_accessible_catalog\"}"}}')
    exit 1
}
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
$null = [Console]::In.ReadToEnd()
$outputIndex = [Array]::IndexOf($args, '--output-last-message')
$finding = @{ summary = 'fallback-ok'; findings = @() } | ConvertTo-Json -Depth 5 -Compress
[IO.File]::WriteAllText($args[$outputIndex + 1], $finding)
exit 0
'@
        [IO.File]::WriteAllText((Join-Path $cliPath 'codex.ps1'), $fixture)
        $oldPath = $env:PATH
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $result = & $runner -Source Cursor -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'large diff pipe fallback test' -TimeoutSeconds 30 -NoProgressViewer | ConvertFrom-Json
            $result.status | Should Be 'reviewed'
            $result.usedCodexDefault | Should Be $true
            $result.summary | Should Be 'fallback-ok'
        }
        finally { $env:PATH = $oldPath }
    }

    It 'splits large diffs for Cursor into <=800-line chunks with review-index.md and gates optional flags on --help' {
        $runner = Join-Path $repositoryRoot 'tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $gitRoot = Join-Path $TestDrive 'git-cursor-split'
        $profile = Join-Path $TestDrive 'profile-cursor-split'
        $cliPath = Join-Path $TestDrive 'cli-cursor-split'
        New-Item -ItemType Directory -Path $gitRoot, $profile, $cliPath | Out-Null
        & git -C $gitRoot init --quiet
        & git -C $gitRoot config core.autocrlf false
        [IO.File]::WriteAllText((Join-Path $gitRoot 'init.txt'), "init`n")
        & git -C $gitRoot add init.txt
        & git -C $gitRoot -c user.name=Test -c user.email=test@example.invalid commit --quiet -m Initial

        # 6 ファイル x 210 行 = 1,260 行超の差分（800 行上限で必ず分割される）
        for ($i = 1; $i -le 6; $i++) {
            $lines = 1..210 | ForEach-Object { "file-$i line-$_" }
            [IO.File]::WriteAllText((Join-Path $gitRoot "part-$i.txt"), (($lines -join "`n") + "`n"))
        }
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Cursor')

        $fixture = @'
$ErrorActionPreference = 'Stop'
if ($args -contains '--help') {
    if ($env:AI_PEER_REVIEW_CURSOR_HELP_MODE -eq 'stock') {
        Write-Output 'Usage: cursor-agent [options] [prompt]'
        Write-Output '  --print  Print response and exit'
        Write-Output '  --mode <mode>  Execution mode'
        Write-Output '  --approve-mcps  Auto-approve MCP servers'
    }
    else {
        Write-Output 'Usage: grok [OPTIONS] [PROMPT]'
        Write-Output '  --allow <RULE>  Permission allow rule'
        Write-Output '  --deny <RULE>   Permission deny rule'
        Write-Output '  --no-memory     Disable memory'
        Write-Output '  --no-subagents  Disable subagents'
        Write-Output '  --rules <RULES> Extra rules'
    }
    exit 0
}
$addDirIndex = [Array]::IndexOf($args, '--add-dir')
if ($addDirIndex -lt 0) { throw 'Missing --add-dir' }
$inputDir = $args[$addDirIndex + 1]
$indexFile = Join-Path $inputDir 'review-index.md'
if (-not (Test-Path -LiteralPath $indexFile -PathType Leaf)) { throw 'Missing review-index.md' }
$indexText = [IO.File]::ReadAllText($indexFile)
for ($i = 1; $i -le 6; $i++) {
    if (-not $indexText.Contains("part-$i.txt")) { throw "review-index.md missing part-$i.txt" }
}
$diffsDir = Join-Path $inputDir 'diffs'
if (-not (Test-Path -LiteralPath $diffsDir -PathType Container)) { throw 'Missing diffs directory for large diff' }
$chunkFiles = @(Get-ChildItem -LiteralPath $diffsDir -Filter 'part-*.diff' | Sort-Object Name)
if ($chunkFiles.Count -lt 2) { throw "Expected at least 2 chunk files, got $($chunkFiles.Count)" }
foreach ($chunk in $chunkFiles) {
    $lineCount = @(Get-Content -LiteralPath $chunk.FullName).Count
    if ($lineCount -gt 800) { throw "$($chunk.Name) exceeded 800 lines: $lineCount" }
}
$promptArg = [string]$args[-1]
if (-not $promptArg.Contains('review-index.md')) { throw 'Prompt missing review-index.md instruction' }
if (-not $promptArg.Contains('split diff file(s)')) { throw 'Prompt missing split diff instruction' }
if (-not $promptArg.Contains('do not read the unsplit review.diff')) { throw 'Prompt must instruct not to read unsplit review.diff' }
if ($env:AI_PEER_REVIEW_CURSOR_HELP_MODE -eq 'stock') {
    foreach ($flag in @('--allow', '--deny', '--no-memory', '--no-subagents', '--rules')) {
        if ($args -contains $flag) { throw "Stock Cursor CLI must not receive $flag" }
    }
}
else {
    foreach ($flag in @('--allow', '--deny', '--no-memory', '--no-subagents', '--rules')) {
        if ($args -notcontains $flag) { throw "Grok-backed Cursor CLI must receive $flag" }
    }
}
$finding = @{ summary = "split-ok:$($chunkFiles.Count)"; findings = @() } | ConvertTo-Json -Compress
@{ type = 'system'; subtype = 'init'; model = 'test-cursor' } | ConvertTo-Json -Compress
@{ type = 'assistant'; message = @{ content = @(@{ text = $finding }) } } | ConvertTo-Json -Depth 6 -Compress
@{ type = 'result'; subtype = 'success'; is_error = $false; result = $finding } | ConvertTo-Json -Compress
'@
        [IO.File]::WriteAllText((Join-Path $cliPath 'cursor-agent.ps1'), $fixture)
        $oldPath = $env:PATH
        $oldHelpMode = $env:AI_PEER_REVIEW_CURSOR_HELP_MODE
        try {
            $env:PATH = $cliPath + [IO.Path]::PathSeparator + $oldPath
            $env:AI_PEER_REVIEW_CURSOR_HELP_MODE = 'grok'
            $grokResult = & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'large split diff grok test' -TimeoutSeconds 30 -NoProgressViewer | ConvertFrom-Json
            $grokResult.status | Should Be 'reviewed'
            $grokResult.summary | Should Match '^split-ok:'

            $env:AI_PEER_REVIEW_CURSOR_HELP_MODE = 'stock'
            $stockResult = & $runner -Source Codex -SkillDirectory $profile -RepositoryPath $gitRoot -ReviewContext 'large split diff stock test' -TimeoutSeconds 30 -NoProgressViewer | ConvertFrom-Json
            $stockResult.status | Should Be 'reviewed'
            $stockResult.summary | Should Match '^split-ok:'
        }
        finally {
            $env:PATH = $oldPath
            $env:AI_PEER_REVIEW_CURSOR_HELP_MODE = $oldHelpMode
        }
    }
}
