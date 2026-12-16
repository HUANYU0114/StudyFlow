import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'academic.dart';
import 'academic_projection.dart';
import 'demo_identity.dart';
import 'item_colors.dart';
import 'item_timing.dart';
import 'local_item.dart';

/// 分类顺序：考试 -> 日程 -> 待办。
///
/// 依据（均为 4007 冻结提交内原文）：
/// - DEVELOPMENT_PLAN.md:87「默认显示六条，考试、日程、待办各两条……保持类别顺序」
/// - UI_DESIGN.md:105「考试、日程、待办各保留两条，按此类别顺序排列」
/// - today_page.dart:249/260/284 的实际渲染顺序也是 考试倒计时 -> 今日日程 -> 待办事项
enum WidgetKind {
  exam(0, '考试'),
  schedule(1, '日程'),
  todo(2, '待办');

  const WidgetKind(this.order, this.label);

  final int order;
  final String label;
}

/// 时间文本形态。原生侧按此枚举 + 原始时间戳格式化，**不读预先冻结的文案**，
/// 因此倒计时会随时间推进自然变化，无需重建快照。
enum SlotTimeShape {
  none,
  clock, // HH:mm
  clockRange, // HH:mm–HH:mm
  allDay, // 全天
  date, // MM-dd
  dateTime, // MM-dd HH:mm
  daySpan, // MM-dd–MM-dd（跨天）
}

/// 右侧徽标语义。文本由 [SlotText.trailing] 依据当前时间即时计算。
enum SlotTrailing {
  none,
  inProgress, // 进行中
  countdown, // 3 天 / 2 小时 15 分钟 / 今天 · 开始时间未定
  overdue, // 逾期
  today, // 今天
  withinSevenDays, // 七天内
  undated, // 无截止
}

class WidgetSlot {
  const WidgetSlot({
    required this.kind,
    required this.itemId,
    required this.title,
    required this.band,
    required this.dayKey,
    this.occurrenceKey,
    this.revision,
    this.instanceId,
    this.isCourse = false,
    this.startsAtUtcMs,
    this.endsAtUtcMs,
    this.dueAtUtcMs,
    this.expiresAtUtcMs,
    this.location,
    this.accent,
    this.timeShape = SlotTimeShape.none,
    this.trailing = SlotTrailing.none,
    this.canToggle = false,
    this.inProgress = false,
    this.allDay = false,
  });

  final WidgetKind kind;

  /// 数据库中的稳定 id。考试经 exam_identity_repair 归并后即为 survivor id。
  final String itemId;

  /// 重复待办的完成键（civil date）；其余为 null。
  final String? occurrenceKey;
  final int? revision;
  final String? instanceId;
  // Only the Android widget feed splits lessons from personal schedules.
  final bool isCourse;
  final String title;

  /// 0 = 四小时优先窗口内 / 进行中 / 逾期；1 = 其余。
  final int band;

  /// 事项所属自然日（本地时区的 civil date，yyyy-MM-dd）。
  final String dayKey;

  final int? startsAtUtcMs;
  final int? endsAtUtcMs;

  /// 待办截止时刻（含日期精度时的当日 23:59）。
  final int? dueAtUtcMs;

  /// 到这一刻起该条应从组件退出；null 表示不按时间退出（待办）。
  final int? expiresAtUtcMs;

  final String? location;
  final int? accent;
  final SlotTimeShape timeShape;
  final SlotTrailing trailing;
  final bool canToggle;
  final bool inProgress;
  final bool allDay;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (revision != null) 'revision': revision,
    if (instanceId != null) 'instanceId': instanceId,
    'itemId': itemId,
    if (occurrenceKey != null) 'occurrenceKey': occurrenceKey,
    'title': title,
    'band': band,
    'day': dayKey,
    if (startsAtUtcMs != null) 'startsAtUtcMs': startsAtUtcMs,
    if (endsAtUtcMs != null) 'endsAtUtcMs': endsAtUtcMs,
    if (dueAtUtcMs != null) 'dueAtUtcMs': dueAtUtcMs,
    if (expiresAtUtcMs != null) 'expiresAtUtcMs': expiresAtUtcMs,
    if (location != null && location!.isNotEmpty) 'location': location,
    if (accent != null) 'accent': accent,
    'timeShape': timeShape.name,
    'trailing': trailing.name,
    'canToggle': canToggle,
    'inProgress': inProgress,
    'allDay': allDay,
  };
}

