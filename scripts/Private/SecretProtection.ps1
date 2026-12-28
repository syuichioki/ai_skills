Set-StrictMode -Version Latest

function Get-PlaintextSecretPattern {
    return '(?:(?:gh[pousr]|github_pat)_[A-Za-z0-9_]{8,}|ctx7sk-[A-Za-z0-9_-]{8,}|sk-ant-[A-Za-z0-9_-]{10,}|sk-(?:proj|svcacct)-[A-Za-z0-9_-]{10,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIzaSy[A-Za-z0-9_-]{20,})'
}

function Format-RedactedSecretText {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return [regex]::Replace($Text, (Get-PlaintextSecretPattern), '***REDACTED***')
}

function Test-IsProtectedMcpConfigPath {
    param([Parameter(Mandatory)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $normalized = $Path.Replace('/', '\')
    return (
        $normalized.EndsWith('\.cursor\mcp.json', [StringComparison]::OrdinalIgnoreCase) -or
        $normalized.EndsWith('\.codex\config.toml', [StringComparison]::OrdinalIgnoreCase) -or
        $normalized.EndsWith('\.gemini\config\mcp_config.json', [StringComparison]::OrdinalIgnoreCase)
    )
}

function Test-PathContainsPlaintextSecret {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    if (-not (Test-IsProtectedMcpConfigPath -Path $Path)) { return $false }
    try {
        $raw = [IO.File]::ReadAllText($Path)
        return ($raw -match (Get-PlaintextSecretPattern))
    }
    catch {
        return $false
    }
}

function Test-PathContainsPlaintextGitHubPat {
    param([Parameter(Mandatory)][string]$Path)
    return (Test-PathContainsPlaintextSecret -Path $Path)
}

function Resolve-ManagedPlaintextSecret {
    param(
        [AllowEmptyString()][string]$Value,
        [string]$KeyName = '',
        [string]$ServerName = '',
        [switch]$IsEnvEntry
    )

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $trimmed = $Value.Trim()

    # 既に環境変数参照・プレースホルダになっている値は対象外
    if ($trimmed -match '\$\{env:[^}]+\}' -or $trimmed -match '^\$[A-Za-z_][A-Za-z0-9_]*$' -or $trimmed -match '^<[^>]+>$') {
        return $null
    }

    $ghMatch = [regex]::Match($trimmed, '^(Bearer\s+)?((?:gh[pousr]|github_pat)_[A-Za-z0-9_]{8,})$', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($ghMatch.Success) {
        $envVar = if ($IsEnvEntry -and ($KeyName -match '^[A-Za-z_][A-Za-z0-9_]*$')) { $KeyName } else { 'GITHUB_PERSONAL_ACCESS_TOKEN' }
        return [pscustomobject]@{
            Kind = 'GitHubPat'
            EnvVarName = $envVar
            Token = $ghMatch.Groups[2].Value
            HadBearerPrefix = -not [string]::IsNullOrEmpty($ghMatch.Groups[1].Value)
        }
    }

    $c7Match = [regex]::Match($trimmed, '^(Bearer\s+)?(ctx7sk-[A-Za-z0-9_-]{8,})$', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($c7Match.Success) {
        $envVar = if ($IsEnvEntry -and ($KeyName -match '^[A-Za-z_][A-Za-z0-9_]*$')) { $KeyName } else { 'CONTEXT7_API_KEY' }
        return [pscustomobject]@{
            Kind = 'Context7ApiKey'
            EnvVarName = $envVar
            Token = $c7Match.Groups[2].Value
            HadBearerPrefix = -not [string]::IsNullOrEmpty($c7Match.Groups[1].Value)
        }
    }

    return $null
}

function Add-UniqueNotice {
    param(
        [AllowNull()][Collections.Generic.List[string]]$Notices,
        [Parameter(Mandatory)][string]$Message
    )
    if ($null -ne $Notices -and -not $Notices.Contains($Message)) {
        $Notices.Add($Message)
    }
}

function Save-SecretToUserEnvironment {
    param(
        [Parameter(Mandatory)][string]$EnvVarName,
        [Parameter(Mandatory)][string]$TokenValue,
        [Parameter(Mandatory)][bool]$IsRealProfile,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [Parameter(Mandatory)][string]$FileLabel,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    if (-not $IsRealProfile -and -not $SkipEnvironmentWrite) {
        $skipMsg = "非実プロファイル（-DestinationRoot）のため $FileLabel の平文シークレット退避をスキップしました（トークンは保持）"
        Write-Host "  $skipMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $skipMsg
        return $false
    }

    $existingValue = $null
    if ($null -ne $ExistingEnvLookup -and $ExistingEnvLookup.ContainsKey($EnvVarName)) {
        $existingValue = [string]$ExistingEnvLookup[$EnvVarName]
    }
    elseif ($IsRealProfile -and -not $SkipEnvironmentWrite) {
        $existingValue = [Environment]::GetEnvironmentVariable($EnvVarName, 'User')
    }

    if (-not [string]::IsNullOrEmpty($existingValue) -and -not [string]::Equals($existingValue, $TokenValue, [StringComparison]::Ordinal)) {
        $conflictMsg = "既存のユーザー環境変数 $EnvVarName に異なる値が設定されているため、$FileLabel の平文シークレット自動上書きをスキップしました（手動で統一・ローテーションしてください）"
        Write-Host "  $conflictMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $conflictMsg
        return $false
    }

    if ($IsRealProfile -and -not $SkipEnvironmentWrite) {
        [Environment]::SetEnvironmentVariable($EnvVarName, $TokenValue, 'User')
    }
    if ($null -ne $ExistingEnvLookup) {
        $ExistingEnvLookup[$EnvVarName] = $TokenValue
    }
    return $true
}

function Test-ValueContainsSecretPattern {
    param(
        [AllowNull()]$Value,
        [Parameter(Mandatory)][string]$SecretPattern
    )
    if ($null -eq $Value) { return $false }
    if ($Value -is [string]) {
        return ($Value -match $SecretPattern)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        foreach ($k in @($Value.Keys)) {
            if (([string]$k) -match $SecretPattern) { return $true }
            if (Test-ValueContainsSecretPattern -Value $Value[$k] -SecretPattern $SecretPattern) { return $true }
        }
        return $false
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        foreach ($item in $Value) {
            if (Test-ValueContainsSecretPattern -Value $item -SecretPattern $SecretPattern) { return $true }
        }
        return $false
    }
    return (([string]$Value) -match $SecretPattern)
}

function Test-McpDocHasSecretOutsideManagedFields {
    param(
        [Parameter(Mandatory)][hashtable]$Doc,
        [Parameter(Mandatory)][string]$SecretPattern
    )
    foreach ($topKey in @($Doc.Keys)) {
        if (([string]$topKey) -match $SecretPattern) { return $true }
        if ($topKey -eq 'mcpServers' -and ($Doc[$topKey] -is [hashtable])) {
            foreach ($serverName in @($Doc['mcpServers'].Keys)) {
                if (([string]$serverName) -match $SecretPattern) { return $true }
                $server = $Doc['mcpServers'][$serverName]
                if (-not ($server -is [hashtable])) {
                    if (Test-ValueContainsSecretPattern -Value $server -SecretPattern $SecretPattern) { return $true }
                    continue
                }
                foreach ($propKey in @($server.Keys)) {
                    if (([string]$propKey) -match $SecretPattern) { return $true }
                    if (($propKey -eq 'headers' -or $propKey -eq 'env') -and ($server[$propKey] -is [hashtable])) {
                        foreach ($innerKey in @($server[$propKey].Keys)) {
                            if (([string]$innerKey) -match $SecretPattern) { return $true }
                        }
                        continue
                    }
                    if (Test-ValueContainsSecretPattern -Value $server[$propKey] -SecretPattern $SecretPattern) { return $true }
                }
            }
            continue
        }
        if (Test-ValueContainsSecretPattern -Value $Doc[$topKey] -SecretPattern $SecretPattern) { return $true }
    }
    return $false
}

function Protect-CursorMcpSecrets {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $mcpPath = Join-Path $DestinationRoot '.cursor\mcp.json'
    if (-not (Test-Path -LiteralPath $mcpPath -PathType Leaf)) { return $false }

    $rawText = [IO.File]::ReadAllText($mcpPath)
    $secretPattern = Get-PlaintextSecretPattern
    if ($rawText -notmatch $secretPattern) { return $false }

    try {
        $doc = ConvertFrom-JsonHashtable -Json $rawText
    }
    catch {
        $parseMsg = '.cursor/mcp.json の JSON を解析できなかったため自動退避をスキップしました（永続バックアップは抑止しました。構文を修正し手動で環境変数へ移行してください）'
        Write-Host "  $parseMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $parseMsg
        return $false
    }
    if (-not ($doc -is [hashtable]) -or -not $doc.ContainsKey('mcpServers') -or -not ($doc['mcpServers'] -is [hashtable])) {
        $genericMsg = '.cursor/mcp.json に平文シークレットを検出しました（永続バックアップを抑止しました。環境変数への移行とローテーションを推奨）'
        Write-Host "  $genericMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $genericMsg
        return $false
    }

    $isRealProfile = Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot
    $migratedEnvVars = [Collections.Generic.List[string]]::new()
    $hasRemainingGenericSecret = Test-McpDocHasSecretOutsideManagedFields -Doc $doc -SecretPattern $secretPattern
    $dirty = $false
    $shouldProcessApproved = $false

    foreach ($serverName in @($doc['mcpServers'].Keys)) {
        $server = $doc['mcpServers'][$serverName]
        if (-not ($server -is [hashtable])) { continue }

        if ($server.ContainsKey('headers') -and ($server['headers'] -is [hashtable])) {
            foreach ($headerName in @($server['headers'].Keys)) {
                $val = [string]$server['headers'][$headerName]
                $resolved = Resolve-ManagedPlaintextSecret -Value $val -KeyName ([string]$headerName) -ServerName ([string]$serverName)
                if ($null -eq $resolved) {
                    if ($val -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    continue
                }
                if (-not $shouldProcessApproved) {
                    if (-not $PSCmdlet.ShouldProcess($mcpPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                        return $false
                    }
                    $shouldProcessApproved = $true
                }
                $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.cursor/mcp.json' -Notices $Notices
                if (-not $saved) { continue }
                $useBearer = $resolved.HadBearerPrefix -or ([string]::Equals([string]$headerName, 'Authorization', [StringComparison]::OrdinalIgnoreCase))
                $placeholder = '${env:' + $resolved.EnvVarName + '}'
                $server['headers'][$headerName] = if ($useBearer) { "Bearer $placeholder" } else { $placeholder }
                if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                $dirty = $true
            }
        }

        if ($server.ContainsKey('env') -and ($server['env'] -is [hashtable])) {
            foreach ($envKey in @($server['env'].Keys)) {
                $val = [string]$server['env'][$envKey]
                $resolved = Resolve-ManagedPlaintextSecret -Value $val -KeyName ([string]$envKey) -ServerName ([string]$serverName) -IsEnvEntry
                if ($null -eq $resolved) {
                    if ($val -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    continue
                }
                if (-not $shouldProcessApproved) {
                    if (-not $PSCmdlet.ShouldProcess($mcpPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                        return $false
                    }
                    $shouldProcessApproved = $true
                }
                $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.cursor/mcp.json' -Notices $Notices
                if (-not $saved) { continue }
                $server['env'][$envKey] = '${env:' + $resolved.EnvVarName + '}'
                if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                $dirty = $true
            }
        }
    }

    if ($dirty) {
        # 平文シークレットが永続バックアップへ残らないよう、一時スナップショット（成功時削除）のみ記録する。
        Save-SkillTransactionPath -Transaction $Transaction -Path $mcpPath
        [IO.File]::WriteAllText($mcpPath, ((ConvertTo-PrettyJson -InputObject $doc) + [Environment]::NewLine), [Text.UTF8Encoding]::new($false))
        $envList = $migratedEnvVars -join ', '
        $msg = "平文の MCP シークレット（.cursor/mcp.json）を環境変数 $envList へ退避しました（平文バックアップは作成していません。提供元でのキー再発行・ローテーション、または OAuth 連携への切替を推奨）"
        Write-Host "  $msg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $msg
    }

    if ($hasRemainingGenericSecret) {
        $warnMsg = '.cursor/mcp.json に自動退避対象外の平文シークレットを検出しました（永続バックアップは抑止しました。手動で環境変数へ移行してください）'
        Write-Host "  $warnMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $warnMsg
    }

    return $dirty
}

function Protect-CursorGitHubMcpToken {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    return (Protect-CursorMcpSecrets -DestinationRoot $DestinationRoot -Transaction $Transaction -BackupRoot $BackupRoot -BackupContext $BackupContext -NoBackup:$NoBackup -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -Notices $Notices -WhatIf:$WhatIfPreference)
}

function Unquote-TomlBasicOrLiteralString {
    param([Parameter(Mandatory)][string]$RawToken)
    $t = $RawToken.Trim()
    if ($t.Length -ge 2 -and $t.StartsWith('"') -and $t.EndsWith('"')) {
        return $t.Substring(1, $t.Length - 2).Replace('\"', '"').Replace('\\', '\')
    }
    if ($t.Length -ge 2 -and $t.StartsWith("'") -and $t.EndsWith("'")) {
        return $t.Substring(1, $t.Length - 2)
    }
    return $null
}

function Format-TomlKey {
    param([Parameter(Mandatory)][string]$Key)
    if ($Key -match '^[A-Za-z0-9_-]+$') { return $Key }
    return '"' + ($Key.Replace('\', '\\').Replace('"', '\"')) + '"'
}

function Format-TomlBasicString {
    param([Parameter(Mandatory)][string]$Value)
    return '"' + ($Value.Replace('\', '\\').Replace('"', '\"')) + '"'
}

function Split-TomlInlineTableEntries {
    param([Parameter(Mandatory)][string]$InnerText)
    $entries = [Collections.Generic.List[string]]::new()
    $current = [Text.StringBuilder]::new()
    $inDouble = $false
    $inSingle = $false
    $escaped = $false
    for ($i = 0; $i -lt $InnerText.Length; $i++) {
        $ch = $InnerText[$i]
        if ($escaped) {
            [void]$current.Append($ch)
            $escaped = $false
            continue
        }
        if ($inDouble -and $ch -eq '\') {
            [void]$current.Append($ch)
            $escaped = $true
            continue
        }
        if (-not $inSingle -and $ch -eq '"') {
            $inDouble = -not $inDouble
            [void]$current.Append($ch)
            continue
        }
        if (-not $inDouble -and $ch -eq "'") {
            $inSingle = -not $inSingle
            [void]$current.Append($ch)
            continue
        }
        if (-not $inDouble -and -not $inSingle -and $ch -eq ',') {
            $piece = $current.ToString().Trim()
            if (-not [string]::IsNullOrEmpty($piece)) { $entries.Add($piece) }
            [void]$current.Clear()
            continue
        }
        [void]$current.Append($ch)
    }
    $tail = $current.ToString().Trim()
    if (-not [string]::IsNullOrEmpty($tail)) { $entries.Add($tail) }
    return $entries.ToArray()
}

function Strip-TomlTrailingComment {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $inDouble = $false
    $inSingle = $false
    $escaped = $false
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($escaped) {
            $escaped = $false
            continue
        }
        if ($inDouble -and $ch -eq '\') {
            $escaped = $true
            continue
        }
        if (-not $inSingle -and $ch -eq '"') {
            $inDouble = -not $inDouble
            continue
        }
        if (-not $inDouble -and $ch -eq "'") {
            $inSingle = -not $inSingle
            continue
        }
        if (-not $inDouble -and -not $inSingle -and $ch -eq '#') {
            return $Text.Substring(0, $i).TrimEnd()
        }
    }
    return $Text
}

function Update-TomlLexicalState {
    param(
        [AllowEmptyString()][string]$Line,
        [Parameter(Mandatory)][hashtable]$State
    )
    $i = 0
    $len = $Line.Length
    $inDouble = $false
    $inSingle = $false

    while ($i -lt $len) {
        if ($null -ne $State['MultilineDelim']) {
            $delim = [string]$State['MultilineDelim']
            if ($delim -eq '"""') {
                if ($Line[$i] -eq '\') {
                    $i += 2
                    continue
                }
                if ($i + 2 -lt $len -and $Line.Substring($i, 3) -eq '"""') {
                    # TOML 1.0: 閉じ """ の直前に最大 2 個の " を含められる
                    $quoteCount = 0
                    while ($i + $quoteCount -lt $len -and $Line[$i + $quoteCount] -eq '"') {
                        $quoteCount++
                    }
                    $State['MultilineDelim'] = $null
                    $i += $quoteCount
                    continue
                }
                $i++
                continue
            }
            else {
                # 複数行リテラル文字列 '''...''' はエスケープなし
                if ($i + 2 -lt $len -and $Line.Substring($i, 3) -eq "'''") {
                    $quoteCount = 0
                    while ($i + $quoteCount -lt $len -and $Line[$i + $quoteCount] -eq "'") {
                        $quoteCount++
                    }
                    $State['MultilineDelim'] = $null
                    $i += $quoteCount
                    continue
                }
                $i++
                continue
            }
        }

        $ch = $Line[$i]
        if ($inDouble) {
            if ($ch -eq '\') { $i += 2; continue }
            if ($ch -eq '"') { $inDouble = $false }
            $i++
            continue
        }
        if ($inSingle) {
            if ($ch -eq "'") { $inSingle = $false }
            $i++
            continue
        }

        if ($ch -eq '#') { break }
        if ($i + 2 -lt $len -and $Line.Substring($i, 3) -eq '"""') {
            $State['MultilineDelim'] = '"""'
            $i += 3
            continue
        }
        if ($i + 2 -lt $len -and $Line.Substring($i, 3) -eq "'''") {
            $State['MultilineDelim'] = "'''"
            $i += 3
            continue
        }
        if ($ch -eq '"') { $inDouble = $true; $i++; continue }
        if ($ch -eq "'") { $inSingle = $true; $i++; continue }
        if ($ch -eq '[') { $State['ArrayDepth'] = [int]$State['ArrayDepth'] + 1; $i++; continue }
        if ($ch -eq ']') {
            if ([int]$State['ArrayDepth'] -gt 0) { $State['ArrayDepth'] = [int]$State['ArrayDepth'] - 1 }
            $i++
            continue
        }
        if ($ch -eq '{') { $State['BraceDepth'] = [int]$State['BraceDepth'] + 1; $i++; continue }
        if ($ch -eq '}') {
            if ([int]$State['BraceDepth'] -gt 0) { $State['BraceDepth'] = [int]$State['BraceDepth'] - 1 }
            $i++
            continue
        }
        $i++
    }
}

function Get-TomlBlockList {
    param([AllowEmptyString()][string]$Content)
    $blocks = [Collections.Generic.List[object]]::new()
    $current = [pscustomobject]@{
        Kind = 'Preamble'
        HeaderLine = ''
        Name = '__preamble__'
        Lines = [Collections.Generic.List[string]]::new()
    }
    $blocks.Add($current)

    if (-not [string]::IsNullOrEmpty($Content)) {
        $lexState = @{
            MultilineDelim = $null
            ArrayDepth = 0
            BraceDepth = 0
        }
        $rawLines = [string[]]($Content.Split([char]10))
        foreach ($rawLine in $rawLines) {
            $line = $rawLine.TrimEnd("`r")
            $atTopLevel = ($null -eq $lexState['MultilineDelim']) -and ([int]$lexState['ArrayDepth'] -eq 0) -and ([int]$lexState['BraceDepth'] -eq 0)
            if ($atTopLevel -and $line -match '^\s*\[\[([^\]]+)\]\]\s*(?:#.*)?$') {
                $current = [pscustomobject]@{
                    Kind = 'ArrayOfTables'
                    HeaderLine = $line
                    Name = $Matches[1].Trim()
                    Lines = [Collections.Generic.List[string]]::new()
                }
                $blocks.Add($current)
                continue
            }
            if ($atTopLevel -and $line -match '^\s*\[([^\[\]]+)\]\s*(?:#.*)?$') {
                $current = [pscustomobject]@{
                    Kind = 'Table'
                    HeaderLine = $line
                    Name = $Matches[1].Trim()
                    Lines = [Collections.Generic.List[string]]::new()
                }
                $blocks.Add($current)
                continue
            }
            $current.Lines.Add($line)
            Update-TomlLexicalState -Line $line -State $lexState
        }
    }
    return $blocks.ToArray()
}

function Find-TomlTableBlock {
    param(
        [Parameter(Mandatory)][Collections.Generic.List[object]]$Blocks,
        [Parameter(Mandatory)][string]$TableName
    )
    foreach ($blk in $Blocks) {
        if ($blk.Kind -eq 'Table' -and $blk.Name -eq $TableName) {
            return $blk
        }
    }
    return $null
}

function Find-OrAddTomlTableBlock {
    param(
        [Parameter(Mandatory)][Collections.Generic.List[object]]$Blocks,
        [Parameter(Mandatory)][string]$TableName
    )
    $found = Find-TomlTableBlock -Blocks $Blocks -TableName $TableName
    if ($null -ne $found) { return $found }
    $created = [pscustomobject]@{
        Kind = 'Table'
        HeaderLine = "[$TableName]"
        Name = $TableName
        Lines = [Collections.Generic.List[string]]::new()
    }
    $Blocks.Add($created)
    return $created
}

function Get-TrimmedTomlBlockBody {
    param([Parameter(Mandatory)]$Block)
    $text = ($Block.Lines -join "`n").TrimEnd()
    return $text
}

function Set-TomlBlockLinesFromBody {
    param(
        [Parameter(Mandatory)]$Block,
        [AllowEmptyString()][string]$Body
    )
    $Block.Lines.Clear()
    if (-not [string]::IsNullOrEmpty($Body)) {
        $Block.Lines.AddRange([string[]]($Body.TrimEnd().Split([char]10)))
    }
}

function ConvertTo-TomlFromBlockList {
    param([Parameter(Mandatory)][Collections.Generic.List[object]]$Blocks)
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($blk in $Blocks) {
        $body = Get-TrimmedTomlBlockBody -Block $blk
        if ($blk.Kind -eq 'Preamble') {
            if (-not [string]::IsNullOrWhiteSpace($body)) {
                $parts.Add($body)
            }
            continue
        }
        $chunk = if ([string]::IsNullOrWhiteSpace($body)) { $blk.HeaderLine } else { $blk.HeaderLine + "`n" + $body }
        $parts.Add($chunk)
    }
    if ($parts.Count -eq 0) { return '' }
    return (($parts -join "`n`n").TrimEnd() + "`n")
}

function Parse-TomlKeyValueLine {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Line)
    $codeLine = Strip-TomlTrailingComment -Text $Line
    if ([string]::IsNullOrWhiteSpace($codeLine)) { return $null }
    $m = [regex]::Match($codeLine, '^\s*("(?:\\.|[^"\\])*"|''[^'']*''|[A-Za-z0-9_-]+)\s*=\s*(.+?)\s*$')
    if (-not $m.Success) { return $null }
    $rawKey = $m.Groups[1].Value
    $key = if (($rawKey.StartsWith('"') -and $rawKey.EndsWith('"')) -or ($rawKey.StartsWith("'") -and $rawKey.EndsWith("'"))) {
        Unquote-TomlBasicOrLiteralString -RawToken $rawKey
    }
    else {
        $rawKey
    }
    return [pscustomobject]@{
        RawKey = $rawKey
        Key = $key
        RawValue = $m.Groups[2].Value.Trim()
    }
}

function Get-TomlEnvVarEntryName {
    param([Parameter(Mandatory)][string]$RawToken)
    $unq = Unquote-TomlBasicOrLiteralString -RawToken $RawToken
    if ($null -ne $unq) { return $unq }
    $t = $RawToken.Trim()
    if ($t.StartsWith('{') -and $t.EndsWith('}')) {
        $inner = $t.Substring(1, $t.Length - 2)
        foreach ($entry in @(Split-TomlInlineTableEntries -InnerText $inner)) {
            $kv = Parse-TomlKeyValueLine -Line $entry
            if ($null -ne $kv -and $kv.Key -eq 'name') {
                return (Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue)
            }
        }
    }
    return $null
}

function Test-TomlArrayInnerValid {
    param([AllowEmptyString()][string]$ArrayInner)
    if ([string]::IsNullOrWhiteSpace($ArrayInner)) { return $true }

    $cleaned = [Text.StringBuilder]::new()
    $inD = $false; $inS = $false; $esc = $false
    $braceDepth = 0
    $sawComma = $false
    $items = [Collections.Generic.List[string]]::new()

    for ($k = 0; $k -lt $ArrayInner.Length; $k++) {
        $ch = $ArrayInner[$k]
        if ($esc) { [void]$cleaned.Append($ch); $esc = $false; continue }
        if ($inD -and $ch -eq '\') { [void]$cleaned.Append($ch); $esc = $true; continue }
        if (-not $inS -and $ch -eq '"') { $inD = -not $inD; [void]$cleaned.Append($ch); continue }
        if (-not $inD -and $ch -eq "'") { $inS = -not $inS; [void]$cleaned.Append($ch); continue }
        if (-not $inD -and -not $inS) {
            if ($ch -eq '{') { $braceDepth++; [void]$cleaned.Append($ch); continue }
            if ($ch -eq '}') {
                if ($braceDepth -le 0) { return $false }
                $braceDepth--
                [void]$cleaned.Append($ch)
                continue
            }
            if ($ch -eq ',' -and $braceDepth -eq 0) {
                $piece = $cleaned.ToString().Trim()
                if ([string]::IsNullOrEmpty($piece)) { return $false }
                $items.Add($piece)
                [void]$cleaned.Clear()
                $sawComma = $true
                continue
            }
        }
        [void]$cleaned.Append($ch)
    }

    if ($inD -or $inS -or $esc -or $braceDepth -ne 0) { return $false }
    $tail = $cleaned.ToString().Trim()
    if (-not [string]::IsNullOrEmpty($tail)) {
        $items.Add($tail)
    }
    elseif (-not $sawComma) {
        return $true
    }

    foreach ($item in $items) {
        $isBasicStr = $item -match '^"(?:\\.|[^"\\])*"$'
        $isLiteralStr = $item -match "^'[^']*'$"
        $isInlineTable = $item.StartsWith('{') -and $item.EndsWith('}')
        if (-not ($isBasicStr -or $isLiteralStr -or $isInlineTable)) {
            return $false
        }
    }
    return $true
}

function Find-TomlArrayCloseInLine {
    param(
        [AllowEmptyString()][string]$Line,
        [Parameter(Mandatory)][hashtable]$State
    )
    for ($c = 0; $c -lt $Line.Length; $c++) {
        $ch = $Line[$c]
        if ([bool]$State['Escaped']) { $State['Escaped'] = $false; continue }
        if ([bool]$State['InDouble'] -and $ch -eq '\') { $State['Escaped'] = $true; continue }
        if (-not [bool]$State['InSingle'] -and $ch -eq '"') { $State['InDouble'] = -not [bool]$State['InDouble']; continue }
        if (-not [bool]$State['InDouble'] -and $ch -eq "'") { $State['InSingle'] = -not [bool]$State['InSingle']; continue }
        if (-not [bool]$State['InDouble'] -and -not [bool]$State['InSingle']) {
            if ($ch -eq '{') { $State['BraceDepth'] = [int]$State['BraceDepth'] + 1; continue }
            if ($ch -eq '}' -and [int]$State['BraceDepth'] -gt 0) { $State['BraceDepth'] = [int]$State['BraceDepth'] - 1; continue }
            if ($ch -eq '[') { $State['BracketDepth'] = [int]$State['BracketDepth'] + 1; continue }
            if ($ch -eq ']') {
                $State['BracketDepth'] = [int]$State['BracketDepth'] - 1
                if ([int]$State['BracketDepth'] -eq 0 -and [int]$State['BraceDepth'] -eq 0) {
                    return $c
                }
            }
        }
    }
    return -1
}

function Find-TomlStringArrayKeyRange {
    param(
        [AllowEmptyCollection()][string[]]$Lines,
        [Parameter(Mandatory)][string]$KeyName
    )
    $escapedKey = [regex]::Escape($KeyName)
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $codeLine = Strip-TomlTrailingComment -Text $Lines[$i]
        if ($codeLine -match ('^\s*' + $escapedKey + '\s*=\s*\[(.*)$')) {
            $rest = $Matches[1]
            $scanState = @{
                InDouble = $false
                InSingle = $false
                Escaped = $false
                BracketDepth = 1
                BraceDepth = 0
            }
            $closePos = Find-TomlArrayCloseInLine -Line $rest -State $scanState
            if ($closePos -ge 0) {
                $afterClose = $rest.Substring($closePos + 1)
                $inner = $rest.Substring(0, $closePos)
                if (-not [string]::IsNullOrWhiteSpace($afterClose) -or -not (Test-TomlArrayInnerValid -ArrayInner $inner)) {
                    return [pscustomobject]@{
                        Status = 'Invalid'
                        StartIndex = $i
                        EndIndex = -1
                        ArrayInner = ''
                    }
                }
                return [pscustomobject]@{
                    Status = 'Found'
                    StartIndex = $i
                    EndIndex = $i
                    ArrayInner = $inner
                }
            }
            $sb = [Text.StringBuilder]::new()
            [void]$sb.Append($rest)
            for ($j = $i + 1; $j -lt $Lines.Count; $j++) {
                $ln = Strip-TomlTrailingComment -Text $Lines[$j]
                $closePos = Find-TomlArrayCloseInLine -Line $ln -State $scanState
                if ($closePos -ge 0) {
                    $afterClose = $ln.Substring($closePos + 1)
                    [void]$sb.Append(' ')
                    [void]$sb.Append($ln.Substring(0, $closePos))
                    $inner = $sb.ToString()
                    if (-not [string]::IsNullOrWhiteSpace($afterClose) -or -not (Test-TomlArrayInnerValid -ArrayInner $inner)) {
                        return [pscustomobject]@{
                            Status = 'Invalid'
                            StartIndex = $i
                            EndIndex = -1
                            ArrayInner = ''
                        }
                    }
                    return [pscustomobject]@{
                        Status = 'Found'
                        StartIndex = $i
                        EndIndex = $j
                        ArrayInner = $inner
                    }
                }
                [void]$sb.Append(' ')
                [void]$sb.Append($ln)
            }
            return [pscustomobject]@{
                Status = 'Unclosed'
                StartIndex = $i
                EndIndex = -1
                ArrayInner = ''
            }
        }
        if ($codeLine -match ('^\s*' + $escapedKey + '\s*=')) {
            return [pscustomobject]@{
                Status = 'Invalid'
                StartIndex = $i
                EndIndex = -1
                ArrayInner = ''
            }
        }
    }
    return [pscustomobject]@{
        Status = 'NotFound'
        StartIndex = -1
        EndIndex = -1
        ArrayInner = ''
    }
}

function Test-TomlStringArrayKeyUpdatable {
    param(
        [AllowEmptyString()][string]$Body,
        [Parameter(Mandatory)][string]$KeyName
    )
    $lines = [string[]]@()
    if (-not [string]::IsNullOrEmpty($Body)) {
        $lines = [string[]]($Body.Split([char]10))
    }
    $range = Find-TomlStringArrayKeyRange -Lines $lines -KeyName $KeyName
    return ($range.Status -eq 'NotFound' -or $range.Status -eq 'Found')
}

function Set-TomlStringArrayKeyInBody {
    param(
        [AllowEmptyString()][string]$Body,
        [Parameter(Mandatory)][string]$KeyName,
        [Parameter(Mandatory)][string[]]$ValuesToAdd
    )
    $lines = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrEmpty($Body)) {
        $lines.AddRange([string[]]($Body.Split([char]10)))
    }
    $range = Find-TomlStringArrayKeyRange -Lines $lines.ToArray() -KeyName $KeyName
    if ($range.Status -eq 'Unclosed' -or $range.Status -eq 'Invalid') {
        # 閉じ括弧が見つからない破損配列や非配列値は安全のため変更せず、既存行を維持する
        return (($lines -join "`n").TrimEnd())
    }
    $startIndex = $range.StartIndex
    $endIndex = $range.EndIndex
    $arrayInner = $range.ArrayInner

    # コメント行を除去しつつ、既存の配列要素（文字列・{ name = "...", ... } 等のインラインテーブル両方）を生テキストのまま保持する
    $rawItems = [Collections.Generic.List[string]]::new()
    $knownNames = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($arrayInner)) {
        $cleaned = [Text.StringBuilder]::new()
        $inD = $false; $inS = $false; $esc = $false
        $inBrace = 0
        for ($k = 0; $k -lt $arrayInner.Length; $k++) {
            $ch = $arrayInner[$k]
            if ($esc) { [void]$cleaned.Append($ch); $esc = $false; continue }
            if ($inD -and $ch -eq '\') { [void]$cleaned.Append($ch); $esc = $true; continue }
            if (-not $inS -and $ch -eq '"') { $inD = -not $inD; [void]$cleaned.Append($ch); continue }
            if (-not $inD -and $ch -eq "'") { $inS = -not $inS; [void]$cleaned.Append($ch); continue }
            if (-not $inD -and -not $inS) {
                if ($ch -eq '{') { $inBrace++; [void]$cleaned.Append($ch); continue }
                if ($ch -eq '}' -and $inBrace -gt 0) { $inBrace--; [void]$cleaned.Append($ch); continue }
                if ($ch -eq ',' -and $inBrace -eq 0) {
                    $piece = $cleaned.ToString().Trim()
                    if (-not [string]::IsNullOrEmpty($piece)) {
                        $rawItems.Add($piece)
                        $ename = Get-TomlEnvVarEntryName -RawToken $piece
                        if ($null -ne $ename -and -not $knownNames.Contains($ename)) { $knownNames.Add($ename) }
                    }
                    [void]$cleaned.Clear()
                    continue
                }
            }
            [void]$cleaned.Append($ch)
        }
        $tail = $cleaned.ToString().Trim()
        if (-not [string]::IsNullOrEmpty($tail)) {
            $rawItems.Add($tail)
            $ename = Get-TomlEnvVarEntryName -RawToken $tail
            if ($null -ne $ename -and -not $knownNames.Contains($ename)) { $knownNames.Add($ename) }
        }
    }

    foreach ($v in $ValuesToAdd) {
        if (-not $knownNames.Contains($v)) {
            $rawItems.Add((Format-TomlBasicString -Value $v))
            $knownNames.Add($v)
        }
    }

    $newLine = "$KeyName = [" + ($rawItems -join ', ') + ']'
    if ($startIndex -ge 0) {
        $removeCount = $endIndex - $startIndex + 1
        $lines.RemoveRange($startIndex, $removeCount)
        $lines.Insert($startIndex, $newLine)
    }
    else {
        $lines.Add($newLine)
    }
    return (($lines -join "`n").TrimEnd())
}

function Add-TomlEnvHeaderMapping {
    param(
        [Parameter(Mandatory)][Collections.Generic.List[object]]$Blocks,
        [Parameter(Mandatory)][string]$ParentTableName,
        [Parameter(Mandatory)][string]$HeaderName,
        [Parameter(Mandatory)][string]$EnvVarName
    )
    $subTableName = "$ParentTableName.env_http_headers"
    $subBlock = Find-TomlTableBlock -Blocks $Blocks -TableName $subTableName
    if ($null -ne $subBlock) {
        $subBody = Get-TrimmedTomlBlockBody -Block $subBlock
        $subLines = [Collections.Generic.List[string]]::new()
        if (-not [string]::IsNullOrEmpty($subBody)) {
            $subLines.AddRange([string[]]($subBody.Split([char]10)))
        }
        $exists = $false
        for ($i = 0; $i -lt $subLines.Count; $i++) {
            $kv = Parse-TomlKeyValueLine -Line $subLines[$i]
            if ($null -ne $kv -and [string]::Equals($kv.Key, $HeaderName, [StringComparison]::OrdinalIgnoreCase)) {
                $subLines[$i] = "$(Format-TomlKey -Key $HeaderName) = $(Format-TomlBasicString -Value $EnvVarName)"
                $exists = $true
                break
            }
        }
        if (-not $exists) {
            $subLines.Add("$(Format-TomlKey -Key $HeaderName) = $(Format-TomlBasicString -Value $EnvVarName)")
        }
        Set-TomlBlockLinesFromBody -Block $subBlock -Body ($subLines -join "`n")
        return
    }

    $parentBlock = Find-OrAddTomlTableBlock -Blocks $Blocks -TableName $ParentTableName
    $parentBody = Get-TrimmedTomlBlockBody -Block $parentBlock
    $parentLines = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrEmpty($parentBody)) {
        $parentLines.AddRange([string[]]($parentBody.Split([char]10)))
    }
    $inlineIndex = -1
    $map = [ordered]@{}
    for ($i = 0; $i -lt $parentLines.Count; $i++) {
        $codeLine = Strip-TomlTrailingComment -Text $parentLines[$i]
        if ($codeLine -match '^\s*env_http_headers\s*=\s*\{(.*)\}\s*$') {
            $inlineIndex = $i
            foreach ($entry in @(Split-TomlInlineTableEntries -InnerText $Matches[1])) {
                $kv = Parse-TomlKeyValueLine -Line $entry
                if ($null -ne $kv) {
                    $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                    $map[$kv.Key] = if ($null -ne $unqVal) { $unqVal } else { $kv.RawValue }
                }
            }
            break
        }
    }
    $map[$HeaderName] = $EnvVarName
    $pairs = @()
    foreach ($k in @($map.Keys)) {
        $pairs += "$(Format-TomlKey -Key $k) = $(Format-TomlBasicString -Value ([string]$map[$k]))"
    }
    $newLine = 'env_http_headers = { ' + ($pairs -join ', ') + ' }'
    if ($inlineIndex -ge 0) {
        $parentLines[$inlineIndex] = $newLine
    }
    else {
        $parentLines.Add($newLine)
    }
    Set-TomlBlockLinesFromBody -Block $parentBlock -Body ($parentLines -join "`n")
}

function Set-TomlBearerTokenEnvVar {
    param(
        [Parameter(Mandatory)][Collections.Generic.List[object]]$Blocks,
        [Parameter(Mandatory)][string]$ParentTableName,
        [Parameter(Mandatory)][string]$EnvVarName,
        [Parameter(Mandatory)][string]$FileLabel,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )
    $parentBlock = Find-OrAddTomlTableBlock -Blocks $Blocks -TableName $ParentTableName
    $parentBody = Get-TrimmedTomlBlockBody -Block $parentBlock
    $parentLines = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrEmpty($parentBody)) {
        $parentLines.AddRange([string[]]($parentBody.Split([char]10)))
    }
    for ($i = 0; $i -lt $parentLines.Count; $i++) {
        $kv = Parse-TomlKeyValueLine -Line $parentLines[$i]
        if ($null -ne $kv -and $kv.Key -eq 'bearer_token_env_var') {
            $existingVar = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
            if ($existingVar -eq $EnvVarName) { return $true }
            $warnMsg = "$FileLabel の [$ParentTableName] には既に別の bearer_token_env_var が設定されているため、平文認証情報の自動置換をスキップしました"
            Write-Host "  $warnMsg" -ForegroundColor Yellow
            Add-UniqueNotice -Notices $Notices -Message $warnMsg
            return $false
        }
    }
    $parentLines.Add("bearer_token_env_var = $(Format-TomlBasicString -Value $EnvVarName)")
    Set-TomlBlockLinesFromBody -Block $parentBlock -Body ($parentLines -join "`n")
    return $true
}

function Protect-CodexMcpSecrets {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $configPath = Join-Path $DestinationRoot '.codex\config.toml'
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) { return $false }

    $rawText = [IO.File]::ReadAllText($configPath)
    $secretPattern = Get-PlaintextSecretPattern
    if ($rawText -notmatch $secretPattern) { return $false }

    $blocks = [Collections.Generic.List[object]]::new()
    $blocks.AddRange([object[]](Get-TomlBlockList -Content $rawText))
    $isRealProfile = Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot
    $migratedEnvVars = [Collections.Generic.List[string]]::new()
    $hasRemainingGenericSecret = $false
    $dirty = $false
    $shouldProcessApproved = $false
    $blocksToRemove = [Collections.Generic.List[object]]::new()

    foreach ($blk in @($blocks.ToArray())) {
        if ($blk.Kind -ne 'Table') {
            if (($blk.Kind -eq 'ArrayOfTables' -or $blk.Kind -eq 'Preamble') -and ((Get-TrimmedTomlBlockBody -Block $blk) -match $secretPattern)) {
                $hasRemainingGenericSecret = $true
            }
            continue
        }

        $tableName = [string]$blk.Name

        # 1. [mcp_servers.<name>.env] サブテーブル
        $envSubMatch = [regex]::Match($tableName, '^(mcp_servers\.(?:"(?:\\.|[^"\\])*"|''[^'']*''|[^.\s]+))\.env$')
        if ($envSubMatch.Success) {
            $parentTable = $envSubMatch.Groups[1].Value
            $serverLabel = $parentTable -replace '^mcp_servers\.', ''
            $body = Get-TrimmedTomlBlockBody -Block $blk
            $existingParent = Find-TomlTableBlock -Blocks $blocks -TableName $parentTable
            if ($null -ne $existingParent -and -not (Test-TomlStringArrayKeyUpdatable -Body (Get-TrimmedTomlBlockBody -Block $existingParent) -KeyName 'env_vars')) {
                if ($body -match $secretPattern) {
                    $envVarsMsg = ".codex/config.toml の [$parentTable] にある env_vars 配列を解析できないため、[$tableName] の平文 env 自動移行をスキップしました（構文を修正してください）"
                    Write-Host "  $envVarsMsg" -ForegroundColor Yellow
                    Add-UniqueNotice -Notices $Notices -Message $envVarsMsg
                    $hasRemainingGenericSecret = $true
                }
                continue
            }
            $lines = [Collections.Generic.List[string]]::new()
            if (-not [string]::IsNullOrEmpty($body)) {
                $lines.AddRange([string[]]($body.Split([char]10)))
            }
            $keptLines = [Collections.Generic.List[string]]::new()
            $addedEnvVars = [Collections.Generic.List[string]]::new()
            $nonCommentRemaining = 0

            foreach ($line in $lines) {
                $kv = Parse-TomlKeyValueLine -Line $line
                if ($null -eq $kv) {
                    $keptLines.Add($line)
                    $codeLine = Strip-TomlTrailingComment -Text $line
                    if (-not [string]::IsNullOrWhiteSpace($codeLine)) {
                        $nonCommentRemaining++
                        if ($codeLine -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    }
                    continue
                }
                $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                $resolved = if ($null -ne $unqVal) {
                    Resolve-ManagedPlaintextSecret -Value $unqVal -KeyName $kv.Key -ServerName $serverLabel -IsEnvEntry
                }
                else { $null }
                if ($null -eq $resolved) {
                    if ($null -ne $unqVal -and $unqVal -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    $keptLines.Add($line)
                    $nonCommentRemaining++
                    continue
                }
                if (-not $shouldProcessApproved) {
                    if (-not $PSCmdlet.ShouldProcess($configPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                        return $false
                    }
                    $shouldProcessApproved = $true
                }
                $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.codex/config.toml' -Notices $Notices
                if (-not $saved) {
                    $keptLines.Add($line)
                    $nonCommentRemaining++
                    continue
                }
                $addedEnvVars.Add($resolved.EnvVarName)
                if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                $dirty = $true
            }

            if ($addedEnvVars.Count -gt 0) {
                $parentBlock = Find-OrAddTomlTableBlock -Blocks $blocks -TableName $parentTable
                $updatedParent = Set-TomlStringArrayKeyInBody -Body (Get-TrimmedTomlBlockBody -Block $parentBlock) -KeyName 'env_vars' -ValuesToAdd $addedEnvVars.ToArray()
                Set-TomlBlockLinesFromBody -Block $parentBlock -Body $updatedParent
                if ($nonCommentRemaining -eq 0) {
                    $blocksToRemove.Add($blk)
                }
                else {
                    Set-TomlBlockLinesFromBody -Block $blk -Body ($keptLines -join "`n")
                }
            }
            continue
        }

        # 2. [mcp_servers.<name>.http_headers] サブテーブル
        $hdrSubMatch = [regex]::Match($tableName, '^(mcp_servers\.(?:"(?:\\.|[^"\\])*"|''[^'']*''|[^.\s]+))\.http_headers$')
        if ($hdrSubMatch.Success) {
            $parentTable = $hdrSubMatch.Groups[1].Value
            $serverLabel = $parentTable -replace '^mcp_servers\.', ''
            $body = Get-TrimmedTomlBlockBody -Block $blk
            $lines = [Collections.Generic.List[string]]::new()
            if (-not [string]::IsNullOrEmpty($body)) {
                $lines.AddRange([string[]]($body.Split([char]10)))
            }
            $keptLines = [Collections.Generic.List[string]]::new()
            $nonCommentRemaining = 0
            $changedSub = $false

            foreach ($line in $lines) {
                $kv = Parse-TomlKeyValueLine -Line $line
                if ($null -eq $kv) {
                    $keptLines.Add($line)
                    $codeLine = Strip-TomlTrailingComment -Text $line
                    if (-not [string]::IsNullOrWhiteSpace($codeLine)) {
                        $nonCommentRemaining++
                        if ($codeLine -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    }
                    continue
                }
                $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                $resolved = if ($null -ne $unqVal) {
                    Resolve-ManagedPlaintextSecret -Value $unqVal -KeyName $kv.Key -ServerName $serverLabel
                }
                else { $null }
                if ($null -eq $resolved) {
                    if ($null -ne $unqVal -and $unqVal -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    $keptLines.Add($line)
                    $nonCommentRemaining++
                    continue
                }
                if (-not $shouldProcessApproved) {
                    if (-not $PSCmdlet.ShouldProcess($configPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                        return $false
                    }
                    $shouldProcessApproved = $true
                }
                $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.codex/config.toml' -Notices $Notices
                if (-not $saved) {
                    $keptLines.Add($line)
                    $nonCommentRemaining++
                    continue
                }
                if ([string]::Equals($kv.Key, 'Authorization', [StringComparison]::OrdinalIgnoreCase)) {
                    $ok = Set-TomlBearerTokenEnvVar -Blocks $blocks -ParentTableName $parentTable -EnvVarName $resolved.EnvVarName -FileLabel '.codex/config.toml' -Notices $Notices
                    if (-not $ok) {
                        $keptLines.Add($line)
                        $nonCommentRemaining++
                        continue
                    }
                }
                else {
                    Add-TomlEnvHeaderMapping -Blocks $blocks -ParentTableName $parentTable -HeaderName $kv.Key -EnvVarName $resolved.EnvVarName
                }
                if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                $changedSub = $true
                $dirty = $true
            }

            if ($changedSub) {
                if ($nonCommentRemaining -eq 0) {
                    $blocksToRemove.Add($blk)
                }
                else {
                    Set-TomlBlockLinesFromBody -Block $blk -Body ($keptLines -join "`n")
                }
            }
            continue
        }

        # 3. 親 [mcp_servers.<name>] 内のインライン http_headers / env および平文 bearer_token
        if ($tableName -match '^mcp_servers\.(?:"(?:\\.|[^"\\])*"|''[^'']*''|[^.\s]+)$') {
            $serverLabel = $tableName -replace '^mcp_servers\.', ''
            $body = Get-TrimmedTomlBlockBody -Block $blk
            $lines = [Collections.Generic.List[string]]::new()
            if (-not [string]::IsNullOrEmpty($body)) {
                $lines.AddRange([string[]]($body.Split([char]10)))
            }
            $newLines = [Collections.Generic.List[string]]::new()
            $pendingEnvVars = [Collections.Generic.List[string]]::new()
            $pendingBearerEnvVar = $null
            $pendingEnvHeaders = [ordered]@{}
            $changedParent = $false
            $canUpdateEnvVars = Test-TomlStringArrayKeyUpdatable -Body $body -KeyName 'env_vars'

            foreach ($line in $lines) {
                $codeLine = Strip-TomlTrailingComment -Text $line
                if ($codeLine -match '^\s*http_headers\s*=\s*\{(.*)\}\s*$') {
                    $entries = @(Split-TomlInlineTableEntries -InnerText $Matches[1])
                    $keptEntries = [Collections.Generic.List[string]]::new()
                    $changedInline = $false
                    foreach ($entry in $entries) {
                        $kv = Parse-TomlKeyValueLine -Line $entry
                        if ($null -eq $kv) {
                            $keptEntries.Add($entry)
                            continue
                        }
                        $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                        $resolved = if ($null -ne $unqVal) {
                            Resolve-ManagedPlaintextSecret -Value $unqVal -KeyName $kv.Key -ServerName $serverLabel
                        }
                        else { $null }
                        if ($null -eq $resolved) {
                            if ($null -ne $unqVal -and $unqVal -match $secretPattern) { $hasRemainingGenericSecret = $true }
                            $keptEntries.Add($entry)
                            continue
                        }
                        if (-not $shouldProcessApproved) {
                            if (-not $PSCmdlet.ShouldProcess($configPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                                return $false
                            }
                            $shouldProcessApproved = $true
                        }
                        $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.codex/config.toml' -Notices $Notices
                        if (-not $saved) {
                            $keptEntries.Add($entry)
                            continue
                        }
                        if ([string]::Equals($kv.Key, 'Authorization', [StringComparison]::OrdinalIgnoreCase)) {
                            $ok = Set-TomlBearerTokenEnvVar -Blocks $blocks -ParentTableName $tableName -EnvVarName $resolved.EnvVarName -FileLabel '.codex/config.toml' -Notices $Notices
                            if (-not $ok) {
                                $keptEntries.Add($entry)
                                continue
                            }
                            $pendingBearerEnvVar = $resolved.EnvVarName
                        }
                        else {
                            $pendingEnvHeaders[$kv.Key] = $resolved.EnvVarName
                        }
                        if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                        $changedInline = $true
                        $changedParent = $true
                        $dirty = $true
                    }
                    if ($changedInline) {
                        if ($keptEntries.Count -gt 0) {
                            $newLines.Add('http_headers = { ' + ($keptEntries -join ', ') + ' }')
                        }
                    }
                    else {
                        $newLines.Add($line)
                    }
                }
                elseif ($codeLine -match '^\s*env\s*=\s*\{(.*)\}\s*$') {
                    if (-not $canUpdateEnvVars) {
                        if ($codeLine -match $secretPattern) {
                            $envVarsMsg = ".codex/config.toml の [$tableName] にある env_vars 配列を解析できないため、インライン env の自動移行をスキップしました（構文を修正してください）"
                            Write-Host "  $envVarsMsg" -ForegroundColor Yellow
                            Add-UniqueNotice -Notices $Notices -Message $envVarsMsg
                            $hasRemainingGenericSecret = $true
                        }
                        $newLines.Add($line)
                        continue
                    }
                    $entries = @(Split-TomlInlineTableEntries -InnerText $Matches[1])
                    $keptEntries = [Collections.Generic.List[string]]::new()
                    $changedInlineEnv = $false
                    foreach ($entry in $entries) {
                        $kv = Parse-TomlKeyValueLine -Line $entry
                        if ($null -eq $kv) {
                            $keptEntries.Add($entry)
                            continue
                        }
                        $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                        $resolved = if ($null -ne $unqVal) {
                            Resolve-ManagedPlaintextSecret -Value $unqVal -KeyName $kv.Key -ServerName $serverLabel -IsEnvEntry
                        }
                        else { $null }
                        if ($null -eq $resolved) {
                            if ($null -ne $unqVal -and $unqVal -match $secretPattern) { $hasRemainingGenericSecret = $true }
                            $keptEntries.Add($entry)
                            continue
                        }
                        if (-not $shouldProcessApproved) {
                            if (-not $PSCmdlet.ShouldProcess($configPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                                return $false
                            }
                            $shouldProcessApproved = $true
                        }
                        $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.codex/config.toml' -Notices $Notices
                        if (-not $saved) {
                            $keptEntries.Add($entry)
                            continue
                        }
                        if (-not $pendingEnvVars.Contains($resolved.EnvVarName)) { $pendingEnvVars.Add($resolved.EnvVarName) }
                        if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                        $changedInlineEnv = $true
                        $changedParent = $true
                        $dirty = $true
                    }
                    if ($changedInlineEnv) {
                        if ($keptEntries.Count -gt 0) {
                            $newLines.Add('env = { ' + ($keptEntries -join ', ') + ' }')
                        }
                    }
                    else {
                        $newLines.Add($line)
                    }
                }
                else {
                    $kv = Parse-TomlKeyValueLine -Line $line
                    $handledBearer = $false
                    if ($null -ne $kv -and [string]::Equals($kv.Key, 'bearer_token', [StringComparison]::OrdinalIgnoreCase)) {
                        $unqVal = Unquote-TomlBasicOrLiteralString -RawToken $kv.RawValue
                        $resolved = if ($null -ne $unqVal) {
                            Resolve-ManagedPlaintextSecret -Value $unqVal -KeyName $kv.Key -ServerName $serverLabel
                        }
                        else { $null }
                        if ($null -ne $resolved) {
                            if (-not $shouldProcessApproved) {
                                if (-not $PSCmdlet.ShouldProcess($configPath, 'Migrate plaintext MCP secrets to user environment variables')) {
                                    return $false
                                }
                                $shouldProcessApproved = $true
                            }
                            $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.codex/config.toml' -Notices $Notices
                            if ($saved) {
                                $ok = Set-TomlBearerTokenEnvVar -Blocks $blocks -ParentTableName $tableName -EnvVarName $resolved.EnvVarName -FileLabel '.codex/config.toml' -Notices $Notices
                                if ($ok) {
                                    $pendingBearerEnvVar = $resolved.EnvVarName
                                    if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                                    $handledBearer = $true
                                    $changedParent = $true
                                    $dirty = $true
                                }
                            }
                        }
                    }
                    if (-not $handledBearer) {
                        if ($codeLine -match $secretPattern) { $hasRemainingGenericSecret = $true }
                        $newLines.Add($line)
                    }
                }
            }

            if ($changedParent) {
                Set-TomlBlockLinesFromBody -Block $blk -Body ($newLines -join "`n")
                if ($null -ne $pendingBearerEnvVar) {
                    [void](Set-TomlBearerTokenEnvVar -Blocks $blocks -ParentTableName $tableName -EnvVarName $pendingBearerEnvVar -FileLabel '.codex/config.toml' -Notices $Notices)
                }
                foreach ($hdrKey in @($pendingEnvHeaders.Keys)) {
                    Add-TomlEnvHeaderMapping -Blocks $blocks -ParentTableName $tableName -HeaderName $hdrKey -EnvVarName ([string]$pendingEnvHeaders[$hdrKey])
                }
                if ($pendingEnvVars.Count -gt 0) {
                    $updatedParent = Set-TomlStringArrayKeyInBody -Body (Get-TrimmedTomlBlockBody -Block $blk) -KeyName 'env_vars' -ValuesToAdd $pendingEnvVars.ToArray()
                    Set-TomlBlockLinesFromBody -Block $blk -Body $updatedParent
                }
            }
        }
        elseif ((Get-TrimmedTomlBlockBody -Block $blk) -match $secretPattern) {
            $hasRemainingGenericSecret = $true
        }
    }

    foreach ($rem in $blocksToRemove) {
        [void]$blocks.Remove($rem)
    }

    if ($dirty) {
        Save-SkillTransactionPath -Transaction $Transaction -Path $configPath
        [IO.File]::WriteAllText($configPath, (ConvertTo-TomlFromBlockList -Blocks $blocks), [Text.UTF8Encoding]::new($false))
        $envList = $migratedEnvVars -join ', '
        $msg = "平文の MCP シークレット（.codex/config.toml）を環境変数 $envList へ退避しました（平文バックアップは作成していません。提供元でのキー再発行・ローテーション、または OAuth 連携への切替を推奨）"
        Write-Host "  $msg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $msg
    }

    if ($hasRemainingGenericSecret) {
        $warnMsg = '.codex/config.toml に自動退避対象外の平文シークレットを検出しました（永続バックアップは抑止しました。手動で環境変数へ移行してください）'
        Write-Host "  $warnMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $warnMsg
    }

    return $dirty
}

function Protect-AntigravityMcpSecrets {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $mcpPath = Join-Path $DestinationRoot '.gemini\config\mcp_config.json'
    if (-not (Test-Path -LiteralPath $mcpPath -PathType Leaf)) { return $false }

    $rawText = [IO.File]::ReadAllText($mcpPath)
    $secretPattern = Get-PlaintextSecretPattern
    if ($rawText -notmatch $secretPattern) { return $false }

    try {
        $doc = ConvertFrom-JsonHashtable -Json $rawText
    }
    catch {
        $parseMsg = '.gemini/config/mcp_config.json の JSON を解析できなかったため自動退避をスキップしました（永続バックアップは抑止しました。構文を修正し手動で環境変数へ移行してください）'
        Write-Host "  $parseMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $parseMsg
        return $false
    }
    if (-not ($doc -is [hashtable]) -or -not $doc.ContainsKey('mcpServers') -or -not ($doc['mcpServers'] -is [hashtable])) {
        $genericMsg = '.gemini/config/mcp_config.json に平文シークレットを検出しました（永続バックアップは抑止しました。環境変数や OAuth 連携への移行を推奨）'
        Write-Host "  $genericMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $genericMsg
        return $false
    }

    $isRealProfile = Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot
    $migratedEnvVars = [Collections.Generic.List[string]]::new()
    $hasHttpSecret = $false
    $hasRemainingGenericSecret = Test-McpDocHasSecretOutsideManagedFields -Doc $doc -SecretPattern $secretPattern
    $dirty = $false
    $shouldProcessApproved = $false

    foreach ($serverName in @($doc['mcpServers'].Keys)) {
        $server = $doc['mcpServers'][$serverName]
        if (-not ($server -is [hashtable])) { continue }

        # Antigravity の HTTP headers は ${env:...} 展開に非対応のため自動置換せず、永続バックアップ抑止と警告のみ行う。
        if ($server.ContainsKey('headers') -and ($server['headers'] -is [hashtable])) {
            foreach ($headerName in @($server['headers'].Keys)) {
                $val = [string]$server['headers'][$headerName]
                if ($val -match $secretPattern) {
                    $hasHttpSecret = $true
                }
            }
        }

        # stdio env ブロックは OS ユーザー環境変数を継承するため、退避後に平文キー自体を削除する（空文字にしない）。
        if ($server.ContainsKey('env') -and ($server['env'] -is [hashtable])) {
            $serverEnvChanged = $false
            foreach ($envKey in @($server['env'].Keys)) {
                $val = [string]$server['env'][$envKey]
                $resolved = Resolve-ManagedPlaintextSecret -Value $val -KeyName ([string]$envKey) -ServerName ([string]$serverName) -IsEnvEntry
                if ($null -eq $resolved) {
                    if ($val -match $secretPattern) { $hasRemainingGenericSecret = $true }
                    continue
                }
                if (-not $shouldProcessApproved) {
                    if (-not $PSCmdlet.ShouldProcess($mcpPath, 'Migrate plaintext stdio MCP secrets to user environment variables')) {
                        return $false
                    }
                    $shouldProcessApproved = $true
                }
                $saved = Save-SecretToUserEnvironment -EnvVarName $resolved.EnvVarName -TokenValue $resolved.Token -IsRealProfile $isRealProfile -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -FileLabel '.gemini/config/mcp_config.json' -Notices $Notices
                if (-not $saved) { continue }
                $server['env'].Remove($envKey)
                if (-not $migratedEnvVars.Contains($resolved.EnvVarName)) { $migratedEnvVars.Add($resolved.EnvVarName) }
                $serverEnvChanged = $true
                $dirty = $true
            }
            if ($serverEnvChanged -and $server['env'].Count -eq 0) {
                $server.Remove('env')
            }
        }
    }

    if ($dirty) {
        Save-SkillTransactionPath -Transaction $Transaction -Path $mcpPath
        [IO.File]::WriteAllText($mcpPath, ((ConvertTo-PrettyJson -InputObject $doc) + [Environment]::NewLine), [Text.UTF8Encoding]::new($false))
        $envList = $migratedEnvVars -join ', '
        $msg = "平文の MCP シークレット（.gemini/config/mcp_config.json）を環境変数 $envList へ退避し、env 内の平文キーを削除しました（平文バックアップは作成していません。提供元でのキー再発行・ローテーションを推奨）"
        Write-Host "  $msg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $msg
    }

    if ($hasHttpSecret) {
        $httpMsg = '.gemini/config/mcp_config.json の HTTP headers に平文シークレットを検出しました（Antigravity は mcp_config.json の環境変数展開に非対応のため自動置換せず保持し、永続バックアップのみ抑止しました。公式 OAuth 連携または stdio＋OS 環境変数方式への移行を推奨）'
        Write-Host "  $httpMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $httpMsg
    }

    if ($hasRemainingGenericSecret) {
        $warnMsg = '.gemini/config/mcp_config.json に自動退避対象外の平文シークレットを検出しました（永続バックアップは抑止しました。手動で環境変数へ移行してください）'
        Write-Host "  $warnMsg" -ForegroundColor Yellow
        Add-UniqueNotice -Notices $Notices -Message $warnMsg
    }

    return $dirty
}

function Protect-McpPlaintextSecrets {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [string[]]$Targets = @('Cursor', 'Codex', 'Antigravity'),
        [switch]$NoBackup,
        [switch]$SkipEnvironmentWrite,
        [AllowNull()][hashtable]$ExistingEnvLookup = $null,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $changedAny = $false
    foreach ($t in @($Targets)) {
        switch ($t) {
            'Cursor' {
                if (Protect-CursorMcpSecrets -DestinationRoot $DestinationRoot -Transaction $Transaction -BackupRoot $BackupRoot -BackupContext $BackupContext -NoBackup:$NoBackup -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -Notices $Notices -WhatIf:$WhatIfPreference) {
                    $changedAny = $true
                }
            }
            'Codex' {
                if (Protect-CodexMcpSecrets -DestinationRoot $DestinationRoot -Transaction $Transaction -BackupRoot $BackupRoot -BackupContext $BackupContext -NoBackup:$NoBackup -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -Notices $Notices -WhatIf:$WhatIfPreference) {
                    $changedAny = $true
                }
            }
            'Antigravity' {
                if (Protect-AntigravityMcpSecrets -DestinationRoot $DestinationRoot -Transaction $Transaction -BackupRoot $BackupRoot -BackupContext $BackupContext -NoBackup:$NoBackup -SkipEnvironmentWrite:$SkipEnvironmentWrite -ExistingEnvLookup $ExistingEnvLookup -Notices $Notices -WhatIf:$WhatIfPreference) {
                    $changedAny = $true
                }
            }
        }
    }
    return $changedAny
}
