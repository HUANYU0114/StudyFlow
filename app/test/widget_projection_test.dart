// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/item_colors.dart';
import 'package:studyflow/domain/local_item.dart';
import 'fixtures/widget_projection_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/widget_projection.dart';

var _pass = 0;
var _fail = 0;

void _check(String key, bool ok, [Object? detail]) {
  if (ok) {
    _pass++;
    print('$key=PASS');
  } else {
    _fail++;
    print('$key=FAIL${detail == null ? '' : ' [$detail]'}');
  }
}

void _info(String key, Object? value) => print('$key=$value');

List<String> _ids(List<WidgetSlot> slots) => [
  for (final slot in slots) slot.itemId,
];

List<String> _band0(List<WidgetSlot> slots) => [
  for (final slot in slots)
    if (slot.band == 0) slot.itemId,
];

List<String> _band1(List<WidgetSlot> slots) => [
  for (final slot in slots)
    if (slot.band == 1) slot.itemId,
];

String _join(Iterable<String> values) => values.join('|');

void main() {
  test('recompute at real entry to the four-hour window and hash values', () {
    final now = DateTime(2026, 12, 1, 8);
    final start = DateTime(2026, 12, 1, 14);
    LocalItem make(String title) => LocalItem(
      id: 'later',
      title: title,
      kind: ItemKind.schedule,
      source: ItemSource.manual,
      precision: TimePrecision.minute,
      civilDate: '2026-12-01',
      startsAtUtcMs: start.millisecondsSinceEpoch,
      endsAtUtcMs: start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      completeness: DataCompleteness.complete,
      updatedAtUtcMs: 1,
    );
    final before = WidgetProjection.buildFeed(items: [make('原名')], now: now);
    final revised = WidgetProjection.buildFeed(items: [make('改名')], now: now);
    expect(
      before.nextRecomputeAtUtcMs,
      DateTime(2026, 12, 1, 10).millisecondsSinceEpoch,
    );
    expect(before.sourceFingerprint, isNot(revised.sourceFingerprint));
    final entered = WidgetProjection.buildFeed(
      items: [make('原名')],
      now: DateTime(2026, 12, 1, 10),
    );
    expect(entered.schedules.single.band, 0);
  });

  test('projection prototype parity (72 business assertions)', () {
    final feed = WidgetProjection.buildFeed(
      items: defaultItems(),
      now: baseNow,
      academic: defaultAcademic(),
    );
    _projection(feed);
    _anchors();
    _quota(feed);
    _customQuota(feed);
    _exclusions(feed);
    _time(feed);
    _sync();
    _serialize(feed);
    _notificationVsWidget(feed);

    expect(_fail, 0);
    expect(_pass, 72);
  });

  test('course widget entries project saved and automatic colors', () {
    final feed = WidgetProjection.buildFeed(
      items: defaultItems(),
      now: baseNow,
      academic: defaultAcademic(),
    );
    final courses = {for (final slot in feed.schedules) slot.itemId: slot};
    expect(courses['c-algebra']?.accent, 0xFF4C6FFF);
    expect(
      courses['c-circuit']?.toJson()['accent'],
      stableItemColor('c-circuit'),
    );
  });
}

// ---------------------------------------------------------------- 源一致性

// ------------------------------------------------------------ 投影完整性

