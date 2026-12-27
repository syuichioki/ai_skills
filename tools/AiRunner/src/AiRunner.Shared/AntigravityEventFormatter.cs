using System.Text;
using System.Text.Json;

namespace AiRunner.Shared;

/// <summary>Antigravity CLI（stream-json）のイベントを共通進捗モデルへ変換し、レビュー結果を収集します。</summary>
public sealed class AntigravityEventFormatter : IAiEventFormatter
{
    private static readonly HashSet<string> AllowedReadOnlyTools = new(StringComparer.OrdinalIgnoreCase)
    {
        "read_file",
        "view_file",
        "view_file_outline",
        "view_code_item",
        "grep_search",
        "find_by_name",
        "list_dir",
        "list_resources",
        "read_resource",
        "call_mcp_tool",
        "search_web",
        "read_url",
        "read_url_content"
    };

    private static readonly HashSet<string> McpWrapperTools = new(StringComparer.OrdinalIgnoreCase)
    {
        "call_mcp_tool",
        "list_resources",
        "read_resource"
    };

    private static readonly string[] MutatingMcpPrefixes =
    [
        "write_",
        "edit_",
        "replace_",
        "insert_",
        "delete_",
        "rename_",
        "safe_delete_",
        "create_",
        "update_",
        "remove_",
        "purge_"
    ];

