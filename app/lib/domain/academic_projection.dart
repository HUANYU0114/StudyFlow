import 'academic.dart';
import 'demo_identity.dart';
import 'item_timing.dart';
import 'jwxt/src/core/text.dart';
import 'local_item.dart';
import 'location_display.dart';

export 'location_display.dart' show courseDisplayLocation;

enum LessonTimeIssue {
  unknownTime('未提供明确时间'),
  missingCampus('未指定校区'),
  missingProfile('没有适用的校区作息'),
  missingPeriods('适用作息缺少所需节次'),
  invalidTime('起止时间无效');

  const LessonTimeIssue(this.label);
  final String label;
}

class EffectiveLesson {
  const EffectiveLesson({
    required this.courseId,
    required this.patternId,
    required this.termId,
    required this.key,
    required this.origin,
    required this.date,
    required this.name,
    required this.time,
    required this.source,
    this.week,
    this.campus,
    this.location,
    this.officialRoom,
    this.officialBuilding,
    this.personalLocation = false,
    this.teacher,
    this.credits,
    this.color,
    this.start,
    this.end,
    this.timeIssue,
    this.special = false,
    this.usesDefaultCampus = false,
  });

  final String courseId;
  final String patternId;
  final String termId;
  final String key;
  final DateTime origin;
  final DateTime date;
  final int? week;
  final String name;
  final String? campus;
  final String? location;
  final String? officialRoom;
  final String? officialBuilding;
  final bool personalLocation;
  String? get displayLocation =>
      source == ItemSource.official && !personalLocation
      ? courseDisplayLocation(
          location,
          officialRoom: officialRoom,
          officialBuilding: officialBuilding,
        )
      : courseDisplayLocation(location);
  final String? teacher;
  final double? credits;
  final int? color;
  final LessonTime time;
  final ItemSource source;
  final DateTime? start;
  final DateTime? end;
  final LessonTimeIssue? timeIssue;
  final bool special;
  final bool usesDefaultCampus;

  bool get needsCampusConfirmation =>
      usesDefaultCampus ||
      timeIssue == LessonTimeIssue.missingCampus ||
      timeIssue == LessonTimeIssue.missingProfile;

  EffectiveLesson apply(
    CourseAdjustment change,
    int firstWeekday, {
    String? key,
  }) => EffectiveLesson(
    courseId: courseId,
    patternId: patternId,
    termId: termId,
    key: key ?? this.key,
    origin: origin,
    date:
        change.target ??
        (change.weekday == null
            ? date
            : shiftDay(
                origin,
                (change.weekday! - firstWeekday + 7) % 7 -
                    (origin.weekday - firstWeekday + 7) % 7,
              )),
    name: change.name ?? name,
    time: change.time ?? time,
    source: source,
    week: week,
    credits: credits,
    campus: campusKey(change.campus) ?? campus,
    usesDefaultCampus: usesDefaultCampus && campusKey(change.campus) == null,
    location: change.location ?? location,
    officialRoom: officialRoom,
    officialBuilding: officialBuilding,
    personalLocation: personalLocation || change.location != null,
    teacher: change.teacher ?? teacher,
    color: color,
    special: true,
  );

  EffectiveLesson resolve(
    Map<String, List<AcademicRecord<CampusBells>>> bells,
  ) {
    int? from;
    int? to;
    LessonTimeIssue? issue;
    switch (time.kind) {
      case LessonTimeKind.clock:
        from = time.first;
        to = time.last;
      case LessonTimeKind.periods:
        final key = campusKey(campus);
        final profile = _activeBells(bells, key, date);
        if (key == null) {
          issue = LessonTimeIssue.missingCampus;
        } else if (profile == null) {
          issue = LessonTimeIssue.missingProfile;
        } else if (profile.clockForPeriods(time) case final clock?) {
          from = clock.first;
          to = clock.last;
        } else {
          issue = LessonTimeIssue.missingPeriods;
        }
      case LessonTimeKind.unknown:
        issue = LessonTimeIssue.unknownTime;
    }
    final starts = from == null ? null : _timeOn(date, from);
    final ends = to == null ? null : _timeOn(date, to);
    final valid =
        starts != null &&
        ends != null &&
        ends.isAfter(starts) &&
        starts.hour * 60 + starts.minute == from &&
        ends.hour * 60 + ends.minute == to! % 1440;
    return EffectiveLesson(
      courseId: courseId,
      patternId: patternId,
      termId: termId,
      key: key,
      origin: origin,
      date: date,
      name: name,
      time: time,
      source: source,
      week: week,
      campus: campus,
      location: location,
      officialRoom: officialRoom,
      officialBuilding: officialBuilding,
      personalLocation: personalLocation,
      teacher: teacher,
      credits: credits,
      color: color,
      start: valid ? starts : null,
      end: valid ? ends : null,
      timeIssue: valid ? null : issue ?? LessonTimeIssue.invalidTime,
      special: special,
      usesDefaultCampus: usesDefaultCampus,
    );
  }
}