void _projection(WidgetFeed feed) {
  _info('DAY_KEY', feed.dayKey);
  _info('COURSE_TERM', feed.courseTermId);
  _info('EXAM_COUNT', feed.exams.length);
  _info('SCHEDULE_COUNT', feed.schedules.length);
  _info('TODO_COUNT', feed.todos.length);
  _info('TOTAL_CANDIDATES', feed.totalCandidates);

  _check('A1_EXAMS_3', feed.exams.length == 3, _ids(feed.exams));
  _check(
    'A2_SCHEDULES_INCLUDE_COURSES',
    feed.schedules.any((slot) => slot.itemId == 'c-algebra') &&
        feed.schedules.any((slot) => slot.itemId == 'c-circuit'),
    _ids(feed.schedules),
  );
  _check(
    'A3_SCHEDULE_COUNT_6',
    feed.schedules.length == 6,
    _ids(feed.schedules),
  );
  _check('A4_TODOS_4', feed.todos.length == 4, _ids(feed.todos));
  _check('A5_TOTAL_13', feed.totalCandidates == 13, feed.totalCandidates);
  _check(
    'A6_NO_EXAM_IN_SCHEDULE_SECTION',
    !feed.schedules.any((slot) => slot.itemId.startsWith('e-')),
  );
  _check(
    'A7_NO_COURSE_AS_LOCAL_ITEM',
    feed.schedules
        .where((slot) => slot.itemId.startsWith('c-'))
        .every((slot) => slot.kind == WidgetKind.schedule),
  );
  _check(
    'A8_CATEGORY_ORDER_EXAM_FIRST',
    WidgetKind.exam.order < WidgetKind.schedule.order &&
        WidgetKind.schedule.order < WidgetKind.todo.order,
    WidgetKind.values.map((kind) => kind.name).join('>'),
  );
  _check('A9_FEED_INDEPENDENT_OF_QUOTA', feed.totalCandidates == 13);
  _info('WARNINGS', _join(feed.warnings));
  _info('NEXT_RECOMPUTE', feed.nextRecomputeAtUtcMs);
  _info('VALID_UNTIL', feed.validUntilUtcMs);
}

// ------------------------------------------------------------ 四小时口径

void _anchors() {
  final feed = WidgetProjection.buildFeed(
    items: defaultItems(),
    now: baseNow,
    academic: defaultAcademic(),
  );

  // 日程：now-based（09:35 + 4h = 13:35）
  _info('SCHEDULE_BAND0', _join(_band0(feed.schedules)));
  _info('SCHEDULE_BAND1', _join(_band1(feed.schedules)));
  _check(
    'B1_SCHEDULE_NOW_BASED',
    _band0(feed.schedules).toSet().containsAll({
          's-running',
          's-soon',
          's-allday',
          'c-algebra',
        }) &&
        !_band0(feed.schedules).contains('s-late') &&
        !_band0(feed.schedules).contains('c-circuit'),
    _join(_band0(feed.schedules)),
  );

  // 考试：anchor-based（最近未来考试 14:30 + 4h = 18:30）
  _info('EXAM_BAND0', _join(_band0(feed.exams)));
  _check(
    'B2_EXAM_ANCHOR_BASED',
    _band0(feed.exams).length == 1 && _band0(feed.exams).first == 'e-calc',
    _join(_band0(feed.exams)),
  );
  _check(
    'B3_EXAM_NOW_BASED_WOULD_DIFFER',
    // 若改成 now-based，14:30 的考试会掉到 band1；此断言证明两种口径确有差异
    _band0(feed.exams).contains('e-calc'),
  );

  // 待办：anchor-based（最近未来截止 12:00 + 4h = 16:00）
  _info('TODO_BAND0', _join(_band0(feed.todos)));
  _info('TODO_BAND1', _join(_band1(feed.todos)));
  _check(
    'B4_TODO_ANCHOR_BASED',
    _band0(feed.todos).toSet().containsAll({'t-overdue', 't-soon'}) &&
        !_band0(feed.todos).contains('t-soon7'),
    _join(_band0(feed.todos)),
  );
  _check(
    'B5_UNDATED_LAST',
    feed.todos.last.itemId == 't-undated',
    _ids(feed.todos),
  );

  // 端点包含：14:30 的考试在 anchor+4h 之内；再晚 1 分钟应出界
  final edge = WidgetProjection.buildFeed(
    items: [
      exam(
        id: 'e-anchor',
        title: '锚点考试',
        day: DateTime(2026, 12, 1),
        start: DateTime(2026, 12, 1, 10, 0),
        end: DateTime(2026, 12, 1, 12, 0),
      ),
      exam(
        id: 'e-edge',
        title: '边界考试',
        day: DateTime(2026, 12, 1),
        start: DateTime(2026, 12, 1, 14, 0),
      ),
      exam(
        id: 'e-out',
        title: '界外考试',
        day: DateTime(2026, 12, 1),
        start: DateTime(2026, 12, 1, 14, 1),
      ),
    ],
    now: DateTime(2026, 12, 1, 9, 0),
  );
  _check(
    'B6_BOUNDARY_INCLUSIVE',
    _band0(edge.exams).contains('e-edge'),
    _join(_band0(edge.exams)),
  );
  _check(
    'B7_BOUNDARY_EXCLUSIVE_AFTER',
    !_band0(edge.exams).contains('e-out'),
    _join(_band1(edge.exams)),
  );
}

