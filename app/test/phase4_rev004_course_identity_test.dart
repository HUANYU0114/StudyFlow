import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/official_import.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart' show RawPayload;

void main() {
  // Anonymized v6 row relationships from Windows 4005: a rich official
  // course with one covered block, a sparse sequence-suffixed course whose
  // same block arrived as two patterns, and a second course with four
  // narrow instructor windows over two broad patterns.
  test('v6 legacy overlap fixtures resolve to one lesson per block', () async {
    final scratch = await Directory.systemTemp.createTemp('sf-rev004-');
    addTearDown(() => scratch.delete(recursive: true));
    final file = File('${scratch.path}/studyflow.sqlite');
    final database = _Version6(NativeDatabase(file));
    final repository = AcademicRepository(database);
    final start = academicDay('2031-09-01');
    final term = await repository.saveOfficialTerm(
      startYear: 2031,
      sourceId: 'jwxt:term:999',
      term: AcademicTerm(
        season: TermSeason.autumn,
        dates: DayRange(start, academicDay('2031-12-28')),
        firstWeek: start,
        weekCount: 17,
      ),
    );
    const code = 'S10T10000';
    const legacy = '$code.99';
    const practice = 'S20T20000';
    const full = [1, 2, 3, 4, 5, 6, 7, 8];
    OfficialPattern pattern(
      String code,
      int day,
      int first,
      int last,
      List<int> weeks, {
      String? room,
      String? teacher,
    }) => (
      sourceId: 'jwxt:999:c:$code:p:$day:$first-$last:w:${weeks.join(',')}',
      pattern: CoursePattern(
        weekday: day,
        weeks: TeachingWeeks(weeks.first, weeks.last, include: weeks.toSet()),
        time: LessonTime.periods(first, last),
        campus: '长安校区',
        location: room,
        teacher: teacher,
      ),
    );

    await repository.refreshOfficial(term.id, [
      (
        sourceId: 'jwxt:999:c:$code',
        details: const CourseDetails(
          name: '本合成课程甲',
          code: code,
          credits: 2,
          officialInfo: {'verifiedCode': code, 'catalogName': '本合成课程甲'},
        ),
        patterns: [pattern(code, 5, 3, 5, full, room: '测试教学楼 A-606')],
      ),
      (
        sourceId: 'jwxt:999:c:$legacy',
        details: const CourseDetails(name: '合成课程甲', code: legacy),
        patterns: [
          pattern(legacy, 5, 3, 4, full, room: 'A-606'),
          pattern(legacy, 5, 5, 5, full),
        ],
      ),
      (
        sourceId: 'jwxt:999:c:$practice',
        details: const CourseDetails(
          name: '合成课程乙',
          code: practice,
          officialInfo: {'verifiedCode': practice},
        ),
        patterns: [
          pattern(
            practice,
            1,
            1,
            2,
            full,
            room: '测试工场',
            teacher: List.generate(30, (i) => '合成教师$i').join('、'),
          ),
          pattern(practice, 1, 1, 2, [1], room: '测试工场', teacher: '测试教师丙'),
          pattern(practice, 1, 1, 2, [1, 3, 5], room: '测试工场', teacher: '测试教师丁'),
          pattern(practice, 1, 1, 2, [3, 7], room: '测试工场', teacher: '测试教师戊'),
          pattern(practice, 1, 1, 2, [5, 7], room: '测试工场', teacher: '测试教师己'),
        ],
      ),
    ], complete: false);

    final before = await repository.read();
    final legacyCourse = before
        .of<CourseDetails>(termId: term.id)
        .singleWhere((entry) => entry.data.code == legacy);
    await repository.save(
      CourseOverlay(
        const CourseDetails(name: '合成课程甲', credits: 3, notes: '保留个人备注'),
        fields: {'credits', 'notes'},
        baseRevision: 1,
      ),
      termId: term.id,
      parentId: legacyCourse.id,
    );
    await database.close();
    final upgraded = StudyFlowDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final snapshot = await AcademicRepository(upgraded).read();
    expect(snapshot.of<CourseDetails>(termId: term.id), hasLength(2));
    expect(snapshot.of<CoursePattern>(termId: term.id), hasLength(2));
    final projection = CourseProjection(snapshot);
    final survivor = snapshot
        .of<CourseDetails>(termId: term.id)
        .singleWhere((entry) => entry.data.code == code);
    expect(projection.details(survivor).credits, 3);
    expect(projection.details(survivor).notes, '保留个人备注');
    final backup = scratch.listSync().whereType<File>().singleWhere(
      (entry) => entry.path.contains('before-course-repair'),
    );
    final oldCopy = _Version6(NativeDatabase(backup));
    addTearDown(oldCopy.close);
    expect(
      (await AcademicRepository(
        oldCopy,
      ).read()).of<CoursePattern>(termId: term.id),
      hasLength(8),
    );
    final lessons = projection.query(
      DayRange(start, term.data.dateOf(1, 7)),
      termId: term.id,
    );
    expect(lessons.map((lesson) => lesson.location), ['测试工场', '测试教学楼 A-606']);
  });

  test(
    'independent import and late legacy replay converge on both devices',
    () async {
      final phone = StudyFlowDatabase(NativeDatabase.memory());
      final windows = _Version6(NativeDatabase.memory());
      addTearDown(phone.close);
      addTearDown(windows.close);
      final phoneSync = LocalSync(phone);
      final windowsSync = LocalSync(windows);
      final primary = await windowsSync.deviceId();
      await windowsSync.configurePrimary(primary);
      await phoneSync.configurePrimary(primary);
      final current = AcademicRepository(phone);
      final legacy = AcademicRepository(windows);
      final first = academicDay('2031-09-01');
      final records = await Future.wait([
        for (final repo in [current, legacy])
          repo.saveOfficialTerm(
            startYear: 2031,
            sourceId: 'jwxt:term:999',
            term: AcademicTerm(
              season: TermSeason.autumn,
              dates: DayRange(first, academicDay('2031-12-28')),
              firstWeek: first,
              weekCount: 17,
            ),
          ),
      ]);
      const code = 'F10T10000';
      const suffixed = '$code.98';
      OfficialCourse course(
        String code, {
        required bool sparse,
        String? notes,
      }) {
        final source = 'jwxt:999:c:$code';
        return (
          sourceId: source,
          details: CourseDetails(
            name: sparse ? '合成同步课' : '本合成同步课',
            code: code,
            credits: sparse ? null : 2,
            notes: notes,
          ),
          patterns: [
            (
              sourceId: '$source:p:5:3-4:w:1-2',
              pattern: CoursePattern(
                weekday: 5,
                weeks: TeachingWeeks(1, 2),
                time: const LessonTime.periods(3, 4),
                location: sparse ? null : '示例楼 A-101',
              ),
            ),
          ],
        );
      }

      await current.refreshOfficial(records.first.id, [
        course(code, sparse: false),
      ], complete: false);
      await legacy.refreshOfficial(records.last.id, [
        course(suffixed, sparse: true),
      ], complete: false);
      await phoneSync.apply(await windowsSync.exportAfter({}));
      await windowsSync.apply(await phoneSync.exportAfter({}));
      await legacy.refreshOfficial(records.last.id, [
        course(suffixed, sparse: true, notes: '晚到的备注'),
      ], complete: false);
      final oldUpdates = await windowsSync.exportAfter(
        await phoneSync.checkpoint(),
      );
      expect(oldUpdates, isNotEmpty);
      expect((await phoneSync.apply(oldUpdates)).deferred, isEmpty);
      expect((await phoneSync.apply(oldUpdates)).duplicates, oldUpdates.length);
      await windowsSync.apply(
        await phoneSync.exportAfter(await windowsSync.checkpoint()),
      );
      for (final repo in [current, legacy]) {
        final state = await repo.read();
        expect(state.of<CourseDetails>().single.data.credits, 2);
        expect(state.of<CourseDetails>().single.data.notes, '晚到的备注');
        expect(state.of<CoursePattern>().single.data.location, '示例楼 A-101');
      }
    },
  );

  test(
    'structured refresh wins and repeats without dropping sections',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repository = AcademicRepository(db);
      final importer = OfficialImportService(db);
      final now = DateTime(2031, 9, 1);
      final semester = RawPayload(
        body: jsonEncode({
          'id': 999,
          'code': '2031-2032-1',
          'startDate': '2031-09-01',
          'endDate': '2031-12-28',
        }),
      );
      const officialCode = 'F20T20000';
      const otherCode = 'F30T30000';
      const onlineCode = 'F40T40000';
      final catalogue = RawPayload(
        body: jsonEncode({
          'lessons': [
            for (final code in [officialCode, otherCode, onlineCode])
              {
                'semester': {'id': 999},
                'nameZh': code == onlineCode ? '离线样例网课' : '同名合成课',
                'course': {
                  'code': code,
                  'credits': 2,
                  'online': code == onlineCode,
                },
              },
          ],
        }),
      );
      Map<String, Object?> activity(
        String code, {
        bool dom = false,
        String? room,
      }) => {
        'courseName': '同名合成课',
        'courseCode': code,
        'weekday': 5,
        'startUnit': 3,
        'endUnit': 4,
        'weekIndexes': [1, 2],
        'campus': '长安校区',
        if (dom) 'scheduleSource': 'dom',
        'room': room,
      };
      Future<void> import(
        List<Map<String, Object?>> rows, {
        RawPayload? catalog,
      }) async {
        final plan = await importer.preview(
          semester: semester,
          timetable: RawPayload(body: jsonEncode({'activities': rows})),
          catalog: catalog,
          now: now,
          partialSchedule: true,
        );
        await importer.apply(plan, now: now, activateCurrentTerm: true);
      }

      List<Map<String, Object?>> structured({bool blank = false}) => [
        activity('$officialCode.91', room: blank ? '  ' : '实验楼 A-401（东门）'),
        activity('$officialCode.92', room: '实验楼 B-401'),
        activity(otherCode, room: '报告厅'),
      ];
      await import([
        {...activity('$otherCode.94', dom: true, room: '报告厅'), 'endUnit': 3},
        {...activity('$otherCode.94', dom: true, room: '报告厅'), 'startUnit': 4},
      ]);
      expect((await repository.read()).of<CoursePattern>(), hasLength(2));
      await import(structured(), catalog: catalogue);
      final initial = await repository.read();
      expect(initial.of<CoursePattern>(), hasLength(3));
      final ids = initial.of<CoursePattern>().map((row) => row.id).toSet();
      for (var attempt = 0; attempt < 3; attempt++) {
        await import(structured(blank: true), catalog: catalogue);
        await import([activity('$officialCode.91', dom: true, room: 'A-401')]);
      }
      await import([
        activity('$officialCode.91', room: '实验楼 A-402（东门）'),
        ...structured().skip(1),
      ], catalog: catalogue);
      final state = await repository.read();
      expect(state.of<CourseDetails>(), hasLength(3));
      expect(
        state.of<CourseDetails>().every((row) => row.data.credits == 2),
        isTrue,
      );
      expect(state.of<CoursePattern>().map((row) => row.id).toSet(), ids);
      expect(
        state.of<CoursePattern>().map((row) => row.data.location),
        unorderedEquals(['实验楼 A-402（东门）', '实验楼 B-401', '报告厅']),
      );
      final term = state.of<AcademicTerm>().single.data;
      final day = term.dateOf(1, 5);
      expect(CourseProjection(state).query(DayRange(day, day)), hasLength(3));
    },
  );
}

class _Version6 extends StudyFlowDatabase {
  _Version6(super.executor);

  @override
  int get schemaVersion => 6;
}