DateTime _timeOn(DateTime day, int minutes) =>
    DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);

enum CorrectionIssue { sourceMissing, sourceChanged, noMatchingInstance }

typedef CorrectionConflict = ({
  AcademicRecord correction,
  CorrectionIssue reason,
});

typedef PersonalCancellation = void Function(EffectiveLesson lesson);

Map<String, List<AcademicRecord<CampusBells>>> _bellProfiles(
  AcademicSnapshot snapshot,
  String termId,
) {
  final bells = <String, List<AcademicRecord<CampusBells>>>{};
  for (final profile in snapshot.of<CampusBells>(termId: termId)) {
    final key = campusKey(profile.data.campus);
    if (key != null) (bells[key] ??= []).add(profile);
  }
  for (final profiles in bells.values) {
    profiles.sort((a, b) {
      final start = b.data.dates.first.compareTo(a.data.dates.first);
      return start != 0 ? start : _byWrite(b, a);
    });
  }
  final term = snapshot.read<AcademicTerm>(termId);
  if (term != null) {
    for (final campus in [changAnCampus, friendshipCampus]) {
      (bells[campus] ??= []).add(
        AcademicRecord(
          id: campus,
          termId: termId,
          source: ItemSource.manual,
          createdAt: 0,
          updatedAt: 0,
          revision: 0,
          data: CampusBells(
            campus: campus,
            dates: term.data.dates,
            periods: builtInCampusPeriods(
              campus,
              friendshipSummer: snapshot.preferences.friendshipSummer,
            ),
          ),
        ),
      );
    }
  }
  return bells;
}

CampusBells? _activeBells(
  Map<String, List<AcademicRecord<CampusBells>>> profiles,
  String? campus,
  DateTime date, {
  bool anyCampus = false,
}) {
  if (campus != null) {
    return profiles[campus]
        ?.where((record) => record.data.dates.contains(date))
        .firstOrNull
        ?.data;
  }
  if (!anyCampus) return null;
  final active =
      profiles.values
          .expand((rows) => rows)
          .where((record) => record.data.dates.contains(date))
          .toList()
        ..sort((a, b) {
          final start = b.data.dates.first.compareTo(a.data.dates.first);
          return start != 0 ? start : _byWrite(b, a);
        });
  return active.where((record) => record.revision > 0).firstOrNull?.data ??
      profiles[changAnCampus]
          ?.where((record) => record.data.dates.contains(date))
          .firstOrNull
          ?.data;
}

CampusBells? resolveCampusBells(
  AcademicSnapshot snapshot,
  String? termId,
  String? campus,
  DateTime date, {
  bool anyCampus = false,
}) => termId == null
    ? null
    : _activeBells(
        _bellProfiles(snapshot, termId),
        campusKey(campus),
        date,
        anyCampus: anyCampus,
      );

/// The reference gutter can show school bells even in a week with no term.
Map<int, LessonTime> calendarReferencePeriods(
  AcademicSnapshot snapshot,
  String? termId,
  DateTime date, {
  String? campusHint,
}) {
  final preferences = snapshot.preferences;
  final campus =
      campusKey(
        preferences.referenceTimetables[termId] ??
            campusHint ??
            preferences.referenceCampus,
      ) ??
      changAnCampus;
  final configured = resolveCampusBells(snapshot, termId, campus, date);
  if (configured != null) return configured.periods;
  final builtIn = builtInCampusPeriods(
    campus,
    friendshipSummer: preferences.friendshipSummer,
  );
  return builtIn.isEmpty ? builtInCampusPeriods(changAnCampus) : builtIn;
}

class CourseProjection {
  const CourseProjection(this.snapshot);
  final AcademicSnapshot snapshot;

