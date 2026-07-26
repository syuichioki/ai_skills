using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>委譲タイムアウト追跡の起動猶予とアイドル判定を検証します。</summary>
public sealed class DelegationProgressTrackerTests
{
  private static readonly DateTimeOffset BaseTime = new(2026, 7, 26, 0, 0, 0, TimeSpan.Zero);

  /// <summary>初期フェーズはStartupです。</summary>
  [Fact]
  public void GetTimeoutDecision_DefaultPhase_IsStartup()
  {
    var tracker = new DelegationProgressTracker(60);

    var decision = tracker.GetTimeoutDecision(BaseTime);

    Assert.Equal(DelegationTimeoutPhase.Startup, decision.Phase);
    Assert.False(decision.IsTimedOut);
    Assert.Equal(TimeSpan.FromSeconds(60), decision.ConfiguredTimeout);
    Assert.Equal(TimeSpan.FromSeconds(120), decision.EffectiveTimeout);
    Assert.Null(decision.LastOutputAt);
  }

  /// <summary>初回出力前は設定値の2倍を起動タイムアウトとして適用します。</summary>
  [Fact]
  public void GetTimeoutDecision_StartupPhase_UsesDoubleConfiguredTimeout()
  {
    var tracker = new DelegationProgressTracker(60);
    tracker.GetTimeoutDecision(BaseTime);

    var beforeDeadline = tracker.GetTimeoutDecision(BaseTime.AddSeconds(119));
    var atDeadline = tracker.GetTimeoutDecision(BaseTime.AddSeconds(120));

    Assert.False(beforeDeadline.IsTimedOut);
    Assert.True(atDeadline.IsTimedOut);
    Assert.Equal(DelegationTimeoutPhase.Startup, atDeadline.Phase);
    Assert.Equal(TimeSpan.FromSeconds(120), atDeadline.EffectiveTimeout);
  }

  /// <summary>最初の出力でフェーズがActiveへ遷移します。</summary>
  [Fact]
  public void ObserveOutput_FirstOutput_TransitionsToActive()
  {
    var tracker = new DelegationProgressTracker(60);
    tracker.GetTimeoutDecision(BaseTime);

    tracker.ObserveOutput(BaseTime.AddSeconds(10));

    var decision = tracker.GetTimeoutDecision(BaseTime.AddSeconds(11));
    Assert.Equal(DelegationTimeoutPhase.Active, decision.Phase);
    Assert.Equal(TimeSpan.FromSeconds(60), decision.EffectiveTimeout);
    Assert.False(decision.IsTimedOut);
  }

  /// <summary>初回出力後は設定アイドルタイムアウトで判定します。</summary>
  [Fact]
  public void GetTimeoutDecision_ActivePhase_UsesConfiguredTimeout()
  {
    var tracker = new DelegationProgressTracker(60);
    tracker.GetTimeoutDecision(BaseTime);
    tracker.ObserveOutput(BaseTime.AddSeconds(10));

    var beforeDeadline = tracker.GetTimeoutDecision(BaseTime.AddSeconds(69));
    var atDeadline = tracker.GetTimeoutDecision(BaseTime.AddSeconds(70));

    Assert.False(beforeDeadline.IsTimedOut);
    Assert.True(atDeadline.IsTimedOut);
    Assert.Equal(DelegationTimeoutPhase.Active, atDeadline.Phase);
    Assert.Equal(TimeSpan.FromSeconds(60), atDeadline.EffectiveTimeout);
  }

  /// <summary>期限前はタイムアウトしません。</summary>
  [Fact]
  public void GetTimeoutDecision_BeforeDeadline_IsNotTimedOut()
  {
    var tracker = new DelegationProgressTracker(30);
    tracker.GetTimeoutDecision(BaseTime);
    tracker.ObserveOutput(BaseTime.AddSeconds(5));

    var decision = tracker.GetTimeoutDecision(BaseTime.AddSeconds(34));

    Assert.False(decision.IsTimedOut);
    Assert.Equal(BaseTime.AddSeconds(5), decision.LastOutputAt);
  }

  /// <summary>最後の出力時刻を判定結果へ反映します。</summary>
  [Fact]
  public void GetTimeoutDecision_ReturnsLastOutputTimestamp()
  {
    var tracker = new DelegationProgressTracker(60);
    var outputAt = BaseTime.AddSeconds(42);
    tracker.GetTimeoutDecision(BaseTime);
    tracker.ObserveOutput(outputAt);

    var decision = tracker.GetTimeoutDecision(outputAt.AddSeconds(1));

    Assert.Equal(outputAt, decision.LastOutputAt);
  }

  /// <summary>0以下のタイムアウト設定は拒否します。</summary>
  [Theory]
  [InlineData(0)]
  [InlineData(-1)]
  public void Constructor_RejectsNonPositiveTimeout(int seconds)
  {
    Assert.Throws<ArgumentOutOfRangeException>(() => new DelegationProgressTracker(seconds));
  }
}
