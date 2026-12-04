using System.Windows.Media;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Models;
using StudyFlow.Widget.Projection;

namespace StudyFlow.Widget.ViewModels;

/// <summary>列表里的一行。文案全部由 <see cref="SlotText"/> 按当前时刻算出，不读快照里的成品字符串。</summary>
public sealed class SlotRowViewModel : ObservableObject
{
    private string _timeText = string.Empty;
    private string _badgeText = string.Empty;
    private BadgeTone _badgeTone;
    private bool _isPending;
    private bool _isChecked;

    public SlotRowViewModel(WidgetSlot slot)
    {
        Slot = slot;
    }

    public WidgetSlot Slot { get; }

    public WidgetKind Kind => Slot.Kind;

    public string ItemId => Slot.ItemId;

    public string Title => Slot.Title;

    public string? Location => Slot.Location;

    public bool HasLocation => !string.IsNullOrWhiteSpace(Slot.Location);

    /// <summary>只有待办可勾选；考试与日程不可勾。</summary>
    public bool CanToggle => Slot.CanToggle && Slot.Kind == WidgetKind.Todo;

    /// <summary>时间列文案（可能为空）。</summary>
    public string TimeText
    {
        get => _timeText;
        private set => Set(ref _timeText, value);
    }

    public bool HasTime => !string.IsNullOrEmpty(TimeText);

    public string BadgeText
    {
        get => _badgeText;
        private set
        {
            if (Set(ref _badgeText, value))
            {
                Raise(nameof(HasBadge));
            }
        }
    }

    public bool HasBadge => !string.IsNullOrEmpty(BadgeText);

    public BadgeTone BadgeTone
    {
        get => _badgeTone;
        private set => Set(ref _badgeTone, value);
    }

    /// <summary>抽屉已勾选但主程序还没确认（乐观态）。</summary>
    public bool IsPending
    {
        get => _isPending;
        set
        {
            if (Set(ref _isPending, value))
            {
                Raise(nameof(PendingText));
                Raise(nameof(HasPending));
            }
        }
    }

    public bool HasPending => IsPending;

    public string PendingText => IsPending ? "待同步" : string.Empty;

    /// <summary>待办勾选态（乐观态覆盖快照）。</summary>
    public bool IsChecked
    {
        get => _isChecked;
        set => Set(ref _isChecked, value);
    }

    /// <summary>强调色（考试/课程自带色）；null 表示跟随主题。</summary>
    public Brush? AccentBrush { get; private set; }

    public bool HasAccent => AccentBrush is not null;

    /// <summary>按当前时刻重算文案。返回 false 表示该行已过期、应从列表移除。</summary>
    public bool Refresh(DateTimeOffset now, OptimisticEntry? optimistic)
    {
        // 快照是"生成那一刻"的投影；时间往前走之后，已结束的条目要立刻消失。
        // 这只是时间过滤，不是业务规则——业务规则在 Dart 侧。
        if (Slot.ExpiresAtUtcMs is { } expires && SlotText.ToLocal(expires) <= now.LocalDateTime)
        {
            return false;
        }

        TimeText = SlotText.TimeLabel(Slot, now) ?? string.Empty;

        // 乐观态优先：已勾选的待办直接显示"待同步"，不再显示逾期/今天。
        if (optimistic is not null)
        {
            IsPending = true;
            IsChecked = optimistic.Desired;
            BadgeText = "待同步";
            BadgeTone = BadgeTone.Accent;
        }
        else
        {
            IsPending = false;
            IsChecked = false;
            BadgeText = SlotText.Trailing(Slot, now) ?? string.Empty;
            BadgeTone = SlotText.ToneOf(Slot, now);
        }

        AccentBrush = Slot.Accent is { } argb ? MakeBrush(argb) : null;
        Raise(nameof(AccentBrush));
        Raise(nameof(HasAccent));
        Raise(nameof(HasTime));
        return true;
    }

    private static Brush MakeBrush(uint argb)
    {
        var color = Color.FromArgb(
            (byte)((argb >> 24) & 0xFF),
            (byte)((argb >> 16) & 0xFF),
            (byte)((argb >> 8) & 0xFF),
            (byte)(argb & 0xFF));

        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }
}

/// <summary>一个分类分组（考试 / 日程 / 待办）。空分组不显示。</summary>
public sealed class SlotGroupViewModel
{
    public SlotGroupViewModel(WidgetKind kind, string title, IReadOnlyList<SlotRowViewModel> rows)
    {
        Kind = kind;
        Title = title;
        Rows = rows;
    }

    public WidgetKind Kind { get; }

    public string Title { get; }

    public IReadOnlyList<SlotRowViewModel> Rows { get; }

    public bool HasRows => Rows.Count > 0;
}
