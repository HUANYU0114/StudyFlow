using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Threading;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Config;
using StudyFlow.Widget.Models;
using StudyFlow.Widget.Projection;
using StudyFlow.Widget.Shell;
using StudyFlow.Widget.ViewModels;

namespace StudyFlow.Widget.Views;

/// <summary>
/// 桌面抽屉窗口。收起是横向信息条，展开是事项列表。
///
/// <para>界面全部用代码构建（无 XAML）：本机没有 .NET SDK 时 XAML 编译任务不可用，
/// 代码构建让同一份源码既能被 <c>dotnet build</c> 也能被单次编译器调用产出。
/// 样式全部显式，便于逐条对照 PRD。</para>
///
/// <para>窗口本身不激活（<c>WS_EX_NOACTIVATE</c> + <c>MA_NOACTIVATE</c>），
/// 所以所有交互都走鼠标事件与自定义拖动，不用 <c>DragMove()</c>。</para>
/// </summary>
public sealed class DrawerWindow : Window
{
    private readonly DrawerViewModel _vm;
    private readonly DesktopLayer _layer;
    private readonly DrawerConfig _config;
    private readonly Action<string> _log;
    private readonly LayerStrategy? _logStrategy;

    private readonly Border _root;
    private readonly Grid _collapsedPanel;
    private readonly Grid _expandedPanel;
    private readonly StackPanel _rowsPanel;
    private readonly TextBlock _brandText;
    private readonly TextBlock _nextScheduleText;
    private readonly TextBlock _todoCountText;
    private readonly Grid _examSummary;
    private readonly TextBlock _examText;
    private readonly TextBlock _examCountdown;
    private readonly TextBlock _statusText;
    private readonly TextBlock _overflowText;
    private readonly TextBlock _emptyText;
    private readonly TextBlock _headerBrand;
    private readonly StackPanel _headerButtons;
    private readonly Border[] _separators;
    private readonly ScrollViewer _scroll;

    private readonly DispatcherTimer _hoverTimer;
    private readonly DispatcherTimer _guardTimer;

    private bool _hoverExpanded;
    private bool _dragging;
    private bool _dragMoved;
    private Point _dragOrigin;
    private int _anchorLeft;
    private int _anchorTop;
    private int _dragStartLeft;
    private int _dragStartTop;
    private bool _animating;
    private bool _contextMenuOpen;
    private bool _suppressRefresh;
    private int _transition;
    private bool _positionApplied;

    public DrawerWindow(
        DrawerViewModel vm,
        DrawerConfig config,
        LayerStrategy? forcedStrategy = null,
        Action<string>? log = null)
    {
        _vm = vm;
        _config = config;
        _log = log ?? (_ => { });

        // 桌面层在窗口构造时就建好：它只保存 Window 引用，HWND 在 Attach() 里取，
        // 所以不存在"窗口还没创建句柄"的问题。
        _layer = new DesktopLayer(this, forcedStrategy, _log);
        _logStrategy = forcedStrategy;

        Title = "学序 · 桌面抽屉";
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ResizeMode = ResizeMode.NoResize;
        Topmost = false;
        WindowStartupLocation = WindowStartupLocation.Manual;
        SnapsToDevicePixels = true;
        UseLayoutRounding = true;
        SizeToContent = SizeToContent.Height;
        Width = _config.Width;

        var theme = new Theme(_config);

        // ---- 收起态 ----
        _brandText = Text("学序", 13, theme.Strong, FontWeights.SemiBold);
        _nextScheduleText = Text("无日程", 12, theme.Muted);
        _todoCountText = Text("0 项待办", 12, theme.Muted);
        _examText = Text("无考试", 12, theme.ExamInk, FontWeights.SemiBold);
        _examText.TextTrimming = TextTrimming.CharacterEllipsis;
        _examCountdown = Text("", 12, theme.ExamInk, FontWeights.SemiBold);
        _examCountdown.Margin = new Thickness(6, 0, 0, 0);
        _examSummary = new Grid { MaxWidth = 224 };
        _examSummary.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _examSummary.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(_examCountdown, 1);
        _examSummary.Children.Add(_examText);
        _examSummary.Children.Add(_examCountdown);

        var collapsedRow = new DockPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
        };
        _separators = new[] { Separator(theme), Separator(theme), Separator(theme) };
        collapsedRow.Children.Add(_brandText);
        collapsedRow.Children.Add(_separators[0]);
        collapsedRow.Children.Add(_nextScheduleText);
        collapsedRow.Children.Add(_separators[1]);
        collapsedRow.Children.Add(_todoCountText);
        collapsedRow.Children.Add(_separators[2]);
        collapsedRow.Children.Add(_examSummary);

        _collapsedPanel = new Grid { Margin = new Thickness(12, 0, 10, 0), VerticalAlignment = VerticalAlignment.Top };
        _collapsedPanel.Children.Add(collapsedRow);
        // 用 MinHeight 让行高由字体度量决定：写死 34 时，125% 缩放 + 布局取整会把
        // 可用高度算成 33.6 DIP，汉字下缘正好压在边界上被切掉。
        _collapsedPanel.MinHeight = 34;

