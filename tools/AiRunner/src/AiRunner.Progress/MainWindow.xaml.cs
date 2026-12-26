using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using AiRunner.Shared;

namespace AiRunner.Progress;

/// <summary>Cursor委譲の現在状態と履歴を表示する常時最前面ウィンドウです。</summary>
public partial class MainWindow : Window
{
    private const double ExpandedWidth = 860;
    private const double ExpandedHeight = 620;
    private const double CompactWidth = 340;
    private const double CompactHeight = 142;
    private const string DelegateErrorFileName = "delegate-error.txt";

    private readonly ProgressViewerOptions _options;
    private readonly ProgressViewModel _viewModel;
    private readonly Stopwatch _stopwatch = Stopwatch.StartNew();
    private readonly DispatcherTimer _elapsedTimer;
    private DispatcherTimer? _closeTimer;
    private readonly TrayIconHost _trayIconHost;
    private readonly string? _delegateErrorPath;
    private FileSystemWatcher? _errorWatcher;
    private bool _expanded;
    private bool _closeScheduled;
    private bool _forceShutdown;
    private bool _authWindowLaunched;
    private bool _isLoaded;
    private bool _pendingExpand;

    /// <summary>指定Pipeから進捗を受け取る画面を初期化します。</summary>
    public MainWindow(ProgressViewerOptions options)
    {
        _options = options;
        _delegateErrorPath = string.IsNullOrWhiteSpace(options.ArtifactPath)
            ? null
            : Path.Combine(options.ArtifactPath, DelegateErrorFileName);
        _viewModel = new ProgressViewModel(
            options.Title,
            options.ShortTitle,
            options.WaitingText,
            !string.IsNullOrWhiteSpace(options.ArtifactPath));
        DataContext = _viewModel;
        InitializeComponent();
        _elapsedTimer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => _viewModel.UpdateElapsed(_stopwatch.Elapsed), Dispatcher);
        _elapsedTimer.Start();
        _trayIconHost = new TrayIconHost(options.EffectiveTrayTitle);
        _trayIconHost.OpenRequested += (_, _) => RestoreFromTray();
        _trayIconHost.ExitConfirmed += (_, _) => _ = ShutdownFromTrayAsync();
        _trayIconHost.WireUp();
        if (_delegateErrorPath is not null)
        {
            StartErrorFileWatch();
        }
        _ = ReceiveProgressAsync();
    }

    private void Window_Loaded(object sender, RoutedEventArgs eventArgs)
    {
        ApplyInitialLowerRightPosition();
        _isLoaded = true;
        if (_pendingExpand)
        {
            _pendingExpand = false;
            ExpandWindow();
        }
    }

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
        StopErrorFileWatch();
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
        if (!string.IsNullOrWhiteSpace(_options.ArtifactPath) && Directory.Exists(_options.ArtifactPath))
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

    private void LoginButton_Click(object sender, RoutedEventArgs eventArgs)
    {
        if (_viewModel.AuthPrompt is not null)
        {
            _ = TryLaunchAuthWindowAsync(_viewModel.AuthPrompt);
        }
    }

    private void CompletionBlinkStoryboard_Completed(object? sender, EventArgs eventArgs) =>
        _viewModel.ClearCompletionBlinking();

    private void ExpandWindow()
    {
        if (!_isLoaded)
        {
            _pendingExpand = true;
            return;
        }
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

    private void StartErrorFileWatch()
    {
        if (string.IsNullOrWhiteSpace(_options.ArtifactPath) || _delegateErrorPath is null)
        {
            return;
        }
        try
        {
            if (!Directory.Exists(_options.ArtifactPath))
            {
                Directory.CreateDirectory(_options.ArtifactPath);
            }

            if (File.Exists(_delegateErrorPath))
            {
                ApplyDelegateErrorFile();
            }

            _errorWatcher = new FileSystemWatcher(_options.ArtifactPath)
            {
                Filter = DelegateErrorFileName,
                NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size,
                EnableRaisingEvents = true
            };
            _errorWatcher.Created += (_, _) => OnDelegateErrorFileChanged();
            _errorWatcher.Changed += (_, _) => OnDelegateErrorFileChanged();
        }
        catch
        {
            // 監視できなくても Pipe 経由の終端通知は継続します。
        }
    }

    private void StopErrorFileWatch()
    {
        if (_errorWatcher is null)
        {
            return;
        }

        _errorWatcher.EnableRaisingEvents = false;
        _errorWatcher.Dispose();
        _errorWatcher = null;
    }

    private void OnDelegateErrorFileChanged()
    {
        // FileSystemWatcher はワーカースレッドから来るため UI スレッドへ戻す。
        _ = Dispatcher.InvokeAsync(ApplyDelegateErrorFile);
    }

    private void ApplyDelegateErrorFile()
    {
        if (_delegateErrorPath is null || !File.Exists(_delegateErrorPath))
        {
            return;
        }

        string? detail = null;
        try
        {
            detail = File.ReadAllText(_delegateErrorPath, new UTF8Encoding(false)).Trim();
            if (detail.Length > 400)
            {
                detail = detail[..400] + "…";
            }
        }
        catch
        {
            detail = "delegate-error.txt を読み取れませんでした。";
        }

        _viewModel.ApplyAbnormalFailure("失敗", "delegate-error.txt を検出しました", detail);
        MaybeScheduleAutoClose();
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

            // 正常な EOF（CLI 終了）でも、終端イベント未受信なら異常完了にする。
            await Dispatcher.InvokeAsync(() =>
            {
                if (!_viewModel.IsTerminal)
                {
                    _viewModel.ApplyAbnormalFailure(
                        "失敗",
                        "CLIとの接続が切断されました",
                        "終端イベントを受信する前に進捗 Pipe が閉じました。");
                    MaybeScheduleAutoClose();
                }
            });
        }
        catch (Exception exception)
        {
            await Dispatcher.InvokeAsync(() =>
            {
                if (!_viewModel.IsTerminal)
                {
                    _viewModel.ApplyAbnormalFailure(
                        "失敗",
                        "CLIとの接続が切断されました",
                        exception.Message);
                    MaybeScheduleAutoClose();
                }
            });
        }
    }

    private void ApplyMessage(ProgressWireMessage message)
    {
        if (message.MessageType == "snapshot" && message.Snapshot is not null)
        {
            _viewModel.ApplySnapshot(message.Snapshot);
            if (message.Snapshot.AuthPrompt is not null)
            {
                HandleAuthPrompt(message.Snapshot.AuthPrompt);
            }
        }
        else if (message.MessageType == "event" && message.Event is not null)
        {
            _viewModel.ApplyEvent(message.Event);
        }
        else if (message.MessageType == "authPrompt" && message.AuthPrompt is not null)
        {
            HandleAuthPrompt(message.AuthPrompt);
        }
        else if (message.MessageType == "authCleared")
        {
            _viewModel.ResetForRetry();
            _authWindowLaunched = false;
            _closeScheduled = false;
            _closeTimer?.Stop();
            _closeTimer = null;
            _elapsedTimer.Start();
        }
        else if (message.MessageType == "assistantText" && message.AssistantText is not null)
        {
            _viewModel.ApplyAssistantText(message.AssistantText);
            if (message.AssistantText.IsFinal
                && _viewModel.HasAssistantText
                && _viewModel.TerminalKind == TerminalKind.Completed)
            {
                BeginCompletionBlink();
            }
        }

        MaybeScheduleAutoClose();
    }

    private void HandleAuthPrompt(AuthPromptInfo authPrompt)
    {
        _viewModel.ApplyAuthPrompt(authPrompt);
        if (!IsVisible)
        {
            RestoreFromTray();
        }
        if (!_expanded)
        {
            ExpandWindow();
        }

        // 自動テストの短縮クローズモード（AutoCloseSeconds <= 3）ではDOS窓を自動起動しない。
        var allowAutoLaunch = _options.AutoCloseSeconds is null || _options.AutoCloseSeconds > 3;
        if (allowAutoLaunch)
        {
            // 先行した終端イベント（Cursorのresult等）で開始済みの自動クローズタイマーを停止し、認証中に画面が閉じないようにする。
            _closeTimer?.Stop();
            _closeTimer = null;
            _closeScheduled = false;
        }
        if (!_authWindowLaunched && allowAutoLaunch)
        {
            _authWindowLaunched = true;
            _ = TryLaunchAuthWindowAsync(authPrompt);
        }
    }

    private async Task TryLaunchAuthWindowAsync(AuthPromptInfo authPrompt)
    {
        try
        {
            using var process = AuthWindowLauncher.Launch(authPrompt);
            await Dispatcher.InvokeAsync(() => _viewModel.SetStatusMessage("認証ウィンドウを開きました（完了を待機中）"));
            if (process is not null)
            {
                await process.WaitForExitAsync().ConfigureAwait(false);
                if (process.ExitCode == 0)
                {
                    await ControlPipeClient.SendAuthCompletedAsync(_options.ControlPipeName).ConfigureAwait(false);
                    await Dispatcher.InvokeAsync(() => _viewModel.SetStatusMessage("認証完了・処理を再開しています"));
                }
                else
                {
                    var exitCode = process.ExitCode;
                    await Dispatcher.InvokeAsync(() => _viewModel.SetStatusMessage($"認証が終了しました（終了コード {exitCode}）。再試行するには「認証を開く」を押してください"));
                }
            }
        }
        catch
        {
            await Dispatcher.InvokeAsync(() => _viewModel.SetStatusMessage($"認証ウィンドウを開けませんでした: {authPrompt.DisplayCommand}"));
        }
    }

    private void MaybeScheduleAutoClose()
    {
        if (!_viewModel.IsTerminal)
        {
            return;
        }

        // 終端到達時点で経過時間タイマーを停止し、終了後に時間が増え続けないようにする。
        _elapsedTimer.Stop();

        if (_options.AutoCloseSeconds is null || _closeScheduled)
        {
            return;
        }

        // 認証操作中はユーザーがボタンを押せるよう通常自動クローズ（10秒等）を抑止する。
        if (_viewModel.HasAuthPrompt && _options.AutoCloseSeconds > 3)
        {
            return;
        }

        _closeScheduled = true;
        _closeTimer?.Stop();
        _closeTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(_options.AutoCloseSeconds.Value) };
        _closeTimer.Tick += (_, _) => { _closeTimer?.Stop(); RequestForceShutdown(); };
        _closeTimer.Start();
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
