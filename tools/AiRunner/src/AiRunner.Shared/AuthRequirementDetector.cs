using System.Text.RegularExpressions;

namespace AiRunner.Shared;

/// <summary>AI CLIの未認証エラー検出と、認証起動コマンドの安全検証を行います。</summary>
public static class AuthRequirementDetector
{
    private static readonly Regex AuthErrorPattern = new(
        @"not (?:logged|signed) in|not authenticated|authentication required|login required|sign.in required|please (?:log|sign) in|unauthenticated|no (?:cached |saved )?credentials|run '(?:agent|cursor-agent|codex|agy) login'",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly HashSet<string> AllowedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".exe",
        ".ps1",
        ".cmd",
        ".bat"
    };

    private static readonly Dictionary<string, string[]> AllowedNamesByReviewer = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Codex"] = ["codex"],
        ["Cursor"] = ["cursor-agent", "agent"],
        ["Antigravity"] = ["agy"]
    };

    /// <summary>標準出力または標準エラーが未認証エラーを示すかどうかを判定します。</summary>
    public static bool IsAuthenticationRequired(string? stdout, string? stderr)
    {
        var combined = $"{stdout}\n{stderr}";
        if (string.IsNullOrWhiteSpace(combined))
        {
            return false;
        }

        return AuthErrorPattern.IsMatch(combined);
    }

    /// <summary>指定されたレビュー先に対応する既知CLI実行ファイルかどうかを検証します。</summary>
    public static bool IsAllowedCliExecutable(string reviewer, string executablePath)
    {
        if (string.IsNullOrWhiteSpace(reviewer) || string.IsNullOrWhiteSpace(executablePath))
        {
            return false;
        }

        if (!AllowedNamesByReviewer.TryGetValue(reviewer, out var allowedNames))
        {
            return false;
        }

        var extension = Path.GetExtension(executablePath);
        if (!AllowedExtensions.Contains(extension))
        {
            return false;
        }

        var baseName = Path.GetFileNameWithoutExtension(executablePath);
        return allowedNames.Any(name => string.Equals(name, baseName, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>指定されたレビュー先に対応する認証サブコマンド引数を返します。</summary>
    public static string GetLoginArguments(string reviewer) =>
        string.Equals(reviewer, "Antigravity", StringComparison.OrdinalIgnoreCase)
            ? "acp --login"
            : "login";

    /// <summary>利用者向けの簡潔なログインコマンド文字列を生成します。</summary>
    public static string BuildDisplayCommand(string reviewer, string executablePath)
    {
        var baseName = Path.GetFileNameWithoutExtension(executablePath);
        if (string.IsNullOrWhiteSpace(baseName))
        {
            baseName = reviewer.ToLowerInvariant() switch
            {
                "codex" => "codex",
                "cursor" => "agent",
                "antigravity" => "agy",
                _ => reviewer
            };
        }

        return $"{baseName} {GetLoginArguments(reviewer)}";
    }
}
