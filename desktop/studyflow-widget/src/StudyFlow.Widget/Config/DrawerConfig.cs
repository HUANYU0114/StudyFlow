using System.Globalization;
using System.IO;
using System.Text.Json;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.Config;

/// <summary>
/// 抽屉自己的本机配置。与主程序的业务配置无关，也不进 <c>feed.json</c>。
///
/// <para><b>位置存物理像素</b>（<c>"px:1940,860"</c>），这是 DPI 从 100% 切到 150% 后
/// 位置不漂移的前提（报告 §5.6）。裸 <c>"1940,860"</c> 按 DIP 解析，只为兼容早期手写配置。</para>
/// </summary>
public sealed class DrawerConfig
{
    /// <summary>收起态左上角，物理像素。</summary>
    public string Position { get; set; } = string.Empty;

    /// <summary>展开态宽度（DIP）。</summary>
    public double Width { get; set; } = 320;

    /// <summary>展开态最大高度（DIP）。超出时列表滚动。</summary>
    public double MaxHeight { get; set; } = 420;

    /// <summary>用户主动固定展开（与悬停临时展开是两个独立状态位）。</summary>
    public bool IsPinnedExpanded { get; set; }

    // ---- 收起态信息条的各段可隐藏（PRD：可隐藏各项）----
    public bool ShowBrand { get; set; } = true;

    public bool ShowNextSchedule { get; set; } = true;

    public bool ShowTodoCount { get; set; } = true;

    public bool ShowExamCountdown { get; set; } = true;

    public bool ShowExams { get; set; } = true;
    public bool ShowSchedules { get; set; } = true;
    public bool ShowTodos { get; set; } = true;
    public bool ShowExamVenue { get; set; } = true;
    public int MaximumRows { get; set; } = 6;
    public int ExamRows { get; set; } = 6;
    public int ScheduleRows { get; set; } = 6;
    public int TodoRows { get; set; } = 6;
    public string FirstCategory { get; set; } = "exam";
    public bool LockPosition { get; set; }

    public bool HoverExpands { get; set; } = true;

    // ---- 外观独立于主程序 ----
    public double BackgroundOpacity { get; set; } = 0.92;

    public string AccentColor { get; set; } = "#9174D4";

    public double CornerRadius { get; set; } = 14;

    public double FontSize { get; set; } = 13;

    public bool DarkMode { get; set; }

    /// <summary>尊重系统"减少动画"设置的额外开关；默认跟随系统。</summary>
    public bool ReduceMotion { get; set; }

    /// <summary>
    /// 柔和外投影。默认关闭：实测打开会多占约 22 MB 工作集
    /// （WPF 位图效果要单独一张合成表面），而视觉增益很小——1px 描边已经够。
    /// 想开就开，代价已知。
    /// </summary>
    public bool EnableShadow { get; set; }

    /// <summary>
    /// 桌面层路径覆盖：<c>auto</c> / <c>shellOwner</c> / <c>workerW</c> / <c>insertBefore</c> / <c>fallback</c>。
    /// 默认 auto 按版本 + SKU 判定；真机比对时可强制指定。
    /// </summary>
    public string LayerStrategy { get; set; } = "auto";

    /// <summary>悬停展开延迟（毫秒）。报告实测值 120。</summary>
    public int ExpandDelayMs { get; set; } = 120;

    /// <summary>移出后收拢延迟（毫秒）。报告实测值 300。</summary>
    public int CollapseDelayMs { get; set; } = 300;

    /// <summary>展开动画时长（毫秒），PRD 要求 200–300ms。</summary>
    public int ExpandAnimationMs { get; set; } = 220;

    /// <summary>收拢动画时长（毫秒）。</summary>
    public int CollapseAnimationMs { get; set; } = 160;

    public static DrawerConfig Load()
    {
        var path = WidgetPaths.DrawerConfig;
        if (!File.Exists(path))
        {
            return new DrawerConfig();
        }

        try
        {
            var json = File.ReadAllText(path, System.Text.Encoding.UTF8);
            var config = JsonSerializer.Deserialize<DrawerConfig>(json, Json.Options);
            return (config ?? new DrawerConfig()).Sanitized();
        }
        catch (Exception)
        {
            // 配置坏了不阻断启动：用默认值覆盖写回。
            return new DrawerConfig();
        }
    }

