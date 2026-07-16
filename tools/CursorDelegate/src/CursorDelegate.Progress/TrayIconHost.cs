using System.Drawing;
using System.IO;
using System.IO.Pipes;
using System.Text;
using CursorDelegate.Shared;

namespace CursorDelegate.Progress;

/// <summary>タスクトレイ表示とメニュー操作を管理します。</summary>
public sealed class TrayIconHost : IDisposable
{
    private readonly NotifyIcon _notifyIcon;
    private readonly ToolStripMenuItem _openMenuItem;
    private readonly ToolStripMenuItem _exitMenuItem;
    private bool _disposed;

    /// <summary>トレイアイコンを初期化します。</summary>
    public TrayIconHost()
    {
        _openMenuItem = new ToolStripMenuItem("開く");
        _exitMenuItem = new ToolStripMenuItem("終了");
        var menu = new ContextMenuStrip();
        menu.Items.Add(_openMenuItem);
        menu.Items.Add(_exitMenuItem);
        _notifyIcon = new NotifyIcon
        {
            Icon = SystemIcons.Application,
            Text = "Cursor Implementation Agent",
            Visible = true,
            ContextMenuStrip = menu
        };
    }

    /// <summary>トレイをダブルクリックしたときに発火します。</summary>
    public event EventHandler? OpenRequested;

    /// <summary>終了メニューが承認されたときに発火します。</summary>
    public event EventHandler? ExitConfirmed;

    /// <summary>イベントハンドラを接続します。</summary>
    public void WireUp()
    {
        _notifyIcon.DoubleClick += (_, _) => OpenRequested?.Invoke(this, EventArgs.Empty);
        _openMenuItem.Click += (_, _) => OpenRequested?.Invoke(this, EventArgs.Empty);
        _exitMenuItem.Click += (_, _) =>
        {
            var result = System.Windows.Forms.MessageBox.Show(
                "Cursorの実行を停止して進捗ビューアを終了しますか？",
                "Cursor Progress",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question,
                MessageBoxDefaultButton.Button2);
            if (result == DialogResult.Yes)
            {
                ExitConfirmed?.Invoke(this, EventArgs.Empty);
            }
        };
    }

    /// <inheritdoc />
    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _notifyIcon.Visible = false;
        _notifyIcon.Dispose();
        _openMenuItem.Dispose();
        _exitMenuItem.Dispose();
    }
}

/// <summary>ビューアからCLIへ終了コマンドを送信します。</summary>
public static class ControlPipeClient
{
    /// <summary>終了コマンドを送信します。</summary>
    public static async Task SendExitCommandAsync(string controlPipeName)
    {
        using var client = new NamedPipeClientStream(".", controlPipeName, PipeDirection.Out, PipeOptions.Asynchronous);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await client.ConnectAsync(timeout.Token).ConfigureAwait(false);
        await using var writer = new StreamWriter(client, new UTF8Encoding(false)) { AutoFlush = true };
        await writer.WriteLineAsync(ControlProtocol.SerializeExitCommand()).ConfigureAwait(false);
    }
}
