using System.IO;
using System.Windows.Threading;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Config;
using StudyFlow.Widget.Models;
using StudyFlow.Widget.Projection;

namespace StudyFlow.Widget.ViewModels;

/// <summary>
/// 抽屉的全部呈现状态。收起态与展开态**读同一份数据**（<c>feed.json</c> + <c>layout</c>），
/// 不另建数据库、不缓存第二套业务结论。
/// </summary>
public sealed class DrawerViewModel : ObservableObject, IDisposable
{
    private readonly FeedStore _feedStore;
    private readonly EndpointWatcher _endpointWatcher;
    private readonly OptimisticStore _optimistic;
    private readonly ActionDispatcher _dispatcher;
    private readonly DispatcherTimer _clock;
    private readonly Dictionary<string, SlotRowViewModel> _rowCache = new(StringComparer.Ordinal);

    private bool _isExpanded;
    private bool _isPinned;
    private string _brandText = "学序";
    private string _nextScheduleText = "无日程";
    private string _todoCountText = "0 项待办";
    private string _examTitle = "无考试";
    private string _examCountdownText = string.Empty;
    private string _overflowText = string.Empty;
    private string _statusText = "正在读取快照…";
    private string _emptyText = string.Empty;
    private bool _isOffline = true;
    private bool _hasData;
    private bool _isEmpty = true;
    private IReadOnlyList<SlotGroupViewModel> _groups = Array.Empty<SlotGroupViewModel>();

    public DrawerViewModel(
        FeedStore feedStore,
        EndpointWatcher endpointWatcher,
        OptimisticStore optimistic,
        ActionDispatcher dispatcher,
        DrawerConfig config)
    {
        _feedStore = feedStore;
        _endpointWatcher = endpointWatcher;
        _optimistic = optimistic;
        _dispatcher = dispatcher;
        Config = config;

        _feedStore.Changed += (_, _) => Refresh();
        _endpointWatcher.Changed += (_, _) =>
        {
            UpdateConnectionState();
            Refresh();
        };

        // 30 秒的界面时钟：只重算 ≤6 行的文案，不做任何 IO。
        // 倒计时必须随时间推进（快照里存的是原始时刻，不是成品字符串）。
        _clock = new DispatcherTimer(DispatcherPriority.Background)
        {
            Interval = TimeSpan.FromSeconds(30),
        };
        _clock.Tick += (_, _) => Refresh();
    }

    public DrawerConfig Config { get; }

    public event EventHandler? ContentChanged;

    // ---- 外观 ----

    public bool IsExpanded
    {
        get => _isExpanded;
        set => Set(ref _isExpanded, value);
    }

    /// <summary>用户主动固定展开。与悬停临时展开是两个独立状态位，pin 住时移出不收拢。</summary>
    public bool IsPinned
    {
        get => _isPinned;
        set
        {
            if (Set(ref _isPinned, value))
            {
                Config.IsPinnedExpanded = value;
                Config.Save();
            }
        }
    }

    // ---- 收起态信息条 ----

    public string BrandText
    {
        get => _brandText;
        private set => Set(ref _brandText, value);
    }

    public string NextScheduleText
    {
        get => _nextScheduleText;
        private set => Set(ref _nextScheduleText, value);
    }

    public string TodoCountText
    {
        get => _todoCountText;
        private set => Set(ref _todoCountText, value);
    }

    public string ExamTitle
    {
        get => _examTitle;
        private set => Set(ref _examTitle, value);
    }

    public string ExamCountdownText
    {
        get => _examCountdownText;
        private set => Set(ref _examCountdownText, value);
    }

    // ---- 展开态 ----

    public IReadOnlyList<SlotGroupViewModel> Groups
    {
        get => _groups;
        private set => Set(ref _groups, value);
    }

    public string OverflowText
    {
        get => _overflowText;
        private set
        {
            if (Set(ref _overflowText, value))
            {
                Raise(nameof(HasOverflow));
            }
        }
    }

    public bool HasOverflow => !string.IsNullOrEmpty(OverflowText);

    public bool IsEmpty
    {
        get => _isEmpty;
        private set => Set(ref _isEmpty, value);
    }

    public string EmptyText
    {
        get => _emptyText;
        private set => Set(ref _emptyText, value);
    }

    // ---- 状态 ----

    /// <summary>离线时显示"数据截至 HH:mm"，让用户知道看到的不是实时数据。</summary>
    public string StatusText
    {
        get => _statusText;
        private set => Set(ref _statusText, value);
    }

