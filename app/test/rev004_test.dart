import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'fixtures/demo_data.dart';
import 'package:studyflow/data/input_history_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/demo_identity.dart';

AcademicTerm term() => AcademicTerm(
  season: TermSeason.autumn,
  dates: DayRange(academicDay('2026-08-31'), academicDay('2027-01-17')),
  firstWeek: academicDay('2026-08-31'),
  weekCount: 20,
);

void main() {
  test(
    'reference periods prefer ChangAn by default and honor the explicit campus',
    () {
      final day = academicDay('2026-11-28');
      expect(
        calendarReferencePeriods(AcademicSnapshot([]), null, day)[1]?.first,
        510,
      );
      final custom = AcademicSnapshot([
        AcademicRecord(
          id: 'display-preferences',
          source: ItemSource.manual,
          createdAt: 1,
          updatedAt: 1,
          revision: 1,
          data: const AcademicPreferences(
            referenceCampus: friendshipCampus,
            friendshipSummer: true,
          ),
        ),
      ]);
      final periods = calendarReferencePeriods(custom, null, day);
      expect(periods[1]?.first, 480);
      expect(periods[7]?.first, 870);
    },
  );

  test(
    'school defaults are virtual, seasonal and subordinate to existing profiles',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repo = AcademicRepository(database);
      final saved = await repo.saveTerm(2026, term());
      final date = academicDay('2026-11-23');
      final start = await repo.read();
      expect(
        start.campusOptions.keys,
        containsAll([changAnCampus, friendshipCampus]),
      );
      expect(
        resolveCampusBells(
          start,
          saved.id,
          changAnCampus,
          date,
        )!.periods[13]!.last,
        1285,
      );
      expect(
        resolveCampusBells(
          start,
          saved.id,
          friendshipCampus,
          date,
        )!.periods[7]!.first,
        840,
      );
      expect(start.of<CampusBells>(), isEmpty);
      expect((await repo.read()).records.length, start.records.length);

      await repo.saveCalendarDisplay(
        friendshipSummer: true,
        defaultCourseCampus: friendshipCampus,
      );
      final preferred = await repo.read();
      expect(
        resolveCampusBells(
          preferred,
          saved.id,
          friendshipCampus,
          date,
        )!.periods[7]!.first,
        870,
      );
      await repo.save(
        CampusBells(
          campus: friendshipCampus,
          dates: term().dates,
          periods: {1: const LessonTime.clock(490, 540)},
        ),
        termId: saved.id,
      );
      final customized = await repo.read();
      expect(
        resolveCampusBells(
          customized,
          saved.id,
          '友谊校区',
          date,
        )!.periods[1]!.first,
        490,
      );
      expect(resolveCampusBells(customized, saved.id, '其他校区', date), isNull);
      expect(customized.preferences.defaultCourseCampus, friendshipCampus);
    },
  );

  test(
    'demo load is idempotent, scoped and leaves real data and candidate history alone',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repo = AcademicRepository(database);
      final userTerm = await repo.saveTerm(2026, term(), select: true);
      final userCourse = await repo.save(
        const CourseDetails(name: '我的真实课程', campus: changAnCampus),
        termId: userTerm.id,
      );
      final demo = DemoData(database);
      final now = DateTime(2026, 11, 28, 10);
      expect(await demo.load(now), isTrue);
      expect(await demo.load(now.add(const Duration(days: 1))), isFalse);
      final snapshot = await repo.read();
      final sample = snapshot.of<AcademicTerm>().singleWhere(
        (record) => isDemoRecord(record.id),
      );
      expect(AcademicContext(snapshot, now).actual?.id, userTerm.id);
      expect(snapshot.preferences.browsingTermId, userTerm.id);
      final occurrences = CourseProjection(snapshot).query(
        DayRange(academicDay('2026-11-23'), academicDay('2026-11-29')),
        termId: sample.id,
      );
      final relative = occurrences.singleWhere(
        (lesson) => lesson.patternId == '${demoPrefix}pattern-relative',
      );
      expect(relative.start, now.add(const Duration(minutes: 8)));
      expect(occurrences.length - 1, inInclusiveRange(20, 25));
      final repository = DriftLocalItemRepository(database);
      expect(
        (await repository.listActive()).where((item) => isDemoRecord(item.id)),
        hasLength(12),
      );
      expect(
        (await InputHistoryRepository(database).read()).candidates.any(
          (candidate) => candidate.text.startsWith('示例'),
        ),
        isFalse,
      );
      await demo.clear();
      await demo.clear();
      final after = await repo.read();
      expect(after.read<CourseDetails>(userCourse.id)?.data.name, '我的真实课程');
      expect(after.records.keys.where(isDemoRecord), isEmpty);
      expect(after.preferences.browsingTermId, userTerm.id);
      expect(await repository.listActive(), isEmpty);
    },
  );
}
