import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/grade_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/data/sync/sync_model.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/appearance.dart';
import 'package:studyflow/domain/demo_identity.dart';
import 'package:studyflow/domain/learning/prediction_plan.dart';
import 'package:studyflow/domain/local_item.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late _Device phone;
  late _Device desktop;
  late _MemoryTransport transport;
  late String primary;

  setUp(() async {
    phone = _Device();
    desktop = _Device();
    addTearDown(phone.db.close);
    addTearDown(desktop.db.close);
    primary = await phone.sync.deviceId();
    await phone.sync.configurePrimary(primary);
    await desktop.sync.configurePrimary(primary);
    transport = _MemoryTransport();
  });

  Future<void> exchange() async {
    await transport.publish(await phone.sync.exportAfter({}));
    await transport.publish(await desktop.sync.exportAfter({}));
    for (final device in [desktop, phone]) {
      final receipt = await device.sync.apply(
        await transport.readAfter(await device.sync.checkpoint()),
      );
      expect(receipt.deferred, isEmpty);
    }
  }

  test(
    'independent weak official imports share one timetable occurrence',
    () async {
      final date = academicDay('2026-12-03');
      for (final (device, name, room, suffix) in [
        (phone, '本大学物理Ⅱ（下）', '教学西楼D座 教西D-106', 'one'),
        (desktop, '大学物理Ⅱ（下）', '教西D-106', 'two'),
      ]) {
        final repo = AcademicRepository(device.db);
        final term = await repo.saveOfficialTerm(
          startYear: 2026,
          sourceId: 'jwxt:term:212',
          term: AcademicTerm(
            season: TermSeason.autumn,
            dates: DayRange(date, date),
            firstWeek: date,
            weekCount: 1,
          ),
        );
        await repo.refreshOfficial(term.id, [
          (
            sourceId: 'jwxt:212:n:$suffix',
            details: CourseDetails(name: name),
            patterns: [
              (
                sourceId: 'jwxt:212:n:$suffix:p:4:1-2',
                pattern: CoursePattern(
                  singleDate: date,
                  time: const LessonTime.periods(1, 2),
                  location: room,
                ),
              ),
            ],
          ),
        ], complete: false);
      }
      await exchange();
      await exchange();
      for (final device in [phone, desktop]) {
        final snapshot = await AcademicRepository(device.db).read();
        expect(snapshot.of<CourseDetails>(), hasLength(2));
        expect(snapshot.of<CoursePattern>(), hasLength(2));
        final lessons = CourseProjection(snapshot).query(DayRange(date, date));
        expect(lessons.single.name, '大学物理Ⅱ（下）');
        expect(
          snapshot.of<CourseDetails>().map((record) => record.data.name),
          unorderedEquals(['本大学物理Ⅱ（下）', '大学物理Ⅱ（下）']),
        );
      }
    },
  );

  test(
    'replaying 4004 DOM-style identities preserves 4005 catalogue and calendar',
    () async {
      final date = academicDay('2026-12-03');
      for (final (device, code, title) in [
        (phone, 'SYN100', '合成课程'),
        (desktop, 'SYN100.01', '本合成课程'),
      ]) {
        final repo = AcademicRepository(device.db);
        final term = await repo.saveOfficialTerm(
          startYear: 2026,
          sourceId: 'jwxt:term:212',
          term: AcademicTerm(
            season: TermSeason.autumn,
            dates: DayRange(date, date),
            firstWeek: date,
            weekCount: 1,
          ),
        );
        final source = 'jwxt:212:c:$code';
        await repo.refreshOfficial(term.id, [
          (
            sourceId: source,
            details: CourseDetails(
              name: title,
              code: code,
              credits: 1.5,
              officialInfo: device == phone
                  ? const {'catalogName': '合成课程', 'category': '合成类别'}
                  : const {},
            ),
            patterns: [
              (
                sourceId: '$source:p:4:1-2',
                pattern: CoursePattern(
                  singleDate: date,
                  time: const LessonTime.periods(1, 2),
                  location: '教西D-106',
                  rawCourseCode: device == phone ? 'SYN100' : null,
                ),
              ),
            ],
          ),
        ], complete: false);
      }
      final old = await desktop.sync.exportAfter({});
      await exchange();
      await phone.sync.apply(old);
      await exchange();
      for (final device in [phone, desktop]) {
        final snapshot = await AcademicRepository(device.db).read();
        final term = snapshot.of<AcademicTerm>().single;
        final projection = CourseProjection(snapshot);
        expect(projection.catalog(term.id), hasLength(1));
        expect(projection.query(DayRange(date, date)), hasLength(1));
        expect(snapshot.of<CourseDetails>(), hasLength(2));
        if (device == phone) {
          expect(
            projection.catalog(term.id).single.data.officialInfo['category'],
            '合成类别',
          );
        }
      }
    },
  );

  test(
    'four old duplicate patterns respect personal cancellation before conflict checks',
    () async {
      final repo = AcademicRepository(phone.db);
      final date = academicDay('2026-11-27');
      final term = await repo.saveOfficialTerm(
        startYear: 2026,
        sourceId: 'jwxt:term:212',
        term: AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(date, date),
          firstWeek: date,
          weekCount: 1,
        ),
      );
      await repo.refreshOfficial(term.id, [
        (
          sourceId: 'jwxt:212:c:PRACTICE',
          details: const CourseDetails(name: '演示工程实践（1）', code: 'PRACTICE'),
          patterns: [
            for (var i = 0; i < 4; i++)
              (
                sourceId: 'jwxt:212:c:PRACTICE:p:test#$i',
                pattern: CoursePattern(
                  singleDate: date,
                  time: const LessonTime.periods(1, 2),
                  location: '教西D-106',
                ),
              ),
          ],
        ),
      ], complete: false);
      final before = await repo.read();
      final course = before.of<CourseDetails>().single;
      final patterns = before.of<CoursePattern>().toList();
      expect(
        CourseProjection(before).query(DayRange(date, date)),
        hasLength(1),
      );
      final adjusted = patterns.last;
      await repo.save(
        CourseAdjustment(
          type: AdjustmentKind.cancel,
          scope: AdjustmentScope(ScopeKind.single, date: date),
          baseRevision: adjusted.revision,
          baseCourseId: course.id,
        ),
        termId: term.id,
        parentId: adjusted.id,
      );
      await exchange();
      for (final device in [phone, desktop]) {
        final snapshot = await AcademicRepository(device.db).read();
        expect(snapshot.of<CoursePattern>(), hasLength(4));
        expect(snapshot.of<CourseAdjustment>(), hasLength(1));
        expect(CourseProjection(snapshot).query(DayRange(date, date)), isEmpty);
      }
    },
  );

  test(
    'independent additions and concurrent edits to different records',
    () async {
      await phone.add('p', title: 'Same');
      await desktop.add('d', title: 'Same');
      await exchange();
      await phone.edit('d', title: 'Phone edit');
      await desktop.edit('p', note: 'Desktop edit');
      await exchange();
      for (final device in [desktop, phone]) {
        expect((await device.item('d')).title, 'Phone edit');
        expect((await device.item('p')).notes, 'Desktop edit');
      }
    },
  );

  test(
    'same-field phone wins, compatible fields merge, causal edit wins',
    () async {
      await phone.add('shared');
      await exchange();
      await phone.edit('shared', title: 'Phone', timestamp: _now());
      await desktop.edit(
        'shared',
        title: 'Desktop',
        note: 'Keep',
        timestamp: _now() + 9000,
      );
      await exchange();
      for (final device in [desktop, phone]) {
        final row = await device.item('shared');
        expect(row.title, 'Phone');
        expect(row.notes, 'Keep');
        final conflict = (await device.sync.conflicts()).single;
        expect(conflict.winner.device, primary);
        expect(conflict.alternatives.single.value, 'Desktop');
      }
      await desktop.edit('shared', title: 'Later causal update');
      await exchange();
      expect((await phone.item('shared')).title, 'Later causal update');
      expect(await phone.sync.conflicts(), isEmpty);
      expect(
        (await phone.sync.exportAfter(
          {},
        )).expand((b) => b.changes).any((c) => c.fields['title'] == 'Desktop'),
        isTrue,
      );
    },
  );

  test(
    'delayed and duplicate deliveries retain checkpoint until gap closes',
    () async {
      await phone.add('shared');
      final first = (await phone.sync.exportAfter({})).single;
      await phone.edit('shared', title: 'Second');
      final last = (await phone.sync.exportAfter({primary: 1})).single;
      final early = await desktop.sync.apply([last]);
      expect(early.deferred, [last]);
      expect(early.checkpoint, isEmpty);
      expect(await desktop.items.listActive(), isEmpty);
      final receipt = await desktop.sync.apply([last, first, last]);
      expect(receipt.applied, 2);
      expect(receipt.duplicates, 1);
      expect(receipt.checkpoint, {primary: 2});
      expect((await desktop.item('shared')).title, 'Second');
    },
  );

  test(
    'tombstone wins concurrent edit and reaches a long-offline replica',
    () async {
      await desktop.add('shared');
      await exchange();
      await phone.edit('shared', title: 'Concurrent phone edit');
      expect(await desktop.items.markDeleted('shared', _now()), isTrue);
      await exchange();
      final late = _Device();
      addTearDown(late.db.close);
      await late.sync.configurePrimary(primary);
      for (final device in [phone, desktop, late]) {
        final fullLog = await phone.sync.exportAfter({});
        await device.sync.apply(fullLog.reversed);
        expect(await device.items.listActive(), isEmpty);
        expect(
          (await device.db.select(device.db.localItems).getSingle())
              .deletedAtUtcMs,
          isNotNull,
        );
        expect((await device.sync.conflicts()).single.field, 'deleted');
      }
      await desktop.add('new');
      await phone.add('other');
      await exchange();
      await late.sync.apply(
        await transport.readAfter(await late.sync.checkpoint()),
      );
      expect((await late.items.listActive()).map((v) => v.id), [
        'new',
        'other',
      ]);
    },
  );

  test(
    'rollback covers business writes, local capture and inbound progress',
    () async {
      await desktop.add('untracked');
      await phone.add('first');
      await phone.add('fault');
      final batches = await phone.sync.exportAfter({});
      await desktop.db.customStatement("""
      CREATE TRIGGER test_failure BEFORE INSERT ON local_items
      WHEN NEW.id = 'fault' BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END
    """);
      await expectLater(desktop.sync.apply(batches), throwsException);
      expect((await desktop.items.listActive()).map((item) => item.id), [
        'untracked',
      ]);
      expect(
        await desktop.db.customSelect('SELECT * FROM sync_batches').get(),
        isEmpty,
      );
      await desktop.db.customStatement('DROP TRIGGER test_failure');
      expect((await desktop.sync.apply(batches)).applied, 1);
      expect((await desktop.items.listActive()).map((item) => item.id), [
        'fault',
        'first',
        'untracked',
      ]);
    },
  );

  test(
    'unknown kind, model version and fields leave prior batch unapplied',
    () async {
      await phone.add('safe');
      final good = (await phone.sync.exportAfter({})).single;
      for (final (kind, version, fields) in <(String, int, SyncFields)>[
        ('unknown', syncModelVersion, {}),
        ('todo', 99, {}),
        ('todo', syncModelVersion, {'webDavPassword': 'synthetic'}),
        (
          'gradeSheet',
          syncModelVersion,
          {
            'grade/x/1': {
              'name': {'token': 'synthetic'},
            },
          },
        ),
      ]) {
        final bad = SyncBatch(
          version: version,
          device: primary,
          sequence: 2,
          observed: {primary: 1},
          changes: [SyncChange('["row","future"]', kind, false, fields)],
        );
        await expectLater(
          desktop.sync.apply([good, bad]),
          throwsFormatException,
        );
        expect(await desktop.sync.checkpoint(), isEmpty);
        expect(await desktop.items.listActive(), isEmpty);
      }
    },
  );

  test('conflicting duplicate identifiers are rejected', () async {
    await phone.add('safe');
    final good = (await phone.sync.exportAfter({})).single;
    await desktop.sync.apply([good]);
    final altered = SyncBatch(
      device: primary,
      sequence: 1,
      observed: {},
      changes: [
        SyncChange(good.changes.single.key, 'todo', false, {
          'title': 'different',
        }),
      ],
    );
    await expectLater(desktop.sync.apply([altered]), throwsFormatException);
    expect((await desktop.item('safe')).title, 'Synthetic task');
  });

  test(
    'academic links, adjustments, exams, plans, preferences and reminders',
    () async {
      final repo = AcademicRepository(phone.db);
      const academicYear = 2030;
      final term = await repo.saveTerm(
        academicYear,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(DateTime.utc(2030, 9, 2), DateTime.utc(2031, 1, 1)),
          firstWeek: DateTime.utc(2030, 9, 2),
          weekCount: 16,
        ),
      );
      await _academic(
        phone.db,
        'course',
        AcademicKind.course,
        const CourseDetails(name: 'Synthetic course', location: 'Lab'),
        term: term.id,
      );
      await _academic(
        phone.db,
        'pattern',
        AcademicKind.pattern,
        CoursePattern(
          singleDate: DateTime.utc(2030, 9, 3),
          time: const LessonTime.periods(1, 2),
        ),
        term: term.id,
        parent: 'course',
      );
      await _academic(
        phone.db,
        'adjustment',
        AcademicKind.adjustment,
        CourseAdjustment(
          type: AdjustmentKind.change,
          baseRevision: 1,
          baseCourseId: 'course',
          scope: AdjustmentScope(
            ScopeKind.single,
            date: DateTime.utc(2030, 9, 3),
            instanceKey: 'pattern/2030-09-03',
          ),
          location: 'New Lab',
        ),
        term: term.id,
        parent: 'pattern',
      );
      await _academic(
        phone.db,
        'plan',
        AcademicKind.predictionPlan,
        PredictionPlan('Synthetic plan', const [
          PredictionCourse(
            id: 'candidate',
            name: 'Synthetic course',
            courseRecordId: 'course',
          ),
        ]),
      );
      await _academic(
        phone.db,
        'bells',
        AcademicKind.bells,
        CampusBells(
          campus: 'test',
          dates: term.data.dates,
          periods: const {1: LessonTime.clock(480, 525)},
        ),
        term: term.id,
      );
      await repo.saveCalendarDisplay(
        view: 'month',
        density: 60,
        defaultCourseCampus: 'changan',
      );
      await AcademicRepository(
        desktop.db,
      ).saveCalendarDisplay(view: 'week', density: 48);
      await phone.add('exam', kind: ItemKind.exam);
      await phone.add('personal', kind: ItemKind.schedule, note: 'Keep notes');
      await phone.add('reminder');
      await phone.add('${demoPrefix}test');
      await DriftAppearanceRepository(
        phone.db,
      ).save(const Appearance(mode: AppearanceMode.dark));
      await exchange();

      final snapshot = await AcademicRepository(desktop.db).read();
      expect(snapshot.of<AcademicYear>().single.data.startYear, academicYear);
      final importedTerm = snapshot.of<AcademicTerm>().single;
      expect(importedTerm.parentId, snapshot.of<AcademicYear>().single.id);
      expect(snapshot.of<CourseDetails>().single.termId, importedTerm.id);
      expect(
        snapshot.of<CourseAdjustment>().single.data.scope.instanceKey,
        'pattern/2030-09-03',
      );
      expect(snapshot.of<CampusBells>().single.data.periods[1]!.first, 480);
      expect(
        snapshot.of<PredictionPlan>().single.data.courses.single.courseRecordId,
        'course',
      );
      expect(snapshot.preferences.defaultCourseCampus, 'changan');
      expect(snapshot.preferences.calendarView, 'week');
      expect((await desktop.item('exam')).kind, ItemKind.exam);
      expect((await desktop.item('personal')).notes, 'Keep notes');
      expect((await desktop.item('reminder')).reminderMinutes, 5);
      expect(
        (await desktop.items.listActive()).any((row) => isDemoRecord(row.id)),
        isFalse,
      );
      expect(
        (await DriftAppearanceRepository(desktop.db).read()).mode,
        isNot(AppearanceMode.dark),
      );
      expect(
        await desktop.sync.exportAfter(await phone.sync.checkpoint()),
        isEmpty,
      );
    },
  );

  test(
    'grade sheets with different local IDs union sanctioned rows, partial keeps history',
    () async {
      final phoneGrades = AcademicRepository(phone.db);
      final desktopGrades = AcademicRepository(desktop.db);
      await phoneGrades.saveImportedGrades([
        ImportedGradeSheet('2030a', [
          _grade('grade:1', 90),
          _grade('grade:2', 84),
          _grade(null, 73),
        ]),
      ], null);
      await desktopGrades.saveImportedGrades([
        ImportedGradeSheet('2030a', [
          _grade('grade:1', 90),
          _grade('grade:3', 80),
          _grade(null, 71),
        ]),
      ], null);
      await exchange();
      for (final device in [phone, desktop]) {
        final repo = AcademicRepository(device.db);
        final archived = (await repo.read()).of<ImportedGradeSheet>().single;
        expect(
          archived.data.rows.map((row) => row['numeric']),
          unorderedEquals([90, 84, 73, 80, 71]),
        );
        final before = await device.sync.checkpoint();
        final importer = GradeImportService(repo);
        final empty = await importer.preview(
          grades: '{"semesterId2studentGrades":{"2030a":[]}}',
          partial: true,
        );
        await importer.apply(empty);
        await expectLater(
          importer.preview(
            grades: '<html>login required</html>',
            partial: true,
          ),
          throwsFormatException,
        );
        expect(await device.sync.checkpoint(), before);
      }
      expect(await phone.sync.conflicts(), isEmpty);
    },
  );

  test(
    'official course identities translate divergent local reference and revision',
    () async {
      for (final (device, id, rev) in [
        (phone, 'p-course', 7),
        (desktop, 'd-course', 2),
      ]) {
        final term = await AcademicRepository(device.db).saveOfficialTerm(
          startYear: 2030,
          sourceId: 'jwxt:term:2030a',
          term: AcademicTerm(
            season: TermSeason.autumn,
            dates: DayRange(DateTime.utc(2030, 9, 2), DateTime.utc(2031, 1, 1)),
            firstWeek: DateTime.utc(2030, 9, 2),
            weekCount: 16,
          ),
        );
        await _academic(
          device.db,
          id,
          AcademicKind.course,
          const CourseDetails(name: 'Official synthetic'),
          term: term.id,
          sourceId: 'jwxt:2030a:c:course-code',
          revision: rev,
        );
        await _academic(
          device.db,
          '$id-weak',
          AcademicKind.course,
          const CourseDetails(name: 'Identical name'),
          term: term.id,
          sourceId: 'jwxt:2030a:n:weak:t:sample:k:na',
        );
      }
      await _academic(
        phone.db,
        'overlay',
        AcademicKind.courseOverlay,
        CourseOverlay(
          const CourseDetails(name: 'Personal name'),
          hidden: false,
          fields: {'name'},
          baseRevision: 7,
        ),
        parent: 'p-course',
      );
      await exchange();
      final a = await AcademicRepository(phone.db).read();
      final b = await AcademicRepository(desktop.db).read();
      expect(a.of<CourseDetails>(), hasLength(3));
      expect(b.of<CourseDetails>(), hasLength(3));
      expect(b.of<CourseOverlay>().single.parentId, 'd-course');
      expect(b.of<CourseOverlay>().single.data.baseRevision, 2);
      expect(a.of<CourseOverlay>().single.data.baseRevision, 7);
      expect(
        await desktop.sync.exportAfter(await phone.sync.checkpoint()),
        isEmpty,
      );
    },
  );

  test(
    'completion updates merge by occurrence and a causal undo propagates',
    () async {
      await phone.items.add(
        const LocalItem(
          id: 'repeated',
          kind: ItemKind.todo,
          title: 'Synthetic recurrence',
          source: ItemSource.manual,
          precision: TimePrecision.date,
          civilDate: '2030-01-01',
          completeness: DataCompleteness.complete,
          repeat: RepeatFrequency.daily,
          updatedAtUtcMs: 1,
        ),
      );
      await exchange();
      expect(
        await phone.items.setTodoCompletion(
          'repeated',
          '2030-01-01',
          true,
          _now(),
        ),
        isTrue,
      );
      expect(
        await desktop.items.setTodoCompletion(
          'repeated',
          '2030-01-02',
          true,
          _now(),
        ),
        isTrue,
      );
      await exchange();
      expect(
        (await phone.item('repeated')).completions.keys,
        unorderedEquals(['2030-01-01', '2030-01-02']),
      );
      expect(
        await desktop.items.setTodoCompletion(
          'repeated',
          '2030-01-01',
          false,
          _now(),
        ),
        isTrue,
      );
      await exchange();
      expect((await phone.item('repeated')).completions.keys, ['2030-01-02']);
    },
  );

  test(
    'upgrades v4 without rewriting existing rows and persists device identity',
    () async {
      final folder = Directory.systemTemp.createTempSync(
        'studyflow-sync-test-',
      );
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/synthetic.sqlite');
      final previous = _Version4(NativeDatabase(file));
      await DriftLocalItemRepository(previous).add(_task('legacy'));
      await _academic(
        previous,
        'legacy-plan',
        AcademicKind.predictionPlan,
        PredictionPlan('Old', []),
      );
      await previous.close();

      final first = StudyFlowDatabase(NativeDatabase(file));
      final sync = LocalSync(first);
      try {
        final id = await sync.deviceId();
        await sync.configurePrimary(id);
        expect(
          (await first.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          9,
        );
        expect((await first.select(first.localItems).getSingle()).revision, 1);
        expect(
          (await first.select(first.academicRecords).getSingle()).payload,
          '{"name":"Old","courses":[]}',
        );
        final batches = await sync.exportAfter({});
        expect(batches.single.changes, hasLength(2));
        await first.close();

        final reopened = StudyFlowDatabase(NativeDatabase(file));
        addTearDown(reopened.close);
        expect(await LocalSync(reopened).deviceId(), id);
        expect(await LocalSync(reopened).checkpoint(), {id: 1});
      } catch (_) {
        await first.close();
        rethrow;
      }
    },
  );
}

