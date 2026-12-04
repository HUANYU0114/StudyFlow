using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;

namespace StudyFlow.Widget.Shell;

/// <summary>一块显示器的像素几何。坐标是**物理像素**，与 DPI 无关。</summary>
public readonly record struct MonitorArea(int Left, int Top, int Right, int Bottom, uint Dpi)
{
    public int Width => Right - Left;

    public int Height => Bottom - Top;

    public double Scale => Dpi == 0 ? 1.0 : Dpi / 96.0;

    public bool Contains(int x, int y) => x >= Left && x < Right && y >= Top && y < Bottom;

    public override string ToString() =>
        $"({Left},{Top})-({Right},{Bottom}) {Width}×{Height} @ {Dpi}dpi ({Scale:P0})";
}

/// <summary>
/// 显示器几何与位置夹取。
///
/// <para>三条纪律（报告 §5.6）：位置<b>优先存物理像素</b>（DPI 从 100% 切到 150% 不漂移）；
/// 恢复时<b>按坐标反查工作区</b>并夹取（不记"显示器序号"，显示器重排/拔掉都不会飞出屏幕）；
/// 夹取用工作区而不是整块屏幕（不压任务栏）。</summary>
public static class MonitorGeometry
{
    /// <summary>至少要有这么多像素留在工作区内，否则判定"跑到屏幕外了"。</summary>
    public const int MinVisibleExtent = 48;

    /// <summary>按屏幕坐标反查该点所在显示器的工作区。</summary>
    public static MonitorArea WorkAreaFromPoint(int x, int y)
    {
        var point = new NativeMethods.POINT { X = x, Y = y };
        var monitor = NativeMethods.MonitorFromPoint(point, NativeMethods.MONITOR_DEFAULTTONEAREST);
        return FromHandle(monitor);
    }

    /// <summary>窗口当前所在显示器的工作区。</summary>
    public static MonitorArea WorkAreaFromWindow(IntPtr hwnd)
    {
        var monitor = NativeMethods.MonitorFromWindow(hwnd, NativeMethods.MONITOR_DEFAULTTONEAREST);
        return FromHandle(monitor);
    }

    private static MonitorArea FromHandle(IntPtr monitor)
    {
        var info = new NativeMethods.MONITORINFO
        {
            cbSize = System.Runtime.InteropServices.Marshal.SizeOf<NativeMethods.MONITORINFO>(),
        };

        if (monitor != IntPtr.Zero && NativeMethods.GetMonitorInfo(monitor, ref info))
        {
            // 每个显示器的 DPI 不同：125% 的屏上 48 DIP 的任务栏占 60 物理像素，
            // 夹取算的是物理像素，所以这里必须拿真实 DPI，不能写死 96。
            var dpi = 96u;
            try
            {
                if (NativeMethods.GetDpiForMonitor(monitor, NativeMethods.MDT_EFFECTIVE_DPI, out var dpiX, out _)
                    == 0 && dpiX != 0)
                {
                    dpi = dpiX;
                }
            }
            catch (DllNotFoundException)
            {
                // Win8 以前没有 Shcore：保持 96，位置仍按物理像素处理，只是缩放显示不准。
            }

            return new MonitorArea(
                info.rcWork.Left,
                info.rcWork.Top,
                info.rcWork.Right,
                info.rcWork.Bottom,
                dpi);
        }

        // 拿不到就用主屏尺寸兜底，宁可位置保守也不要抛异常。
        return new MonitorArea(0, 0, 1920, 1080, 96);
    }

    /// <summary>
    /// 把期望矩形夹进工作区：先保证整块放得下，再保证至少 <see cref="MinVisibleExtent"/>
    /// 像素留在工作区内（窗口比屏幕还大时优先保左上角可见）。
    /// </summary>
    public static (int Left, int Top, int Width, int Height) Clamp(
        int left, int top, int width, int height, MonitorArea work)
    {
        var w = Math.Max(MinVisibleExtent, width);
        var h = Math.Max(MinVisibleExtent, height);

        // 尺寸不得超过工作区（再加 8px 余量交给窗口自身的最小尺寸约束）。
        w = Math.Min(w, work.Width);
        h = Math.Min(h, work.Height);

        var maxLeft = work.Right - MinVisibleExtent;
        var minLeft = work.Left - w + MinVisibleExtent;
        if (left > maxLeft)
        {
            left = work.Right - w;
        }

        if (left < minLeft)
        {
            left = work.Left;
        }

        // 再夹一次，确保不越界（窗口比屏幕窄时左右都放得下）。
        if (left + w > work.Right)
        {
            left = work.Right - w;
        }

        if (left < work.Left)
        {
            left = work.Left;
        }

        var maxTop = work.Bottom - MinVisibleExtent;
        var minTop = work.Top - h + MinVisibleExtent;
        if (top > maxTop)
        {
            top = work.Bottom - h;
        }

        if (top < minTop)
        {
            top = work.Top;
        }

        if (top + h > work.Bottom)
        {
            top = work.Bottom - h;
        }

        if (top < work.Top)
        {
            top = work.Top;
        }

        return (left, top, w, h);
    }

    /// <summary>窗口矩形（物理像素）。 <c>GetWindowRect</c> 在 Win10 起已含 DPI 感知。</summary>
    public static (int Left, int Top, int Width, int Height) GetWindowRect(IntPtr hwnd)
    {
        if (NativeMethods.GetWindowRect(hwnd, out var rect))
        {
            return (rect.Left, rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top);
        }

        return (0, 0, 0, 0);
    }

    /// <summary>把物理像素矩形直接应用到窗口，绕过 WPF 的 DIP 换算。</summary>
    public static void ApplyWindowRect(IntPtr hwnd, int left, int top, int width, int height)
    {
        NativeMethods.SetWindowPos(
            hwnd,
            IntPtr.Zero,
            left,
            top,
            width,
            height,
            NativeMethods.SWP_NOZORDER | NativeMethods.SWP_NOACTIVATE);
    }

    /// <summary>物理像素 → WPF DIP 的换算系数（按窗口所在显示器的 DPI）。</summary>
    public static double DeviceScale(Visual visual)
    {
        var source = PresentationSource.FromVisual(visual);
        var matrix = source?.CompositionTarget?.TransformToDevice;
        return matrix?.M11 ?? 1.0;
    }

    /// <summary>取窗口 DPI 缩放（用于把 DIP 尺寸换成物理像素尺寸）。</summary>
    public static double DpiScaleForWindow(IntPtr hwnd)
    {
        var dpi = NativeMethods.GetDpiForWindow(hwnd);
        return dpi == 0 ? 1.0 : dpi / 96.0;
    }
}