/// **完整**事项投影。组件与通知共用；不做任何条数裁剪。
class WidgetFeed {
  WidgetFeed({
    required this.generatedAtUtcMs,
    required this.dayKey,
    required this.exams,
    required this.schedules,
    required this.todos,
    required this.nextRecomputeAtUtcMs,
    required this.validUntilUtcMs,
    required this.horizonHours,
    required this.sourceFingerprint,
    this.courseTermId,
    this.warnings = const [],
  });

  final int generatedAtUtcMs;

  /// 生成时刻所属自然日（本地）。
  final String dayKey;

  /// 全部未结束考试，已按 (band, 时间, 稳定键) 排序。
  final List<WidgetSlot> exams;

  /// 全部未结束日程与课程，已排序。
  final List<WidgetSlot> schedules;

  /// 全部未完成待办（含逾期），已排序。
  final List<WidgetSlot> todos;

  /// 下一次必须重算的时刻：自然日边界、四小时窗口滑动、任一事项起止/截止。
  final int? nextRecomputeAtUtcMs;

  /// 本条快照最迟可用到何时（下一自然日 00:00）。
  final int? validUntilUtcMs;

  final int horizonHours;

  /// 数据指纹：用于判断"库变了没"，避免无意义重写与重复刷新。
  final String sourceFingerprint;

  /// 参与课程投影的学期；null 表示当前无生效学期（只有个人日程）。
  final String? courseTermId;

  final List<String> warnings;

  int get totalCandidates => exams.length + schedules.length + todos.length;

  List<WidgetSlot> of(WidgetKind kind) => switch (kind) {
    WidgetKind.exam => exams,
    WidgetKind.schedule => schedules,
    WidgetKind.todo => todos,
  };

  Map<String, Object?> toJson() => {
    'v': 2,
    'generatedAtUtcMs': generatedAtUtcMs,
    'day': dayKey,
    'horizonHours': horizonHours,
    if (validUntilUtcMs != null) 'validUntilUtcMs': validUntilUtcMs,
    if (nextRecomputeAtUtcMs != null)
      'nextRecomputeAtUtcMs': nextRecomputeAtUtcMs,
    'sourceFingerprint': sourceFingerprint,
    if (courseTermId != null) 'courseTermId': courseTermId,
    'totalCandidates': totalCandidates,
    'exams': [for (final slot in exams) slot.toJson()],
    'schedules': [for (final slot in schedules) slot.toJson()],
    'todos': [for (final slot in todos) slot.toJson()],
    if (warnings.isNotEmpty) 'warnings': warnings,
  };
}

/// 组件配额策略。默认 6 格、三类各 2。
class SlotPolicy {
  const SlotPolicy({
    this.total = 6,
    this.hiddenKinds = const {},
    this.perKind = const {
      WidgetKind.exam: 2,
      WidgetKind.schedule: 2,
      WidgetKind.todo: 2,
    },
    this.horizonHours = 4,
  });

  /// 4×2 紧凑布局的保守默认值：每类 1 条，共 3 格。
  /// 真机若给出更高行数，可在设置里提高到 4（_rowCapacity 由实测校准）。
  static const compact = SlotPolicy();

  final int total;
  final Set<WidgetKind> hiddenKinds;
  final Map<WidgetKind, int> perKind;
  final int horizonHours;

  int requested(WidgetKind kind) => perKind[kind] ?? 0;
}

/// 组件侧裁剪结果。**通知不得使用本类型**，只能用 [WidgetFeed]。
class WidgetLayout {
  const WidgetLayout({
    required this.quota,
    required this.available,
    required this.slots,
    required this.totalCandidates,
  });

