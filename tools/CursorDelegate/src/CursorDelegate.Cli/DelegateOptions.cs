namespace CursorDelegate.Cli;

/// <summary>PowerShellラッパーから受け取るCursor委譲の実行設定です。</summary>
public sealed class DelegateOptions
{
    /// <summary>対象ワークスペースです。</summary>
    public required string Workspace { get; init; }

    /// <summary>承認済みImplementation Briefのパスです。</summary>
    public required string BriefPath { get; init; }

    /// <summary>Cursorモデル名です。</summary>
    public string Model { get; init; } = "composer-2.5";

    /// <summary>追加で承認された指示です。</summary>
    public string? AdditionalInstructions { get; init; }

    /// <summary>Cursor worktreeを使うかどうかです。</summary>
    public bool UseWorktree { get; init; }

    /// <summary>必要時に指定するworktree名です。</summary>
    public string? WorktreeName { get; init; }

    /// <summary>リポジトリ隔離方式です。</summary>
    public string IsolationMode { get; init; } = "Auto";

    /// <summary>初回出力後に適用するアイドルタイムアウト秒数です。</summary>
    public int IdleTimeoutSeconds { get; init; } = 180;

    /// <summary>Cursorの確認を強制承認するかどうかです。</summary>
    public bool Force { get; init; }

    /// <summary>Cursor sandboxを無効化するかどうかです。</summary>
    public bool DisableSandbox { get; init; }

    /// <summary>Cursor sandboxを明示的に有効化するかどうかです。</summary>
    public bool SandboxEnabled { get; init; }

    /// <summary>委譲成果物を保存する親ディレクトリです。</summary>
    public required string ArtifactRoot { get; init; }

    /// <summary>成果物ディレクトリ名です。</summary>
    public required string TaskId { get; init; }

    /// <summary>完了済みツール呼出しも表示するかどうかです。</summary>
    public bool VerboseEvents { get; init; }

    /// <summary>Cursorに指定する実行モードです。</summary>
    public string Mode { get; init; } = "default";

    /// <summary>進捗ビューアの自動終了を検証するテストモードです。</summary>
    public bool ProgressTestMode { get; init; }

    /// <summary>Cursor CLIコマンドまたは絶対パスです。</summary>
    public string CursorCommand { get; init; } = "agent";

    /// <summary>テストで置き換え可能なWPFビューア実行ファイルです。</summary>
    public string? ProgressExecutable { get; init; }
}

/// <summary>コマンドライン引数の解析結果です。</summary>
public sealed record ParsedCommand(DelegateOptions? Options, bool ListModels, string CursorCommand);

/// <summary>公開CLI引数を検証して設定へ変換します。</summary>
public static class CommandLineParser
{
    /// <summary>PowerShellラッパーと同じ意味の引数を解析します。</summary>
    public static ParsedCommand Parse(string[] args)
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
            if (name is "use-worktree" or "force" or "disable-sandbox" or "sandbox-enabled" or "verbose-events" or "progress-test-mode" or "list-models")
            {
                flags.Add(name);
                continue;
            }

            if (++index >= args.Length || args[index].StartsWith("--", StringComparison.Ordinal))
            {
                throw new ArgumentException($"値が必要です: {argument}");
            }
            values[name] = args[index];
        }

        if (flags.Contains("list-models"))
        {
            return new ParsedCommand(null, true, values.GetValueOrDefault("cursor-command") ?? "agent");
        }

        var workspace = Required(values, "workspace");
        var briefPath = Required(values, "brief-path");
        var taskId = values.GetValueOrDefault("task-id") ?? $"{DateTime.Now:yyyyMMdd-HHmmss}-{Guid.NewGuid():N}";
        if (!System.Text.RegularExpressions.Regex.IsMatch(taskId, "^[A-Za-z0-9][A-Za-z0-9._-]*$"))
        {
            throw new ArgumentException("task-idには英数字、ピリオド、ハイフン、アンダースコアだけを使ってください。");
        }

        var mode = values.GetValueOrDefault("mode") ?? "default";
        if (mode is not ("default" or "plan" or "ask"))
        {
            throw new ArgumentException("modeはdefault、plan、askのいずれかです。");
        }
        if (!flags.Contains("use-worktree") && values.ContainsKey("worktree-name"))
        {
            throw new ArgumentException("--worktree-nameには--use-worktreeが必要です。");
        }
        var isolationMode = values.GetValueOrDefault("isolation-mode") ?? "Auto";
        if (isolationMode is not ("Auto" or "GitWorktree" or "InPlace"))
        {
            throw new ArgumentException("isolation-modeはAuto、GitWorktree、InPlaceのいずれかです。");
        }
        if (flags.Contains("use-worktree") && isolationMode == "InPlace")
        {
            throw new ArgumentException("--use-worktreeと--isolation-mode InPlaceは同時に指定できません。");
        }
        if (!int.TryParse(values.GetValueOrDefault("idle-timeout-seconds") ?? "180", out var idleTimeoutSeconds) || idleTimeoutSeconds <= 0)
        {
            throw new ArgumentException("idle-timeout-secondsには正の整数を指定してください。");
        }
        if (flags.Contains("disable-sandbox") && flags.Contains("sandbox-enabled"))
        {
            throw new ArgumentException("--disable-sandboxと--sandbox-enabledは同時に指定できません。");
        }

        return new ParsedCommand(new DelegateOptions
        {
            Workspace = workspace,
            BriefPath = briefPath,
            Model = values.GetValueOrDefault("model") ?? "composer-2.5",
            AdditionalInstructions = values.GetValueOrDefault("additional-instructions"),
            UseWorktree = flags.Contains("use-worktree"),
            WorktreeName = values.GetValueOrDefault("worktree-name"),
            IsolationMode = flags.Contains("use-worktree") ? "GitWorktree" : isolationMode,
            IdleTimeoutSeconds = idleTimeoutSeconds,
            Force = flags.Contains("force"),
            DisableSandbox = flags.Contains("disable-sandbox"),
            SandboxEnabled = flags.Contains("sandbox-enabled"),
            ArtifactRoot = values.GetValueOrDefault("artifact-root") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".codex", "delegations"),
            TaskId = taskId,
            VerboseEvents = flags.Contains("verbose-events"),
            Mode = mode,
            ProgressTestMode = flags.Contains("progress-test-mode"),
            CursorCommand = values.GetValueOrDefault("cursor-command") ?? "agent",
            ProgressExecutable = values.GetValueOrDefault("progress-exe")
        }, false, values.GetValueOrDefault("cursor-command") ?? "agent");
    }

    private static string Required(IReadOnlyDictionary<string, string?> values, string name) =>
        values.GetValueOrDefault(name) is { Length: > 0 } value ? value : throw new ArgumentException($"--{name}は必須です。");
}
