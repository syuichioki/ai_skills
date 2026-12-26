using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using AiRunner.Shared;

namespace AiRunner.Progress;

/// <summary>小型・詳細表示で共有する進捗状態を保持します。</summary>
public sealed class ProgressViewModel : INotifyPropertyChanged
{
    private const int PreviewMaxLength = 160;
    private static long s_localSequence = -1;

    private readonly string _waitingText;
    private readonly bool _hasArtifactPath;
    private string _windowTitle;
    private string _compactTitle;
    private string _status = "接続待ち";
    private string _currentSummary = string.Empty;
    private string _detail = string.Empty;
    private string _elapsed = "00:00";
    private string _counts = "読取 0 / 変更 0";
    private string _assistantText = string.Empty;
    private string _assistantDisplayText;
    private string _assistantPreviewText;
    private bool _hasAssistantText;
    private bool _assistantTextCompleted;
    private AuthPromptInfo? _authPrompt;
    private bool _isCompletionBlinking;
    private bool _isTerminal;
    private TerminalKind _terminalKind = TerminalKind.None;
    private int _readCount;
    private int _changedCount;
    private ProgressEvent? _currentEvent;
    private readonly HashSet<long> _seenSequences = [];

    /// <summary>既定文言でビューモデルを初期化します。</summary>
    public ProgressViewModel()
        : this(
            ProgressViewerOptions.DefaultTitle,
            ProgressViewerOptions.DefaultShortTitle,
            ProgressViewerOptions.DefaultWaitingText,
            hasArtifactPath: true)
    {
    }

    /// <summary>表示文言と成果物有無を指定してビューモデルを初期化します。</summary>
    public ProgressViewModel(string windowTitle, string compactTitle, string waitingText, bool hasArtifactPath)
    {
        _windowTitle = windowTitle;
        _compactTitle = compactTitle;
        _waitingText = waitingText;
        _hasArtifactPath = hasArtifactPath;
        _assistantDisplayText = waitingText;
        _assistantPreviewText = waitingText;
    }

    /// <summary>時系列表示する直近のイベントです。</summary>
    public ObservableCollection<string> Timeline { get; } = [];

    /// <summary>詳細表示およびウィンドウのタイトルです。</summary>
    public string WindowTitle { get => _windowTitle; private set => SetField(ref _windowTitle, value); }

    /// <summary>小型表示の見出しです。</summary>
    public string CompactTitle { get => _compactTitle; private set => SetField(ref _compactTitle, value); }

    /// <summary>成果物フォルダがあるかどうかです。</summary>
    public bool HasArtifactPath => _hasArtifactPath;

    /// <summary>成果物を開くボタンを表示するかどうかです。</summary>
    public bool ShowOpenArtifactButton => _hasArtifactPath && !ShowCopyButton;

    /// <summary>実行状態です。</summary>
    public string Status { get => _status; private set => SetField(ref _status, value); }

    /// <summary>最新イベントの要約です。</summary>
    public string CurrentSummary { get => _currentSummary; private set => SetField(ref _currentSummary, value); }

    /// <summary>現在作業の補足です。</summary>
    public string Detail { get => _detail; private set => SetField(ref _detail, value); }

    /// <summary>開始からの経過時間です。</summary>
    public string Elapsed { get => _elapsed; private set => SetField(ref _elapsed, value); }

    /// <summary>読取・変更数の要約です。</summary>
    public string Counts { get => _counts; private set => SetField(ref _counts, value); }

    /// <summary>蓄積されたアシスタント本文です。</summary>
    public string AssistantText { get => _assistantText; private set => SetField(ref _assistantText, value); }

    /// <summary>詳細表示用のアシスタント本文です。</summary>
    public string AssistantDisplayText { get => _assistantDisplayText; private set => SetField(ref _assistantDisplayText, value); }

    /// <summary>小型表示用のアシスタント本文プレビューです。</summary>
    public string AssistantPreviewText { get => _assistantPreviewText; private set => SetField(ref _assistantPreviewText, value); }

    /// <summary>蓄積されたアシスタント本文が存在するかどうかです。</summary>
    public bool HasAssistantText { get => _hasAssistantText; private set => SetField(ref _hasAssistantText, value); }

