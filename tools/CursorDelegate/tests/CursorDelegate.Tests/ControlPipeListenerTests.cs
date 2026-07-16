using System.IO.Pipes;
using System.Text;
using CursorDelegate.Cli;
using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>制御Named Pipeの受信処理を検証します。</summary>
public sealed class ControlPipeListenerTests
{
    /// <summary>終了コマンド受信後に終了要求フラグを立てます。</summary>
    [Fact]
    public async Task ExitCommand_SetsExitRequested()
    {
        var pipeName = $"CursorDelegate.Tests.{Guid.NewGuid():N}";
        await using var listener = new ControlPipeListener(pipeName);
        var clientTask = Task.Run(async () =>
        {
            using var client = new NamedPipeClientStream(".", pipeName, PipeDirection.Out);
            await client.ConnectAsync(5000);
            await using var writer = new StreamWriter(client, new UTF8Encoding(false)) { AutoFlush = true };
            await writer.WriteLineAsync(ControlProtocol.SerializeExitCommand());
        });

        await clientTask;
        await WaitForConditionAsync(() => listener.ExitRequested, TimeSpan.FromSeconds(5));

        Assert.True(listener.ExitRequested);
    }

    private static async Task WaitForConditionAsync(Func<bool> condition, TimeSpan timeout)
    {
        var started = DateTime.UtcNow;
        while (!condition())
        {
            if (DateTime.UtcNow - started > timeout)
            {
                throw new TimeoutException("条件を満たすまでにタイムアウトしました。");
            }

            await Task.Delay(25);
        }
    }
}
