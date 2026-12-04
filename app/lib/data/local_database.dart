import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as path;

import '../domain/academic.dart';
import '../domain/local_item.dart';
import 'course_identity_repair.dart';
import 'exam_identity_repair.dart';

part 'local_database.g.dart';

@DataClassName('ItemRow')
class LocalItems extends Table {
  TextColumn get id => text()();
  TextColumn get kind => textEnum<ItemKind>()();
  TextColumn get title => text()();
  TextColumn get source => textEnum<ItemSource>()();
  TextColumn get sourceRecordId => text().nullable()();
  TextColumn get precision => textEnum<TimePrecision>()();
  TextColumn get civilDate => text().nullable()();
  IntColumn get startsAtUtcMs => integer().nullable()();
  IntColumn get endsAtUtcMs => integer().nullable()();
  TextColumn get completeness => textEnum<DataCompleteness>()();
  IntColumn get updatedAtUtcMs => integer()();
  IntColumn get revision => integer().withDefault(const Constant(1))();
  IntColumn get deletedAtUtcMs => integer().nullable()();
  IntColumn get createdAtUtcMs => integer().nullable()();
  TextColumn get endCivilDate => text().nullable()();
  BoolColumn get allDay => boolean().withDefault(const Constant(false))();
  TextColumn get location => text().nullable()();
  TextColumn get notes => text().nullable()();
  IntColumn get color => integer().nullable()();
  TextColumn get courseId => text().nullable()();
  TextColumn get repeat => textEnum<RepeatFrequency>().nullable()();
  TextColumn get repeatAnchorDate => text().nullable()();
  TextColumn get repeatUntil => text().nullable()();
  IntColumn get repeatStartMinute => integer().nullable()();
  IntColumn get repeatEndMinute => integer().nullable()();
  IntColumn get repeatEndDayOffset => integer().nullable()();
  IntColumn get reminderMinutes => integer().nullable()();
  TextColumn get subtasks => text().withDefault(const Constant('[]'))();
  TextColumn get completions => text().withDefault(const Constant('{}'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('AppearanceRow')
class AppearanceSettings extends Table {
  IntColumn get id => integer()();
  TextColumn get mode => text()();
  BoolColumn get glass => boolean()();
  BoolColumn get motion => boolean()();
  IntColumn get accent => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('AcademicRow')
class AcademicRecords extends Table {
  TextColumn get id => text()();
  TextColumn get termId => text().nullable()();
  TextColumn get parentId => text().nullable()();
  TextColumn get kind => textEnum<AcademicKind>()();
  TextColumn get source => textEnum<ItemSource>()();
  TextColumn get sourceId => text().nullable()();
  TextColumn get payload => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get revision => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('NoticeRow')
class BusinessNotices extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get title => text()();
  IntColumn get observedAt => integer()();
  TextColumn get day => text().nullable()();
  TextColumn get item => text().nullable()();
  BoolColumn get read => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [LocalItems, AppearanceSettings, AcademicRecords, BusinessNotices],
)
class StudyFlowDatabase extends _$StudyFlowDatabase {
  StudyFlowDatabase(super.executor);

  factory StudyFlowDatabase.onDevice(
    Future<String> Function() readSupportDirectory,
  ) {
    return StudyFlowDatabase(
      LazyDatabase(() async {
        final supportPath = await readSupportDirectory();
        if (!path.isAbsolute(supportPath)) {
          throw StateError(
            'The platform did not return a private storage path.',
          );
        }
        final directory = Directory(supportPath);
        await directory.create(recursive: true);
        return NativeDatabase.createInBackground(
          File(path.join(directory.path, 'studyflow.sqlite')),
        );
      }),
    );
  }

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createTable(localItems);
      await migrator.createTable(appearanceSettings);
      await migrator.createTable(academicRecords);
      if (schemaVersion >= 9) await migrator.createTable(businessNotices);
      await _createAcademicIndex();
      if (schemaVersion >= 5) await _createSyncTables();
      if (schemaVersion >= 6) await _createCloudTables();
      if (schemaVersion >= 7) await _createCourseIdentityAliases();
      if (schemaVersion >= 8) await _createExamIdentityAliases();
    },
    onUpgrade: (migrator, from, to) async {
      if (from == 6 && to >= 7) await backupCourseIdentityRepair();
      if (from >= 4 && from < 8 && to >= 8) await backupExamIdentityRepair();
      if (from < 9 && to >= 9) await _backup("before-notifications");
      await transaction(() async {
        if (from < 1 || from >= to || (to < 4 || to > 9)) {
          throw StateError('Unsupported database migration: $from to $to.');
        }
        if (from == 1) {
          await migrator.addColumn(localItems, localItems.revision);
          await migrator.addColumn(localItems, localItems.deletedAtUtcMs);
        }
        if (from < 3) await _upgradeLocalItems(migrator);
        if (from < 4) {
          await migrator.createTable(academicRecords);
          await _createAcademicIndex();
        }
        if (from < 5 && to >= 5) await _createSyncTables();
        if (from < 6 && to >= 6) await _createCloudTables();
        if (from < 7 && to >= 7) await _createCourseIdentityAliases();
        if (from < 8 && to >= 8) await _createExamIdentityAliases();
        if (from < 9 && to >= 9) await migrator.createTable(businessNotices);
      });
    },
    beforeOpen: (details) async {
      if (schemaVersion < 7 || details.wasCreated) return;
      if (!details.hadUpgrade || details.versionBefore != 6) {
        await backupCourseIdentityRepair();
      }
      await repairCourseIdentities();
      if (schemaVersion >= 8) {
        if (!details.hadUpgrade || (details.versionBefore ?? 0) < 4) {
          await backupExamIdentityRepair();
        }
        await repairExamIdentities();
      }
    },
  );

  Future<void> _createExamIdentityAliases() => customStatement(
    'CREATE TABLE IF NOT EXISTS exam_identity_aliases ('
    'old_id TEXT PRIMARY KEY, survivor_id TEXT NOT NULL, '
    'source_key TEXT NOT NULL, observed_shape TEXT NOT NULL, '
    'processed_revision INTEGER NOT NULL) WITHOUT ROWID',
  );

  Future<void> backupBeforeIdentityRepair(String kind) =>
      _backup('before-$kind-repair');

  Future<void> _backup(String label) async {
    final file = (await customSelect('PRAGMA database_list').get())
        .firstWhere((row) => row.read<String>('name') == 'main')
        .read<String>('file');
    if (file.isEmpty) return;
    final destination = path.join(
      path.dirname(file),
      'studyflow.$label.${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    await customStatement('VACUUM main INTO ?', [destination]);
    if (!await File(destination).exists()) {
      throw StateError('Database backup could not be verified.');
    }
  }

  Future<void> _createCourseIdentityAliases() => customStatement(
    'CREATE TABLE IF NOT EXISTS course_identity_aliases ('
    'old_id TEXT PRIMARY KEY, survivor_id TEXT NOT NULL) WITHOUT ROWID',
  );

  Future<void> _createCloudTables() async {
    await customStatement(
      'CREATE TABLE sync_cloud_binding (id INTEGER PRIMARY KEY CHECK (id = 1), '
      'profile TEXT NOT NULL, writer TEXT NOT NULL)',
    );
    await customStatement(
      'CREATE TABLE sync_cloud_outbox (profile TEXT NOT NULL, writer TEXT NOT NULL, '
      'sequence INTEGER NOT NULL, reference TEXT NOT NULL, previous TEXT, '
      'ciphertext BLOB NOT NULL, PRIMARY KEY (profile, writer, sequence)) WITHOUT ROWID',
    );
    await customStatement(
      'CREATE TABLE sync_cloud_seen (profile TEXT NOT NULL, device TEXT NOT NULL, '
      'reference TEXT NOT NULL, PRIMARY KEY (profile, device)) WITHOUT ROWID',
    );
    await customStatement(
      'CREATE TABLE sync_archived_batches (archive TEXT NOT NULL, device TEXT NOT NULL, '
      'sequence INTEGER NOT NULL, body TEXT NOT NULL, '
      'PRIMARY KEY (archive, device, sequence)) WITHOUT ROWID',
    );
  }

  Future<void> _createSyncTables() async {
    await customStatement(
      'CREATE TABLE sync_identity (id INTEGER PRIMARY KEY CHECK (id = 1), '
      'device TEXT NOT NULL, primary_device TEXT)',
    );
    await customStatement(
      'CREATE TABLE sync_batches (device TEXT NOT NULL, sequence INTEGER NOT NULL, '
      'body TEXT NOT NULL, PRIMARY KEY (device, sequence)) WITHOUT ROWID',
    );
  }

  Future<void> _createAcademicIndex() => customStatement(
    'CREATE UNIQUE INDEX academic_source_identity ON academic_records '
    '(term_id, kind, source_id) WHERE source_id IS NOT NULL AND source = \'official\'',
  );

  Future<void> _upgradeLocalItems(Migrator migrator) async {
    final items = localItems;
    for (final column in [
      items.createdAtUtcMs,
      items.endCivilDate,
      items.allDay,
      items.location,
      items.notes,
      items.color,
      items.courseId,
      items.repeat,
      items.repeatAnchorDate,
      items.repeatUntil,
      items.repeatStartMinute,
      items.repeatEndMinute,
      items.repeatEndDayOffset,
      items.reminderMinutes,
      items.subtasks,
      items.completions,
    ]) {
      await migrator.addColumn(items, column);
    }
    // Earlier schemas only recorded the last known mutation time.
    await customStatement(
      'UPDATE local_items SET created_at_utc_ms = updated_at_utc_ms',
    );
  }
}