    public bool IsOffline
    {
        get => _isOffline;
        private set => Set(ref _isOffline, value);
    }

    public bool HasData
    {
        get => _hasData;
        private set => Set(ref _hasData, value);
    }

    public void Start()
    {
        _optimistic.Load();
        _feedStore.Start();
        _endpointWatcher.Start();
        _clock.Start();
        UpdateConnectionState();
        Refresh();
    }

    /// <summary>按最新快照与当前时刻重建界面状态。</summary>
    public void Refresh()
    {
        var now = DateTimeOffset.Now;
        var document = _feedStore.Current;
        var feed = document?.Feed;
        var layout = document?.Layout;

        HasData = feed is not null;

        if (feed is null)
        {
            Groups = Array.Empty<SlotGroupViewModel>();
            IsEmpty = true;
            EmptyText = document?.Status == FeedLoadStatus.Missing
                ? "还没有数据。打开学序后会自动同步到这里。"
                : "快照暂时读不出来，请稍后重试。";
            OverflowText = string.Empty;
            BrandText = "学序";
            NextScheduleText = "无日程";
            TodoCountText = "0 项待办";
            ExamTitle = "无考试";
            ExamCountdownText = string.Empty;
            UpdateStatusLine(document);
            ContentChanged?.Invoke(this, EventArgs.Empty);
            return;
        }

        // ① 先让乐观态与快照对账（主程序可能已经处理过，但没来得及清 optimistic.json）
        var replayNote = _optimistic.ApplyReplayReceipts();
        _optimistic.Reconcile(feed.Todos);

        // ② 收起态：只依赖 Feed 的聚合信息，不依赖 Layout
        UpdateCollapsedBar(feed, now);

        // ③ 展开态：直接消费 Layout 的槽位，抽屉不重算配额
        if (layout is null)
        {
            Groups = Array.Empty<SlotGroupViewModel>();
            IsEmpty = true;
            EmptyText = "快照不完整（缺少 layout 段），暂时无法展开列表。";
            OverflowText = string.Empty;
        }
        else
        {
            BuildGroups(layout, now);
        }

        UpdateStatusLine(document);
        if (replayNote is not null) StatusText = replayNote;
        ContentChanged?.Invoke(this, EventArgs.Empty);
    }

    private void UpdateCollapsedBar(WidgetFeed feed, DateTimeOffset now)
    {
        BrandText = "学序";

        var liveSchedules = feed.Schedules
            .Where(s => !IsExpired(s, now))
            .ToList();

        var next = liveSchedules.FirstOrDefault();
        if (next is null)
        {
            NextScheduleText = "无日程";
        }
        else
        {
            var time = SlotText.TimeLabel(next, now);
            NextScheduleText = string.IsNullOrEmpty(time) ? next.Title : $"{time} {next.Title}";
        }

        // 未完成待办数：乐观态里"已勾完成"的要先扣掉，点下去数字立刻变。
        var pendingCompleted = _optimistic.Entries.Values.Count(e => e.Desired);
        var todoCount = Math.Max(0, feed.Todos.Count(t => !IsExpired(t, now)) - pendingCompleted);
        TodoCountText = $"{todoCount} 项待办";

        var exam = SlotText.OrderExams(feed.Exams.Where(e => !IsExpired(e, now))).FirstOrDefault();
        ExamTitle = exam?.Title ?? "无考试";
        ExamCountdownText = exam is null ? string.Empty : SlotText.Trailing(exam, now) ?? string.Empty;
    }

