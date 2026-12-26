using System.Drawing;
using System.IO;
using System.IO.Pipes;
using System.Text;
using AiRunner.Shared;

namespace AiRunner.Progress;

/// <summary>タスクトレイ表示とメニュー操作を管理します。</summary>
public sealed class TrayIconHost : IDisposable
{
    private const int MaxNotifyIconTextLength = 63;

    private readonly string _displayTitle;
    private readonly NotifyIcon _notifyIcon;
    private readonly Icon? _ownedIcon;
    private readonly ToolStripMenuItem _openMenuItem;
    private readonly ToolStripMenuItem _exitMenuItem;
    private bool _disposed;

    /// <summary>トレイアイコンを初期化します。</summary>
    public TrayIconHost(string displayTitle = ProgressViewerOptions.DefaultTitle)
    {
        _displayTitle = string.IsNullOrWhiteSpace(displayTitle) ? ProgressViewerOptions.DefaultTitle : displayTitle;
        _openMenuItem = new ToolStripMenuItem("開く");
        _exitMenuItem = new ToolStripMenuItem("終了");
        var menu = new ContextMenuStrip();
        menu.Items.Add(_openMenuItem);
        menu.Items.Add(_exitMenuItem);
        // Windows NotifyIcon.Text は 63 文字を超える値で ArgumentOutOfRangeException になる。
        var tooltip = _displayTitle.Length <= MaxNotifyIconTextLength
            ? _displayTitle
            : _displayTitle[..MaxNotifyIconTextLength];
        var icon = LoadTrayIcon(out var ownsIcon);
        if (ownsIcon)
        {
            _ownedIcon = icon;
        }
        _notifyIcon = new NotifyIcon
        {
            Icon = icon,
            Text = tooltip,
            Visible = true,
            ContextMenuStrip = menu
        };
    }

    /// <summary>埋め込みカスタムアイコンをトレイサイズに最適化して読み込みます。</summary>
    public static Icon LoadTrayIcon(out bool ownsIcon)
    {
        const string resourceName = "AiRunner.Progress.Assets.ai-runner.ico";
        using var resourceStream = typeof(TrayIconHost).Assembly.GetManifestResourceStream(resourceName);
        if (resourceStream is not null)
        {
            using var memory = new MemoryStream();
            resourceStream.CopyTo(memory);
            memory.Position = 0;
            ownsIcon = true;
            return new Icon(memory, SystemInformation.SmallIconSize);
        }

        ownsIcon = false;
        return SystemIcons.Application;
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
                $"{_displayTitle} の実行を停止して進捗ビューアを終了しますか？",
                _displayTitle,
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
        _ownedIcon?.Dispose();
        _openMenuItem.Dispose();
        _exitMenuItem.Dispose();
    }
}

/// <summary>ビューアからCLIへ制御コマンドを送信します。</summary>
public static class ControlPipeClient
{
    /// <summary>終了コマンドを送信します。</summary>
    public static Task SendExitCommandAsync(string controlPipeName) =>
        SendCommandAsync(controlPipeName, ControlProtocol.SerializeExitCommand());

    /// <summary>認証完了コマンドを送信します。</summary>
    public static Task SendAuthCompletedAsync(string controlPipeName) =>
        SendCommandAsync(controlPipeName, ControlProtocol.SerializeAuthCompletedCommand());

    private static async Task SendCommandAsync(string controlPipeName, string payload)
    {
        using var client = new NamedPipeClientStream(".", controlPipeName, PipeDirection.Out, PipeOptions.Asynchronous);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await client.ConnectAsync(timeout.Token).ConfigureAwait(false);
        await using var writer = new StreamWriter(client, new UTF8Encoding(false)) { AutoFlush = true };
        await writer.WriteLineAsync(payload).ConfigureAwait(false);
    }
}