  CourseDetails details(AcademicRecord<CourseDetails> course) =>
      snapshot
          .of<CourseOverlay>(parentId: course.id)
          .firstOrNull
          ?.data
          .apply(course.data) ??
      course.data;

  String displayName(AcademicRecord<CourseDetails> course) {
    final override = snapshot
        .of<CourseOverlay>(parentId: course.id)
        .firstOrNull;
    if (override != null && override.data.fields.contains('name')) {
      return override.data.details.name;
    }
    return course.source == ItemSource.official
        ? officialCourseTitle(course.data.name)
        : course.data.name;
  }

  List<AcademicRecord<CourseDetails>> catalog(String termId) {
    final groups = <String, List<AcademicRecord<CourseDetails>>>{};
    for (final course in snapshot.of<CourseDetails>(termId: termId)) {
      final code = course.source == ItemSource.official
          ? course.data.officialCodeKey
          : null;
      (groups[code == null ? 'row/${course.id}' : 'code/$code'] ??= []).add(
        course,
      );
    }
    return [
      for (final group in groups.values)
        (group..sort((a, b) {
              int priority(AcademicRecord<CourseDetails> record) =>
                  (record.data.officialInfo.containsKey('catalogName')
                      ? 2
                      : 0) +
                  (isHidden(record) ? 1 : 0);
              final compared = priority(b).compareTo(priority(a));
              return compared != 0 ? compared : a.id.compareTo(b.id);
            }))
            .first,
    ];
  }

  Iterable<AcademicRecord<CourseDetails>> aliases(
    AcademicRecord<CourseDetails> course,
  ) {
    final code = course.data.officialCodeKey;
    if (code == null || course.source != ItemSource.official) return const [];
    return snapshot
        .of<CourseDetails>(termId: course.termId)
        .where(
          (other) =>
              other.id != course.id &&
              other.source == ItemSource.official &&
              other.data.officialCodeKey == code,
        );
  }

  bool isHidden(AcademicRecord<CourseDetails> course) =>
      snapshot
          .of<CourseOverlay>(parentId: course.id)
          .firstOrNull
          ?.data
          .hidden ??
      false;

  List<EffectiveLesson> query(
    DayRange range, {
    String? termId,
    String? courseId,
    void Function(DateTime day, String message)? notice,
    PersonalCancellation? personalCancellation,
  }) {
    final results = <EffectiveLesson>[];
    final defaultCampus =
        campusKey(snapshot.preferences.defaultCourseCampus) ?? changAnCampus;
    final changes = _byParent(snapshot.of<CourseAdjustment>(termId: termId));
    for (final term in snapshot.of<AcademicTerm>()) {
      if (termId != null && term.id != termId) continue;
      final rules = {
        for (final rule in snapshot.of<SchoolRule>(termId: term.id))
          rule.data.date: rule,
      };
      final bells = _bellProfiles(snapshot, term.id);
      final duplicates = courseId == null
          ? _duplicateOfficialOccurrences(term, changes)
          : const <(String, DateTime)>{};
      for (final course in snapshot.of<CourseDetails>(termId: term.id)) {
        if ((courseId != null && course.id != courseId) || isHidden(course)) {
          continue;
        }
        final overlay = snapshot
            .of<CourseOverlay>(parentId: course.id)
            .firstOrNull;
        final display = overlay?.data.apply(course.data) ?? course.data;
        final title = displayName(course);
        final explicitCampus = overlay?.data.fields.contains('campus') ?? false;
        for (final pattern in snapshot.of<CoursePattern>(
          termId: term.id,
          parentId: course.id,
        )) {
          final adjustments = changes[pattern.id] ?? [];
          for (final origin in pattern.data.dates(term.data)) {
            if (duplicates.contains((pattern.id, origin))) continue;
            final rule = rules[origin];
            final primary = _baseLesson(
              term,
              course,
              pattern,
              display,
              origin,
              rule?.data.type == SchoolRuleKind.move
                  ? rule!.data.target!
                  : origin,
              explicitCampus: explicitCampus,
              defaultCampus: defaultCampus,
              title: title,
            );
            _merge(
              results,
              range,
              primary,
              adjustments,
              bells,
              term.data.firstWeek.weekday,
              cancelled: rule?.data.type == SchoolRuleKind.cancel,
              notice: notice,
              personalCancellation: personalCancellation,
            );
            if (rule?.data.type == SchoolRuleKind.makeup) {
              _merge(
                results,
                range,
                _baseLesson(
                  term,
                  course,
                  pattern,
                  display,
                  origin,
                  rule!.data.target!,
                  explicitCampus: explicitCampus,
                  defaultCampus: defaultCampus,
                  title: title,
                  extra: rule.id,
                ),
                adjustments,
                bells,
                term.data.firstWeek.weekday,
                personalCancellation: personalCancellation,
              );
            }
          }
        }
      }
    }
    return results..sort((a, b) {
      final day = a.date.compareTo(b.date);
      if (day != 0) return day;
      final time = (a.start?.millisecondsSinceEpoch ?? 8640000000000000)
          .compareTo(b.start?.millisecondsSinceEpoch ?? 8640000000000000);
      return time != 0 ? time : a.key.compareTo(b.key);
    });
  }

