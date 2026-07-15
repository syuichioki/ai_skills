using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using CursorDelegate.Shared;

namespace CursorDelegate.Progress;

/// <summary>Cursor委譲の現在状態と履歴を表示する常時最前面ウィンドウです。</summary>
public partial class MainWindow : Window
{
    private readonly ProgressViewerOptions _options;
    private readonly ProgressViewModel _viewModel = new();
    private readonly Stopwatch _stopwatch = Stopwatch.StartNew();
    private readonly DispatcherTimer _elapsedTimer;
    private bool _expanded;
    private bool _closeScheduled;

    /// <summary>指定Pipeから進捗を受け取る画面を初期化します。</summary>
    public MainWindow(ProgressViewerOptions options)
    {
        _options = options;
        DataContext = _viewModel;
        InitializeComponent();
        _elapsedTimer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => _viewModel.UpdateElapsed(_stopwatch.Elapsed), Dispatcher);
        _elapsedTimer.Start();
        _ = ReceiveProgressAsync();
    }

    private void Window_Loaded(object sender, RoutedEventArgs eventArgs)
    {
        var workArea = SystemParameters.WorkArea;
        Left = workArea.Right - ActualWidth - 16;
        Top = workArea.Bottom - ActualHeight - 16;
    }

    private void Window_Closed(object? sender, EventArgs eventArgs) => _elapsedTimer.Stop();

    private void ProgressBody_MouseLeftButtonUp(object sender, MouseButtonEventArgs eventArgs)
    {
        if (_expanded) { return; }
        _expanded = true;
        Width = 860;
        Height = 620;
        ResizeMode = ResizeMode.CanResize;
        CompactPanel.Visibility = Visibility.Collapsed;
        DetailedPanel.Visibility = Visibility.Visible;
    }

    private void CloseButton_Click(object sender, RoutedEventArgs eventArgs) => Close();

    private void OpenArtifactButton_Click(object sender, RoutedEventArgs eventArgs)
    {
        if (Directory.Exists(_options.ArtifactPath))
        {
            Process.Start(new ProcessStartInfo("explorer.exe", _options.ArtifactPath) { UseShellExecute = true });
        }
    }

    private async Task ReceiveProgressAsync()
    {
        try
        {
            using var client = new NamedPipeClientStream(".", _options.PipeName, PipeDirection.In, PipeOptions.Asynchronous);
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            await client.ConnectAsync(timeout.Token).ConfigureAwait(false);
            using var reader = new StreamReader(client, new UTF8Encoding(false));
            string? line;
            while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) is not null)
            {
                var message = JsonSerializer.Deserialize<ProgressWireMessage>(line, ProgressProtocol.JsonOptions);
                if (message is null) { continue; }
                await Dispatcher.InvokeAsync(() => ApplyMessage(message));
            }
        }
        catch (Exception exception)
        {
            // CLI終了後の正常なPipe切断で最終結果を警告に置換しないようにします。
            await Dispatcher.InvokeAsync(() =>
            {
                if (!_viewModel.IsTerminal)
                {
                    _viewModel.ApplyEvent(new ProgressEvent(1, -1, DateTimeOffset.UtcNow, ProgressKind.Warning, "進捗表示", "CLIとの接続が切断されました", exception.Message, false));
                }
            });
        }
    }

    private void ApplyMessage(ProgressWireMessage message)
    {
        if (message.MessageType == "snapshot" && message.Snapshot is not null)
        {
            _viewModel.ApplySnapshot(message.Snapshot);
        }
        else if (message.MessageType == "event" && message.Event is not null)
        {
            _viewModel.ApplyEvent(message.Event);
        }
        if (_viewModel.IsTerminal && _options.AutoCloseSeconds is not null && !_closeScheduled)
        {
            _closeScheduled = true;
            var closeTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(_options.AutoCloseSeconds.Value) };
            closeTimer.Tick += (_, _) => { closeTimer.Stop(); Close(); };
            closeTimer.Start();
        }
    }
}
