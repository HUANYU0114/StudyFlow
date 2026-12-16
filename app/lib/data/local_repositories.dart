import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/appearance.dart';
import '../domain/academic.dart';
import '../domain/demo_identity.dart';
import '../domain/input_history.dart';
import '../domain/local_item.dart';
import '../domain/item_timing.dart';
import 'local_database.dart';
import 'exam_identity_repair.dart';
import 'input_history_repository.dart';

class DriftAppearanceRepository implements AppearanceRepository {
  const DriftAppearanceRepository(this.database);

  final StudyFlowDatabase database;

  @override
  Future<Appearance> read() async {
    final row = await (database.select(
      database.appearanceSettings,
    )..where((settings) => settings.id.equals(1))).getSingleOrNull();
    if (row == null) return const Appearance();

    return Appearance(
      mode: AppearanceMode.values.byName(row.mode),
      glass: row.glass,
      motion: row.motion,
      accent: row.accent,
    );
  }

  @override
  Future<void> save(Appearance appearance) async {
    await database
        .into(database.appearanceSettings)
        .insertOnConflictUpdate(
          AppearanceRow(
            id: 1,
            mode: appearance.mode.name,
            glass: appearance.glass,
            motion: appearance.motion,
            accent: appearance.accent,
          ),
        );
  }
}

class DriftLocalItemRepository implements LocalItemRepository {
  const DriftLocalItemRepository(this.database);

  final StudyFlowDatabase database;

  SimpleSelectStatement<$LocalItemsTable, ItemRow> _active() =>
      database.select(database.localItems)
        ..where((items) => items.deletedAtUtcMs.isNull())
        ..orderBy([(items) => OrderingTerm.asc(items.id)]);

  @override
  Future<List<LocalItem>> listActive() async =>
      (await _active().get()).map(localItemFromRow).toList(growable: false);

  @override
  Stream<List<LocalItem>> watchActive() => _active().watch().map(
    (rows) => rows.map(localItemFromRow).toList(growable: false),
  );

  @override
  Future<void> add(LocalItem item, {String? locationCampus}) =>
      database.transaction(() async {
        item.validate();
        final history = InputHistoryRepository(database);
        if (item.kind != ItemKind.todo &&
            item.location?.trim().isNotEmpty == true) {
          await history.initialize();
        }
        await database
            .into(database.localItems)
            .insert(
              _editableFields(item).copyWith(
                id: Value(item.id),
                kind: Value(item.kind),
                source: Value(item.source),
                sourceRecordId: Value(item.sourceRecordId),
                createdAtUtcMs: Value(
                  item.createdAtUtcMs ?? item.updatedAtUtcMs,
                ),
                revision: Value(item.revision),
                deletedAtUtcMs: Value(item.deletedAtUtcMs),
                completions: Value(jsonEncode(item.completions)),
              ),
            );
        await _rememberLocation(history, item, locationCampus);
      });

