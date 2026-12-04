import 'academic.dart';
import 'jwxt/jwxt_parser.dart';
import 'local_item.dart';

final _courseSource = RegExp(r'^(jwxt:[^:]+:c:)([^:]+)$');
final _classSource = RegExp(r':x:([^:#]+)');

/// Compare a room label to its shorter form without equating different rooms
/// in different named buildings that happen to have the same room number.
bool sameOfficialLocation(String? a, String? b) {
  final left = officialRoomKey(a);
  final right = officialRoomKey(b);
  if (left == null || right == null) return false;
  if (left == right) return true;
  final small = nullIfBlank(left.length < right.length ? a : b)!;
  final large = nullIfBlank(left.length < right.length ? b : a)!;
  return large.toLowerCase().endsWith(' ${small.toLowerCase()}');
}

/// Narrow repair for historical source identities demonstrably covered by a
/// single richer school timetable. Values are surviving local row IDs.
Map<String, String> coveredCourseIdentities(AcademicSnapshot snapshot) {
  final result = <String, String>{};
  for (final term in snapshot.of<AcademicTerm>()) {
    final courses = snapshot
        .of<CourseDetails>(termId: term.id)
        .where((row) => row.source == ItemSource.official)
        .toList();
    for (final course in courses) {
      result.addAll(_coveredInstructorWindows(snapshot, course));
      final patterns = snapshot
          .of<CoursePattern>(parentId: course.id)
          .where((row) => row.source == ItemSource.official);
      final dom = patterns.where((row) => domSequence(row.data) != null);
      final verified = patterns.where(
        (row) => domSequence(row.data) == null && !result.containsKey(row.id),
      );
      for (final row in verified) {
        final fragments = dom
            .where(
              (old) => coversDomFragment(row.data, _classKey(row), old.data),
            )
            .toList();
        if (fragments.map((row) => domSequence(row.data)).toSet().length != 1 ||
            !coversPeriodFragments(
              row.data,
              fragments.map((row) => row.data),
            )) {
          continue;
        }
        for (final old in fragments) {
          if (verified
                  .where(
                    (target) => coversDomFragment(
                      target.data,
                      _classKey(target),
                      old.data,
                    ),
                  )
                  .length ==
              1) {
            result[old.id] = row.id;
          }
        }
      }
    }
    for (final course in courses) {
      final source = _courseSource.firstMatch(course.sourceId ?? '');
      if (source == null || course.data.officialInfo['verifiedCode'] != null) {
        continue;
      }
      final code = source[2]!;
      final base = officialCourseCode(code);
      if (base == code || course.data.code?.toUpperCase() != code) continue;
      final sameBase = courses.where((other) {
        final key = _courseSource.firstMatch(other.sourceId ?? '');
        return key != null &&
            key[1] == source[1] &&
            officialCourseCode(key[2]!) == base;
      }).toList();
      // Two legacy sequences are positive evidence of distinct classes.
      if (sameBase.length != 2) continue;
      final target = sameBase.singleWhere((other) => other.id != course.id);
      if (target.sourceId != '${source[1]}$base' ||
          target.data.officialCodeKey != base ||
          officialCourseNameKey(course.data.name) !=
              officialCourseNameKey(target.data.name) ||
          !_compatibleCampus(course.data.campus, target.data.campus)) {
        continue;
      }
      final old = snapshot
          .of<CoursePattern>(parentId: course.id)
          .where((row) => row.source == ItemSource.official);
      final current = snapshot
          .of<CoursePattern>(parentId: target.id)
          .where(
            (row) =>
                row.source == ItemSource.official &&
                !result.containsKey(row.id),
          );
      if (old.isEmpty || current.isEmpty) continue;
      final matches = <String, String>{};
      for (final pattern in old) {
        final candidates = current.where((other) {
          final teachingClass = _classKey(other);
          return (teachingClass == null || teachingClass == code) &&
              (_classKey(pattern) == null || _classKey(pattern) == code) &&
              _covers(other.data, pattern.data) &&
              _compatibleCampus(other.data.campus, pattern.data.campus) &&
              (nullIfBlank(pattern.data.location) == null ||
                  sameOfficialLocation(
                    other.data.location,
                    pattern.data.location,
                  )) &&
              (nullIfBlank(pattern.data.teacher) == null ||
                  identityNorm(other.data.teacher ?? '') ==
                      identityNorm(pattern.data.teacher!));
        }).toList();
        if (candidates.length == 1) matches[pattern.id] = candidates.single.id;
      }
      if (matches.length != old.length) continue;
      // A split block may be an alias only when the legacy fragments collectively
      // cover the official block, including every legacy week.
      final uncovered = matches.values.toSet().any((id) {
        final full = snapshot.read<CoursePattern>(id)!.data;
        return !coversPeriodFragments(
          full,
          old.where((row) => matches[row.id] == id).map((row) => row.data),
        );
      });
      if (uncovered) continue;
      result[course.id] = target.id;
      result.addAll(matches);
    }
  }
  return result;
}

