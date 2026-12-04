using System.Globalization;
using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.Projection;

/// <summary>徽标语义分级，只用于着色，不参与任何业务判断。</summary>
public enum BadgeTone
{
    None = 0,
    Neutral = 1,
    Accent = 2,
    Warn = 3,
    Danger = 4,
}

/// <summary>
/// 把 <see cref="WidgetSlot"/> 的原始时刻算成屏幕上的文字。
///
/// <para><b>这是呈现规则，不是业务规则。</b> 语义枚举（<c>timeShape</c>/<c>trailing</c>）由主程序
/// 投影时判定并写入快照，抽屉只负责把它们与当前时刻组合成文案。之所以必须在这里重算而不是
/// 读取快照里的成品字符串：倒计时在午夜之后会变成错误的"3 天"（报告 §9.4 第 3 条）。</para>
///
/// <para>本类与 Dart <c>SlotText</c>（原型 <c>widget_projection.dart</c>、正式 <c>app/lib/widget/</c>）
/// 逐字对齐，由 <c>StudyFlow.Widget.SelfTest</c> 的 parity 用例守护。任何一处口径变更必须两边同步改。</para>
/// </summary>
public static class SlotText
{
    public static IOrderedEnumerable<WidgetSlot> OrderExams(IEnumerable<WidgetSlot> exams) =>
        exams.OrderBy(slot =>
                slot.StartsAtUtcMs is { } start
                    ? ToLocal(start)
                    : DateTime.TryParseExact(slot.Day, "yyyy-MM-dd", CultureInfo.InvariantCulture,
                        DateTimeStyles.None, out var date) ? date : DateTime.MaxValue)
            .ThenBy(slot => slot.ItemId, StringComparer.Ordinal);

    /// <summary>时间列文案。返回 null 表示这一行不显示时间。</summary>
    public static string? TimeLabel(WidgetSlot slot, DateTimeOffset now)
    {
        switch (slot.TimeShape)
        {
            case SlotTimeShape.None:
                return null;
            case SlotTimeShape.AllDay:
                return "全天";
        }

        var start = slot.StartsAtUtcMs is { } s ? ToLocal(s) : (DateTime?)null;

        switch (slot.TimeShape)
        {
            case SlotTimeShape.Clock:
                return start is null ? null : Clock(start.Value);

            case SlotTimeShape.ClockRange:
            {
                if (start is null)
                {
                    return null;
                }

                var end = slot.EndsAtUtcMs is { } e ? ToLocal(e) : (DateTime?)null;
                return end is null ? Clock(start.Value) : $"{Clock(start.Value)}–{Clock(end.Value)}";
            }

            case SlotTimeShape.Date:
                return MonthDay(ParseCivilDay(slot.Day));

            case SlotTimeShape.DateTime:
                return start is null
                    ? MonthDay(ParseCivilDay(slot.Day))
                    : $"{MonthDay(start.Value)} {Clock(start.Value)}";

            case SlotTimeShape.DaySpan:
            {
                var last = slot.EndsAtUtcMs is { } e2 ? ToLocal(e2) : (DateTime?)null;
                return last is null
                    ? MonthDay(ParseCivilDay(slot.Day))
                    : $"{MonthDay(ParseCivilDay(slot.Day))}–{MonthDay(last.Value)}";
            }

            default:
                return null;
        }
    }

    /// <summary>尾部徽标文案。返回 null 表示不显示徽标。</summary>
    public static string? Trailing(WidgetSlot slot, DateTimeOffset now)
    {
        switch (slot.Trailing)
        {
            case SlotTrailing.None:
                return null;

            case SlotTrailing.InProgress when slot.Kind == WidgetKind.Exam:
                return Countdown(slot, now);

            case SlotTrailing.InProgress:
                return "进行中";

            // 待办徽标必须随时间翻转（今天 → 逾期 → 七天内），因此不读快照里的冻结值。
            case SlotTrailing.Overdue:
            case SlotTrailing.Today:
            case SlotTrailing.WithinSevenDays:
            case SlotTrailing.Undated:
                return TodoBadge(slot, now);

            case SlotTrailing.Countdown:
                return Countdown(slot, now);

            default:
                return null;
        }
    }

