import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/learning_state.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/official_import.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart'
    show RawPayload, parseExamArrangement;
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/today_projection.dart';

RawPayload semester({
  int id = 212,
  String code = '2026-2027-1',
  String first = '2026-11-04',
  String last = '2027-01-17',
}) => RawPayload(
  body: jsonEncode({
    'id': id,
    'code': code,
    'startDate': first,
    'endDate': last,
  }),
);

Map<String, Object> row({
  String name = '合成课程',
  bool code = true,
  int weekday = 5,
  List<int>? weeks = const [4, 6],
  String room = 'A1',
  String teacher = '测试教师',
  String campus = '长安校区',
}) => {
  'courseName': name,
  if (code) 'courseCode': 'FIXTURE-1',
  'weekday': weekday,
  'startUnit': 1,
  'endUnit': 2,
  'weekIndexes': ?weeks,
  'campus': campus,
  'room': room,
  'teachers': [teacher],
};

RawPayload schedule(List<Object> rows) => RawPayload(
  body: jsonEncode({
    'studentTableVm': {'activities': rows},
  }),
);

RawPayload exam({
  String date = '2026-11-27',
  String time = '14:00~16:00',
  String room = 'A2',
}) => RawPayload(
  body:
      '''
<!-- Synthetic fixture: intentionally omitted table cell and row end tags. -->
<table id=exams><tr class=unfinished>
<td><div class=time>$date $time</div><span>$room</span>
<td><span>合成考试</span><span class=tag-span>期末</span>
</table>
''',
);

