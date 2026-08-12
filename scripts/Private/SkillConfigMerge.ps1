Set-StrictMode -Version Latest

function ConvertTo-OrderedHashtableFromObject {
    param([Parameter(Mandatory)]$InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [hashtable]) { return $InputObject }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $map = @{}
        foreach ($key in $InputObject.Keys) { $map[$key] = ConvertTo-OrderedHashtableFromObject -InputObject $InputObject[$key] }
        return $map
    }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $map = @{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $map[$prop.Name] = ConvertTo-OrderedHashtableFromObject -InputObject $prop.Value
        }
        return $map
    }
    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $list = @()
        foreach ($item in $InputObject) {
            $list += ,(ConvertTo-OrderedHashtableFromObject -InputObject $item)
        }
        return ,$list
    }
    return $InputObject
}

function ConvertFrom-JsonHashtable {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Json)
    if ([string]::IsNullOrWhiteSpace($Json)) { return @{} }
    $obj = $Json | ConvertFrom-Json
    $converted = ConvertTo-OrderedHashtableFromObject -InputObject $obj
    if ($converted -is [hashtable]) { return $converted }
    return @{}
}

function ConvertTo-PrettyJson {
    param([Parameter(Mandatory)]$InputObject)
    return ($InputObject | ConvertTo-Json -Depth 30)
}

function ConvertTo-CanonicalJsonValue {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $map = [ordered]@{}
        foreach ($key in @($InputObject.Keys | Sort-Object { [string]$_ })) {
            $map[[string]$key] = ConvertTo-CanonicalJsonValue -InputObject $InputObject[$key]
        }
        return $map
    }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $map = [ordered]@{}
        foreach ($prop in @($InputObject.PSObject.Properties | Sort-Object Name)) {
            $map[$prop.Name] = ConvertTo-CanonicalJsonValue -InputObject $prop.Value
        }
        return $map
    }
    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $list = @()
        foreach ($item in $InputObject) {
            $list += ,(ConvertTo-CanonicalJsonValue -InputObject $item)
        }
        return $list
    }
    return $InputObject
}

function Get-JsonMergeRootMap {
    param(
        [Parameter(Mandatory)][hashtable]$Document,
        [string]$RootKey
    )
    if ([string]::IsNullOrWhiteSpace($RootKey)) {
        return $Document
    }
    if (-not $Document.ContainsKey($RootKey) -or $null -eq $Document[$RootKey]) {
        $Document[$RootKey] = @{}
    }
    elseif (-not ($Document[$RootKey] -is [hashtable])) {
        $Document[$RootKey] = ConvertTo-OrderedHashtableFromObject -InputObject $Document[$RootKey]
    }
    return $Document[$RootKey]
}

function Get-ManagedJsonKeys {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)][hashtable]$SourceDocument
    )
    if ($Component.ContainsKey('ManagedKeys') -and $null -ne $Component.ManagedKeys -and @($Component.ManagedKeys).Count -gt 0) {
        return @($Component.ManagedKeys)
    }
    $rootKey = if ($Component.ContainsKey('RootKey')) { [string]$Component.RootKey } else { '' }
    $sourceRoot = Get-JsonMergeRootMap -Document $SourceDocument -RootKey $rootKey
    return @($sourceRoot.Keys)
}

function Test-JsonSubtreeEqual {
    param($Expected, $Actual)
    $expectedCanonical = ConvertTo-CanonicalJsonValue -InputObject $Expected
    $actualCanonical = ConvertTo-CanonicalJsonValue -InputObject $Actual
    $expectedJson = if ($null -eq $expectedCanonical) { 'null' } else { ConvertTo-PrettyJson -InputObject $expectedCanonical }
    $actualJson = if ($null -eq $actualCanonical) { 'null' } else { ConvertTo-PrettyJson -InputObject $actualCanonical }
    return (Get-NormalizedTextSha256 $expectedJson) -eq (Get-NormalizedTextSha256 $actualJson)
}

