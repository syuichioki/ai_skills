using System.Text.Json;
using System.Text.Json.Serialization;

namespace AiRunner.Shared;

/// <summary>進捗表示で利用するイベントの分類です。</summary>
public enum ProgressKind
{
    Start,
    Search,
    Read,
    Edit,
    Write,
    Execute,
    Test,
    Tool,
    Message,
    Warning,
    Error,
    Completed,
    Failed,
    Cancelled
}

/// <summary>進捗ビューアが保持する終端結果の種別です。</summary>
public enum TerminalKind
{
    None,
    Completed,
    Failed,
    Cancelled
}

/// <summary>CLIから進捗ビューアへ送る、内部思考を含まない進捗イベントです。</summary>
public sealed record ProgressEvent(
    int ProtocolVersion,
    long Sequence,
    DateTimeOffset TimestampUtc,
    ProgressKind Kind,
    string Phase,
    string Summary,
    string? Detail,
    bool IsTerminal);

/// <summary>アシスタント本文の増分更新です。</summary>
public sealed record AssistantTextUpdate(string Text, bool IsFinal);

/// <summary>未認証時にWPF進捗ビューアから認証用コンソールウィンドウを開くための情報です。</summary>
public sealed record AuthPromptInfo(string Reviewer, string ExecutablePath, string DisplayCommand);

/// <summary>遅れて接続したビューアを現在状態へ追随させるスナップショットです。</summary>
public sealed record ProgressSnapshot(
    ProgressEvent? Current,
    int ReadCount,
    int ChangedCount,
    IReadOnlyList<ProgressEvent> RecentEvents,
    string AssistantText = "",
    bool AssistantTextCompleted = false,
    AuthPromptInfo? AuthPrompt = null);

/// <summary>Named Pipeで送受信する進捗メッセージです。</summary>
public sealed record ProgressWireMessage(
    string MessageType,
    ProgressEvent? Event,
    ProgressSnapshot? Snapshot,
    AssistantTextUpdate? AssistantText = null,
    AuthPromptInfo? AuthPrompt = null);

/// <summary>進捗プロトコルのJSON設定を一元管理します。</summary>
public static class ProgressProtocol
{
    /// <summary>プロトコルのJSONシリアライザー設定です。</summary>
    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };
}
