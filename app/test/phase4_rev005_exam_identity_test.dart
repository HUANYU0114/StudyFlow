import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/official_import.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart' show RawPayload;
import 'package:studyflow/domain/today_projection.dart';

LocalItem fixture(
  String id, {
  String? notes,
  String title = '合成考试（期末）',
  int? reminder,
  String? courseId,
  String? sourceKey = 'jwxt:exam:fixture1',
}) => LocalItem(
  id: id,
  kind: ItemKind.exam,
  title: title,
  source: sourceKey == null ? ItemSource.manual : ItemSource.official,
  sourceRecordId: sourceKey,
  precision: TimePrecision.minute,
  completeness: DataCompleteness.complete,
  civilDate: '2031-11-29',
  startsAtUtcMs: DateTime.utc(2031, 11, 29, 10, 30).millisecondsSinceEpoch,
  endsAtUtcMs: DateTime.utc(2031, 11, 29, 12, 30).millisecondsSinceEpoch,
  location: '示例教室',
  notes: notes,
  reminderMinutes: reminder,
  courseId: courseId,
  updatedAtUtcMs: 10,
);

void main() {
  test(
    'two-row production exam shape resolves across calendar and countdown',
    () async {
      final scratch = await Directory.systemTemp.createTemp('sf-rev005-');
      addTearDown(() => scratch.delete(recursive: true));
      final file = File('${scratch.path}/studyflow.sqlite');
      final old = Version7(NativeDatabase(file));
      final legacy = DriftLocalItemRepository(old);
      await legacy.add(fixture('fixture-device-a', courseId: 'course-fixture'));
      await legacy.add(
        fixture('fixture-device-b', notes: '个人备注', reminder: 45),
      );
      await old.close();
      final db = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final repository = DriftLocalItemRepository(db);
      final items = await repository.listActive();
      final academic = AcademicSnapshot([]);
      final day = academicDay('2031-11-29');
      expect(
        CalendarQuery(academic, items).query(DayRange(day, day)),
        hasLength(1),
      );
      expect(
        TodayProjection(
          academic: academic,
          items: items,
          now: DateTime(2031, 11, 29, 10),
        ).exams,
        hasLength(1),
      );
      expect(items.single.notes, '个人备注');
      expect(items.single.reminderMinutes, 45);
      expect(items.single.courseId, 'course-fixture');
      final backup = scratch.listSync().whereType<File>().singleWhere(
        (entry) => entry.path.contains('before-exam-repair'),
      );
      final backupDb = Version7(NativeDatabase(backup));
      addTearDown(backupDb.close);
      expect(
        await DriftLocalItemRepository(backupDb).listActive(),
        hasLength(2),
      );
      await repository.add(
        fixture(
          'other-course',
          title: '另一个考试',
          sourceKey: 'jwxt:exam:fixture2',
        ),
      );
      await repository.add(fixture('manual', title: '个人安排', sourceKey: null));
      expect(
        CalendarQuery(
          academic,
          await repository.listActive(),
        ).query(DayRange(day, day)),
        hasLength(3),
      );
    },
  );

  test(
    'two imports use the same identity and a late v7 row stays merged',
    () async {
      final first = StudyFlowDatabase(NativeDatabase.memory());
      final second = StudyFlowDatabase(NativeDatabase.memory());
      final old = Version7(NativeDatabase.memory());
      for (final database in [first, second, old]) {
        addTearDown(database.close);
      }
      final firstSync = LocalSync(first);
      final secondSync = LocalSync(second);
      final oldSync = LocalSync(old);
      final primary = await firstSync.deviceId();
      for (final sync in [firstSync, secondSync, oldSync]) {
        await sync.configurePrimary(primary);
      }
      final now = DateTime(2031, 11, 29, 9);
      Future<void> import(StudyFlowDatabase db, {bool blank = false}) async {
        final service = OfficialImportService(db);
        final plan = await service.preview(
          now: now,
          exams: RawPayload(
            body:
                '<table id=exams><tr class=unfinished>'
                '<td><div class=time>2031-11-29 18:30~20:30</div>'
                '${blank ? '' : '<span>示例教室</span>'}'
                '<td><span>合成考试</span><span class=tag-span>期末</span></table>',
          ),
        );
        await service.apply(plan, now: now, activateCurrentTerm: false);
      }

      await import(first);
      await import(second);
      final active = await DriftLocalItemRepository(first).listActive();
      final official = active.single;
      expect(
        (await DriftLocalItemRepository(second).listActive()).single.id,
        official.id,
      );
      for (var n = 0; n < 3; n++) {
        await import(first, blank: true);
      }
      expect(
        (await DriftLocalItemRepository(first).listActive()).single.location,
        '示例教室',
      );
      final oldItems = DriftLocalItemRepository(old);
      await oldItems.add(
        fixture(
          'fixture-old-device',
          sourceKey: official.sourceRecordId,
          notes: '旧设备备注',
        ),
      );
      final prior = await oldSync.exportAfter({});
      await firstSync.apply(prior);
      expect((await firstSync.apply(prior)).duplicates, prior.length);
      final afterFirstMerge = await firstSync.checkpoint();
      expect(
        await oldItems.update(
          fixture(
            'fixture-old-device',
            sourceKey: official.sourceRecordId,
            notes: '晚到的个人备注',
          ),
        ),
        isTrue,
      );
      final late = await oldSync.exportAfter(afterFirstMerge);
      expect(late, isNotEmpty);
      await firstSync.apply(late);
      await firstSync.apply(await secondSync.exportAfter({}));
      await secondSync.apply(
        await firstSync.exportAfter(await secondSync.checkpoint()),
      );
      for (final db in [first, second]) {
        final merged = (await DriftLocalItemRepository(db).listActive()).single;
        expect(merged.id, official.id);
        expect(merged.notes, '旧设备备注\n晚到的个人备注');
      }
    },
  );
}

class Version7 extends StudyFlowDatabase {
  Version7(super.executor);

  @override
  int get schemaVersion => 7;
}
