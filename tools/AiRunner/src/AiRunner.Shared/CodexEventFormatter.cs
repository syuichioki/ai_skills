using System.Text;
using System.Text.Json;

namespace AiRunner.Shared;

/// <summary>Codex CLI（exec --json）のJSONLイベントを共通進捗モデルへ変換します。</summary>
public sealed class CodexEventFormatter : IAiEventFormatter
{
    private readonly StringBuilder _assistantBuilder = new();

    /// <summary>受信したスレッドIDです。</summary>
    public string? ThreadId { get; private set; }

    /// <summary>最新のエージェント本文テキストです。</summary>
    public string? FinalMessage { get; private set; }

    /// <summary>turn.completedを受信したかどうかです。</summary>
    public bool TurnCompleted { get; private set; }

    /// <summary>turn.failedを受信したかどうかです。</summary>
    public bool TurnFailed { get; private set; }

    /// <summary>stdout JSONLで通知されたエラーメッセージ一覧です。</summary>
    public List<string> Errors { get; } = [];

    /// <summary>JSON解析に失敗した行数です。</summary>
    public int ParseFailures { get; private set; }

    /// <inheritdoc />
    public AiFormattedOutput ParseStdout(string line)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            return AiFormattedOutput.Empty;
        }

        try
        {
            using var document = JsonDocument.Parse(line);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
            {
                return AiFormattedOutput.Empty;
            }

            var type = GetString(root, "type");
            return type switch
            {
                "thread.started" => ParseThreadStarted(root),
                "turn.started" => new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Message, "思考中", "Codex が変更を分析しています", null, false)],
                    StageUpdate: "user_input"),
                "item.started" or "item.updated" or "item.completed" => ParseItem(root, type),
                "turn.completed" => ParseTurnCompleted(root),
                "turn.failed" => ParseTurnFailed(root),
                "error" => ParseTopLevelError(root),
                _ => AiFormattedOutput.Empty
            };
        }
        catch (JsonException)
        {
            ParseFailures++;
            return new AiFormattedOutput(
                [new AiEventItem(ProgressKind.Warning, "警告", "Codex JSONイベントを解析できませんでした", Truncate(line, 160), false)]);
        }
    }

    /// <inheritdoc />
    public AiFormattedOutput ParseStderr(string line)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            return AiFormattedOutput.Empty;
        }

        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Warning, "標準エラー", "Codex 標準エラー", Truncate(line, 240), false)]);
    }

    private AiFormattedOutput ParseThreadStarted(JsonElement root)
    {
        ThreadId = GetString(root, "thread_id");
        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Start, "開始", "Codex レビューを開始しました", ThreadId, false)],
            StageUpdate: "init");
    }

    private AiFormattedOutput ParseItem(JsonElement root, string eventType)
    {
        if (!root.TryGetProperty("item", out var item) || item.ValueKind != JsonValueKind.Object)
        {
            return AiFormattedOutput.Empty;
        }

        var itemType = GetString(item, "type");
        var isCompleted = eventType == "item.completed";
        var isStarted = eventType == "item.started";

        switch (itemType)
        {
            case "command_execution":
            {
                var command = GetString(item, "command");
                var kind = IsReadCommand(command) ? ProgressKind.Read : ProgressKind.Execute;
                var phase = kind == ProgressKind.Read ? "読取" : "実行";
                if (isCompleted)
                {
                    return new AiFormattedOutput(Array.Empty<AiEventItem>(), StageUpdate: "tool:command_execution");
                }
                return new AiFormattedOutput(
                    [new AiEventItem(kind, phase, "command_execution", Truncate(command ?? string.Empty, 200), false)],
                    StageUpdate: "tool:command_execution",
                    CountAsToolCall: isStarted);
            }
            case "reasoning":
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Message, "思考中", "推論を実行しています", null, false)],
                    StageUpdate: "user_input");
            case "file_change":
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Edit, "編集", "file_change", GetString(item, "path"), false)],
                    StageUpdate: "tool:file_change",
                    CountAsToolCall: isStarted);
            case "mcp_tool_call":
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Tool, "ツール", GetString(item, "tool") ?? "mcp_tool_call", null, false)],
                    StageUpdate: "tool:mcp_tool_call",
                    CountAsToolCall: isStarted);
            case "web_search":
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Search, "検索", "web_search", GetString(item, "query"), false)],
                    StageUpdate: "tool:web_search",
                    CountAsToolCall: isStarted);
            case "agent_message":
            {
                var text = GetString(item, "text");
                if (!string.IsNullOrEmpty(text))
                {
                    FinalMessage = text;
                    _assistantBuilder.Clear();
                    _assistantBuilder.Append(text);
                }
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Message, "応答中", "レビュー結果を受信しています", null, false)],
                    AssistantTextChunk: _assistantBuilder.Length > 0 ? _assistantBuilder.ToString() : null,
                    StageUpdate: "responding");
            }
            case "error":
            {
                var message = GetString(item, "message") ?? "Codex item error";
                Errors.Add(message);
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Warning, "警告", "Codex 通知", Truncate(message, 240), false)]);
            }
            default:
                return AiFormattedOutput.Empty;
        }
    }

    private AiFormattedOutput ParseTurnCompleted(JsonElement root)
    {
        TurnCompleted = true;
        string? detail = null;
        if (root.TryGetProperty("usage", out var usage) && usage.ValueKind == JsonValueKind.Object)
        {
            var inputTokens = GetInt64(usage, "input_tokens");
            var outputTokens = GetInt64(usage, "output_tokens");
            if (inputTokens.HasValue || outputTokens.HasValue)
            {
                detail = $"tokens in={inputTokens ?? 0} / out={outputTokens ?? 0}";
            }
        }

        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Message, "検証中", "Codex の応答を受信しました", detail, false)],
            StageUpdate: "result");
    }

    private AiFormattedOutput ParseTurnFailed(JsonElement root)
    {
        TurnFailed = true;
        string? message = null;
        if (root.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.Object)
        {
            message = GetString(error, "message");
        }

        message ??= "Codex turn failed.";
        Errors.Add(message);
        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Error, "エラー", "Codex 実行エラー", Truncate(message, 240), false)],
            StageUpdate: "result");
    }

    private AiFormattedOutput ParseTopLevelError(JsonElement root)
    {
        var message = GetString(root, "message") ?? "Codex error.";
        Errors.Add(message);
        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Error, "エラー", "Codex エラー", Truncate(message, 240), false)]);
    }

    private static bool IsReadCommand(string? command) =>
        !string.IsNullOrWhiteSpace(command)
        && System.Text.RegularExpressions.Regex.IsMatch(
            command,
            @"\b(Get-Content|Select-String|Get-ChildItem|type|cat|rg|grep|git\s+(diff|status|show|log))\b",
            System.Text.RegularExpressions.RegexOptions.IgnoreCase);

    private static string? GetString(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var property)
        && property.ValueKind == JsonValueKind.String
            ? property.GetString()
            : null;

    private static long? GetInt64(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var property)
        && property.ValueKind == JsonValueKind.Number
        && property.TryGetInt64(out var value)
            ? value
            : null;

    private static string Truncate(string text, int maxLength) =>
        text.Length <= maxLength ? text : text[..maxLength] + "…";
}
