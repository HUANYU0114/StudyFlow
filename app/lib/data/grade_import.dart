import 'dart:convert';

import '../domain/academic.dart';
import '../domain/jwxt/jwxt_parser.dart' as jwxt;
import 'academic_repository.dart';

class GradeImportPreview {
  const GradeImportPreview._(
    this.changes,
    this.gpa,
    this.held,
    this.skipped,
    this.received,
    this.added,
    this.updated,
    this.unchanged,
    this._state,
    this._partial,
  );
  final List<ImportedGradeSheet> changes;
  final double? gpa;
  final int held;
  final int skipped;
  final int received;
  final int added;
  final int updated;
  final int unchanged;
  final String _state;
  final bool _partial;

  bool get canImport => changes.isNotEmpty || gpa != null;
}

class GradeImportService {
  const GradeImportService(this.repository);
  final AcademicRepository repository;

  Future<GradeImportPreview> preview({
    String? grades,
    String? gpa,
    String? source,
    Map<String, String> termLabels = const {},
    bool partial = false,
  }) async {
    final snapshot = await repository.read();
    final parsed = grades == null
        ? null
        : jwxt.parseGradeSheets(jwxt.RawPayload(body: grades));
    final parsedGpa = gpa == null
        ? null
        : jwxt.parseOfficialGpa(jwxt.RawPayload(body: gpa));
    if ((parsed != null && !parsed.ok) ||
        (parsedGpa != null && !parsedGpa.ok)) {
      throw const FormatException('无法识别成绩或官方 GPA 响应。已有结果已保留。');
    }

    final changes = <ImportedGradeSheet>[];
    var held = 0;
    var skipped = parsed?.report.errors.length ?? 0;
    var added = 0;
    var updated = 0;
    var unchanged = 0;
    final byTerm = <String, List<jwxt.ParsedGrade>>{};
    for (final sheet in parsed?.value?.sheets ?? const <jwxt.GradeSheet>[]) {
      if (sheet.grades.isEmpty) continue;
      final key = RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(sheet.termId)
          ? sheet.termId
          : jwxt.unclassifiedGradeTerm;
      byTerm.putIfAbsent(key, () => []).addAll(sheet.grades);
    }
    for (final entry in byTerm.entries) {
      final termKey = entry.key;
      final prior = snapshot
          .of<ImportedGradeSheet>()
          .where((record) => record.data.termKey == termKey)
          .firstOrNull
          ?.data;
      final existing = prior?.rows ?? const [];
      final old = _group(existing);
      final incoming = _group(
        entry.value.map((row) => _normalize(row, termKey, source)),
      );
      final merged = <Map<String, Object?>>[];
      for (final key in {...old.keys, ...incoming.keys}.toList()..sort()) {
        final previous = old[key] ?? const [];
        final next = incoming[key] ?? const [];
        final result = _mergeGroup(previous, next, partial: partial);
        if (result.held) held++;
        added += result.added;
        updated += result.updated;
        unchanged += result.unchanged;
        merged.addAll(result.rows);
      }
      final label = termLabels[termKey] ?? prior?.termLabel;
      if (jsonEncode(merged) != jsonEncode(existing) ||
          label != prior?.termLabel) {
        changes.add(ImportedGradeSheet(termKey, merged, termLabel: label));
      }
    }

    final official = parsedGpa?.value;
    final value = official?.value;
    final oldGpa = snapshot.of<ImportedOfficialGpa>().firstOrNull?.data.value;
    final changedGpa =
        official?.trusted == true &&
            value != null &&
            value.isFinite &&
            value != oldGpa
        ? value
        : null;
    if (parsedGpa != null && official?.trusted != true) skipped++;
    return GradeImportPreview._(
      List.unmodifiable(changes),
      changedGpa,
      held,
      skipped,
      byTerm.values.fold(0, (count, rows) => count + rows.length),
      added,
      updated,
      unchanged,
      _state(snapshot),
      partial,
    );
  }

  Future<void> apply(GradeImportPreview plan) =>
      repository.database.transaction(() async {
        if (_state(await repository.read()) != plan._state) {
          throw const FormatException('成绩预览期间数据已变化，请重新预览。');
        }
        await repository.saveImportedGrades(
          plan.changes,
          plan.gpa,
          partial: plan._partial,
        );
      });