  List<CorrectionConflict> conflicts({String? termId}) {
    final result = <CorrectionConflict>[];
    for (final entry in snapshot.of<CoursePattern>(termId: termId)) {
      if (entry.source != ItemSource.manual) continue;
      final owner = snapshot.read<CourseDetails>(
        entry.parentId,
        includeDeleted: true,
      );
      if (owner?.source == ItemSource.official && owner?.deletedAt != null) {
        result.add((correction: entry, reason: CorrectionIssue.sourceMissing));
      }
    }
    for (final entry in snapshot.of<CourseOverlay>(termId: termId)) {
      final source = snapshot.read<CourseDetails>(entry.parentId);
      if (source == null) {
        result.add((correction: entry, reason: CorrectionIssue.sourceMissing));
      } else if (source.revision != entry.data.baseRevision) {
        result.add((correction: entry, reason: CorrectionIssue.sourceChanged));
      }
    }
    for (final entry in snapshot.of<CourseAdjustment>(termId: termId)) {
      final pattern = snapshot.read<CoursePattern>(entry.parentId);
      final term = snapshot.read<AcademicTerm>(entry.termId);
      if (pattern == null ||
          term == null ||
          snapshot.read<CourseDetails>(pattern.parentId) == null ||
          pattern.parentId != entry.data.baseCourseId) {
        result.add((correction: entry, reason: CorrectionIssue.sourceMissing));
        continue;
      }
      final rules = {
        for (final rule in snapshot.of<SchoolRule>(termId: entry.termId))
          rule.data.date: rule,
      };
      final scope = entry.data.scope;
      final matches = pattern.data.dates(term.data).any((origin) {
        final base = lessonKey(pattern.id, origin);
        final week = term.data.weekOf(origin);
        final extra = rules[origin];
        return scope.matches(origin, week, base) ||
            (extra?.data.type == SchoolRuleKind.makeup &&
                scope.matches(
                  origin,
                  week,
                  lessonKey(pattern.id, origin, extra!.id),
                ));
      });
      if (!matches) {
        result.add((
          correction: entry,
          reason: CorrectionIssue.noMatchingInstance,
        ));
      } else if (pattern.revision != entry.data.baseRevision) {
        result.add((correction: entry, reason: CorrectionIssue.sourceChanged));
      }
    }
    return result;
  }

