$modulePath = Join-Path $PSScriptRoot '..\scripts\CursorStreamFormatter.psm1'
Import-Module $modulePath -Force

Describe 'CursorStreamFormatter' {
    $fixturePath = Join-Path $PSScriptRoot 'fixtures\stream-events.jsonl'

    It '確認済み JSONL を進捗表示へ変換し、最終結果を保持する' {
        $state = New-CursorStreamState
        $messages = New-Object System.Collections.Generic.List[string]

        foreach ($line in Get-Content -LiteralPath $fixturePath) {
            foreach ($message in @(ConvertFrom-CursorStreamLine -Line $line -State $state)) {
                $messages.Add($message)
            }
        }

        $allMessages = $messages -join "`n"
        $allMessages | Should Match $([regex]::Escape('[Cursor][START] 実装委譲を開始しました: Composer 2.5'))
        $allMessages | Should Match $([regex]::Escape('[Cursor][SEARCH] globToolCall: *.sln'))
        $allMessages | Should Match $([regex]::Escape('[Cursor][TOOL] mysteryToolCall'))
        $allMessages | Should Match $([regex]::Escape('[Cursor][DONE] 実装が完了しました。'))
        $state.FinalMessage | Should Be '実装が完了しました。'
        $state.FinalResult | Should Be '実装が完了しました。'
    }

    It '完了済みツールイベントは Verbose 指定時だけ表示する' {
        $state = New-CursorStreamState
        $line = (Get-Content -LiteralPath $fixturePath)[3]

        @(ConvertFrom-CursorStreamLine -Line $line -State $state).Count | Should Be 0
        @(ConvertFrom-CursorStreamLine -Line $line -State $state -VerboseEvents).Count | Should Be 1
    }

    It '壊れた JSON を警告に変換して生ログ調査を促す' {
        $state = New-CursorStreamState
        $messages = @(ConvertFrom-CursorStreamLine -Line '{invalid' -State $state)

        $messages[0] | Should Match '\[Cursor\]\[WARNING\]'
        $state.ParseFailures | Should Be 1
    }

    It '標準エラーを追記型の警告行に整形する' {
        $stderrPath = Join-Path $PSScriptRoot 'fixtures\cursor-stderr.log'
        (Format-CursorStderrLine -Line (Get-Content -LiteralPath $stderrPath -Raw).Trim()) | Should Be '[Cursor][STDERR] simulated stderr message'
    }

    It '失敗 result を FAIL 表示にする' {
        $state = New-CursorStreamState
        $messages = @(ConvertFrom-CursorStreamLine -Line '{"type":"result","subtype":"error","result":"テスト失敗"}' -State $state)

        $messages[0] | Should Be '[Cursor][FAIL] テスト失敗'
    }
}