  @override
  Future<bool> update(
    LocalItem item, {
    String? locationCampus,
  }) => database.transaction(() async {
    item.validate();
    final history = InputHistoryRepository(database);
    final hadHistory =
        !isDemoRecord(item.id) &&
        item.kind != ItemKind.todo &&
        item.location?.trim().isNotEmpty == true;
    if (hadHistory) await history.initialize();
    final existingVenue =
        item.kind == ItemKind.exam && item.source == ItemSource.official
        ? await (database.select(
            database.localItems,
          )..where((row) => row.id.equals(item.id))).getSingleOrNull()
        : null;
    final count =
        await (database.update(database.localItems)..where(
              (row) =>
                  row.id.equals(item.id) &
                  row.kind.equalsValue(item.kind) &
                  row.deletedAtUtcMs.isNull() &
                  row.revision.equals(item.revision) &
                  row.updatedAtUtcMs.isSmallerOrEqualValue(item.updatedAtUtcMs),
            ))
            .write(
              _editableFields(
                item,
              ).copyWith(revision: Value(item.revision + 1)),
            );
    if (count != 0 &&
        existingVenue != null &&
        existingVenue.location != item.location) {
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS personal_exam_venues (item_id TEXT PRIMARY KEY)',
      );
      await database.customStatement(
        'INSERT OR IGNORE INTO personal_exam_venues VALUES (?)',
        [item.id],
      );
    }
    if (count != 0 &&
        existingVenue != null &&
        existingVenue.courseId != item.courseId) {
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS personal_exam_courses (item_id TEXT PRIMARY KEY)',
      );
      await database.customStatement(
        'INSERT OR IGNORE INTO personal_exam_courses VALUES (?)',
        [item.id],
      );
    }
    if (count != 0 && !isDemoRecord(item.id)) {
      await _rememberLocation(history, item, locationCampus);
    }
    return count != 0;
  });

  Future<void> _rememberLocation(
    InputHistoryRepository history,
    LocalItem item,
    String? campus,
  ) async {
    if (item.kind == ItemKind.todo) return;
    if (item.location?.trim().isNotEmpty != true && campus == null) return;
    if (campus == null) {
      campus = (await history.read()).itemCampuses[item.id];
      if (campus == null && item.courseId != null) {
        final row =
            await (database.select(database.academicRecords)..where(
                  (row) =>
                      row.id.equals(item.courseId!) & row.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (row?.kind == AcademicKind.course) {
          campus = CourseDetails.fromJson(
            jsonDecode(row!.payload) as Map<String, dynamic>,
          ).campus;
        }
      }
    }
    await history.remember(
      [(kind: InputKind.location, text: item.location, campus: campus)],
      item.updatedAtUtcMs,
      itemId: item.id,
      itemCampus: campus,
    );
  }

  @override
  Future<bool> markDeleted(String id, int deletedAtUtcMs) async {
    final items = database.localItems;
    final count =
        await (database.update(items)..where(
              (row) =>
                  row.id.equals(id) &
                  row.deletedAtUtcMs.isNull() &
                  row.updatedAtUtcMs.isSmallerOrEqualValue(deletedAtUtcMs),
            ))
            .write(
              LocalItemsCompanion.custom(
                deletedAtUtcMs: Variable(deletedAtUtcMs),
                updatedAtUtcMs: Variable(deletedAtUtcMs),
                revision: items.revision + const Constant(1),
              ),
            );
    return count != 0;
  }

  @override
  Future<bool> setTodoCompletion(
    String id,
    String? occurrenceDate,
    bool completed,
    int changedAtUtcMs,
  ) => database.transaction(() async {
    final items = database.localItems;
    Expression<bool> matches($LocalItemsTable row) =>
        row.id.equals(id) &
        row.deletedAtUtcMs.isNull() &
        row.kind.equalsValue(ItemKind.todo);
    final row = await (database.select(
      items,
    )..where(matches)).getSingleOrNull();
    if (row == null) return false;
    final task = localItemFromRow(row);
    final key = occurrenceDate ?? '';
    final completions = Map.of(task.completions);
    if (completed == completions.containsKey(key)) return true;
    if (completed) {
      if (!canCompleteTodo(task, occurrenceDate)) return false;
      completions[key] = changedAtUtcMs;
    } else {
      completions.remove(key);
    }
    final count =
        await (database.update(items)..where(
              (row) => matches(row) & row.revision.equals(task.revision),
            ))
            .write(
              LocalItemsCompanion(
                completions: Value(jsonEncode(completions)),
                revision: Value(task.revision + 1),
                updatedAtUtcMs: Value(
                  changedAtUtcMs < task.updatedAtUtcMs
                      ? task.updatedAtUtcMs
                      : changedAtUtcMs,
                ),
              ),
            );
    return count == 1;
  });

  Future<List<LocalItem>> listImportedExams() async {
    final retiredAliases = database.schemaVersion < 8
        ? const <String>{}
        : {
            for (final row
                in await database
                    .customSelect('SELECT old_id FROM exam_identity_aliases')
                    .get())
              row.read<String>('old_id'),
          };
    return (await (database.select(database.localItems)..where(
              (row) =>
                  row.kind.equalsValue(ItemKind.exam) &
                  row.source.equalsValue(ItemSource.official),
            ))
            .get())
        .where(
          (row) =>
              row.sourceRecordId?.startsWith(officialExamPrefix) == true &&
              (row.deletedAtUtcMs == null || !retiredAliases.contains(row.id)),
        )
        .map(localItemFromRow)
        .toList();
  }

  Future<Set<String>> manualExamCourseLinks() =>
      _manualExamFields('personal_exam_courses');

  Future<Set<String>> manualExamVenues() =>
      _manualExamFields('personal_exam_venues');

  Future<Set<String>> _manualExamFields(String tableName) async {
    final table = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          variables: [Variable(tableName)],
        )
        .getSingleOrNull();
    if (table == null) return const {};
    final rows = await database
        .customSelect('SELECT item_id FROM $tableName')
        .get();
    return rows.map((row) => row.read<String>('item_id')).toSet();
  }

  Future<void> withdrawImportedExam(LocalItem item, DateTime now) async {
    final stamp = now.millisecondsSinceEpoch > item.updatedAtUtcMs
        ? now.millisecondsSinceEpoch
        : item.updatedAtUtcMs + 1;
    final key = item.sourceRecordId!;
    final count =
        await (database.update(database.localItems)..where(
              (r) =>
                  r.id.equals(item.id) &
                  r.kind.equalsValue(ItemKind.exam) &
                  r.source.equalsValue(ItemSource.official) &
                  r.sourceRecordId.equals(key) &
                  r.revision.equals(item.revision) &
                  r.deletedAtUtcMs.isNull(),
            ))
            .write(
              LocalItemsCompanion(
                sourceRecordId: Value(
                  key.replaceFirst(officialExamPrefix, withdrawnExamPrefix),
                ),
                revision: Value(item.revision + 1),
                updatedAtUtcMs: Value(stamp),
                deletedAtUtcMs: Value(stamp),
              ),
            );
    if (count != 1) throw const FormatException('考试已变化，请重新预览。');
  }

  Future<void> updateImportedExam(
    LocalItem previous,
    LocalItem incoming, {
    String? courseId,
  }) async {
    incoming.validate();
    final overrideTable = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='personal_exam_venues'",
        )
        .getSingleOrNull();
    final manual =
        overrideTable != null &&
        await database
                .customSelect(
                  'SELECT item_id FROM personal_exam_venues WHERE item_id=?',
                  variables: [Variable(previous.id)],
                )
                .getSingleOrNull() !=
            null;
    final row = database.localItems;
    final count =
        await (database.update(row)..where(
              (item) =>
                  item.id.equals(previous.id) &
                  item.kind.equalsValue(ItemKind.exam) &
                  item.source.equalsValue(ItemSource.official) &
                  item.sourceRecordId.equals(previous.sourceRecordId!) &
                  item.revision.equals(previous.revision) &
                  (previous.deletedAtUtcMs != null &&
                          previous.sourceRecordId!.startsWith(
                            withdrawnExamPrefix,
                          )
                      ? item.deletedAtUtcMs.equals(previous.deletedAtUtcMs!)
                      : item.deletedAtUtcMs.isNull()),
            ))
            .write(
              LocalItemsCompanion(
                sourceRecordId: Value(incoming.sourceRecordId),
                deletedAtUtcMs: const Value(null),
                title: Value(incoming.title),
                precision: Value(incoming.precision),
                civilDate: Value(incoming.civilDate),
                startsAtUtcMs: Value(incoming.startsAtUtcMs),
                endsAtUtcMs: Value(incoming.endsAtUtcMs),
                location: Value(manual ? previous.location : incoming.location),
                courseId: Value(previous.courseId ?? courseId),
                completeness: Value(incoming.completeness),
                updatedAtUtcMs: Value(
                  incoming.updatedAtUtcMs > previous.updatedAtUtcMs
                      ? incoming.updatedAtUtcMs
                      : previous.updatedAtUtcMs + 1,
                ),
                revision: Value(previous.revision + 1),
              ),
            );
    if (count != 1) throw const FormatException('考试记录已变化，请重新预览。');
  }

  LocalItemsCompanion _editableFields(LocalItem item) => LocalItemsCompanion(
    title: Value(item.title),
    precision: Value(item.precision),
    civilDate: Value(item.civilDate),
    startsAtUtcMs: Value(item.startsAtUtcMs),
    endsAtUtcMs: Value(item.endsAtUtcMs),
    completeness: Value(item.completeness),
    updatedAtUtcMs: Value(item.updatedAtUtcMs),
    endCivilDate: Value(item.endCivilDate),
    allDay: Value(item.allDay),
    location: Value(item.location),
    notes: Value(item.notes),
    color: Value(item.color),
    courseId: Value(item.courseId),
    repeat: Value(item.repeat),
    repeatAnchorDate: Value(item.repeatAnchorDate),
    repeatUntil: Value(item.repeatUntil),
    repeatStartMinute: Value(item.repeatStartMinute),
    repeatEndMinute: Value(item.repeatEndMinute),
    repeatEndDayOffset: Value(item.repeatEndDayOffset),
    reminderMinutes: Value(item.reminderMinutes),
    subtasks: Value(
      jsonEncode([
        for (final task in item.subtasks)
          {'title': task.title, 'done': task.done},
      ]),
    ),
  );
}

