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

function Get-SkillConsoleDisplayWidth {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }

    $width = 0
    foreach ($character in $Text.ToCharArray()) {
        $width += Get-SkillConsoleCharacterDisplayWidth -Character $character
    }
    return $width
}

function Get-SkillConsoleCharacterDisplayWidth {
    param([Parameter(Mandatory)][char]$Character)
    $codePoint = [int]$Character
    $isWide = ($codePoint -ge 0x1100 -and $codePoint -le 0x115F) -or
        ($codePoint -ge 0x2E80 -and $codePoint -le 0xA4CF) -or
        ($codePoint -ge 0xAC00 -and $codePoint -le 0xD7A3) -or
        ($codePoint -ge 0xF900 -and $codePoint -le 0xFAFF) -or
        ($codePoint -ge 0xFE10 -and $codePoint -le 0xFE6F) -or
        ($codePoint -ge 0xFF01 -and $codePoint -le 0xFF60) -or
        ($codePoint -ge 0xFFE0 -and $codePoint -le 0xFFE6)
    if ($isWide) { return 2 }
    return 1
}

function Limit-SkillConsoleText {
    param(
        [AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$Width
    )
    if ([string]::IsNullOrEmpty($Text) -or $Width -le 0) { return '' }

    $value = [Text.StringBuilder]::new()
    $usedWidth = 0
    foreach ($character in $Text.ToCharArray()) {
        $characterWidth = Get-SkillConsoleCharacterDisplayWidth -Character $character
        if (($usedWidth + $characterWidth) -gt $Width) { break }
        [void]$value.Append($character)
        $usedWidth += $characterWidth
    }
    return $value.ToString()
}

function Format-SkillConsoleColumn {
    param(
        [AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$Width
    )

    $value = if ($null -eq $Text) { '' } else { $Text }
    while ($value.Length -gt 0 -and (Get-SkillConsoleDisplayWidth -Text $value) -gt $Width) {
        $value = $value.Substring(0, $value.Length - 1)
    }
    return $value + (' ' * [Math]::Max(0, $Width - (Get-SkillConsoleDisplayWidth -Text $value)))
}

function Get-SkillConsoleRowText {
    param(
        [Parameter(Mandatory)]$Row,
        [Parameter(Mandatory)][int]$Index,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Marks
    )

    $packageId = [string]$Row.Package.Id
    $markName = if ($Marks.ContainsKey($packageId)) { [string]$Marks[$packageId] } else { 'Absent' }
    $mark = switch ($markName) {
        'KeepOrInstall' { '*' }
        'Reinstall' { 'R' }
        default { ' ' }
    }
    $prefix = if ($Index -eq $Cursor) { '>' } else { ' ' }
    $depth = if ($Row.PSObject.Properties.Name -contains 'Depth') { [int]$Row.Depth } else { 0 }
    $namePrefix = if ($depth -gt 0) { ('    ' * $depth) } else { '' }
    $displayName = $namePrefix + [string]$Row.Package.DisplayName
    $description = if ($Row.Package -is [System.Collections.IDictionary] -and $Row.Package.Contains('Description')) { [string]$Row.Package['Description'] }
        elseif ($Row.Package.PSObject.Properties.Name -contains 'Description') { [string]$Row.Package.Description }
        else { '' }
    if ($packageId -eq 'ai.peer-review') {
        $reviewer = if ($Row.Reviewer) { $Row.Reviewer } else { '選択...' }
        $description = "依頼先 [$reviewer]"
    }
    $displayState = if ($Row.PSObject.Properties.Name -contains 'DisplayState') { [string]$Row.DisplayState } else { [string]$Row.State }
    $nameColumn = Format-SkillConsoleColumn -Text $displayName -Width 34
    $descriptionColumn = Format-SkillConsoleColumn -Text $description -Width 34
    $stateColumn = Format-SkillConsoleColumn -Text $displayState -Width 12
    $text = "{0} [{1}] {2} {3} {4} ({5})" -f $prefix, $mark, $nameColumn, $descriptionColumn, $stateColumn, $Row.Package.Tool
    $width = Get-SkillConsoleLineWidth
    return Limit-SkillConsoleText -Text $text -Width $width
}

function Get-SkillConsoleKeysText {
    return 'Keys: Left/Right AI / Space keep/install or uninstall / R reinstall / I info / Enter apply / Q quit'
}

function Get-SkillConsolePendingText {
    param([AllowNull()][string]$ChangesText, [AllowNull()][string]$SelectionMessage)
    $parts = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($ChangesText)) { $parts.Add($ChangesText) }
    if (-not [string]::IsNullOrWhiteSpace($SelectionMessage)) { $parts.Add($SelectionMessage) }
    return ($parts -join ' | ')
}

function Get-SkillConsoleSelectedTargetText {
    param([AllowNull()][string]$Target)
    $targetText = if ([string]::IsNullOrWhiteSpace($Target)) { 'All installed targets' } else { $Target }
    return "Selected AI: $targetText"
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
    $value = Limit-SkillConsoleText -Text $Text -Width $width
    if ($Renderer.VtEnabled) {
        [Console]::Write(([char]27).ToString() + '[2K' + $value)
        return
    }

    $line = $value + (' ' * [Math]::Max(0, $width - (Get-SkillConsoleDisplayWidth -Text $value)))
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
        HeaderRowCount = 4
        RowTexts = @()
        PendingText = $null
        TitleText = $null
        SelectedTargetText = $null
        LayoutKey = $null
    }
}

