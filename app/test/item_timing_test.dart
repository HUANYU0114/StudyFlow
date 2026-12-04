import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';

LocalItem item(
  String title,
  ItemKind kind, {
  String? date,
  DateTime? start,
  DateTime? end,
  bool allDay = false,
  String? endDate,
  RepeatFrequency? repeat,
  String? anchor,
  String? until,
  int? localStart,
  int? localEnd,
  int? endDayOffset,
  Map<String, int> completions = const {},
}) => LocalItem(
  id: title,
  kind: kind,
  title: title,
  source: ItemSource.manual,
  precision: start != null || end != null
      ? TimePrecision.minute
      : date == null
      ? TimePrecision.unknown
      : TimePrecision.date,
  completeness: DataCompleteness.partial,
  updatedAtUtcMs: 1,
  civilDate: date,
  startsAtUtcMs: start?.millisecondsSinceEpoch,
  endsAtUtcMs: end?.millisecondsSinceEpoch,
  allDay: allDay,
  endCivilDate: endDate,
  repeat: repeat,
  repeatAnchorDate: anchor,
  repeatUntil: until,
  repeatStartMinute: localStart,
  repeatEndMinute: localEnd,
  repeatEndDayOffset: endDayOffset,
  completions: completions,
);

void main() {
  final now = DateTime(2026, 11, 27, 12);

  test(
    'DDL groups are mutually exclusive and sorted without inventing time',
    () {
      final tasks = [
        item('undated', ItemKind.todo),
        item('8 days', ItemKind.todo, date: '2026-12-05'),
        item('7 days', ItemKind.todo, date: '2026-12-04'),
        item('date only', ItemKind.todo, date: '2026-11-27'),
        item(
          'afternoon',
          ItemKind.todo,
          date: '2026-11-27',
          start: DateTime(2026, 11, 27, 16),
        ),
        item(
          'past minute',
          ItemKind.todo,
          date: '2026-11-27',
          start: DateTime(2026, 11, 27, 11),
        ),
        item('yesterday', ItemKind.todo, date: '2026-11-26'),
      ];
      expect(
        pendingTodos(
          tasks,
          now,
        ).map((entry) => (entry.item.id, dueGroup(entry, now))),
        [
          ('yesterday', DueGroup.overdue),
          ('past minute', DueGroup.overdue),
          ('afternoon', DueGroup.today),
          ('date only', DueGroup.today),
          ('7 days', DueGroup.nextSevenDays),
          ('8 days', DueGroup.later),
          ('undated', DueGroup.undated),
        ],
      );
      expect(
        dueGroup(baseOccurrence(tasks[3]), DateTime(2026, 11, 28)),
        DueGroup.overdue,
      );
      expect(baseOccurrence(tasks[3]).start, isNull);
    },
  );

  test('cross-midnight, exact midnight, all day and date-only projection', () {
    final evening = DateTime(2026, 11, 26, 23);
    final items = [
      item(
        'overlap',
        ItemKind.schedule,
        date: '2026-11-26',
        start: evening,
        end: DateTime(2026, 11, 27, 1),
      ),
      item(
        'cutoff',
        ItemKind.schedule,
        date: '2026-11-26',
        start: evening,
        end: DateTime(2026, 11, 27),
      ),
      item(
        'all day',
        ItemKind.schedule,
        date: '2026-11-26',
        allDay: true,
        endDate: '2026-11-28',
      ),
      item(
        'same time',
        ItemKind.schedule,
        date: '2026-11-26',
        start: evening,
        end: DateTime(2026, 11, 27, 1),
      ),
      item('date only', ItemKind.exam, date: '2026-11-27'),
    ];
    expect(scheduleForDay(items, now).map((entry) => entry.item.id), [
      'all day',
      'overlap',
      'same time',
      'date only',
    ]);
    expect(
      scheduleForDay(items, DateTime(2026, 11, 28)).single.item.id,
      'all day',
    );
  });

  test(
    'weekly projection includes overnight tail after last starting date',
    () {
      final series = item(
        'series',
        ItemKind.schedule,
        date: '2026-11-20',
        start: DateTime(2026, 11, 20, 22),
        end: DateTime(2026, 11, 21, 1),
        repeat: RepeatFrequency.weekly,
        until: '2026-11-27',
        localStart: 22 * 60,
        localEnd: 60,
        endDayOffset: 1,
      )..validate();
      final entry = scheduleForDay([series], DateTime(2026, 11, 28)).single;
      expect(entry.start, DateTime(2026, 11, 27, 22));
      expect(entry.end, DateTime(2026, 11, 28, 1));
      expect(scheduleForDay([series], DateTime(2026, 12, 4)), isEmpty);
    },
  );

  test(
    'repeat tasks advance one occurrence and do not fabricate a deadline',
    () {
      final recurring = item(
        'dated',
        ItemKind.todo,
        date: '2026-11-20',
        until: '2026-11-27',
        repeat: RepeatFrequency.weekly,
        completions: {'2026-11-20': 7},
      )..validate();
      expect(pendingTodos([recurring], now).single.completionKey, '2026-11-27');
      expect(completedTodos([recurring]).single.completionKey, '2026-11-20');
      expect(canCompleteTodo(recurring, '2026-11-21'), isFalse);
      expect(canCompleteTodo(recurring, '2026-12-04'), isFalse);
      final undated = item(
        'undated',
        ItemKind.todo,
        repeat: RepeatFrequency.daily,
        anchor: '2026-11-27',
        completions: {'2026-11-27': 8},
      )..validate();
      expect(pendingTodos([undated], now), isEmpty);
      final tomorrow = pendingTodos([undated], DateTime(2026, 11, 28)).single;
      expect(tomorrow.completionKey, '2026-11-28');
      expect(tomorrow.day, isNull);
    },
  );

  test(
    'exam uses known start or end and expires date-only exams at midnight',
    () {
      final known = baseOccurrence(
        item(
          'known',
          ItemKind.exam,
          date: '2026-11-27',
          start: DateTime(2026, 11, 27, 12, 5),
          end: DateTime(2026, 11, 27, 13),
        ),
      );
      expect(examCountdown(known, DateTime(2026, 11, 26, 23, 59)), '1 天');
      expect(examCountdown(known, now), '5 分钟');
      expect(examCountdown(known, DateTime(2026, 11, 27, 12, 5)), '进行中');
      expect(examCountdown(known, DateTime(2026, 11, 27, 13)), isNull);
      final noEnd = baseOccurrence(
        item(
          'no end',
          ItemKind.exam,
          date: '2026-11-27',
          start: DateTime(2026, 11, 27, 8),
        ),
      );
      expect(examCountdown(noEnd, now), '今天 · 结束时间未定');
      final endOnly = baseOccurrence(
        item(
          'end only',
          ItemKind.exam,
          date: '2026-11-27',
          end: DateTime(2026, 11, 27, 13),
        )..validate(),
      );
      expect(endOnly.start, isNull);
      expect(examCountdown(endOnly, now), '今天 · 开始时间未定');
      expect(examCountdown(endOnly, DateTime(2026, 11, 27, 13)), isNull);
      final dateOnly = baseOccurrence(
        item('date only', ItemKind.exam, date: '2026-11-27'),
      );
      expect(examCountdown(dateOnly, now), '今天 · 开始时间未定');
      expect(examCountdown(dateOnly, DateTime(2026, 11, 28)), isNull);
    },
  );
}