  final Map<WidgetKind, int> quota;
  final Map<WidgetKind, int> available;

  /// 按分类顺序拼接，类内保持 Feed 顺序。
  final List<WidgetSlot> slots;
  final int totalCandidates;

  /// "另有 N 项"。恒 >= 0，且等于未展示的合格候选数。
  int get overflow => totalCandidates - slots.length;

  bool get isEmpty => slots.isEmpty;

  Map<String, Object?> toJson() => {
    'slots': [for (final slot in slots) slot.toJson()],
    'quota': {
      for (final kind in WidgetKind.values) kind.name: quota[kind] ?? 0,
    },
    'available': {
      for (final kind in WidgetKind.values) kind.name: available[kind] ?? 0,
    },
    'totalCandidates': totalCandidates,
    'overflow': overflow,
  };
}

class WidgetProjection {
  const WidgetProjection._();

  /// 构造**完整**投影。academic 为 null 时只投影个人日程与待办/考试。
  static WidgetFeed buildFeed({
    required List<LocalItem> items,
    required DateTime now,
    AcademicSnapshot? academic,
    bool demo = false,
    int horizonHours = 4,
  }) {
    final snapshot = academic ?? AcademicSnapshot([]);
    final scoped = items
        .where((item) => isDemoRecord(item.id) == demo)
        .toList(growable: false);

    final context = AcademicContext(snapshot, now);
    final termId = demo ? demoTermId : context.active?.id;

    // 课程 + 个人日程一次查全（CalendarQuery 内部会调用 scheduleForDay 并对课程
    // 做教学周/调停课归并）。考试随后单独从事项表读取，避免与日程区重复占位。
    final calendar = CalendarQuery(snapshot, scoped).query(
      DayRange(civilDay(now), civilDay(now)),
      includeCourses: termId != null,
      courseTermId: termId,
    );

    final schedules = _scheduleSlots(calendar, now, horizonHours);
    final exams = _examSlots(scoped, now, horizonHours);
    final todos = _todoSlots(scoped, now, horizonHours);

    final midnight = DateTime(now.year, now.month, now.day + 1);
    final boundaries = <DateTime>[
      midnight,
      for (final slot in schedules)
        if (slot.startsAtUtcMs case final start?)
          ?_after(start - Duration(hours: horizonHours).inMilliseconds, now),
      for (final slot in [...exams, ...schedules, ...todos]) ...[
        ?_after(slot.startsAtUtcMs, now),
        ?_after(slot.endsAtUtcMs, now),
        ?_after(slot.dueAtUtcMs, now),
        ?_after(slot.expiresAtUtcMs, now),
      ],
    ]..sort();

    return WidgetFeed(
      generatedAtUtcMs: now.millisecondsSinceEpoch,
      dayKey: civilKey(civilDay(now)),
      exams: exams,
      schedules: schedules,
      todos: todos,
      nextRecomputeAtUtcMs: boundaries.isEmpty
          ? null
          : boundaries.first.millisecondsSinceEpoch,
      validUntilUtcMs: midnight.millisecondsSinceEpoch,
      horizonHours: horizonHours,
      sourceFingerprint: sha256
          .convert(
            utf8.encode(
              jsonEncode([
                for (final slot in [...exams, ...schedules, ...todos])
                  slot.toJson(),
                termId,
                civilKey(civilDay(now)),
              ]),
            ),
          )
          .toString(),
      courseTermId: termId,
      warnings: [
        if (termId == null) '当前无生效学期，日程区不含课程',
        if (scoped.isEmpty) '事项表为空',
      ],
    );
  }

