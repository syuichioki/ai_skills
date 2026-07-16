namespace CursorDelegate.Shared;

/// <summary>画面配置用の矩形です。</summary>
public readonly record struct BoundsRect(double Left, double Top, double Width, double Height)
{
    /// <summary>右端の座標です。</summary>
    public double Right => Left + Width;

    /// <summary>下端の座標です。</summary>
    public double Bottom => Top + Height;
}

/// <summary>画面配置用のサイズです。</summary>
public readonly record struct BoundsSize(double Width, double Height);

/// <summary>作業領域の右下を基準にウィンドウ境界を計算します。</summary>
public static class WindowBoundsAnchor
{
    /// <summary>現在の右下を維持したまま目標サイズへ変更し、作業領域内へ収めます。</summary>
    public static BoundsRect CalculateLowerRightAnchoredBounds(BoundsRect current, BoundsSize targetSize, BoundsRect workArea)
    {
        var width = Math.Min(Math.Max(0, targetSize.Width), workArea.Width);
        var height = Math.Min(Math.Max(0, targetSize.Height), workArea.Height);

        double left, top, right, bottom;

        if (targetSize.Width > workArea.Width)
        {
            left = workArea.Left;
            right = workArea.Right;
            width = workArea.Width;
        }
        else
        {
            right = Math.Min(current.Right, workArea.Right);
            left = right - width;
            if (left < workArea.Left)
            {
                left = workArea.Left;
                width = right - left;
            }
        }

        if (targetSize.Height > workArea.Height)
        {
            top = workArea.Top;
            bottom = workArea.Bottom;
            height = workArea.Height;
        }
        else
        {
            bottom = Math.Min(current.Bottom, workArea.Bottom);
            top = bottom - height;
            if (top < workArea.Top)
            {
                top = workArea.Top;
                height = bottom - top;
            }
        }

        return new BoundsRect(left, top, width, height);
    }

    /// <summary>作業領域の右下に余白を空けて初期配置します。</summary>
    public static BoundsRect CalculateInitialLowerRightBounds(BoundsSize size, BoundsRect workArea, double margin = 16)
    {
        var anchor = new BoundsRect(workArea.Right - margin - size.Width, workArea.Bottom - margin - size.Height, size.Width, size.Height);
        return CalculateLowerRightAnchoredBounds(anchor, size, workArea);
    }
}
