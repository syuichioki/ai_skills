# Review data is about to leave the machine. Fail closed on high-confidence signals;
# never print the detected value or filename (filenames may also contain secrets).
function Assert-AiReviewInputSafe {
    param(
        [AllowEmptyCollection()][string[]]$TargetPaths,
        [AllowEmptyString()][string]$Diff,
        [AllowEmptyString()][string]$Context
    )

    $sensitivePath = '(?i)(?:^|/)(?:\.env(?:\.(?!example$|sample$|template$|dist$)[^/]*)?|\.npmrc|\.pypirc|\.netrc|\.git-credentials|id_(?:rsa|dsa|ecdsa|ed25519)|credentials(?:\.[^/]+)?|secrets?\.(?:json|ya?ml|toml|ini)|[^/]+\.(?:pfx|p12|jks|keystore|key|pem))$'
    $secretPattern = '(?i)(?:gh[pousr]_[A-Za-z0-9_]{8,}|github_pat_[A-Za-z0-9_]{8,}|ctx7sk-[A-Za-z0-9_-]{8,}|sk-(?:ant-|proj-|svcacct-)?[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIzaSy[A-Za-z0-9_-]{20,}|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|\bBearer\s+[A-Za-z0-9_./+=-]{24,})'

    foreach ($target in $TargetPaths) {
        if ($target.Replace('\', '/') -match $sensitivePath -or $target -match $secretPattern) {
            throw '外部AIレビューを中止しました。対象パスに機密ファイルまたは認証情報の可能性があります。対象を確認し、対象外にしてください（値は表示しません）。'
        }
    }
    if ($Diff -match $secretPattern -or $Context -match $secretPattern) {
        throw '外部AIレビューを中止しました。差分またはレビュー背景に認証情報の可能性があります。送信前に確認・除去してください（値は表示しません）。'
    }
}