function Get-JsonMergeState {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot
    )
    $sourcePath = Join-Path $RepositoryRoot $Component.Source
    $destinationPath = Join-Path $DestinationRoot $Component.Destination
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required JsonMerge source was not found: $sourcePath"
    }

    $sourceDoc = ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($sourcePath))
    $managedKeys = @(Get-ManagedJsonKeys -Component $Component -SourceDocument $sourceDoc)
    $rootKey = if ($Component.ContainsKey('RootKey')) { [string]$Component.RootKey } else { '' }
    $mergeMode = if ($Component.ContainsKey('MergeMode')) { [string]$Component.MergeMode } else { 'ObjectKeys' }

    if (-not (Test-Path -LiteralPath $destinationPath -PathType Leaf)) {
        return [pscustomobject]@{
            State = 'NotInstalled'
            Path = $destinationPath
            SourceDocument = $sourceDoc
            ManagedKeys = $managedKeys
            MergeMode = $mergeMode
            RootKey = $rootKey
        }
    }

    try {
        $destDoc = ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($destinationPath))
    }
    catch {
        return [pscustomobject]@{ State = 'Corrupt'; Path = $destinationPath }
    }

    if ($mergeMode -eq 'HooksByCommand') {
        $prefix = [string]$Component.ManagedCommandSubstring
        $sourceHooksPresent = Test-HooksContainManagedCommands -Document $sourceDoc -Substring $prefix
        if (-not $sourceHooksPresent) {
            throw "JsonMerge source for '$($Component.Id)' does not contain managed hook commands matching '$prefix'."
        }

        $destHas = Test-HooksContainManagedCommands -Document $destDoc -Substring $prefix
        if (-not $destHas) {
            $state = 'NotInstalled'
        }
        else {
            # Determine whether applying the managed-hook merge would actually change the destination.
            $mergedDoc = ConvertFrom-JsonHashtable -Json (ConvertTo-PrettyJson -InputObject $destDoc)
            Merge-ManagedHooksIntoDocument -DestinationDocument $mergedDoc -SourceDocument $sourceDoc -Substring $prefix
            $state = if (Test-JsonSubtreeEqual -Expected $mergedDoc -Actual $destDoc) { 'Installed' } else { 'Changed' }
        }

        return [pscustomobject]@{
            State = $state
            Path = $destinationPath
            SourceDocument = $sourceDoc
            DestinationDocument = $destDoc
            ManagedKeys = $managedKeys
            MergeMode = $mergeMode
            RootKey = $rootKey
            ManagedCommandSubstring = $prefix
        }
    }

    $sourceRoot = Get-JsonMergeRootMap -Document $sourceDoc -RootKey $rootKey
    $destRoot = Get-JsonMergeRootMap -Document $destDoc -RootKey $rootKey
    $missing = @()
    $changed = $false
    foreach ($key in $managedKeys) {
        if (-not $destRoot.ContainsKey($key)) {
            $missing += $key
            continue
        }
        if (-not (Test-JsonSubtreeEqual -Expected $sourceRoot[$key] -Actual $destRoot[$key])) {
            $changed = $true
        }
    }

    $state = if ($missing.Count -eq $managedKeys.Count) { 'NotInstalled' }
        elseif ($missing.Count -gt 0 -or $changed) { 'Changed' }
        else { 'Installed' }

    return [pscustomobject]@{
        State = $state
        Path = $destinationPath
        SourceDocument = $sourceDoc
        DestinationDocument = $destDoc
        ManagedKeys = $managedKeys
        MergeMode = $mergeMode
        RootKey = $rootKey
    }
}

function Get-HookCommandList {
    param([Parameter(Mandatory)]$Document)
    $commands = @()
    if (-not ($Document -is [hashtable]) -or -not $Document.ContainsKey('hooks')) { return $commands }
    $hooks = $Document['hooks']
    if (-not ($hooks -is [hashtable])) { return $commands }
    foreach ($eventName in @($hooks.Keys)) {
        foreach ($entry in @($hooks[$eventName])) {
            $entryMap = ConvertTo-OrderedHashtableFromObject -InputObject $entry
            if ($entryMap -is [hashtable] -and $entryMap.ContainsKey('command')) {
                $commands += [string]$entryMap['command']
            }
            if ($entryMap -is [hashtable] -and $entryMap.ContainsKey('hooks')) {
                foreach ($inner in @($entryMap['hooks'])) {
                    $innerMap = ConvertTo-OrderedHashtableFromObject -InputObject $inner
                    if ($innerMap -is [hashtable] -and $innerMap.ContainsKey('command')) {
                        $commands += [string]$innerMap['command']
                    }
                }
            }
        }
    }
    return $commands
}

function Test-HooksContainManagedCommands {
    param([Parameter(Mandatory)]$Document, [Parameter(Mandatory)][string]$Substring)
    foreach ($command in @(Get-HookCommandList -Document $Document)) {
        if ($command -like "*$Substring*") { return $true }
    }
    return $false
}

