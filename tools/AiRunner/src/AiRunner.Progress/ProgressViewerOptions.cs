namespace AiRunner.Progress;

/// <summary>汎用WPF進捗ビューアの起動設定です。</summary>
public sealed record ProgressViewerOptions(
    string PipeName,
    string ControlPipeName,
    string? ArtifactPath,
    int? AutoCloseSeconds,
    string Title = ProgressViewerOptions.DefaultTitle,
    string ShortTitle = ProgressViewerOptions.DefaultShortTitle,
    string WaitingText = ProgressViewerOptions.DefaultWaitingText,
    string? TrayTitle = null)
{
    /// <summary>既定のウィンドウタイトルです。</summary>
    public const string DefaultTitle = "Cursor Implementation Agent";

    /// <summary>既定のコンパクト見出しです。</summary>
    public const string DefaultShortTitle = "Cursor Agent";

    /// <summary>既定の待機メッセージです。</summary>
    public const string DefaultWaitingText = "Cursorの説明を待っています";

    /// <summary>トレイに表示する実効タイトルです。</summary>
    public string EffectiveTrayTitle => string.IsNullOrWhiteSpace(TrayTitle) ? Title : TrayTitle;

    /// <summary>CLIが渡すコマンドラインを検証して設定へ変換します。</summary>
    public static ProgressViewerOptions Parse(string[] args)
    {
        string? pipeName = null;
        string? controlPipeName = null;
        string? artifactPath = null;
        int? autoCloseSeconds = null;
        string? title = null;
        string? shortTitle = null;
        string? waitingText = null;
        string? trayTitle = null;

        for (var index = 0; index < args.Length; index++)
        {
            if (++index >= args.Length) { throw new ArgumentException($"値が必要です: {args[index - 1]}"); }
            switch (args[index - 1])
            {
                case "--pipe": pipeName = args[index]; break;
                case "--control-pipe": controlPipeName = args[index]; break;
                case "--artifact-path": artifactPath = args[index]; break;
                case "--title": title = args[index]; break;
                case "--short-title": shortTitle = args[index]; break;
                case "--waiting-text": waitingText = args[index]; break;
                case "--tray-title": trayTitle = args[index]; break;
                case "--auto-close-seconds":
                    if (!int.TryParse(args[index], out var seconds) || seconds <= 0) { throw new ArgumentException("auto-close-secondsは正の整数です。"); }
                    autoCloseSeconds = seconds;
                    break;
                default: throw new ArgumentException($"不明な引数です: {args[index - 1]}");
            }
        }

        return new ProgressViewerOptions(
            pipeName ?? throw new ArgumentException("--pipeは必須です。"),
            controlPipeName ?? throw new ArgumentException("--control-pipeは必須です。"),
            string.IsNullOrWhiteSpace(artifactPath) ? null : artifactPath,
            autoCloseSeconds,
            string.IsNullOrWhiteSpace(title) ? DefaultTitle : title,
            string.IsNullOrWhiteSpace(shortTitle) ? DefaultShortTitle : shortTitle,
            string.IsNullOrWhiteSpace(waitingText) ? DefaultWaitingText : waitingText,
            string.IsNullOrWhiteSpace(trayTitle) ? null : trayTitle);
    }
}
