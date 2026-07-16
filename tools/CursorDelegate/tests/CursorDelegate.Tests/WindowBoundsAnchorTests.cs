using CursorDelegate.Shared;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>右下基準のウィンドウ境界計算を検証します。</summary>
public sealed class WindowBoundsAnchorTests
{
    private static readonly BoundsRect WorkArea = new(0, 0, 1920, 1040);

    /// <summary>拡大時に右下を維持して左上へ広げます。</summary>
    [Fact]
    public void CalculateLowerRightAnchoredBounds_Expand_PreservesRightAndBottom()
    {
        var current = new BoundsRect(1580, 882, 340, 142);
        var target = new BoundsSize(860, 620);

        var bounds = WindowBoundsAnchor.CalculateLowerRightAnchoredBounds(current, target, WorkArea);

        Assert.Equal(1060, bounds.Left);
        Assert.Equal(404, bounds.Top);
        Assert.Equal(860, bounds.Width);
        Assert.Equal(620, bounds.Height);
        Assert.Equal(1920, bounds.Right);
        Assert.Equal(1024, bounds.Bottom);
    }

    /// <summary>縮小時に右下を維持して左上へ戻します。</summary>
    [Fact]
    public void CalculateLowerRightAnchoredBounds_Collapse_PreservesRightAndBottom()
    {
        var current = new BoundsRect(1060, 404, 860, 620);
        var target = new BoundsSize(340, 142);

        var bounds = WindowBoundsAnchor.CalculateLowerRightAnchoredBounds(current, target, WorkArea);

        Assert.Equal(1580, bounds.Left);
        Assert.Equal(882, bounds.Top);
        Assert.Equal(340, bounds.Width);
        Assert.Equal(142, bounds.Height);
        Assert.Equal(1920, bounds.Right);
        Assert.Equal(1024, bounds.Bottom);
    }

    /// <summary>拡大結果が作業領域からはみ出す場合は内側へ収めます。</summary>
    [Fact]
    public void CalculateLowerRightAnchoredBounds_ClampInsideWorkArea()
    {
        var current = new BoundsRect(WorkArea.Right - 16 - 340, WorkArea.Bottom - 16 - 142, 340, 142);
        var target = new BoundsSize(2000, 1200);

        var bounds = WindowBoundsAnchor.CalculateLowerRightAnchoredBounds(current, target, WorkArea);

        Assert.True(bounds.Left >= WorkArea.Left);
        Assert.True(bounds.Top >= WorkArea.Top);
        Assert.True(bounds.Right <= WorkArea.Right);
        Assert.True(bounds.Bottom <= WorkArea.Bottom);
        Assert.Equal(WorkArea.Right, bounds.Right);
        Assert.Equal(WorkArea.Bottom, bounds.Bottom);
    }

    /// <summary>初期配置は右下余白を維持します。</summary>
    [Fact]
    public void CalculateInitialLowerRightBounds_UsesMargin()
    {
        var bounds = WindowBoundsAnchor.CalculateInitialLowerRightBounds(new BoundsSize(340, 142), WorkArea);

        Assert.Equal(WorkArea.Right - 16 - 340, bounds.Left);
        Assert.Equal(WorkArea.Bottom - 16 - 142, bounds.Top);
    }
}
