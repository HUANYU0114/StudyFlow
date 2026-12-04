using System.Diagnostics;
using System.IO;
using System.Text.Json;
using StudyFlow.Widget.Models;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Config;
using StudyFlow.Widget.Diagnostics;
using StudyFlow.Widget.Shell;
using StudyFlow.Widget.ViewModels;
using StudyFlow.Widget.Views;

namespace StudyFlow.Widget;

/// <summary>
/// 组合根：把配置、桥接、视图模型、窗口、托盘接起来，管生命周期。
/// 刻意不用依赖注入容器——依赖关系是固定的十来个对象，手工装配更清楚。
/// </summary>
public sealed class DrawerApp : IDisposable
{
    private readonly AppOptions _options;
    private readonly LogFile _log;

    private DrawerConfig _config = new();
    private FeedStore? _feedStore;
    private EndpointWatcher? _endpointWatcher;
    private OptimisticStore? _optimistic;
    private IpcClient? _ipc;
    private ActionDispatcher? _dispatcher;
    private DrawerViewModel? _viewModel;
    private DesktopLayer? _layer;
    private DrawerWindow? _window;
    private const string AppearanceFile = "drawer.appearance.json";
    private FileSystemWatcher? _appearanceWatch;
    private DispatcherTimer? _appearanceReloadTimer;
    private string? _appliedAppearance;
    private FileSystemWatcher? _settingsWatch;
    private DispatcherTimer? _exitTimer;
    private bool _disposed;
    private bool _exiting;

    public DrawerApp(AppOptions options)
    {
        _options = options;
        _log = new LogFile(echoToConsole: options.LogToConsole);
    }

    /// <summary>启动日志的第一段：把"这次到底跑在哪条桌面层路径上"写清楚。</summary>
    public void Initialize()
    {
        WidgetPaths.EnsureRoot(_log.Write);

        _config = DrawerConfig.Load();
        ReloadAppearance();

        if (_options.NoAnimation)
        {
            _config.ReduceMotion = true;
            _config.ExpandAnimationMs = 0;
            _config.CollapseAnimationMs = 0;
        }

        // Explicit diagnostic launch only. A legacy fixed-open preference
        // must not disable ordinary hover after upgrading.
        _config.IsPinnedExpanded = _options.StartPinned;

        _feedStore = new FeedStore();
        _endpointWatcher = new EndpointWatcher();
        _optimistic = new OptimisticStore();
        _ipc = new IpcClient();
        _dispatcher = new ActionDispatcher(_ipc, _optimistic, _log.Write);
        _viewModel = new DrawerViewModel(_feedStore, _endpointWatcher, _optimistic, _dispatcher, _config);

        var forced = ParseStrategy(_options.Layer ?? _config.LayerStrategy);
        _window = new DrawerWindow(_viewModel, _config, forced, _log.Write);
        _layer = _window.Layer;

        _window.SettingsRequested += (_, _) => ShowSettings();

        _log.Write("=== StudyFlow 桌面抽屉启动 ===");
        _log.Write($"进程 PID={Environment.ProcessId} 版本={typeof(DrawerApp).Assembly.GetName().Version}");
        _log.Write($"共享目录={WidgetPaths.Root}（夹具模式={WidgetPaths.IsOverridden}）");
        _log.Write($"系统={_layer.Os}");

    }

    /// <summary>显示窗口并启动数据监听。必须已有 WPF Application 与消息循环。</summary>
    public void Show()
    {
        _window!.Show();
        _viewModel!.Start();
        _settingsWatch = new FileSystemWatcher(WidgetPaths.Root, "disable.request") { EnableRaisingEvents = true };
        _settingsWatch.Created += (_, e) => _window!.Dispatcher.BeginInvoke(new Action(() =>
        {
            if (_disposed || _exiting) return;
            try { File.Delete(e.FullPath); } catch (IOException) { return; }
            Exit();
        }));
        // Watch the directory so a rename from the temporary file cannot be
        // filtered out. Read the committed file after the notification burst.
        var dispatcher = _window.Dispatcher;
        _appearanceReloadTimer = new DispatcherTimer(DispatcherPriority.Background)
        {
            Interval = TimeSpan.FromMilliseconds(80),
        };
        _appearanceReloadTimer.Tick += (_, _) =>
        {
            _appearanceReloadTimer.Stop();
            if (!_disposed && !_exiting && ReloadAppearance()) _window.ApplyConfig();
        };
        void ScheduleAppearance() => dispatcher.BeginInvoke(new Action(() =>
        {
            if (_disposed || _exiting) return;
            _appearanceReloadTimer.Stop();
            _appearanceReloadTimer.Start();
        }));
        void OnAppearanceChange(object _, FileSystemEventArgs e)
        {
            if (string.Equals(e.Name, AppearanceFile, StringComparison.OrdinalIgnoreCase))
                ScheduleAppearance();
        }
        _appearanceWatch = new FileSystemWatcher(WidgetPaths.Root)
        {
            NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite,
        };
        _appearanceWatch.Created += OnAppearanceChange;
        _appearanceWatch.Changed += OnAppearanceChange;
        _appearanceWatch.Renamed += OnAppearanceChange;
        _appearanceWatch.Error += (_, _) => ScheduleAppearance();
        _appearanceWatch.EnableRaisingEvents = true;
        if (ReloadAppearance()) _window.ApplyConfig();

        // Show() 会把窗口抬到普通窗口顶部，Attach 时压的底就白做了。
        // 排到 Loaded 优先级再压一次（那时 ShowWindow 的抬升已经生效）。
        ReassertZOrderSoon();

        if (_options.StartExpanded && !_options.StartPinned)
        {
            _window.ForceExpanded(true);
        }

        if (_options.ExitAfterMs > 0)
        {
            _exitTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(_options.ExitAfterMs) };
            _exitTimer.Tick += (_, _) =>
            {
                _exitTimer!.Stop();
                Exit();
            };
            _exitTimer.Start();
        }

