namespace AiRunner.Shared;

/// <summary>AI CLIのストリーム行から正規化した進捗イベント1件です。</summary>
public sealed record AiEventItem(
    ProgressKind Kind,
    string Phase,
    string Summary,
    string? Detail,
    bool IsTerminal);

/// <summary>1行のストリーム出力を正規化した結果です。</summary>
public sealed record AiFormattedOutput(
    IReadOnlyList<AiEventItem> Events,
    string? AssistantTextChunk = null,
    string? StageUpdate = null,
    bool CountAsToolCall = false)
{
    /// <summary>空の解析結果です。</summary>
    public static readonly AiFormattedOutput Empty = new(Array.Empty<AiEventItem>());
}

/// <summary>各AI CLI（Cursor / Antigravity / Codex）の出力を共通進捗モデルへ正規化します。</summary>
public interface IAiEventFormatter
{
    /// <summary>標準出力の1行を解析します。</summary>
    AiFormattedOutput ParseStdout(string line);

    /// <summary>標準エラーの1行を解析します。</summary>
    AiFormattedOutput ParseStderr(string line);
}