function Start-SkillConsoleRenderer {
    param(
        [Parameter(Mandatory)]$Renderer,
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Marks,
        [AllowNull()][string]$Target,
        [AllowNull()][string]$ChangesText,
        [AllowNull()][string]$SelectionMessage,
        [switch]$ClearScreen
    )

    if ($ClearScreen) { Clear-SkillConsoleScreen -Renderer $Renderer }
    $Renderer.StartRow = [Console]::CursorTop
    $Renderer.LayoutKey = Get-SkillConsoleLayoutKey
    $Renderer.Started = $true
    $Renderer.SelectedTargetText = Get-SkillConsoleSelectedTargetText -Target $Target
    $Renderer.PendingText = Get-SkillConsolePendingText -ChangesText $ChangesText -SelectionMessage $SelectionMessage
    $Renderer.RowTexts = @($Rows | ForEach-Object -Begin { $i = 0 } -Process {
        $value = Get-SkillConsoleRowText -Row $_ -Index $i -Cursor $Cursor -Marks $Marks
        $i++
        $value
    })

    try { [Console]::CursorVisible = $false } catch { }
    $targetText = if ([string]::IsNullOrWhiteSpace($Target)) { 'All installed targets' } else { "< $Target >" }
    $Renderer.TitleText = "Skill Manager  AI: $targetText (Up/Down move, Space toggle, R reinstall, I info, Enter apply)"
    Write-SkillConsoleLine -Renderer $Renderer -Row $Renderer.StartRow -Text $Renderer.TitleText
    Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 1) -Text (Get-SkillConsoleKeysText)
    Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 2) -Text $Renderer.SelectedTargetText
    Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 3) -Text $Renderer.PendingText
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
        [Parameter(Mandatory)]$Marks,
        [AllowNull()][string]$Target,
        [AllowNull()][string]$ChangesText,
        [AllowNull()][string]$SelectionMessage
    )

    if (-not $Renderer.Started) { return }
    $layoutKey = Get-SkillConsoleLayoutKey
    $layoutChanged = $layoutKey -ne $Renderer.LayoutKey
    if ($layoutChanged) {
        Clear-SkillConsoleRenderer -Renderer $Renderer
        $Renderer.LayoutKey = $layoutKey
    }
    $selectedTargetText = Get-SkillConsoleSelectedTargetText -Target $Target
    if ($layoutChanged -or $selectedTargetText -ne $Renderer.SelectedTargetText) {
        Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 2) -Text $selectedTargetText
        $Renderer.SelectedTargetText = $selectedTargetText
    }

    $pendingText = Get-SkillConsolePendingText -ChangesText $ChangesText -SelectionMessage $SelectionMessage
    if ($layoutChanged -or $pendingText -ne $Renderer.PendingText) {
        Write-SkillConsoleLine -Renderer $Renderer -Row ($Renderer.StartRow + 3) -Text $pendingText
        $Renderer.PendingText = $pendingText
    }

    $newTexts = @($Rows | ForEach-Object -Begin { $i = 0 } -Process {
        $value = Get-SkillConsoleRowText -Row $_ -Index $i -Cursor $Cursor -Marks $Marks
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

function Get-SkillConsoleCharDisplayWidth {
    param([Parameter(Mandatory)][char]$Char)

    $code = [int]$Char
    if ($code -le 0x1F -or ($code -ge 0x7F -and $code -le 0x9F)) { return 0 }
    if ($code -lt 0x1100) { return 1 }
    if (
        ($code -ge 0x1100 -and $code -le 0x115F) -or
        ($code -eq 0x2329) -or ($code -eq 0x232A) -or
        ($code -ge 0x2E80 -and $code -le 0xA4CF -and $code -ne 0x303F) -or
        ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
        ($code -ge 0xF900 -and $code -le 0xFAFF) -or
        ($code -ge 0xFE10 -and $code -le 0xFE19) -or
        ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
        ($code -ge 0xFF00 -and $code -le 0xFF60) -or
        ($code -ge 0xFFE0 -and $code -le 0xFFE6)
    ) {
        return 2
    }
    return 1
}

function Get-SkillConsoleTextDisplayWidth {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)

    $width = 0
    foreach ($char in $Text.ToCharArray()) {
        $width += Get-SkillConsoleCharDisplayWidth -Char $char
    }
    return $width
}

function Truncate-SkillConsoleTextToDisplayWidth {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$Width
    )

    $safeWidth = [Math]::Max(0, $Width)
    if ($safeWidth -eq 0) { return '' }

    $builder = New-Object System.Text.StringBuilder
    $used = 0
    foreach ($char in $Text.ToCharArray()) {
        $charWidth = Get-SkillConsoleCharDisplayWidth -Char $char
        if (($used + $charWidth) -gt $safeWidth) { break }
        [void]$builder.Append($char)
        $used += $charWidth
    }
    return $builder.ToString()
}