        if (!string.IsNullOrWhiteSpace(_options.CaptureDir))
        {
            ScheduleCapture(_options.CaptureDir!);
        }
    }

    /// <summary>把"重新压回桌面层"排到当前一轮消息之后，确保 ShowWindow 已经改完 Z 序。</summary>
    private void ReassertZOrderSoon()
    {
        _window!.Dispatcher.BeginInvoke(
            new Action(() =>
            {
                if (_disposed || _layer is null)
                {
                    return;
                }

                _layer.ReassertZOrder();
            }),
            DispatcherPriority.Loaded);
    }

    /// <summary>自动采集证据：等动画稳定 → 三条路径各出一张图 → 退出。</summary>
    private void ScheduleCapture(string directory)
    {
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(_options.CaptureDelayMs) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();

            try
            {
                Directory.CreateDirectory(directory);
                var hwnd = new WindowInteropHelper(_window!).Handle;
                var suffix = _options.StartExpanded || _options.StartPinned ? "expanded" : "collapsed";

                var visual = WindowCapture.CaptureVisual(_window!, Path.Combine(directory, $"drawer-{suffix}-visual.png"), null, _options.CaptureScale);
                _log.Write($"截图(visual)：{visual}");

                try
                {
                    var windowPng = WindowCapture.CaptureWindow(hwnd, Path.Combine(directory, $"drawer-{suffix}-window.png"));
                    _log.Write($"截图(PrintWindow)：{windowPng}");
                }
                catch (Exception ex)
                {
                    _log.Write($"截图(PrintWindow) 失败：{ex.Message}");
                }

                try
                {
                    var bounds = WindowCapture.GetBounds(hwnd);
                    var screen = WindowCapture.CaptureScreen(
                        Path.Combine(directory, $"drawer-{suffix}-screen.png"), bounds);
                    _log.Write($"截图(整屏)：{screen}");
                }
                catch (Exception ex)
                {
                    _log.Write($"截图(整屏) 失败：{ex.Message}");
                }

                if (_options.CaptureFullScreen)
                {
                    try
                    {
                        var full = WindowCapture.CaptureScreen(
                            Path.Combine(directory, $"screen-full-{suffix}.png"));
                        _log.Write($"截图(整屏全幅)：{full}");
                    }
                    catch (Exception ex)
                    {
                        _log.Write($"截图(整屏全幅) 失败：{ex.Message}");
                    }
                }

                _log.Write($"几何：{DescribeGeometry()}");
                _log.Write($"内容度量：{_window!.DescribeLayout()}");
            }
            catch (Exception ex)
            {
                _log.Write($"截图流程异常：{ex}");
            }
            finally
            {
                Exit();
            }
        };

        timer.Start();
    }

    private string DescribeGeometry()
    {
        var hwnd = new WindowInteropHelper(_window!).Handle;
        var bounds = WindowCapture.GetBounds(hwnd);
        var work = MonitorGeometry.WorkAreaFromWindow(hwnd);
        var dpi = MonitorGeometry.DpiScaleForWindow(hwnd);

        return $"rect=({bounds.Left},{bounds.Top},{bounds.Width}×{bounds.Height}) " +
               $"work={work} dpi={dpi:P0} 策略={_layer!.Strategy} 宿主={_layer.HostDescription} Z={_layer.ZOrderNote} " +
               $"可见={_window!.IsVisible} 顶层位次={DesktopWindowProbe.Neighborhood(hwnd)}";
    }

    private void ShowSettings() => LaunchMainWindow("--widget-settings");

    private bool ReloadAppearance()
    {
        var path = Path.Combine(WidgetPaths.Root, AppearanceFile);
        if (!File.Exists(path)) return false;
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(file);
            var json = reader.ReadToEnd();
            if (json == _appliedAppearance) return false;
            var appearance = JsonSerializer.Deserialize<DrawerConfig>(json, Json.Options);
            if (appearance is null) return false;
            _config.ApplyAppearance(appearance);
            if (_options.NoAnimation) _config.ReduceMotion = true;
            _appliedAppearance = json;
            return true;
        }
        catch (Exception error) when (error is IOException or JsonException or UnauthorizedAccessException)
        {
            _log.Write($"读取外观配置失败：{error.Message}");
            return false;
        }
    }

    private void LaunchMainWindow(string arguments)
    {
        var host = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "studyflow.exe"));
        if (File.Exists(host)) Process.Start(new ProcessStartInfo(host, arguments) { UseShellExecute = true });
    }

    private static LayerStrategy? ParseStrategy(string? value) => value switch
    {
        "shellOwner" => LayerStrategy.ShellOwner,
        "workerW" => LayerStrategy.WorkerWOwner,
        "insertBefore" => LayerStrategy.InsertBeforeDesktopView,
        "fallback" => LayerStrategy.FallbackBottom,
        _ => null, // auto
    };

    public void Exit()
    {
        if (_exiting) return;
        _exiting = true;
        _settingsWatch?.Dispose();
        _log.Write("准备退出：保存配置并停止监听");
        _config.Save();

        _exitTimer?.Stop();
        _appearanceReloadTimer?.Stop();
        _appearanceWatch?.Dispose();

        _window?.Close();

        Application.Current?.Shutdown();
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;

        _exitTimer?.Stop();
        _viewModel?.Dispose();
        _layer?.Dispose();
        _ipc?.Dispose();
        _log.Write("已退出");
        _log.Dispose();
    }
}