  // Group projections before applying cancellations, moves or conflict layout.
  // The synchronized rows and all their references remain authoritative.
  Set<(String, DateTime)> _duplicateOfficialOccurrences(
    AcademicRecord<AcademicTerm> term,
    Map<String, List<AcademicRecord<CourseAdjustment>>> changes,
  ) {
    final instances =
        <(DateTime, LessonTimeKind, int, int), List<_OfficialOccurrence>>{};
    for (final pattern in snapshot.of<CoursePattern>(termId: term.id)) {
      final course = snapshot.read<CourseDetails>(pattern.parentId);
      if (pattern.source != ItemSource.official ||
          course == null ||
          course.source != ItemSource.official ||
          pattern.data.time.kind == LessonTimeKind.unknown) {
        continue;
      }
      final overlays = snapshot.of<CourseOverlay>(parentId: course.id);
      final time = pattern.data.time;
      for (final date in pattern.data.dates(term.data)) {
        final adjusted = (changes[pattern.id] ?? []).any((change) {
          final scope = change.data.scope;
          return scope.instanceKey?.startsWith(
                    '${lessonKey(pattern.id, date)}/',
                  ) ==
                  true ||
              scope.matches(
                date,
                term.data.weekOf(date),
                lessonKey(pattern.id, date),
              );
        });
        (instances[(date, time.kind, time.first!, time.last!)] ??= []).add(
          _OfficialOccurrence(
            pattern,
            course,
            adjusted,
            overlays.isNotEmpty ||
                (pattern.data.notes?.trim().isNotEmpty ?? false) ||
                (course.data.notes?.trim().isNotEmpty ?? false),
          ),
        );
      }
    }
    final duplicates = <(String, DateTime)>{};
    for (final entry in instances.entries.where(
      (entry) => entry.value.length > 1,
    )) {
      final remaining = entry.value.toSet();
      while (remaining.isNotEmpty) {
        final group = [remaining.first];
        remaining.remove(group.first);
        // A weak row can agree with two otherwise incompatible records.
        // Keep the entire group visible when its identity is ambiguous.
        for (var index = 0; index < group.length; index++) {
          final connected = remaining.where(group[index].matches).toList();
          group.addAll(connected);
          remaining.removeAll(connected);
        }
        if (group.length < 2 ||
            group.any(
              (entry) =>
                  group.any((other) => entry != other && !entry.matches(other)),
            )) {
          continue;
        }
        final adjusted = group.where((entry) => entry.adjusted).toList();
        final edited = group.where((entry) => entry.edited).toList();
        if (adjusted.length > 1 ||
            edited.map((entry) => entry.course.id).toSet().length > 1 ||
            group
                    .map((entry) => nullIfBlank(entry.pattern.data.notes))
                    .nonNulls
                    .toSet()
                    .length >
                1 ||
            (adjusted.isNotEmpty &&
                edited.any(
                  (entry) => entry.course.id != adjusted.single.course.id,
                ))) {
          continue;
        }
        final sorted = group.toList()
          ..sort((a, b) {
            final evidence = b.campusPresent.compareTo(a.campusPresent);
            if (evidence != 0) return evidence;
            final source = (a.pattern.sourceId ?? '~').compareTo(
              b.pattern.sourceId ?? '~',
            );
            return source != 0 ? source : a.pattern.id.compareTo(b.pattern.id);
          });
        final kept =
            adjusted.firstOrNull ??
            sorted.where((entry) => entry.edited).firstOrNull ??
            sorted.first;
        for (final duplicate in group.where((entry) => entry != kept)) {
          duplicates.add((duplicate.pattern.id, entry.key.$1));
        }
      }
    }
    return duplicates;
  }

  void _merge(
    List<EffectiveLesson> result,
    DayRange range,
    EffectiveLesson baseline,
    List<AcademicRecord<CourseAdjustment>> adjustments,
    Map<String, List<AcademicRecord<CampusBells>>> bells,
    int firstWeekday, {
    bool cancelled = false,
    void Function(DateTime day, String message)? notice,
    PersonalCancellation? personalCancellation,
  }) {
    var lesson = baseline;
    var suppressed = cancelled;
    for (final correction in adjustments) {
      final value = correction.data;
      if (value.baseCourseId != baseline.courseId ||
          !value.scope.matches(baseline.origin, baseline.week, baseline.key)) {
        continue;
      }
      switch (value.type) {
        case AdjustmentKind.change:
          lesson = lesson.apply(value, firstWeekday);
        case AdjustmentKind.cancel:
          suppressed = true;
        case AdjustmentKind.restore:
          suppressed = cancelled;
          lesson = baseline;
        case AdjustmentKind.makeup:
          // A supplement scoped to a date without an instance key is made
          // once, even when a school rule also copies that day's timetable.
          if (value.scope.instanceKey == null &&
              baseline.key != lessonKey(baseline.patternId, baseline.origin)) {
            continue;
          }
          final extra = lesson.apply(
            value,
            firstWeekday,
            key: '${baseline.key}/${correction.id}',
          );
          if (range.contains(extra.date)) result.add(extra.resolve(bells));
      }
    }
    if (suppressed &&
        !cancelled &&
        range.contains(lesson.origin) &&
        personalCancellation != null) {
      personalCancellation(lesson);
      return;
    }
    if (!suppressed && range.contains(lesson.date)) {
      result.add(lesson.resolve(bells));
    }
    if (range.contains(lesson.origin)) {
      if (suppressed) {
        notice?.call(lesson.origin, '${lesson.name} · 停课');
      } else if (lesson.origin != lesson.date) {
        notice?.call(
          lesson.origin,
          '${lesson.name} · 调至 ${civilKey(lesson.date)}',
        );
      }
    }
  }
}

