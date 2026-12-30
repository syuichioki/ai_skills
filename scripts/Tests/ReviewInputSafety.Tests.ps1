Describe 'External AI review input guard' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../tools/AiPeerReview/ReviewInputSafety.ps1')
    }
    It 'blocks sensitive filenames, even with innocuous contents' {
        foreach ($path in @('.env', 'settings/.env.local', 'config\credentials.json', 'key.pfx', 'id_rsa')) {
            { Assert-AiReviewInputSafe -TargetPaths @($path) -Diff 'ordinary text' -Context 'review' } | Should Throw
        }
    }
    It 'blocks credential patterns in added and removed lines and context without echoing the value' {
        $dummy = 'ghp_' + ('X' * 36)
        foreach ($case in @(@{ Diff = "+token=$dummy"; Context = 'review' }, @{ Diff = "-token=$dummy"; Context = 'review' }, @{ Diff = 'ordinary'; Context = $dummy })) {
            $errorText = $null
            try { Assert-AiReviewInputSafe -TargetPaths @('src/app.cs') @case }
            catch { $errorText = $_.Exception.Message }
            $errorText | Should Match '外部AIレビューを中止'
            $errorText | Should Not Match ([regex]::Escape($dummy))
        }
    }
    It 'permits ordinary files and templates without credential patterns' {
        { Assert-AiReviewInputSafe -TargetPaths @('src/app.cs', 'config/.env.example') -Diff '+API_KEY=${API_KEY}' -Context 'review' } | Should Not Throw
    }
}

Describe 'Review entrypoint blocks transmission' {
    It 'refuses a sensitive untracked file before discovering or running the reviewer' {
        $repo = Join-Path $TestDrive 'review-test'
        $profile = Join-Path $TestDrive 'profile'
        New-Item -ItemType Directory -Path $repo, $profile | Out-Null
        & git -C $repo init --quiet
        [IO.File]::WriteAllText((Join-Path $profile 'reviewer.txt'), 'Codex')
        [IO.File]::WriteAllText((Join-Path $repo '.env'), 'ordinary-test-value')
        $runner = Join-Path $PSScriptRoot '../../tools/AiPeerReview/Invoke-AiPeerReview.ps1'
        $errorText = $null
        try { & $runner -Source Cursor -SkillDirectory $profile -RepositoryPath $repo -ReviewContext 'review' -NoProgressViewer }
        catch { $errorText = $_.Exception.Message }
        $errorText | Should Match '外部AIレビューを中止'
        $errorText | Should Not Match 'ordinary-test-value'
    }
}
