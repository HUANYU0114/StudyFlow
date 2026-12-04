using System.Text.Json.Serialization;

namespace StudyFlow.Widget.Models;

/// <summary>
/// 分类顺序即枚举顺序：考试 → 日程 → 待办。
/// 与 Dart 侧 <c>WidgetKind { exam(0), schedule(1), todo(2) }</c> 一一对应，
/// 抽屉只按这个顺序分组，不做任何重排。
/// </summary>
public enum WidgetKind
{
    Exam = 0,
    Schedule = 1,
    Todo = 2,
}

/// <summary>时间呈现形态。与 Dart <c>SlotTimeShape</c> 同名同序。</summary>
public enum SlotTimeShape
{
    None = 0,
    Clock = 1,
    ClockRange = 2,
    AllDay = 3,
    Date = 4,
    DateTime = 5,
    DaySpan = 6,
}

/// <summary>尾部徽标语义。与 Dart <c>SlotTrailing</c> 同名同序。</summary>
public enum SlotTrailing
{
    None = 0,
    InProgress = 1,
    Countdown = 2,
    Overdue = 3,
    Today = 4,
    WithinSevenDays = 5,
    Undated = 6,
}

/// <summary>
/// 一条已投影的事项。字段与 <c>feed.json</c> 的 slot 对象严格对应。
/// 抽屉**不**在这里补充任何业务判断，只做呈现。
/// </summary>
public sealed class WidgetSlot
{
    public WidgetKind Kind { get; init; }

    /// <summary>数据库中的稳定 id。考试经归并后即为 survivor id。</summary>
    public string ItemId { get; init; } = string.Empty;

    /// <summary>重复待办的完成键（civil date）。其余为 null。</summary>
    public string? OccurrenceKey { get; init; }
    public string? InstanceId { get; init; }
    public int? Revision { get; init; }

    public string Title { get; init; } = string.Empty;

    /// <summary>0 = 四小时优先窗口内 / 进行中 / 逾期；1 = 其余。仅供补位取序，不参与裁剪。</summary>
    public int Band { get; init; }

    /// <summary>事项所属自然日（本地时区 civil date，yyyy-MM-dd）。</summary>
    public string Day { get; init; } = string.Empty;

    public long? StartsAtUtcMs { get; init; }
    public long? EndsAtUtcMs { get; init; }

    /// <summary>待办截止时刻（含日期精度时的当日 23:59）。</summary>
    public long? DueAtUtcMs { get; init; }

    /// <summary>到这一刻起该条应退出；null 表示不按时间退出（待办）。</summary>
    public long? ExpiresAtUtcMs { get; init; }

    public string? Location { get; init; }

    /// <summary>ARGB 强调色（Dart 侧是无符号 32 位，超过 int 正区间，故用 uint）。null 表示跟随抽屉主题。</summary>
    public uint? Accent { get; init; }

    public SlotTimeShape TimeShape { get; init; }
    public SlotTrailing Trailing { get; init; }
    public bool CanToggle { get; init; }
    public bool InProgress { get; init; }
    public bool AllDay { get; init; }
}

/// <summary>
/// 完整事项投影（不做条数裁剪）。与 Dart <c>WidgetFeed</c> 的 <c>v:2</c> JSON 对应。
/// </summary>
public sealed class WidgetFeed
{
    public const int SupportedVersion = 2;

    public int V { get; init; }
    public long GeneratedAtUtcMs { get; init; }
    public string Day { get; init; } = string.Empty;
    public int HorizonHours { get; init; }
    public long? ValidUntilUtcMs { get; init; }
    public long? NextRecomputeAtUtcMs { get; init; }
    public string SourceFingerprint { get; init; } = string.Empty;
    public string? CourseTermId { get; init; }
    public int TotalCandidates { get; init; }

    public IReadOnlyList<WidgetSlot> Exams { get; init; } = Array.Empty<WidgetSlot>();
    public IReadOnlyList<WidgetSlot> Schedules { get; init; } = Array.Empty<WidgetSlot>();
    public IReadOnlyList<WidgetSlot> Todos { get; init; } = Array.Empty<WidgetSlot>();

    public IReadOnlyList<string> Warnings { get; init; } = Array.Empty<string>();

    public IEnumerable<WidgetSlot> Of(WidgetKind kind) => kind switch
    {
        WidgetKind.Exam => Exams,
        WidgetKind.Schedule => Schedules,
        WidgetKind.Todo => Todos,
        _ => Array.Empty<WidgetSlot>(),
    };

    /// <summary>按分类顺序展开三类，用于"另有 N 项"与空态判断。</summary>
    public int TotalCount => Exams.Count + Schedules.Count + Todos.Count;
}

/// <summary>
/// 组件裁剪结果。与 Dart <c>WidgetLayout</c> 对应。
/// 抽屉**直接消费** <see cref="Slots"/>，不在本地重算配额——
/// 裁剪是主程序的职责，抽屉复刻一套必然与 App 漂移。
/// </summary>
public sealed class WidgetLayout
{
    public IReadOnlyList<WidgetSlot> Slots { get; init; } = Array.Empty<WidgetSlot>();
    public IReadOnlyDictionary<WidgetKind, int> Quota { get; init; } =
        new Dictionary<WidgetKind, int>();
    public IReadOnlyDictionary<WidgetKind, int> Available { get; init; } =
        new Dictionary<WidgetKind, int>();
    public int Overflow { get; init; }
}
