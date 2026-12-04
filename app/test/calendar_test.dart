import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/calendar_layout.dart';
import 'package:studyflow/domain/festivals.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/item_timing.dart';

void main() {
  test('week spillover is queried once and civil item dates remain intact', () {
    final monday = academicDay('2026-11-23');
    final sunday = shiftDay(monday, 6);
    final nextMonday = shiftDay(monday, 7);
    final week = DayRange(monday, sunday);
    final nextWeek = DayRange(nextMonday, shiftDay(nextMonday, 6));
    DateTime at(DateTime day, int hour, int minute) =>
        DateTime(day.year, day.month, day.day, hour, minute);
    final query = CalendarQuery(AcademicSnapshot([]), [
      event('Sunday early', ItemKind.exam, sunday, start: at(sunday, 2, 31)),
      event('Monday early', ItemKind.exam, monday, start: at(monday, 5, 59)),
      event(
        'Next Monday early',
        ItemKind.todo,
        nextMonday,
        start: at(nextMonday, 0, 17),
      ),
      event(
        'At boundary',
        ItemKind.schedule,
        nextMonday,
        start: at(nextMonday, 6, 0),
      ),
      event(
        'Across week',
        ItemKind.schedule,
        sunday,
        start: at(sunday, 23, 17),
        end: at(nextMonday, 6, 13),
      ),
      event(
        'Ends at boundary',
        ItemKind.schedule,
        sunday,
        start: at(sunday, 23, 35),
        end: at(nextMonday, 6, 0),
      ),
      event('Monday untimed', ItemKind.schedule, nextMonday),
      event(
        'Exam finish only',
        ItemKind.exam,
        sunday,
        end: at(nextMonday, 4, 22),
      ),
    ]);
    List<String> column(DayRange range, DateTime day) => query
        .query(WeekDisplayDay.queryRange(range), includeDeadlines: true)
        .where(WeekDisplayDay(day).contains)
        .map((entry) => entry.title)
        .toList();

    expect(column(week, monday), isEmpty);
    expect(column(week, shiftDay(sunday, -1)), ['Sunday early']);
    expect(
      column(week, sunday),
      unorderedEquals([
        'Across week',
        'Ends at boundary',
        'Next Monday early',
        'Exam finish only',
      ]),
    );
    expect(
      column(nextWeek, nextMonday),
      unorderedEquals(['Across week', 'At boundary', 'Monday untimed']),
    );
    expect(
      column(
        DayRange(shiftDay(monday, -7), shiftDay(monday, -1)),
        shiftDay(monday, -1),
      ),
      ['Monday early'],
    );
    expect(
      query.query(DayRange(sunday, sunday)).map((entry) => entry.title),
      unorderedEquals(['Sunday early', 'Across week', 'Ends at boundary']),
    );
    expect(
      query
          .query(DayRange(nextMonday, nextMonday), includeDeadlines: true)
          .map((entry) => entry.title),
      unorderedEquals([
        'Across week',
        'Ends at boundary',
        'Next Monday early',
        'At boundary',
        'Monday untimed',
        'Exam finish only',
      ]),
    );
  });

  test(
    'edited and deleted local events stay consistent after reopening SQLite',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyflow-calendar-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/planner.sqlite');
      final day = academicDay('2026-11-23');
      final at = DateTime(2026, 11, 23, 10, 17);
      final database = StudyFlowDatabase(NativeDatabase(file));
      try {
        final repo = DriftLocalItemRepository(database);
        await repo.add(
          event('Exam', ItemKind.exam, day, id: 'exam', start: at),
        );
        await repo.add(
          event('Deleted schedule', ItemKind.schedule, day, id: 'old'),
        );
        await repo.add(
          event('Untimed schedule', ItemKind.schedule, day, id: 'kept'),
        );
        expect(
          await repo.update(
            event('Edited exam', ItemKind.exam, day, id: 'exam', start: at),
          ),
          isTrue,
        );
        expect(await repo.markDeleted('old', 2), isTrue);
      } finally {
        await database.close();
      }
      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final items = await DriftLocalItemRepository(
        reopened,
      ).watchActive().first;
      final query = CalendarQuery(AcademicSnapshot([]), items);
      final natural = query.query(DayRange(day, day));
      expect(natural.map((entry) => (entry.title, entry.calendarTime)), [
        ('Edited exam', at),
        ('Untimed schedule', null),
      ]);
      final week = DayRange(day, shiftDay(day, 6));
      expect(
        query
            .query(WeekDisplayDay.queryRange(week))
            .where(WeekDisplayDay(day).contains)
            .map((entry) => entry.key),
        natural.map((entry) => entry.key),
      );
      expect(scheduleForDay(items, at).map((entry) => entry.item.title), [
        'Edited exam',
        'Untimed schedule',
      ]);
    },
  );

  test('official first teaching Monday gives week 13 on November 27', () {
    final term = AcademicTerm(
      season: TermSeason.autumn,
      dates: DayRange(academicDay('2026-08-31'), academicDay('2027-01-17')),
      firstWeek: academicDay('2026-08-31'),
      weekCount: 20,
    );
    expect(term.weekOf(academicDay('2026-11-27')), 13);
    expect(campusKey('长安校区'), campusKey('长安'));
    expect(campusKey('campus:长安'), campusKey('长安'));
    expect(
      AcademicData.fromJson(AcademicKind.preferences, {
        'browsingTermId': 'old',
      }).toJson()['calendarView'],
      isNull,
    );
  });

  test(
    'conflicts receive separate lanes and touching intervals do not overlap',
    () {
      const entry = CalendarEntry(
        key: 'test',
        kind: CalendarBusinessKind.course,
        title: '合成',
      );
      final slots = calendarLanes([
        (entry: entry, start: 480, end: 550),
        (entry: entry, start: 510, end: 560),
        (entry: entry, start: 560, end: 600),
      ]);
      expect(slots.map((slot) => (slot.lane, slot.count)), [
        (0, 2),
        (1, 2),
        (0, 1),
      ]);
    },
  );

  test('deadline projects as a point and does not change availability', () {
    final day = academicDay('2026-11-27');
    final item = LocalItem(
      id: 'todo-fixture',
      kind: ItemKind.todo,
      title: '合成待办',
      source: ItemSource.manual,
      precision: TimePrecision.minute,
      civilDate: civilKey(day),
      startsAtUtcMs: DateTime(2026, 11, 27, 10).millisecondsSinceEpoch,
      completeness: DataCompleteness.complete,
      updatedAtUtcMs: 1,
    );
    final range = DayRange(day, day);
    final query = CalendarQuery(AcademicSnapshot([]), [item]);
    final point = query.query(range, includeDeadlines: true).single;
    expect(point.kind, CalendarBusinessKind.todo);
    expect(point.start, DateTime(2026, 11, 27, 10));
    expect(point.end, isNull);
    expect(
      query
          .availability(
            range,
            TimeInterval(DateTime(2026, 11, 27, 8), DateTime(2026, 11, 27, 12)),
          )
          .free,
      hasLength(1),
    );
  });

  test('festival dates are local display labels', () {
    expect(festivalsOn(academicDay('2026-09-25')), contains('中秋节'));
    expect(festivalsOn(academicDay('2027-02-06')), contains('春节'));
    expect(festivalsOn(academicDay('2026-10-01')), ['国庆节']);
  });
}

LocalItem event(
  String title,
  ItemKind kind,
  DateTime day, {
  String? id,
  DateTime? start,
  DateTime? end,
}) => LocalItem(
  id: id ?? title,
  kind: kind,
  title: title,
  source: ItemSource.manual,
  precision: start == null && end == null
      ? TimePrecision.date
      : TimePrecision.minute,
  civilDate: civilKey(day),
  startsAtUtcMs: start?.millisecondsSinceEpoch,
  endsAtUtcMs: end?.millisecondsSinceEpoch,
  completeness: DataCompleteness.partial,
  updatedAtUtcMs: 1,
);