        // ---- 展开态 ----
        var headerRow = new Grid { Margin = new Thickness(14, 10, 10, 6) };
        headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _headerBrand = Text("学序", 13, theme.Strong, FontWeights.SemiBold);

        _headerButtons = new StackPanel { Orientation = Orientation.Horizontal };
        _headerButtons.Children.Add(MiniButton("⚙", theme, (_, _) => RequestSettings(), "打开学序的桌面组件设置"));

        Grid.SetColumn(_headerBrand, 0);
        Grid.SetColumn(_headerButtons, 2);
        headerRow.Children.Add(_headerBrand);
        headerRow.Children.Add(_headerButtons);

        _rowsPanel = new StackPanel { Margin = new Thickness(7, 0, 7, 0) };
        // 各行的时间列宽度用 SharedSizeGroup 对齐：文案长短不一（"全天" / "12-02 09:00"）
        // 但列必须对齐，且不能写死宽度——写死就会让"12-02 09:00"压到标题上。
        Grid.SetIsSharedSizeScope(_rowsPanel, true);

        _emptyText = Text(string.Empty, 12, theme.Muted);
        _emptyText.Margin = new Thickness(12, 8, 12, 10);
        _emptyText.TextWrapping = TextWrapping.Wrap;
        _emptyText.Visibility = Visibility.Collapsed;

        _overflowText = Text(string.Empty, 12, theme.Muted);
        _overflowText.Margin = new Thickness(12, 8, 12, 2);

        _statusText = Text(string.Empty, 11, theme.Faint);
        _statusText.Margin = new Thickness(12, 6, 12, 10);

        var footer = new StackPanel();
        footer.Children.Add(_emptyText);
        footer.Children.Add(_overflowText);
        footer.Children.Add(_statusText);

        var body = new StackPanel();
        body.Children.Add(headerRow);
        body.Children.Add(_rowsPanel);
        body.Children.Add(footer);

