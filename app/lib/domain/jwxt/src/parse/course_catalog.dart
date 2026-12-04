import 'dart:convert';

import '../core/payload.dart';
import '../core/text.dart';

typedef CatalogCourse = ({
  String code,
  String name,
  double? credits,
  String? campus,
  String? teacher,
  bool online,
  Map<String, String> info,
});

/// The catalogue is scoped by each lesson's own semester. Empty, partial and
/// conflicting responses never imply withdrawal.
Map<String, CatalogCourse> parseCourseCatalog(
  RawPayload payload,
  String termId,
) {
  if (classifyPayload(payload) != SourceStatus.ok) return const {};
  final Object? decoded;
  try {
    decoded = jsonDecode(payload.body);
  } on FormatException {
    return const {};
  }
  var object = _map(decoded);
  for (var level = 0; level < 4 && object['lessons'] is! List; level++) {
    object = _map(object['data']);
  }
  if (object['lessons'] case final List rows when rows.length <= 1000) {
    final entries = <String, CatalogCourse>{};
    final conflicts = <String>{};
    for (final value in rows) {
      final row = _map(value);
      if (_map(row['semester'])['id']?.toString() != termId) continue;
      final course = _map(row['course']);
      final rawCode = _label(course['code']) ?? _label(row['code']);
      final name = _label(course['nameZh']) ?? _label(row['nameZh']);
      if (rawCode == null || name == null) continue;
      final code =
          _label(course['code'])?.toUpperCase() ?? officialCourseCode(rawCode);
      final campus = _map(row['campus']);
      final campusName = _label(campus);
      final number = course['credits'];
      final credits = number is num && number.isFinite && number >= 0
          ? number.toDouble()
          : null;
      final compulsory = switch (row['compulsorys']) {
        true || '必修' => '必修',
        false || '选修' => '选修',
        _ => null,
      };
      final school = _label(
        course['mngtDepartment'] ??
            course['department'] ??
            row['openDepartment'],
      );
      final online =
          course['online'] == true || _label(course['platformLink']) != null;
      final startKnown =
          row['hasScheduleStartWeek'] == true ||
          !row.containsKey('hasScheduleStartWeek') &&
              row.containsKey('scheduleStartWeek');
      final facts = <String, String>{
        'catalogName': name,
        'verifiedCode': code,
        if (credits != null) 'catalogCredits': credits.toString(),
        'catalogCampus': ?campusName,
        'rawCode': rawCode,
        'campusCode': ?_label(campus['code']),
        'category': ?_label(course['courseType'] ?? row['courseType']),
        'property': ?_label(course['courseProperty']),
        'requirement': ?compulsory,
        'department': ?school,
        'examMode': ?_label(row['examMode']),
        if (startKnown)
          'fixedSchedule': row['scheduleStartWeek'] == null ? 'no' : 'yes',
      };
      final next = (
        code: code,
        name: name,
        credits: credits,
        campus: campusName,
        teacher: _label(row['teacherAssignmentStr']),
        online: online,
        info: facts,
      );
      final old = entries[code];
      if (old != null &&
          (officialCourseNameKey(old.name) != officialCourseNameKey(name) ||
              (old.credits != null &&
                  credits != null &&
                  old.credits != credits))) {
        conflicts.add(code);
        continue;
      }
      entries[code] = old == null
          ? next
          : (
              code: code,
              name: old.name,
              credits: old.credits ?? credits,
              campus: old.campus ?? campusName,
              teacher: old.teacher ?? next.teacher,
              online: old.online || online,
              info: {...facts, ...old.info},
            );
    }
    entries.removeWhere((code, _) => conflicts.contains(code));
    return entries;
  }
  return const {};
}

Map _map(Object? value) => value is Map ? value : const {};

String? _label(Object? value) {
  final text = value is Map ? value['nameZh'] ?? value['name'] : value;
  return text is String && text.length <= 250 ? nullIfBlank(text) : null;
}
