Set-StrictMode -Version Latest

function Get-SkillConsoleNativeMode {
    if ([Console]::IsOutputRedirected) {
        return [pscustomobject]@{ Enabled = $false; Handle = [IntPtr]::Zero; OriginalMode = [uint32]0 }
    }

    try {
        if ($null -eq ([System.Management.Automation.PSTypeName]'SkillManagerConsoleNative').Type) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class SkillManagerConsoleNative
{
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
}
'@
        }

        $stream = [Console]::OpenStandardOutput()
        $handle = $stream.SafeFileHandle.DangerousGetHandle()
        [uint32]$mode = 0
        if (-not [SkillManagerConsoleNative]::GetConsoleMode($handle, [ref]$mode)) {
            return [pscustomobject]@{ Enabled = $false; Handle = $handle; OriginalMode = $mode }
        }

        $virtualTerminalProcessing = [uint32]0x0004
        if (($mode -band $virtualTerminalProcessing) -eq 0) {
            if (-not [SkillManagerConsoleNative]::SetConsoleMode($handle, $mode -bor $virtualTerminalProcessing)) {
                return [pscustomobject]@{ Enabled = $false; Handle = $handle; OriginalMode = $mode }
            }
        }

        return [pscustomobject]@{ Enabled = $true; Handle = $handle; OriginalMode = $mode }
    }
    catch {
        return [pscustomobject]@{ Enabled = $false; Handle = [IntPtr]::Zero; OriginalMode = [uint32]0 }
    }
}

function Get-SkillConsoleLineWidth {
    try { return [Math]::Max(1, [Console]::WindowWidth - 1) }
    catch { return 120 }
}

function Get-SkillConsoleRowText {
    param(
        [Parameter(Mandatory)]$Row,
        [Parameter(Mandatory)][int]$Index,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Selected
    )

    $mark = if ($Selected.Contains($Row.Package.Id)) { 'x' } else { ' ' }
    $prefix = if ($Index -eq $Cursor) { '>' } else { ' ' }
    $depth = if ($Row.PSObject.Properties.Name -contains 'Depth') { [int]$Row.Depth } else { 0 }
    $namePrefix = if ($depth -gt 0) { ('    ' * $depth) + '└─ ' } else { '' }
    $displayName = $namePrefix + [string]$Row.Package.DisplayName
    $displayState = if ($Row.PSObject.Properties.Name -contains 'DisplayState') { [string]$Row.DisplayState } else { [string]$Row.State }
    $text = "{0} [{1}] {2,-34} {3,-12} ({4})" -f $prefix, $mark, $displayName, $displayState, $Row.Package.Tool
    $width = Get-SkillConsoleLineWidth
    if ($text.Length -gt $width) { return $text.Substring(0, $width) }
    return $text
}

function Get-SkillConsoleKeysText {
    return 'Keys: I install / R reinstall / U uninstall / Enter execute / Q quit'
}

function Get-SkillConsolePendingText {
    param([AllowNull()][string]$Action, [AllowNull()][string]$SelectionMessage)
    $parts = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($Action)) { $parts.Add("Pending action: $Action (press Enter to execute)") }
    if (-not [string]::IsNullOrWhiteSpace($SelectionMessage)) { $parts.Add($SelectionMessage) }
    return ($parts -join ' | ')
}

function Set-SkillConsolePosition {
    param([Parameter(Mandatory)][int]$Row)
    try {
        $safeRow = [Math]::Min([Math]::Max(0, $Row), [Console]::BufferHeight - 1)
        [Console]::SetCursorPosition(0, $safeRow)
        return $true
    }
    catch { return $false }
}

function Get-SkillConsoleLayoutKey {
    try { return "{0}x{1}" -f [Console]::WindowWidth, [Console]::WindowHeight }
    catch { return 'unknown' }
}

function Clear-SkillConsoleScreen {
    param([Parameter(Mandatory)]$Renderer)

    if ($Renderer.VtEnabled) {
        [Console]::Write(([char]27).ToString() + '[2J' + ([char]27).ToString() + '[H')
    }
    else {
        try { [Console]::Clear() } catch { }
    }
    [void](Set-SkillConsolePosition -Row 0)
}

function Write-SkillConsoleLine {
    param(
        [Parameter(Mandatory)]$Renderer,
        [Parameter(Mandatory)][int]$Row,
        [AllowEmptyString()][string]$Text
    )

    if (-not (Set-SkillConsolePosition -Row $Row)) { return }
    $width = Get-SkillConsoleLineWidth
    $value = if ($null -eq $Text) { '' } elseif ($Text.Length -gt $width) { $Text.Substring(0, $width) } else { $Text }
    if ($Renderer.VtEnabled) {
        [Console]::Write(([char]27).ToString() + '[2K' + $value)
        return
    }

    $line = if ($value.Length -lt $width) { $value.PadRight($width) } else { $value }
    [Console]::Write($line)
}

