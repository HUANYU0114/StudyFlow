import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/demo_identity.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/today_projection.dart';

DateTime at(int day, [int hour = 0, int minute = 0]) =>
    DateTime(2026, 11, day, hour, minute);

LocalItem item(
  String id,
  ItemKind kind,
  DateTime date, {
  DateTime? start,
  DateTime? end,
  DateTime? last,
  String? location,
  RepeatFrequency? repeat,
  Map<String, int> completions = const {},
}) => LocalItem(
  id: id,
  kind: kind,
  title: id,
  source: ItemSource.manual,
  precision: start != null || end != null
      ? TimePrecision.minute
      : TimePrecision.date,
  completeness: DataCompleteness.complete,
  updatedAtUtcMs: 1,
  civilDate: civilKey(civilDay(date)),
  startsAtUtcMs: start?.millisecondsSinceEpoch,
  endsAtUtcMs: end?.millisecondsSinceEpoch,
  endCivilDate: last == null ? null : civilKey(civilDay(last)),
  allDay: last != null,
  location: location,
  repeat: repeat,
  completions: completions,
);

void main() {
  test('exam countdown follows local dates across month end and midnight', () {
    final start = DateTime(2027, 2, 1, 1);
    final end = DateTime(2027, 2, 1, 3);
    String? at(DateTime now) => examCountdownAt(
      day: DateTime.utc(2027, 1, 31),
      start: start,
      end: end,
      now: now,
    );
    expect(at(DateTime(2027, 1, 31, 23, 59)), '1 天');
    expect(at(DateTime(2027, 2, 1)), '1 小时');
    expect(at(DateTime(2027, 2, 1, 0, 59)), '1 分钟');
    expect(at(start), '进行中');
    expect(at(end), isNull);
  });

  test(
    'exact start and end are shared by exam and agenda; full-day history survives',
    () {
      final exam = item(
        'exam',
        ItemKind.exam,
        at(27),
        start: at(27, 9),
        end: at(27, 10),
      );
      TodayProjection read(DateTime now) =>
          TodayProjection(items: [exam], now: now);
      expect(
        read(at(27, 8, 59)).exams.single.status,
        TodayEventStatus.upcoming,
      );
      final starts = read(at(27, 9));
      expect(starts.agenda.single.status, TodayEventStatus.ongoing);
      expect(
        starts.agenda.single.entry.local!.item,
        same(starts.exams.single.entry.local!.item),
      );
      expect(read(at(27, 9, 30)).agenda.single.progressAt(at(27, 9, 30)), .5);
      final ends = read(at(27, 10));
      expect(ends.agenda, isEmpty);
      expect(ends.exams, isEmpty);
      expect(ends.examHistory.single.entry.title, 'exam');
      expect(ends.agendaHistory.single.entry.title, 'exam');
      expect(read(at(28)).agendaHistory, isEmpty);
    },
  );

  test(
    'known crossing intervals archive on the final active day at the real end',
    () {
      final first = item(
        'overnight',
        ItemKind.schedule,
        at(27),
        start: at(27, 23, 30),
        end: at(28, 1, 20),
      );
      final midnight = item(
        'midnight',
        ItemKind.schedule,
        at(27),
        start: at(27, 21),
        end: at(28),
      );
      final before = TodayProjection(
        items: [first, midnight],
        now: at(28, 0, 10),
      );
      expect(before.agenda.map((e) => e.entry.title), ['overnight']);
      expect(before.agendaHistory, isEmpty);
      final after = TodayProjection(
        items: [first, midnight],
        now: at(28, 1, 20),
      );
      expect(after.agendaHistory.map((e) => e.entry.title), ['overnight']);
      expect(
        TodayEvent(
          projectLocalOccurrence('m', baseOccurrence(midnight)),
          at(28),
        ).archiveDay,
        civilDay(at(27)),
      );
    },
  );

  test(
    'partial and multi-day dates respect known finishes and civil midnight',
    () {
      final onlyStart = item('start', ItemKind.exam, at(27), start: at(27, 9));
      final onlyEnd = item('end', ItemKind.exam, at(27), end: at(28, 4, 5));
      final allDay = item('all', ItemKind.schedule, at(27), last: at(28));
      final dateOnly = item('date', ItemKind.exam, at(27));
      TodayProjection read(DateTime now) => TodayProjection(
        items: [onlyStart, onlyEnd, allDay, dateOnly],
        now: now,
      );
      final today = read(at(27, 23, 59));
      expect(today.exams.map((e) => e.status), [
        TodayEventStatus.finishUnknown,
        TodayEventStatus.untimed,
        TodayEventStatus.startUnknown,
      ]);
      expect(today.agenda.first.progressAt(at(27, 23, 59)), isNull);
      expect(read(at(28)).agenda.map((e) => e.entry.title), ['end', 'all']);
      final ended = read(at(28, 4, 5));
      expect(ended.examHistory.single.entry.title, 'end');
      expect(read(at(29)).agenda, isEmpty);
    },
  );

  test(
    'first confirmed running item wins over an earlier open-ended item and records overlap',
    () {
      final items = [
        item('unknown', ItemKind.schedule, at(27), start: at(27, 7)),
        item('a', ItemKind.schedule, at(27), start: at(27, 9), end: at(27, 11)),
        item(
          'b',
          ItemKind.schedule,
          at(27),
          start: at(27, 9, 30),
          end: at(27, 11),
        ),
        item(
          'next',
          ItemKind.schedule,
          at(27),
          start: at(27, 11),
          end: at(27, 12),
        ),
      ];
      final today = TodayProjection(items: items, now: at(27, 10));
      expect(today.agendaAnchor, today.agenda[1].entry.key);
      expect(today.conflicts, {
        today.agenda[1].entry.key,
        today.agenda[2].entry.key,
      });
    },
  );

  test(
    'only today completions are in history and repeat backlog remains visible',
    () {
      final tasks = [
        item(
          'repeat',
          ItemKind.todo,
          at(25),
          repeat: RepeatFrequency.daily,
          completions: {'2026-11-25': at(27, 8).millisecondsSinceEpoch},
        ),
        item(
          'yesterday',
          ItemKind.todo,
          at(26),
          completions: {'': at(26, 9).millisecondsSinceEpoch},
        ),
        item('overdue', ItemKind.todo, at(23)),
        item('${demoPrefix}todo', ItemKind.todo, at(19)),
      ];
      final today = TodayProjection(items: tasks, now: at(27, 12));
      expect(today.todos.map((e) => e.item.id), ['overdue', 'repeat']);
      expect(today.todos.last.completionKey, '2026-11-26');
      expect(today.todoHistory.single.completionKey, '2026-11-25');
      expect(dueGroup(today.todos.first, at(27, 12)), DueGroup.overdue);
    },
  );

  test(
    'real effective course at its resolved time is unaffected by demo browsing',
    () {
      AcademicRecord<T> record<T extends AcademicData>(
        String id,
        T data, {
        String? parent,
        String? term,
      }) => AcademicRecord(
        id: id,
        data: data,
        parentId: parent,
        termId: term,
        source: ItemSource.manual,
        createdAt: 0,
        updatedAt: 0,
        revision: 1,
      );
      final dates = DayRange(civilDay(at(23)), civilDay(at(29)));
      final term = AcademicTerm(
        season: TermSeason.autumn,
        dates: dates,
        firstWeek: dates.first,
        weekCount: 1,
      );
      final records = [
        record('real-term', term),
        record(demoTermId, term),
        record(
          'settings',
          const AcademicPreferences(browsingTermId: demoTermId),
        ),
        for (final (courseId, termId) in [
          ('real-course', 'real-term'),
          ('${demoPrefix}course', demoTermId),
        ]) ...[
          record(courseId, CourseDetails(name: courseId), term: termId),
          record(
            '$courseId-pattern',
            CoursePattern(
              singleDate: civilDay(at(27)),
              time: const LessonTime.clock(540, 600),
            ),
            parent: courseId,
            term: termId,
          ),
        ],
      ];
      final projection = TodayProjection(
        items: [],
        academic: AcademicSnapshot(records),
        now: at(27, 9, 15),
      );
      expect(projection.agenda.single.entry.title, 'real-course');
      expect(projection.agenda.single.status, TodayEventStatus.ongoing);
      final ended = TodayProjection(
        items: [],
        academic: AcademicSnapshot(records),
        now: at(27, 10),
      );
      expect(ended.agendaHistory.single.entry.title, 'real-course');
    },
  );
}