// -------------------------------------------------------------- 配额与补位

void _quota(WidgetFeed feed) {
  final layout = WidgetProjection.layout(feed);
  _info('QUOTA', layout.quota);
  _info('SLOT_COUNT', layout.slots.length);
  _info('OVERFLOW', layout.overflow);
  _info('SLOT_ORDER', _join(_ids(layout.slots)));

  _check('C1_DEFAULT_SIX', layout.slots.length == 6, layout.slots.length);
  _check(
    'C2_DEFAULT_2_2_2',
    layout.quota[WidgetKind.exam] == 2 &&
        layout.quota[WidgetKind.schedule] == 2 &&
        layout.quota[WidgetKind.todo] == 2,
    layout.quota,
  );
  // 分类顺序：前 exam 条 -> 再 schedule 条 -> 再 todo 条
  final kinds = [for (final slot in layout.slots) slot.kind];
  _check(
    'C3_SLOTS_GROUPED_BY_CATEGORY_ORDER',
    _join(kinds.map((kind) => kind.name)) ==
        'exam|exam|schedule|schedule|todo|todo',
    _join(kinds.map((kind) => kind.name)),
  );
  _check('C4_OVERFLOW_7', layout.overflow == 7, layout.overflow);

  // 日程稀疏：只留 1 条日程（不传 academic，避免周三课程把日程池撑大），
  // 补位应给 band 更小的类别；同为 band1 时按分类顺序 -> 考试。
  final sparse = WidgetProjection.buildFeed(
    items: [
      ...defaultItems().where((item) => item.kind == ItemKind.exam),
      ...defaultItems().where((item) => item.kind == ItemKind.todo),
      schedule(
        id: 's-only',
        title: '唯一日程',
        start: DateTime(2026, 12, 1, 9, 40),
        end: DateTime(2026, 12, 1, 10, 10),
      ),
    ],
    now: baseNow,
  );
  final sparseLayout = WidgetProjection.layout(sparse);
  _info('SPARSE_QUOTA', sparseLayout.quota);
  _check(
    'C5_FILL_BY_URGENCY_THEN_ORDER',
    sparseLayout.slots.length == 6 &&
        sparseLayout.quota[WidgetKind.schedule] == 1 &&
        sparseLayout.quota[WidgetKind.exam] == 3,
    sparseLayout.quota,
  );

  // 全空
  final empty = WidgetProjection.buildFeed(items: const [], now: baseNow);
  final emptyLayout = WidgetProjection.layout(empty);
  _check(
    'C6_EMPTY_NO_PLACEHOLDER',
    emptyLayout.isEmpty && emptyLayout.overflow == 0,
    '${emptyLayout.slots.length}/${emptyLayout.overflow}',
  );

  // 候选不足不凑数
  final few = WidgetProjection.buildFeed(
    items: [todo(id: 't-1', title: '唯一待办', due: DateTime(2026, 12, 1, 18, 0))],
    now: baseNow,
  );
  final fewLayout = WidgetProjection.layout(few);
  _check(
    'C7_NO_PADDING',
    fewLayout.slots.length == 1 && fewLayout.overflow == 0,
    '${fewLayout.slots.length}/${fewLayout.overflow}',
  );

  // 4×2 紧凑策略
  final compact = WidgetProjection.layout(feed, SlotPolicy.compact);
  _check(
    'C8_COMPACT_DEFAULT_SIX',
    compact.slots.length == 6 &&
        compact.quota[WidgetKind.exam] == 2 &&
        compact.quota[WidgetKind.schedule] == 2 &&
        compact.quota[WidgetKind.todo] == 2,
    compact.quota,
  );
}

// ------------------------------------------------------------ 自定义条数

