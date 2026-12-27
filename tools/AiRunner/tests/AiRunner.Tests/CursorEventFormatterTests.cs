using AiRunner.Shared;
using Xunit;

namespace AiRunner.Tests;

/// <summary>Cursor JSONLから安全な進捗イベントを生成する処理を検証します。</summary>
public sealed class CursorEventFormatterTests
{
    /// <summary>確認済みのツール呼出しを検索・読取・編集・テストへ分類します。</summary>
    [Theory]
    [InlineData("globToolCall", "{\"globPattern\":\"*.sln\"}", ProgressKind.Search)]
    [InlineData("readFileToolCall", "{\"path\":\"App.xaml\"}", ProgressKind.Read)]
    [InlineData("editFileToolCall", "{\"path\":\"App.xaml\"}", ProgressKind.Edit)]
    [InlineData("shellToolCall", "{\"command\":\"dotnet test\"}", ProgressKind.Test)]
    public void ParseStdout_ClassifiesObservedToolCalls(string toolName, string arguments, ProgressKind expected)
    {
        var state = new CursorRunState();
        var events = CursorEventFormatter.ParseStdout($"{{\"type\":\"tool_call\",\"subtype\":\"started\",\"tool_call\":{{\"{toolName}\":{{\"args\":{arguments}}}}}}}", state, false);

        var item = Assert.Single(events);
        Assert.Equal(expected, item.Kind);
    }

    /// <summary>内部思考は表示対象へ含めません。</summary>
    [Fact]
    public void ParseStdout_HidesThinking()
    {
        var events = CursorEventFormatter.ParseStdout("{\"type\":\"thinking\",\"text\":\"internal\"}", new CursorRunState(), false);

        Assert.Empty(events);
    }

    /// <summary>壊れたJSONは処理を中断せず警告として返します。</summary>
    [Fact]
    public void ParseStdout_ReturnsWarningForMalformedJson()
    {
        var state = new CursorRunState();
        var item = Assert.Single(CursorEventFormatter.ParseStdout("{invalid", state, false));

        Assert.Equal(ProgressKind.Warning, item.Kind);
        Assert.Equal(1, state.ParseFailures);
    }

    /// <summary>最終assistantメッセージと成功resultを集約します。</summary>
    [Fact]
    public void ParseStdout_StoresFinalMessageAndTerminalResult()
    {
        var state = new CursorRunState();
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"完了しました\"}]}}", state, false);
        var item = Assert.Single(CursorEventFormatter.ParseStdout("{\"type\":\"result\",\"subtype\":\"success\",\"result\":\"実装が完了しました\"}", state, false));

