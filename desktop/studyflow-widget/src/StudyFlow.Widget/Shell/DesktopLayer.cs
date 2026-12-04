using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;

namespace StudyFlow.Widget.Shell;

/// <summary>
/// 把 WPF 窗口挂到桌面层（"桌面上的一块玻璃"），而不是置顶层。
///
/// <para><b>为什么是桌面层而不是"置顶 + 检测全屏"</b>：挂在桌面层的窗口天然被任何应用窗口
/// 覆盖，全屏游戏 / 视频 / 演示不需要任何检测或让步（报告 §5.7）。检测方案要处理独占全屏、
/// 无边框全屏、多显示器全屏、反作弊，永远有漏网的。</para>
///
/// <para><b>三条路径</b>（报告 §5.2）：Win11 走 owner=Progman；Win10 桌面视图迁到独立 WorkerW 时
/// owner 要重解析；Win11 23H2 Pro Workstation 走"插在桌面视图之上 + 持续维护"。本类把三条都实现，
/// 由 <see cref="OsProfile"/> 选路径，并允许用配置强制指定以便真机比对。</para>
///
/// <para><b>点击不污染 Shell 的 last active popup</b>：输入开始时临时摘掉 owner，输入结束后挂回；
/// 同时 <c>WM_MOUSEACTIVATE</c> 返回 <c>MA_NOACTIVATE</c>。三步缺任一步都会出现"Win+D 后组件被选中"。</para>
/// </summary>
public sealed class DesktopLayer : IDisposable
{
    private readonly Window _window;
    private readonly Action<string> _log;

    private IntPtr _hwnd;
    private IntPtr _desktopHost;      // Progman 或承载 SHELLDLL_DefView 的 WorkerW
    private IntPtr _appliedOwner;
    private bool _inputActive;
    private bool _attached;
    private IntPtr _foregroundHook;
    private NativeMethods.WinEventProc? _foregroundProc;

    public DesktopLayer(Window window, LayerStrategy? forced, Action<string>? log = null)
    {
        _window = window;
        _log = log ?? (_ => { });
        Os = OsProfile.Detect();
        Strategy = forced ?? Os.Strategy;
        StrategyNote = forced is null
            ? Os.StrategyReason
            : $"配置强制 {forced}（自动判定本应为 {Os.Strategy}）";
    }

    public OsProfile Os { get; }

    public LayerStrategy Strategy { get; }

    public string StrategyNote { get; }

    /// <summary>当前是否处于"为输入临时摘掉 owner"的状态。</summary>
    public bool IsInputDetached => _inputActive;

    public string HostDescription { get; private set; } = "未解析";

    /// <summary>最近一次 Z 序施加结果，用于诊断与截图说明。</summary>
    public string ZOrderNote { get; private set; } = "未施加";

    /// <summary>在窗口 <c>SourceInitialized</c>（拿到 HWND）之后、<c>Show()</c> 之前调用。</summary>
    public void Attach()
    {
        if (_attached)
        {
            return;
        }

        _hwnd = new WindowInteropHelper(_window).Handle;
        if (_hwnd == IntPtr.Zero)
        {
            throw new InvalidOperationException("HWND 尚未创建，无法挂载桌面层");
        }

        ApplyExtendedStyles();
        ResolveDesktopHost();
        ApplyZOrder();
        HookForeground();
        _attached = true;

        _log($"桌面层已挂载：{Os}");
        _log($"策略来源：{StrategyNote}");
        _log($"桌面视图宿主：{HostDescription}");
        _log($"Z 序：{ZOrderNote}");

        // 亲眼确认结果：EnumWindows 按"上层→下层"返回，位置号越小越靠上。
        _log($"顶层位置：{DesktopWindowProbe.Neighborhood(_hwnd)}");
    }

    // ------------------------------------------------------------------
    // 样式
    // ------------------------------------------------------------------

