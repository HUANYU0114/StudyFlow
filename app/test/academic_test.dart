import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/input_history_repository.dart';
import 'package:studyflow/domain/input_history.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';

DateTime day(String date) => academicDay(date);
DayRange range(String start, String end) => DayRange(day(start), day(end));
DateTime at(String date, int hour, [int minute = 0]) {
  final local = day(date);
  return DateTime(local.year, local.month, local.day, hour, minute);
}

AcademicTerm fall() => AcademicTerm(
  season: TermSeason.autumn,
  dates: range('2026-08-31', '2027-01-17'),
  firstWeek: day('2026-08-31'),
  weekCount: 20,
);

AcademicTerm spring() => AcademicTerm(
  season: TermSeason.spring,
  dates: range('2027-02-22', '2027-06-27'),
  firstWeek: day('2027-02-22'),
  weekCount: 18,
);

Future<AcademicRecord<CoursePattern>> weekly(
  AcademicRepository repository,
  AcademicRecord<CourseDetails> course,
  Set<int> weeks,
) => repository.save(
  CoursePattern(
    weekday: DateTime.monday,
    weeks: TeachingWeeks(1, 20, include: weeks),
    time: const LessonTime.clock(540, 600),
  ),
  termId: course.termId,
  parentId: course.id,
);

Future<AcademicRecord<CourseAdjustment>> adjust(
  AcademicRepository repository,
  AcademicRecord<CoursePattern> pattern,
  AdjustmentScope scope, {
  AdjustmentKind kind = AdjustmentKind.change,
  String? name,
  String? location,
  DateTime? target,
  int? weekday,
}) => repository.save(
  CourseAdjustment(
    type: kind,
    scope: scope,
    baseRevision: pattern.revision,
    baseCourseId: pattern.parentId!,
    name: name,
    location: location,
    target: target,
    weekday: weekday,
  ),
  termId: pattern.termId,
  parentId: pattern.id,
);

