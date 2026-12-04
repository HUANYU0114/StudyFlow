import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/academic.dart';
import '../domain/demo_identity.dart';
import '../domain/input_history.dart';
import '../domain/local_item.dart';
import 'local_database.dart';

typedef InputSample = ({InputKind kind, String? text, String? campus});

class InputHistoryRepository {
  const InputHistoryRepository(this.database);
  final StudyFlowDatabase database;
  static const _id = 'input-history-v1';

  Future<AcademicRow?> _row() => (database.select(
    database.academicRecords,
  )..where((row) => row.id.equals(_id))).getSingleOrNull();

  Future<InputHistory> read() async {
    final row = await _row();
    return row == null ? _legacy() : _decode(row);
  }

  Future<void> initialize() async {
    if (await _row() == null) await _write(await _legacy(), null);
  }

  InputHistory _decode(AcademicRow row) =>
      InputHistory.fromJson(jsonDecode(row.payload) as Map<String, dynamic>);

  Future<InputHistory> _legacy() async {
    final observations = <InputCandidate>[];
    final academic =
        await (database.select(database.academicRecords)..where(
              (row) =>
                  row.deletedAt.isNull() &
                  row.id.like('$demoPrefix%').not() &
                  (row.kind.equalsValue(AcademicKind.course) |
                      row.kind.equalsValue(AcademicKind.pattern)),
            ))
            .get();
    final courses = <String, CourseDetails>{};
    for (final row in academic.where(
      (row) => row.kind == AcademicKind.course,
    )) {
      final course = CourseDetails.fromJson(
        jsonDecode(row.payload) as Map<String, dynamic>,
      );
      courses[row.id] = course;
      observations.addAll(_observations(courseSamples(course), row.updatedAt));
    }
    for (final row in academic.where(
      (row) => row.kind == AcademicKind.pattern,
    )) {
      final course = courses[row.parentId];
      if (course == null) continue;
      final pattern =
          AcademicData.fromJson(
                row.kind,
                jsonDecode(row.payload) as Map<String, dynamic>,
              )
              as CoursePattern;
      observations.addAll(
        _observations(patternSamples(pattern, course), row.updatedAt),
      );
    }
    final local =
        await (database.select(database.localItems)..where(
              (row) =>
                  row.deletedAtUtcMs.isNull() &
                  row.id.like('$demoPrefix%').not() &
                  (row.kind.equalsValue(ItemKind.exam) |
                      row.kind.equalsValue(ItemKind.schedule)) &
                  row.location.isNotNull(),
            ))
            .get();
    for (final row in local) {
      observations.addAll(
        _observations([
          (
            kind: InputKind.location,
            text: row.location,
            campus: courses[row.courseId]?.campus,
          ),
        ], row.updatedAtUtcMs),
      );
    }
    return InputHistory(candidates: _merge(const [], observations));
  }

  static List<InputSample> courseSamples(CourseDetails course) => [
    (kind: InputKind.course, text: course.name, campus: null),
    (kind: InputKind.teacher, text: course.teacher, campus: null),
    (kind: InputKind.location, text: course.location, campus: course.campus),
  ];

  static List<InputSample> patternSamples(
    CoursePattern pattern,
    CourseDetails course,
  ) => [
    (kind: InputKind.teacher, text: pattern.teacher, campus: null),
    (
      kind: InputKind.location,
      text: pattern.location,
      campus: pattern.campus ?? course.campus,
    ),
  ];

  static List<InputCandidate> _observations(
    Iterable<InputSample> samples,
    int stamp,
  ) => [
    for (final sample in samples)
      if (sample.text?.trim() case final text?
          when normalizedInput(text).isNotEmpty)
        InputCandidate(
          sample.kind,
          text,
          sample.kind == InputKind.location ? campusKey(sample.campus) : null,
          1,
          stamp,
        ),
  ];

  static List<InputCandidate> _merge(
    Iterable<InputCandidate> previous,
    Iterable<InputCandidate> observations,
  ) {
    final entries = {for (final entry in previous) entry.key: entry};
    for (final entry in observations) {
      final old = entries[entry.key];
      final name = old != null && old.lastUsed > entry.lastUsed
          ? old.text
          : entry.text;
      entries[entry.key] = InputCandidate(
        entry.kind,
        name,
        entry.campus,
        (old?.uses ?? 0) + entry.uses,
        old != null && old.lastUsed > entry.lastUsed
            ? old.lastUsed
            : entry.lastUsed,
      );
    }
    final result = entries.values.toList()
      ..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    return result.take(600).toList();
  }

  Future<void> remember(
    Iterable<InputSample> samples,
    int stamp, {
    String? itemId,
    String? itemCampus,
  }) {
    final adds = _observations(samples, stamp);
    if (adds.isEmpty && itemId == null) return Future.value();
    return database.transaction(() async {
      final row = await _row();
      final current = row == null ? await _legacy() : _decode(row);
      final campuses = {...current.itemCampuses};
      if (itemId != null) {
        final key = campusKey(itemCampus);
        if (key == null) {
          campuses.remove(itemId);
        } else {
          campuses[itemId] = key;
        }
      }
      await _write(
        InputHistory(
          candidates: _merge(current.candidates, adds),
          itemCampuses: campuses,
        ),
        row,
      );
    });
  }

  Future<void> remove(InputCandidate candidate) =>
      database.transaction(() async {
        final row = await _row();
        final current = row == null ? await _legacy() : _decode(row);
        await _write(
          InputHistory(
            candidates: current.candidates
                .where((entry) => entry.key != candidate.key)
                .toList(),
            itemCampuses: current.itemCampuses,
          ),
          row,
        );
      });

  Future<void> _write(InputHistory history, AcademicRow? row) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await database
        .into(database.academicRecords)
        .insertOnConflictUpdate(
          AcademicRow(
            id: _id,
            kind: AcademicKind.inputHistory,
            source: ItemSource.manual,
            payload: jsonEncode(history.toJson()),
            createdAt: row?.createdAt ?? now,
            updatedAt: now,
            revision: (row?.revision ?? 0) + 1,
          ),
        );
  }
}