    /// <summary>
    /// 不进 Alt+Tab、点击不激活、不占任务栏。
    /// <c>WS_EX_TOOLWINDOW</c> 同时把它从任务栏移除；<c>WS_EX_NOACTIVATE</c> 让点击不夺焦点。
    /// </summary>
    private void ApplyExtendedStyles()
    {
        var ex = NativeMethods.GetWindowLongPtr(_hwnd, NativeMethods.GWL_EXSTYLE).ToInt64();
        ex |= NativeMethods.WS_EX_TOOLWINDOW;
        ex |= NativeMethods.WS_EX_NOACTIVATE;
        ex &= ~NativeMethods.WS_EX_APPWINDOW;
        NativeMethods.SetWindowLongPtr(_hwnd, NativeMethods.GWL_EXSTYLE, (IntPtr)ex);
    }

    // ------------------------------------------------------------------
    // 桌面视图宿主解析
    // ------------------------------------------------------------------

    private void ResolveDesktopHost()
    {
        var progman = NativeMethods.GetShellWindow();
        if (progman == IntPtr.Zero)
        {
            _desktopHost = IntPtr.Zero;
            HostDescription = "GetShellWindow() 返回 0（Explorer 未运行？）";
            return;
        }

        // Progman 里直接有 DefView：桌面视图还在 Progman 上。
        if (NativeMethods.FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero)
        {
            _desktopHost = progman;
            HostDescription = $"Progman 0x{progman.ToInt64():X}（含 SHELLDLL_DefView）";
            return;
        }

        // 否则桌面视图已迁到独立 WorkerW：枚举顶层窗口找"可见且含 SHELLDLL_DefView"的 WorkerW。
        // 只枚举现有窗口，不创建 WorkerW、不发未公开消息。
        var found = IntPtr.Zero;
        var buffer = new StringBuilder(64);
        NativeMethods.EnumWindows((hwnd, _) =>
        {
            buffer.Clear();
            if (NativeMethods.GetClassName(hwnd, buffer, buffer.Capacity) <= 0)
            {
                return true;
            }

            if (!buffer.ToString().Equals("WorkerW", StringComparison.Ordinal)
                || !NativeMethods.IsWindowVisible(hwnd))
            {
                return true;
            }

            if (NativeMethods.FindWindowEx(hwnd, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero)
            {
                found = hwnd;
                return false;
            }

            return true;
        }, IntPtr.Zero);

        if (found != IntPtr.Zero)
        {
            _desktopHost = found;
            HostDescription = $"WorkerW 0x{found.ToInt64():X}（含 SHELLDLL_DefView，桌面视图已迁移）";

            // 路径一的判定只看版本；若 Win11 上其实也发生了迁移，owner 必须跟着走，
            // 否则窗口会压不住桌面表面。这里做一次保守修正并记日志。
            return;
        }

        _desktopHost = progman;
        HostDescription = $"Progman 0x{progman.ToInt64():X}（未找到含 DefView 的 WorkerW，回退 Progman）";
    }

    // ------------------------------------------------------------------
    // Z 序
    // ------------------------------------------------------------------

    /// <summary>
    /// 重新把窗口压回桌面层。
    ///
    /// <para><b>为什么需要</b>：<see cref="Attach"/> 在 <c>Show()</c> 之前就把窗口压到了最底，
    /// 但 <c>Show()</c> 内部走的是 <c>ShowWindow</c>，Windows 会把刚显示的窗口抬到普通窗口的顶部
    /// ——之前实测 Z 序从"紧贴 WorkerW 上方"跳到第 49/504 位，整块抽屉就浮在记事本、浏览器之上，
    /// 与"桌面层"的语义正好相反。所以显示完成之后必须再压一次。</para>
    /// </summary>
    public void ReassertZOrder()
    {
        if (!_attached || _hwnd == IntPtr.Zero || _inputActive)
        {
            return;
        }

        ApplyZOrder();
        _log($"Z 序复核：{ZOrderNote}；{DesktopWindowProbe.Neighborhood(_hwnd, 4)}");
    }

    private void ApplyZOrder()
    {
        switch (Strategy)
        {
            case LayerStrategy.InsertBeforeDesktopView:
                InsertAboveDesktopView();
                break;

            case LayerStrategy.ShellOwner:
            case LayerStrategy.WorkerWOwner:
                if (_desktopHost != IntPtr.Zero)
                {
                    SetOwner(_desktopHost);
                    PushToBottom();
                }
                else
                {
                    PushToBottom();
                }

                break;

            default:
                PushToBottom();
                break;
        }
    }

    private void SetOwner(IntPtr owner)
    {
        NativeMethods.SetWindowLongPtr(_hwnd, NativeMethods.GWLP_HWNDPARENT, owner);
        _appliedOwner = owner;
    }

    /// <summary>
    /// 压到普通 Z 序最底。被 Shell owner 拥有的窗口始终画在 owner 之上，
    /// 所以"最底"仍然看得见，同时任何应用窗口都盖在它上面。
    /// </summary>
    private void PushToBottom()
    {
        var ok = NativeMethods.SetWindowPos(
            _hwnd,
            NativeMethods.HWND_BOTTOM,
            0, 0, 0, 0,
            NativeMethods.SWP_NOMOVE | NativeMethods.SWP_NOSIZE | NativeMethods.SWP_NOACTIVATE);

        ZOrderNote = ok ? "HWND_BOTTOM" : $"HWND_BOTTOM 失败，err={Marshal.GetLastWin32Error()}";
    }

    /// <summary>
    /// 路径三：插到桌面视图宿主**之前**（Z 序里紧贴其上）。
    /// 宿主的 <c>GW_HWNDPREV</c> 是它上面那个窗口；把本窗口插在那个窗口之下即紧贴宿主之上。
    /// 若那个窗口是 topmost，改插到非置顶带顶部，否则本窗口会被一起带进置顶带。
    /// </summary>
    private void InsertAboveDesktopView()
    {
        if (_desktopHost == IntPtr.Zero)
        {
            PushToBottom();
            return;
        }

        var above = NativeMethods.GetWindow(_desktopHost, NativeMethods.GW_HWNDPREV);
        if (above == _hwnd)
        {
            ZOrderNote = "已在桌面视图正上方";
            return;
        }

        if (above == IntPtr.Zero)
        {
            // 宿主已是最底：直接压底即可。
            PushToBottom();
            ZOrderNote = "宿主已是最底 → HWND_BOTTOM";
            return;
        }

        var insertAfter = IsTopMost(above) ? NativeMethods.HWND_NOTOPMOST : above;
        var ok = NativeMethods.SetWindowPos(
            _hwnd,
            insertAfter,
            0, 0, 0, 0,
            NativeMethods.SWP_NOMOVE | NativeMethods.SWP_NOSIZE | NativeMethods.SWP_NOACTIVATE);

        ZOrderNote = ok
            ? $"插入到 0x{above.ToInt64():X} 之下（紧贴桌面视图上方）{(IsTopMost(above) ? "，因前窗为 topmost 改用 HWND_NOTOPMOST" : string.Empty)}"
            : $"插入失败，err={Marshal.GetLastWin32Error()}";
    }

    private static bool IsTopMost(IntPtr hwnd)
    {
        const long WS_EX_TOPMOST = 0x00000008;
        var ex = NativeMethods.GetWindowLongPtr(hwnd, NativeMethods.GWL_EXSTYLE).ToInt64();
        return (ex & WS_EX_TOPMOST) != 0;
    }

    // ------------------------------------------------------------------
    // 输入前后的 owner 摘挂（防"Win+D 后组件被选中"）
    // ------------------------------------------------------------------

    /// <summary>收到鼠标激活消息前调用：临时摘掉 owner，让 Shell 不把我们记成 last active popup。</summary>
    public void BeginInput()
    {
        if (!_attached || _inputActive)
        {
            return;
        }

        _inputActive = true;

        if (Strategy is LayerStrategy.ShellOwner or LayerStrategy.WorkerWOwner)
        {
            // 保持 Z 序不动：改 Z 序会在交互中造成跳动。
            NativeMethods.SetWindowLongPtr(_hwnd, NativeMethods.GWLP_HWNDPARENT, IntPtr.Zero);
        }
    }

    /// <summary>鼠标交互完整结束后调用：把 owner 挂回，并重新压底。</summary>
    public void EndInput()
    {
        if (!_attached || !_inputActive)
        {
            return;
        }

        _inputActive = false;

        if (Strategy is LayerStrategy.ShellOwner or LayerStrategy.WorkerWOwner)
        {
            if (_desktopHost != IntPtr.Zero)
            {
                SetOwner(_desktopHost);
            }

            PushToBottom();
        }
    }

    // ------------------------------------------------------------------
    // 前台变化：Explorer 重启、Win+D、桌面被激活
    // ------------------------------------------------------------------

    private void HookForeground()
    {
        _foregroundProc = OnForegroundChanged;
        _foregroundHook = NativeMethods.SetWinEventHook(
            NativeMethods.EVENT_SYSTEM_FOREGROUND,
            NativeMethods.EVENT_SYSTEM_FOREGROUND,
            IntPtr.Zero,
            _foregroundProc,
            0,
            0,
            NativeMethods.WINEVENT_OUTOFCONTEXT | NativeMethods.WINEVENT_SKIPOWNPROCESS);
    }

    private void OnForegroundChanged(
        IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint thread, uint time)
    {
        // WinEvent 回调在线程池线程上；窗口操作必须回 UI 线程。
        _window.Dispatcher.BeginInvoke(new Action(() =>
        {
            if (!_attached)
            {
                return;
            }

            var previousHost = _desktopHost;
            ResolveDesktopHost();

            // Explorer 重启会重建 Progman/WorkerW，句柄变了必须重新挂 owner。
            var hostChanged = previousHost != _desktopHost;
            if (hostChanged)
            {
                _log($"桌面视图宿主变更：0x{previousHost.ToInt64():X} → 0x{_desktopHost.ToInt64():X}（Explorer 重启？）");
            }

            if (_inputActive)
            {
                return;
            }

            switch (Strategy)
            {
                case LayerStrategy.InsertBeforeDesktopView:
                    // 路径三的"持续维护"：系统会打乱 Z 序，前台变化时重新插入。
                    InsertAboveDesktopView();
                    break;

                case LayerStrategy.ShellOwner:
                case LayerStrategy.WorkerWOwner:
                    if (hostChanged && _desktopHost != IntPtr.Zero)
                    {
                        SetOwner(_desktopHost);
                    }

                    PushToBottom();
                    break;
            }
        }));
    }

    /// <summary>显示器配置变化后重新压一次 Z 序（不做几何修正，几何由 <see cref="MonitorGeometry"/> 负责）。</summary>
    public void Reassert()
    {
        if (!_attached || _inputActive)
        {
            return;
        }

        ResolveDesktopHost();
        ApplyZOrder();
    }

    /// <summary>该 HWND 是否是桌面（Progman / WorkerW）——用于判断"Win+D 之后是否已回到桌面"。</summary>
    public static bool IsDesktopWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
        {
            return false;
        }

        if (hwnd == NativeMethods.GetShellWindow())
        {
            return true;
        }

        var buffer = new StringBuilder(64);
        return NativeMethods.GetClassName(hwnd, buffer, buffer.Capacity) > 0
               && buffer.ToString().Equals("WorkerW", StringComparison.Ordinal);
    }

    public void Dispose()
    {
        if (_foregroundHook != IntPtr.Zero)
        {
            NativeMethods.UnhookWinEvent(_foregroundHook);
            _foregroundHook = IntPtr.Zero;
        }

        _foregroundProc = null;
        _attached = false;
    }
}