  /// 组件配额裁剪。规则见报告 §3.5；不变量：
  ///   Σquota <= total；quota[k] <= available[k]；
  ///   Σavailable >= total 时 Σquota == total；overflow == Σavailable - Σquota >= 0。
  static WidgetLayout layout(
    WidgetFeed feed, [
    SlotPolicy policy = const SlotPolicy(),
  ]) {
    final available = {
      for (final kind in WidgetKind.values)
        kind: policy.hiddenKinds.contains(kind) ? 0 : feed.of(kind).length,
    };
    final quota = <WidgetKind, int>{
      for (final kind in WidgetKind.values)
        kind: _clamp(policy.requested(kind), 0, available[kind]!),
    };
    var sum = quota.values.fold<int>(0, (a, b) => a + b);

    // ---- 超配：按分类顺序的**逆序**回收，先收到 1 保底，再收到 0 ----
    if (sum > policy.total) {
      final floor = <WidgetKind, int>{
        for (final kind in WidgetKind.values)
          kind: policy.requested(kind) > 0 && available[kind]! > 0 ? 1 : 0,
      };
      for (final kind in WidgetKind.values.reversed) {
        while (sum > policy.total && quota[kind]! > floor[kind]!) {
          quota[kind] = quota[kind]! - 1;
          sum--;
        }
      }
      for (final kind in WidgetKind.values.reversed) {
        while (sum > policy.total && quota[kind]! > 0) {
          quota[kind] = quota[kind]! - 1;
          sum--;
        }
      }
    }

    // ---- 欠配：按"下一条候选的 band，同 band 按分类顺序"逐个补 ----
    while (sum < policy.total) {
      WidgetKind? winner;
      var winnerBand = 1 << 30;
      for (final kind in WidgetKind.values) {
        final list = feed.of(kind);
        final next = quota[kind]!;
        if (next >= available[kind]!) continue;
        final band = list[next].band;
        if (band < winnerBand) {
          winnerBand = band;
          winner = kind;
        }
      }
      if (winner == null) break;
      quota[winner] = quota[winner]! + 1;
      sum++;
    }

    final slots = <WidgetSlot>[
      for (final kind in WidgetKind.values) ...feed.of(kind).take(quota[kind]!),
    ];

    return WidgetLayout(
      quota: Map.unmodifiable(quota),
      available: Map.unmodifiable(available),
      slots: List.unmodifiable(slots),
      totalCandidates: available.values.fold(0, (sum, count) => sum + count),
    );
  }

  // ------------------------------------------------------------- 日程 / 课程

  static List<WidgetSlot> _scheduleSlots(
    List<CalendarEntry> calendar,
    DateTime now,
    int horizonHours,
  ) {
    // UI_DESIGN.md:105 对日程的口径是 **now-based**：从当前起未来四小时。
    final windowEnd = now.add(Duration(hours: horizonHours));
    final result = <WidgetSlot>[];

    for (final entry in calendar) {
      // 考试由考试区独占（见 _examSlots）。首页允许重复（PRD §3.1 明文
      // "考试同时出现于倒计时，底层引用同一记录"），但组件只有 6 格。
      if (entry.kind != CalendarBusinessKind.course &&
          entry.kind != CalendarBusinessKind.schedule) {
        continue;
      }
      final start = entry.start;
      final end = entry.end;
      final running =
          start != null && !start.isAfter(now) && (end?.isAfter(now) ?? true);
      if (end != null && !end.isAfter(now)) continue; // 已结束，及时退出

      final band = (running || start == null || !start.isAfter(windowEnd))
          ? 0
          : 1;
      final day = entry.days?.first ?? civilDay(now);

      result.add(
        WidgetSlot(
          kind: WidgetKind.schedule,
          itemId: entry.local?.item.id ?? entry.lesson!.courseId,
          instanceId: entry.key,
          isCourse: entry.kind == CalendarBusinessKind.course,
          occurrenceKey: entry.local?.completionKey,
          title: entry.title,
          band: band,
          dayKey: civilKey(day),
          startsAtUtcMs: start?.millisecondsSinceEpoch,
          endsAtUtcMs: end?.millisecondsSinceEpoch,
          expiresAtUtcMs: _scheduleExpiry(entry),
          location:
              entry.local?.item.displayLocation ??
              entry.lesson?.displayLocation,
          accent: switch (entry.lesson) {
            final lesson? => lesson.color ?? stableItemColor(lesson.courseId),
            null => entry.local?.item.color,
          },
          timeShape: _scheduleShape(entry),
          trailing: running ? SlotTrailing.inProgress : SlotTrailing.none,
          inProgress: running,
          allDay: entry.allDay,
        ),
      );
    }

    result.sort((a, b) {
      final band = a.band.compareTo(b.band);
      if (band != 0) return band;
      if (a.inProgress != b.inProgress) return a.inProgress ? -1 : 1;
      final time = _compareTime(a, b);
      if (time != 0) return time;
      return a.itemId.compareTo(b.itemId);
    });
    return result;
  }

