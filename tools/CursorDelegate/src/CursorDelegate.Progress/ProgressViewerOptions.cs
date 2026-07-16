namespace CursorDelegate.Progress;

/// <summary>WPF進捗ビューアの起動設定です。</summary>
public sealed record ProgressViewerOptions(string PipeName, string ControlPipeName, string ArtifactPath, int? AutoCloseSeconds)
{
    /// <summary>CLIが渡すコマンドラインを検証して設定へ変換します。</summary>
    public static ProgressViewerOptions Parse(string[] args)
    {
        string? pipeName = null;
        string? controlPipeName = null;
        string? artifactPath = null;
        int? autoCloseSeconds = null;
        for (var index = 0; index < args.Length; index++)
        {
            if (++index >= args.Length) { throw new ArgumentException($"値が必要です: {args[index - 1]}"); }
            switch (args[index - 1])
            {
                case "--pipe": pipeName = args[index]; break;
                case "--control-pipe": controlPipeName = args[index]; break;
                case "--artifact-path": artifactPath = args[index]; break;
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
            artifactPath ?? throw new ArgumentException("--artifact-pathは必須です。"),
            autoCloseSeconds);
    }
}
