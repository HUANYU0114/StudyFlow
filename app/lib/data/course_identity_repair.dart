import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/academic.dart';
import '../domain/course_identity.dart';
import 'academic_repository.dart';
import 'local_database.dart';

extension CourseIdentityRepair on StudyFlowDatabase {
  Future<void> backupCourseIdentityRepair() async {
    final repository = AcademicRepository(this);
    if (_repairableIdentities(await repository.read()).isEmpty) return;
    await backupBeforeIdentityRepair('course');
  }

  Future<void> repairCourseIdentities() async {
    if (schemaVersion < 7) return;
    final repository = AcademicRepository(this);
    await transaction(() async {
      final snapshot = await repository.read();
      final replacements = _repairableIdentities(snapshot);
      final aliases = {
        for (final row in await customSelect(
          'SELECT old_id, survivor_id FROM course_identity_aliases',
        ).get())
          row.read<String>('old_id'): row.read<String>('survivor_id'),
        ...replacements,
      };
      if (aliases.isEmpty) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final rows = {
        for (final row in await select(academicRecords).get()) row.id: row,
      };
      for (final entry in replacements.entries) {
        await customStatement(
          'INSERT OR IGNORE INTO course_identity_aliases VALUES (?, ?)',
          [entry.key, entry.value],
        );
      }
      String? resolve(String? id) {
        final target = aliases[id];
        return rows[target] != null && rows[target]!.deletedAt == null
            ? target
            : id;
      }

      Future<void> write(AcademicRow row) async {
        final updated = row.copyWith(
          updatedAt: now,
          revision: row.revision + 1,
        );
        await update(academicRecords).replace(updated);
        rows[row.id] = updated;
      }

      for (final row in rows.values.toList()) {
        final target = rows[resolve(row.id)];
        if (row.deletedAt != null || target == null || target.id == row.id) {
          continue;
        }
        if (row.kind == AcademicKind.course) {
          final payload = _json(target);
          final legacy = _json(row);
          for (final field in [
            'teacher',
            'credits',
            'campus',
            'location',
            'color',
          ]) {
            payload[field] ??= legacy[field];
          }
          payload['notes'] = _joinNotes(payload['notes'], legacy['notes']);
          if (legacy['online'] == true) payload['online'] = true;
          if (jsonEncode(payload) != target.payload) {
            await write(target.copyWith(payload: jsonEncode(payload)));
          }
        } else if (row.kind == AcademicKind.pattern) {
          final payload = _json(target);
          payload['notes'] = _joinNotes(payload['notes'], _json(row)['notes']);
          if (jsonEncode(payload) != target.payload) {
            await write(target.copyWith(payload: jsonEncode(payload)));
          }
        }
        await write(row.copyWith(deletedAt: Value(now)));
      }
      for (final row in rows.values.toList()) {
        if (row.deletedAt != null) continue;
        final parent = resolve(row.parentId);
        final payload = _json(row);
        if (row.kind == AcademicKind.courseOverlay && parent != row.parentId) {
          payload['baseRevision'] = rows[parent]!.revision;
        } else if (row.kind == AcademicKind.adjustment) {
          payload['baseCourseId'] = resolve(payload['baseCourseId'] as String?);
          if (parent != row.parentId) {
            final scope = payload['scope'] as Map<String, dynamic>;
            final key = scope['instanceKey'] as String?;
            if (key != null && key.startsWith('${row.parentId}/')) {
              scope['instanceKey'] =
                  '$parent${key.substring(row.parentId!.length)}';
            }
            payload['baseRevision'] = rows[parent]!.revision;
          }
        } else if (row.kind == AcademicKind.predictionPlan) {
          for (final entry in payload['courses'] as List) {
            final course = entry as Map<String, dynamic>;
            course['courseRecordId'] = resolve(
              course['courseRecordId'] as String?,
            );
          }
        }
        final text = jsonEncode(payload);
        if (parent != row.parentId || text != row.payload) {
          await write(row.copyWith(parentId: Value(parent), payload: text));
        }
      }
      for (final item in await select(localItems).get()) {
        final course = resolve(item.courseId);
        if (course == item.courseId) continue;
        await update(localItems).replace(
          item.copyWith(
            courseId: Value(course),
            updatedAtUtcMs: now,
            revision: item.revision + 1,
          ),
        );
      }
    });
  }
}

Map<String, dynamic> _json(AcademicRow row) =>
    jsonDecode(row.payload) as Map<String, dynamic>;

String? _joinNotes(Object? first, Object? second) {
  final notes = {
    if (first is String)
      ...first.split('\n').where((line) => line.trim().isNotEmpty),
    if (second is String)
      ...second.split('\n').where((line) => line.trim().isNotEmpty),
  };
  return notes.isEmpty ? null : notes.join('\n');
}

Map<String, String> _repairableIdentities(AcademicSnapshot snapshot) {
  final aliases = coveredCourseIdentities(snapshot);
  final blocked = <String>{};
  final overlays = snapshot.of<CourseOverlay>().toList();
  for (final overlay in overlays) {
    final target = aliases[overlay.parentId];
    if (target != null && overlays.any((row) => row.parentId == target)) {
      blocked.add(overlay.parentId!);
    }
  }
  for (final adjustment in snapshot.of<CourseAdjustment>()) {
    final former = snapshot.read<CoursePattern>(adjustment.parentId);
    final kept = snapshot.read<CoursePattern>(aliases[adjustment.parentId]);
    if (former == null || kept == null) continue;
    final old = former.data;
    final current = kept.data;
    // Moving a correction to a different-sized block can change its intent.
    if (old.time.first != current.time.first ||
        old.time.last != current.time.last ||
        (adjustment.data.scope.kind != ScopeKind.single &&
            jsonEncode(old.weeks?.toJson()) !=
                jsonEncode(current.weeks?.toJson()))) {
      blocked.add(former.id);
      if (aliases.containsKey(former.parentId)) blocked.add(former.parentId!);
    }
  }
  aliases.removeWhere((old, _) {
    final parent = snapshot.read<CoursePattern>(old)?.parentId;
    return blocked.contains(old) || blocked.contains(parent);
  });
  return aliases;
}