function New-SkillConsoleRenderer {
    [CmdletBinding()]
    param()

    $nativeMode = Get-SkillConsoleNativeMode
    return [pscustomobject]@{
        VtEnabled = [bool]$nativeMode.Enabled
        NativeHandle = $nativeMode.Handle
        OriginalMode = $nativeMode.OriginalMode
        Started = $false
        StartRow = 0
        HeaderRowCount = 3
        RowTexts = @()
        PendingText = $null
        LayoutKey = $null
    }
}

function Start-SkillConsoleRenderer {
    param(
        [Parameter(Mandatory)]$Renderer,
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Selected,
        [AllowNull()][string]$Action,
        [AllowNull()][string]$SelectionMessage,
        [switch]$ClearScreen
    )

    if ($ClearScreen) { Clear-SkillConsoleScreen -Renderer $Renderer }
    $Renderer.StartRow = [Console]::CursorTop
    $Renderer.LayoutKey = Get-SkillConsoleLayoutKey
    $Renderer.Started = $true
    $Renderer.PendingText = Get-SkillConsolePendingText -Action $Action -SelectionMessage $SelectionMessage
    $Renderer.RowTexts = @($Rows | ForEach-Object -Begin { $i = 0 } -Process {
        $value = Get-SkillConsoleRowText -Row $_ -Index $i -Cursor $Cursor -Selected $Selected
        $i++
        $value
    })

    try { [Console]::CursorVisible = $false } catch { }
    Write-SkillConsoleLine -Renderer $Renderer -Row $Renderer.StartRow -Text 'Skill Manager (Up/Down move, Space select, Enter execute)'
    Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 1) -Text (Get-SkillConsoleKeysText)
    Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 2) -Text $Renderer.PendingText
    for ($index = 0; $index -lt $Renderer.RowTexts.Count; $index++) {
        Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + $Renderer.HeaderRowCount + $index) -Text $Renderer.RowTexts[$index]
    }
    [void](Set-SkillConsolePosition -Row $Renderer.StartRow)
}

function Update-SkillConsoleRenderer {
    param(
        [Parameter(Mandatory)]$Renderer,
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Selected,
        [AllowNull()][string]$Action,
        [AllowNull()][string]$SelectionMessage
    )

    if (-not $Renderer.Started) { return }
    $layoutKey = Get-SkillConsoleLayoutKey
    $layoutChanged = $layoutKey -ne $Renderer.LayoutKey
    if ($layoutChanged) {
        Clear-SkillConsoleRenderer -Renderer $Renderer
        $Renderer.LayoutKey = $layoutKey
    }
    $pendingText = Get-SkillConsolePendingText -Action $Action -SelectionMessage $SelectionMessage
    if ($layoutChanged -or $pendingText -ne $Renderer.PendingText) {
        Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 2) -Text $pendingText
        $Renderer.PendingText = $pendingText
    }

    $newTexts = @($Rows | ForEach-Object -Begin { $i = 0 } -Process {
        $value = Get-SkillConsoleRowText -Row $_ -Index $i -Cursor $Cursor -Selected $Selected
        $i++
        $value
    })
    for ($index = 0; $index -lt $newTexts.Count; $index++) {
        if ($layoutChanged -or $index -ge $Renderer.RowTexts.Count -or $newTexts[$index] -ne $Renderer.RowTexts[$index]) {
            Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + $Renderer.HeaderRowCount + $index) -Text $newTexts[$index]
        }
    }
    $Renderer.RowTexts = $newTexts
    [void](Set-SkillConsolePosition -Row $Renderer.StartRow)
}

function Clear-SkillConsoleRenderer {
    param([Parameter(Mandatory)]$Renderer)
    if (-not $Renderer.Started) { return }
    $lineCount = $Renderer.HeaderRowCount + $Renderer.RowTexts.Count
    for ($offset = 0; $offset -lt $lineCount; $offset++) {
        Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + $offset) -Text ''
    }
    [void](Set-SkillConsolePosition -Row $Renderer.StartRow)
}

function Stop-SkillConsoleRenderer {
    param(
        [Parameter(Mandatory)]$Renderer,
        [switch]$Clear
    )

    if (-not $Renderer.Started) { return }
    if ($Clear) { Clear-SkillConsoleRenderer -Renderer $Renderer }
    $endRow = $Renderer.StartRow + $Renderer.HeaderRowCount + $Renderer.RowTexts.Count
    [void](Set-SkillConsolePosition -Row $endRow)
    try { [Console]::CursorVisible = $true } catch { }

    if ($Renderer.VtEnabled) {
        [Console]::Write(([char]27).ToString() + '[?25h')
    }
    if ($Renderer.NativeHandle -ne [IntPtr]::Zero -and $Renderer.OriginalMode -ne 0) {
        try { [void][SkillManagerConsoleNative]::SetConsoleMode($Renderer.NativeHandle, [uint32]$Renderer.OriginalMode) } catch { }
    }
    $Renderer.Started = $false
}