  ({
    List<Map<String, Object?>> rows,
    bool held,
    int added,
    int updated,
    int unchanged,
  })
  _mergeGroup(
    List<Map<String, Object?>> previous,
    List<Map<String, Object?>> incoming, {
    required bool partial,
  }) {
    final rows = previous.toList();
    var held = false;
    var added = 0;
    final updated = <int>{};
    var unchanged = 0;
    final matched = <int>{};
    final ambiguous = <Map<String, Object?>>[];
    for (final candidate in incoming) {
      final exact = rows.indexWhere(
        (row) =>
            _matchesLegacy(row, candidate) && _matchesLegacy(candidate, row),
      );
      if (exact >= 0) {
        matched.add(exact);
        if (candidate['source'] == 'official' &&
            rows[exact]['source'] != 'official') {
          rows[exact] = {...rows[exact], 'source': 'official'};
          updated.add(exact);
        } else {
          unchanged++;
        }
        continue;
      }
      final id = candidate['attemptId'];
      final matches = [
        for (var index = 0; index < previous.length; index++)
          if (id != null && previous[index]['attemptId'] == id ||
              !matched.contains(index) &&
                  previous[index]['attemptId'] == null &&
                  _matchesLegacy(previous[index], candidate))
            index,
      ];
      if (matches.length == 1) {
        matched.add(matches.single);
        if (!partial) {
          rows[matches.single] = candidate;
          updated.add(matches.single);
        } else {
          unchanged++;
        }
      } else if (matches.isNotEmpty) {
        held = true;
      } else if (id != null &&
              previous.every((row) => row['attemptId'] != null) ||
          previous.isEmpty) {
        // A repeated official ID in one response is the same attempt.
        if (id == null || !rows.any((row) => row['attemptId'] == id)) {
          rows.add(candidate);
          added++;
        }
      } else {
        ambiguous.add(candidate);
      }
    }
    // A full response that contains every prior attempt can introduce additional
    // attempts without requiring an official attempt identifier for each one.
    if (!partial && matched.length == previous.length) {
      rows.addAll(ambiguous);
      added += ambiguous.length;
    } else if (ambiguous.isNotEmpty) {
      held = true;
    }
    rows.sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
    return (
      rows: rows,
      held: held,
      added: added,
      updated: updated.length,
      unchanged: unchanged,
    );
  }

  bool _matchesLegacy(Map<String, Object?> old, Map<String, Object?> next) =>
      old.entries.every(
        (entry) =>
            entry.key == 'source' ||
            jsonEncode(entry.value) == jsonEncode(next[entry.key]),
      );

  Map<String, List<Map<String, Object?>>> _group(
    Iterable<Map<String, Object?>> rows,
  ) {
    final groups = <String, List<Map<String, Object?>>>{};
    for (final row in rows) {
      groups.putIfAbsent(row['key']! as String, () => []).add(row);
    }
    for (final group in groups.values) {
      group.sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
    }
    return groups;
  }

  Map<String, Object?> _normalize(
    jwxt.ParsedGrade row,
    String termKey,
    String? source,
  ) {
    final recordId = row.raw['recordId'] ?? row.raw['id'];
    final lessonId = row.raw['lessonId'];
    return {
      'key': jwxt.gradeSourceId(
        termId: termKey,
        name: row.name,
        courseId: row.courseId,
      ),
      'name': row.name,
      'courseId': row.courseId,
      if (row.courseCode != null) 'courseCode': row.courseCode,
      if (recordId != null)
        'attemptId': 'grade:$recordId'
      else if (lessonId != null)
        'attemptId': 'lesson:$lessonId',
      if (row.raw['attemptType'] case final String type) 'attemptType': type,
      'credits': _finite(row.credits),
      'points': _finite(row.gpa),
      'score': row.scoreText,
      'numeric': _finite(row.scoreNumeric),
      'adopted': row.adopted,
      'source': ?source,
      if (row.raw['countsTowardGpa'] case final bool counts)
        'countsTowardGpa': counts,
      if (row.detailText != null) 'detail': row.detailText,
      'components': [
        for (final entry in row.components)
          {
            'label': entry.label,
            'value': entry.rawValue,
            'percent': _finite(entry.weightPercent),
          },
      ],
    };
  }

  double? _finite(double? value) => value?.isFinite == true ? value : null;

  String _state(AcademicSnapshot snapshot) => jsonEncode([
    for (final row
        in snapshot.records.values
            .where(
              (row) =>
                  row.data is ImportedGradeSheet ||
                  row.data is ImportedOfficialGpa,
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id)))
      [row.id, row.revision, row.deletedAt],
  ]);
}

({double? average, int used, int total}) gradeAverage(
  Iterable<Map<String, Object?>> rows,
) {
  var weighted = 0.0;
  var credits = 0.0;
  var used = 0;
  var total = 0;
  for (final row in rows) {
    total++;
    final credit = row['credits'];
    final score = row['numeric'];
    if (row['adopted'] == true && credit is num && credit > 0 && score is num) {
      weighted += credit * score;
      credits += credit;
      used++;
    }
  }
  return (
    average: credits > 0 ? weighted / credits : null,
    used: used,
    total: total,
  );
}