int _now() => DateTime.now().millisecondsSinceEpoch + 10000;

LocalItem _task(
  String id, {
  String title = 'Synthetic task',
  ItemKind kind = ItemKind.todo,
  String? note,
}) => LocalItem(
  id: id,
  kind: kind,
  title: title,
  source: ItemSource.manual,
  precision: TimePrecision.unknown,
  completeness: DataCompleteness.complete,
  notes: note,
  updatedAtUtcMs: 1,
  reminderMinutes: kind == ItemKind.todo ? 5 : null,
);

SyncFields _grade(String? attemptId, int result) => {
  'key': 'synthetic:shared:course',
  'name': 'Synthetic grades',
  'attemptId': ?attemptId,
  'numeric': result,
  'adopted': true,
};

Future<void> _academic(
  StudyFlowDatabase database,
  String id,
  AcademicKind kind,
  AcademicData data, {
  String? term,
  String? parent,
  String? sourceId,
  int revision = 1,
}) => database
    .into(database.academicRecords)
    .insert(
      AcademicRow(
        id: id,
        termId: term,
        parentId: parent,
        kind: kind,
        source: sourceId == null ? ItemSource.manual : ItemSource.official,
        sourceId: sourceId,
        payload: jsonEncode(data.toJson()),
        createdAt: 1,
        updatedAt: 1,
        revision: revision,
      ),
    );

