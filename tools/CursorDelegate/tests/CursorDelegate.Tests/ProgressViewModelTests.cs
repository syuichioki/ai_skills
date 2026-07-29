using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using CursorDelegate.Cli;
using CursorDelegate.Progress;
using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>進捗ビューアの表示状態を検証します。</summary>
public sealed class ProgressViewModelTests
{
    /// <summary>アシスタント本文を上書きし、成功完了後にコピー可能状態へ遷移します。</summary>
    [Fact]
    public void ApplyAssistantText_OverwritesTextAndEnablesCopyAfterFinal()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Completed, "完了", "正常終了", null, true));

        viewModel.ApplyAssistantText(new AssistantTextUpdate("実", false));
        viewModel.ApplyAssistantText(new AssistantTextUpdate("実装", false));

        Assert.Equal("実装", viewModel.AssistantText);
        Assert.Equal("実装", viewModel.AssistantDisplayText);
        Assert.Equal("実装", viewModel.AssistantPreviewText);
        Assert.True(viewModel.HasAssistantText);
        Assert.False(viewModel.ShowCopyButton);

        viewModel.ApplyAssistantText(new AssistantTextUpdate(string.Empty, true));

        Assert.True(viewModel.AssistantTextCompleted);
        Assert.True(viewModel.ShowCopyButton);
        Assert.True(viewModel.IsCompletionBlinking);
        Assert.Equal(TerminalKind.Completed, viewModel.TerminalKind);
    }

    /// <summary>失敗終端では完了点滅せず異常完了として保持します。</summary>
    [Fact]
    public void ApplyEvent_FailedTerminal_DoesNotBlinkOnFinalAssistantText()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Failed, "失敗", "Cursorプロセスが失敗しました", "終了コード: 1", true));
        viewModel.ApplyAssistantText(new AssistantTextUpdate("報告", true));

        Assert.Equal(TerminalKind.Failed, viewModel.TerminalKind);
        Assert.True(viewModel.IsTerminal);
        Assert.True(viewModel.IsAbnormalTerminal);
        Assert.True(viewModel.AssistantTextCompleted);
        Assert.False(viewModel.IsCompletionBlinking);
    }

    /// <summary>キャンセル終端も異常完了として扱います。</summary>
    [Fact]
    public void ApplyEvent_CancelledTerminal_MarksAbnormal()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Cancelled, "キャンセル", "トレイからキャンセル", null, true));

        Assert.Equal(TerminalKind.Cancelled, viewModel.TerminalKind);
        Assert.True(viewModel.IsAbnormalTerminal);
    }

    /// <summary>未終端時のローカル異常検知は Failed へ遷移します。</summary>
    [Fact]
    public void ApplyAbnormalFailure_WhenNotTerminal_MarksFailed()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyAbnormalFailure("失敗", "delegate-error.txt を検出しました", "boom");

        Assert.True(viewModel.IsTerminal);
        Assert.Equal(TerminalKind.Failed, viewModel.TerminalKind);
        Assert.Equal("失敗", viewModel.Status);
        Assert.Equal("delegate-error.txt を検出しました", viewModel.CurrentSummary);
        Assert.Equal("boom", viewModel.Detail);
        Assert.True(viewModel.AssistantTextCompleted);
        Assert.False(viewModel.IsCompletionBlinking);
    }

    /// <summary>既に失敗終端なら詳細だけ更新します。</summary>
    [Fact]
    public void ApplyAbnormalFailure_WhenAlreadyFailed_UpdatesDetailOnly()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Failed, "失敗", "既存の失敗", "old", true));
        viewModel.ApplyAbnormalFailure("失敗", "delegate-error.txt を検出しました", "new detail");

        Assert.Equal(TerminalKind.Failed, viewModel.TerminalKind);
        Assert.Equal("既存の失敗", viewModel.CurrentSummary);
        Assert.Equal("new detail", viewModel.Detail);
    }

    /// <summary>成功終端後の異常検知は無視します。</summary>
    [Fact]
    public void ApplyAbnormalFailure_WhenCompleted_DoesNotOverride()
    {
        var viewModel = new ProgressViewModel();
        viewModel.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Completed, "完了", "正常終了", null, true));
        viewModel.ApplyAbnormalFailure("失敗", "delegate-error.txt を検出しました", "should ignore");

        Assert.Equal(TerminalKind.Completed, viewModel.TerminalKind);
        Assert.Equal("正常終了", viewModel.CurrentSummary);
        Assert.Equal(string.Empty, viewModel.Detail);
    }

    /// <summary>スナップショット復元時に終端種別も復元します。</summary>
    [Fact]
    public void ApplySnapshot_RestoresTerminalKind()
    {
        var viewModel = new ProgressViewModel();
        var failed = new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Failed, "失敗", "失敗しました", "detail", true);
        var snapshot = new ProgressSnapshot(failed, 0, 0, [failed], "最終報告", true);

        viewModel.ApplySnapshot(snapshot);

        Assert.Equal(TerminalKind.Failed, viewModel.TerminalKind);
        Assert.True(viewModel.IsAbnormalTerminal);
        Assert.False(viewModel.IsCompletionBlinking);
    }

    /// <summary>最新イベントはCurrentSummaryへ反映し、直前イベントだけをTimelineへ移します。</summary>
    [Fact]
    public void ApplyEvent_UpdatesSummaryWithoutAssistantText()
    {
        var viewModel = new ProgressViewModel();
        var firstEvent = new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Read, "読取", "App.xaml を読みました", "App.xaml", false);
        var secondEvent = new ProgressEvent(1, 2, DateTimeOffset.UtcNow, ProgressKind.Edit, "編集", "App.xaml を編集しました", "App.xaml", false);

        viewModel.ApplyEvent(firstEvent);

        Assert.Equal("App.xaml を読みました", viewModel.CurrentSummary);
        Assert.Equal("App.xaml", viewModel.Detail);
        Assert.Empty(viewModel.Timeline);

        viewModel.ApplyEvent(secondEvent);

        Assert.Equal("App.xaml を編集しました", viewModel.CurrentSummary);
        Assert.Single(viewModel.Timeline);
        Assert.Contains("App.xaml を読みました", viewModel.Timeline[0]);
        Assert.DoesNotContain("App.xaml を編集しました", viewModel.Timeline[0]);
        Assert.Equal("Cursorの説明を待っています", viewModel.AssistantDisplayText);
    }

    /// <summary>スナップショットからアシスタント本文と完了状態を復元します。</summary>
    [Fact]
    public void ApplySnapshot_RestoresAssistantState()
    {
        var viewModel = new ProgressViewModel();
        var progressEvent = new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Start, "開始", "開始しました", null, false);
        var snapshot = new ProgressSnapshot(progressEvent, 0, 0, [progressEvent], "最終報告", true);

        viewModel.ApplySnapshot(snapshot);

        Assert.Equal("最終報告", viewModel.AssistantText);
        Assert.Equal("最終報告", viewModel.AssistantDisplayText);
        Assert.True(viewModel.AssistantTextCompleted);
        Assert.True(viewModel.ShowCopyButton);
        Assert.Equal("開始しました", viewModel.CurrentSummary);
        Assert.Empty(viewModel.Timeline);
    }

    /// <summary>プレビューは最新約160文字を保持します。</summary>
    [Fact]
    public void ApplyAssistantText_BuildsLatestContentPreview()
    {
        var viewModel = new ProgressViewModel();
        var prefix = new string('a', 170);
        var suffix = "最新の内容";

        viewModel.ApplyAssistantText(new AssistantTextUpdate(prefix + suffix, false));

        Assert.EndsWith(suffix, viewModel.AssistantPreviewText);
        Assert.True(viewModel.AssistantPreviewText.Length <= 160);
    }
}

