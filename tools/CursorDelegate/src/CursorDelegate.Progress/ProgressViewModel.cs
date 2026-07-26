using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using CursorDelegate.Shared;

namespace CursorDelegate.Progress;

/// <summary>小型・詳細表示で共有する進捗状態を保持します。</summary>
public sealed class ProgressViewModel : INotifyPropertyChanged
{
    private string _status = "接続待ち";
    private string _currentWork = "CLIからの進捗を待っています";
    private string _detail = string.Empty;
    private string _elapsed = "00:00";
    private string _counts = "読取 0 / 変更 0";
    private bool _isTerminal;
    private int _readCount;
    private int _changedCount;
    private ProgressEvent? _currentEvent;
    private readonly HashSet<long> _seenSequences = [];

    /// <summary>時系列表示する直近のイベントです。</summary>
    public ObservableCollection<string> Timeline { get; } = [];

    /// <summary>実行状態です。</summary>
    public string Status { get => _status; private set => SetField(ref _status, value); }

    /// <summary>最も大きく表示する現在の作業です。</summary>
    public string CurrentWork { get => _currentWork; private set => SetField(ref _currentWork, value); }

    /// <summary>現在作業の補足です。</summary>
    public string Detail { get => _detail; private set => SetField(ref _detail, value); }

    /// <summary>開始からの経過時間です。</summary>
    public string Elapsed { get => _elapsed; private set => SetField(ref _elapsed, value); }

    /// <summary>読取・変更数の要約です。</summary>
    public string Counts { get => _counts; private set => SetField(ref _counts, value); }

    /// <summary>終端状態を受信したかどうかです。</summary>
    public bool IsTerminal { get => _isTerminal; private set => SetField(ref _isTerminal, value); }

    /// <summary>Named Pipeのスナップショットを適用します。</summary>
    public void ApplySnapshot(ProgressSnapshot snapshot)
    {
        // Snapshotは履歴と現在値を含むため、再集計して再接続時の二重計上を防ぎます。
        _readCount = 0;
        _changedCount = 0;
        Timeline.Clear();
        _seenSequences.Clear();
        _currentEvent = null;
        foreach (var progressEvent in snapshot.RecentEvents) { ApplyEvent(progressEvent); }
        if (snapshot.Current is not null) { ApplyEvent(snapshot.Current); }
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
        CurrentWork = progressEvent.Summary;
        Detail = progressEvent.Detail ?? string.Empty;
        IsTerminal |= progressEvent.IsTerminal;
        UpdateCounts();
    }

    /// <summary>経過時間を更新します。</summary>
    public void UpdateElapsed(TimeSpan elapsed) => Elapsed = elapsed.ToString(@"mm\:ss");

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
    }
}
