import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/festivals.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/today_projection.dart';

import 'rev003_workflow_test.dart' show termAt;
import 'today_projection_test.dart' show at, item;

void main() {
  test('overlap, preview and deletion share one live projection', () async {
    final db = StudyFlowDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = AcademicRepository(db);
    final personal = DriftLocalItemRepository(db);
    final now = at(27, 8);
    final today = academicDay('2026-11-27');
    final old = await repo.saveTerm(
      2025,
      termAt(at(1, 8).subtract(const Duration(days: 40)), TermSeason.spring),
    );
    final future = await repo.saveTerm(
      2027,
      termAt(at(27, 8).add(const Duration(days: 60)), TermSeason.spring),
    );
    final first = await repo.saveTerm(2026, termAt(now, TermSeason.spring));
    final second = await repo.saveTerm(2026, termAt(now, TermSeason.autumn));
    for (final term in [first, second]) {
      final course = await repo.save(
        CourseDetails(name: term.id),
        termId: term.id,
      );
      await repo.save(
        CoursePattern(
          singleDate: today,
          time: const LessonTime.clock(600, 650),
        ),
        termId: term.id,
        parentId: course.id,
      );
    }
    await personal.add(
      item(
        '个人事项',
        ItemKind.schedule,
        at(27, 12),
        start: at(27, 12),
        end: at(27, 13),
      ),
    );
    Future<void> expectProjection(String? expected) async {
      final snap = await repo.read();
      final items = await personal.listActive();
      final active = AcademicContext(snap, now).active;
      expect(active?.id, expected);
      expect(
        TodayProjection(
          items: items,
          now: now,
          academic: snap,
        ).agenda.map((entry) => entry.entry.title),
        unorderedEquals([?expected, '个人事项']),
      );
      for (final range in [
        DayRange(academicDay('2026-11-23'), academicDay('2026-11-29')),
        DayRange(academicDay('2026-11-01'), academicDay('2026-11-30')),
      ]) {
        expect(
          CalendarQuery(snap, items)
              .query(
                range,
                courseTermId: active?.id,
                includeCourses: active != null,
              )
              .map((entry) => entry.title),
          unorderedEquals([?expected, '个人事项']),
        );
      }
    }

    await repo.setBrowsing(first.id, today: now);
    await expectProjection(first.id);
    for (final preview in [old, future]) {
      await repo.setBrowsing(preview.id, today: now);
      expect((await repo.read()).preferences.browsingTermId, preview.id);
      await expectProjection(first.id);
    }
    await repo.setBrowsing(null);
    final removal = await repo.previewRemoval(
      first.id,
      AcademicRemovalScope.term,
    );
    await repo.applyRemoval(removal, now);
    await expectProjection(second.id);
    for (final term in [second, old, future]) {
      await repo.applyRemoval(
        await repo.previewRemoval(term.id, AcademicRemovalScope.term),
        now,
      );
    }
    await expectProjection(null);
    expect((await personal.listActive()).single.title, '个人事项');
  });

  test(
    'display preferences and independent yearly dates survive reopening',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyflow-rev004-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/settings.sqlite');
      final start = academicDay('2024-02-29');
      final db = StudyFlowDatabase(NativeDatabase(file));
      final repo = AcademicRepository(db);
      try {
        await repo.saveCalendarDisplay(
          view: 'month',
          filters: ['exam', 'monthCourses'],
          campusName: '测试校区',
          density: 48,
          referenceCampus: friendshipCampus,
          defaultCourseCampus: friendshipCampus,
          friendshipSummer: true,
        );
        await repo.save(
          CalendarMark(
            CalendarMarkKind.birthday,
            '合成生日',
            DayRange(start, start),
            repeatsYearly: true,
          ),
        );
      } finally {
        await db.close();
      }

      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final snapshot = await AcademicRepository(reopened).read();
      final prefs = snapshot.preferences;
      expect(prefs.calendarView, 'month');
      expect(prefs.calendarFilters, ['exam', 'monthCourses']);
      expect(prefs.timelineDensity, 48);
      expect(prefs.referenceCampus, friendshipCampus);
      expect(prefs.defaultCourseCampus, friendshipCampus);
      expect(prefs.friendshipSummer, isTrue);
      expect(prefs.campuses.values, contains('测试校区'));
      final mark = snapshot.of<CalendarMark>().single;
      expect(mark.termId, isNull);
      expect(mark.data.occursOn(academicDay('2028-02-29')), isTrue);
      expect(mark.data.occursOn(academicDay('2025-02-28')), isFalse);
      expect(mark.data.occursOn(academicDay('2020-02-29')), isFalse);
    },
  );

  test('published solar terms and official workdays are separate data', () {
    expect(solarTermOn(DateTime(2026, 12, 22)), '冬至');
    expect(solarTermOn(DateTime(2027, 3, 6)), '惊蛰');
    expect(publicHolidayOn(DateTime(2026, 10, 10)), '调休上班');
    expect(publicHolidayOn(DateTime(2027, 1, 1)), '节假日放假');
    expect(publicHolidayOn(DateTime(2028, 1, 1)), isNull);
  });
}