class _Device {
  final db = StudyFlowDatabase(NativeDatabase.memory());
  late final items = DriftLocalItemRepository(db);
  late final sync = LocalSync(db);

  Future<LocalItem> item(String id) async =>
      (await items.listActive()).singleWhere((item) => item.id == id);

  Future<void> add(
    String id, {
    String title = 'Synthetic task',
    ItemKind kind = ItemKind.todo,
    String? note,
  }) => items.add(_task(id, title: title, kind: kind, note: note));

  Future<void> edit(
    String id, {
    String? title,
    String? note,
    int? timestamp,
  }) async {
    final prev = await item(id);
    expect(
      await items.update(
        LocalItem(
          id: id,
          kind: prev.kind,
          title: title ?? prev.title,
          source: prev.source,
          precision: prev.precision,
          completeness: prev.completeness,
          notes: note ?? prev.notes,
          revision: prev.revision,
          reminderMinutes: prev.reminderMinutes,
          updatedAtUtcMs: timestamp ?? _now(),
        ),
      ),
      isTrue,
    );
  }
}

class _Version4 extends StudyFlowDatabase {
  _Version4(super.executor);
  @override
  int get schemaVersion => 4;
}

class _MemoryTransport implements SyncTransport {
  final _queue = <(String, int), String>{};

  @override
  Future<void> publish(Iterable<SyncBatch> batches) async {
    for (final batch in batches) {
      _queue[(batch.device, batch.sequence)] = jsonEncode(batch.toJson());
    }
  }

  @override
  Future<List<SyncBatch>> readAfter(Map<String, int> checkpoint) async => [
    for (final entry in _queue.entries.toList().reversed)
      if (entry.key.$2 > (checkpoint[entry.key.$1] ?? 0))
        SyncBatch.fromJson(
          Map<String, Object?>.from(jsonDecode(entry.value) as Map),
        ),
  ];
}