    private void BuildGroups(WidgetLayout layout, DateTimeOffset now)
    {
        var visible = new List<WidgetSlot>(layout.Slots.Count);
        var dropped = 0;

        foreach (var slot in layout.Slots)
        {
            if (IsExpired(slot, now))
            {
                // 快照生成之后才到期的条目：从列表移除，并计入"另有 N 项"，
                // 否则用户会看到一条已经不存在的日程。
                dropped++;
                continue;
            }

            visible.Add(slot);
        }

        var groups = new List<SlotGroupViewModel>(3);
        var seenKeys = new HashSet<string>(StringComparer.Ordinal);

        foreach (var kind in new[] { WidgetKind.Exam, WidgetKind.Schedule, WidgetKind.Todo })
        {
            var rows = new List<SlotRowViewModel>();
            var slots = visible.Where(s => s.Kind == kind);
            if (kind == WidgetKind.Exam) slots = SlotText.OrderExams(slots);
            foreach (var slot in slots)
            {
                var key = slot.InstanceId ?? OptimisticEntry.MakeKey(slot.ItemId, slot.OccurrenceKey);
                seenKeys.Add(key);

                if (!_rowCache.TryGetValue(key, out var row) || !ReferenceEquals(row.Slot, slot))
                {
                    row = new SlotRowViewModel(slot);
                    _rowCache[key] = row;
                }

                _optimistic.TryGet(slot.ItemId, slot.OccurrenceKey, out var optimisticEntry);
                if (!row.Refresh(now, optimisticEntry is null ? null : optimisticEntry))
                {
                    dropped++;
                    continue;
                }

                rows.Add(row);
            }

            if (rows.Count > 0)
            {
                groups.Add(new SlotGroupViewModel(kind, TitleOf(kind), rows));
            }
        }

        // 清掉已不在快照里的行缓存，避免长期运行后无限增长。
        foreach (var stale in _rowCache.Keys.Where(k => !seenKeys.Contains(k)).ToList())
        {
            _rowCache.Remove(stale);
        }

        Groups = groups;
        IsEmpty = groups.Count == 0;
        EmptyText = IsEmpty ? "今天没有需要关注的事项。" : string.Empty;

        var hidden = layout.Overflow + dropped;
        OverflowText = hidden > 0 ? $"另有 {hidden} 项" : string.Empty;
    }

    private void UpdateStatusLine(FeedDocument? document)
    {
        UpdateConnectionState();

        if (document?.Feed is null)
        {
            StatusText = IsOffline ? "未连接 · 无数据" : "已连接 · 等待快照";
            return;
        }

        var generated = SlotText.ToLocal(document.Feed.GeneratedAtUtcMs);
        var age = DateTime.Now - generated;

        if (IsOffline)
        {
            StatusText = $"离线 · 数据截至 {generated:HH:mm}";
        }
        else if (age > TimeSpan.FromMinutes(15))
        {
            StatusText = $"已连接 · 数据截至 {generated:HH:mm}";
        }
        else
        {
            StatusText = "已连接";
        }
    }

    private void UpdateConnectionState()
    {
        var (endpoint, _) = EndpointFile.TryRead();
        IsOffline = endpoint is null;
    }

    private static bool IsExpired(WidgetSlot slot, DateTimeOffset now) =>
        slot.ExpiresAtUtcMs is { } expires && SlotText.ToLocal(expires) <= now.LocalDateTime;

    private static string TitleOf(WidgetKind kind) => kind switch
    {
        WidgetKind.Exam => "考试",
        WidgetKind.Schedule => "日程",
        _ => "待办",
    };

    /// <summary>勾选/取消勾选一条待办。乐观态由 <see cref="ActionDispatcher"/> 负责，这里只刷新界面。</summary>
    public async Task OpenAsync(SlotRowViewModel row)
    {
        var (endpoint, _) = EndpointFile.TryRead();
        if (endpoint is null) {
            StatusText = "主程序未运行 · 请先打开学序";
            return;
        }
        try
        {
            using var client = new System.Net.Http.HttpClient { Timeout = TimeSpan.FromSeconds(2) };
            var slot = row.Slot;
            var data = System.Text.Json.JsonSerializer.Serialize(new {
                token = endpoint.Token, itemId = slot.ItemId, kind = slot.Kind.ToString().ToLowerInvariant(),
                day = slot.Day, instanceId = slot.InstanceId,
            });
            using var content = new System.Net.Http.StringContent(data, System.Text.Encoding.UTF8, "application/json");
            using var reply = await client.PostAsync(new Uri(endpoint.BaseAddress, "open"), content);
            if (!reply.IsSuccessStatusCode) StatusText = "事项位置已变化，请在学序中查看";
        }
        catch (Exception ex) when (ex is System.Net.Http.HttpRequestException or TaskCanceledException)
        {
            StatusText = "主程序暂未响应";
        }
    }

    public async Task ToggleAsync(SlotRowViewModel row)
    {
        if (!row.CanToggle)
        {
            return;
        }

        // 已经勾过（乐观态存在）→ 本次是"取消勾选"。
        var desired = !(row.IsPending && row.IsChecked);

        try
        {
            await _dispatcher.ToggleAsync(row.Slot, desired).ConfigureAwait(true);
        }
        finally
        {
            Refresh();
        }
    }

    public void Dispose()
    {
        _clock.Stop();
        _feedStore.Dispose();
        _endpointWatcher.Dispose();
    }
}
