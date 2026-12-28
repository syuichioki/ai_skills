using System.Text;
using System.Text.Json;

namespace AiRunner.Shared;

/// <summary>Cursor実行中に集約する最終メッセージと結果です。</summary>
public sealed class CursorRunState
{
    /// <summary>Cursorが最後に返した利用者向けメッセージです。</summary>
    public string? FinalMessage { get; set; }

    /// <summary>Cursorが最後に返した実行結果です。</summary>
    public string? FinalResult { get; set; }

    /// <summary>result イベントを受信したかどうかです。</summary>
    public bool HasResult { get; set; }

    /// <summary>result イベントが成功（subtype=success かつ is_error!=true）かどうかです。</summary>
    public bool ResultIsSuccess { get; set; }

    /// <summary>result イベントがエラーかどうかです。</summary>
    public bool ResultIsError { get; set; }

    /// <summary>完了した各 assistant ターンの本文一覧です。</summary>
    public List<string> AssistantTurns { get; } = [];

    /// <summary>直近のツール呼び出し以降に出力された最後の assistant ターン本文です。</summary>
    public string? LastAssistantTurnAfterTools { get; set; }

    /// <summary>--stream-partial-output のデルタを蓄積する一時バッファです。</summary>
    internal StringBuilder CurrentAssistantBuffer { get; } = new();

    /// <summary>JSONLとして解析できなかった行数です。</summary>
    public int ParseFailures { get; set; }

    /// <summary>蓄積中の assistant デルタを確定ターンとして反映します。</summary>
    internal void FlushCurrentAssistantTurn()
    {
        if (CurrentAssistantBuffer.Length == 0)
        {
            return;
        }

        var text = CurrentAssistantBuffer.ToString();
        CurrentAssistantBuffer.Clear();
        CommitAssistantTurn(text);
    }

    /// <summary>確定した assistant ターン本文を記録します（直前要素と完全一致する重複まとめ行は無視）。</summary>
    internal void CommitAssistantTurn(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return;
        }

        if (AssistantTurns.Count == 0 || !string.Equals(AssistantTurns[^1], text, StringComparison.Ordinal))
        {
            AssistantTurns.Add(text);
        }

        FinalMessage = text;
        LastAssistantTurnAfterTools = text;
    }
}

/// <summary>Cursor JSONLを表示可能な進捗へ正規化します。</summary>
public static class CursorEventFormatter
{
    /// <summary>標準出力のJSONLを内部思考を除いた進捗イベントへ変換します。</summary>
    public static IReadOnlyList<(ProgressKind Kind, string Phase, string Summary, string? Detail, bool IsTerminal)> ParseStdout(
        string line,
        CursorRunState state,
        bool verboseEvents)
    {
        try
        {
            using var document = JsonDocument.Parse(line);
            var root = document.RootElement;
            var type = GetString(root, "type");
            var subtype = GetString(root, "subtype");

            return type switch
            {
                "system" when subtype == "init" => [
                    (ProgressKind.Start, "開始", "Cursor レビューを開始しました", GetString(root, "model") ?? "不明なモデル", false)],
                "thinking" => [],
                "tool_call" => HandleToolCall(root, subtype, state, verboseEvents),
                "assistant" => ParseAssistant(root, state),
                "result" => ParseResult(root, subtype, state),
                _ when verboseEvents => [
                    (ProgressKind.Tool, "イベント", $"Cursorイベント: {type ?? "unknown"}{(subtype is null ? string.Empty : "/" + subtype)}", null, false)],
                _ => []
            };
        }
        catch (JsonException)
        {
            state.ParseFailures++;
            return [(ProgressKind.Warning, "警告", "JSONイベントを解析できませんでした", "生ログを確認してください。", false)];
        }
    }