function Remove-ManagedHooksFromDocument {
    param([Parameter(Mandatory)][hashtable]$Document, [Parameter(Mandatory)][string]$Substring)
    if (-not $Document.ContainsKey('hooks') -or -not ($Document['hooks'] -is [hashtable])) { return }
    $hooks = $Document['hooks']
    foreach ($eventName in @($hooks.Keys)) {
        $kept = @()
        foreach ($entry in @($hooks[$eventName])) {
            $entryMap = ConvertTo-OrderedHashtableFromObject -InputObject $entry
            $drop = $false
            if ($entryMap -is [hashtable] -and $entryMap.ContainsKey('command') -and ([string]$entryMap['command'] -like "*$Substring*")) {
                $drop = $true
            }
            if ($entryMap -is [hashtable] -and $entryMap.ContainsKey('hooks')) {
                $innerKept = @()
                foreach ($inner in @($entryMap['hooks'])) {
                    $innerMap = ConvertTo-OrderedHashtableFromObject -InputObject $inner
                    if ($innerMap -is [hashtable] -and $innerMap.ContainsKey('command') -and ([string]$innerMap['command'] -like "*$Substring*")) {
                        continue
                    }
                    $innerKept += ,$inner
                }
                if ($innerKept.Count -eq 0 -and (-not $entryMap.ContainsKey('command'))) {
                    $drop = $true
                }
                else {
                    $entryMap['hooks'] = $innerKept
                    $entry = $entryMap
                }
            }
            if (-not $drop) { $kept += ,$entry }
        }
        if ($kept.Count -eq 0) { $hooks.Remove($eventName) } else { $hooks[$eventName] = $kept }
    }
}

function Merge-ManagedHooksIntoDocument {
    param(
        [Parameter(Mandatory)][hashtable]$DestinationDocument,
        [Parameter(Mandatory)][hashtable]$SourceDocument,
        [Parameter(Mandatory)][string]$Substring
    )
    Remove-ManagedHooksFromDocument -Document $DestinationDocument -Substring $Substring
    if (-not $SourceDocument.ContainsKey('hooks')) { return }
    if (-not $DestinationDocument.ContainsKey('hooks') -or $null -eq $DestinationDocument['hooks']) {
        $DestinationDocument['hooks'] = @{}
    }
    $destHooks = $DestinationDocument['hooks']
    if (-not ($destHooks -is [hashtable])) {
        $destHooks = ConvertTo-OrderedHashtableFromObject -InputObject $destHooks
        $DestinationDocument['hooks'] = $destHooks
    }
    $sourceHooks = ConvertTo-OrderedHashtableFromObject -InputObject $SourceDocument['hooks']
    foreach ($eventName in @($sourceHooks.Keys)) {
        $additions = @($sourceHooks[$eventName])
        if (-not $destHooks.ContainsKey($eventName) -or $null -eq $destHooks[$eventName]) {
            $destHooks[$eventName] = $additions
        }
        else {
            $combined = @($destHooks[$eventName]) + $additions
            $destHooks[$eventName] = $combined
        }
    }
    if ($SourceDocument.ContainsKey('version') -and -not $DestinationDocument.ContainsKey('version')) {
        $DestinationDocument['version'] = $SourceDocument['version']
    }
}

function Install-JsonMergeComponent {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)]$Result,
        [Parameter(Mandatory)][string]$RepositoryRoot
    )
    $sourcePath = Join-Path $RepositoryRoot $Component.Source
    $sourceDoc = ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($sourcePath))
    $destPath = $Result.Path
    $destDoc = if (Test-Path -LiteralPath $destPath -PathType Leaf) {
        ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($destPath))
    } else { @{} }

    $mergeMode = if ($Component.ContainsKey('MergeMode')) { [string]$Component.MergeMode } else { 'ObjectKeys' }
    if ($mergeMode -eq 'HooksByCommand') {
        $prefix = [string]$Component.ManagedCommandSubstring
        Merge-ManagedHooksIntoDocument -DestinationDocument $destDoc -SourceDocument $sourceDoc -Substring $prefix
    }
    else {
        $rootKey = if ($Component.ContainsKey('RootKey')) { [string]$Component.RootKey } else { '' }
        $managedKeys = @(Get-ManagedJsonKeys -Component $Component -SourceDocument $sourceDoc)
        $sourceRoot = Get-JsonMergeRootMap -Document $sourceDoc -RootKey $rootKey
        $destRoot = Get-JsonMergeRootMap -Document $destDoc -RootKey $rootKey
        foreach ($key in $managedKeys) {
            $destRoot[$key] = $sourceRoot[$key]
        }
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destPath) | Out-Null
    [IO.File]::WriteAllText($destPath, (ConvertTo-PrettyJson -InputObject $destDoc) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
}