LocalItem localItemFromRow(ItemRow row) => LocalItem(
  id: row.id,
  kind: row.kind,
  title: row.title,
  source: row.source,
  sourceRecordId: row.sourceRecordId,
  precision: row.precision,
  civilDate: row.civilDate,
  startsAtUtcMs: row.startsAtUtcMs,
  endsAtUtcMs: row.endsAtUtcMs,
  completeness: row.completeness,
  updatedAtUtcMs: row.updatedAtUtcMs,
  revision: row.revision,
  deletedAtUtcMs: row.deletedAtUtcMs,
  createdAtUtcMs: row.createdAtUtcMs ?? row.updatedAtUtcMs,
  endCivilDate: row.endCivilDate,
  allDay: row.allDay,
  location: row.location,
  notes: row.notes,
  color: row.color,
  courseId: row.courseId,
  repeat: row.repeat,
  repeatAnchorDate: row.repeatAnchorDate,
  repeatUntil: row.repeatUntil,
  repeatStartMinute: row.repeatStartMinute,
  repeatEndMinute: row.repeatEndMinute,
  repeatEndDayOffset: row.repeatEndDayOffset,
  reminderMinutes: row.reminderMinutes,
  subtasks: List<Subtask>.unmodifiable(
    (jsonDecode(row.subtasks) as List<dynamic>).map(
      (value) => (title: value['title'] as String, done: value['done'] as bool),
    ),
  ),
  completions: Map<String, int>.unmodifiable(
    Map<String, int>.from(jsonDecode(row.completions) as Map),
  ),
);