void main() {
  late StudyFlowDatabase db;
  late OfficialImportService service;
  late AcademicRepository academic;
  late DriftLocalItemRepository local;
  final now = DateTime(2026, 11, 27, 7);
  final day = academicDay('2026-11-27');

  test('official exam table accepts an empty row but rejects undecodable data', () {
    final empty = parseExamArrangement(
      const RawPayload(
        body:
            '<table id="exams"><tbody><tr><td colspan="4">暂无"未结束"的考试安排</td></tr></tbody></table>',
      ),
    );
    expect(empty.value, isEmpty);
    final malformed = parseExamArrangement(
      const RawPayload(
        body:
            '<table id="exams"><tbody><tr><td>格式变化</td><td>未知</td></tr></tbody></table>',
      ),
    );
    expect(malformed.value, isNull);
  });

  setUp(() {
    db = StudyFlowDatabase(NativeDatabase.memory());
    service = OfficialImportService(db);
    academic = AcademicRepository(db);
    local = DriftLocalItemRepository(db);
    addTearDown(db.close);
  });

  Future<OfficialImportPreview> preview({
    RawPayload? term,
    RawPayload? table,
    RawPayload? catalog,
    RawPayload? exams,
  }) => service.preview(
    semester: term,
    timetable: table,
    catalog: catalog,
    exams: exams,
    now: now,
  );

  Future<void> apply(OfficialImportPreview plan) =>
      service.apply(plan, now: now, activateCurrentTerm: true);

  test(
    'distinguishes missing, empty, invalid and partial schedule coverage',
    () async {
      final initial = await preview(term: semester(), table: schedule([row()]));
      expect(initial.scheduleCoverage, OfficialScheduleCoverage.ready);
      await apply(initial);
      final original = (await academic.read()).of<CoursePattern>().single;
      final catalog = RawPayload(
        body:
            '{"lessons":[{"semester":{"id":212},"nameZh":"合成课程","code":"FIXTURE-1"}]}',
      );
      final cases = <(RawPayload?, OfficialScheduleCoverage)>[
        (null, OfficialScheduleCoverage.missing),
        (schedule([]), OfficialScheduleCoverage.empty),
        (
          const RawPayload(body: '{"activities":{}}'),
          OfficialScheduleCoverage.invalid,
        ),
        (schedule([row(weeks: [])]), OfficialScheduleCoverage.invalid),
        (
          schedule([row(), row(weeks: [], weekday: 2)]),
          OfficialScheduleCoverage.partial,
        ),
      ];
      for (final (table, expected) in cases) {
        final proposal = await preview(
          term: semester(),
          table: table,
          catalog: catalog,
        );
        expect(proposal.scheduleCoverage, expected);
        expect(proposal.receivedCourses, 1);
        await apply(proposal);
        final retained = (await academic.read()).of<CoursePattern>().single;
        expect(retained.id, original.id);
        expect(retained.data.toJson(), original.data.toJson());
      }
    },
  );

  const fullExamWithoutFinishedFlag = RawPayload(
    body: '''
<table id="exams"><tr>
<td><div class=time>2026-11-27 14:00~16:00</div><div><span>长安校区</span><span>测试楼</span><span>测试-104</span></div></td>
<td><span>合成考试</span><span class=tag-span>期末</span></td></tr></table>
''',
  );

  test(
    'a deleted duplicate cannot block the active exam venue update',
    () async {
      await apply(await preview(exams: exam(room: '长安校区')));
      final before = (await local.listActive()).single;
      expect(before.reminderMinutes, 30);
      await local.add(
        LocalItem(
          id: 'deleted-legacy-exam',
          kind: before.kind,
          source: before.source,
          sourceRecordId: before.sourceRecordId,
          title: before.title,
          precision: before.precision,
          civilDate: before.civilDate,
          startsAtUtcMs: before.startsAtUtcMs,
          endsAtUtcMs: before.endsAtUtcMs,
          location: before.location,
          completeness: before.completeness,
          updatedAtUtcMs: before.updatedAtUtcMs,
          deletedAtUtcMs: before.updatedAtUtcMs,
        ),
      );
      await db.customStatement(
        'UPDATE local_items SET notes=?, reminder_minutes=? WHERE id=?',
        ['保留个人备注', 15, before.id],
      );

      final plan = await preview(exams: fullExamWithoutFinishedFlag);
      expect(plan.examMatchCounts['activeSameSource'], 1);
      expect(plan.examMatchCounts['deletedSameSource'], 1);
      expect(plan.exams.single.previous?.id, before.id);
      expect(plan.exams.single.incoming.location, '长安校区 测试楼 测试-104');
      await apply(plan);

      final after = (await local.listActive()).single;
      expect(after.id, before.id);
      expect(after.location, '长安校区 测试楼 测试-104');
      expect(after.notes, '保留个人备注');
      expect(after.reminderMinutes, 15);
      expect(
        (await local.listImportedExams()).where(
          (row) => row.deletedAtUtcMs != null,
        ),
        hasLength(1),
      );
      expect(
        (await preview(exams: fullExamWithoutFinishedFlag)).exams,
        isEmpty,
      );
      expect(
        await local.markDeleted(after.id, after.updatedAtUtcMs + 1),
        isTrue,
      );
      final deletedOnly = await preview(exams: fullExamWithoutFinishedFlag);
      expect(deletedOnly.examMatchCounts['keptDeleted'], 1);
      expect(deletedOnly.canImport, isFalse);
    },
  );

  test('a manually edited venue is also protected in preview', () async {
    await apply(await preview(exams: exam()));
    final before = (await local.listActive()).single;
    expect(
      await local.update(
        LocalItem(
          id: before.id,
          kind: before.kind,
          source: before.source,
          sourceRecordId: before.sourceRecordId,
          title: before.title,
          precision: before.precision,
          civilDate: before.civilDate,
          startsAtUtcMs: before.startsAtUtcMs,
          endsAtUtcMs: before.endsAtUtcMs,
          location: '长安校区',
          completeness: before.completeness,
          updatedAtUtcMs: before.updatedAtUtcMs,
          revision: before.revision,
        ),
      ),
      isTrue,
    );
    final plan = await preview(exams: fullExamWithoutFinishedFlag);
    expect(plan.examMatchCounts['keptManualVenue'], 1);
    expect(plan.exams, isEmpty);
    expect((await local.listActive()).single.location, '长安校区');
  });

  test(
    'exam improves the original venue and uses an explicit same-term course code',
    () async {
      await apply(await preview(exams: exam(room: '长安校区')));
      final id = (await local.listActive()).single.id;
      final full = RawPayload(
        body: '''
<table id="exams"><tr class=unfinished data-exam-course-code="FIXTURE-1">
<td><div class=time>2026-11-27 14:00~16:00</div><div><span>长安校区</span><span>测试楼</span><span>测试-104</span></div></td>
<td><span>合成考试</span><span class=tag-span>期末</span></td></tr></table>
''',
      );
      await apply(
        await preview(term: semester(), table: schedule([row()]), exams: full),
      );
      final first = (await local.listActive()).single;
      final course = (await academic.read()).of<CourseDetails>().single;
      expect(first.id, id);
      expect(first.courseId, course.id);
      expect(first.location, '长安校区 测试楼 测试-104');
      expect((await preview(exams: full)).canImport, isFalse);
    },
  );

  for (final catalogFirst in [true, false]) {
    test(
      '16 catalogue courses and 60 timetable records (catalogue first: $catalogFirst)',
      () async {
        String code(int i) => 'SYN${(100 + i)}';
        double credit(int i) => i < 11
            ? 2
            : i < 14
            ? 1.5
            : i == 14
            ? 1
            : 2;
        final catalog = RawPayload(
          body: jsonEncode({
            'data': {
              'lessons': [
                for (var i = 0; i < 17; i++)
                  {
                    'semester': {'id': i < 16 ? 212 : 211},
                    'nameZh': '合成课程 $i',
                    'code': code(i),
                    'course': {
                      'code': code(i),
                      'credits': credit(i),
                      'mngtDepartment': {'nameZh': '合成学院'},
                      'courseType': {'nameZh': '合成类别'},
                      if (i >= 14) 'online': true,
                    },
                    'campus': {'code': 'CH', 'nameZh': '长安校区'},
                    'compulsorys': true,
                    'examMode': {'nameZh': '考查'},
                    'teacherAssignmentStr': '合成教师',
                    'scheduleStartWeek': i < 14 ? 4 : null,
                  },
              ],
            },
          }),
        );
        final timetable = schedule([
          for (var i = 0; i < 14; i++)
            for (var j = 0; j < (i < 10 ? 4 : 5); j++)
              {
                ...row(name: '本合成课程 $i', campus: '友谊校区', weekday: j + 1),
                'courseCode': '${code(i)}.01',
                'scheduleSource': 'dom',
                'lessonCode': '${code(i)}.01',
              },
        ]);
        await apply(
          await preview(
            term: semester(),
            catalog: catalogFirst ? catalog : null,
            table: catalogFirst ? null : timetable,
          ),
        );
        expect(
          (await academic.read()).of<CoursePattern>(),
          hasLength(catalogFirst ? 0 : 60),
        );
        await apply(
          await preview(
            term: semester(),
            catalog: catalogFirst ? null : catalog,
            table: catalogFirst ? timetable : null,
          ),
        );
        final before = await academic.read();
        for (var repeat = 0; repeat < 2; repeat++) {
          await apply(
            await preview(term: semester(), catalog: catalog, table: timetable),
          );
        }
        final snapshot = await academic.read();
        final courses = snapshot.of<CourseDetails>().toList();
        expect(
          courses.map((record) => record.id).toSet(),
          before.of<CourseDetails>().map((record) => record.id).toSet(),
        );
        expect(courses, hasLength(16));
        final patterns = snapshot.of<CoursePattern>().toList();
        expect(patterns, hasLength(60));
        expect(
          patterns.map((record) => record.id).toSet(),
          before.of<CoursePattern>().map((record) => record.id).toSet(),
        );
        final scheduled = patterns.map((record) => record.parentId).toSet();
        double total(Iterable<AcademicRecord<CourseDetails>> rows) =>
            rows.fold(0.0, (sum, row) => sum + row.data.credits!);
        expect(total(courses), 29.5);
        expect(
          total(courses.where((record) => scheduled.contains(record.id))),
          26.5,
        );
        expect(
          total(courses.where((record) => !scheduled.contains(record.id))),
          3,
        );
        expect(courses.where((record) => record.data.online), hasLength(2));
        expect(courses.first.data.officialInfo['department'], '合成学院');
        expect(courses.first.data.officialInfo['campusCode'], 'CH');
        expect(patterns.first.data.rawCourseCode, endsWith('.01'));
        expect(
          CourseProjection(snapshot)
              .query(DayRange(day, day))
              .every((lesson) => campusKey(lesson.campus) == friendshipCampus),
          isTrue,
        );
        await academic.saveImportedGrades([
          ImportedGradeSheet('212', [
            {
              'name': '合成课程',
              'courseCode': code(0),
              'credits': 2,
              'score': '90',
              'points': 3.9,
            },
          ]),
          ImportedGradeSheet('211', [
            {'name': '往年同码', 'courseCode': code(1), 'score': '90'},
          ]),
        ], null);
        final unposted = LearningState(
          await academic.read(),
        ).currentCandidates(now);
        expect(unposted, hasLength(15));
        expect(
          unposted.map((record) => record.code),
          containsAll([code(1), code(14), code(15)]),
        );
        expect(unposted.map((record) => record.code), isNot(contains(code(0))));
        await apply(
          await preview(
            term: semester(),
            catalog: RawPayload(body: '{"lessons":[]}'),
          ),
        );
        expect(total((await academic.read()).of<CourseDetails>()), 29.5);
      },
    );
  }

  test(
    'lesson class keeps same-course simultaneous sections distinct',
    () async {
      final data = schedule([
        for (final (section, room) in [('01', 'X100'), ('02', 'X101')])
          {
            ...row(name: '合成实验', room: room),
            'courseCode': 'SYN100',
            'lessonCode': 'SYN100.$section',
          },
      ]);
      final plan = await preview(term: semester(), table: data);
      expect(plan.courses.single.patterns, hasLength(2));
      await apply(plan);
      final snapshot = await academic.read();
      expect(
        CourseProjection(snapshot).query(DayRange(day, day)),
        hasLength(2),
      );
    },
  );

  test(
    'built-in profiles cover all documented periods on a new term',
    () async {
      final term = await academic.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(day, day),
          firstWeek: day,
          weekCount: 1,
        ),
      );
      for (final (campus, count, start) in [
        (changAnCampus, 13, 840),
        (friendshipCampus, 12, 840),
      ]) {
        final periods = resolveCampusBells(
          await academic.read(),
          term.id,
          campus,
          day,
        )!.periods;
        expect(periods.keys, orderedEquals(List.generate(count, (i) => i + 1)));
        expect(periods[7]!.first, start);
      }
      await academic.saveCalendarDisplay(friendshipSummer: true);
      final summer = resolveCampusBells(
        await academic.read(),
        term.id,
        friendshipCampus,
        day,
      )!.periods;
      expect(summer.keys, orderedEquals(List.generate(12, (i) => i + 1)));
      expect(summer[7]!.first, 870);
    },
  );

  test(
    'November 27 periods 7–8 resolve with campus evidence or the default',
    () async {
      final plan = await preview(
        term: semester(first: '2026-08-31'),
        table: schedule([
          for (final (campus, weekday, room) in [
            ('', DateTime.friday, '长安校区 合成教室'),
            ('', DateTime.thursday, '长安校区／友谊校区'),
            ('campus:长安校区', DateTime.wednesday, '合成教室'),
          ])
            {
              ...row(
                name: '模拟电子技术基础 I',
                campus: campus,
                weekday: weekday,
                room: room,
                weeks: [for (var i = 9; i <= 16; i++) i],
              ),
              'startUnit': 7,
              'endUnit': 8,
            },
        ]),
      );
      final unplaced = await service.apply(
        plan,
        now: now,
        activateCurrentTerm: true,
      );
      expect(unplaced, isEmpty);
      final snapshot = await academic.read();
      final lesson = CourseProjection(
        snapshot,
      ).query(DayRange(day, day)).single;
      expect(lesson.week, 13);
      expect(campusKey(lesson.campus), changAnCampus);
      expect(lesson.start, DateTime(2026, 11, 27, 14));
      expect(lesson.end, DateTime(2026, 11, 27, 15, 40));
      final thursday = academicDay('2026-11-26');
      final entry = CalendarQuery(
        snapshot,
        [],
      ).query(DayRange(thursday, thursday)).single;
      expect(entry.lesson!.name, '模拟电子技术基础 I');
      expect(entry.start, DateTime(2026, 11, 26, 14));
      expect(entry.lesson!.usesDefaultCampus, isTrue);
      await academic.saveCalendarDisplay(
        defaultCourseCampus: friendshipCampus,
        friendshipSummer: true,
      );
      final configured = CourseProjection(await academic.read());
      expect(
        configured.query(DayRange(thursday, thursday)).single.start,
        DateTime(2026, 11, 26, 14, 30),
      );
      expect(
        configured.query(DayRange(day, day)).single.start,
        DateTime(2026, 11, 27, 14),
      );
      final wednesday = academicDay('2026-11-25');
      expect(
        CourseProjection(
          snapshot,
        ).query(DayRange(wednesday, wednesday)).single.start,
        DateTime(2026, 11, 25, 14),
      );
    },
  );

  test(
    'location variants are coalesced and reimport preserves row IDs',
    () async {
      const name = '大学物理Ⅱ（下）';
      final decorated = {
        ...row(name: '本$name', room: '教西D-106', weeks: [5], weekday: 4),
        'building': '教学西楼D座',
      };
      final canonical = row(
        name: name,
        room: '教西D-106',
        weeks: [5],
        weekday: 4,
      );
      for (final rows in [
        [decorated, canonical, decorated, canonical],
        [canonical],
      ]) {
        final selected = await preview(term: semester(), table: schedule(rows));
        expect(selected.courses.single.patterns, hasLength(1));
        await apply(selected);
      }
      final snapshot = await academic.read();
      expect(snapshot.of<CourseDetails>(), hasLength(1));
      expect(snapshot.of<CoursePattern>(), hasLength(1));
    },
  );

  test(
    'an unambiguous uncoded alias reuses its coded official record',
    () async {
      const name = '大学物理Ⅱ（下）';
      final coded = row(name: '本$name', room: '教西D-106');
      final uncoded = {
        ...row(name: name, code: false, room: '教西D-106'),
        'building': '教学西楼D座',
      };
      final first = await preview(
        term: semester(),
        table: schedule([coded, uncoded]),
      );
      expect(first.courses.single.patterns, hasLength(1));
      await apply(first);
      final original = await academic.read();
      final oldCourse = original.of<CourseDetails>().single;
      final oldPattern = original.of<CoursePattern>().single;
      final next = await preview(term: semester(), table: schedule([uncoded]));
      await apply(next);
      final snapshot = await academic.read();
      expect(snapshot.of<CourseDetails>().single.id, oldCourse.id);
      expect(
        snapshot.of<CourseDetails>().single.data.code,
        oldCourse.data.code,
      );
      expect(snapshot.of<CoursePattern>().single.id, oldPattern.id);
    },
  );

  test(
    'preview and confirmation are atomic, idempotent and appear in all projections',
    () async {
      final manual = await academic.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(day, DateTime.utc(2027, 1, 17)),
          firstWeek: day,
          weekCount: 6,
        ),
      );
      final args = (table: schedule([row()]), term: semester(), exams: exam());
      final proposed = await preview(
        table: args.table,
        term: args.term,
        exams: args.exams,
      );
      expect(await local.listActive(), isEmpty);
      expect((await academic.read()).of<CourseDetails>(), isEmpty);
      expect(proposed.courses.single.details.credits, isNull);
      await apply(proposed);
      var state = await academic.read();
      final official = state.of<AcademicTerm>().singleWhere(
        (record) => record.source == ItemSource.official,
      );
      final storedCourse = state.of<CourseDetails>().single;
      final storedExam = (await local.listActive()).single;
      expect(state.read<AcademicTerm>(manual.id), isNotNull);
      expect(official.data.firstWeek, academicDay('2026-11-02'));
      expect(AcademicContext(state, now).active?.id, official.id);
      expect(
        storedExam.startsAtUtcMs,
        DateTime.utc(2026, 11, 27, 6).millisecondsSinceEpoch,
      );

      final today = TodayProjection(
        academic: state,
        items: [storedExam],
        now: now,
      );
      expect(today.agenda.map((event) => event.entry.title), contains('合成课程'));
      expect(today.exams.single.entry.title, storedExam.title);
      for (final first in ['2026-11-23', '2026-11-01']) {
        final entries = CalendarQuery(state, [storedExam]).query(
          DayRange(academicDay(first), academicDay('2026-11-30')),
          courseTermId: official.id,
        );
        expect(
          entries
              .where((entry) => entry.days!.contains(day))
              .map((entry) => entry.title),
          unorderedEquals(['合成课程', storedExam.title]),
        );
      }

      final repeated = await preview(
        table: args.table,
        term: args.term,
        exams: args.exams,
      );
      expect(repeated.exams, isEmpty);
      await apply(repeated);
      state = await academic.read();
      expect(state.of<CourseDetails>().single.revision, storedCourse.revision);
      expect((await local.listActive()).single.revision, storedExam.revision);
    },
  );

  test(
    'visible-page import preserves existing weeks of a matching slot',
    () async {
      await apply(await preview(term: semester(), table: schedule([row()])));
      final original = (await academic.read()).of<CoursePattern>().single.data;
      final proposal = await service.preview(
        semester: semester(),
        timetable: schedule([
          row(weeks: [4], room: '新教室'),
        ]),
        now: now,
        partialSchedule: true,
      );
      expect(proposal.warnings, contains('当前页的安排与已有记录不同，保留原有排课。'));
      await apply(proposal);
      final stored = (await academic.read()).of<CoursePattern>().single.data;
      expect(stored.toJson(), original.toJson());
    },
  );

  test(
    'a room number fragment cannot replace a complete imported room',
    () async {
      const full = '合成教学楼 教西D-202';
      await apply(
        await preview(
          term: semester(),
          table: schedule([row(room: full)]),
        ),
      );
      await apply(
        await preview(
          term: semester(),
          table: schedule([row(room: '-202')]),
        ),
      );
      final state = await academic.read();
      expect(state.of<CourseDetails>().single.data.location, full);
      expect(state.of<CoursePattern>().single.data.location, full);
    },
  );

  test(
    'partial and restricted data preserve rows, manual items and schedule corrections',
    () async {
      await apply(
        await preview(
          table: schedule([row(code: false)]),
          term: semester(),
          exams: exam(),
        ),
      );
      final state = await academic.read();
      final course = state.of<CourseDetails>().single;
      final pattern = state.of<CoursePattern>().single;
      await academic.save(
        CourseAdjustment(
          type: AdjustmentKind.cancel,
          scope: AdjustmentScope(ScopeKind.single, date: day),
          baseRevision: pattern.revision,
          baseCourseId: course.id,
        ),
        termId: course.termId,
        parentId: pattern.id,
      );
      await academic.save(
        CourseOverlay(
          const CourseDetails(name: '个人修正'),
          baseRevision: course.revision,
          fields: {'name'},
        ),
        termId: course.termId,
        parentId: course.id,
      );
      await local.add(
        LocalItem(
          id: 'manual-exam',
          kind: ItemKind.exam,
          title: '手工考试',
          source: ItemSource.manual,
          civilDate: '2026-11-27',
          precision: TimePrecision.date,
          completeness: DataCompleteness.partial,
          updatedAtUtcMs: 1,
        ),
      );
      final partial = await preview(
        term: semester(),
        table: schedule([
          row(code: false, teacher: '新教师', weeks: [4, 5], campus: '友谊校区'),
          row(name: '网课', weekday: 2, weeks: null),
          'invalid',
        ]),
        exams: const RawPayload(body: '', httpStatus: 412),
      );
      expect(partial.warnings, isNotEmpty);
      await apply(partial);
      final current = await academic.read();
      expect(current.of<CoursePattern>().single.id, pattern.id);
      expect(current.of<CoursePattern>().single.revision, pattern.revision);
      expect(current.of<CourseOverlay>().single.data.details.name, '个人修正');
      expect(current.of<CourseDetails>().length, 2);
      expect(
        current
            .of<CourseDetails>()
            .singleWhere((record) => record.data.name == '网课')
            .data
            .online,
        isTrue,
      );
      final empty = await preview(
        term: semester(),
        table: schedule([]),
        exams: const RawPayload(body: '<table id=exams></table>'),
      );
      expect(empty.canImport, isFalse);
      await apply(empty);
      expect((await local.listActive()).length, 2);
      expect((await academic.read()).of<CoursePattern>().single.id, pattern.id);
    },
  );

  test(
    'stale confirmation rolls back and a moved exam reuses its original record',
    () async {
      await apply(await preview(exams: exam()));
      final before = (await local.listActive()).single;
      final stale = await preview(
        term: semester(),
        table: schedule([row()]),
        exams: exam(time: '15:00~18:00'),
      );
      final earlier = await preview(
        exams: exam(date: '2026-11-28', time: '15:00~17:00'),
      );
      await apply(earlier);
      await expectLater(apply(stale), throwsFormatException);
      final updated = (await local.listActive()).single;
      expect(updated.id, before.id);
      expect(updated.revision, before.revision + 1);
      expect(
        updated.endsAtUtcMs,
        DateTime.utc(2026, 11, 28, 9).millisecondsSinceEpoch,
      );
      expect((await academic.read()).of<CourseDetails>(), isEmpty);
    },
  );

  test('historical import leaves current active term in place', () async {
    await apply(await preview(term: semester(), table: schedule([row()])));
    final current = AcademicContext(await academic.read(), now).active!.id;
    await apply(
      await preview(
        term: semester(
          id: 201,
          code: '2025-2026-1',
          first: '2025-11-03',
          last: '2026-01-18',
        ),
        table: schedule([row(name: '历史合成课程')]),
      ),
    );
    final snapshot = await academic.read();
    expect(snapshot.of<AcademicTerm>(), hasLength(2));
    expect(AcademicContext(snapshot, now).active?.id, current);
  });

  test(
    'same-key parse conflicts and login HTML never modify the database',
    () async {
      final blocked = await preview(
        term: semester(),
        table: schedule([row(), row(room: 'B2')]),
        exams: const RawPayload(
          body:
              '<html><form method="post" action="/cas/login"><input type="password"></form></html>',
          httpStatus: 401,
        ),
      );
      expect(blocked.canImport, isFalse);
      expect(blocked.warnings, hasLength(2));
      await apply(blocked);
      expect((await academic.read()).of<CourseDetails>(), isEmpty);
      expect(await local.listActive(), isEmpty);
    },
  );

  test(
    'failure of exam insert rolls back an already planned course import',
    () async {
      final plan = await preview(
        table: schedule([row()]),
        term: semester(),
        exams: exam(),
      );
      await db.customStatement("""
      CREATE TRIGGER deny_fixture_exam BEFORE INSERT ON local_items
      BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END
    """);
      await expectLater(apply(plan), throwsA(anything));
      expect((await academic.read()).of<AcademicTerm>(), isEmpty);
      expect((await academic.read()).of<CourseDetails>(), isEmpty);
      expect(await local.listActive(), isEmpty);
    },
  );

  test(
    'repository deletes only verified IDs in the authorized scope',
    () async {
      await apply(await preview(table: schedule([row()]), term: semester()));
      var state = await academic.read();
      final term = state.of<AcademicTerm>().single;
      final primary = state.of<CourseDetails>().single;
      final pattern = state.of<CoursePattern>().single;
      await academic.refreshOfficial(term.id, [
        (
          sourceId: 'jwxt:212:c:orphan',
          details: const CourseDetails(name: '待清理'),
          patterns: <OfficialPattern>[],
        ),
        (
          sourceId: 'other:c:keep',
          details: const CourseDetails(name: '其他来源'),
          patterns: <OfficialPattern>[],
        ),
      ], complete: false);
      await academic.save(
        CourseOverlay(
          const CourseDetails(name: '个人修正'),
          baseRevision: primary.revision,
          fields: {'name'},
        ),
        termId: term.id,
        parentId: primary.id,
      );
      state = await academic.read();
      final loose = state.of<CourseDetails>().singleWhere(
        (record) => record.data.name == '待清理',
      );
      final other = state.of<CourseDetails>().singleWhere(
        (record) => record.data.name == '其他来源',
      );
      await academic.refreshOfficial(
        term.id,
        [],
        complete: true,
        sourcePrefix: 'jwxt:212:',
        verifiedDeletionIds: {loose.id, other.id, primary.id, pattern.id},
      );
      state = await academic.read();
      expect(state.read<CourseDetails>(loose.id), isNull);
      expect(state.read<CourseDetails>(primary.id), isNotNull);
      expect(state.read<CoursePattern>(pattern.id), isNotNull);
      expect(state.read<CourseDetails>(other.id), isNotNull);
    },
  );
}