    /// <summary>最終アシスタント本文を受信したかどうかです。</summary>
    public bool AssistantTextCompleted { get => _assistantTextCompleted; private set => SetField(ref _assistantTextCompleted, value); }

    /// <summary>完了時の点滅を表示するかどうかです。</summary>
    public bool IsCompletionBlinking { get => _isCompletionBlinking; private set => SetField(ref _isCompletionBlinking, value); }

    /// <summary>コピーボタンを表示するかどうかです。</summary>
    public bool ShowCopyButton => AssistantTextCompleted && HasAssistantText;

    /// <summary>受信した認証要求情報です。</summary>
    public AuthPromptInfo? AuthPrompt { get => _authPrompt; private set => SetField(ref _authPrompt, value); }

    /// <summary>認証要求を受け取っているかどうかです。</summary>
    public bool HasAuthPrompt => AuthPrompt is not null;

    /// <summary>認証を開くボタンを表示するかどうかです。</summary>
    public bool ShowLoginButton => HasAuthPrompt;

    /// <summary>終端状態を受信したかどうかです。</summary>
    public bool IsTerminal { get => _isTerminal; private set => SetField(ref _isTerminal, value); }

    /// <summary>終端結果の種別です。</summary>
    public TerminalKind TerminalKind { get => _terminalKind; private set => SetField(ref _terminalKind, value); }

    /// <summary>失敗またはキャンセルで終端したかどうかです。</summary>
    public bool IsAbnormalTerminal => TerminalKind is TerminalKind.Failed or TerminalKind.Cancelled;

    /// <summary>Named Pipeのスナップショットを適用します。</summary>
    public void ApplySnapshot(ProgressSnapshot snapshot)
    {
        // Snapshotは履歴と現在値を含むため、再集計して再接続時の二重計上を防ぎます。
        _readCount = 0;
        _changedCount = 0;
        Timeline.Clear();
        _seenSequences.Clear();
        _currentEvent = null;
        IsTerminal = false;
        TerminalKind = TerminalKind.None;
        foreach (var progressEvent in snapshot.RecentEvents) { ApplyEvent(progressEvent); }
        if (snapshot.Current is not null) { ApplyEvent(snapshot.Current); }
        ApplyAssistantState(snapshot.AssistantText, snapshot.AssistantTextCompleted);
        if (snapshot.AuthPrompt is not null) { ApplyAuthPrompt(snapshot.AuthPrompt); }
        UpdateCounts();
    }

    /// <summary>1件の進捗を画面へ反映します。</summary>
    public void ApplyEvent(ProgressEvent progressEvent)
    {
        if (!_seenSequences.Add(progressEvent.Sequence)) { return; }
        if (progressEvent.Kind == ProgressKind.Read) { _readCount++; }
        if (progressEvent.Kind is ProgressKind.Edit or ProgressKind.Write) { _changedCount++; }
        if (_currentEvent is not null) { AddToTimeline(_currentEvent); }
        _currentEvent = progressEvent;
        Status = progressEvent.Phase;
        CurrentSummary = progressEvent.Summary;
        Detail = progressEvent.Detail ?? string.Empty;
        IsTerminal |= progressEvent.IsTerminal;
        if (progressEvent.IsTerminal)
        {
            TerminalKind = progressEvent.Kind switch
            {
                ProgressKind.Completed => TerminalKind.Completed,
                ProgressKind.Cancelled => TerminalKind.Cancelled,
                ProgressKind.Failed => TerminalKind.Failed,
                _ => TerminalKind.Failed
            };
            OnPropertyChanged(nameof(IsAbnormalTerminal));
        }

        UpdateCounts();
    }

    /// <summary>最新のアシスタント本文を画面へ反映します。</summary>
    public void ApplyAssistantText(AssistantTextUpdate update)
    {
        if (!string.IsNullOrEmpty(update.Text))
        {
            AssistantText = update.Text;
        }

        if (update.IsFinal)
        {
            AssistantTextCompleted = true;
            // 成功終端のときだけ完了点滅する。失敗・キャンセルでは成功完了と誤認させない。
            IsCompletionBlinking = TerminalKind == TerminalKind.Completed;
        }

        UpdateAssistantPresentation();
    }