/// The fallback parser stores the same sequence-bearing DOM token twice.
String? domSequence(CoursePattern pattern) {
  final raw = nullIfBlank(pattern.rawCourseCode)?.toUpperCase();
  return raw != null &&
          pattern.lessonCode?.toUpperCase() == raw &&
          officialCourseCode(raw) != raw
      ? raw
      : null;
}

bool coversDomFragment(
  CoursePattern full,
  String? classKey,
  CoursePattern old,
) {
  final sequence = domSequence(old);
  return sequence != null &&
      (classKey == null || classKey.toUpperCase() == sequence) &&
      _covers(full, old) &&
      _compatibleCampus(full.campus, old.campus) &&
      (nullIfBlank(old.location) == null ||
          sameOfficialLocation(full.location, old.location));
}

bool coversPeriodFragments(
  CoursePattern full,
  Iterable<CoursePattern> fragments,
) {
  final weeks = fragments.expand(_weeks).toSet();
  for (final week in weeks) {
    for (var unit = full.time.first!; unit <= full.time.last!; unit++) {
      if (!fragments.any(
        (row) =>
            row.weeks!.contains(week) &&
            row.time.first! <= unit &&
            row.time.last! >= unit,
      )) {
        return false;
      }
    }
  }
  return weeks.isNotEmpty;
}

Map<String, String> _coveredInstructorWindows(
  AcademicSnapshot snapshot,
  AcademicRecord<CourseDetails> course,
) {
  final result = <String, String>{};
  if (course.data.officialCodeKey == null ||
      course.sourceId == null ||
      !_courseSource.hasMatch(course.sourceId!)) {
    return result;
  }
  final patterns = snapshot
      .of<CoursePattern>(parentId: course.id)
      .where((row) => row.source == ItemSource.official)
      .toList();
  for (final row in patterns) {
    if (_classKey(row) != null || _teachers(row.data).length != 1) continue;
    final matches = patterns
        .where(
          (other) =>
              other.id != row.id &&
              _classKey(other) == null &&
              isCoveredInstructorWindow(other.data, row.data),
        )
        .toList();
    if (matches.length == 1) result[row.id] = matches.single.id;
  }
  return result;
}

/// The captured full roster reaches the 30-name cap. Only strictly narrower
/// individual windows at the exact same place and time qualify.
bool isCoveredInstructorWindow(CoursePattern full, CoursePattern old) =>
    _teachers(full).length == 30 &&
    _teachers(old).length == 1 &&
    full.time.first == old.time.first &&
    full.time.last == old.time.last &&
    _covers(full, old) &&
    _weeks(full).length > _weeks(old).length &&
    nullIfBlank(old.location) != null &&
    officialRoomKey(full.location) == officialRoomKey(old.location) &&
    campusKey(full.campus) == campusKey(old.campus);

String? _classKey(AcademicRecord<CoursePattern> record) =>
    (_classSource.firstMatch(record.sourceId ?? '')?[1] ??
            record.data.lessonCode)
        ?.toUpperCase();

Set<String> _teachers(CoursePattern record) => (record.teacher ?? '')
    .split('、')
    .map(identityNorm)
    .where((s) => s.isNotEmpty)
    .toSet();

Iterable<int> _weeks(CoursePattern row) sync* {
  final weeks = row.weeks;
  if (weeks == null) return;
  for (var week = weeks.first; week <= weeks.last; week++) {
    if (weeks.contains(week)) yield week;
  }
}

bool _covers(CoursePattern full, CoursePattern old) =>
    full.weekday != null &&
    full.weekday == old.weekday &&
    full.time.kind == LessonTimeKind.periods &&
    old.time.kind == LessonTimeKind.periods &&
    full.time.first! <= old.time.first! &&
    full.time.last! >= old.time.last! &&
    full.weeks != null &&
    old.weeks != null &&
    _weeks(old).isNotEmpty &&
    _weeks(old).every(full.weeks!.contains);

bool _compatibleCampus(String? a, String? b) {
  final left = campusKey(a);
  final right = campusKey(b);
  return left == null || right == null || left == right;
}