    /// <summary>assistant行からその行の本文チャンクをそのまま取り出します。</summary>
    public static string? TryExtractAssistantTextChunk(string line)
    {
        try
        {
            using var document = JsonDocument.Parse(line);
            var root = document.RootElement;
            if (GetString(root, "type") != "assistant")
            {
                return null;
            }

            if (!root.TryGetProperty("message", out var message) || !message.TryGetProperty("content", out var content) || content.ValueKind != JsonValueKind.Array)
            {
                return null;
            }

            return string.Concat(content.EnumerateArray()
                .Where(item => item.TryGetProperty("text", out _))
                .Select(item => GetString(item, "text")));
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>標準エラーの1行を警告進捗へ変換します。</summary>
    public static (ProgressKind Kind, string Phase, string Summary, string? Detail, bool IsTerminal) ParseStderr(string line) =>
        (ProgressKind.Warning, "標準エラー", "Cursor標準エラー", line, false);

    private static IReadOnlyList<(ProgressKind, string, string, string?, bool)> ParseToolCall(JsonElement root, string? subtype, bool verboseEvents)
    {
        if (subtype == "completed" && !verboseEvents)
        {
            return [];
        }

        if (!root.TryGetProperty("tool_call", out var toolCall) || toolCall.ValueKind != JsonValueKind.Object)
        {
            return [(ProgressKind.Tool, "ツール", "ツール呼出し", null, false)];
        }

        string? toolName = null;
        JsonElement arguments = default;
        var property = toolCall.EnumerateObject().FirstOrDefault(item => item.Name.EndsWith("ToolCall", StringComparison.Ordinal));
        if (!property.Equals(default(JsonProperty)))
        {
            toolName = property.Name;
            arguments = property.Value.TryGetProperty("args", out var value) ? value : default;
        }
        else if (toolCall.TryGetProperty("function", out var fn) && fn.ValueKind == JsonValueKind.Object)
        {
            toolName = GetString(fn, "name");
            var rawArgs = GetString(fn, "arguments");
            if (!string.IsNullOrWhiteSpace(rawArgs))
            {
                try
                {
                    using var argsDoc = JsonDocument.Parse(rawArgs);
                    if (argsDoc.RootElement.ValueKind == JsonValueKind.Object)
                    {
                        arguments = argsDoc.RootElement.Clone();
                        if (string.Equals(toolName, "use_tool", StringComparison.OrdinalIgnoreCase))
                        {
                            var nestedName = GetString(arguments, "tool_name");
                            if (!string.IsNullOrWhiteSpace(nestedName))
                            {
                                toolName = nestedName;
                            }
                        }
                    }
                }
                catch (JsonException)
                {
                }
            }
        }

        if (string.IsNullOrWhiteSpace(toolName))
        {
            return [(ProgressKind.Tool, "ツール", "ツール呼出し", null, false)];
        }

        var lowerName = toolName.ToLowerInvariant();
        var detail = GetDetail(arguments);
        var kind = ProgressKind.Tool;
        var phase = "ツール";
        if (lowerName.Contains("glob") || lowerName.Contains("grep") || lowerName.Contains("search") || lowerName.Contains("find"))
        {
            kind = ProgressKind.Search; phase = "検索";
        }
        else if (lowerName.Contains("read") || lowerName.Contains("view") || lowerName.Contains("open") || lowerName.Contains("list"))
        {
            kind = ProgressKind.Read; phase = "読取";
        }
        else if (lowerName.Contains("edit") || lowerName.Contains("patch") || lowerName.Contains("replace"))
        {
            kind = ProgressKind.Edit; phase = "編集";
        }
        else if (lowerName.Contains("write") || lowerName.Contains("create"))
        {
            kind = ProgressKind.Write; phase = "書込";
        }
        else if (lowerName.Contains("shell") || lowerName.Contains("terminal") || lowerName.Contains("command") || lowerName.Contains("exec") || lowerName.Contains("run"))
        {
            kind = IsTestCommand(detail) ? ProgressKind.Test : ProgressKind.Execute;
            phase = kind == ProgressKind.Test ? "テスト" : "実行";
        }

        var completion = subtype == "completed" ? " 完了" : string.Empty;
        return [(kind, phase, $"{toolName}{completion}", detail, false)];
    }

    private static IReadOnlyList<(ProgressKind, string, string, string?, bool)> HandleToolCall(
        JsonElement root,
        string? subtype,
        CursorRunState state,
        bool verboseEvents)
    {
        if (subtype == "started")
        {
            // ツール呼び出し前の途中ナレーションを最終ターン回答と混同しないよう、確定して境界をリセットする。
            state.FlushCurrentAssistantTurn();
            state.LastAssistantTurnAfterTools = null;
        }

        return ParseToolCall(root, subtype, verboseEvents);
    }

    private static IReadOnlyList<(ProgressKind, string, string, string?, bool)> ParseAssistant(JsonElement root, CursorRunState state)
    {
        if (!root.TryGetProperty("message", out var message) || !message.TryGetProperty("content", out var content) || content.ValueKind != JsonValueKind.Array)
        {
            return [];
        }

        var text = string.Concat(content.EnumerateArray()
            .Where(item => item.TryGetProperty("text", out _))
            .Select(item => GetString(item, "text")));
        if (text.Length == 0)
        {
            return [];
        }

        var hasTimestamp = root.TryGetProperty("timestamp_ms", out _);
        if (!hasTimestamp)
        {
            // timestamp_ms 無しのまとめ行はターン全体の完全テキスト。
            state.CurrentAssistantBuffer.Clear();
            state.CommitAssistantTurn(text);
            return [];
        }

        // stream-partial-output では各ターンの末尾まとめ行にも timestamp_ms が付くことがある。
        if (state.CurrentAssistantBuffer.Length > 0
            && string.Equals(text, state.CurrentAssistantBuffer.ToString(), StringComparison.Ordinal))
        {
            state.FlushCurrentAssistantTurn();
            return [];
        }

        state.CurrentAssistantBuffer.Append(text);
        var current = state.CurrentAssistantBuffer.ToString();
        state.FinalMessage = current;
        state.LastAssistantTurnAfterTools = current;
        return [];
    }

    private static IReadOnlyList<(ProgressKind, string, string, string?, bool)> ParseResult(JsonElement root, string? subtype, CursorRunState state)
    {
        state.FlushCurrentAssistantTurn();
        state.HasResult = true;
        var isError = root.TryGetProperty("is_error", out var errProp) && errProp.ValueKind == JsonValueKind.True;
        var successful = subtype == "success" && !isError;
        state.ResultIsSuccess = successful;
        state.ResultIsError = !successful;
        state.FinalResult = GetString(root, "result");
        var result = string.IsNullOrWhiteSpace(state.FinalResult) ? "Cursorの実行が終了しました。" : state.FinalResult;
        return [(successful ? ProgressKind.Completed : ProgressKind.Failed, successful ? "完了" : "失敗", result!, null, true)];
    }

    private static string? GetString(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object && element.TryGetProperty(name, out var property) && property.ValueKind == JsonValueKind.String
            ? property.GetString()
            : null;

    private static string? GetDetail(JsonElement arguments)
    {
        if (arguments.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        foreach (var name in new[] { "globPattern", "pattern", "path", "filePath", "targetDirectory", "command" })
        {
            var value = GetString(arguments, name);
            if (!string.IsNullOrWhiteSpace(value))
            {
                return value;
            }
        }
        return null;
    }

    private static bool IsTestCommand(string? command) => command is not null &&
        System.Text.RegularExpressions.Regex.IsMatch(command, @"\b(dotnet\s+(test|build)|npm\s+(test|run|build)|pnpm\s+(test|run|build)|yarn\s+(test|run|build)|pytest|mvn|gradle)\b", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
}
