using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using CursorDelegate.Shared;

namespace CursorDelegate.Cli;

/// <summary>CLIの進捗を任意接続のWPFビューアへ一方向に配信します。</summary>
public sealed class ProgressPipePublisher : IAsyncDisposable
{
    private readonly Channel<ProgressEvent> _events = Channel.CreateUnbounded<ProgressEvent>();
    private readonly CancellationTokenSource _cancellation = new();
    private readonly List<ProgressEvent> _history = [];
    private readonly object _gate = new();
    private readonly Task _serverTask;
    private ProgressEvent? _current;
    private int _readCount;
    private int _changedCount;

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
        }
        _events.Writer.TryWrite(progressEvent);
    }

    /// <inheritdoc />
    public async ValueTask DisposeAsync()
    {
        _events.Writer.TryComplete();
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
                await WriteWireMessageAsync(writer, new ProgressWireMessage("snapshot", null, CreateSnapshot())).ConfigureAwait(false);
                while (await _events.Reader.WaitToReadAsync(_cancellation.Token).ConfigureAwait(false))
                {
                    while (_events.Reader.TryRead(out var progressEvent))
                    {
                        await WriteWireMessageAsync(writer, new ProgressWireMessage("event", progressEvent, null)).ConfigureAwait(false);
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

    private ProgressSnapshot CreateSnapshot()
    {
        lock (_gate)
        {
            return new ProgressSnapshot(_current, _readCount, _changedCount, _history.ToArray());
        }
    }

    private static Task WriteWireMessageAsync(StreamWriter writer, ProgressWireMessage message) =>
        writer.WriteLineAsync(JsonSerializer.Serialize(message, ProgressProtocol.JsonOptions));
}
