using System.Text.RegularExpressions;

namespace AiRunner.Cli;

internal static class ReviewInputSafety
{
    // Keep these signals aligned with ReviewInputSafety.ps1. These are a precaution,
    // not a general-purpose DLP or a guarantee about files a reviewer can later read.
    private static readonly Regex SensitivePath = new(
        @"(?:^|/)(?:\.env(?:\.(?!example$|sample$|template$|dist$)[^/]*)?|\.npmrc|\.pypirc|\.netrc|\.git-credentials|id_(?:rsa|dsa|ecdsa|ed25519)|credentials(?:\.[^/]+)?|secrets?\.(?:json|ya?ml|toml|ini)|[^/]+\.(?:pfx|p12|jks|keystore|key|pem))$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex Secret = new(
        @"(?:gh[pousr]_[A-Za-z0-9_]{8,}|github_pat_[A-Za-z0-9_]{8,}|ctx7sk-[A-Za-z0-9_-]{8,}|sk-(?:ant-|proj-|svcacct-)?[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIzaSy[A-Za-z0-9_-]{20,}|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|\bBearer\s+[A-Za-z0-9_./+=-]{24,})",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    internal static void Validate(IEnumerable<string> paths, string diff, string context)
    {
        if (paths.Any(path => SensitivePath.IsMatch(path.Replace('\\', '/')) || Secret.IsMatch(path)))
        {
            throw new InvalidOperationException("外部AIレビューを中止しました。対象パスに機密ファイルまたは認証情報の可能性があります（値は表示しません）。");
        }

        if (Secret.IsMatch(diff) || Secret.IsMatch(context))
        {
            throw new InvalidOperationException("外部AIレビューを中止しました。差分またはレビュー背景に認証情報の可能性があります（値は表示しません）。");
        }
    }
}
