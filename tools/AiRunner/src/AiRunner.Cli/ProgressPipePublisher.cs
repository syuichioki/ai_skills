using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using AiRunner.Shared;

namespace AiRunner.Cli;

/// <summary>CLIの進捗を任意接続のWPFビューアへ一方向に配信します。</summary>
public sealed class ProgressPipePublisher : IAsyncDisposable
{
    private readonly Channel<QueuedMessage> _messages = Channel.CreateUnbounded<QueuedMessage>();
    private readonly CancellationTokenSource _cancellation = new();
    private readonly List<ProgressEvent> _history = [];
    private readonly object _gate = new();
    private readonly Task _serverTask;
    private ProgressEvent? _current;
    private int _readCount;
    private int _changedCount;
    private string _assistantText = string.Empty;
    private bool _assistantTextCompleted;
    private AuthPromptInfo? _authPrompt;
    private long _stateVersion;
    private long _deliveredVersion;

    /// <summary>新しいNamed Pipeサーバーを開始します。</summary>
    public ProgressPipePublisher(string pipeName)
    {
        PipeName = pipeName;
        _serverTask = Task.Run(RunServerAsync);
    }

    /// <summary>ビューア接続に使うPipe名です。</summary>
    public string PipeName { get; }

    /// <summary>進捗を記録し、接続済みビューアへ非同期配信します。</summary>
    public void Publish(ProgressEvent progressEvent)
    {
        lock (_gate)
        {
            _current = progressEvent;
            if (progressEvent.Kind == ProgressKind.Read)
            {
                _readCount++;
            }
            else if (progressEvent.Kind is ProgressKind.Edit or ProgressKind.Write)
            {
                _changedCount++;
            }
            _history.Add(progressEvent);
            if (_history.Count > 200)
            {
                _history.RemoveAt(0);
            }
            _messages.Writer.TryWrite(new QueuedMessage(++_stateVersion, new ProgressWireMessage("event", progressEvent, null)));
        }
    }

    /// <summary>最新のアシスタント本文を記録し、接続済みビューアへ非同期配信します。</summary>
    public void PublishAssistantText(AssistantTextUpdate update)
    {
        lock (_gate)
        {
            if (!string.IsNullOrEmpty(update.Text))
            {
                _assistantText = update.Text;
            }
            if (update.IsFinal)
            {
                _assistantTextCompleted = true;
            }
            _messages.Writer.TryWrite(new QueuedMessage(++_stateVersion, new ProgressWireMessage("assistantText", null, null, update)));
        }
    }

    /// <summary>認証要求を記録し、接続済みビューアへ非同期配信します。</summary>
    public void PublishAuthPrompt(AuthPromptInfo authPrompt)
    {
        lock (_gate)
        {
            _authPrompt = authPrompt;
            _messages.Writer.TryWrite(new QueuedMessage(++_stateVersion, new ProgressWireMessage("authPrompt", null, null, null, authPrompt)));
        }
    }

    /// <summary>認証要求をクリアし、接続済みビューアへ非同期配信します。</summary>
    public void ClearAuthPrompt()
    {
        lock (_gate)
        {
            _authPrompt = null;
            if (_current is { IsTerminal: true })
            {
                _current = null;
            }
            _messages.Writer.TryWrite(new QueuedMessage(++_stateVersion, new ProgressWireMessage("authCleared", null, null)));
        }
    }

    /// <summary>現在までに積まれた全メッセージが接続先ビューアへ送信されるまで最大指定時間待機します。</summary>
    public async Task WaitForDeliveryAsync(TimeSpan timeout)
    {
        long targetVersion;
        lock (_gate)
        {
            targetVersion = _stateVersion;
        }
        if (targetVersion == 0)
        {
            return;
        }

        var deadline = DateTimeOffset.UtcNow + timeout;
        while (DateTimeOffset.UtcNow < deadline)
        {
            if (Volatile.Read(ref _deliveredVersion) >= targetVersion)
            {
                return;
            }
            await Task.Delay(50).ConfigureAwait(false);
        }
    }

    /// <inheritdoc />
    public async ValueTask DisposeAsync()
    {
        _messages.Writer.TryComplete();
        _cancellation.Cancel();
        try
        {
            await _serverTask.ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // 終了時のNamed Pipe待機は通常のキャンセルとして扱います。
        }
        _cancellation.Dispose();
    }

    private async Task RunServerAsync()
    {
        while (!_cancellation.IsCancellationRequested)
        {
            await using var server = new NamedPipeServerStream(PipeName, PipeDirection.Out, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
            try
            {
                await server.WaitForConnectionAsync(_cancellation.Token).ConfigureAwait(false);
                await using var writer = new StreamWriter(server, new UTF8Encoding(false), leaveOpen: true) { AutoFlush = true };
                var snapshot = CreateSnapshot(out var snapshotVersion);
                await WriteWireMessageAsync(writer, new ProgressWireMessage("snapshot", null, snapshot)).ConfigureAwait(false);
                MarkDelivered(snapshotVersion);
                while (await _messages.Reader.WaitToReadAsync(_cancellation.Token).ConfigureAwait(false))
                {
                    while (_messages.Reader.TryRead(out var queuedMessage))
                    {
                        // snapshotに含まれる過去の更新は再送せず、snapshot後の更新だけ送ります。
                        if (queuedMessage.Version <= snapshotVersion) { continue; }
                        await WriteWireMessageAsync(writer, queuedMessage.Message).ConfigureAwait(false);
                        MarkDelivered(queuedMessage.Version);
                    }
                }
                return;
            }
            catch (IOException)
            {
                // 閉じたビューアはCLIに影響させず、次の接続を待ちます。
            }
        }
    }

    private void MarkDelivered(long version)
    {
        long current;
        while (version > (current = Volatile.Read(ref _deliveredVersion)))
        {
            if (Interlocked.CompareExchange(ref _deliveredVersion, version, current) == current)
            {
                break;
            }
        }
    }

    private ProgressSnapshot CreateSnapshot(out long version)
    {
        lock (_gate)
        {
            version = _stateVersion;
            return new ProgressSnapshot(_current, _readCount, _changedCount, _history.ToArray(), _assistantText, _assistantTextCompleted, _authPrompt);
        }
    }

    private static Task WriteWireMessageAsync(StreamWriter writer, ProgressWireMessage message) =>
        writer.WriteLineAsync(JsonSerializer.Serialize(message, ProgressProtocol.JsonOptions));

    private sealed record QueuedMessage(long Version, ProgressWireMessage Message);
}