        Assert.Equal("完了しました", state.FinalMessage);
        Assert.Equal("実装が完了しました", state.FinalResult);
        Assert.True(item.IsTerminal);
        Assert.Equal(ProgressKind.Completed, item.Kind);
    }

    /// <summary>未知イベントは詳細表示指定時だけ汎用イベントとして残します。</summary>
    [Fact]
    public void ParseStdout_OnlyEmitsUnknownEventsInVerboseMode()
    {
        var state = new CursorRunState();

        Assert.Empty(CursorEventFormatter.ParseStdout("{\"type\":\"future_event\"}", state, false));
        Assert.Equal(ProgressKind.Tool, Assert.Single(CursorEventFormatter.ParseStdout("{\"type\":\"future_event\"}", state, true)).Kind);
    }

    /// <summary>assistant行から日本語チャンクをそのまま取り出します。</summary>
    [Fact]
    public void TryExtractAssistantTextChunk_PreservesJapaneseText()
    {
        var chunk = CursorEventFormatter.TryExtractAssistantTextChunk("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"実\"}]}}");

        Assert.Equal("実", chunk);
    }

    /// <summary>assistant行から空白をそのまま取り出します。</summary>
    [Fact]
    public void TryExtractAssistantTextChunk_PreservesWhitespace()
    {
        var chunk = CursorEventFormatter.TryExtractAssistantTextChunk("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"  hello  \"}]}}");

        Assert.Equal("  hello  ", chunk);
    }

    /// <summary>assistant行から改行をそのまま取り出します。</summary>
    [Fact]
    public void TryExtractAssistantTextChunk_PreservesNewlines()
    {
        var chunk = CursorEventFormatter.TryExtractAssistantTextChunk("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"line1\\nline2\"}]}}");

        Assert.Equal("line1\nline2", chunk);
    }

    /// <summary>assistant以外の行はチャンクを返しません。</summary>
    [Fact]
    public void TryExtractAssistantTextChunk_ReturnsNullForNonAssistant()
    {
        Assert.Null(CursorEventFormatter.TryExtractAssistantTextChunk("{\"type\":\"thinking\",\"text\":\"internal\"}"));
    }

    /// <summary>stream-partial-outputのデルタ＋重複まとめ行＋tool_call＋連結resultを正しくターン分離します。</summary>
    [Fact]
    public void ParseStdout_SeparatesPartialAssistantTurnsAcrossToolCalls()
    {
        var state = new CursorRunState();
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"Serena \"}]},\"timestamp_ms\":1}", state, false);
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"を確認します。\"}]},\"timestamp_ms\":2}", state, false);
        // ターン末尾の重複まとめ行（timestamp_ms あり）は二重追記されない
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"Serena を確認します。\"}]},\"timestamp_ms\":3}", state, false);
        CursorEventFormatter.ParseStdout("{\"type\":\"tool_call\",\"subtype\":\"started\",\"tool_call\":{\"readToolCall\":{\"args\":{\"path\":\"README.md\"}}}}", state, false);
        Assert.Null(state.LastAssistantTurnAfterTools);

        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"{\\\"summary\\\":\\\"ok\\\"\"}]},\"timestamp_ms\":4}", state, false);
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\",\\\"findings\\\":[]}\"}]},\"timestamp_ms\":5}", state, false);
        // ターン末尾のまとめ行（timestamp_ms なし）
        CursorEventFormatter.ParseStdout("{\"type\":\"assistant\",\"message\":{\"content\":[{\"text\":\"{\\\"summary\\\":\\\"ok\\\",\\\"findings\\\":[]}\"}]}}", state, false);
        CursorEventFormatter.ParseStdout("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"Serena を確認します。{\\\"summary\\\":\\\"ok\\\",\\\"findings\\\":[]}\"}", state, false);

        Assert.True(state.HasResult);
        Assert.True(state.ResultIsSuccess);
        Assert.False(state.ResultIsError);
        Assert.Equal(2, state.AssistantTurns.Count);
        Assert.Equal("Serena を確認します。", state.AssistantTurns[0]);
        Assert.Equal("{\"summary\":\"ok\",\"findings\":[]}", state.LastAssistantTurnAfterTools);
        Assert.Equal("{\"summary\":\"ok\",\"findings\":[]}", state.FinalMessage);
    }

    /// <summary>is_error=true の result イベントをエラー扱いします。</summary>
    [Fact]
    public void ParseStdout_TreatsIsErrorResultAsFailure()
    {
        var state = new CursorRunState();
        var item = Assert.Single(CursorEventFormatter.ParseStdout("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":true,\"result\":\"boom\"}", state, false));

        Assert.True(state.HasResult);
        Assert.False(state.ResultIsSuccess);
        Assert.True(state.ResultIsError);
        Assert.Equal(ProgressKind.Failed, item.Kind);
    }

    /// <summary>Cursor CLI 2026.12系の tool_call.function 形式（glob/grep/use_tool）を分類・命名します。</summary>
    [Theory]
    [InlineData("glob", "{\\\"target_directory\\\":\\\"C:\\\\repo\\\"}", ProgressKind.Search, "glob")]
    [InlineData("grep", "{\\\"pattern\\\":\\\"foo\\\"}", ProgressKind.Search, "grep")]
    [InlineData("use_tool", "{\\\"tool_name\\\":\\\"context-mode__ctx_execute\\\",\\\"tool_input\\\":{}}", ProgressKind.Execute, "context-mode__ctx_execute")]
    public void ParseStdout_ClassifiesFunctionToolCalls(string fnName, string argsJson, ProgressKind expectedKind, string expectedSummary)
    {
        var state = new CursorRunState();
        var line = $"{{\"type\":\"tool_call\",\"subtype\":\"started\",\"tool_call\":{{\"function\":{{\"name\":\"{fnName}\",\"arguments\":\"{argsJson}\"}}}}}}";
        var item = Assert.Single(CursorEventFormatter.ParseStdout(line, state, false));

        Assert.Equal(expectedKind, item.Kind);
        Assert.Equal(expectedSummary, item.Summary);
    }
}