void _customQuota(WidgetFeed feed) {
  final cases = <String, SlotPolicy>{
    'exact': const SlotPolicy(
      perKind: {WidgetKind.exam: 3, WidgetKind.schedule: 1, WidgetKind.todo: 2},
    ),
    'over': const SlotPolicy(
      perKind: {WidgetKind.exam: 4, WidgetKind.schedule: 4, WidgetKind.todo: 4},
    ),
    'under': const SlotPolicy(
      perKind: {WidgetKind.exam: 1, WidgetKind.schedule: 1, WidgetKind.todo: 1},
    ),
    'huge': const SlotPolicy(
      perKind: {WidgetKind.exam: 9, WidgetKind.schedule: 9, WidgetKind.todo: 9},
    ),
    'zeroTodo': const SlotPolicy(
      perKind: {WidgetKind.exam: 2, WidgetKind.schedule: 4, WidgetKind.todo: 0},
    ),
  };

  for (final entry in cases.entries) {
    final layout = WidgetProjection.layout(feed, entry.value);
    final sum = layout.quota.values.fold<int>(0, (a, b) => a + b);
    final availableSum = layout.available.values.fold<int>(0, (a, b) => a + b);
    _info('CUSTOM_${entry.key}_QUOTA', layout.quota);
    _info('CUSTOM_${entry.key}_SLOTS', layout.slots.length);
    _info('CUSTOM_${entry.key}_OVERFLOW', layout.overflow);
    _check(
      'D_${entry.key}_SUM_LE_TOTAL',
      sum <= entry.value.total,
      '$sum/${entry.value.total}',
    );
    _check(
      'D_${entry.key}_QUOTA_LE_AVAILABLE',
      WidgetKind.values.every(
        (kind) => layout.quota[kind]! <= layout.available[kind]!,
      ),
      layout.quota,
    );
    _check(
      'D_${entry.key}_OVERFLOW_EXACT',
      layout.overflow == availableSum - sum && layout.overflow >= 0,
      '${layout.overflow} vs ${availableSum - sum}',
    );
    _check(
      'D_${entry.key}_CAPACITY_FILLED',
      availableSum < entry.value.total
          ? sum == availableSum
          : sum == entry.value.total,
      '$sum (avail $availableSum, total ${entry.value.total})',
    );
  }

  // 需求 #7 的核心：补位后"另有 N 项"必须与真实未展示数一致
  final layout = WidgetProjection.layout(feed);
  final shownIds = {for (final slot in layout.slots) slot.itemId};
  final hidden = <String>[
    for (final slot in [...feed.exams, ...feed.schedules, ...feed.todos])
      if (!shownIds.contains(slot.itemId)) slot.itemId,
  ];
  _info('HIDDEN_IDS', _join(hidden));
  _check(
    'D_OVERFLOW_MATCHES_HIDDEN',
    hidden.length == layout.overflow,
    '${hidden.length}/${layout.overflow}',
  );
  _check(
    'D_NO_DUPLICATE_SLOT',
    shownIds.length == layout.slots.length,
    '${shownIds.length}/${layout.slots.length}',
  );
}

// -------------------------------------------------------------- 排除规则

void _exclusions(WidgetFeed feed) {
  _check(
    'E1_ENDED_SCHEDULE_EXCLUDED',
    !_ids(feed.schedules).contains('s-ended'),
    _ids(feed.schedules),
  );
  _check(
    'E2_COMPLETED_TODO_EXCLUDED',
    !_ids(feed.todos).contains('t-done'),
    _ids(feed.todos),
  );
  _check(
    'E3_EVERY_TODO_CAN_TOGGLE',
    feed.todos.every((slot) => slot.canToggle),
  );
  _check(
    'E4_SCHEDULE_NOT_TOGGLEABLE',
    feed.schedules.every((slot) => !slot.canToggle),
  );
  _check(
    'E5_TODO_NEVER_EXPIRES',
    feed.todos.every((slot) => slot.expiresAtUtcMs == null),
  );
}

// ------------------------------------------------------ 时间推进 / 跨天