class _OfficialOccurrence {
  const _OfficialOccurrence(
    this.pattern,
    this.course,
    this.adjusted,
    this.edited,
  );

  final AcademicRecord<CoursePattern> pattern;
  final AcademicRecord<CourseDetails> course;
  final bool adjusted;
  final bool edited;

  String? get campus =>
      campusKey(pattern.data.campus) ??
      campusKey(namedCampusInLocation(pattern.data.location));
  int get campusPresent => campus == null ? 0 : 1;

  bool matches(_OfficialOccurrence other) {
    final code = course.data.officialCodeKey;
    final otherCode = other.course.data.officialCodeKey;
    if (code != null && otherCode != null && code != otherCode) {
      return false;
    }
    if (course.id != other.course.id &&
        (code == null || otherCode == null) &&
        officialCourseNameKey(course.data.name) !=
            officialCourseNameKey(other.course.data.name)) {
      return false;
    }
    if (campus != null && other.campus != null && campus != other.campus) {
      return false;
    }
    final teacher = nullIfBlank(pattern.data.teacher ?? course.data.teacher);
    final otherTeacher = nullIfBlank(
      other.pattern.data.teacher ?? other.course.data.teacher,
    );
    if (teacher != null &&
        otherTeacher != null &&
        identityNorm(teacher) != identityNorm(otherTeacher)) {
      return false;
    }
    final classId =
        _officialClass(pattern.sourceId) ??
        pattern.data.lessonCode?.toUpperCase();
    final otherClass =
        _officialClass(other.pattern.sourceId) ??
        other.pattern.data.lessonCode?.toUpperCase();
    if (classId != null && otherClass != null && classId != otherClass) {
      return false;
    }

    final room = officialRoomKey(pattern.data.location);
    final otherRoom = officialRoomKey(other.pattern.data.location);
    if (room != null && otherRoom != null) return room == otherRoom;
    // A missing room can only be bridged by a matching official identity.
    return pattern.sourceId != null &&
        pattern.sourceId == other.pattern.sourceId;
  }
}

String? _officialClass(String? sourceId) =>
    sourceId == null ? null : RegExp(r':x:([^:#]+)').firstMatch(sourceId)?[1];

String lessonKey(String patternId, DateTime origin, [String? extra]) =>
    '$patternId/${civilKey(origin)}${extra == null ? '' : '/$extra'}';

EffectiveLesson _baseLesson(
  AcademicRecord<AcademicTerm> term,
  AcademicRecord<CourseDetails> course,
  AcademicRecord<CoursePattern> pattern,
  CourseDetails details,
  DateTime origin,
  DateTime date, {
  required bool explicitCampus,
  required String defaultCampus,
  required String title,
  String? extra,
}) {
  final campus =
      (explicitCampus ? campusKey(details.campus) : null) ??
      campusKey(pattern.data.campus) ??
      (pattern.source == ItemSource.official
          ? campusKey(namedCampusInLocation(pattern.data.location)) ??
                campusKey(details.officialInfo['catalogCampus'])
          : campusKey(details.campus));
  final useDefault =
      campus == null &&
      pattern.source == ItemSource.official &&
      pattern.data.time.kind == LessonTimeKind.periods;
  return EffectiveLesson(
    courseId: course.id,
    patternId: pattern.id,
    termId: term.id,
    key: lessonKey(pattern.id, origin, extra),
    origin: origin,
    date: date,
    name: title,
    time: pattern.data.time,
    source: pattern.source,
    week: term.data.weekOf(origin),
    campus: useDefault ? defaultCampus : campus,
    usesDefaultCampus: useDefault,
    location: pattern.data.location ?? details.location,
    officialRoom: pattern.data.officialRoom,
    officialBuilding: pattern.data.officialBuilding,
    teacher: pattern.data.teacher ?? details.teacher,
    credits: details.credits,
    color: details.color,
    special: pattern.data.singleDate != null || extra != null || date != origin,
  );
}

int _byWrite(AcademicRecord a, AcademicRecord b) {
  final date = a.updatedAt.compareTo(b.updatedAt);
  return date != 0 ? date : a.id.compareTo(b.id);
}

Map<String, List<AcademicRecord<T>>> _byParent<T extends AcademicData>(
  Iterable<AcademicRecord<T>> entries,
) {
  final result = <String, List<AcademicRecord<T>>>{};
  for (final entry in entries) {
    (result[entry.parentId!] ??= []).add(entry);
  }
  for (final group in result.values) {
    group.sort(_byWrite);
  }
  return result;
}