function Pad-SkillConsoleTextToDisplayWidth {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$Width
    )

    $safeWidth = [Math]::Max(0, $Width)
    $truncated = Truncate-SkillConsoleTextToDisplayWidth -Text $Text -Width $safeWidth
    $used = Get-SkillConsoleTextDisplayWidth -Text $truncated
    if ($used -ge $safeWidth) { return $truncated }
    return $truncated + (' ' * ($safeWidth - $used))
}

function Format-SkillHelpLines {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$Width
    )

    $safeWidth = [Math]::Max(1, $Width)
    $result = [Collections.Generic.List[string]]::new()
    foreach ($rawLine in @($Text -split "`r?`n", [StringSplitOptions]::None)) {
        $line = [string]$rawLine
        if ($line -match '^#{1,6}\s+(.*)$') {
            $line = [string]$Matches[1]
        }
        if ($line.Length -eq 0) {
            $result.Add('')
            continue
        }

        $builder = New-Object System.Text.StringBuilder
        $used = 0
        foreach ($char in $line.ToCharArray()) {
            $charWidth = Get-SkillConsoleCharDisplayWidth -Char $char
            if ($charWidth -le 0) { continue }
            if (($used + $charWidth) -gt $safeWidth -and $builder.Length -gt 0) {
                $result.Add($builder.ToString())
                [void]$builder.Clear()
                $used = 0
            }
            [void]$builder.Append($char)
            $used += $charWidth
        }
        $result.Add($builder.ToString())
    }
    if ($result.Count -eq 0) { $result.Add('') }
    return $result.ToArray()
}

