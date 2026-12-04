import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/appearance.dart';
import 'package:studyflow/domain/local_item.dart';

void main() {
  const item = LocalItem(
    id: 'phase1-fixture-001',
    kind: ItemKind.exam,
    title: '合成考试',
    source: ItemSource.manual,
    precision: TimePrecision.date,
    civilDate: '2026-11-30',
    completeness: DataCompleteness.partial,
    updatedAtUtcMs: 50,
  );

  test(
    'fresh database persists items, settings and logical deletion',
    () async {
      final root = await Directory.systemTemp.createTemp('studyflow-db-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/studyflow.sqlite');
      final database = StudyFlowDatabase(NativeDatabase(file));
      try {
        final items = DriftLocalItemRepository(database);
        final appearance = DriftAppearanceRepository(database);
        expect((await appearance.read()).mode, AppearanceMode.system);
        await items.add(item);
        expect((await items.listActive()).single.civilDate, '2026-11-30');
        await expectLater(items.add(item), throwsA(isA<Exception>()));
        expect(await items.markDeleted(item.id, 49), isFalse);
        expect(await items.markDeleted(item.id, 60), isTrue);
        expect(await items.markDeleted(item.id, 70), isFalse);
        expect(await items.listActive(), isEmpty);
        await appearance.save(
          const Appearance(
            mode: AppearanceMode.dark,
            glass: false,
            motion: false,
            accent: 0xff3c806f,
          ),
        );
      } finally {
        await database.close();
      }
      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final row = await reopened.select(reopened.localItems).getSingle();
      expect((row.revision, row.deletedAtUtcMs), (2, 60));
      final settings = await DriftAppearanceRepository(reopened).read();
      expect(
        (settings.mode, settings.glass, settings.motion, settings.accent),
        (AppearanceMode.dark, false, false, 0xff3c806f),
      );
    },
  );

  test('version 1 upgrades in place and preserves data', () async {
    final database = StudyFlowDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute('''
        CREATE TABLE local_items (
          id TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL,
          source TEXT NOT NULL, source_record_id TEXT, precision TEXT NOT NULL,
          civil_date TEXT, starts_at_utc_ms INTEGER, ends_at_utc_ms INTEGER,
          completeness TEXT NOT NULL, updated_at_utc_ms INTEGER NOT NULL
        );
        CREATE TABLE appearance_settings (
          id INTEGER NOT NULL PRIMARY KEY, mode TEXT NOT NULL,
          glass INTEGER NOT NULL CHECK (glass IN (0, 1)),
          motion INTEGER NOT NULL CHECK (motion IN (0, 1)), accent INTEGER
        );
        INSERT INTO local_items VALUES (
          'old-id', 'schedule', '既有夹具', 'official', 'external-fixture',
          'unknown', NULL, NULL, NULL, 'partial', 7
        );
        INSERT INTO appearance_settings VALUES (1, 'light', 1, 0, NULL);
        PRAGMA user_version = 1;
      ''');
        },
      ),
    );
    addTearDown(database.close);
    final rows = await DriftLocalItemRepository(database).listActive();
    final row = rows.single;
    expect(
      (row.id, row.sourceRecordId, row.revision, row.deletedAtUtcMs),
      ('old-id', 'external-fixture', 1, null),
    );
    expect(
      (await DriftAppearanceRepository(database).read()).mode,
      AppearanceMode.light,
    );
    final version = await database
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(row.createdAtUtcMs, 7);
    expect(version.read<int>('user_version'), 9);
  });

  test(
    'version 2 migration retains existing revision, tombstone and theme',
    () async {
      final database = StudyFlowDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute('''
        CREATE TABLE local_items (
          id TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL,
          source TEXT NOT NULL, source_record_id TEXT, precision TEXT NOT NULL,
          civil_date TEXT, starts_at_utc_ms INTEGER, ends_at_utc_ms INTEGER,
          completeness TEXT NOT NULL, updated_at_utc_ms INTEGER NOT NULL,
          revision INTEGER NOT NULL DEFAULT 1, deleted_at_utc_ms INTEGER
        );
        CREATE TABLE appearance_settings (
          id INTEGER NOT NULL PRIMARY KEY, mode TEXT NOT NULL,
          glass INTEGER NOT NULL, motion INTEGER NOT NULL, accent INTEGER
        );
        INSERT INTO appearance_settings VALUES (1, 'dark', 0, 1, 3965039);
        INSERT INTO local_items VALUES (
          'old-id', 'exam', '合成历史', 'official', 'source-1', 'date',
          '2026-11-27', NULL, NULL, 'partial', 300, 4, 300
        );
        PRAGMA user_version = 2;
      ''');
          },
        ),
      );
      addTearDown(database.close);
      final row = await database.select(database.localItems).getSingle();
      expect(
        (
          row.createdAtUtcMs,
          row.updatedAtUtcMs,
          row.revision,
          row.deletedAtUtcMs,
        ),
        (300, 300, 4, 300),
      );
      expect(
        (row.subtasks, row.completions, row.sourceRecordId),
        ('[]', '{}', 'source-1'),
      );
      expect(await DriftLocalItemRepository(database).listActive(), isEmpty);
      expect(
        (await DriftAppearanceRepository(database).read()).mode,
        AppearanceMode.dark,
      );
    },
  );

  test(
    'v2 to v3 schema changes roll back together on a later column failure',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'studyflow-v2-rollback-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/broken-v2.sqlite');
      final database = StudyFlowDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('''
        CREATE TABLE local_items (id TEXT, notes TEXT, updated_at_utc_ms INTEGER);
        PRAGMA user_version = 2;
      ''');
          },
        ),
      );
      try {
        await expectLater(
          database.customSelect('PRAGMA user_version').getSingle(),
          throwsA(isA<Exception>()),
        );
      } finally {
        await database.close();
      }
      final probe = DriftRollbackProbe(NativeDatabase(file), version: 2);
      addTearDown(probe.close);
      expect(
        (await probe.customSelect('PRAGMA table_info(local_items)').get()).map(
          (row) => row.read<String>('name'),
        ),
        ['id', 'notes', 'updated_at_utc_ms'],
      );
      expect(
        (await probe.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        2,
      );
    },
  );

  test(
    'writes retain metadata, reject stale edits and persist per-date completions',
    () async {
      final root = await Directory.systemTemp.createTemp('studyflow-phase2a-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/planner.sqlite');
      final database = StudyFlowDatabase(NativeDatabase(file));
      const id = 'repeat-task';
      LocalItem task(String title, {int updated = 50, int revision = 1}) =>
          LocalItem(
            id: id,
            kind: ItemKind.todo,
            title: title,
            source: ItemSource.official,
            sourceRecordId: 'course-source-fixture',
            courseId: 'course-fixture',
            precision: TimePrecision.date,
            completeness: DataCompleteness.partial,
            civilDate: '2026-11-27',
            repeat: RepeatFrequency.daily,
            updatedAtUtcMs: updated,
            revision: revision,
            reminderMinutes: 15,
            notes: '合成待办备注',
            subtasks: [(title: '复查', done: true)],
          );
      try {
        final repo = DriftLocalItemRepository(database);
        await repo.add(task('旧标题'));
        await repo.add(item);
        await repo.add(
          const LocalItem(
            id: 'overnight',
            kind: ItemKind.schedule,
            title: '合成跨日安排',
            source: ItemSource.manual,
            precision: TimePrecision.minute,
            civilDate: '2026-11-27',
            startsAtUtcMs: 1795791600000,
            endsAtUtcMs: 1795798800000,
            completeness: DataCompleteness.complete,
            location: '合成地点',
            color: 0xff3c806f,
            updatedAtUtcMs: 50,
          ),
        );
        expect(await repo.update(task('新标题', updated: 60)), isTrue);
        expect(await repo.update(task('过期写入', updated: 61)), isFalse);
        expect(await repo.setTodoCompletion(id, null, true, 60), isFalse);
        expect(
          await repo.setTodoCompletion(id, '2026-11-26', true, 61),
          isFalse,
        );
        expect(
          await repo.setTodoCompletion(id, '2026-11-27', true, 62),
          isTrue,
        );
        expect(
          await repo.setTodoCompletion(id, '2026-11-27', true, 63),
          isTrue,
        );
        expect(
          await repo.setTodoCompletion(id, '2026-11-28', true, 64),
          isTrue,
        );
        expect(
          await repo.setTodoCompletion(id, '2026-11-27', false, 65),
          isTrue,
        );
      } finally {
        await database.close();
      }
      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final repo = DriftLocalItemRepository(reopened);
      final row = (await repo.listActive()).singleWhere(
        (item) => item.id == id,
      );
      expect(
        (row.title, row.revision, row.createdAtUtcMs, row.updatedAtUtcMs),
        ('新标题', 5, 50, 65),
      );
      expect(
        (row.source, row.sourceRecordId, row.courseId, row.reminderMinutes),
        (ItemSource.official, 'course-source-fixture', 'course-fixture', 15),
      );
      expect(row.subtasks.single, (title: '复查', done: true));
      expect(row.completions, {'2026-11-28': 64});
      final schedule = (await repo.listActive()).singleWhere(
        (entry) => entry.kind == ItemKind.schedule,
      );
      expect(
        (schedule.location, schedule.color, schedule.endsAtUtcMs),
        ('合成地点', 0xff3c806f, 1795798800000),
      );
      expect(await repo.markDeleted(id, 66), isTrue);
      expect(await repo.watchActive().first, hasLength(2));
      expect(
        await repo.setTodoCompletion(id, '2026-11-28', false, 67),
        isFalse,
      );
    },
  );

  test(
    'migration rolls back its first statement when a later one fails',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'studyflow-migration-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/broken.sqlite');
      final setup = NativeDatabase(
        file,
        setup: (raw) {
          raw.execute(
            'CREATE TABLE local_items (id TEXT, deleted_at_utc_ms INTEGER); PRAGMA user_version = 1;',
          );
        },
      );
      final broken = StudyFlowDatabase(setup);
      try {
        await expectLater(
          broken.customSelect('PRAGMA user_version').getSingle(),
          throwsA(isA<Exception>()),
        );
      } finally {
        await broken.close();
      }
      final probe = DriftRollbackProbe(NativeDatabase(file));
      addTearDown(probe.close);
      final columns = await probe
          .customSelect('PRAGMA table_info(local_items)')
          .get();
      expect(columns.map((column) => column.read<String>('name')), [
        'id',
        'deleted_at_utc_ms',
      ]);
      expect(
        (await probe.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        1,
      );
    },
  );

  test(
    'v3 upgrade keeps Phase 2A items, completions, source metadata and appearance',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'studyflow-v3-upgrade-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/phase-2a.sqlite');
      final seed = StudyFlowDatabase(NativeDatabase(file));
      try {
        final items = DriftLocalItemRepository(seed);
        await items.add(item);
        await items.markDeleted(item.id, 60);
        await items.add(
          const LocalItem(
            id: 'phase-2a-schedule',
            kind: ItemKind.schedule,
            title: '迁移日程',
            source: ItemSource.official,
            sourceRecordId: 'synthetic-source',
            precision: TimePrecision.date,
            civilDate: '2026-11-27',
            updatedAtUtcMs: 75,
            completeness: DataCompleteness.complete,
            allDay: true,
            endCivilDate: '2026-11-28',
          ),
        );
        await items.add(
          const LocalItem(
            id: 'phase-2a-task',
            kind: ItemKind.todo,
            title: '迁移待办',
            source: ItemSource.manual,
            precision: TimePrecision.date,
            civilDate: '2026-11-26',
            repeat: RepeatFrequency.daily,
            completeness: DataCompleteness.complete,
            completions: {'2026-11-26': 79},
            updatedAtUtcMs: 80,
            revision: 2,
          ),
        );
        await DriftAppearanceRepository(seed).save(
          const Appearance(
            mode: AppearanceMode.dark,
            glass: false,
            motion: false,
          ),
        );
      } finally {
        await seed.close();
      }
      // Exercise the preserved v3 table shapes with the v4-only objects removed.
      final phase2a = DriftRollbackProbe(
        NativeDatabase(
          file,
          setup: (sql) {
            sql.execute(
              'DROP TABLE academic_records; DROP TABLE sync_identity; DROP TABLE sync_batches; DROP TABLE sync_cloud_binding; DROP TABLE sync_cloud_outbox; DROP TABLE sync_archived_batches; DROP TABLE sync_cloud_seen; PRAGMA user_version = 3;',
            );
          },
        ),
        version: 3,
      );
      await phase2a.customSelect('PRAGMA user_version').getSingle();
      await phase2a.close();

      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final records = await reopened.select(reopened.localItems).get();
      expect(records, hasLength(3));
      final deleted = records.singleWhere((row) => row.kind == ItemKind.exam);
      expect(
        (deleted.deletedAtUtcMs, deleted.revision, deleted.createdAtUtcMs),
        (60, 2, 50),
      );
      final active = await DriftLocalItemRepository(reopened).listActive();
      final schedule = active.singleWhere(
        (row) => row.kind == ItemKind.schedule,
      );
      expect(
        (schedule.sourceRecordId, schedule.allDay, schedule.endCivilDate),
        ('synthetic-source', true, '2026-11-28'),
      );
      final task = active.singleWhere((row) => row.kind == ItemKind.todo);
      expect(task.repeat, RepeatFrequency.daily);
      expect(task.completions, {'2026-11-26': 79});
      final appearance = await DriftAppearanceRepository(reopened).read();
      expect(
        (appearance.mode, appearance.glass, appearance.motion),
        (AppearanceMode.dark, false, false),
      );
      expect(await reopened.select(reopened.academicRecords).get(), isEmpty);
      expect(
        (await reopened.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        9,
      );
    },
  );

  test(
    'v4 migration rolls back the academic table if the index cannot be added',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'studyflow-v4-rollback-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/broken.sqlite');
      final database = StudyFlowDatabase(
        NativeDatabase(
          file,
          setup: (sql) {
            sql.execute('''
        CREATE TABLE local_items (id TEXT NOT NULL);
        INSERT INTO local_items VALUES ('v3-fixture');
        CREATE INDEX academic_source_identity ON local_items(id);
        PRAGMA user_version = 3;
      ''');
          },
        ),
      );
      try {
        await expectLater(
          database.customSelect('PRAGMA user_version').getSingle(),
          throwsA(isA<Exception>()),
        );
      } finally {
        await database.close();
      }
      final probe = DriftRollbackProbe(NativeDatabase(file), version: 3);
      addTearDown(probe.close);
      expect(
        (await probe.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        3,
      );
      expect(
        await probe
            .customSelect(
              "SELECT name FROM sqlite_master WHERE name = 'academic_records'",
            )
            .get(),
        isEmpty,
      );
      expect(
        (await probe.customSelect('SELECT id FROM local_items').getSingle())
            .read<String>('id'),
        'v3-fixture',
      );
    },
  );
}

class DriftRollbackProbe extends GeneratedDatabase {
  DriftRollbackProbe(super.executor, {this.version = 1});

  final int version;

  @override
  int get schemaVersion => version;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}
