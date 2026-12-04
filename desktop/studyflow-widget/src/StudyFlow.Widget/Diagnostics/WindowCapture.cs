using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
// GDI+ 与 WPF 各有一套 PixelFormat，这里显式消歧：GDI+ 用于 Bitmap，WPF 用于 WriteableBitmap。
using GdiPixelFormat = System.Drawing.Imaging.PixelFormat;

namespace StudyFlow.Widget.Diagnostics;

/// <summary>
/// 把抽屉窗口的真实像素保存成 PNG，用于交付证据。
///
/// <para>两条独立的采集路径，互为对照：
/// <list type="number">
/// <item><c>PrintWindow(PW_RENDERFULLCONTENT)</c>——让 DWM 直接渲染该窗口到内存 DC，得到"系统眼里这个窗口长什么样"。</item>
/// <item><c>RenderTargetBitmap</c>——走 WPF 渲染管线，得到"WPF 自己画出了什么"，并且能保留透明通道。</item>
/// </list>
/// 两条都出图，才能排除"截图工具把透明窗口截成黑色"这类假象。</para>
/// </summary>
public static class WindowCapture
{
    private const uint PW_RENDERFULLCONTENT = 0x00000002;

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    /// <summary>路径 1：DWM 渲染该窗口到 PNG。</summary>
    public static string CaptureWindow(IntPtr hwnd, string path)
    {
        if (!GetWindowRect(hwnd, out var rect))
        {
            throw new InvalidOperationException("GetWindowRect 失败");
        }

        var width = Math.Max(1, rect.Right - rect.Left);
        var height = Math.Max(1, rect.Bottom - rect.Top);

        Directory.CreateDirectory(Path.GetDirectoryName(path)!);

        using var bitmap = new Bitmap(width, height, GdiPixelFormat.Format32bppArgb);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            var hdc = graphics.GetHdc();
            try
            {
                if (!PrintWindow(hwnd, hdc, PW_RENDERFULLCONTENT))
                {
                    throw new InvalidOperationException("PrintWindow 返回 false");
                }
            }
            finally
            {
                graphics.ReleaseHdc(hdc);
            }
        }

        bitmap.Save(path, ImageFormat.Png);
        return path;
    }

    /// <summary>
    /// 路径 2：WPF 渲染管线出图。先铺一层"桌面感的"浅灰蓝底，
    /// 这样半透明背景与圆角在图上能看出来（透明底 PNG 在一些看图器里会显示成纯黑）。
    /// </summary>
    public static string CaptureVisual(FrameworkElement element, string path, System.Windows.Media.Brush? backdrop = null, double scale = 1)
    {
        element.UpdateLayout();

        var width = Math.Max(1, (int)Math.Ceiling(element.ActualWidth));
        var height = Math.Max(1, (int)Math.Ceiling(element.ActualHeight));
        var ratio = scale <= 0 ? 1 : scale;

        var visual = new DrawingVisual();
        using (var context = visual.RenderOpen())
        {
            var background = backdrop ?? new LinearGradientBrush(
                System.Windows.Media.Color.FromRgb(0xE8, 0xEC, 0xF6),
                System.Windows.Media.Color.FromRgb(0xD3, 0xDA, 0xEA),
                45);

            context.DrawRectangle(background, null, new Rect(0, 0, width, height));
            context.DrawRectangle(
                new VisualBrush(element),
                null,
                new Rect(0, 0, width, height));
        }

        // 以 96*ratio 的 DPI 渲染，像素数是 ratio 倍，版面尺寸不变 —— 取证图放大看字不糊。
        var target = new RenderTargetBitmap(
            Math.Max(1, (int)Math.Ceiling(width * ratio)),
            Math.Max(1, (int)Math.Ceiling(height * ratio)),
            96 * ratio,
            96 * ratio,
            PixelFormats.Pbgra32);
        target.Render(visual);

        Directory.CreateDirectory(Path.GetDirectoryName(path)!);

        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(target));

        using var stream = new FileStream(path, FileMode.Create, FileAccess.Write);
        encoder.Save(stream);

        return path;
    }

    /// <summary>整屏截图（桌面层是否真的可见，只能整屏看）。</summary>
    public static string CaptureScreen(string path, Rectangle? region = null)
    {
        var bounds = region ?? System.Windows.Forms.SystemInformation.VirtualScreen;

        Directory.CreateDirectory(Path.GetDirectoryName(path)!);

        using var bitmap = new Bitmap(bounds.Width, bounds.Height, GdiPixelFormat.Format32bppArgb);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            graphics.CopyFromScreen(bounds.Left, bounds.Top, 0, 0, bitmap.Size);
        }

        bitmap.Save(path, ImageFormat.Png);
        return path;
    }

    /// <summary>窗口当前物理像素矩形，用于整屏截图时裁剪。</summary>
    public static Rectangle GetBounds(IntPtr hwnd)
    {
        if (!GetWindowRect(hwnd, out var rect))
        {
            return Rectangle.Empty;
        }

        return Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
    }
}
