Set-StrictMode -Version Latest

function Get-CodexHookEventSnakeName {
    param([Parameter(Mandatory)][string]$EventName)
    switch ($EventName) {
        'PreToolUse' { return 'pre_tool_use' }
        'PostToolUse' { return 'post_tool_use' }
        'SessionStart' { return 'session_start' }
        'UserPromptSubmit' { return 'user_prompt_submit' }
        'PreCompact' { return 'pre_compact' }
        'Stop' { return 'stop' }
        default {
            return ([regex]::Replace($EventName, '([a-z0-9])([A-Z])', '$1_$2')).ToLowerInvariant()
        }
    }
}

function Get-CodexUnapprovedHooks {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $hooksPath = Join-Path $DestinationRoot '.codex\hooks.json'
    if (-not (Test-Path -LiteralPath $hooksPath -PathType Leaf)) {
        return @()
    }

    try {
        $hooksDoc = Get-Content -Raw -LiteralPath $hooksPath | ConvertFrom-Json
    }
    catch {
        return @()
    }

    if ($null -eq $hooksDoc -or -not ($hooksDoc.PSObject.Properties.Name -contains 'hooks') -or $null -eq $hooksDoc.hooks) {
        return @()
    }

    $configPath = Join-Path $DestinationRoot '.codex\config.toml'
    $approvedKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        $configText = [IO.File]::ReadAllText($configPath)
        $matches = [regex]::Matches($configText, '(?m)^\s*\[hooks\.state\.(?:"([^"]+)"|''([^'']+)'')\]\s*$')
        foreach ($m in $matches) {
            $rawKey = if ($m.Groups[1].Success) { $m.Groups[1].Value.Replace('\\', '\') } else { $m.Groups[2].Value }
            # hooks.json のパス表記ゆれを避けるため "<snake_event>:<group>:<hook>" 末尾キーで照合する
            if ($rawKey -match ':([a-z_]+:\d+:\d+)$') {
                [void]$approvedKeys.Add($Matches[1])
            }
        }
    }

    $unapproved = [Collections.Generic.List[object]]::new()
    foreach ($eventProp in $hooksDoc.hooks.PSObject.Properties) {
        $eventName = [string]$eventProp.Name
        $snake = Get-CodexHookEventSnakeName -EventName $eventName
        $groups = @($eventProp.Value)
        for ($g = 0; $g -lt $groups.Count; $g++) {
            $group = $groups[$g]
            if ($null -eq $group -or -not ($group.PSObject.Properties.Name -contains 'hooks') -or $null -eq $group.hooks) {
                continue
            }
            $entries = @($group.hooks)
            for ($h = 0; $h -lt $entries.Count; $h++) {
                $entry = $entries[$h]
                if ($null -eq $entry) { continue }
                $keySuffix = "{0}:{1}:{2}" -f $snake, $g, $h
                if (-not $approvedKeys.Contains($keySuffix)) {
                    $cmdLabel = ''
                    if ($entry.PSObject.Properties.Name -contains 'commandWindows' -and -not [string]::IsNullOrWhiteSpace([string]$entry.commandWindows)) {
                        $cmdLabel = [string]$entry.commandWindows
                    }
                    elseif ($entry.PSObject.Properties.Name -contains 'command' -and -not [string]::IsNullOrWhiteSpace([string]$entry.command)) {
                        $cmdLabel = [string]$entry.command
                    }
                    $unapproved.Add([pscustomobject]@{
                            Event = $eventName
                            Key = $keySuffix
                            Command = $cmdLabel
                        })
                }
            }
        }
    }

    return $unapproved.ToArray()
}

function Get-EnvironmentPendingNotices {
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [AllowEmptyCollection()][string[]]$Targets = @(),
        [AllowEmptyCollection()][string[]]$PackageIds = @(),
        [AllowEmptyCollection()][string[]]$ExtraNotices = @(),
        [AllowEmptyCollection()][string[]]$RestartedTargets = @(),
        [switch]$SkipEnvironmentProbe
    )

    $items = [Collections.Generic.List[string]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

    $addUnique = {
        param([string]$Message)
        if ([string]::IsNullOrWhiteSpace($Message)) { return }
        $trimmed = $Message.Trim()
        if ($seen.Add($trimmed)) {
            $items.Add($trimmed)
        }
    }

    $effectiveTargets = @($Targets | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($effectiveTargets.Count -eq 0 -and @($PackageIds).Count -gt 0) {
        $effectiveTargets = @('Antigravity', 'Codex', 'Cursor')
    }

    # 1. 再起動案内（今回変更・同期した対象 AI アプリのうち、自動再起動していないもののみ）
    if ($effectiveTargets.Count -gt 0) {
        $pendingRestartTargets = @($effectiveTargets | Where-Object { @($RestartedTargets) -notcontains $_ })
        if ($pendingRestartTargets.Count -gt 0) {
            $targetLabel = ($pendingRestartTargets -join ' / ')
            & $addUnique "${targetLabel} を再起動して、最新の設定・MCP を反映する"
        }
    }

    if (-not $SkipEnvironmentProbe) {
        # 2. context-mode v2 用の Node.js バージョン確認
        if (@($PackageIds) -contains 'mcp.context-mode' -and (Get-Command Get-SkillCommandVersion -ErrorAction SilentlyContinue)) {
            $nodeVer = Get-SkillCommandVersion -CommandName 'node'
            if ($null -eq $nodeVer -or $nodeVer -lt [version]'24.15.0') {
                $verText = if ($null -eq $nodeVer) { '未インストール' } else { $nodeVer.ToString() }
                $hasExtraNodeNotice = @($ExtraNotices | Where-Object { $_ -match 'nvm use|Node\.js' }).Count -gt 0
                if (-not $hasExtraNodeNotice) {
                    & $addUnique "Node.js（現在: ${verText}）を 24.15.0 以上へ更新する（nvm 利用時は管理者 PowerShell で nvm use 24）"
                }
            }
        }

        # 3. Codex の未承認フック確認
        if ($effectiveTargets -contains 'Codex') {
            $unapprovedHooks = @(Get-CodexUnapprovedHooks -DestinationRoot $DestinationRoot)
            if ($unapprovedHooks.Count -gt 0) {
                $names = @($unapprovedHooks | ForEach-Object {
                        $cmd = [string]$_.Command
                        if ($cmd -match 'codegraph') { 'codegraph prompt-hook' }
                        elseif ($cmd -match 'context-mode') { 'context-mode' }
                        elseif (-not [string]::IsNullOrWhiteSpace($cmd)) { $cmd }
                        else { $_.Key }
                    } | Select-Object -Unique)
                & $addUnique ("ターミナルで Codex CLI（codex）を起動し、/hooks を実行して未承認フック（{0}）を承認する（アプリ版では不可・承認後にアプリ再起動で反映）" -f ($names -join '、'))
            }
        }
    }

    # 4. 実行時に発生した動的残件（ロック保留・PAT 退避・セットアップ警告等）
    foreach ($extra in @($ExtraNotices)) {
        & $addUnique ([string]$extra)
    }

    return $items.ToArray()
}

function Write-SkillNextStepsChecklist {
    param(
        [AllowEmptyCollection()][string[]]$Items = @(),
        [string]$Title = '最後に手動で行うこと（該当分のみ）'
    )

    $list = @($Items | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    Write-Host ''
    if ($list.Count -eq 0) {
        Write-Host 'すべての処理が完了しました（追加の手動作業はありません）。' -ForegroundColor Green
        return
    }

    Write-Host ("=== {0} ===" -f $Title) -ForegroundColor Cyan
    for ($i = 0; $i -lt $list.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $list[$i]) -ForegroundColor Yellow
    }
    Write-Host ''
}

function Get-SkillStartupEnvironmentReminders {
    param(
        [Parameter(Mandatory)][string]$DestinationRoot
    )

    $reminders = [Collections.Generic.List[string]]::new()
    $unapproved = @(Get-CodexUnapprovedHooks -DestinationRoot $DestinationRoot)
    if ($unapproved.Count -gt 0) {
        $reminders.Add("Codex に未承認フックが $($unapproved.Count) 件あります（ターミナルで Codex CLI（codex）を起動し /hooks を実行して承認）")
    }

    $contextModeInstalled = (Test-Path -LiteralPath (Join-Path $DestinationRoot '.codex\skills\context-mode') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $DestinationRoot '.cursor\skills\context-mode') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $DestinationRoot '.gemini\config\skills\context-mode') -PathType Container)
    if ($contextModeInstalled -and (Get-Command Get-SkillCommandVersion -ErrorAction SilentlyContinue)) {
        $nodeVer = Get-SkillCommandVersion -CommandName 'node'
        if ($null -eq $nodeVer -or $nodeVer -lt [version]'24.15.0') {
            $reminders.Add('context-mode v2 は Node.js 24.15.0 以上が必要です（Update-AiEnvironment.bat を実行）')
        }
    }

    return ($reminders -join ' / ')
}
