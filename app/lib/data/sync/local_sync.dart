import 'dart:convert';
import 'dart:math';

import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/business_notice.dart';
import '../../domain/course_notices.dart';
import '../../domain/demo_identity.dart';
import '../../domain/item_timing.dart';
import '../../domain/notice_changes.dart';
import '../academic_repository.dart';
import '../notice_repository.dart';
import '../course_identity_repair.dart';
import '../exam_identity_repair.dart';
import '../local_database.dart';
import '../local_repositories.dart';
import 'sync_model.dart';
import 'sync_rows.dart';

typedef SyncReceipt = ({
  int applied,
  int duplicates,
  List<SyncBatch> deferred,
  Map<String, int> checkpoint,
});

/// Explicit, transaction-scoped entry point. Existing repositories continue to
/// own business edits. A checkpoint captures their committed net changes.
class LocalSync {
  LocalSync(this.database);

  final StudyFlowDatabase database;

  Future<String> deviceId() => database.transaction(() async {
    final stored = await _identity();
    if (stored != null) return stored.device;
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    // UUID v4, generated once for this local profile.
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final id = [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
    await database.customStatement(
      'INSERT INTO sync_identity (id, device) VALUES (1, ?)',
      [id],
    );
    return id;
  });

  /// Both members must name the same primary device during trusted enrollment.
  Future<void> configurePrimary(String device) =>
      database.transaction(() async {
        if (device.trim().isEmpty) {
          throw const FormatException('Missing primary device.');
        }
        await deviceId();
        final stored = (await _identity())!;
        if (stored.primary != null && stored.primary != device) {
          throw StateError('The primary device is already configured.');
        }
        await database.customStatement(
          'UPDATE sync_identity SET primary_device = ? WHERE id = 1',
          [device],
        );
      });

  /// Changes priority by reprojecting existing concurrent candidates. Local
  /// changes are captured using the old priority before switching.
  Future<void> switchPrimary(String device) => database.transaction(() async {
    final identity = await _configured();
    if (identity.primary == device) return;
    if (device.trim().isEmpty) {
      throw const FormatException('Missing primary device.');
    }
    final log = await _loadLog();
    final rows = await _capture(log, identity);
    final before = SyncProjection(log.batches, identity.primary);
    final after = SyncProjection(log.batches, device);
    await _materialize(
      rows,
      {
        for (final batch in log.batches)
          for (final change in batch.changes) change.key,
      },
      before,
      after,
    );
    await database.customStatement(
      'UPDATE sync_identity SET primary_device = ? WHERE id = 1',
      [device],
    );
  });

  Future<List<SyncBatch>> history() async =>
      List.unmodifiable((await _loadLog()).batches);

  Future<List<SyncBatch>> exportAfter(Map<String, int> checkpoint) =>
      database.transaction(() async {
        final identity = await _configured();
        final log = await _loadLog();
        await _capture(log, identity);
        return [
          for (final batch in log.batches)
            if ((checkpoint[batch.device] ?? 0) < batch.sequence) batch,
        ];
      });

  Future<Map<String, int>> checkpoint() => database.transaction(() async {
    final identity = await _configured();
    final log = await _loadLog();
    await _capture(log, identity);
    return Map.unmodifiable(log.checkpoint);
  });

  Future<List<SyncConflict>> conflicts() => database.transaction(() async {
    final identity = await _configured();
    final log = await _loadLog();
    await _capture(log, identity);
    return SyncProjection(log.batches, identity.primary).conflicts;
  });

  Future<void> resolveConflict(SyncConflict conflict, SyncVersion selected) =>
      database.transaction(() async {
        final identity = await _configured();
        final log = await _loadLog();
        final rows = await _capture(log, identity);
        final before = SyncProjection(log.batches, identity.primary);
        final current = before.conflicts
            .where(
              (value) =>
                  value.key == conflict.key && value.field == conflict.field,
            )
            .firstOrNull;
        if (current == null ||
            ![current.winner, ...current.alternatives].any(
              (version) =>
                  version.device == selected.device &&
                  version.sequence == selected.sequence &&
                  syncJson(version.value) == syncJson(selected.value),
            )) {
          throw const FormatException('冲突已更新，请重新查看候选。');
        }
        final record = before.read(conflict.key)!;
        final deletion = conflict.field == 'deleted';
        final batch = SyncBatch(
          device: identity.device,
          sequence: (log.checkpoint[identity.device] ?? 0) + 1,
          observed: log.checkpoint,
          changes: [
            SyncChange(
              conflict.key,
              record.kind,
              deletion ? selected.value as bool : record.deleted,
              deletion ? const {} : {conflict.field: selected.value},
            ),
          ],
        );
        _validateBatch(batch);
        await _append(log, batch);
        final after = SyncProjection(log.batches, identity.primary);
        await _materialize(rows, {conflict.key}, before, after);
        await database.repairCourseIdentities();
        await database.repairExamIdentities();
      });

  Future<SyncReceipt> apply(
    Iterable<SyncBatch> received, {
    bool notifyRemoteChanges = false,
  }) => database.transaction(() async {
    final identity = await _configured();
    final incoming = received.toList();
    for (final batch in incoming) {
      _validateBatch(batch);
    }
    final log = await _loadLog();
    final rows = await _capture(log, identity);
    final before = SyncProjection(log.batches, identity.primary);
    final hadBaseline = log.checkpoint.isNotEmpty;
    final changed = <String>{};
    var applied = 0;
    var duplicates = 0;
    var pending = incoming;
    while (pending.isNotEmpty) {
      final next = <SyncBatch>[];
      for (final batch in pending) {
        final known = log.read(batch.device, batch.sequence);
        if (known != null) {
          if (syncJson(known.toJson()) != syncJson(batch.toJson())) {
            throw const FormatException(
              'Conflicting content for a sync batch ID.',
            );
          }
          duplicates++;
          continue;
        }
        if (batch.device == identity.device) {
          throw const FormatException(
            'Unexpected future operation for this device.',
          );
        }
        if (!log.ready(batch)) {
          next.add(batch);
          continue;
        }
        log.validateContext(batch);
        await _append(log, batch);
        changed.addAll(batch.changes.map((change) => change.key));
        applied++;
      }
      if (next.length == pending.length) break;
      pending = next;
    }
    final canNotify =
        notifyRemoteChanges &&
        database.schemaVersion >= 9 &&
        changed.isNotEmpty &&
        pending.isEmpty &&
        hadBaseline;
    final academic = AcademicRepository(database);
    final priorAcademic = canNotify ? await academic.read() : null;
    final projection = SyncProjection(log.batches, identity.primary);
    await _materialize(rows, changed, before, projection);
    if (changed.isNotEmpty) {
      await database.repairCourseIdentities();
      await database.repairExamIdentities();
    }
    if (priorAcademic != null) {
      await _notifyReceived(
        rows: rows,
        priorAcademic: priorAcademic,
        academic: await academic.read(),
        changed: changed,
        before: before,
        after: projection,
      );
    }
    return (
      applied: applied,
      duplicates: duplicates,
      deferred: List<SyncBatch>.unmodifiable(pending),
      checkpoint: Map<String, int>.unmodifiable(log.checkpoint),
    );
  });

  Future<void> _notifyReceived({
    required SyncRows rows,
    required AcademicSnapshot priorAcademic,
    required AcademicSnapshot academic,
    required Set<String> changed,
    required SyncProjection before,
    required SyncProjection after,
  }) async {
    final now = DateTime.now();
    final current = {
      for (final item in await DriftLocalItemRepository(database).listActive())
        if (!isDemoRecord(item.id)) item.id: item,
    };
    final prior = {for (final row in rows.items) row.id: row};
    final bounds = DayRange(civilDay(now), shiftDay(civilDay(now), 21));
    final priorCourses = {
      for (final entry in CourseProjection(priorAcademic).query(bounds))
        entry.courseId,
    };
    final newCourses = <String>{};
    final notices = <BusinessNotice>[];
    for (final term in academic.of<AcademicTerm>()) {
      notices.addAll(
        courseChanges(
          before: priorAcademic,
          after: academic,
          termId: term.id,
          now: now,
          explicitCancellation: true,
        ),
      );
      for (final lesson in CourseProjection(
        academic,
      ).query(bounds, termId: term.id)) {
        if (isDemoRecord(lesson.courseId) ||
            priorCourses.contains(lesson.courseId) ||
            !newCourses.add(lesson.courseId)) {
          continue;
        }
        final label = '新增课程安排 · ${lesson.name}';
        notices.add(
          BusinessNotice.event(
            kind: NoticeKind.course,
            type: 'remote-course',
            identity: lesson.courseId,
            change: [
              civilKey(lesson.date),
              lesson.time.toJson(),
              lesson.displayLocation,
            ],
            title: label.length <= 160 ? label : '新增课程安排',
            now: now,
            day: civilKey(lesson.date),
          ),
        );
      }
    }
    final priorGrades = {
      for (final record in priorAcademic.of<ImportedGradeSheet>())
        record.data.termKey: record.data,
    };
    for (final record in academic.of<ImportedGradeSheet>()) {
      final sheet = record.data;
      final previous = priorGrades[sheet.termKey];
      if (previous == null && priorGrades.isEmpty) continue;
      notices.addAll(
        gradeNotices(
          previous ?? ImportedGradeSheet(sheet.termKey, const []),
          sheet,
          now,
          partial: false,
        ),
      );
    }
    for (final key in changed) {
      final old = before.read(key);
      final next = after.read(key);
      if (next == null ||
          !isSyncItem(next.kind) ||
          old != null &&
              old.deleted == next.deleted &&
              syncJson(old.fields) == syncJson(next.fields)) {
        continue;
      }
      final oldId = rows.itemIds[key];
      final previous = prior[oldId];
      final id = rows
          .itemRow(key, next, now.millisecondsSinceEpoch, previous)
          .id;
      final item = current[id];
      if (next.deleted &&
          previous != null &&
          previous.deletedAtUtcMs == null &&
          next.fields['sourceRecordId'].toString().startsWith(
            withdrawnExamPrefix,
          )) {
        notices.add(withdrawalNotice(localItemFromRow(previous), now));
      }
      if (item != null) {
        final notice = receivedItemNotice(
          previous == null ? null : localItemFromRow(previous),
          item,
          key,
          now,
        );
        if (notice != null) notices.add(notice);
      }
    }
    await NoticeRepository(database).mergeReceived(notices, now);
  }

  Future<void> _materialize(
    SyncRows rows,
    Set<String> changed,
    SyncProjection before,
    SyncProjection after,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final academic = {for (final row in rows.academic) row.id: row};
    final items = {for (final row in rows.items) row.id: row};
    final ordered = changed.toList()
      ..sort((a, b) {
        bool correction(String key) => switch (after.read(key)!.kind) {
          'courseOverlay' || 'adjustment' => true,
          _ => false,
        };
        return (correction(a) ? 1 : 0).compareTo(correction(b) ? 1 : 0);
      });
    for (final key in ordered) {
      final old = before.read(key);
      final record = after.read(key)!;
      if (old != null &&
          old.deleted == record.deleted &&
          syncJson(old.fields) == syncJson(record.fields)) {
        continue;
      }
      if (isSyncItem(record.kind)) {
        final previous = items[rows.itemIds[key]];
        final row = rows.itemRow(key, record, now, previous);
        localItemFromRow(row).validate();
        if (previous != null &&
            previous.sourceRecordId?.startsWith(officialExamPrefix) == true &&
            (record.deleted ||
                previous.startsAtUtcMs != row.startsAtUtcMs ||
                previous.endsAtUtcMs != row.endsAtUtcMs ||
                previous.location != row.location)) {
          await NoticeRepository(database).detachExam(row.id);
        }
        if (previous == null && items.containsKey(row.id)) {
          throw const FormatException('Sync item ID collides with local data.');
        }
        await database
            .into(database.localItems)
            .insertOnConflictUpdate(row.toCompanion(false));
      } else {
        final previous = academic[rows.academicIds[key]];
        final row = rows.academicRow(key, record, now, previous, academic);
        if (previous == null && academic.containsKey(row.id)) {
          throw const FormatException(
            'Sync academic ID collides with local data.',
          );
        }
        await database
            .into(database.academicRecords)
            .insertOnConflictUpdate(row.toCompanion(false));
        academic[row.id] = row;
      }
    }
  }

  Future<SyncRows> _capture(
    _SyncLog log,
    ({String device, String primary}) identity,
  ) async {
    final rows = SyncRows(
      await database.select(database.academicRecords).get(),
      await database.select(database.localItems).get(),
    );
    final projection = SyncProjection(log.batches, identity.primary);
    final changes = <SyncChange>[];
    for (final row in rows.read(projection)) {
      final previous = projection.read(row.key);
      if (previous != null && previous.kind != row.record.kind) {
        throw const FormatException(
          'Cannot change the kind of a tracked record.',
        );
      }
      final prior = previous?.fields ?? const {};
      final fields = <String, Object?>{
        for (final field in row.record.fields.entries)
          if (prior.containsKey(field.key)
              ? syncJson(prior[field.key]) != syncJson(field.value)
              : row.record.kind != 'preferences' ||
                    field.value != null && syncJson(field.value) != '{}')
            field.key: field.value,
        for (final field in prior.entries)
          if (field.key.startsWith('done/') &&
              field.value != null &&
              !row.record.fields.containsKey(field.key))
            field.key: null,
      };
      if (previous == null &&
          row.record.kind == 'preferences' &&
          fields.isEmpty) {
        continue;
      }
      if (previous == null ||
          previous.deleted != row.record.deleted ||
          fields.isNotEmpty) {
        changes.add(
          SyncChange(row.key, row.record.kind, row.record.deleted, fields),
        );
      }
    }
    if (changes.isNotEmpty) {
      final batch = SyncBatch(
        device: identity.device,
        sequence: (log.checkpoint[identity.device] ?? 0) + 1,
        observed: log.checkpoint,
        changes: changes,
      );
      _validateBatch(batch);
      await _append(log, batch);
    }
    return rows;
  }

  Future<({String device, String? primary})?> _identity() async {
    final row = await database
        .customSelect(
          'SELECT device, primary_device FROM sync_identity WHERE id = 1',
        )
        .getSingleOrNull();
    return row == null
        ? null
        : (
            device: row.read<String>('device'),
            primary: row.readNullable<String>('primary_device'),
          );
  }

  Future<({String device, String primary})> _configured() async {
    final identity = await _identity();
    final primary = identity?.primary;
    if (identity == null || primary == null) {
      throw StateError('Configure the primary sync device first.');
    }
    return (device: identity.device, primary: primary);
  }

  Future<_SyncLog> _loadLog() async {
    final entries = await database
        .customSelect('SELECT body FROM sync_batches ORDER BY device, sequence')
        .get();
    return _SyncLog(
      entries.map(
        (row) => SyncBatch.fromJson(
          Map<String, Object?>.from(
            jsonDecode(row.read<String>('body')) as Map,
          ),
        ),
      ),
    );
  }

  Future<void> _append(_SyncLog log, SyncBatch batch) async {
    await database.customStatement(
      'INSERT INTO sync_batches (device, sequence, body) VALUES (?, ?, ?)',
      [batch.device, batch.sequence, syncJson(batch.toJson())],
    );
    log.add(batch);
  }
}

void _validateBatch(SyncBatch batch) {
  if (batch.version != syncModelVersion ||
      batch.device.trim().isEmpty ||
      batch.sequence < 1 ||
      batch.changes.isEmpty ||
      (batch.observed[batch.device] ?? 0) != batch.sequence - 1 ||
      batch.observed.entries.any(
        (entry) => entry.key.trim().isEmpty || entry.value < 1,
      )) {
    throw const FormatException('Invalid or unsupported sync batch.');
  }
  final keys = <String>{};
  for (final change in batch.changes) {
    validateSyncChange(change);
    if (!keys.add(change.key)) {
      throw const FormatException('Repeated record in sync batch.');
    }
  }
}

class _SyncLog {
  _SyncLog(Iterable<SyncBatch> batches) {
    for (final batch in batches) {
      add(batch);
    }
  }

  final checkpoint = <String, int>{};
  final _batches = <(String, int), SyncBatch>{};
  Iterable<SyncBatch> get batches => _batches.values;
  SyncBatch? read(String device, int sequence) => _batches[(device, sequence)];

  bool ready(SyncBatch batch) => batch.observed.entries.every(
    (entry) => (checkpoint[entry.key] ?? 0) >= entry.value,
  );

  void validateContext(SyncBatch batch) {
    for (final entry in batch.observed.entries) {
      final dependency = read(entry.key, entry.value)!;
      if (dependency.observed.entries.any(
        (prior) => (batch.observed[prior.key] ?? 0) < prior.value,
      )) {
        throw const FormatException('Sync batch omits a causal dependency.');
      }
    }
  }

  void add(SyncBatch batch) {
    _batches[(batch.device, batch.sequence)] = batch;
    checkpoint[batch.device] = max(
      checkpoint[batch.device] ?? 0,
      batch.sequence,
    );
  }
}