function Get-SkillHelpDialogLayout {
    $windowWidth = try { [Math]::Max(40, [Console]::WindowWidth) } catch { 80 }
    $windowHeight = try { [Math]::Max(12, [Console]::WindowHeight) } catch { 25 }
    $outerWidth = [Math]::Min([Math]::Max(42, $windowWidth - 4), 78)
    $outerHeight = [Math]::Min([Math]::Max(12, $windowHeight - 2), [Math]::Max(12, $windowHeight - 1))
    $left = [Math]::Max(0, [int](($windowWidth - $outerWidth) / 2))
    $top = [Math]::Max(0, [int](($windowHeight - $outerHeight) / 2))
    $bodyVisible = [Math]::Max(3, $outerHeight - 4)
    $innerWidth = [Math]::Max(10, $outerWidth - 3)
    return [pscustomobject]@{
        Left = $left
        Top = $top
        OuterWidth = $outerWidth
        OuterHeight = $outerHeight
        BodyVisible = $bodyVisible
        InnerWidth = $innerWidth
        WindowWidth = $windowWidth
        WindowHeight = $windowHeight
    }
}

function Get-SkillHelpScrollMax {
    param(
        [Parameter(Mandatory)][int]$LineCount,
        [Parameter(Mandatory)][int]$BodyVisible
    )
    return [Math]::Max(0, $LineCount - [Math]::Max(1, $BodyVisible))
}

function Set-SkillHelpScrollOffset {
    param(
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][int]$Offset
    )
    $maxOffset = Get-SkillHelpScrollMax -LineCount $State.Lines.Count -BodyVisible $State.Layout.BodyVisible
    $State.Offset = [Math]::Min([Math]::Max(0, $Offset), $maxOffset)
    return $State.Offset
}

function Get-SkillHelpScrollbarChars {
    param(
        [Parameter(Mandatory)][int]$LineCount,
        [Parameter(Mandatory)][int]$BodyVisible,
        [Parameter(Mandatory)][int]$Offset
    )

    $chars = [Collections.Generic.List[string]]::new()
    if ($LineCount -le $BodyVisible) {
        for ($i = 0; $i -lt $BodyVisible; $i++) { $chars.Add(' ') }
        return $chars.ToArray()
    }

    $thumbSize = [Math]::Max(1, [int][Math]::Floor(($BodyVisible * $BodyVisible) / [double]$LineCount))
    $thumbSize = [Math]::Min($thumbSize, $BodyVisible)
    $maxOffset = $LineCount - $BodyVisible
    $track = $BodyVisible - $thumbSize
    $thumbStart = if ($maxOffset -le 0 -or $track -le 0) { 0 } else {
        [int][Math]::Round(($Offset / [double]$maxOffset) * $track)
    }
    $thumbStart = [Math]::Min([Math]::Max(0, $thumbStart), $track)
    for ($i = 0; $i -lt $BodyVisible; $i++) {
        if ($i -ge $thumbStart -and $i -lt ($thumbStart + $thumbSize)) { $chars.Add('#') }
        else { $chars.Add(' ') }
    }
    return $chars.ToArray()
}

function Get-SkillHelpTitleBorder {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][int]$InnerWidth
    )

    $label = ' ' + $Title.Trim() + ' '
    $label = Truncate-SkillConsoleTextToDisplayWidth -Text $label -Width $InnerWidth
    $labelWidth = Get-SkillConsoleTextDisplayWidth -Text $label
    $pad = [Math]::Max(0, $InnerWidth - $labelWidth)
    $leftPad = [int][Math]::Floor($pad / 2)
    $rightPad = $pad - $leftPad
    return '+' + ('-' * $leftPad) + $label + ('-' * $rightPad) + '+'
}

function New-SkillHelpDialogState {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)]$Renderer
    )

    $layout = Get-SkillHelpDialogLayout
    $lines = @(Format-SkillHelpLines -Text $Text -Width $layout.InnerWidth)
    return [pscustomobject]@{
        Title = $Title
        Text = $Text
        Lines = $lines
        Layout = $layout
        Offset = 0
        Renderer = $Renderer
        LayoutKey = Get-SkillConsoleLayoutKey
    }
}