  static SlotTimeShape _scheduleShape(CalendarEntry entry) {
    final start = entry.start;
    if (entry.allDay) return SlotTimeShape.allDay;
    if (start == null) return SlotTimeShape.none;
    if (entry.end != null) return SlotTimeShape.clockRange;
    if (entry.days != null && entry.days!.first != entry.days!.last) {
      return SlotTimeShape.daySpan;
    }
    return SlotTimeShape.clock;
  }

  static int? _scheduleExpiry(CalendarEntry entry) {
    final end = entry.end;
    if (end != null) return end.millisecondsSinceEpoch;
    final last = entry.days?.last;
    if (last == null) return null;
    return DateTime(last.year, last.month, last.day + 1).millisecondsSinceEpoch;
  }

  // ------------------------------------------------------------------ 考试

  static List<WidgetSlot> _examSlots(
    List<LocalItem> items,
    DateTime now,
    int horizonHours,
  ) {
    final entries = <ItemOccurrence>[];
    for (final item in items.where((item) => item.kind == ItemKind.exam)) {
      final entry = baseOccurrence(item);
      if (entry.day == null) continue;
      if (examCountdown(entry, now) == null) continue; // 已结束 / 已过期
      entries.add(entry);
    }
    entries.sort(compareOccurrences);

    // UI_DESIGN.md:105 对考试的锚点是**最近未来考试**，不是现在。
    // 只知日期、不知时刻的考试也参与锚点计算，起点取当日 00:00，
    // 否则"今天有一场没写时间的考试"会被误判成不紧迫。
    // 锚点不存在（全是进行中或日期待定）时退化为 now。
    DateTime instantOf(ItemOccurrence entry) =>
        entry.start ??
        DateTime(entry.day!.year, entry.day!.month, entry.day!.day);
    final anchorStart = entries
        .map(instantOf)
        .where((start) => start.isAfter(now))
        .fold<DateTime?>(null, (best, start) {
          return best == null || start.isBefore(best) ? start : best;
        });
    final windowEnd = (anchorStart ?? now).add(Duration(hours: horizonHours));

    final result = <WidgetSlot>[];
    for (final entry in entries) {
      final start = entry.start;
      final end = entry.end;
      final running =
          start != null &&
          !start.isAfter(now) &&
          (end == null || end.isAfter(now));
      // 带时刻的按时刻比较；只有日期的按当日 00:00 比较，端点包含在内。
      final inWindow = running || !instantOf(entry).isAfter(windowEnd);

      result.add(
        WidgetSlot(
          kind: WidgetKind.exam,
          itemId: entry.item.id,
          title: entry.item.title,
          band: inWindow ? 0 : 1,
          dayKey: civilKey(entry.day!),
          startsAtUtcMs: start?.millisecondsSinceEpoch,
          endsAtUtcMs: end?.millisecondsSinceEpoch,
          expiresAtUtcMs: _examExpiry(entry),
          location: entry.item.displayLocation,
          accent: entry.item.color,
          timeShape: start == null
              ? SlotTimeShape.date
              : SlotTimeShape.dateTime,
          trailing: SlotTrailing.countdown,
          inProgress: running,
        ),
      );
    }

    result.sort((a, b) {
      final band = a.band.compareTo(b.band);
      if (band != 0) return band;
      final time = _compareTime(a, b);
      if (time != 0) return time;
      return a.itemId.compareTo(b.itemId);
    });
    return result;
  }

  static int? _examExpiry(ItemOccurrence entry) {
    final end = entry.end;
    if (end != null) return end.millisecondsSinceEpoch;
    final day = entry.day;
    if (day == null) return null;
    return DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
  }