    /// <summary>
    /// Pipe欠落や成果物エラーファイルなど、ローカル検知による異常完了を適用します。
    /// 既に成功終端なら変更しません。既に失敗終端なら詳細のみ更新します。
    /// </summary>
    public void ApplyAbnormalFailure(string phase, string summary, string? detail)
    {
        if (TerminalKind == TerminalKind.Completed)
        {
            return;
        }

        if (TerminalKind == TerminalKind.Failed)
        {
            if (!string.IsNullOrWhiteSpace(detail))
            {
                Detail = detail;
            }

            return;
        }

        var sequence = Interlocked.Decrement(ref s_localSequence);
        ApplyEvent(new ProgressEvent(
            1,
            sequence,
            DateTimeOffset.UtcNow,
            ProgressKind.Failed,
            phase,
            summary,
            detail,
            true));
        AssistantTextCompleted = true;
        IsCompletionBlinking = false;
    }

    /// <summary>認証要求情報を画面へ反映します。</summary>
    public void ApplyAuthPrompt(AuthPromptInfo? authPrompt)
    {
        AuthPrompt = authPrompt;
        OnPropertyChanged(nameof(HasAuthPrompt));
        OnPropertyChanged(nameof(ShowLoginButton));
    }

    /// <summary>認証完了後の再試行に向けて終端状態と認証要求をリセットします。</summary>
    public void ResetForRetry()
    {
        ApplyAuthPrompt(null);
        IsTerminal = false;
        TerminalKind = TerminalKind.None;
        AssistantTextCompleted = false;
        IsCompletionBlinking = false;
        OnPropertyChanged(nameof(IsAbnormalTerminal));
    }

    /// <summary>経過時間を更新します。</summary>
    public void UpdateElapsed(TimeSpan elapsed) => Elapsed = elapsed.ToString(@"mm\:ss");

    /// <summary>クリップボード失敗などの状態メッセージを表示します。</summary>
    public void SetStatusMessage(string message) => Status = message;

    /// <summary>完了点滅を終了します。</summary>
    public void ClearCompletionBlinking() => IsCompletionBlinking = false;

    private void ApplyAssistantState(string assistantText, bool assistantTextCompleted)
    {
        AssistantText = assistantText;
        AssistantTextCompleted = assistantTextCompleted;
        IsCompletionBlinking = false;
        UpdateAssistantPresentation();
    }

    private void UpdateAssistantPresentation()
    {
        HasAssistantText = !string.IsNullOrEmpty(AssistantText);
        AssistantDisplayText = HasAssistantText ? AssistantText : _waitingText;
        AssistantPreviewText = HasAssistantText ? BuildPreview(AssistantText) : _waitingText;
        OnPropertyChanged(nameof(ShowCopyButton));
        OnPropertyChanged(nameof(ShowOpenArtifactButton));
    }

    private static string BuildPreview(string assistantText) =>
        assistantText.Length <= PreviewMaxLength
            ? assistantText
            : assistantText[^PreviewMaxLength..];

    private void AddToTimeline(ProgressEvent progressEvent)
    {
        Timeline.Insert(0, $"{progressEvent.TimestampUtc.ToLocalTime():HH:mm:ss}  {progressEvent.Phase}  {progressEvent.Summary}{(string.IsNullOrWhiteSpace(progressEvent.Detail) ? string.Empty : " — " + progressEvent.Detail)}");
        if (Timeline.Count > 200) { Timeline.RemoveAt(Timeline.Count - 1); }
    }

    private void UpdateCounts() => Counts = $"読取 {_readCount} / 変更 {_changedCount}";

    /// <inheritdoc />
    public event PropertyChangedEventHandler? PropertyChanged;

    private void SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) { return; }
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
        if (propertyName is nameof(AssistantTextCompleted) or nameof(HasAssistantText))
        {
            OnPropertyChanged(nameof(ShowCopyButton));
            OnPropertyChanged(nameof(ShowOpenArtifactButton));
        }

        if (propertyName is nameof(TerminalKind))
        {
            OnPropertyChanged(nameof(IsAbnormalTerminal));
        }
    }

    private void OnPropertyChanged(string propertyName) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
