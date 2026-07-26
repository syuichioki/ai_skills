using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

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
}