        _scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = body,
            Padding = new Thickness(0),
            Focusable = false,
        };

        _expandedPanel = new Grid { Visibility = Visibility.Collapsed };
        _expandedPanel.Children.Add(_scroll);

        // ---- 外框 ----
        var content = new Grid { ClipToBounds = true };
        content.Children.Add(_collapsedPanel);
        content.Children.Add(_expandedPanel);

        _root = new Border
        {
            CornerRadius = new CornerRadius(_config.CornerRadius),
            Background = theme.Surface,
            BorderBrush = theme.Edge,
            BorderThickness = new Thickness(1),
            Child = content,
            // 只影响窗口自身内容，不做实时模糊（报告 §5.4：不自己算模糊）。
            // 投影默认关（见 DrawerConfig.EnableShadow）：位图效果要多一张合成表面。
            Effect = !config.EnableShadow
                ? null
                : new DropShadowEffect
                {
                    BlurRadius = 18,
                    ShadowDepth = 2,
                    Direction = 270,
                    Opacity = 0.28,
                    Color = Colors.Black,
                },
        };

        Content = _root;

        _hoverTimer = new DispatcherTimer(DispatcherPriority.Input) { IsEnabled = false };
        _hoverTimer.Tick += OnHoverTimerTick;

        _guardTimer = new DispatcherTimer(DispatcherPriority.Background)
        {
            Interval = TimeSpan.FromMilliseconds(100),
            IsEnabled = false,
        };
        _guardTimer.Tick += OnGuardTick;

        SizeChanged += (_, _) => PlaceAtAnchor();
        MouseEnter += OnMouseEnterSurface;
        MouseLeave += OnMouseLeaveSurface;
        PreviewMouseLeftButtonDown += OnPreviewMouseDown;
        PreviewMouseMove += OnPreviewMouseMove;
        PreviewMouseLeftButtonUp += OnPreviewMouseUp;
        MouseRightButtonUp += OnRightClick;
        Deactivated += (_, _) => _layer.EndInput();

        _vm.ContentChanged += (_, _) =>
        {
            if (!_suppressRefresh)
            {
                RenderContent();
            }
        };

        _vm.IsPinned = config.IsPinnedExpanded;
        if (_config.IsPinnedExpanded)
        {
            _hoverExpanded = true;
        }
    }

    /// <summary>外部（托盘）请求设置窗口。</summary>
    public event EventHandler? SettingsRequested;

    /// <summary>位置变化（需要写回配置）。</summary>
    public event EventHandler? PositionChanged;

    public DesktopLayer Layer => _layer;

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);

        // 必须在 Show() 之前挂桌面层：先有 owner 与 Z 序，再让他出现在桌面上。
        _layer.Attach();

        var source = (HwndSource)PresentationSource.FromVisual(this)!;
        source.AddHook(WndProc);

        ApplyDwmAttributes();
        _hoverExpanded = _config.IsPinnedExpanded;
        ApplyConfig();
        RestorePosition();
    }

    // ------------------------------------------------------------------
    // 桌面层相关的窗口消息
    // ------------------------------------------------------------------

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        switch (msg)
        {
            case NativeMethods.WM_MOUSEACTIVATE:
                // 显式声明"给鼠标事件但不激活"。比单靠 WS_EX_NOACTIVATE 可靠。
                _layer.BeginInput();
                handled = true;
                return (IntPtr)NativeMethods.MA_NOACTIVATE;

            case NativeMethods.WM_CANCELMODE:
            case NativeMethods.WM_EXITSIZEMOVE:
            case NativeMethods.WM_LBUTTONUP:
            case NativeMethods.WM_NCLBUTTONUP:
            case NativeMethods.WM_RBUTTONUP:
            case NativeMethods.WM_NCRBUTTONUP:
                _layer.EndInput();
                break;

            case NativeMethods.WM_DPICHANGED:
                // 跨屏换 DPI：重新夹取位置，避免跑到屏幕外或压住任务栏。
                Dispatcher.BeginInvoke(new Action(() =>
                {
                    _layer.Reassert();
                    ClampIntoWorkArea();
                }), DispatcherPriority.Loaded);
                break;
        }

        return IntPtr.Zero;
    }

    private void ApplyDwmAttributes()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero)
        {
            return;
        }

        // 系统圆角（Win11）。Win10 上返回失败，静默降级为自绘圆角。
        var corner = NativeMethods.DWMWCP_ROUND;
        NativeMethods.DwmSetWindowAttribute(
            hwnd, NativeMethods.DWMWA_WINDOW_CORNER_PREFERENCE, ref corner, sizeof(int));

        // The layered HWND uses the same per-pixel alpha as the preview.
        var backdrop = NativeMethods.DWMSBT_NONE;
        NativeMethods.DwmSetWindowAttribute(
            hwnd, NativeMethods.DWMWA_SYSTEMBACKDROP_TYPE, ref backdrop, sizeof(int));
    }

    // ------------------------------------------------------------------
    // 悬停状态机
    // ------------------------------------------------------------------

    private void OnMouseEnterSurface(object sender, MouseEventArgs e)
    {
        _layer.BeginInput();
        _hoverTimer.Stop();

        if (!_config.HoverExpands || _hoverExpanded || _config.IsPinnedExpanded)
        {
            return;
        }

        _hoverTimer.Interval = TimeSpan.FromMilliseconds(Math.Max(0, _config.ExpandDelayMs));
        _hoverTimer.Tag = true;
        _hoverTimer.Start();
    }

    private void OnMouseLeaveSurface(object sender, MouseEventArgs e)
    {
        _hoverTimer.Stop();

        if (_config.IsPinnedExpanded || _dragging)
        {
            return;
        }

        if (!_hoverExpanded)
        {
            _layer.EndInput();
            return;
        }

        _hoverTimer.Interval = TimeSpan.FromMilliseconds(Math.Max(0, _config.CollapseDelayMs));
        _hoverTimer.Tag = false;
        _hoverTimer.Start();
    }

    private void OnHoverTimerTick(object? sender, EventArgs e)
    {
        _hoverTimer.Stop();

        var expand = _hoverTimer.Tag is true;
        if (expand)
        {
            if (_config.HoverExpands && !_hoverExpanded && !_dragging)
            {
                _hoverExpanded = true;
                ApplyState(animate: true);
            }

            return;
        }

        // 收拢前的阻塞守卫：右键菜单开着 / 正在拖动 → 不收回，100ms 后复查。
        if (Blocked())
        {
            _guardTimer.Start();
            return;
        }

        if (_hoverExpanded && !_config.IsPinnedExpanded)
        {
            _hoverExpanded = false;
            ApplyState(animate: true);
            _layer.EndInput();
        }
    }

    private void OnGuardTick(object? sender, EventArgs e)
    {
        if (!Blocked())
        {
            _guardTimer.Stop();
            if (_hoverExpanded && !_config.IsPinnedExpanded && !IsMouseOver)
            {
                _hoverExpanded = false;
                ApplyState(animate: true);
                _layer.EndInput();
            }
        }
    }

    private bool Blocked() => _contextMenuOpen || _dragging || _animating;

    // ------------------------------------------------------------------
    // 状态切换与动画
    // ------------------------------------------------------------------

    private bool ShouldExpand => _hoverExpanded || _config.IsPinnedExpanded;

    private void ApplyState(bool animate)
    {
        var expanded = ShouldExpand;
        var milliseconds = expanded ? _config.ExpandAnimationMs : _config.CollapseAnimationMs;
        var motion = animate && milliseconds > 0 && !_config.ReduceMotion &&
            SystemParameters.ClientAreaAnimation && IsLoaded;
        var transition = ++_transition;
        var fromHeight = ActualHeight;
        var fromCompact = _collapsedPanel.IsVisible ? _collapsedPanel.Opacity : 0;
        var fromExpanded = _expandedPanel.IsVisible ? _expandedPanel.Opacity : 0;

        // A WPF animation clock with HoldEnd overrides subsequent local values.
        // Detach all clocks before entering either state or applying settings.
        ClearAnimations();
        _collapsedPanel.IsHitTestVisible = !expanded;
        _expandedPanel.IsHitTestVisible = expanded;

        if (!motion)
        {
            CommitState(expanded);
            return;
        }

        _animating = true;
        SizeToContent = SizeToContent.Manual;
        Height = fromHeight;
        _collapsedPanel.Visibility = Visibility.Visible;
        _expandedPanel.Visibility = Visibility.Visible;
        var height = expanded ? TargetExpandedHeight() : CollapsedHeight();
        var duration = TimeSpan.FromMilliseconds(milliseconds);
        var resize = Motion(fromHeight, height, duration);
        resize.Completed += (_, _) =>
        {
            if (transition == _transition) CommitState(expanded);
        };
        _collapsedPanel.BeginAnimation(OpacityProperty, Motion(fromCompact, expanded ? 0 : 1, duration));
        _expandedPanel.BeginAnimation(OpacityProperty, Motion(fromExpanded, expanded ? 1 : 0, duration));
        BeginAnimation(HeightProperty, resize);
    }

    private static DoubleAnimation Motion(double from, double to, TimeSpan duration) =>
        new(from, to, duration) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };

    private void ClearAnimations()
    {
        BeginAnimation(HeightProperty, null);
        _expandedPanel.BeginAnimation(OpacityProperty, null);
        _collapsedPanel.BeginAnimation(OpacityProperty, null);
    }

    private void CommitState(bool expanded)
    {
        ClearAnimations();
        _expandedPanel.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        _collapsedPanel.Visibility = expanded ? Visibility.Collapsed : Visibility.Visible;
        _expandedPanel.Opacity = expanded ? 1 : 0;
        _collapsedPanel.Opacity = expanded ? 0 : 1;
        _animating = false;
        if (expanded)
        {
            SizeToContent = SizeToContent.Manual;
            Height = TargetExpandedHeight();
            FitToContent();
        }
        else
        {
            Height = double.NaN;
            SizeToContent = SizeToContent.Height;
        }
        PlaceAtAnchor();
    }

    /// <summary>
    /// 高度是按内容 <c>Measure</c> 出来的，但 DPI 缩放会让实际排版比估算高零点几像素，
    /// 于是 ScrollViewer 判"内容溢出"，闪出一条滚动条并挤掉一列宽度。
    /// 这里按真实 extent 补齐一次（最多 24 DIP；真溢出时滚动条本来就该在）。
    /// </summary>
    private void FitToContent()
    {
        UpdateLayout();

        var overflow = _scroll.ExtentHeight - _scroll.ViewportHeight;
        if (overflow <= 0 || overflow > 24)
        {
            return;
        }

        var work = MonitorGeometry.WorkAreaFromWindow(new WindowInteropHelper(this).Handle);
        var ceiling = Math.Min(_config.MaxHeight, work.Height / Math.Max(1, work.Scale) * 0.8);
        Height = Math.Min(Height + overflow + 0.5, ceiling);
        UpdateLayout();
    }

    private double TargetExpandedHeight()
    {
        // 根据可用空间压缩：不超过工作区的 80%，也不超过配置上限。
        var work = MonitorGeometry.WorkAreaFromWindow(new WindowInteropHelper(this).Handle);
        var scale = work.Dpi == 96 ? MonitorGeometry.DpiScaleForWindow(new WindowInteropHelper(this).Handle) : work.Scale;
        var availableDip = work.Height / Math.Max(1, scale) * 0.8;
        var desired = Math.Min(_config.MaxHeight, availableDip);

        // 让内容自己算一次高度，避免出现"面板很高但内容很少"的空洞。
        _expandedPanel.Measure(new Size(_config.Width, double.PositiveInfinity));
        var contentHeight = _expandedPanel.DesiredSize.Height;

        return Math.Max(80, Math.Min(desired, contentHeight <= 0 ? desired : contentHeight));
    }

    // ------------------------------------------------------------------
    // 拖动与位置
    // ------------------------------------------------------------------

    private void OnPreviewMouseDown(object sender, MouseButtonEventArgs e)
    {
        _layer.BeginInput();

        if (_config.LockPosition || e.ChangedButton != MouseButton.Left)
        {
            return;
        }

        if (e.OriginalSource is FrameworkElement source &&
            (source.Cursor == Cursors.Hand || FindAncestor<Button>(source) is not null))
        {
            return;
        }

        var hwnd = new WindowInteropHelper(this).Handle;
        var (left, top, _, _) = MonitorGeometry.GetWindowRect(hwnd);

        _dragOrigin = PointToScreen(e.GetPosition(this));
        _dragStartLeft = left;
        _dragStartTop = top;
        _dragging = true;
        _dragMoved = false;
        CaptureMouse();
    }

    private void OnPreviewMouseMove(object sender, MouseEventArgs e)
    {
        if (!_dragging || e.LeftButton != MouseButtonState.Pressed)
        {
            return;
        }

        var current = PointToScreen(e.GetPosition(this));
        var dx = current.X - _dragOrigin.X;
        var dy = current.Y - _dragOrigin.Y;

        if (!_dragMoved && Math.Abs(dx) < 3 && Math.Abs(dy) < 3)
        {
            return;
        }

        _dragMoved = true;

        // 物理像素直接定位：拖动时窗口跟着鼠标走，不经过 DIP 换算。
        MonitorGeometry.ApplyWindowRect(
            new WindowInteropHelper(this).Handle,
            _dragStartLeft + (int)Math.Round(dx),
            _dragStartTop + (int)Math.Round(dy),
            (int)Math.Round(ActualWidth * MonitorGeometry.DpiScaleForWindow(new WindowInteropHelper(this).Handle)),
            (int)Math.Round(ActualHeight * MonitorGeometry.DpiScaleForWindow(new WindowInteropHelper(this).Handle)));
    }

    private void OnPreviewMouseUp(object sender, MouseButtonEventArgs e) => FinishDrag();

    private void FinishDrag()
    {
        if (!_dragging)
        {
            _layer.EndInput();
            return;
        }

        _dragging = false;
        ReleaseMouseCapture();

        if (_dragMoved)
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            var (left, top, _, _) = MonitorGeometry.GetWindowRect(hwnd);
            _anchorLeft = left;
            _anchorTop += top - _dragStartTop;
            ClampIntoWorkArea();
            SavePosition();
        }

        _layer.EndInput();
    }

    private void OnRightClick(object sender, MouseButtonEventArgs e)
    {
        e.Handled = true;
        ShowContextMenu();
    }

    private void ShowContextMenu()
    {
        var theme = new Theme(_config);
        var menu = new ContextMenu
        {
            Background = theme.Surface,
            BorderBrush = theme.Edge,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(2),
        };

        menu.Items.Add(MenuItem("桌面组件设置…", RequestSettings, theme));

        menu.Opened += (_, _) => _contextMenuOpen = true;
        menu.Closed += (_, _) =>
        {
            _contextMenuOpen = false;
            // 菜单是从本进程以 NOACTIVATE 窗口弹出的，可能抢焦点，结束后把 Z 序压回去。
            _layer.Reassert();
        };

        menu.PlacementTarget = this;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.MousePoint;
        menu.IsOpen = true;
    }

    private MenuItem MenuItem(string header, Action action, Theme theme)
    {
        var item = new MenuItem
        {
            Header = header,
            Foreground = theme.Strong,
            Background = Brushes.Transparent,
            Padding = new Thickness(10, 5, 14, 5),
        };

        item.Click += (_, _) => action();
        return item;
    }

    private void RestorePosition()
    {
        if (_positionApplied)
        {
            return;
        }

        var hwnd = new WindowInteropHelper(this).Handle;
        var scale = MonitorGeometry.DpiScaleForWindow(hwnd);
        var existing = _config.TryGetPosition(out var x, out var y, out var physical);
        if (!existing)
        {
            var work = MonitorGeometry.WorkAreaFromWindow(hwnd);
            x = work.Right - (int)Math.Round((_config.Width + 36) * scale);
            y = work.Bottom - (int)Math.Round((CollapsedHeight() + 96) * scale);
        }
        else if (!physical)
        {
            x = (int)Math.Round(x * scale);
            y = (int)Math.Round(y * scale);
        }

        _anchorLeft = x;
        _anchorTop = y;
        _positionApplied = true;
        ClampIntoWorkArea();
        if (!existing) SavePosition();
    }

    private double CollapsedHeight()
    {
        var border = _root.BorderThickness;
        _collapsedPanel.Measure(new Size(
            Math.Max(0, _config.Width - border.Left - border.Right),
            double.PositiveInfinity));
        return Math.Max(_collapsedPanel.MinHeight, _collapsedPanel.DesiredSize.Height) +
            border.Top + border.Bottom;
    }

    private void ClampIntoWorkArea()
    {
        if (!_positionApplied || _dragging) return;
        var area = MonitorGeometry.WorkAreaFromPoint(_anchorLeft, _anchorTop);
        var width = (int)Math.Round(_config.Width * area.Scale);
        var height = (int)Math.Round(CollapsedHeight() * area.Scale);
        (_anchorLeft, _anchorTop, _, _) = MonitorGeometry.Clamp(
            _anchorLeft, _anchorTop, width, height, area);
        PlaceAtAnchor();
    }

    private void PlaceAtAnchor()
    {
        if (!_positionApplied || _dragging) return;
        var hwnd = new WindowInteropHelper(this).Handle;
        var (left, top, _, height) = MonitorGeometry.GetWindowRect(hwnd);
        var area = MonitorGeometry.WorkAreaFromPoint(_anchorLeft, _anchorTop);
        // Keep the collapsed position. Near the bottom edge the panel grows
        // upward and returns to the same anchor as its height decreases.
        var visibleTop = Math.Max(area.Top, Math.Min(_anchorTop, area.Bottom - height));
        if (left != _anchorLeft || top != visibleTop)
        {
            NativeMethods.SetWindowPos(hwnd, IntPtr.Zero, _anchorLeft, visibleTop, 0, 0,
                NativeMethods.SWP_NOZORDER | NativeMethods.SWP_NOACTIVATE | NativeMethods.SWP_NOSIZE);
        }
    }

    private void SavePosition()
    {
        _config.SetPositionPixels(_anchorLeft, _anchorTop);
        _config.Save();

        PositionChanged?.Invoke(this, EventArgs.Empty);
        _log($"收起位置已保存：px:{_anchorLeft},{_anchorTop}");
    }

    // ------------------------------------------------------------------
    // 内容渲染
    // ------------------------------------------------------------------

    private void RenderContent()
    {
        var theme = new Theme(_config);

        _nextScheduleText.Text = _vm.NextScheduleText;
        _todoCountText.Text = _vm.TodoCountText;
        _examText.Text = _vm.ExamTitle;
        _examCountdown.Text = _vm.ExamCountdownText;
        _examSummary.ToolTip = $"{_vm.ExamTitle} {_vm.ExamCountdownText}".Trim();
        _examSummary.Visibility = _config.ShowExamCountdown ? Visibility.Visible : Visibility.Collapsed;
        _examCountdown.Visibility = _vm.ExamCountdownText.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        UpdateTextStyle(_examCountdown, theme.ExamInk, _config.FontSize - 1);
        var segments = new (TextBlock Text, bool Visible, Brush Brush)[]
        {
            (_brandText, _config.ShowBrand, theme.Accent),
            (_nextScheduleText, _config.ShowNextSchedule, theme.Muted),
            (_todoCountText, _config.ShowTodoCount, theme.Muted),
            (_examText, _config.ShowExamCountdown, theme.ExamInk),
        };
        var precedingVisible = false;
        for (var i = 0; i < segments.Length; i++)
        {
            var (text, visible, brush) = segments[i];
            text.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            UpdateTextStyle(text, brush, i == 0 ? _config.FontSize : _config.FontSize - 1);
            if (i > 0)
            {
                _separators[i - 1].Visibility = visible && precedingVisible
                    ? Visibility.Visible : Visibility.Collapsed;
                _separators[i - 1].Background = theme.Edge;
            }
            precedingVisible |= visible;
        }
        UpdateTextStyle(_headerBrand, theme.Accent, _config.FontSize);
        UpdateTextStyle(_emptyText, theme.Muted, _config.FontSize - 1);
        UpdateTextStyle(_overflowText, theme.Muted, _config.FontSize - 1);
        foreach (Button button in _headerButtons.Children)
            ((TextBlock)button.Content).Foreground = theme.Muted;

        _statusText.Text = _vm.StatusText;
        UpdateTextStyle(_statusText, _vm.IsOffline ? theme.Warn : theme.Faint, _config.FontSize - 2);

        _overflowText.Text = _vm.OverflowText;
        _overflowText.Visibility = _vm.HasOverflow ? Visibility.Visible : Visibility.Collapsed;

        _emptyText.Text = _vm.EmptyText;
        _emptyText.Visibility = _vm.IsEmpty ? Visibility.Visible : Visibility.Collapsed;

        _rowsPanel.Children.Clear();

        var monitor = MonitorGeometry.WorkAreaFromWindow(new WindowInteropHelper(this).Handle);
        var width = Math.Max(150, _config.Width - 8);
        var remaining = Math.Min(_config.MaxHeight, monitor.Height / Math.Max(1, monitor.Scale) * .8) - 82;
        var clipped = 0;
        var displayed = 0;
        var firstKind = _config.FirstCategory switch
        {
            "schedule" => WidgetKind.Schedule,
            "todo" => WidgetKind.Todo,
            _ => WidgetKind.Exam,
        };
        foreach (var group in _vm.Groups.OrderBy(group => group.Kind == firstKind ? 0 : 1))
        {
            var header = Text(group.Title, 11, theme.Muted, FontWeights.SemiBold);
            header.Margin = new Thickness(10, 6, 10, 3);
            header.Measure(new Size(width, double.PositiveInfinity));
            var overhead = header.DesiredSize.Height;
            var categoryRows = group.Kind switch
            {
                WidgetKind.Schedule => _config.ScheduleRows,
                WidgetKind.Todo => _config.TodoRows,
                _ => _config.ExamRows,
            };
            var categoryDisplayed = 0;
            foreach (var row in group.Rows)
            {
                var enabled = row.Kind switch
                {
                    WidgetKind.Exam => _config.ShowExams,
                    WidgetKind.Schedule => _config.ShowSchedules,
                    WidgetKind.Todo => _config.ShowTodos,
                    _ => true,
                };
                if (!enabled) continue;
                if (displayed >= _config.MaximumRows || categoryDisplayed >= categoryRows) { clipped++; continue; }

                var view = BuildRow(row, theme, row.Kind == WidgetKind.Exam && row == group.Rows[0]);
                view.Measure(new Size(width, double.PositiveInfinity));
                var height = view.DesiredSize.Height + overhead;
                if (height > remaining) { clipped++; continue; }
                if (overhead > 0) _rowsPanel.Children.Add(header);
                _rowsPanel.Children.Add(view);
                displayed++;
                categoryDisplayed++;
                overhead = 0;
                remaining -= height;
            }
        }
        if (displayed == 0 && !_vm.IsEmpty)
        {
            _emptyText.Text = "暂无符合组件配置的事项";
            _emptyText.Visibility = Visibility.Visible;
        }
        if (clipped > 0)
        {
            var hidden = _vm.OverflowText.Split(' ').ElementAtOrDefault(1);
            _overflowText.Text = $"另有 {(int.TryParse(hidden, out var n) ? n : 0) + clipped} 项";
            _overflowText.Visibility = Visibility.Visible;
        }

        if (ShouldExpand && !_animating)
        {
            // 展开态：条目增减会改变内容高度，必须重新贴合一次，
            // 否则会出现"内容六条、窗口只放得下一条"的固定高度。
            CommitState(expanded: true);
        }
    }

    private FrameworkElement BuildRow(SlotRowViewModel row, Theme theme, bool featured)
    {
        // 用 MinHeight 而不是固定高度：带地点的那几行是两行文字，固定高度会让上下两行贴到一起。
        var grid = new Grid { Margin = new Thickness(0, 1, 0, 1), MinHeight = 28 };

        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3) });   // 强调条
        grid.ColumnDefinitions.Add(new ColumnDefinition
        {
            Width = GridLength.Auto,
            SharedSizeGroup = "SfTime",   // 跨行对齐，宽度由最长的时间文案决定
        });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) }); // 标题
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });     // 徽标
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(row.CanToggle ? 26 : 2) });

        if (row.HasAccent && row.AccentBrush is not null)
        {
            var accent = new Border
            {
                Width = 3,
                CornerRadius = new CornerRadius(2),
                Background = row.AccentBrush,
                Margin = new Thickness(0, 6, 0, 6),
                HorizontalAlignment = HorizontalAlignment.Left,
            };
            Grid.SetColumn(accent, 0);
            grid.Children.Add(accent);
        }

        var time = Text(row.TimeText, 11, theme.Muted);
        time.VerticalAlignment = VerticalAlignment.Center;
        time.Margin = new Thickness(0, 0, 8, 0);
        Grid.SetColumn(time, 1);
        grid.Children.Add(time);

        var titlePanel = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) };

        var title = Text(row.Title, _config.FontSize, featured ? theme.ExamInk : theme.Strong,
            featured ? FontWeights.SemiBold : FontWeights.Normal);
        title.ToolTip = "在学序中打开";
        title.Cursor = Cursors.Hand;
        title.MouseLeftButtonUp += async (_, _) => await _vm.OpenAsync(row);
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        title.TextWrapping = TextWrapping.NoWrap;

        if (row.IsPending)
        {
            title.TextDecorations = TextDecorations.Strikethrough;
            title.Foreground = theme.Faint;
        }

        titlePanel.Children.Add(title);

        if (row.HasLocation && (row.Kind != WidgetKind.Exam || _config.ShowExamVenue))
        {
            var location = Text(row.Location!, 11, theme.Muted);
            location.ToolTip = row.Location;
            location.TextWrapping = featured ? TextWrapping.Wrap : TextWrapping.NoWrap;
            location.TextTrimming = featured ? TextTrimming.None : TextTrimming.CharacterEllipsis;
            titlePanel.Children.Add(location);
        }

        Grid.SetColumn(titlePanel, 2);
        grid.Children.Add(titlePanel);

        if (row.HasBadge)
        {
            var badge = new Border
            {
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 1, 6, 1),
                VerticalAlignment = VerticalAlignment.Center,
                Background = theme.BadgeBackground(row.BadgeTone),
                Child = Text(row.BadgeText, 11, theme.BadgeForeground(row.BadgeTone)),
            };
            Grid.SetColumn(badge, 3);
            grid.Children.Add(badge);
        }

        if (row.CanToggle)
        {
            var check = CheckBox(row, theme);
            Grid.SetColumn(check, 4);
            grid.Children.Add(check);
        }

        if (!featured) return grid;
        return new Border
        {
            Background = theme.ExamSurface,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(8, 4, 4, 4),
            Child = grid,
        };
    }

    private FrameworkElement CheckBox(SlotRowViewModel row, Theme theme)
    {
        var box = new Border
        {
            Width = 16,
            Height = 16,
            CornerRadius = new CornerRadius(4),
            BorderThickness = new Thickness(1.4),
            BorderBrush = row.IsChecked ? theme.Accent : theme.Edge,
            Background = row.IsChecked ? theme.Accent : Brushes.Transparent,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            Child = row.IsChecked
                ? Text("✓", 10, Brushes.White, FontWeights.Bold)
                : null,
        };

        if (row.IsChecked && box.Child is TextBlock tick)
        {
            tick.HorizontalAlignment = HorizontalAlignment.Center;
            tick.VerticalAlignment = VerticalAlignment.Center;
            tick.TextAlignment = TextAlignment.Center;
        }

        box.Cursor = Cursors.Hand;
        box.ToolTip = row.IsPending ? "待同步：主程序启动后会自动回放" : "勾选完成";

        box.MouseLeftButtonUp += async (_, e) =>
        {
            e.Handled = true;
            _suppressRefresh = true;
            try
            {
                await _vm.ToggleAsync(row);
            }
            finally
            {
                _suppressRefresh = false;
                RenderContent();
            }

            _layer.Reassert();
        };

        return box;
    }

    private Button MiniButton(string glyph, Theme theme, RoutedEventHandler onClick, string? tooltip = null)
    {
        var button = new Button
        {
            Content = Text(glyph, 12, theme.Muted),
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            Padding = new Thickness(4, 2, 4, 2),
            Cursor = Cursors.Hand,
            Focusable = false,
            ToolTip = tooltip,
        };

        button.Click += onClick;
        return button;
    }

    private static void UpdateTextStyle(TextBlock text, Brush foreground, double size)
    {
        text.Foreground = foreground;
        text.FontSize = size;
        text.LineHeight = Math.Ceiling(size * 1.5);
    }

    private static TextBlock Text(string value, double size, Brush brush, FontWeight? weight = null)
    {
        var block = new TextBlock
        {
            Text = value,
            FontSize = size,
            Foreground = brush,
            FontWeight = weight ?? FontWeights.Normal,
            FontFamily = Theme.FontFamily,
            VerticalAlignment = VerticalAlignment.Center,
            // 行盒高度显式给足：字体回退时行高按首族算，汉字字身更高，
            // 不给余量就会把字的下缘裁掉。
            LineHeight = Math.Ceiling(size * 1.5),
            LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
        };

        // 小字号要 ClearType 才清楚；分层窗口（AllowsTransparency）下仍然生效。
        TextOptions.SetTextFormattingMode(block, TextFormattingMode.Ideal);
        TextOptions.SetTextRenderingMode(block, TextRenderingMode.ClearType);
        return block;
    }

    private static Border Separator(Theme theme) => new Border
    {
        Width = 1,
        Height = 10,
        Background = theme.Edge,
        Margin = new Thickness(9, 0, 9, 0),
        VerticalAlignment = VerticalAlignment.Center,
    };

    private static T? FindAncestor<T>(DependencyObject? node) where T : DependencyObject
    {
        while (node is not null)
        {
            if (node is T match)
            {
                return match;
            }

            node = VisualTreeHelper.GetParent(node);
        }

        return null;
    }

    // ------------------------------------------------------------------
    // 外部命令
    // ------------------------------------------------------------------

    public void RequestSettings() => SettingsRequested?.Invoke(this, EventArgs.Empty);

    /// <summary>应用新配置后刷新外观（设置窗口关闭时调用）。</summary>
    public void ApplyConfig()
    {
        _config.Sanitized();
        if (_config.LockPosition && _dragging) FinishDrag();
        Width = _config.Width;
        if (!_config.HoverExpands && !_config.IsPinnedExpanded)
        {
            _hoverTimer.Stop();
            _guardTimer.Stop();
            _hoverExpanded = false;
        }
        var theme = new Theme(_config);
        _root.Background = theme.Surface;
        _root.BorderBrush = theme.Edge;
        _root.CornerRadius = new CornerRadius(_config.CornerRadius);
        _root.Effect = _config.EnableShadow
            ? new DropShadowEffect { BlurRadius = 18, ShadowDepth = 2, Direction = 270, Opacity = 0.28, Color = Colors.Black }
            : null;
        _expandedPanel.Width = Math.Max(0, _config.Width - _root.BorderThickness.Left - _root.BorderThickness.Right);
        _expandedPanel.HorizontalAlignment = HorizontalAlignment.Left;
        RenderContent();
        ApplyState(animate: false);
        ClampIntoWorkArea();
    }

    /// <summary>证据采集用：强制进入展开/收起态（不改变用户的固定偏好）。</summary>
    public void ForceExpanded(bool expanded)
    {
        _hoverExpanded = expanded;
        RenderContent();
        ApplyState(animate: false);
        Dispatcher.BeginInvoke(new Action(() =>
        {
            ClampIntoWorkArea();
            _layer.Reassert();
        }), DispatcherPriority.Loaded);
    }

    /// <summary>当前是否处于展开视觉态，供证据脚本命名截图。</summary>
    public bool IsVisuallyExpanded => ShouldExpand;

    /// <summary>排版度量（排查"字被切掉"这类像素级问题用）。</summary>
    public string DescribeLayout() =>
        $"actual={ActualWidth:F2}×{ActualHeight:F2} root={_root.ActualWidth:F2}×{_root.ActualHeight:F2} " +
        $"collapsed={_collapsedPanel.ActualWidth:F2}×{_collapsedPanel.ActualHeight:F2}" +
        $" desired={_collapsedPanel.DesiredSize.Width:F2}×{_collapsedPanel.DesiredSize.Height:F2} " +
        $"brand={_brandText.ActualHeight:F2} 字号={_brandText.FontSize:F1} " +
        $"dpi={MonitorGeometry.DpiScaleForWindow(new WindowInteropHelper(this).Handle):F2}";
}