    private static readonly HashSet<string> MutatingMcpExactNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "ctx_purge",
        "ctx_upgrade"
    };

    private static readonly HashSet<string> SearchTools = new(StringComparer.OrdinalIgnoreCase)
    {
        "grep_search",
        "find_by_name",
        "search_web"
    };

    private readonly StringBuilder _responseBuilder = new();
    private bool _emittedResponding;

    /// <summary>initイベントで通知された作業ディレクトリです。</summary>
    public string? InitCwd { get; private set; }

    /// <summary>resultイベントのstatus文字列です。</summary>
    public string? ResultStatus { get; private set; }

    /// <summary>resultイベントのresponse本文です。</summary>
    public string? ResultResponse { get; private set; }

    /// <summary>resultイベントのstructured_output JSON文字列です。</summary>
    public string? ResultStructuredOutputJson { get; private set; }

    /// <summary>resultイベントを受け取ったかどうかです。</summary>
    public bool HasResult { get; private set; }

    /// <summary>resultイベントの所要秒数です。</summary>
    public double? DurationSeconds { get; private set; }

    /// <summary>DEADLINE_EXCEEDEDまたはprint_timeoutを検出したかどうかです。</summary>
    public bool SawDeadlineExceeded { get; private set; }

    /// <summary>読み取り専用許可リスト外で実行完了（DONE）したツール名一覧です。</summary>
    public List<string> NonReadOnlyToolsExecuted { get; } = [];

    /// <summary>蓄積された応答本文テキストです。</summary>
    public string AccumulatedResponse => _responseBuilder.ToString();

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

            var eventType = GetString(root, "event");
            return eventType switch
            {
                "init" => ParseInit(root),
                "step_update" => ParseStepUpdate(root),
                "result" => ParseResult(root),
                _ => AiFormattedOutput.Empty
            };
        }
        catch (JsonException)
        {
            ParseFailures++;
            return new AiFormattedOutput(
                [new AiEventItem(ProgressKind.Warning, "警告", "Antigravity JSONイベントを解析できませんでした", Truncate(line, 160), false)]);
        }
    }

    /// <inheritdoc />
    public AiFormattedOutput ParseStderr(string line)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            return AiFormattedOutput.Empty;
        }

        if (line.Contains("DEADLINE_EXCEEDED", StringComparison.OrdinalIgnoreCase)
            || line.Contains("print_timeout", StringComparison.OrdinalIgnoreCase))
        {
            SawDeadlineExceeded = true;
            return new AiFormattedOutput(
                [new AiEventItem(ProgressKind.Warning, "タイムアウト", "Antigravity がタイムアウトを報告しました", Truncate(line, 240), false)]);
        }

        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Warning, "標準エラー", "Antigravity 標準エラー", Truncate(line, 240), false)]);
    }

    /// <summary>指定されたツール名が読み取り専用ホワイトリストに含まれるか判定します。</summary>
    public static bool IsAllowedReadOnlyTool(string? toolName) =>
        !string.IsNullOrWhiteSpace(toolName)
        && (AllowedReadOnlyTools.Contains(toolName) || (IsDirectMcpTool(toolName) && !IsMutatingMcpToolName(ExtractMcpLeafName(toolName))));

    /// <summary>MCPツール名が書き込み・破壊的操作を示すか判定します。</summary>
    public static bool IsMutatingMcpToolName(string? mcpToolName)
    {
        if (string.IsNullOrWhiteSpace(mcpToolName))
        {
            return false;
        }

        var leaf = ExtractMcpLeafName(mcpToolName);
        if (MutatingMcpExactNames.Contains(leaf) || MutatingMcpExactNames.Contains(mcpToolName))
        {
            return true;
        }

        return MutatingMcpPrefixes.Any(prefix => leaf.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));
    }

    private static bool IsDirectMcpTool(string? toolName) =>
        !string.IsNullOrWhiteSpace(toolName)
        && (toolName.StartsWith("mcp_", StringComparison.OrdinalIgnoreCase)
            || toolName.Contains(':', StringComparison.Ordinal)
            || toolName.Contains("__", StringComparison.Ordinal));

    private static bool IsMcpTool(string? toolName) =>
        !string.IsNullOrWhiteSpace(toolName)
        && (McpWrapperTools.Contains(toolName) || IsDirectMcpTool(toolName));

    private static string ExtractMcpLeafName(string mcpToolName)
    {
        var colonIndex = mcpToolName.LastIndexOf(':');
        if (colonIndex >= 0 && colonIndex + 1 < mcpToolName.Length)
        {
            return mcpToolName[(colonIndex + 1)..];
        }

        var doubleUnderscore = mcpToolName.LastIndexOf("__", StringComparison.Ordinal);
        if (doubleUnderscore >= 0 && doubleUnderscore + 2 < mcpToolName.Length)
        {
            return mcpToolName[(doubleUnderscore + 2)..];
        }

        return mcpToolName;
    }

    private AiFormattedOutput ParseInit(JsonElement root)
    {
        string? cwd = null;
        if (root.TryGetProperty("init", out var init) && init.ValueKind == JsonValueKind.Object)
        {
            cwd = GetString(init, "cwd");
            InitCwd = cwd;
        }

        return new AiFormattedOutput(
            [new AiEventItem(ProgressKind.Start, "開始", "Antigravity レビューを開始しました", cwd, false)],
            StageUpdate: "init");
    }

    private AiFormattedOutput ParseStepUpdate(JsonElement root)
    {
        if (!root.TryGetProperty("step_update", out var update) || update.ValueKind != JsonValueKind.Object)
        {
            return AiFormattedOutput.Empty;
        }

        var stepType = GetString(update, "step_type");
        var state = GetString(update, "state");

        if (stepType == "user_input")
        {
            return new AiFormattedOutput(
                [new AiEventItem(ProgressKind.Message, "思考中", "入力を受理しました（分析中）", null, false)],
                StageUpdate: "user_input");
        }

        if (stepType == "tool")
        {
            var toolName = GetString(update, "tool_name");
            var displayName = string.IsNullOrWhiteSpace(toolName) ? "unknown" : toolName;
            var detail = ExtractToolDetail(update);
            var stage = $"tool:{displayName}";

            if (string.Equals(state, "ERROR", StringComparison.OrdinalIgnoreCase))
            {
                return new AiFormattedOutput(
                    [new AiEventItem(ProgressKind.Warning, "拒否", $"{displayName}（読み取り専用のため拒否）", detail, false)],
                    StageUpdate: stage);
            }

            if (string.Equals(state, "DONE", StringComparison.OrdinalIgnoreCase))
            {
                if (string.Equals(toolName, "call_mcp_tool", StringComparison.OrdinalIgnoreCase))
                {
                    var mcpToolName = ExtractMcpToolName(update);
                    if (IsMutatingMcpToolName(mcpToolName))
                    {
                        var violation = $"call_mcp_tool:{mcpToolName}";
                        NonReadOnlyToolsExecuted.Add(violation);
                        return new AiFormattedOutput(
                            [new AiEventItem(ProgressKind.Error, "違反", $"許可外MCPツールが実行されました: {mcpToolName}", detail, false)],
                            StageUpdate: stage);
                    }

                    return new AiFormattedOutput(Array.Empty<AiEventItem>(), StageUpdate: stage);
                }

                if (!IsAllowedReadOnlyTool(toolName))
                {
                    NonReadOnlyToolsExecuted.Add(displayName);
                    return new AiFormattedOutput(
                        [new AiEventItem(ProgressKind.Error, "違反", $"許可外ツールが実行されました: {displayName}", detail, false)],
                        StageUpdate: stage);
                }

                // 読み取りカウントの二重計上を避けるため、DONE はステージ更新のみとする。
                return new AiFormattedOutput(Array.Empty<AiEventItem>(), StageUpdate: stage);
            }

            var kind = SearchTools.Contains(displayName)
                ? ProgressKind.Search
                : IsMcpTool(toolName)
                    ? ProgressKind.Tool
                    : IsAllowedReadOnlyTool(toolName)
                        ? ProgressKind.Read
                        : ProgressKind.Tool;
            var phase = kind switch
            {
                ProgressKind.Search => "検索",
                ProgressKind.Read => "読取",
                _ when IsMcpTool(toolName) => "MCP",
                _ => "ツール"
            };
            var countAsTool = string.Equals(state, "ACTIVE", StringComparison.OrdinalIgnoreCase);
            return new AiFormattedOutput(
                [new AiEventItem(kind, phase, displayName, detail, false)],
                StageUpdate: stage,
                CountAsToolCall: countAsTool);
        }

        if (stepType == "agent_response")
        {
            var delta = GetString(update, "text_delta");
            if (!string.IsNullOrEmpty(delta))
            {
                _responseBuilder.Append(delta);
            }

            var events = _emittedResponding
                ? (IReadOnlyList<AiEventItem>)Array.Empty<AiEventItem>()
                : [new AiEventItem(ProgressKind.Message, "応答中", "レビュー結果を生成しています", null, false)];
            _emittedResponding = true;

            return new AiFormattedOutput(
                events,
                AssistantTextChunk: _responseBuilder.Length > 0 ? _responseBuilder.ToString() : null,
                StageUpdate: "responding");
        }

        return AiFormattedOutput.Empty;
    }

    private AiFormattedOutput ParseResult(JsonElement root)
    {
        HasResult = true;
        if (root.TryGetProperty("result", out var result) && result.ValueKind == JsonValueKind.Object)
        {
            ResultStatus = GetString(result, "status");
            ResultResponse = GetString(result, "response");
            if (result.TryGetProperty("structured_output", out var structured)
                && structured.ValueKind is not (JsonValueKind.Null or JsonValueKind.Undefined))
            {
                ResultStructuredOutputJson = structured.GetRawText();
            }

            if (result.TryGetProperty("duration_seconds", out var duration)
                && duration.ValueKind == JsonValueKind.Number
                && duration.TryGetDouble(out var seconds))
            {
                DurationSeconds = seconds;
            }
        }

        var succeeded = string.Equals(ResultStatus, "SUCCESS", StringComparison.OrdinalIgnoreCase)
            && (!string.IsNullOrWhiteSpace(ResultResponse) || !string.IsNullOrWhiteSpace(ResultStructuredOutputJson));
        var summary = succeeded
            ? "Antigravity の応答を受信しました"
            : $"Antigravity の応答が不完全です（status={ResultStatus ?? "unknown"}）";
        var assistantChunk = !string.IsNullOrWhiteSpace(ResultResponse) ? ResultResponse : null;

        // 呼び出し側がホワイトリスト・cwd・JSONスキーマ検証後に最終終端イベントを確定する。
        return new AiFormattedOutput(
            [new AiEventItem(succeeded ? ProgressKind.Message : ProgressKind.Warning, succeeded ? "検証中" : "警告", summary, null, false)],
            AssistantTextChunk: assistantChunk,
            StageUpdate: "result");
    }

    private static string? ExtractMcpToolName(JsonElement update)
    {
        if (!update.TryGetProperty("tool_info", out var info) || info.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        if (!info.TryGetProperty("parameters", out var parameters) || parameters.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        foreach (var key in new[] { "ToolName", "tool_name", "tool" })
        {
            var value = GetString(parameters, key);
            if (!string.IsNullOrWhiteSpace(value))
            {
                return value;
            }
        }

        return null;
    }

    private static string? ExtractToolDetail(JsonElement update)
    {
        if (!update.TryGetProperty("tool_info", out var info) || info.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        if (!info.TryGetProperty("parameters", out var parameters) || parameters.ValueKind != JsonValueKind.Object)
        {
            return null;
        }

        var serverName = GetString(parameters, "ServerName") ?? GetString(parameters, "server_name");
        var mcpToolName = ExtractMcpToolName(update);
        if (!string.IsNullOrWhiteSpace(serverName) && !string.IsNullOrWhiteSpace(mcpToolName))
        {
            return $"{serverName} / {mcpToolName}";
        }
        if (!string.IsNullOrWhiteSpace(mcpToolName))
        {
            return mcpToolName;
        }

        foreach (var key in new[] { "Path", "path", "filePath", "Query", "query", "Pattern", "pattern", "SearchPath", "DirectoryPath", "Uri", "uri" })
        {
            var value = GetString(parameters, key);
            if (!string.IsNullOrWhiteSpace(value))
            {
                return value;
            }
        }

        return null;
    }

    private static string? GetString(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var property)
        && property.ValueKind == JsonValueKind.String
            ? property.GetString()
            : null;

    private static string Truncate(string text, int maxLength) =>
        text.Length <= maxLength ? text : text[..maxLength] + "…";
}
