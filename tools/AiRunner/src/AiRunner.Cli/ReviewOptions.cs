namespace AiRunner.Cli;

/// <summary>外部AIレビュー実行（reviewサブコマンド）の設定です。</summary>
public sealed class ReviewOptions
{
    /// <summary>レビュー先AI（Codex / Cursor / Antigravity）です。</summary>
    public required string Reviewer { get; init; }

    /// <summary>レビュー先CLIの実行ファイルパスまたはコマンド名です。</summary>
    public required string Executable { get; init; }

    /// <summary>レビュー対象リポジトリのルートパスです。</summary>
    public required string RepositoryPath { get; init; }

    /// <summary>レビュー背景要約ファイルのパスです。</summary>
    public required string ContextFilePath { get; init; }

    /// <summary>Git差分ファイルのパスです。</summary>
    public required string DiffFilePath { get; init; }

    /// <summary>出力JSONスキーマファイルのパスです。</summary>
    public required string SchemaFilePath { get; init; }

    /// <summary>対象差分のSHA-256ハッシュです。</summary>
    public required string DiffHash { get; init; }

    /// <summary>Antigravity向けセッション設定JSONファイルのパスです。</summary>
    public string? SettingsFilePath { get; init; }

    /// <summary>レビュー対象ファイル一覧（JSON文字列配列）のパスです。</summary>
    public string? TargetPathsFilePath { get; init; }

    /// <summary>推論レベル（default / low / medium / high / xhigh / max）です。</summary>
    public string Effort { get; init; } = "high";

    /// <summary>無活動タイムアウト秒数です。</summary>
    public int IdleTimeoutSeconds { get; init; } = 600;

    /// <summary>総時間上限秒数です。</summary>
    public int MaxTotalSeconds { get; init; } = 1800;

    /// <summary>WPF進捗ビューア実行ファイルパスのオーバーライドです。</summary>
    public string? ProgressExecutable { get; init; }

    /// <summary>失敗時の診断エラー出力先ファイルパスです。</summary>
    public string? ErrorFilePath { get; init; }

    /// <summary>WPF進捗ビューアを起動しないかどうかです。</summary>
    public bool NoProgressViewer { get; init; }

    /// <summary>自動テスト向け短縮クローズモードです。</summary>
    public bool ProgressTestMode { get; init; }
}

/// <summary>reviewサブコマンドの引数パーサです。</summary>
public static class ReviewCommandLineParser
{
    private static readonly HashSet<string> ValidReviewers = new(StringComparer.OrdinalIgnoreCase)
    {
        "Codex",
        "Cursor",
        "Antigravity"
    };

    private static readonly HashSet<string> ValidEfforts = new(StringComparer.OrdinalIgnoreCase)
    {
        "default",
        "low",
        "medium",
        "high",
        "xhigh",
        "max"
    };

    /// <summary>reviewサブコマンド以降の引数を検証・解析します。</summary>
    public static ReviewOptions Parse(string[] args)
    {
        var values = new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase);
        var flags = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        for (var index = 0; index < args.Length; index++)
        {
            var argument = args[index];
            if (!argument.StartsWith("--", StringComparison.Ordinal))
            {
                throw new ArgumentException($"不明な引数です: {argument}");
            }

            var name = argument[2..];
            if (name is "no-progress-viewer" or "progress-test-mode")
            {
                flags.Add(name);
                continue;
            }

            if (++index >= args.Length)
            {
                throw new ArgumentException($"値が必要です: {argument}");
            }
            values[name] = args[index];
        }

        var reviewerRaw = Required(values, "reviewer");
        var reviewer = ValidReviewers.FirstOrDefault(r => string.Equals(r, reviewerRaw, StringComparison.OrdinalIgnoreCase))
            ?? throw new ArgumentException($"reviewer は Codex、Cursor、Antigravity のいずれかです: {reviewerRaw}");

        var effortRaw = values.GetValueOrDefault("effort") ?? "high";
        var effort = ValidEfforts.FirstOrDefault(e => string.Equals(e, effortRaw, StringComparison.OrdinalIgnoreCase))
            ?? throw new ArgumentException($"effort が不正です: {effortRaw}");

        if (!int.TryParse(values.GetValueOrDefault("idle-timeout-seconds") ?? "600", out var idleTimeoutSeconds)
            || idleTimeoutSeconds is < 1 or > 3600)
        {
            throw new ArgumentException("idle-timeout-seconds は 1〜3600 の整数を指定してください。");
        }

        var defaultMaxTotal = Math.Max(idleTimeoutSeconds * 3, 1800);
        if (!int.TryParse(values.GetValueOrDefault("max-total-seconds") ?? defaultMaxTotal.ToString(), out var maxTotalSeconds)
            || maxTotalSeconds < idleTimeoutSeconds)
        {
            throw new ArgumentException("max-total-seconds は idle-timeout-seconds 以上の整数を指定してください。");
        }

        var envNoViewer = Environment.GetEnvironmentVariable("AI_RUNNER_NO_PROGRESS_VIEWER");
        var disableViewer = flags.Contains("no-progress-viewer")
            || string.Equals(envNoViewer, "1", StringComparison.Ordinal)
            || string.Equals(envNoViewer, "true", StringComparison.OrdinalIgnoreCase);

        return new ReviewOptions
        {
            Reviewer = reviewer,
            Executable = Required(values, "executable"),
            RepositoryPath = Required(values, "repository"),
            ContextFilePath = Required(values, "context-file"),
            DiffFilePath = Required(values, "diff-file"),
            SchemaFilePath = Required(values, "schema-file"),
            DiffHash = Required(values, "diff-hash"),
            SettingsFilePath = values.GetValueOrDefault("settings-file"),
            TargetPathsFilePath = values.GetValueOrDefault("target-paths-file"),
            Effort = effort,
            IdleTimeoutSeconds = idleTimeoutSeconds,
            MaxTotalSeconds = maxTotalSeconds,
            ProgressExecutable = values.GetValueOrDefault("progress-exe"),
            ErrorFilePath = values.GetValueOrDefault("error-file"),
            NoProgressViewer = disableViewer,
            ProgressTestMode = flags.Contains("progress-test-mode")
        };
    }

    private static string Required(IReadOnlyDictionary<string, string?> values, string name) =>
        values.GetValueOrDefault(name) is { Length: > 0 } value
            ? value
            : throw new ArgumentException($"--{name}は必須です。");
}
