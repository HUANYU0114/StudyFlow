import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/local_item.dart';
import 'local_database.dart';

const officialExamPrefix = 'jwxt:exam:';
// A tombstone must travel with its reason. Personal deletions keep the
// original source key and must never be restored by a later official read.
const withdrawnExamPrefix = 'jwxt:exam:withdrawn:';
String originalExamKey(String key) =>
    key.replaceFirst(RegExp('^$withdrawnExamPrefix'), officialExamPrefix);

const stableExamIdPrefix = 'sf-jwxt-v2-';

typedef _ExamAlias = ({
  String oldId,
  String survivorId,
  String sourceKey,
  String observedShape,
  int processedRevision,
});

extension ExamIdentityRepair on StudyFlowDatabase {
  Future<void> backupExamIdentityRepair() async {
    if (_newAliases(await _exams()).isNotEmpty) {
      await backupBeforeIdentityRepair('exam');
    }
  }

  Future<void> repairExamIdentities() async {
    if (schemaVersion < 8) return;
    await transaction(() async {
      final exams = await _exams();
      final aliases = [
        for (final row in await customSelect(
          'SELECT old_id, survivor_id, source_key, observed_shape, '
          'processed_revision FROM exam_identity_aliases',
        ).get())
          (
            oldId: row.read<String>('old_id'),
            survivorId: row.read<String>('survivor_id'),
            sourceKey: row.read<String>('source_key'),
            observedShape: row.read<String>('observed_shape'),
            processedRevision: row.read<int>('processed_revision'),
          ),
      ];
      final survivorIds = {
        for (final alias in aliases) alias.oldId: alias.survivorId,
      };
      final byId = {for (final row in exams) row.id: row};
      final stamp = DateTime.now().millisecondsSinceEpoch;
      Future<void> write(ItemRow row) async {
        final updated = row.copyWith(
          updatedAtUtcMs: row.updatedAtUtcMs >= stamp
              ? row.updatedAtUtcMs + 1
              : stamp,
          revision: row.revision + 1,
        );
        await update(localItems).replace(updated);
        byId[row.id] = updated;
      }

      Future<void> merge(_ExamAlias alias) async {
        final old = byId[alias.oldId];
        var survivorId = alias.survivorId;
        while (survivorIds.containsKey(survivorId)) {
          survivorId = survivorIds[survivorId]!;
        }
        final survivor = byId[survivorId];
        if (old == null ||
            survivor == null ||
            (old.deletedAtUtcMs != null &&
                old.revision <= alias.processedRevision) ||
            old.sourceRecordId != alias.sourceKey ||
            !_compatiblePersonal(old, survivor)) {
          return;
        }
        if (_shape(old) != alias.observedShape && !_sameExam(old, survivor)) {
          return;
        }
        if (survivor.deletedAtUtcMs == null) {
          final room = survivor.sourceRecordId == old.sourceRecordId
              ? _known(survivor.location) ?? _known(old.location)
              : survivor.location;
          final notes = {
            ...?_known(survivor.notes)?.split('\n'),
            ...?_known(old.notes)?.split('\n'),
          };
          final merged = survivor.copyWith(
            notes: Value(notes.isEmpty ? null : notes.join('\n')),
            courseId: Value(survivor.courseId ?? old.courseId),
            color: Value(survivor.color ?? old.color),
            reminderMinutes: Value(
              survivor.reminderMinutes ?? old.reminderMinutes,
            ),
            location: Value(room),
            completeness: room == null
                ? survivor.completeness
                : DataCompleteness.complete,
          );
          if (merged != survivor) await write(merged);
        }
        if (old.deletedAtUtcMs == null) {
          await write(old.copyWith(deletedAtUtcMs: Value(stamp)));
        }
        await customStatement(
          'UPDATE exam_identity_aliases SET processed_revision = ? WHERE old_id = ?',
          [byId[old.id]!.revision, old.id],
        );
      }

      for (final alias in aliases) {
        await merge(alias);
      }
      final newGroups = _newAliases(
        byId.values.where((row) => !survivorIds.containsKey(row.id)),
      );
      for (final alias in newGroups) {
        await customStatement(
          'INSERT INTO exam_identity_aliases VALUES (?, ?, ?, ?, ?)',
          [
            alias.oldId,
            alias.survivorId,
            alias.sourceKey,
            alias.observedShape,
            0,
          ],
        );
        survivorIds[alias.oldId] = alias.survivorId;
        await merge(alias);
      }
    });
  }

  Future<List<ItemRow>> _exams() =>
      (select(localItems)..where(
            (row) =>
                row.kind.equalsValue(ItemKind.exam) &
                row.source.equalsValue(ItemSource.official) &
                row.sourceRecordId.like('$officialExamPrefix%'),
          ))
          .get();
}

Iterable<_ExamAlias> _newAliases(Iterable<ItemRow> rows) sync* {
  final groups = <String, List<ItemRow>>{};
  for (final row in rows) {
    if (row.deletedAtUtcMs != null || row.sourceRecordId == null) continue;
    (groups[row.sourceRecordId!] ??= []).add(row);
  }
  for (final group in groups.entries) {
    final candidates = group.value;
    if (candidates.length < 2 ||
        candidates.any(
          (a) => candidates.any(
            (b) => !_sameExam(a, b) || !_compatiblePersonal(a, b),
          ),
        )) {
      continue;
    }
    candidates.sort((a, b) {
      final aStable = a.id.startsWith(stableExamIdPrefix);
      final bStable = b.id.startsWith(stableExamIdPrefix);
      if (aStable != bStable) return aStable ? -1 : 1;
      return a.id.compareTo(b.id);
    });
    for (final old in candidates.skip(1)) {
      yield (
        oldId: old.id,
        survivorId: candidates.first.id,
        sourceKey: group.key,
        observedShape: _shape(old),
        processedRevision: 0,
      );
    }
  }
}

bool _sameExam(ItemRow a, ItemRow b) =>
    a.title == b.title &&
    a.civilDate == b.civilDate &&
    a.precision == TimePrecision.minute &&
    a.precision == b.precision &&
    a.startsAtUtcMs != null &&
    a.startsAtUtcMs == b.startsAtUtcMs &&
    a.endsAtUtcMs != null &&
    a.endsAtUtcMs == b.endsAtUtcMs &&
    _compatible(_known(a.location), _known(b.location)) &&
    a.endCivilDate == b.endCivilDate &&
    a.allDay == b.allDay &&
    a.repeat == null &&
    b.repeat == null;

bool _compatiblePersonal(ItemRow a, ItemRow b) =>
    _compatible(a.courseId, b.courseId) &&
    _compatible(a.reminderMinutes, b.reminderMinutes) &&
    _compatible(a.color, b.color);

String _shape(ItemRow row) => jsonEncode([
  row.title,
  row.civilDate,
  row.precision.name,
  row.startsAtUtcMs,
  row.endsAtUtcMs,
  _known(row.location),
  row.endCivilDate,
  row.allDay,
  row.repeat?.name,
]);

bool _compatible(Object? a, Object? b) => a == null || b == null || a == b;

String? _known(String? value) =>
    value == null || value.trim().isEmpty ? null : value.trim();