  // ------------------------------------------------------------------ 待办

  static List<WidgetSlot> _todoSlots(
    List<LocalItem> items,
    DateTime now,
    int horizonHours,
  ) {
    final pending = pendingTodos(items, now);
    final dueInstants = [for (final entry in pending) ?_todoDue(entry)];
    final anchorDue = dueInstants
        .where((due) => !due.isBefore(now))
        .fold<DateTime?>(null, (best, due) {
          return best == null || due.isBefore(best) ? due : best;
        });
    final windowEnd = (anchorDue ?? now).add(Duration(hours: horizonHours));

    final result = <WidgetSlot>[];
    for (final entry in pending) {
      final group = dueGroup(entry, now);
      final due = _todoDue(entry);
      final inWindow =
          group == DueGroup.overdue || (due != null && !due.isAfter(windowEnd));

      result.add(
        WidgetSlot(
          kind: WidgetKind.todo,
          itemId: entry.item.id,
          occurrenceKey: entry.completionKey,
          revision: entry.item.revision,
          title: entry.item.title,
          band: group == DueGroup.undated ? 1 : (inWindow ? 0 : 1),
          dayKey: civilKey(entry.day ?? civilDay(now)),
          startsAtUtcMs: due?.millisecondsSinceEpoch,
          dueAtUtcMs: due?.millisecondsSinceEpoch,
          // 待办不按时间退出：逾期仍要显示，直到被勾掉（PRD §5）。
          expiresAtUtcMs: null,
          accent: entry.item.color,
          timeShape: due == null
              ? SlotTimeShape.none
              : (entry.start == null
                    ? SlotTimeShape.date
                    : SlotTimeShape.dateTime),
          trailing: switch (group) {
            DueGroup.overdue => SlotTrailing.overdue,
            DueGroup.today => SlotTrailing.today,
            DueGroup.nextSevenDays => SlotTrailing.withinSevenDays,
            DueGroup.later => SlotTrailing.none,
            DueGroup.undated => SlotTrailing.undated,
          },
          canToggle: true,
        ),
      );
    }

    result.sort((a, b) {
      final band = a.band.compareTo(b.band);
      if (band != 0) return band;
      final group = _dueGroupOrder(a, now).compareTo(_dueGroupOrder(b, now));
      if (group != 0) return group;
      final time = _compareTime(a, b);
      if (time != 0) return time;
      return a.itemId.compareTo(b.itemId);
    });
    return result;
  }

  static int _dueGroupOrder(WidgetSlot slot, DateTime now) {
    if (slot.trailing == SlotTrailing.undated) return DueGroup.undated.index;
    final due = slot.dueAtUtcMs;
    if (due == null) return DueGroup.undated.index;
    final instant = DateTime.fromMillisecondsSinceEpoch(due);
    if (instant.isBefore(now)) return DueGroup.overdue.index;
    return parseCivilDay(slot.dayKey).difference(civilDay(now)).inDays == 0
        ? DueGroup.today.index
        : (parseCivilDay(slot.dayKey).difference(civilDay(now)).inDays <= 7
              ? DueGroup.nextSevenDays.index
              : DueGroup.later.index);
  }

  static DateTime? _todoDue(ItemOccurrence entry) {
    final start = entry.start;
    if (start != null) return start;
    final day = entry.day;
    if (day == null) return null;
    return DateTime(day.year, day.month, day.day, 23, 59);
  }

  // ------------------------------------------------------------------ 工具

  static int _compareTime(WidgetSlot a, WidgetSlot b) {
    final left = a.startsAtUtcMs ?? a.dueAtUtcMs;
    final right = b.startsAtUtcMs ?? b.dueAtUtcMs;
    if (left == null && right == null) return 0;
    if (left == null) return 1;
    if (right == null) return -1;
    return left.compareTo(right);
  }

  static DateTime? _after(int? utcMs, DateTime now) {
    if (utcMs == null) return null;
    final instant = DateTime.fromMillisecondsSinceEpoch(utcMs);
    return instant.isAfter(now) ? instant : null;
  }

