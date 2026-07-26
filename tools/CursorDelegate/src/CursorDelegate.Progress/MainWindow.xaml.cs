using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using CursorDelegate.Shared;

namespace CursorDelegate.Progress;

/// <summary>Cursor委譲の現在状態と履歴を表示する常時最前面ウィンドウです。</summary>
public partial class MainWindow : Window
{
    private const double ExpandedWidth = 860;
    private const double ExpandedHeight = 620;
    private const double CompactWidth = 340;
    private const double CompactHeight = 142;

    private readonly ProgressViewerOptions _options;
    private readonly ProgressViewModel _viewModel = new();
    private readonly Stopwatch _stopwatch = Stopwatch.StartNew();
    private readonly DispatcherTimer _elapsedTimer;
    private readonly TrayIconHost _trayIconHost;
    private bool _expanded;
    private bool _closeScheduled;
    private bool _forceShutdown;

    /// <summary>指定Pipeから進捗を受け取る画面を初期化します。</summary>
    public MainWindow(ProgressViewerOptions options)
    {
        _options = options;
        DataContext = _viewModel;
        InitializeComponent();
        _elapsedTimer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => _viewModel.UpdateElapsed(_stopwatch.Elapsed), Dispatcher);
        _elapsedTimer.Start();
        _trayIconHost = new TrayIconHost();
        _trayIconHost.OpenRequested += (_, _) => RestoreFromTray();
        _trayIconHost.ExitConfirmed += (_, _) => _ = ShutdownFromTrayAsync();
        _trayIconHost.WireUp();
        _ = ReceiveProgressAsync();
    }

    private void Window_Loaded(object sender, RoutedEventArgs eventArgs) => ApplyInitialLowerRightPosition();

    private void Window_Closing(object? sender, System.ComponentModel.CancelEventArgs eventArgs)
    {
        if (_forceShutdown)
        {
            return;
        }

        eventArgs.Cancel = true;
        Hide();
    }

    private void Window_Closed(object? sender, EventArgs eventArgs)
    {
        _elapsedTimer.Stop();
        _trayIconHost.Dispose();
    }

    private void ProgressBody_MouseLeftButtonUp(object sender, MouseButtonEventArgs eventArgs)
    {
        if (_expanded)
        {
            CollapseWindow();
            return;
        }

        ExpandWindow();
    }

    private void CloseButton_Click(object sender, RoutedEventArgs eventArgs) => Hide();

    private void OpenArtifactButton_Click(object sender, RoutedEventArgs eventArgs)
    {
        if (Directory.Exists(_options.ArtifactPath))
        {
            Process.Start(new ProcessStartInfo("explorer.exe", _options.ArtifactPath) { UseShellExecute = true });
        }
    }

    private void CopyButton_Click(object sender, RoutedEventArgs eventArgs)
    {
        try
        {
            System.Windows.Clipboard.SetText(_viewModel.AssistantText);
        }
        catch (Exception exception)
        {
            _viewModel.SetStatusMessage($"クリップボードにコピーできませんでした: {exception.Message}");
        }
    }

    private void CompletionBlinkStoryboard_Completed(object? sender, EventArgs eventArgs) =>
        _viewModel.ClearCompletionBlinking();

    private void ExpandWindow()
    {
        _expanded = true;
        ApplyAnchoredBounds(new BoundsSize(ExpandedWidth, ExpandedHeight));
        ResizeMode = ResizeMode.CanResize;
        CompactPanel.Visibility = Visibility.Collapsed;
        DetailedPanel.Visibility = Visibility.Visible;
    }

    private void CollapseWindow()
    {
        _expanded = false;
        ApplyAnchoredBounds(new BoundsSize(CompactWidth, CompactHeight));
        ResizeMode = ResizeMode.NoResize;
        DetailedPanel.Visibility = Visibility.Collapsed;
        CompactPanel.Visibility = Visibility.Visible;
    }

    private void ApplyInitialLowerRightPosition()
    {
        var workArea = ToBoundsRect(SystemParameters.WorkArea);
        var bounds = WindowBoundsAnchor.CalculateInitialLowerRightBounds(new BoundsSize(ActualWidth, ActualHeight), workArea);
        ApplyBounds(bounds);
    }

    private void ApplyAnchoredBounds(BoundsSize targetSize)
    {
        var workArea = ToBoundsRect(SystemParameters.WorkArea);
        var current = new BoundsRect(Left, Top, Width, Height);
        ApplyBounds(WindowBoundsAnchor.CalculateLowerRightAnchoredBounds(current, targetSize, workArea));
    }

    private void ApplyBounds(BoundsRect bounds)
    {
        Left = bounds.Left;
        Top = bounds.Top;
        Width = bounds.Width;
        Height = bounds.Height;
    }

    private static BoundsRect ToBoundsRect(Rect workArea) => new(workArea.Left, workArea.Top, workArea.Width, workArea.Height);

    private void RestoreFromTray()
    {
        Show();
        WindowState = WindowState.Normal;
        Activate();
        Topmost = true;
        Topmost = false;
    }

    private async Task ShutdownFromTrayAsync()
    {
        try
        {
            await ControlPipeClient.SendExitCommandAsync(_options.ControlPipeName).ConfigureAwait(false);
        }
        catch
        {
            // CLI側が既に終了している場合でもビューアは閉じます。
        }

        await Dispatcher.InvokeAsync(() =>
        {
            _forceShutdown = true;
            _trayIconHost.Dispose();
            System.Windows.Application.Current.Shutdown();
        });
    }

    private void RequestForceShutdown()
    {
        _forceShutdown = true;
        Close();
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
        else if (message.MessageType == "assistantText" && message.AssistantText is not null)
        {
            _viewModel.ApplyAssistantText(message.AssistantText);
            if (message.AssistantText.IsFinal && _viewModel.HasAssistantText)
            {
                BeginCompletionBlink();
            }
        }
        if (_viewModel.IsTerminal && _options.AutoCloseSeconds is not null && !_closeScheduled)
        {
            _closeScheduled = true;
            var closeTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(_options.AutoCloseSeconds.Value) };
            closeTimer.Tick += (_, _) => { closeTimer.Stop(); RequestForceShutdown(); };
            closeTimer.Start();
        }
    }

    private void BeginCompletionBlink()
    {
        if (Resources["CompletionBlinkStoryboard"] is not Storyboard storyboard)
        {
            return;
        }

        storyboard = storyboard.Clone();
        storyboard.Completed += CompletionBlinkStoryboard_Completed;
        storyboard.Begin(AssistantDisplayTextBlock);
    }
}