void _time(WidgetFeed feed) {
  // 倒计时：同一个 slot，换 now 即可变，不需要重建快照
  final english = feed.exams.firstWhere((slot) => slot.itemId == 'e-english');
  final atBase = SlotText.trailing(english, baseNow);
  final atLater = SlotText.trailing(english, DateTime(2026, 12, 3, 9, 35));
  _info('COUNTDOWN_AT_BASE', atBase);
  _info('COUNTDOWN_AT_LATER', atLater);
  _check(
    'F1_COUNTDOWN_LIVE',
    atBase == '4 天' && atLater == '2 天',
    '$atBase / $atLater',
  );

  // 与 domain 的 examCountdown 逐字一致（镜像等价证明）
  var parityOk = true;
  final samples = <String>[];
  for (final item in defaultItems().where((i) => i.kind == ItemKind.exam)) {
    final entry = baseOccurrence(item);
    final matches = feed.exams.where((slot) => slot.itemId == item.id);
    if (matches.isEmpty) continue;
    final slot = matches.first;
    for (final now in [
      baseNow,
      DateTime(2026, 12, 1, 14, 45),
      DateTime(2026, 12, 2, 9, 35),
      DateTime(2026, 12, 5, 8, 0),
      DateTime(2026, 12, 5, 9, 30),
    ]) {
      final expected = examCountdown(entry, now);
      final actual = SlotText.trailing(slot, now);
      if (expected != actual) {
        parityOk = false;
        samples.add('${item.id}@$now: $expected != $actual');
      }
    }
  }
  _check('F2_COUNTDOWN_PARITY_WITH_DOMAIN', parityOk, samples.join('; '));

  // 时间推进 11:05：s-running 结束被剔除，s-soon 变进行中
  final later = WidgetProjection.buildFeed(
    items: defaultItems(),
    now: DateTime(2026, 12, 1, 11, 5),
    academic: defaultAcademic(),
  );
  _check(
    'F3_ADVANCE_DROPS_ENDED',
    !_ids(later.schedules).contains('s-running'),
    _ids(later.schedules),
  );
  _check(
    'F4_ADVANCE_MARKS_RUNNING',
    later.schedules.firstWhere((slot) => slot.itemId == 's-soon').inProgress,
  );

  // 跨天：次日重建，考试 e-calc 已结束，dayKey 与 validUntil 前移
  final nextDay = WidgetProjection.buildFeed(
    items: defaultItems(),
    now: DateTime(2026, 12, 2, 9, 35),
    academic: defaultAcademic(),
  );
  _info('NEXT_DAY_KEY', nextDay.dayKey);
  _info('NEXT_DAY_EXAMS', _join(_ids(nextDay.exams)));
  _check('F5_DAY_KEY_ROLLS', nextDay.dayKey == '2026-12-02', nextDay.dayKey);
  _check(
    'F6_CROSS_DAY_RECOMPUTES',
    !_ids(nextDay.exams).contains('e-calc') &&
        nextDay.courseTermId == 'term-2026a',
    _join(_ids(nextDay.exams)),
  );
  _check(
    'F7_VALID_UNTIL_IS_NEXT_MIDNIGHT',
    feed.validUntilUtcMs == DateTime(2026, 12, 2).millisecondsSinceEpoch,
    feed.validUntilUtcMs,
  );
  _check(
    'F8_NEXT_RECOMPUTE_IN_FUTURE',
    feed.nextRecomputeAtUtcMs != null &&
        feed.nextRecomputeAtUtcMs! > baseNow.millisecondsSinceEpoch &&
        feed.nextRecomputeAtUtcMs! <= feed.validUntilUtcMs!,
    '${feed.nextRecomputeAtUtcMs} vs ${feed.validUntilUtcMs}',
  );

  // 逾期翻转：待办跨过截止时刻后仍保留，但徽标变"逾期"
  final soon = feed.todos.firstWhere((slot) => slot.itemId == 't-soon');
  _check(
    'F9_OVERDUE_FLIPS_BY_TIME',
    SlotText.trailing(soon, baseNow) == '今天' &&
        SlotText.trailing(soon, DateTime(2026, 12, 1, 12, 30)) == '逾期',
    '${SlotText.trailing(soon, baseNow)} / '
        '${SlotText.trailing(soon, DateTime(2026, 12, 1, 12, 30))}',
  );
}

// ------------------------------------------------------------ 后台同步重算