function Write-SkillHelpDialogFrame {
    param([Parameter(Mandatory)]$State)

    $layout = $State.Layout
    $renderer = $State.Renderer
    $innerWidth = $layout.InnerWidth
    $bodyVisible = $layout.BodyVisible
    $offset = [int]$State.Offset
    $lines = @($State.Lines)
    $scrollChars = @(Get-SkillHelpScrollbarChars -LineCount $lines.Count -BodyVisible $bodyVisible -Offset $offset)

    $titleBorder = Get-SkillHelpTitleBorder -Title $State.Title -InnerWidth $innerWidth
    Write-SkillConsoleLine -Renderer $renderer -Row $layout.Top -Text ((' ' * $layout.Left) + $titleBorder)

    for ($i = 0; $i -lt $bodyVisible; $i++) {
        $lineIndex = $offset + $i
        $content = if ($lineIndex -lt $lines.Count) { [string]$lines[$lineIndex] } else { '' }
        $content = Pad-SkillConsoleTextToDisplayWidth -Text $content -Width $innerWidth
        $scroll = if ($i -lt $scrollChars.Count) { $scrollChars[$i] } else { ' ' }
        $rowText = ((' ' * $layout.Left) + '|' + $content + '|' + $scroll)
        Write-SkillConsoleLine -Renderer $renderer -Row ($layout.Top + 1 + $i) -Text $rowText
    }

    $bodyBottom = ((' ' * $layout.Left) + '+' + ('-' * $innerWidth) + '+')
    Write-SkillConsoleLine -Renderer $renderer -Row ($layout.Top + 1 + $bodyVisible) -Text $bodyBottom

    $footer = Pad-SkillConsoleTextToDisplayWidth -Text ' Up/Down scroll   Esc or I close ' -Width $innerWidth
    Write-SkillConsoleLine -Renderer $renderer -Row ($layout.Top + 2 + $bodyVisible) -Text ((' ' * $layout.Left) + '|' + $footer + '|')
    Write-SkillConsoleLine -Renderer $renderer -Row ($layout.Top + 3 + $bodyVisible) -Text ((' ' * $layout.Left) + '+' + ('-' * $innerWidth) + '+')
}

function Show-SkillHelpDialog {
    param([Parameter(Mandatory)]$State)

    Clear-SkillConsoleScreen -Renderer $State.Renderer
    try { [Console]::CursorVisible = $false } catch { }
    $State.Layout = Get-SkillHelpDialogLayout
    $State.Lines = @(Format-SkillHelpLines -Text $State.Text -Width $State.Layout.InnerWidth)
    [void](Set-SkillHelpScrollOffset -State $State -Offset $State.Offset)
    $State.LayoutKey = Get-SkillConsoleLayoutKey
    Write-SkillHelpDialogFrame -State $State
    [void](Set-SkillConsolePosition -Row $State.Layout.Top)
}

function Update-SkillHelpDialog {
    param([Parameter(Mandatory)]$State)

    $layoutKey = Get-SkillConsoleLayoutKey
    if ($layoutKey -ne $State.LayoutKey) {
        Show-SkillHelpDialog -State $State
        return
    }
    Write-SkillHelpDialogFrame -State $State
    [void](Set-SkillConsolePosition -Row $State.Layout.Top)
}

function Invoke-SkillHelpDialog {
    param(
        [Parameter(Mandatory)]$Renderer,
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Text
    )

    $state = New-SkillHelpDialogState -Title $Title -Text $Text -Renderer $Renderer
    Show-SkillHelpDialog -State $state
    while ($true) {
        $key = [Console]::ReadKey($true)
        $page = [Math]::Max(1, $state.Layout.BodyVisible - 1)
        switch ($key.Key) {
            'UpArrow' {
                [void](Set-SkillHelpScrollOffset -State $state -Offset ($state.Offset - 1))
                Update-SkillHelpDialog -State $state
            }
            'DownArrow' {
                [void](Set-SkillHelpScrollOffset -State $state -Offset ($state.Offset + 1))
                Update-SkillHelpDialog -State $state
            }
            'PageUp' {
                [void](Set-SkillHelpScrollOffset -State $state -Offset ($state.Offset - $page))
                Update-SkillHelpDialog -State $state
            }
            'PageDown' {
                [void](Set-SkillHelpScrollOffset -State $state -Offset ($state.Offset + $page))
                Update-SkillHelpDialog -State $state
            }
            'Escape' { return }
            'I' { return }
            default { }
        }
    }
}
