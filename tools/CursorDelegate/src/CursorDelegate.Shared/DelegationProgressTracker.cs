namespace CursorDelegate.Shared;

/// <summary>委譲タイムアウト判定で利用するフェーズです。</summary>
public enum DelegationTimeoutPhase
{
  None,
  Startup,
  Active
}

/// <summary>委譲タイムアウトの判定結果です。</summary>
public sealed record DelegationTimeoutDecision(
  bool IsTimedOut,
  DelegationTimeoutPhase Phase,
  TimeSpan ConfiguredTimeout,
  TimeSpan EffectiveTimeout,
  DateTimeOffset? LastOutputAt);

/// <summary>Cursor委譲の起動猶予とアイドルタイムアウトを追跡します。</summary>
public sealed class DelegationProgressTracker
{
  private readonly object _gate = new();
  private readonly TimeSpan _configuredTimeout;
  private DateTimeOffset? _delegationStartedAt;
  private DateTimeOffset? _lastOutputAt;
  private DelegationTimeoutPhase _phase;

  /// <summary>正の設定アイドルタイムアウト秒数でトラッカーを初期化します。</summary>
  /// <param name="configuredIdleTimeoutSeconds">初回出力後に適用するアイドルタイムアウト秒数です。</param>
  /// <exception cref="ArgumentOutOfRangeException">値が0以下の場合に送出されます。</exception>
  public DelegationProgressTracker(int configuredIdleTimeoutSeconds)
  {
    if (configuredIdleTimeoutSeconds <= 0)
    {
      throw new ArgumentOutOfRangeException(
        nameof(configuredIdleTimeoutSeconds),
        configuredIdleTimeoutSeconds,
        "Value must be positive.");
    }

    _configuredTimeout = TimeSpan.FromSeconds(configuredIdleTimeoutSeconds);
    _phase = DelegationTimeoutPhase.Startup;
  }

  /// <summary>stdoutまたはstderrから最初の出力を観測し、フェーズをActiveへ遷移させます。</summary>
  /// <param name="timestamp">出力が観測された時刻です。</param>
  public void ObserveOutput(DateTimeOffset timestamp)
  {
    lock (_gate)
    {
      _delegationStartedAt ??= timestamp;
      _lastOutputAt = timestamp;
      _phase = DelegationTimeoutPhase.Active;
    }
  }

  /// <summary>指定時刻におけるタイムアウト判定を返します。</summary>
  /// <param name="now">判定基準時刻です。</param>
  public DelegationTimeoutDecision GetTimeoutDecision(DateTimeOffset now)
  {
    lock (_gate)
    {
      _delegationStartedAt ??= now;

      var effectiveTimeout = _phase == DelegationTimeoutPhase.Active
        ? _configuredTimeout
        : _configuredTimeout + _configuredTimeout;

      var elapsed = _phase == DelegationTimeoutPhase.Active && _lastOutputAt.HasValue
        ? now - _lastOutputAt.Value
        : now - _delegationStartedAt.Value;

      return new DelegationTimeoutDecision(
        elapsed >= effectiveTimeout,
        _phase,
        _configuredTimeout,
        effectiveTimeout,
        _lastOutputAt);
    }
  }
}