enum CalendarBusinessKind { course, schedule, exam, todo }

class CalendarEntry {
  const CalendarEntry({
    required this.key,
    required this.kind,
    required this.title,
    this.days,
    this.start,
    this.end,
    this.allDay = false,
    this.cancelled = false,
    this.local,
    this.lesson,
  });
  final String key;
  final CalendarBusinessKind kind;
  final String title;
  final DayRange? days;
  final DateTime? start;
  final DateTime? end;
  final bool allDay;
  final bool cancelled;
  final ItemOccurrence? local;
  final EffectiveLesson? lesson;

  DateTime? get calendarTime => allDay ? null : start ?? end;
}

class CalendarQuery {
  const CalendarQuery(this.academic, this.localItems);
  final AcademicSnapshot academic;
  final List<LocalItem> localItems;

  List<CalendarEntry> query(
    DayRange range, {
    String? courseTermId,
    bool includeCourses = true,
    bool includeDeadlines = false,
    void Function(DateTime day, String message)? notice,
    PersonalCancellation? personalCancellation,
  }) {
    final entries = <CalendarEntry>[
      if (includeCourses)
        for (final lesson in CourseProjection(academic).query(
          range,
          termId: courseTermId,
          notice: notice,
          personalCancellation: personalCancellation,
        ))
          CalendarEntry(
            key: lesson.key,
            kind: CalendarBusinessKind.course,
            title: displayItemTitle(lesson.courseId, lesson.name),
            days: DayRange(lesson.date, lesson.date),
            start: lesson.start,
            end: lesson.end,
            lesson: lesson,
          ),
    ];
    final scheduled = <String, CalendarEntry>{};
    void addOccurrence(ItemOccurrence occurrence) {
      final key =
          '${occurrence.item.id}/${occurrence.start?.millisecondsSinceEpoch ?? civilKey(occurrence.day!)}';
      if (scheduled.containsKey(key)) return;
      final entry = projectLocalOccurrence(key, occurrence);
      if (entry.days!.overlaps(range)) scheduled[key] = entry;
    }

    for (final day in range.days) {
      for (final occurrence in scheduleForDay(localItems, _timeOn(day, 0))) {
        addOccurrence(occurrence);
      }
    }
    // An exam may have only a known finish, on a different civil date
    // from the one recorded for the exam.
    for (final item in localItems) {
      if (item.kind != ItemKind.exam ||
          item.startsAtUtcMs != null ||
          item.endsAtUtcMs == null) {
        continue;
      }
      final occurrence = baseOccurrence(item);
      final finish = civilDay(occurrence.end!);
      if (finish != occurrence.day && range.contains(finish)) {
        addOccurrence(occurrence);
      }
    }
    entries.addAll(scheduled.values);
    if (includeDeadlines) {
      for (final todo in calendarDeadlines(
        localItems,
        range.first,
        range.last,
      )) {
        entries.add(
          CalendarEntry(
            key: '${todo.item.id}/${todo.completionKey ?? 'due'}',
            kind: CalendarBusinessKind.todo,
            title: todo.item.title,
            days: DayRange(todo.day!, todo.day!),
            start: todo.start,
            local: todo,
          ),
        );
      }
    }
    return entries..sort((a, b) {
      final day = a.days!.first.compareTo(b.days!.first);
      if (day != 0) return day;
      final aClock = a.calendarTime?.millisecondsSinceEpoch;
      final bClock = b.calendarTime?.millisecondsSinceEpoch;
      final order = (aClock ?? 8640000000000000).compareTo(
        bClock ?? 8640000000000000,
      );
      return order != 0 ? order : a.key.compareTo(b.key);
    });
  }

  List<CalendarEntry> get unplaced => [
    for (final item in localItems.where((item) => item.kind != ItemKind.todo))
      if (baseOccurrence(item) case final occurrence
          when occurrence.day == null)
        projectLocalOccurrence(item.id, occurrence),
  ];

  Availability availability(
    DayRange dates,
    TimeInterval window, {
    String? courseTermId,
  }) {
    if (window.start.isBefore(_timeOn(dates.first, 0)) ||
        window.end.isAfter(_timeOn(shiftDay(dates.last, 1), 0))) {
      throw const FormatException('查询时段应在指定日期范围内。');
    }
    return measureAvailability(window, [
      ...query(dates, courseTermId: courseTermId),
      ...unplaced,
    ]);
  }
}

