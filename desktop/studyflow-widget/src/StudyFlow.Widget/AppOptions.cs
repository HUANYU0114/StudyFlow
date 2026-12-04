using StudyFlow.Widget.Bridge;

namespace StudyFlow.Widget;

/// <summary>
/// 命令行参数。抽屉正式运行时不需要任何参数；这些开关用于**自动化验证与证据采集**，
/// 让"截图 / 性能采样 / 桌面层探测"可以在不手工点鼠标的情况下复现。
/// </summary>
public sealed class AppOptions
{
    /// <summary>覆盖共享数据目录（等价于设置 STUDYFLOW_WIDGET_DIR）。</summary>
    public string? WidgetDir { get; private set; }

    /// <summary>强制桌面层路径：auto / shellOwner / workerW / insertBefore / fallback。</summary>
    public string? Layer { get; private set; }

    /// <summary>截取窗口图像到该目录后退出。</summary>
    public string? CaptureDir { get; private set; }

    /// <summary>截图前等待时间（毫秒），留出动画与首帧渲染。</summary>
    public int CaptureDelayMs { get; private set; } = 1200;

    /// <summary>额外截一张整屏（含桌面图标与其它窗口），用于证明桌面层位置正确。</summary>
    public bool CaptureFullScreen { get; private set; }

    /// <summary>visual 截图倍率（默认 2 倍，字看得清；排查像素问题时可以调到 4）。</summary>
    public double CaptureScale { get; private set; } = 2;

    /// <summary>启动即展开（用于截展开态）。</summary>
    public bool StartExpanded { get; private set; }

    /// <summary>启动即固定展开。</summary>
    public bool StartPinned { get; private set; }

    /// <summary>关闭动画（截图更稳定）。</summary>
    public bool NoAnimation { get; private set; }

    public bool NoTray { get; private set; }

    public int? OwnerProcessId { get; private set; }

    /// <summary>自动退出（毫秒）。0 表示不自动退出。</summary>
    public int ExitAfterMs { get; private set; }

    public bool LogToConsole { get; private set; }

    /// <summary>允许同机多实例（自检与截图时避免被单实例锁挡住）。</summary>
    public bool AllowMultiple { get; private set; }

    /// <summary>只打印环境探测结果后退出，不创建窗口。</summary>
    public bool DiagnoseOnly { get; private set; }

    /// <summary>把探测结果同时写到这个文件（GUI 进程没有 stdout，重定向抓不到）。</summary>
    public string? DiagOut { get; private set; }

    public static AppOptions Parse(string[] args)
    {
        var options = new AppOptions();

        for (var i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--widget-dir" when i + 1 < args.Length:
                    options.WidgetDir = args[++i];
                    break;
                case "--layer" when i + 1 < args.Length:
                    options.Layer = args[++i];
                    break;
                case "--capture" when i + 1 < args.Length:
                    options.CaptureDir = args[++i];
                    break;
                case "--capture-delay" when i + 1 < args.Length:
                    options.CaptureDelayMs = int.TryParse(args[++i], out var delay) ? delay : 1200;
                    break;
                case "--exit-after" when i + 1 < args.Length:
                    options.ExitAfterMs = int.TryParse(args[++i], out var exit) ? exit : 0;
                    break;
                case "--expand":
                    options.StartExpanded = true;
                    break;
                case "--capture-full":
                    options.CaptureFullScreen = true;
                    break;
                case "--capture-scale" when i + 1 < args.Length:
                    options.CaptureScale = double.TryParse(args[++i], out var scale) && scale > 0 ? scale : 2;
                    break;
                case "--pin":
                    options.StartPinned = true;
                    break;
                case "--no-animation":
                    options.NoAnimation = true;
                    break;
                case "--owner-pid" when i + 1 < args.Length:
                    if (int.TryParse(args[++i], out var pid) && pid > 0) options.OwnerProcessId = pid;
                    break;
                case "--no-tray":
                    options.NoTray = true;
                    break;
                case "--log-console":
                    options.LogToConsole = true;
                    break;
                case "--allow-multiple":
                    options.AllowMultiple = true;
                    break;
                case "--diag":
                    options.DiagnoseOnly = true;
                    break;
                case "--version":
                    // 版本号只是诊断输出的第一行；与其单独开一条打印路径，不如复用 --diag。
                    options.DiagnoseOnly = true;
                    break;
                case "--diag-out" when i + 1 < args.Length:
                    options.DiagOut = args[++i];
                    options.DiagnoseOnly = true;
                    break;
            }
        }

        // 环境变量必须在任何代码读 WidgetPaths 之前设好。
        if (!string.IsNullOrWhiteSpace(options.WidgetDir))
        {
            Environment.SetEnvironmentVariable(WidgetPaths.RootOverrideVariable, options.WidgetDir);
        }

        return options;
    }
}
