using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>制御パイプのコマンド形式を検証します。</summary>
public sealed class ControlProtocolTests
{
    /// <summary>JSON形式の終了コマンドを認識します。</summary>
    [Fact]
    public void TryParseExitCommand_AcceptsJsonPayload()
    {
        Assert.True(ControlProtocol.TryParseExitCommand(ControlProtocol.SerializeExitCommand()));
    }

    /// <summary>行ベースの終了コマンドを認識します。</summary>
    [Fact]
    public void TryParseExitCommand_AcceptsPlainExitLine()
    {
        Assert.True(ControlProtocol.TryParseExitCommand("exit"));
    }

    /// <summary>未知コマンドは無視対象です。</summary>
    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("{\"command\":\"pause\"}")]
    [InlineData("pause")]
    public void TryParseExitCommand_RejectsUnknownPayload(string? line)
    {
        Assert.False(ControlProtocol.TryParseExitCommand(line));
    }
}