    public void ApplyAppearance(DrawerConfig appearance)
    {
        Width = appearance.Width;
        MaxHeight = appearance.MaxHeight;
        ShowBrand = appearance.ShowBrand;
        ShowNextSchedule = appearance.ShowNextSchedule;
        ShowTodoCount = appearance.ShowTodoCount;
        ShowExamCountdown = appearance.ShowExamCountdown;
        ShowExams = appearance.ShowExams;
        ShowSchedules = appearance.ShowSchedules;
        ShowTodos = appearance.ShowTodos;
        ShowExamVenue = appearance.ShowExamVenue;
        MaximumRows = appearance.MaximumRows;
        ExamRows = appearance.ExamRows;
        ScheduleRows = appearance.ScheduleRows;
        TodoRows = appearance.TodoRows;
        FirstCategory = appearance.FirstCategory;
        HoverExpands = appearance.HoverExpands;
        LockPosition = appearance.LockPosition;
        BackgroundOpacity = appearance.BackgroundOpacity;
        AccentColor = appearance.AccentColor;
        CornerRadius = appearance.CornerRadius;
        FontSize = appearance.FontSize;
        DarkMode = appearance.DarkMode;
        ReduceMotion = appearance.ReduceMotion;
        EnableShadow = appearance.EnableShadow;
        LayerStrategy = appearance.LayerStrategy;
        ExpandDelayMs = appearance.ExpandDelayMs;
        CollapseDelayMs = appearance.CollapseDelayMs;
        ExpandAnimationMs = appearance.ExpandAnimationMs;
        CollapseAnimationMs = appearance.CollapseAnimationMs;
        Sanitized();
    }

    public void Save()
    {
        try
        {
            WidgetPaths.EnsureRoot();
            WidgetPaths.WriteAtomic(WidgetPaths.DrawerConfig, JsonSerializer.Serialize(Sanitized(), Json.Write));
        }
        catch (Exception)
        {
            // 配置写不进去不影响本次运行。
        }
    }

    /// <summary>夹取到合理区间，防止手改配置把窗口搞成 0 宽或全透明。</summary>
    public DrawerConfig Sanitized()
    {
        MaximumRows = Math.Clamp(MaximumRows, 1, 6);
        ExamRows = Math.Clamp(ExamRows, 1, 6);
        ScheduleRows = Math.Clamp(ScheduleRows, 1, 6);
        TodoRows = Math.Clamp(TodoRows, 1, 6);
        if (FirstCategory is not ("exam" or "schedule" or "todo")) FirstCategory = "exam";
        Width = Clamp(Width, 220, 640);
        MaxHeight = Clamp(MaxHeight, 200, 900);
        BackgroundOpacity = Clamp(BackgroundOpacity, 0.35, 1.0);
        CornerRadius = Clamp(CornerRadius, 0, 28);
        FontSize = Clamp(FontSize, 11, 20);
        ExpandDelayMs = (int)Clamp(ExpandDelayMs, 0, 1000);
        CollapseDelayMs = (int)Clamp(CollapseDelayMs, 0, 3000);
        ExpandAnimationMs = (int)Clamp(ExpandAnimationMs, 0, 600);
        CollapseAnimationMs = (int)Clamp(CollapseAnimationMs, 0, 600);

        if (string.IsNullOrWhiteSpace(AccentColor) || !AccentColor.StartsWith('#'))
        {
            AccentColor = "#9174D4";
        }

        LayerStrategy = LayerStrategy switch
        {
            "shellOwner" or "workerW" or "insertBefore" or "fallback" => LayerStrategy,
            _ => "auto",
        };

        return this;
    }

    private static double Clamp(double value, double min, double max) =>
        double.IsNaN(value) ? min : Math.Min(max, Math.Max(min, value));

    // ------------------------------------------------------------------
    // 位置编解码
    // ------------------------------------------------------------------

    /// <summary>写入物理像素坐标。</summary>
    public void SetPositionPixels(int left, int top) =>
        Position = string.Create(CultureInfo.InvariantCulture, $"px:{left},{top}");

    /// <summary>
    /// 解析位置。<paramref name="isPhysicalPixel"/> 为 false 表示这是早期的 DIP 值，调用方需要自行换算。
    /// </summary>
    public bool TryGetPosition(out int x, out int y, out bool isPhysicalPixel)
    {
        x = 0;
        y = 0;
        isPhysicalPixel = false;

        if (string.IsNullOrWhiteSpace(Position))
        {
            return false;
        }

        var text = Position.Trim();
        if (text.StartsWith("px:", StringComparison.OrdinalIgnoreCase))
        {
            isPhysicalPixel = true;
            text = text[3..];
        }

        var parts = text.Split(',');
        if (parts.Length != 2)
        {
            return false;
        }

        return int.TryParse(parts[0].Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out x)
               && int.TryParse(parts[1].Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out y);
    }
}