    /// <summary>徽标着色分级。与 <see cref="Trailing"/> 的判断条件一一对应。</summary>
    public static BadgeTone ToneOf(WidgetSlot slot, DateTimeOffset now)
    {
        switch (slot.Trailing)
        {
            case SlotTrailing.None:
                return BadgeTone.None;
            case SlotTrailing.InProgress:
                return BadgeTone.Accent;
            case SlotTrailing.Countdown:
                return string.Equals(Countdown(slot, now), "进行中", StringComparison.Ordinal)
                    ? BadgeTone.Accent
                    : BadgeTone.Neutral;
            case SlotTrailing.Overdue:
            case SlotTrailing.Today:
            case SlotTrailing.WithinSevenDays:
            case SlotTrailing.Undated:
            {
                var badge = TodoBadge(slot, now);
                return badge switch
                {
                    "逾期" => BadgeTone.Danger,
                    "今天" => BadgeTone.Warn,
                    "无截止" => BadgeTone.Neutral,
                    _ => BadgeTone.Neutral,
                };
            }

            default:
                return BadgeTone.None;
        }
    }

    /// <summary>待办徽标：逾期 / 今天 / 七天内 / 无截止 / null（更远）。</summary>
    private static string? TodoBadge(WidgetSlot slot, DateTimeOffset now)
    {
        if (slot.DueAtUtcMs is not { } due)
        {
            return "无截止";
        }

        if (ToLocal(due) < now.LocalDateTime)
        {
            return "逾期";
        }

        var days = (ParseCivilDay(slot.Day) - CivilDay(now)).Days;
        if (days <= 0)
        {
            return "今天";
        }

        if (days <= 7)
        {
            return "七天内";
        }

        return null;
    }

    /// <summary>考试倒计时。与 Dart <c>examCountdown()</c> 逐字一致。</summary>
    private static string? Countdown(WidgetSlot slot, DateTimeOffset now)
    {
        var localNow = now.LocalDateTime;

        // Dart: if (endsAt != null) { if (!end.isAfter(now)) return null; }
        if (slot.EndsAtUtcMs is { } endMs && ToLocal(endMs) <= localNow)
        {
            return null;
        }

        var start = slot.StartsAtUtcMs is { } s ? ToLocal(s) : (DateTime?)null;
        var day = start?.Date ?? ParseCivilDay(slot.Day);
        var days = (day - CivilDay(now)).Days;
        if (start is not null && start.Value <= localNow && slot.EndsAtUtcMs is not null)
        {
            return "进行中";
        }

        if (days < 0)
        {
            return null;
        }

        if (days > 0)
        {
            return $"{days} 天";
        }

        if (start is null)
        {
            return "今天 · 开始时间未定";
        }

        if (start.Value <= localNow)
        {
            return "今天 · 结束时间未定";
        }

        var minutes = (int)Math.Ceiling((slot.StartsAtUtcMs!.Value - now.ToUnixTimeMilliseconds()) / 60000.0);
        if (minutes < 60)
        {
            return $"{minutes} 分钟";
        }

        return minutes % 60 == 0 ? $"{minutes / 60} 小时" : $"{minutes / 60} 小时 {minutes % 60} 分钟";
    }

    /// <summary>本地时区的自然日零点。</summary>
    public static DateTime CivilDay(DateTimeOffset value) => value.LocalDateTime.Date;

    /// <summary>解析 <c>yyyy-MM-dd</c>（本地时区零点）。解析失败退化为今天，不抛异常。</summary>
    public static DateTime ParseCivilDay(string? day)
    {
        if (!string.IsNullOrEmpty(day)
            && DateTime.TryParseExact(
                day,
                "yyyy-MM-dd",
                System.Globalization.CultureInfo.InvariantCulture,
                System.Globalization.DateTimeStyles.None,
                out var parsed))
        {
            return parsed.Date;
        }

        return DateTime.Today;
    }

    public static DateTime ToLocal(long utcMs) =>
        DateTimeOffset.FromUnixTimeMilliseconds(utcMs).LocalDateTime;

    private static string Clock(DateTime value) => $"{value.Hour:00}:{value.Minute:00}";

    private static string MonthDay(DateTime value) => $"{value.Month:00}-{value.Day:00}";
}
