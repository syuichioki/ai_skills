using System.IO.Pipes;
using System.Text;
using CursorDelegate.Shared;

namespace CursorDelegate.Cli;

/// <summary>ビューアからの制御コマンドを受信します。</summary>
public sealed class ControlPipeListener : IAsyncDisposable
{
    private readonly CancellationTokenSource _cancellation = new();
    private readonly CancellationTokenSource _exitCancellation = new();
    private readonly Task _serverTask;
    private readonly object _gate = new();
    private bool _exitRequested;

    /// <summary>制御Named Pipeサーバーを開始します。</summary>
    public ControlPipeListener(string pipeName)
    {
        PipeName = pipeName;
        _serverTask = Task.Run(RunServerAsync);
    }

    /// <summary>ビューア接続に使うPipe名です。</summary>
    public string PipeName { get; }

    /// <summary>終了コマンドを受信したかどうかです。</summary>
    public bool ExitRequested
    {
        get
        {
            lock (_gate)
            {
                return _exitRequested;
            }
        }
    }

    /// <summary>終了コマンド受信時にキャンセルされるトークンです。</summary>
    public CancellationToken ExitToken => _exitCancellation.Token;

    /// <inheritdoc />
    public async ValueTask DisposeAsync()
    {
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
        _exitCancellation.Dispose();
    }

    private async Task RunServerAsync()
    {
        while (!_cancellation.IsCancellationRequested)
        {
            await using var server = new NamedPipeServerStream(PipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
            try
            {
                await server.WaitForConnectionAsync(_cancellation.Token).ConfigureAwait(false);
                using var reader = new StreamReader(server, new UTF8Encoding(false), leaveOpen: true);
                string? line;
                while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) is not null)
                {
                    if (!ControlProtocol.TryParseExitCommand(line))
                    {
                        continue;
                    }

                    RequestExit();
                    return;
                }
            }
            catch (IOException)
            {
                // 切断された接続は無視して次の接続を待ちます。
            }
            catch (OperationCanceledException) when (_cancellation.IsCancellationRequested)
            {
                return;
            }
        }
    }

    private void RequestExit()
    {
        lock (_gate)
        {
            if (_exitRequested)
            {
                return;
            }

            _exitRequested = true;
        }

        _exitCancellation.Cancel();
    }
}
