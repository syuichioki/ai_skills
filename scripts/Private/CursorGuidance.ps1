Set-StrictMode -Version Latest

$script:CursorGuidanceStartMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->'
$script:CursorGuidanceEndMarker = '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->'
$script:CursorGuidanceHeadingPattern = '(?m)^\s{0,3}#{1,6}\s+Codex委譲モード\s*$'

function Get-CursorGuidanceMergeResult {
    param(
        [Parameter(Mandatory)][string]$SourceContent,
        [AllowEmptyString()][string]$ExistingContent = '',
        [bool]$DestinationExists
    )

    $sourceStartCount = [regex]::Matches($SourceContent, [regex]::Escape($script:CursorGuidanceStartMarker)).Count
    $sourceEndCount = [regex]::Matches($SourceContent, [regex]::Escape($script:CursorGuidanceEndMarker)).Count
    if ($sourceStartCount -ne 1 -or $sourceEndCount -ne 1) {
        throw 'Source Cursor guidance must contain exactly one start marker and one end marker.'
    }

    $sourceBlock = $SourceContent.Trim()
    if (-not $DestinationExists) {
        return [pscustomobject]@{ Action = 'Create'; Content = $sourceBlock }
    }

    $startCount = [regex]::Matches($ExistingContent, [regex]::Escape($script:CursorGuidanceStartMarker)).Count
    $endCount = [regex]::Matches($ExistingContent, [regex]::Escape($script:CursorGuidanceEndMarker)).Count
    if ($startCount -ne $endCount -or $startCount -gt 1) {
        throw 'Global AGENTS.md has malformed Codex delegation markers.'
    }
    if ($startCount -eq 1) {
        $pattern = '(?s)' + [regex]::Escape($script:CursorGuidanceStartMarker) + '.*?' + [regex]::Escape($script:CursorGuidanceEndMarker)
        return [pscustomobject]@{
            Action = 'Replace'
            Content = [regex]::Replace($ExistingContent, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $sourceBlock }, 1)
        }
    }
    if ([regex]::IsMatch($ExistingContent, $script:CursorGuidanceHeadingPattern)) {
        return [pscustomobject]@{ Action = 'Skip'; Content = $null }
    }

    $prefix = if ([string]::IsNullOrWhiteSpace($ExistingContent)) { '' } else { $ExistingContent.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine }
    return [pscustomobject]@{ Action = 'Append'; Content = $prefix + $sourceBlock + [Environment]::NewLine }
}