CalendarEntry projectLocalOccurrence(String key, ItemOccurrence item) {
  final timeEnd = item.end;
  final date = item.start == null && timeEnd != null
      ? civilDay(timeEnd)
      : item.day;
  final last = item.lastDay ?? (timeEnd == null ? date : civilDay(timeEnd));
  return CalendarEntry(
    key: key,
    kind: item.item.kind == ItemKind.exam
        ? CalendarBusinessKind.exam
        : CalendarBusinessKind.schedule,
    title: item.item.title,
    days: date == null
        ? null
        : DayRange(date, last!.isBefore(date) ? date : last),
    start: item.start,
    end: item.end,
    allDay: item.item.allDay,
    local: item,
  );
}

class TimeInterval {
  TimeInterval(this.start, this.end) {
    if (!end.isAfter(start)) throw const FormatException('结束时刻必须晚于开始时刻。');
  }
  final DateTime start;
  final DateTime end;

  TimeInterval? intersect(TimeInterval other) {
    final from = start.isAfter(other.start) ? start : other.start;
    final to = end.isBefore(other.end) ? end : other.end;
    return to.isAfter(from) ? TimeInterval(from, to) : null;
  }
}

class Availability {
  const Availability({
    required this.busy,
    required this.free,
    required this.uncertain,
    required this.conflicts,
  });
  final List<TimeInterval> busy;
  final List<TimeInterval> free;
  final List<({CalendarEntry entry, TimeInterval possible})> uncertain;
  final List<
    ({CalendarEntry first, CalendarEntry second, TimeInterval overlap})
  >
  conflicts;
}

Availability measureAvailability(
  TimeInterval window,
  Iterable<CalendarEntry> entries,
) {
  final possible = <({CalendarEntry entry, TimeInterval possible})>[];
  final known = <({CalendarEntry entry, TimeInterval interval})>[];
  for (final entry in entries) {
    final start = entry.start;
    final end = entry.end;
    if (start != null && end != null) {
      if (TimeInterval(start, end).intersect(window) case final clipped?) {
        known.add((entry: entry, interval: clipped));
      }
      continue;
    }
    final day = entry.days;
    final earliest =
        start ?? (day == null ? window.start : _timeOn(day.first, 0));
    final latest =
        end ?? (day == null ? window.end : _timeOn(shiftDay(day.last, 1), 0));
    if (!latest.isAfter(earliest)) continue;
    if (TimeInterval(earliest, latest).intersect(window) case final clipped?) {
      possible.add((entry: entry, possible: clipped));
    }
  }
  final conflicts =
      <({CalendarEntry first, CalendarEntry second, TimeInterval overlap})>[];
  known.sort((a, b) => a.interval.start.compareTo(b.interval.start));
  for (var i = 0; i < known.length; i++) {
    for (var j = i + 1; j < known.length; j++) {
      if (!known[j].interval.start.isBefore(known[i].interval.end)) break;
      if (known[i].interval.intersect(known[j].interval) case final overlap?) {
        conflicts.add((
          first: known[i].entry,
          second: known[j].entry,
          overlap: overlap,
        ));
      }
    }
  }
  final busy = _mergeIntervals(known.map((value) => value.interval));
  final excluded = _mergeIntervals([
    ...busy,
    ...possible.map((value) => value.possible),
  ]);
  final free = <TimeInterval>[];
  var cursor = window.start;
  for (final interval in excluded) {
    if (interval.start.isAfter(cursor)) {
      free.add(TimeInterval(cursor, interval.start));
    }
    cursor = interval.end;
  }
  if (window.end.isAfter(cursor)) free.add(TimeInterval(cursor, window.end));
  return Availability(
    busy: busy,
    free: free,
    uncertain: possible,
    conflicts: conflicts,
  );
}

List<TimeInterval> _mergeIntervals(Iterable<TimeInterval> source) {
  final sorted = source.toList()..sort((a, b) => a.start.compareTo(b.start));
  final result = <TimeInterval>[];
  for (final next in sorted) {
    if (result.isEmpty || next.start.isAfter(result.last.end)) {
      result.add(next);
    } else if (next.end.isAfter(result.last.end)) {
      result[result.length - 1] = TimeInterval(result.last.start, next.end);
    }
  }
  return result;
}