  static int _clamp(int value, int low, int high) =>
      value < low ? low : (value > high ? high : value);

  /// Untrimmed range candidates for future early reminders, including
  /// occurrences on the next civil day. Presentation filters are independent.
  static List<CalendarEntry> notificationCandidates(
    AcademicSnapshot academic,
    List<LocalItem> items,
    DayRange range,
  ) =>
      CalendarQuery(academic, [
            for (final item in items)
              if (!isDemoRecord(item.id)) item,
          ])
          .query(range, includeDeadlines: true)
          .where(
            (entry) =>
                !entry.cancelled && !isDemoRecord(entry.lesson?.courseId),
          )
          .toList();
}

/// 时间与徽标文案。原生侧按同一规则格式化（见报告 §4.5 的一致性用例）。
class SlotText {
  const SlotText._();

  static String? timeLabel(WidgetSlot slot, DateTime now) {
    final shape = slot.timeShape;
    if (shape == SlotTimeShape.none) return null;
    if (shape == SlotTimeShape.allDay) return '全天';
    final start = slot.startsAtUtcMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(slot.startsAtUtcMs!);
    switch (shape) {
      case SlotTimeShape.clock:
        return start == null ? null : _clock(start);
      case SlotTimeShape.clockRange:
        final end = slot.endsAtUtcMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(slot.endsAtUtcMs!);
        if (start == null) return null;
        return end == null ? _clock(start) : '${_clock(start)}–${_clock(end)}';
      case SlotTimeShape.date:
        return _monthDay(parseCivilDay(slot.dayKey));
      case SlotTimeShape.dateTime:
        if (start == null) return _monthDay(parseCivilDay(slot.dayKey));
        return '${_monthDay(start)} ${_clock(start)}';
      case SlotTimeShape.daySpan:
        final last = slot.endsAtUtcMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(slot.endsAtUtcMs!);
        if (last == null) return _monthDay(parseCivilDay(slot.dayKey));
        return '${_monthDay(parseCivilDay(slot.dayKey))}–${_monthDay(last)}';
      case SlotTimeShape.none:
      case SlotTimeShape.allDay:
        return null;
    }
  }

  /// 与 item_timing.dart 的 `examCountdown` 逐字一致的镜像；
  /// 由原型断言 `T_PARITY_*` 证明二者在多种 now 下输出相同。
  static String? trailing(WidgetSlot slot, DateTime now) {
    switch (slot.trailing) {
      case SlotTrailing.none:
        return null;
      case SlotTrailing.inProgress:
        return '进行中';
      case SlotTrailing.overdue:
      case SlotTrailing.today:
      case SlotTrailing.withinSevenDays:
      case SlotTrailing.undated:
        // 待办徽标要随时间翻转（今天 -> 逾期 -> 七天内），因此**不读冻结值**。
        return _todoBadge(slot, now);
      case SlotTrailing.countdown:
        return _countdown(slot, now);
    }
  }

  /// 待办徽标：逾期 / 今天 / 七天内 / null（更远）。
  /// 这是呈现规则，不是业务规则；逾期判定只比较截止时刻。
  static String? _todoBadge(WidgetSlot slot, DateTime now) {
    final due = slot.dueAtUtcMs;
    if (due == null) return '无截止';
    final instant = DateTime.fromMillisecondsSinceEpoch(due);
    if (instant.isBefore(now)) return '逾期';
    final days = parseCivilDay(slot.dayKey).difference(civilDay(now)).inDays;
    if (days <= 0) return '今天';
    if (days <= 7) return '七天内';
    return null;
  }

  static String? _countdown(WidgetSlot slot, DateTime now) => examCountdownAt(
    day: parseCivilDay(slot.dayKey),
    start: slot.startsAtUtcMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(slot.startsAtUtcMs!),
    end: slot.endsAtUtcMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(slot.endsAtUtcMs!),
    now: now,
  );

  static String _clock(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  static String _monthDay(DateTime value) =>
      '${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
}
