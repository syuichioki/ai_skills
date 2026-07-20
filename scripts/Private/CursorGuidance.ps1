Set-StrictMode -Version Latest

$script:CursorGuidanceStartMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->'
$script:CursorGuidanceEndMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->'
$script:CursorGuidanceHeadingPattern = '(?m)^\s{0,3}#{1,6}\s+Codex委譲モード\s*$'
$script:CodexCursorDelegationStartMarker = '<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->'
$script:CodexCursorDelegationEndMarker = '<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->'
$script:WpfCodexGuidanceStartMarker = '<!-- AI_SKILLS_WPF_CODEX_RULES_START -->'
$script:WpfCodexGuidanceEndMarker = '<!-- AI_SKILLS_WPF_CODEX_RULES_END -->'
$script:WpfCursorGuidanceStartMarker = '<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->'
$script:WpfCursorGuidanceEndMarker = '<!-- AI_SKILLS_WPF_CURSOR_RULES_END -->'
function New-MarkdownLegacySectionPattern {
    param([Parameter(Mandatory)][string]$HeadingTitlePattern)

    $branches = foreach ($level in 1..6) {
        $headingHashes = '#' * $level
        $boundaryParts = foreach ($boundaryLevel in 1..$level) {
            ('#' * $boundaryLevel) + '(?!\#)'
        }
        $boundary = $boundaryParts -join '|'
        "^[ \t]{0,3}$headingHashes\s+$HeadingTitlePattern\s*`$.*?(?=^[ \t]{0,3}(?:$boundary)\s+|\z)"
    }

    return '(?ims)(?:' + ($branches -join '|') + ')'
}

$script:CodexCursorDelegationLegacySectionPattern = New-MarkdownLegacySectionPattern -HeadingTitlePattern '(?:Cursor implementation delegation|Cursor への実装委譲)'

function Get-ManagedGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists,
        [Parameter(Mandatory)][string]$StartMarker,
        [Parameter(Mandatory)][string]$EndMarker,
        [string]$LegacySectionPattern,
        [ValidateSet('Replace', 'Skip', 'None')][string]$LegacySectionAction = 'None'
    )

    $sourceStartCount = [regex]::Matches($SourceContent, [regex]::Escape($StartMarker)).Count
    $sourceEndCount = [regex]::Matches($SourceContent, [regex]::Escape($EndMarker)).Count
    if ($sourceStartCount -ne 1 -or $sourceEndCount -ne 1) {
        throw 'Source guidance must contain exactly one start marker and one end marker.'
    }

    $sourcePattern = '(?s)' + [regex]::Escape($StartMarker) + '.*?' + [regex]::Escape($EndMarker)
    $sourceMatch = [regex]::Match($SourceContent, $sourcePattern)
    if (-not $sourceMatch.Success) {
        throw 'Source guidance markers could not be located.'
    }
    $sourceBlock = $sourceMatch.Value.Trim()
    if (-not $DestinationExists) {
        return [pscustomobject]@{ Action = 'Create'; Content = $sourceBlock }
    }

    $startCount = [regex]::Matches($ExistingContent, [regex]::Escape($StartMarker)).Count
    $endCount = [regex]::Matches($ExistingContent, [regex]::Escape($EndMarker)).Count
    if ($startCount -ne $endCount -or $startCount -gt 1) {
        throw 'Global AGENTS.md has malformed managed guidance markers.'
    }
    if ($startCount -eq 1) {
        $pattern = '(?s)' + [regex]::Escape($StartMarker) + '.*?' + [regex]::Escape($EndMarker)
        return [pscustomobject]@{
            Action = 'Replace'
            Content = [regex]::Replace($ExistingContent, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $sourceBlock }, 1)
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($LegacySectionPattern) -and [regex]::IsMatch($ExistingContent, $LegacySectionPattern)) {
        if ($LegacySectionAction -eq 'Skip') {
            return [pscustomobject]@{ Action = 'Skip'; Content = $null }
        }
        if ($LegacySectionAction -eq 'Replace') {
            return [pscustomobject]@{
                Action = 'Migrate'
                Content = [regex]::Replace($ExistingContent, $LegacySectionPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $sourceBlock }, 1)
            }
        }
    }

    $prefix = if ([string]::IsNullOrWhiteSpace($ExistingContent)) { '' } else { $ExistingContent.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine }
    return [pscustomobject]@{ Action = 'Append'; Content = $prefix + $sourceBlock + [Environment]::NewLine }
}

function Get-CursorGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists
    )

    return Get-ManagedGuidanceMergeResult -SourceContent $SourceContent -ExistingContent $ExistingContent -DestinationExists $DestinationExists `
        -StartMarker $script:CursorGuidanceStartMarker -EndMarker $script:CursorGuidanceEndMarker `
        -LegacySectionPattern $script:CursorGuidanceHeadingPattern -LegacySectionAction Skip
}

function Get-CodexCursorDelegationGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists
    )

    return Get-ManagedGuidanceMergeResult -SourceContent $SourceContent -ExistingContent $ExistingContent -DestinationExists $DestinationExists `
        -StartMarker $script:CodexCursorDelegationStartMarker -EndMarker $script:CodexCursorDelegationEndMarker `
        -LegacySectionPattern $script:CodexCursorDelegationLegacySectionPattern -LegacySectionAction Replace
}

function Get-WpfCodexGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists
    )

    return Get-ManagedGuidanceMergeResult -SourceContent $SourceContent -ExistingContent $ExistingContent -DestinationExists $DestinationExists `
        -StartMarker $script:WpfCodexGuidanceStartMarker -EndMarker $script:WpfCodexGuidanceEndMarker
}

function Get-WpfCursorGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists
    )

    return Get-ManagedGuidanceMergeResult -SourceContent $SourceContent -ExistingContent $ExistingContent -DestinationExists $DestinationExists `
        -StartMarker $script:WpfCursorGuidanceStartMarker -EndMarker $script:WpfCursorGuidanceEndMarker
}
