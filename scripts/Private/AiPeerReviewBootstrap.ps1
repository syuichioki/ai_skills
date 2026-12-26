function Install-AiPeerReviewCli {
    param([Parameter(Mandatory)][string]$Reviewer)

    $cli = Get-AiPeerReviewCli -Reviewer $Reviewer
    $installer = Join-Path ([IO.Path]::GetTempPath()) ("ai-peer-review-install-$([guid]::NewGuid().ToString('N')).ps1")
    $codexNonInteractive = $env:CODEX_NON_INTERACTIVE
    try {
        Write-Host "[外部AIレビュー] $Reviewer CLI を公式インストーラーで導入します。"
        Invoke-WebRequest -Uri $cli.Installer -UseBasicParsing -OutFile $installer -TimeoutSec 60 -ErrorAction Stop
        $tokens = $null
        $parseErrors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($installer, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors -or (Get-Item -LiteralPath $installer).Length -eq 0) {
            throw "$Reviewer のインストーラーを有効な PowerShell スクリプトとして取得できませんでした。"
        }
        if ($Reviewer -eq 'Codex') { $env:CODEX_NON_INTERACTIVE = '1' }
        $powershell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
        $installerArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $installer + '"'))
        $process = Start-Process -FilePath $powershell -ArgumentList $installerArgs -NoNewWindow -Wait -PassThru -ErrorAction Stop
        if ($process.ExitCode -ne 0) { throw "$Reviewer CLI のインストールに失敗しました。終了コード $($process.ExitCode)" }
    }
    finally {
        if ($Reviewer -eq 'Codex') { $env:CODEX_NON_INTERACTIVE = $codexNonInteractive }
        [IO.File]::Delete($installer)
    }
}

function Initialize-AiPeerReviewCli {
    param([Parameter(Mandatory)][string]$Reviewer)

    $executable = Find-AiPeerReviewCli -Reviewer $Reviewer
    if ($executable) {
        Write-Host "[外部AIレビュー] $Reviewer CLI を検出しました。"
        return $executable
    }
    Install-AiPeerReviewCli -Reviewer $Reviewer
    $executable = Find-AiPeerReviewCli -Reviewer $Reviewer
    if (-not $executable) {
        $originalPath = $env:Path
        Update-SessionPathFromRegistry
        $env:Path = ((($env:Path -split ';') + ($originalPath -split ';')) | Where-Object { $_ } | Select-Object -Unique) -join ';'
        $executable = Find-AiPeerReviewCli -Reviewer $Reviewer
    }
    if (-not $executable) { throw "$Reviewer のインストーラーは終了しましたが、CLI を検出できませんでした。" }
    Write-Host "[外部AIレビュー] $Reviewer CLI をインストールしました。"
    return $executable
}

function Get-AiPeerReviewCommandLine {
    param([Parameter(Mandatory)][string]$Executable, [Parameter(Mandatory)][string[]]$Arguments)

    if ([IO.Path]::GetExtension($Executable) -eq '.ps1') {
        $Arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Executable + '"')) + $Arguments
        $Executable = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    }
    @{ Executable = $Executable; Arguments = ($Arguments -join ' ') }
}

function Invoke-AiPeerReviewStatus {
    param([Parameter(Mandatory)][string]$Executable, [Parameter(Mandatory)][string[]]$Arguments)

    $command = Get-AiPeerReviewCommandLine -Executable $Executable -Arguments $Arguments
    $start = [Diagnostics.ProcessStartInfo]::new($command.Executable, $command.Arguments)
    $start.WorkingDirectory = [IO.Path]::GetTempPath()
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($start)
    try {
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(15000)) {
            try {
                if ($PSVersionTable.PSVersion.Major -ge 7) { $process.Kill($true) }
                else { $process.Kill() }
            }
            catch [InvalidOperationException] { }
            return
        }
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), 1000)) { return }
        @{ ExitCode = $process.ExitCode; Output = $stdout.Result; Error = $stderr.Result }
    }
    finally { $process.Dispose() }
}

function Get-AiPeerReviewAuthenticationState {
    param([Parameter(Mandatory)][string]$Reviewer, [Parameter(Mandatory)][string]$Executable)

    if (($Reviewer -eq 'Cursor' -and $env:CURSOR_API_KEY) -or ($Reviewer -eq 'Codex' -and $env:CODEX_API_KEY)) {
        return 'Configured'
    }
    $cli = Get-AiPeerReviewCli -Reviewer $Reviewer
    $status = Invoke-AiPeerReviewStatus -Executable $Executable -Arguments $cli.Status
    if (-not $status) { return 'Unknown' }
    if ($Reviewer -eq 'Cursor') {
        try {
            $json = $status.Output | ConvertFrom-Json -ErrorAction Stop
            $property = if ($json) { $json.PSObject.Properties['isAuthenticated'] }
            if ($property -and $property.Value -is [bool]) {
                if ($property.Value) { return 'Authenticated' }
                return 'Required'
            }
        }
        catch { }
    }
    if ("$($status.Output)`n$($status.Error)" -match 'not (?:logged|signed) in|not authenticated|authentication required|login required|sign.in required|please (?:log|sign) in|unauthenticated|no (?:cached |saved )?credentials') {
        return 'Required'
    }
    if ($status.ExitCode -eq 0 -and $Reviewer -ne 'Cursor') { return 'Authenticated' }
    return 'Unknown'
}

function Request-AiPeerReviewAuthentication {
    param(
        [Parameter(Mandatory)][string]$Reviewer,
        [Parameter(Mandatory)][string]$Executable,
        [switch]$NonInteractive
    )

    try { $state = Get-AiPeerReviewAuthenticationState -Reviewer $Reviewer -Executable $Executable }
    catch { $state = 'Unknown' }
    if ($state -eq 'Authenticated') {
        Write-Host "[外部AIレビュー] $Reviewer CLI の認証を確認しました。"
        return
    }
    if ($state -eq 'Configured') {
        Write-Host "[外部AIレビュー] $Reviewer CLI 用の認証情報が設定されています。"
        return
    }

    $cli = Get-AiPeerReviewCli -Reviewer $Reviewer
    $command = Get-AiPeerReviewCommandLine -Executable $Executable -Arguments $cli.Login
    $manual = "& '$($Executable.Replace("'", "''"))' $($cli.Login -join ' ')"
    if ($state -eq 'Unknown') {
        Write-Warning "[外部AIレビュー] $Reviewer CLI の認証状態を確認できませんでした。必要に応じて認証を行ってください。 $manual"
        return
    }
    if ($NonInteractive) {
        Write-Host "[外部AIレビュー] $Reviewer CLI の認証を行ってください。 $manual" -ForegroundColor Yellow
        return
    }
    Write-Host "[外部AIレビュー] 開いた画面で $Reviewer CLI の認証を完了してください。" -ForegroundColor Yellow
    try {
        Start-Process -FilePath $command.Executable -ArgumentList $command.Arguments -WorkingDirectory ([IO.Path]::GetTempPath()) -WindowStyle Normal -ErrorAction Stop
    }
    catch {
        Write-Warning "[外部AIレビュー] 認証画面を開けませんでした。次のコマンドで $Reviewer CLI の認証を行ってください。 $manual"
    }
}