void main() {
  late StudyFlowDatabase database;
  late AcademicRepository repository;

  setUp(() {
    database = StudyFlowDatabase(NativeDatabase.memory());
    repository = AcademicRepository(database);
  });
  tearDown(() => database.close());

  test(
    'course aggregate rolls back details, removal and history after a later arrangement fails',
    () async {
      final term = await repository.saveTerm(2026, fall());
      final course = await repository.save(
        const CourseDetails(name: '旧课'),
        termId: term.id,
      );
      final old = await weekly(repository, course, {1, 2});
      await expectLater(
        repository.saveCourseWithArrangements(
          termId: term.id,
          current: course,
          expectedOverlay: null,
          details: const CourseDetails(name: '未提交', location: '未提交教室'),
          removed: [old],
          edits: [
            (
              pattern: CoursePattern(singleDate: day('2026-09-01')),
              previous: null,
            ),
            (
              pattern: CoursePattern(singleDate: day('2027-10-01')),
              previous: null,
            ),
          ],
        ),
        throwsA(
          isA<CourseArrangementFailure>().having((e) => e.index, 'index', 1),
        ),
      );
      final snapshot = await repository.read();
      expect(snapshot.read<CourseDetails>(course.id)!.data.name, '旧课');
      expect(snapshot.of<CoursePattern>(parentId: course.id).single.id, old.id);
      expect(
        (await InputHistoryRepository(
          database,
        ).read()).search(InputKind.location, '未提交'),
        isEmpty,
      );
    },
  );

  test(
    'academic history and selected browse term survive a file database reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyflow-terms-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/studyflow.sqlite');
      final initial = StudyFlowDatabase(NativeDatabase(file));
      late String fallId;
      late String springId;
      try {
        final saved = AcademicRepository(initial);
        final current = await saved.saveTerm(2026, fall());
        final future = await saved.saveTerm(2026, spring(), select: true);
        fallId = current.id;
        springId = future.id;
        final course = await saved.save(
          const CourseDetails(name: '历史合成课程'),
          termId: current.id,
        );
        await weekly(saved, course, {1, 3});
      } finally {
        await initial.close();
      }
      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final saved = await AcademicRepository(reopened).read();
      expect(saved.preferences.browsingTermId, springId);
      expect(
        saved.of<CourseDetails>(termId: fallId).single.data.name,
        '历史合成课程',
      );
      expect(
        CourseProjection(saved).query(fall().dates, termId: fallId),
        hasLength(2),
      );
    },
  );

  test(
    'academic year retains isolated terms and separates actual, browsing and official latest',
    () async {
      final current = await repository.saveTerm(2026, fall());
      final future = await repository.saveTerm(2026, spring(), select: true);
      final older = await repository.saveTerm(
        2025,
        AcademicTerm(
          season: TermSeason.summer,
          dates: range('2026-06-29', '2026-07-19'),
          firstWeek: day('2026-06-29'),
          weekCount: 3,
        ),
      );
      for (final term in [current, future, older]) {
        await repository.save(
          const CourseDetails(name: '合成同名课程', code: 'COURSE-FIXTURE'),
          termId: term.id,
        );
      }
      final snapshot = await repository.read();
      expect(snapshot.of<AcademicYear>(), hasLength(2));
      expect(snapshot.of<CourseDetails>(termId: current.id), hasLength(1));
      expect(snapshot.of<CourseDetails>(termId: future.id), hasLength(1));
      final context = AcademicContext(
        snapshot,
        at('2026-11-27', 13),
        officialLatestTermId: future.id,
      );
      expect(
        (
          context.actual?.id,
          context.browsing?.id,
          context.officialLatest?.id,
          context.week,
        ),
        (current.id, future.id, future.id, 13),
      );
      expect(fall().weekOf(day('2027-01-01')), 18);
      expect(fall().weekOf(day('2027-01-18')), isNull);

      await repository.save(
        CalendarMark(
          CalendarMarkKind.winterBreak,
          '合成寒假',
          range('2027-01-18', '2027-02-21'),
        ),
        termId: current.id,
      );
      await repository.setBrowsing(current.id);
      final holiday = AcademicContext(
        await repository.read(),
        at('2027-02-01', 12),
      );
      expect(
        (
          holiday.actual,
          holiday.week,
          holiday.breakMark?.name,
          holiday.browsing?.id,
        ),
        (null, null, '合成寒假', current.id),
      );
      expect(
        (await repository.read()).of<CourseDetails>(termId: older.id),
        hasLength(1),
      );
    },
  );

  test(
    'ambiguous actual term can be confirmed independently from browsing',
    () async {
      final actual = await repository.saveTerm(2026, fall());
      final overlap = await repository.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.summer,
          dates: range('2026-09-01', '2026-09-12'),
          firstWeek: day('2026-09-01'),
          weekCount: 2,
        ),
        select: true,
      );
      final date = at('2026-09-08', 8);
      expect(AcademicContext(await repository.read(), date).actual, isNull);
      await repository.confirmCurrent(actual.id, date);
      final confirmed = AcademicContext(await repository.read(), date);
      expect(
        (confirmed.actual?.id, confirmed.browsing?.id),
        (actual.id, overlap.id),
      );
      await expectLater(
        repository.confirmCurrent(overlap.id, at('2026-12-01', 8)),
        throwsFormatException,
      );
    },
  );

  test(
    'discontinuous odd/even weeks are projected from the term week origin',
    () async {
      final term = await repository.saveTerm(2026, fall());
      final course = await repository.save(
        const CourseDetails(name: '合成课程'),
        termId: term.id,
      );
      await repository.save(
        CoursePattern(
          weekday: DateTime.monday,
          weeks: TeachingWeeks(
            1,
            8,
            include: {1, 3, 4, 7},
            parity: WeekParity.odd,
          ),
        ),
        termId: term.id,
        parentId: course.id,
      );
      await repository.save(
        CoursePattern(
          weekday: DateTime.wednesday,
          weeks: TeachingWeeks(
            2,
            6,
            include: {2, 3, 6},
            parity: WeekParity.even,
          ),
        ),
        termId: term.id,
        parentId: course.id,
      );
      final entries = CourseProjection(
        await repository.read(),
      ).query(term.data.dates);
      expect(entries.map((entry) => (civilKey(entry.date), entry.week)), [
        ('2026-08-31', 1),
        ('2026-09-09', 2),
        ('2026-09-14', 3),
        ('2026-10-07', 6),
        ('2026-10-12', 7),
      ]);
    },
  );

  test(
    'campus and seasonal bell versions use the class date and keep unknown periods',
    () async {
      final term = await repository.saveTerm(2026, fall());
      Future<void> bells(
        String campus,
        DayRange dates,
        int start,
        int end,
      ) async {
        await repository.save(
          CampusBells(
            campus: campus,
            dates: dates,
            periods: {7: LessonTime.clock(start, end)},
          ),
          termId: term.id,
        );
      }

      await bells('友谊校区', range('2026-08-31', '2027-01-17'), 870, 920);
      await bells('友谊校区', range('2026-10-01', '2027-01-17'), 840, 890);
      await bells('长安校区', range('2026-08-31', '2027-01-17'), 840, 885);
      final course = await repository.save(
        const CourseDetails(name: '合成课程', campus: '友谊校区'),
        termId: term.id,
      );
      for (final (date, campus, period) in [
        ('2026-09-30', null, 7),
        ('2026-10-01', null, 7),
        ('2026-10-02', '长安校区', 7),
        ('2026-10-03', '友谊校区', 13),
      ]) {
        await repository.save(
          CoursePattern(
            singleDate: day(date),
            campus: campus,
            time: LessonTime.periods(period, period),
          ),
          termId: term.id,
          parentId: course.id,
        );
      }
      final projection = CourseProjection(await repository.read());
      final entries = projection.query(term.data.dates);
      expect(entries.map((entry) => (entry.start, entry.end)), [
        (at('2026-09-30', 14, 30), at('2026-09-30', 15, 20)),
        (at('2026-10-01', 14), at('2026-10-01', 14, 50)),
        (at('2026-10-02', 14), at('2026-10-02', 14, 45)),
        (null, null),
      ]);
      expect(
        (await repository.read()).of<CampusBells>(termId: term.id),
        hasLength(3),
      );
    },
  );

  test('only explicit school rules move, suppress or copy classes', () async {
    final term = await repository.saveTerm(2026, fall());
    final course = await repository.save(
      const CourseDetails(name: '合成课'),
      termId: term.id,
    );
    await weekly(repository, course, {1, 2, 3, 4, 5});
    for (final type in [
      CalendarMarkKind.examWeek,
      CalendarMarkKind.festival,
      CalendarMarkKind.winterBreak,
    ]) {
      await repository.save(
        CalendarMark(type, '合成标记', range('2026-08-31', '2026-08-31')),
        termId: term.id,
      );
    }
    await repository.save(
      SchoolRule(SchoolRuleKind.cancel, day('2026-09-07')),
      termId: term.id,
    );
    await repository.save(
      SchoolRule(
        SchoolRuleKind.move,
        day('2026-09-14'),
        target: day('2026-09-20'),
      ),
      termId: term.id,
    );
    await repository.save(
      SchoolRule(
        SchoolRuleKind.makeup,
        day('2026-09-21'),
        target: day('2026-09-26'),
      ),
      termId: term.id,
    );
    final entries = CourseProjection(
      await repository.read(),
    ).query(range('2026-08-31', '2026-10-01'));
    expect(entries.map((entry) => (civilKey(entry.date), entry.week)), [
      ('2026-08-31', 1),
      ('2026-09-20', 3),
      ('2026-09-21', 4),
      ('2026-09-26', 4),
      ('2026-09-28', 5),
    ]);
    expect(
      entries.map((entry) => entry.key).toSet(),
      hasLength(entries.length),
    );
  });

  test(
    'one-time, selected weeks, onward and whole-arrangement edits stay scoped',
    () async {
      final term = await repository.saveTerm(2026, fall());
      final course = await repository.save(
        const CourseDetails(name: '合成工训', location: '合成地点'),
        termId: term.id,
      );
      final pattern = await weekly(repository, course, {1, 2, 3, 4, 5});
      final different = await repository.save(
        CoursePattern(singleDate: day('2026-09-15')),
        termId: term.id,
        parentId: course.id,
      );
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.all),
        location: '常用教室',
      );
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.weeks, weeks: {1, 3}),
        name: '合成项目甲',
        location: '项目教室',
      );
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.onward, date: day('2026-09-21')),
        name: '合成项目乙',
      );
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.single, date: day('2026-09-07')),
        kind: AdjustmentKind.cancel,
      );
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.weeks, weeks: {1, 3}),
        kind: AdjustmentKind.makeup,
        weekday: DateTime.friday,
        name: '阶段补课',
      );
      final moved = await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.single, date: day('2026-09-28')),
        target: day('2026-09-29'),
      );
      var active = CourseProjection(
        await repository.read(),
      ).query(term.data.dates);
      expect(
        active.map(
          (entry) => (civilKey(entry.date), entry.name, entry.location),
        ),
        [
          ('2026-08-31', '合成项目甲', '项目教室'),
          ('2026-09-04', '阶段补课', '项目教室'),
          ('2026-09-14', '合成项目甲', '项目教室'),
          ('2026-09-15', '合成工训', '合成地点'),
          ('2026-09-18', '阶段补课', '项目教室'),
          ('2026-09-21', '合成项目乙', '常用教室'),
          ('2026-09-29', '合成项目乙', '常用教室'),
        ],
      );
      expect(
        active.where((entry) => entry.patternId == different.id),
        hasLength(1),
      );
      await repository.remove(moved);
      await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.single, date: day('2026-09-07')),
        kind: AdjustmentKind.restore,
      );
      active = CourseProjection(await repository.read()).query(term.data.dates);
      expect(
        active.where((entry) => entry.date == day('2026-09-07')).single.name,
        '合成工训',
      );
      expect(
        active.where((entry) => entry.date == day('2026-09-28')).single.name,
        '合成项目乙',
      );
    },
  );

  test(
    'official snapshot refresh is atomic and retains isolated local overlays',
    () async {
      final term = await repository.saveTerm(2026, fall());
      OfficialCourse official(
        String teacher, {
        String location = '官方教室',
        Set<int> weeks = const {1, 2},
      }) => (
        sourceId: 'course-original',
        details: CourseDetails(
          name: '官方合成课程',
          teacher: teacher,
          code: 'FIXTURE-01',
        ),
        patterns: [
          (
            sourceId: 'pattern-original',
            pattern: CoursePattern(
              weekday: 1,
              weeks: TeachingWeeks(1, 20, include: weeks),
              location: location,
            ),
          ),
        ],
      );
      await repository.refreshOfficial(term.id, [
        official('原教师'),
      ], complete: true);
      var snapshot = await repository.read();
      final course = snapshot.of<CourseDetails>().single;
      final pattern = snapshot.of<CoursePattern>().single;
      await repository.save(
        CourseOverlay(
          const CourseDetails(name: '个人显示名称'),
          fields: {'name'},
          baseRevision: course.revision,
        ),
        termId: term.id,
        parentId: course.id,
      );
      final change = await adjust(
        repository,
        pattern,
        AdjustmentScope(ScopeKind.single, date: day('2026-08-31')),
        location: '个人新教室',
      );
      final personal = await repository.save(
        CoursePattern(singleDate: day('2026-09-02')),
        termId: term.id,
        parentId: course.id,
      );
      await repository.refreshOfficial(term.id, [
        official('原教师'),
      ], complete: true);
      expect(
        (await repository.read()).read<CoursePattern>(pattern.id)?.revision,
        1,
      );
      await expectLater(
        repository.refreshOfficial(term.id, [
          official('错误写入'),
          official('来源重复'),
        ], complete: true),
        throwsFormatException,
      );
      expect(
        (await repository.read()).read<CourseDetails>(course.id)?.data.teacher,
        '原教师',
      );
      await repository.refreshOfficial(term.id, [
        official('现教师', location: '官方更新教室'),
      ], complete: true);
      snapshot = await repository.read();
      final projection = CourseProjection(snapshot);
      final updated = snapshot.read<CourseDetails>(course.id)!;
      expect(
        (projection.details(updated).name, projection.details(updated).teacher),
        ('个人显示名称', '现教师'),
      );
      expect(projection.query(term.data.dates).first.location, '个人新教室');
      expect(
        projection.conflicts().map((entry) => entry.reason),
        everyElement(CorrectionIssue.sourceChanged),
      );

      await repository.refreshOfficial(term.id, [], complete: false);
      expect(
        (await repository.read()).read<CoursePattern>(pattern.id),
        isNotNull,
      );
      await repository.refreshOfficial(term.id, [
        official('现教师', weeks: {2}),
      ], complete: true);
      expect(
        CourseProjection(await repository.read())
            .conflicts()
            .singleWhere((entry) => entry.correction.id == change.id)
            .reason,
        CorrectionIssue.noMatchingInstance,
      );
      await repository.refreshOfficial(term.id, [], complete: true);
      snapshot = await repository.read();
      expect(snapshot.of<CourseAdjustment>(), hasLength(1));
      expect(snapshot.read<CoursePattern>(personal.id), isNotNull);
      expect(snapshot.read<CourseDetails>(course.id), isNotNull);
      expect(snapshot.read<CoursePattern>(pattern.id)?.deletedAt, isNull);
      expect(
        CourseProjection(snapshot).conflicts().map((entry) => entry.reason),
        isNot(contains(CorrectionIssue.sourceMissing)),
      );
    },
  );

  test(
    'unified projection keeps business types and separates precise occupancy from uncertain time',
    () async {
      final term = await repository.saveTerm(2026, fall());
      final course = await repository.save(
        const CourseDetails(name: '合成课程'),
        termId: term.id,
      );
      await weekly(repository, course, {1});
      LocalItem local(
        String title,
        ItemKind kind, {
        int? start,
        int? end,
        bool allDay = false,
      }) => LocalItem(
        id: title,
        kind: kind,
        title: title,
        source: ItemSource.manual,
        precision: start == null && end == null
            ? TimePrecision.date
            : TimePrecision.minute,
        civilDate: '2026-08-31',
        startsAtUtcMs: start == null
            ? null
            : at('2026-08-31', start).millisecondsSinceEpoch,
        endsAtUtcMs: end == null
            ? null
            : at('2026-08-31', end).millisecondsSinceEpoch,
        completeness: DataCompleteness.partial,
        updatedAtUtcMs: 10,
        allDay: allDay,
      );
      final entries = [
        local('合成考试', ItemKind.exam, start: 9, end: 11),
        local('时间不全', ItemKind.schedule, start: 14),
        local('截止点', ItemKind.todo, start: 10),
      ];
      final query = CalendarQuery(await repository.read(), entries);
      final view = range('2026-08-31', '2026-08-31');
      final window = TimeInterval(at('2026-08-31', 8), at('2026-08-31', 18));
      expect(query.query(view).map((entry) => entry.kind).toSet(), {
        CalendarBusinessKind.course,
        CalendarBusinessKind.exam,
        CalendarBusinessKind.schedule,
      });
      final measured = query.availability(view, window);
      expect(measured.busy.map((value) => (value.start.hour, value.end.hour)), [
        (9, 11),
      ]);
      expect(measured.free.map((value) => (value.start.hour, value.end.hour)), [
        (8, 9),
        (11, 14),
      ]);
      expect(measured.conflicts, hasLength(1));
      expect(measured.uncertain.single.entry.title, '时间不全');
      final allDay = CalendarQuery(query.academic, [
        ...entries,
        local('全天', ItemKind.schedule, allDay: true),
      ]).availability(view, window);
      expect(allDay.free, isEmpty);
      expect(allDay.uncertain.any((value) => value.entry.allDay), isTrue);
    },
  );
}