function Remove-JsonMergeComponent {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)]$Result
    )
    if ($Result.State -eq 'NotInstalled' -or -not (Test-Path -LiteralPath $Result.Path -PathType Leaf)) { return }
    $destDoc = ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($Result.Path))
    $mergeMode = if ($Component.ContainsKey('MergeMode')) { [string]$Component.MergeMode } else { 'ObjectKeys' }
    if ($mergeMode -eq 'HooksByCommand') {
        Remove-ManagedHooksFromDocument -Document $destDoc -Substring ([string]$Component.ManagedCommandSubstring)
    }
    else {
        $rootKey = if ($Component.ContainsKey('RootKey')) { [string]$Component.RootKey } else { '' }
        $managedKeys = @($Result.ManagedKeys)
        if ($managedKeys.Count -eq 0 -and $Component.ContainsKey('ManagedKeys')) {
            $managedKeys = @($Component.ManagedKeys)
        }
        $destRoot = Get-JsonMergeRootMap -Document $destDoc -RootKey $rootKey
        foreach ($key in $managedKeys) {
            if ($destRoot.ContainsKey($key)) { $destRoot.Remove($key) }
        }
        if (-not [string]::IsNullOrWhiteSpace($rootKey) -and $destDoc.ContainsKey($rootKey)) {
            $remaining = $destDoc[$rootKey]
            if (($remaining -is [hashtable]) -and $remaining.Count -eq 0) {
                $destDoc.Remove($rootKey)
            }
        }
    }

    $isEmpty = ($destDoc.Count -eq 0) -or (
        $destDoc.Count -eq 1 -and $destDoc.ContainsKey('hooks') -and ($destDoc['hooks'] -is [hashtable]) -and $destDoc['hooks'].Count -eq 0
    )
    if ($isEmpty) {
        Remove-Item -LiteralPath $Result.Path -Force
    }
    else {
        [IO.File]::WriteAllText($Result.Path, (ConvertTo-PrettyJson -InputObject $destDoc) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    }
}

function Get-TomlSectionMap {
    param([AllowEmptyString()][string]$Content)
    $sections = [ordered]@{}
    $preamble = New-Object System.Collections.Generic.List[string]
    $current = $null
    $buffer = New-Object System.Collections.Generic.List[string]
    $lines = if ([string]::IsNullOrEmpty($Content)) { @() } else { $Content.Split([char]10) }
    foreach ($line in $lines) {
        if ($line -match '^\s*\[([^\]]+)\]\s*$') {
            if ($null -eq $current) {
                $sections['__preamble__'] = ($preamble -join "`n").TrimEnd()
            }
            else {
                $sections[$current] = ($buffer -join "`n").TrimEnd()
            }
            $current = $Matches[1].Trim()
            $buffer = New-Object System.Collections.Generic.List[string]
            continue
        }
        if ($null -eq $current) {
            [void]$preamble.Add($line)
        }
        else {
            [void]$buffer.Add($line)
        }
    }
    if ($null -eq $current) {
        $sections['__preamble__'] = ($preamble -join "`n").TrimEnd()
    }
    else {
        if (-not $sections.Contains('__preamble__')) {
            $sections['__preamble__'] = ($preamble -join "`n").TrimEnd()
        }
        $sections[$current] = ($buffer -join "`n").TrimEnd()
    }
    if (-not $sections.Contains('__preamble__')) {
        $sections['__preamble__'] = ''
    }
    return $sections
}

function ConvertTo-TomlFromSectionMap {
    param([Parameter(Mandatory)]$Sections)
    $parts = New-Object System.Collections.Generic.List[string]
    $preamble = [string]$Sections['__preamble__']
    if (-not [string]::IsNullOrWhiteSpace($preamble)) {
        [void]$parts.Add($preamble.TrimEnd())
    }
    foreach ($name in @($Sections.Keys)) {
        if ($name -eq '__preamble__') { continue }
        $body = [string]$Sections[$name]
        $block = "[$name]"
        if (-not [string]::IsNullOrWhiteSpace($body)) {
            $block = $block + "`n" + $body.TrimEnd()
        }
        [void]$parts.Add($block)
    }
    if ($parts.Count -eq 0) { return '' }
    return (($parts -join "`n`n").TrimEnd() + "`n")
}

function Get-ManagedTomlTables {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)]$SourceSections
    )
    if ($Component.ContainsKey('ManagedTables') -and $null -ne $Component.ManagedTables -and @($Component.ManagedTables).Count -gt 0) {
        return @($Component.ManagedTables)
    }
    return @($SourceSections.Keys | Where-Object { $_ -ne '__preamble__' })
}

