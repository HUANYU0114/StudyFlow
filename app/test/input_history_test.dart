import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/input_history_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/appearance.dart';
import 'package:studyflow/domain/input_history.dart';
import 'package:studyflow/domain/item_colors.dart';
import 'package:studyflow/domain/local_item.dart';

LocalItem event(
  String id,
  ItemKind kind,
  String? place,
  int stamp, {
  String? courseId,
}) => LocalItem(
  id: id,
  kind: kind,
  title: id,
  source: ItemSource.manual,
  precision: TimePrecision.date,
  civilDate: '2026-11-27',
  completeness: DataCompleteness.partial,
  updatedAtUtcMs: stamp,
  location: place,
  courseId: courseId,
);

void main() {
  test(
    'legacy preferences and course patterns decode with the same schema',
    () {
      final old =
          AcademicData.fromJson(AcademicKind.preferences, {
                'calendarView': 'day',
              })
              as AcademicPreferences;
      expect(old.calendarView, 'week');
      final pattern =
          AcademicData.fromJson(AcademicKind.pattern, {
                'weekday': 1,
                'weeks': TeachingWeeks(1, 10).toJson(),
                'time': const LessonTime.unknown().toJson(),
              })
              as CoursePattern;
      expect(pattern.notes, isNull);
      expect(pattern.time.kind, LessonTimeKind.unknown);
    },
  );

  test(
    'cross-module searchable history survives reopen and removal preserves items',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'studyflow-candidates-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/studyflow.sqlite');
      final db = StudyFlowDatabase(NativeDatabase(file));
      final academic = AcademicRepository(db);
      final history = InputHistoryRepository(db);
      final start = academicDay('2026-08-31');
      final term = await academic.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(start, academicDay('2027-01-17')),
          firstWeek: start,
          weekCount: 20,
        ),
      );
      final course = await academic.save(
        const CourseDetails(
          name: '合成设计课',
          teacher: '示例讲师',
          campus: '北区校区',
          location: '实验楼 A101',
        ),
        termId: term.id,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      final local = DriftLocalItemRepository(db);
      await local.add(
        event('合成考试', ItemKind.exam, '实验楼Ａ１０１', now + 10),
        locationCampus: '北区',
      );
      await local.add(
        event('合成日程', ItemKind.schedule, '实验楼 A101', now + 20),
        locationCampus: '南区',
      );
      await local.add(event('个人讨论', ItemKind.schedule, '讨论室 202', now + 30));
      final saved = await history.read();
      final places = saved.search(
        InputKind.location,
        '实A1',
        campus: campusKey('北区校区'),
      );
      expect(places.map((entry) => entry.campus), [
        campusKey('北区'),
        campusKey('南区'),
      ]);
      expect(places.first.uses, 2);
      expect(places.first.text, '实验楼Ａ１０１');
      expect(saved.search(InputKind.teacher, '例讲').single.text, '示例讲师');
      expect(saved.search(InputKind.course, '设课').single.text, '合成设计课');
      await history.remove(places.first);
      expect(
        (await local.listActive())
            .where((item) => item.kind == ItemKind.exam)
            .single
            .location,
        '实验楼Ａ１０１',
      );
      final todo = event(
        '合成待办',
        ItemKind.todo,
        null,
        now + 40,
        courseId: course.id,
      );
      final before = localItemColor(todo, await academic.read());
      expect(before, stableItemColor(course.id));
      await DriftAppearanceRepository(
        db,
      ).save(const Appearance(accent: 0xff39507c));
      await db.close();

      final opened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(opened.close);
      final reopened = await InputHistoryRepository(opened).read();
      expect(
        reopened.search(InputKind.location, '实A1').single.campus,
        campusKey('南区'),
      );
      expect(reopened.search(InputKind.location, '讨论2').single.text, '讨论室 202');
      expect(
        localItemColor(todo, await AcademicRepository(opened).read()),
        before,
      );
      expect(
        (await DriftAppearanceRepository(opened).read()).accent,
        0xff39507c,
      );
      expect(opened.schemaVersion, 9);
    },
  );

  test(
    'invalid second arrangement rolls back the course and input observations',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final academic = AcademicRepository(db);
      final start = academicDay('2026-08-31');
      final term = await academic.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(start, academicDay('2026-09-13')),
          firstWeek: start,
          weekCount: 2,
        ),
      );
      await expectLater(
        db.transaction(() async {
          final course = await academic.save(
            const CourseDetails(name: '应整组回滚', location: '回滚实验室'),
            termId: term.id,
          );
          await academic.save(
            CoursePattern(singleDate: start, location: '回滚地点'),
            termId: term.id,
            parentId: course.id,
          );
          await academic.save(
            CoursePattern(singleDate: academicDay('2024-01-01')),
            termId: term.id,
            parentId: course.id,
          );
        }),
        throwsFormatException,
      );
      expect((await academic.read()).of<CourseDetails>(), isEmpty);
      expect((await InputHistoryRepository(db).read()).candidates, isEmpty);
    },
  );
}
