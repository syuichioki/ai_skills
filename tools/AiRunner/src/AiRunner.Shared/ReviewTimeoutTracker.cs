namespace AiRunner.Shared;

/// <summary>レビュータイムアウト判定の種別です。</summary>
public enum ReviewTimeoutKind
{
    None,
    Idle,
    TotalLimit
}

/// <summary>レビュータイムアウト判定の結果です。</summary>
public sealed record ReviewTimeoutDecision(
    bool IsTimedOut,
    ReviewTimeoutKind Kind,
    TimeSpan Elapsed,
    TimeSpan IdleElapsed,
    TimeSpan IdleLimit,
    TimeSpan TotalLimit);

/// <summary>無活動タイムアウトと総時間上限をスレッドセーフに追跡します。</summary>
public sealed class ReviewTimeoutTracker
{
    private readonly object _gate = new();
    private readonly TimeSpan _idleLimit;
    private readonly TimeSpan _totalLimit;
    private DateTimeOffset _startedAt;
    private DateTimeOffset _lastActivityAt;

    /// <summary>正の無活動タイムアウト秒数と総時間上限秒数で初期化します。</summary>
    public ReviewTimeoutTracker(int idleTimeoutSeconds, int maxTotalSeconds, DateTimeOffset? startedAt = null)
    {
        if (idleTimeoutSeconds <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(idleTimeoutSeconds), idleTimeoutSeconds, "Value must be positive.");
        }
        if (maxTotalSeconds <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(maxTotalSeconds), maxTotalSeconds, "Value must be positive.");
        }

        _idleLimit = TimeSpan.FromSeconds(idleTimeoutSeconds);
        _totalLimit = TimeSpan.FromSeconds(maxTotalSeconds);
        var initial = startedAt ?? DateTimeOffset.UtcNow;
        _startedAt = initial;
        _lastActivityAt = initial;
    }

    /// <summary>stdout / stderr のイベント受信時刻を記録し、無活動タイマーをリセットします。</summary>
    public void ObserveActivity(DateTimeOffset timestamp)
    {
        lock (_gate)
        {
            if (timestamp < _startedAt)
            {
                _startedAt = timestamp;
            }
            if (timestamp > _lastActivityAt)
            {
                _lastActivityAt = timestamp;
            }
        }
    }

    /// <summary>指定時刻でのタイムアウト判定を返します。</summary>
    public ReviewTimeoutDecision Evaluate(DateTimeOffset now)
    {
        lock (_gate)
        {
            var elapsed = now > _startedAt ? now - _startedAt : TimeSpan.Zero;
            var idle = now > _lastActivityAt ? now - _lastActivityAt : TimeSpan.Zero;

            if (idle >= _idleLimit)
            {
                return new ReviewTimeoutDecision(true, ReviewTimeoutKind.Idle, elapsed, idle, _idleLimit, _totalLimit);
            }
            if (elapsed >= _totalLimit)
            {
                return new ReviewTimeoutDecision(true, ReviewTimeoutKind.TotalLimit, elapsed, idle, _idleLimit, _totalLimit);
            }
            return new ReviewTimeoutDecision(false, ReviewTimeoutKind.None, elapsed, idle, _idleLimit, _totalLimit);
        }
    }
}