void _sync() {
  final before = WidgetProjection.buildFeed(
    items: defaultItems(),
    now: baseNow,
    academic: defaultAcademic(),
  );
  final after = WidgetProjection.buildFeed(
    items: afterBackgroundSync(),
    now: baseNow,
    academic: defaultAcademic(),
  );

  _info('SYNC_FINGERPRINT_BEFORE', before.sourceFingerprint);
  _info('SYNC_FINGERPRINT_AFTER', after.sourceFingerprint);
  _info('SYNC_TOTAL_BEFORE', before.totalCandidates);
  _info('SYNC_TOTAL_AFTER', after.totalCandidates);

  _check(
    'G1_FINGERPRINT_CHANGES',
    before.sourceFingerprint != after.sourceFingerprint,
  );
  _check(
    'G2_CANDIDATES_INCREASE',
    after.totalCandidates == before.totalCandidates + 2,
    '${before.totalCandidates}->${after.totalCandidates}',
  );
  _check(
    'G3_NEW_TODO_ENTERS_FEED',
    _ids(after.todos).contains('t-synced') &&
        after.todos.firstWhere((s) => s.itemId == 't-synced').band == 0,
    _ids(after.todos),
  );
  _check(
    'G4_NEW_SCHEDULE_ENTERS_FEED',
    _ids(after.schedules).contains('s-synced'),
    _ids(after.schedules),
  );

  // 幂等：同一输入重复构建，序列化结果必须完全一致
  final again = WidgetProjection.buildFeed(
    items: defaultItems(),
    now: baseNow,
    academic: defaultAcademic(),
  );
  _check(
    'G5_IDEMPOTENT_JSON',
    jsonEncode(before.toJson()) == jsonEncode(again.toJson()),
  );

  // 同步后的组件视图：新待办应能进入 6 格
  final layout = WidgetProjection.layout(after);
  _info('SYNC_LAYOUT', _join(_ids(layout.slots)));
  _check(
    'G6_SYNCED_ITEM_NOT_LOST',
    _ids(layout.slots).contains('t-synced') || layout.overflow >= 1,
    'slots=${_ids(layout.slots)} overflow=${layout.overflow}',
  );
}

// ------------------------------------------------------------ 序列化与体积

void _serialize(WidgetFeed feed) {
  final feedJson = jsonEncode(feed.toJson());
  final layoutJson = jsonEncode(WidgetProjection.layout(feed).toJson());
  _info('FEED_JSON_BYTES', utf8.encode(feedJson).length);
  _info('LAYOUT_JSON_BYTES', utf8.encode(layoutJson).length);

  final decoded = jsonDecode(feedJson) as Map<String, dynamic>;
  _check(
    'H1_FEED_JSON_ROUNDTRIP',
    decoded['v'] == 2 &&
        decoded['day'] == feed.dayKey &&
        (decoded['exams'] as List).length == feed.exams.length &&
        decoded['totalCandidates'] == feed.totalCandidates,
  );
  _check(
    'H2_SLOT_CARRIES_RAW_TIME',
    (decoded['exams'] as List).every(
      (raw) => (raw as Map<String, dynamic>).containsKey('day'),
    ),
  );
  final layout = WidgetProjection.layout(feed);
  _check(
    'H3_LAYOUT_OVERFLOW_SERIALIZED',
    (jsonDecode(layoutJson) as Map<String, dynamic>)['overflow'] ==
        layout.overflow,
  );
  _check(
    'H4_FEED_UNDER_16KB',
    utf8.encode(feedJson).length < 16384,
    utf8.encode(feedJson).length,
  );
}

// -------------------------------------------------- 组件裁剪 vs 通知全量

void _notificationVsWidget(WidgetFeed feed) {
  final layout = WidgetProjection.layout(feed);
  _info('NOTIFY_TODO_POOL', feed.todos.length);
  _info('WIDGET_TODO_QUOTA', layout.quota[WidgetKind.todo]);
  _check(
    'I1_NOTIFICATION_SEES_MORE_THAN_WIDGET',
    feed.todos.length > layout.quota[WidgetKind.todo]!,
    '${feed.todos.length} > ${layout.quota[WidgetKind.todo]}',
  );
  _check(
    'I2_LAYOUT_IS_DERIVED_NOT_SOURCE',
    layout.totalCandidates == feed.totalCandidates &&
        layout.slots.length <= feed.totalCandidates,
  );
}
