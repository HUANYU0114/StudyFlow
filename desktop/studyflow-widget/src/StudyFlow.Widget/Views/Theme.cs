using System.Windows;
using System.Windows.Media;
using StudyFlow.Widget.Config;
using StudyFlow.Widget.Projection;

namespace StudyFlow.Widget.Views;

/// <summary>
/// 抽屉的配色与字体。刻意**不复用主程序的主题**：PRD 要求"背景透明度、色彩、字体、
/// 边框、圆角、模糊独立于主程序"，所以这里是一套自洽的令牌。
///
/// <para>字体只用系统字体回退（PRD：禁止内嵌无授权字体），中文优先 Microsoft YaHei UI，
/// 缺失时由 WPF 回退到系统默认。</para>
/// </summary>
public sealed class Theme
{
    public Theme(DrawerConfig config)
    {
        var accent = ParseColor(config.AccentColor, Color.FromRgb(0x91, 0x74, 0xD4));
        Accent = Frozen(accent);

        if (config.DarkMode)
        {
            var panel = Color.FromRgb(0x1D, 0x1A, 0x27);
            Surface = Frozen(WithAlpha(panel, config.BackgroundOpacity));
            Strong = Frozen(Color.FromRgb(0xEC, 0xEF, 0xF6));
            Muted = Frozen(Color.FromRgb(0xA6, 0xAF, 0xC0));
            Faint = Frozen(Color.FromRgb(0x71, 0x7B, 0x8C));
            Edge = Frozen(Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF));
        }
        else
        {
            var panel = Color.FromRgb(0xFA, 0xF9, 0xFE);
            Surface = Frozen(WithAlpha(panel, config.BackgroundOpacity));
            Strong = Frozen(Color.FromRgb(0x1B, 0x1F, 0x2A));
            Muted = Frozen(Color.FromRgb(0x59, 0x51, 0x66));
            Faint = Frozen(Color.FromRgb(0x92, 0x9B, 0xAA));
            Edge = Frozen(Color.FromArgb(0x22, 0x1B, 0x1F, 0x2A));
        }

        Warn = Frozen(Color.FromRgb(0xE0, 0x8A, 0x1E));
        ExamInk = Frozen(config.DarkMode ? Color.FromRgb(0xFF, 0xB7, 0xC2) : Color.FromRgb(0x9E, 0x31, 0x46));
        ExamSurface = Frozen(config.DarkMode ? Color.FromArgb(0x40, 0xD1, 0x5B, 0x74) : Color.FromArgb(0x23, 0xD1, 0x5B, 0x74));

        _dark = config.DarkMode;
    }

    private readonly bool _dark;

    /// <summary>
    /// 中文优先的字体链，不内嵌任何字体文件。
    ///
    /// <para>顺序很关键：行高由<b>首个</b>字体族决定，而中文 UI 全是汉字。
    /// 若把 Segoe UI 放第一位，行高按西文字体算（约 1.35em），汉字回退字体的字身更高，
    /// 下半截就会被按行盒裁掉——这正是"字被切掉一截"的成因。以雅黑打头，行高与汉字对齐。</para>
    /// </summary>
    public static FontFamily FontFamily { get; } = new("Microsoft YaHei UI, Microsoft YaHei, Segoe UI, SimSun");

    public Brush Surface { get; }

    public Brush Edge { get; }

    public Brush Strong { get; }

    public Brush Muted { get; }

    public Brush Faint { get; }

    public Brush Accent { get; }

    public Brush Warn { get; }
    public Brush ExamInk { get; }
    public Brush ExamSurface { get; }

    public Brush BadgeBackground(BadgeTone tone) => tone switch
    {
        BadgeTone.Danger => Frozen(_dark
            ? Color.FromArgb(0x33, 0xEF, 0x53, 0x50)
            : Color.FromArgb(0x1F, 0xC6, 0x28, 0x28)),
        BadgeTone.Warn => Frozen(_dark
            ? Color.FromArgb(0x33, 0xFF, 0xB7, 0x4D)
            : Color.FromArgb(0x1F, 0xB2, 0x6A, 0x00)),
        BadgeTone.Accent => Frozen(_dark
            ? Color.FromArgb(0x38, 0x91, 0x74, 0xD4)
            : Color.FromArgb(0x1A, 0x91, 0x74, 0xD4)),
        BadgeTone.Neutral => Frozen(_dark
            ? Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF)
            : Color.FromArgb(0x12, 0x1B, 0x1F, 0x2A)),
        _ => Brushes.Transparent,
    };

    public Brush BadgeForeground(BadgeTone tone) => tone switch
    {
        BadgeTone.Danger => Frozen(Color.FromRgb(0xD3, 0x3B, 0x36)),
        BadgeTone.Warn => Frozen(Color.FromRgb(0xB2, 0x6A, 0x00)),
        BadgeTone.Accent => Accent,
        _ => Muted,
    };

    private static Color WithAlpha(Color color, double opacity)
    {
        var clamped = Math.Clamp(opacity, 0.05, 1.0);
        return Color.FromArgb((byte)Math.Round(255 * clamped), color.R, color.G, color.B);
    }

    private static Color ParseColor(string hex, Color fallback)
    {
        try
        {
            return (Color)ColorConverter.ConvertFromString(hex);
        }
        catch (Exception)
        {
            return fallback;
        }
    }

    private static Brush Frozen(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }
}
