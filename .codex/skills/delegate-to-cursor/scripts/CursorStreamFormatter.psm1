Set-StrictMode -Version Latest

<##
.SYNOPSIS
Cursor CLI の JSONL 出力を人間向けの進捗表示へ変換します。

.DESCRIPTION
Cursor の内部思考は表示せず、実際に発生した初期化、ツール呼出し、
最終メッセージ、実行結果だけを整形します。未知のツールは汎用表示へ
フォールバックするため、CLI 側のイベント追加でも生ログを失いません。
##>

function Test-CursorObjectProperty {
    param(
        [Parameter(Mandatory)][object]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    return $null -ne $Object.PSObject.Properties[$Name]
}

function New-CursorStreamState {
    <#
    .SYNOPSIS
    1 回の Cursor 実行に対応するストリーム集約状態を作成します。
    #>
    [CmdletBinding()]
    param()

    return [pscustomobject]@{
        FinalMessage = $null
        FinalResult = $null
        ParseFailures = 0
    }
}

function Get-CursorContentText {
    <#
    .SYNOPSIS
    Cursor の assistant イベントからテキストコンテンツを抽出します。
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Content)

    $texts = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Content)) {
        if ($null -ne $item -and (Test-CursorObjectProperty -Object $item -Name 'text') -and $null -ne $item.text) {
            $texts.Add([string]$item.text)
        }
    }

    return ($texts -join '')
}

function Get-CursorToolDisplay {
    <#
    .SYNOPSIS
    Cursor のツール呼出しイベントを事実ベースの表示文へ変換します。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Event,
        [switch]$VerboseEvents
    )

    $toolCall = $Event.tool_call
    if ($null -eq $toolCall) {
        return @()
    }

    $toolProperty = @($toolCall.PSObject.Properties | Where-Object { $_.Name -match 'ToolCall$' } | Select-Object -First 1)
    if ($toolProperty.Count -eq 0) {
        return @('[Cursor][TOOL] ツール呼出し')
    }

    $toolName = $toolProperty[0].Name
    $toolPayload = $toolProperty[0].Value
    $arguments = if ($null -ne $toolPayload -and (Test-CursorObjectProperty -Object $toolPayload -Name 'args')) { $toolPayload.args } else { $null }
    $normalizedName = $toolName.ToLowerInvariant()
    $kind = 'TOOL'

    if ($normalizedName -match 'plan') {
        $kind = 'PLAN'
    }
    elseif ($normalizedName -match 'glob|grep|search|find') {
        $kind = 'SEARCH'
    }
    elseif ($normalizedName -match 'read|view|open|list') {
        $kind = 'READ'
    }
    elseif ($normalizedName -match 'edit|patch|replace') {
        $kind = 'EDIT'
    }
    elseif ($normalizedName -match 'write|create') {
        $kind = 'WRITE'
    }
    elseif ($normalizedName -match 'shell|terminal|command|exec|run') {
        $command = if ($null -ne $arguments -and (Test-CursorObjectProperty -Object $arguments -Name 'command')) { [string]$arguments.command } else { '' }
        $kind = if ($command -match '(?i)\bdotnet\s+(test|build)\b|\b(npm|pnpm|yarn|mvn|gradle|pytest)\s+(test|run|build)\b') { 'TEST' } else { 'EXEC' }
    }

    if ($Event.subtype -eq 'completed' -and -not $VerboseEvents) {
        return @()
    }

    $detail = ''
    if ($null -ne $arguments) {
        $argumentPropertyNames = @($arguments.PSObject.Properties | ForEach-Object { $_.Name })
        foreach ($propertyName in @('globPattern', 'pattern', 'path', 'filePath', 'targetDirectory', 'command')) {
            if ($argumentPropertyNames -contains $propertyName -and -not [string]::IsNullOrWhiteSpace([string]$arguments.$propertyName)) {
                $detail = [string]$arguments.$propertyName
                break
            }
        }
    }

    $suffix = if ($Event.subtype -eq 'completed') { ' 完了' } else { '' }
    $message = "[Cursor][$kind] $toolName$suffix"
    if (-not [string]::IsNullOrWhiteSpace($detail)) {
        $message += ": $detail"
    }

    return @($message)
}

function ConvertFrom-CursorStreamLine {
    <#
    .SYNOPSIS
    JSONL の 1 行を表示文へ変換し、実行状態を更新します。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Line,
        [Parameter(Mandatory)][psobject]$State,
        [switch]$VerboseEvents
    )

    try {
        $event = $Line | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $State.ParseFailures++
        return @('[Cursor][WARNING] JSON イベントを解析できませんでした。生ログを確認してください。')
    }

    switch ($event.type) {
        'system' {
            if ($event.subtype -eq 'init') {
                $model = if (Test-CursorObjectProperty -Object $event -Name 'model') { [string]$event.model } else { '不明なモデル' }
                return @("[Cursor][START] 実装委譲を開始しました: $model")
            }
            return @()
        }
        'thinking' {
            # 内部思考は生ログにだけ残し、利用者向け出力には表示しません。
            return @()
        }
        'tool_call' {
            return @(Get-CursorToolDisplay -Event $event -VerboseEvents:$VerboseEvents)
        }
        'assistant' {
            if ((Test-CursorObjectProperty -Object $event -Name 'message') -and $null -ne $event.message -and (Test-CursorObjectProperty -Object $event.message -Name 'content')) {
                $text = Get-CursorContentText -Content $event.message.content
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    # stream-json の最終 assistant イベントは完成文を含むため、最後の値だけ保持します。
                    $State.FinalMessage = $text
                }
            }
            return @()
        }
        'result' {
            $State.FinalResult = if (Test-CursorObjectProperty -Object $event -Name 'result') { [string]$event.result } else { $null }
            $resultKind = if ($event.subtype -eq 'success') { 'DONE' } else { 'FAIL' }
            $detail = if ([string]::IsNullOrWhiteSpace($State.FinalResult)) { 'Cursor の実行が終了しました。' } else { $State.FinalResult }
            return @("[Cursor][$resultKind] $detail")
        }
        default {
            if ($VerboseEvents) {
                $subtype = if (Test-CursorObjectProperty -Object $event -Name 'subtype') { "/$($event.subtype)" } else { '' }
                return @("[Cursor][EVENT] $($event.type)$subtype")
            }
            return @()
        }
    }
}

function Format-CursorStderrLine {
    <#
    .SYNOPSIS
    Cursor の標準エラー出力を利用者向けの警告行へ整形します。
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Line)

    return "[Cursor][STDERR] $Line"
}

Export-ModuleMember -Function New-CursorStreamState, ConvertFrom-CursorStreamLine, Format-CursorStderrLine
