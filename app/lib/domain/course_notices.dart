import 'academic.dart';
import 'academic_projection.dart';
import 'business_notice.dart';
import 'demo_identity.dart';
import 'item_timing.dart';

enum CourseChangeNotice {
  rescheduled('调课', '发现调课即时通知'),
  cancelled('停课', '停课通知'),
  venue('上课地点更新', '教室变化通知');

  const CourseChangeNotice(this.prefix, this.label);
  final String prefix;
  final String label;

  bool matches(BusinessNotice notice) =>
      notice.kind == NoticeKind.course &&
      (notice.title == prefix || notice.title.startsWith('$prefix · '));
}

List<BusinessNotice> courseChanges({
  required AcademicSnapshot before,
  required AcademicSnapshot after,
  required String? termId,
  required DateTime now,
  String? patternId,
  bool explicitCancellation = false,
  bool explicitSupplement = false,
}) {
  if (termId == null ||
      isDemoRecord(termId) ||
      before.read<AcademicTerm>(termId) == null) {
    return const [];
  }
  final today = civilDay(now);
  final range = DayRange(today, shiftDay(today, 21));
  Iterable<EffectiveLesson> lessons(AcademicSnapshot snapshot) =>
      CourseProjection(snapshot)
          .query(range, termId: termId)
          .where(
            (entry) =>
                !isDemoRecord(entry.courseId) &&
                (patternId == null || entry.patternId == patternId),
          );
  final old = {for (final entry in lessons(before)) entry.key: entry};
  final current = {for (final entry in lessons(after)) entry.key: entry};
  List<BusinessNotice> changes = [];
  for (final id in {...old.keys, ...current.keys}) {
    final prior = old[id];
    final next = current[id];
    final entry = next ?? prior!;
    final oldVenue = prior?.displayLocation;
    final newVenue = next?.displayLocation;
    final type = switch ((prior, next)) {
      (null, _) when explicitSupplement => '补课或恢复上课',
      (_, null) when explicitCancellation =>
        CourseChangeNotice.cancelled.prefix,
      (_, null) || (null, _) => null,
      (_, _)
          when next!.date != prior!.date ||
              next.time.kind != LessonTimeKind.unknown &&
                  (next.time.first != prior.time.first ||
                      next.time.last != prior.time.last) =>
        CourseChangeNotice.rescheduled.prefix,
      (_, _) when newVenue?.trim().isNotEmpty == true && newVenue != oldVenue =>
        CourseChangeNotice.venue.prefix,
      _ => null,
    };
    if (type == null || entry.start?.isBefore(now) == true) continue;
    final course =
        after.read<CourseDetails>(entry.courseId) ??
        before.read<CourseDetails>(entry.courseId);
    final pattern =
        after.read<CoursePattern>(entry.patternId) ??
        before.read<CoursePattern>(entry.patternId);
    final title = '$type · ${entry.name}';
    changes.add(
      BusinessNotice.event(
        kind: NoticeKind.course,
        type: type,
        identity: [
          course?.sourceId ?? entry.courseId,
          pattern?.sourceId ?? entry.patternId,
          civilKey(entry.origin),
        ],
        change: [civilKey(entry.date), entry.time.toJson(), newVenue],
        title: title.length <= 160 ? title : type,
        day: civilKey(entry.date),
        now: now,
      ),
    );
  }
  return changes;
}

typedef CourseMilestone = ({String type, DateTime at, EffectiveLesson lesson});

Iterable<CourseMilestone> courseMilestones(
  AcademicSnapshot academic,
  DateTime now,
  DateTime until, {
  bool courseEnd = false,
  bool firstClass = true,
  bool resumeClass = true,
  int minute = 19 * 60,
}) sync* {
  final query = CourseProjection(academic);
  for (final term in academic.of<AcademicTerm>()) {
    if (isDemoRecord(term.id) ||
        term.data.dates.last.isBefore(civilDay(now)) ||
        term.data.dates.first.isAfter(shiftDay(civilDay(until), 7))) {
      continue;
    }
    final lessons = <(String, String), List<EffectiveLesson>>{};
    for (final lesson in query.query(term.data.dates, termId: term.id)) {
      if (isDemoRecord(lesson.courseId)) continue;
      final course = academic.read<CourseDetails>(lesson.courseId);
      final identity = course?.data.officialCodeKey ?? lesson.courseId;
      lessons.putIfAbsent((identity, term.id), () => []).add(lesson);
    }
    for (final group in lessons.values) {
      final first = group.first;
      final end = group.last.end;
      if (courseEnd &&
          end != null &&
          !end.isBefore(now) &&
          !end.isAfter(until)) {
        yield (type: '结课', at: end, lesson: group.last);
      }
      if (first.start == null) continue;
      final at = _sundayBefore(first.date, minute);
      if (firstClass && !at.isBefore(now) && !at.isAfter(until)) {
        yield (type: '首次上课', at: at, lesson: first);
      }
      if (!resumeClass) continue;

      // Recovery requires two missing weekly occurrences from the actual
      // pattern. Alternate-week schedules and ordinary unscheduled weeks
      // cannot satisfy this check.
      final attended = <({String forLesson, String at})>{};
      for (final lesson in group) {
        attended.add((
          forLesson: lesson.patternId,
          at: civilKey(lesson.origin),
        ));
      }
      final expected = <String, Set<DateTime>>{};
      for (final lesson in group.skip(1)) {
        if (lesson.start == null || !lesson.start!.isAfter(now)) continue;
        final at = _sundayBefore(lesson.date, minute);
        if (at.isBefore(now) || at.isAfter(until)) continue;
        final pattern = academic.read<CoursePattern>(lesson.patternId);
        if (pattern == null) continue;
        final dates = expected.putIfAbsent(
          pattern.id,
          () => pattern.data.dates(term.data).toSet(),
        );
        final previous = shiftDay(lesson.origin, -7);
        final prior = shiftDay(lesson.origin, -14);
        final baseline = shiftDay(lesson.origin, -21);
        if (dates.contains(previous) &&
            dates.contains(prior) &&
            !attended.contains((
              forLesson: pattern.id,
              at: civilKey(previous),
            )) &&
            !attended.contains((forLesson: pattern.id, at: civilKey(prior))) &&
            attended.contains((
              forLesson: pattern.id,
              at: civilKey(baseline),
            )) &&
            !group.any(
              (other) =>
                  other.date.isAfter(prior) && other.date.isBefore(lesson.date),
            )) {
          yield (type: '恢复上课', at: at, lesson: lesson);
        }
      }
    }
  }
}

DateTime _sundayBefore(DateTime day, int minute) {
  final sunday = shiftDay(day, -day.weekday);
  return DateTime(sunday.year, sunday.month, sunday.day, 0, minute);
}