function Get-TomlTableMergeState {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot
    )
    $sourcePath = Join-Path $RepositoryRoot $Component.Source
    $destinationPath = Join-Path $DestinationRoot $Component.Destination
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required TomlTableMerge source was not found: $sourcePath"
    }
    $sourceSections = Get-TomlSectionMap -Content ([IO.File]::ReadAllText($sourcePath))
    $managedTables = @(Get-ManagedTomlTables -Component $Component -SourceSections $sourceSections)

    if (-not (Test-Path -LiteralPath $destinationPath -PathType Leaf)) {
        return [pscustomobject]@{
            State = 'NotInstalled'
            Path = $destinationPath
            SourceSections = $sourceSections
            ManagedTables = $managedTables
        }
    }

    $destSections = Get-TomlSectionMap -Content ([IO.File]::ReadAllText($destinationPath))
    $missing = @()
    $changed = $false
    foreach ($table in $managedTables) {
        if (-not $destSections.Contains($table)) {
            $missing += $table
            continue
        }
        $expected = if ($sourceSections.Contains($table)) { [string]$sourceSections[$table] } else { '' }
        $actual = [string]$destSections[$table]
        if ((Get-NormalizedTextSha256 $expected) -ne (Get-NormalizedTextSha256 $actual)) {
            $changed = $true
        }
    }

    $state = if ($missing.Count -eq $managedTables.Count) { 'NotInstalled' }
        elseif ($missing.Count -gt 0 -or $changed) { 'Changed' }
        else { 'Installed' }

    return [pscustomobject]@{
        State = $state
        Path = $destinationPath
        SourceSections = $sourceSections
        DestinationSections = $destSections
        ManagedTables = $managedTables
    }
}

function Install-TomlTableMergeComponent {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)]$Result,
        [Parameter(Mandatory)][string]$RepositoryRoot
    )
    $sourcePath = Join-Path $RepositoryRoot $Component.Source
    $sourceSections = Get-TomlSectionMap -Content ([IO.File]::ReadAllText($sourcePath))
    $managedTables = @(Get-ManagedTomlTables -Component $Component -SourceSections $sourceSections)
    $destPath = $Result.Path
    $destSections = if (Test-Path -LiteralPath $destPath -PathType Leaf) {
        Get-TomlSectionMap -Content ([IO.File]::ReadAllText($destPath))
    } else {
        Get-TomlSectionMap -Content ''
    }

    foreach ($table in $managedTables) {
        $destSections[$table] = if ($sourceSections.Contains($table)) { $sourceSections[$table] } else { '' }
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destPath) | Out-Null
    [IO.File]::WriteAllText($destPath, (ConvertTo-TomlFromSectionMap -Sections $destSections), [Text.UTF8Encoding]::new($false))
}

function Remove-TomlTableMergeComponent {
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)]$Result
    )
    if ($Result.State -eq 'NotInstalled' -or -not (Test-Path -LiteralPath $Result.Path -PathType Leaf)) { return }
    $destSections = Get-TomlSectionMap -Content ([IO.File]::ReadAllText($Result.Path))
    $managedTables = @($Result.ManagedTables)
    if ($managedTables.Count -eq 0 -and $Component.ContainsKey('ManagedTables')) {
        $managedTables = @($Component.ManagedTables)
    }
    foreach ($table in $managedTables) {
        if ($destSections.Contains($table)) { $destSections.Remove($table) }
    }
    $remainingKeys = @($destSections.Keys | Where-Object { $_ -ne '__preamble__' })
    $preamble = [string]$destSections['__preamble__']
    if ($remainingKeys.Count -eq 0 -and [string]::IsNullOrWhiteSpace($preamble)) {
        Remove-Item -LiteralPath $Result.Path -Force
    }
    else {
        [IO.File]::WriteAllText($Result.Path, (ConvertTo-TomlFromSectionMap -Sections $destSections), [Text.UTF8Encoding]::new($false))
    }
}

function Invoke-CodeGraphOfficialInstaller {
    [CmdletBinding(SupportsShouldProcess)]
    param()
    if (-not (Test-SkillCommandAvailable -CommandName 'codegraph')) {
        throw 'codegraph command is not available.'
    }
    $args = @('install', '--target=cursor,codex', '--yes')
    $commandText = "codegraph $($args -join ' ')"
    if (-not $PSCmdlet.ShouldProcess('codegraph', 'Run official CodeGraph installer')) {
        Write-Host "WhatIf: $commandText"
        return $true
    }
    Write-Host "Running official installer: $commandText"
    & codegraph @args
    if ($LASTEXITCODE -ne 0) {
        throw "codegraph install failed with exit code $LASTEXITCODE."
    }
    return $true
}