/// <summary>進捗プロトコルのシリアライズ互換性を検証します。</summary>
public sealed class ProgressProtocolTests
{
    /// <summary>assistantTextメッセージをシリアライズできます。</summary>
    [Fact]
    public void Serialize_AssistantTextMessage_UsesAssistantTextProperty()
    {
        var message = new ProgressWireMessage("assistantText", null, null, new AssistantTextUpdate("chunk", false));

        var json = JsonSerializer.Serialize(message, ProgressProtocol.JsonOptions);

        Assert.Contains("\"messageType\":\"assistantText\"", json);
        Assert.Contains("\"assistantText\":{\"text\":\"chunk\",\"isFinal\":false}", json);
    }

    /// <summary>旧CLIのスナップショットは欠損フィールドを空として扱えます。</summary>
    [Fact]
    public void Deserialize_LegacySnapshot_DefaultsAssistantFields()
    {
        const string json = "{\"messageType\":\"snapshot\",\"snapshot\":{\"current\":null,\"readCount\":0,\"changedCount\":0,\"recentEvents\":[]}}";

        var message = JsonSerializer.Deserialize<ProgressWireMessage>(json, ProgressProtocol.JsonOptions);

        Assert.NotNull(message?.Snapshot);
        Assert.Equal(string.Empty, message.Snapshot.AssistantText);
        Assert.False(message.Snapshot.AssistantTextCompleted);
    }
}

/// <summary>Named Pipe publisherのsnapshotと増分配信の境界を検証します。</summary>
public sealed class ProgressPipePublisherTests
{
    /// <summary>snapshotには最新のassistant本文だけを保持し、新しい本文だけを送ります。</summary>
    [Fact]
    public async Task Publisher_OverwritesAssistantTextInSnapshot()
    {
        var pipeName = $"CursorDelegate.Tests.{Guid.NewGuid():N}";
        await using var publisher = new ProgressPipePublisher(pipeName);
        publisher.PublishAssistantText(new AssistantTextUpdate("既存", false));
        publisher.PublishAssistantText(new AssistantTextUpdate("最新", false));

        await using var client = new NamedPipeClientStream(".", pipeName, PipeDirection.In, PipeOptions.Asynchronous);
        using var connectTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await client.ConnectAsync(connectTimeout.Token);
        using var reader = new StreamReader(client, new UTF8Encoding(false));

        var snapshot = JsonSerializer.Deserialize<ProgressWireMessage>(await reader.ReadLineAsync(connectTimeout.Token) ?? string.Empty, ProgressProtocol.JsonOptions);
        Assert.Equal("最新", snapshot?.Snapshot?.AssistantText);

        publisher.PublishAssistantText(new AssistantTextUpdate("追加", false));
        var update = JsonSerializer.Deserialize<ProgressWireMessage>(await reader.ReadLineAsync(connectTimeout.Token) ?? string.Empty, ProgressProtocol.JsonOptions);

        Assert.Equal("assistantText", update?.MessageType);
        Assert.Equal("追加", update?.AssistantText?.Text);
    }
}
