import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'academic.dart';
import 'business_notice.dart';
import 'course_notices.dart';
import 'item_timing.dart';
import 'local_item.dart';
import 'widget_projection.dart';

enum ReminderKind {
  course('课程', [15]),
  exam('考试', [1440, 60]),
  schedule('日程', [30]),
  todo('待办', [60]);

  const ReminderKind(this.label, this.defaults);
  final String label;
  final List<int> defaults;
}

class ReminderRules {
  ReminderRules({
    required this.enabled,
    this.courseEnd = false,
    this.firstClass = true,
    this.resumeClass = true,
    this.courseMilestoneMinute = 19 * 60,
    this.receiveRemote = true,
    List<int>? changedCourseOffsets,
    Set<NoticeKind> mutedNotices = const {},
    Set<NoticeKind> mutedRemoteNotices = const {},
    Set<CourseChangeNotice> mutedCourseChanges = const {},
    Map<ReminderKind, List<int>> offsets = const {},
  }) : changedCourseOffsets = changedCourseOffsets == null
           ? null
           : _validatedOffsets(changedCourseOffsets),
       mutedNotices = Set.unmodifiable(mutedNotices),
       mutedRemoteNotices = Set.unmodifiable(mutedRemoteNotices),
       mutedCourseChanges = Set.unmodifiable(mutedCourseChanges),
       offsets = Map.unmodifiable({
         for (final entry in offsets.entries)
           entry.key: _validatedOffsets(entry.value),
       });
  static const maxMinutes = LocalItem.maxReminderMinutes;
  static List<int> _validatedOffsets(Iterable<int> minutes) =>
      List.unmodifiable(
        minutes.where((value) => value >= 0 && value <= maxMinutes).toSet(),
      );

  final bool enabled;
  final bool courseEnd;
  final bool firstClass;
  final bool resumeClass;
  final int courseMilestoneMinute;
  final List<int>? changedCourseOffsets;
  final Set<NoticeKind> mutedNotices;
  final bool receiveRemote;
  final Set<NoticeKind> mutedRemoteNotices;
  final Set<CourseChangeNotice> mutedCourseChanges;

  static const remoteKinds = [
    NoticeKind.course,
    NoticeKind.exam,
    NoticeKind.schedule,
    NoticeKind.todo,
    NoticeKind.grades,
  ];

  bool permitsNotice(NoticeKind kind, {bool remote = false}) => remote
      ? receiveRemote && !mutedRemoteNotices.contains(kind)
      : !mutedNotices.contains(kind);

  ReminderRules copyWith({
    bool? enabled,
    bool? courseEnd,
    bool? firstClass,
    bool? resumeClass,
    int? courseMilestoneMinute,
    List<int>? changedCourseOffsets,
    bool? receiveRemote,
    Set<NoticeKind>? mutedNotices,
    Set<NoticeKind>? mutedRemoteNotices,
    Set<CourseChangeNotice>? mutedCourseChanges,
    Map<ReminderKind, List<int>>? offsets,
  }) => ReminderRules(
    enabled: enabled ?? this.enabled,
    courseEnd: courseEnd ?? this.courseEnd,
    firstClass: firstClass ?? this.firstClass,
    resumeClass: resumeClass ?? this.resumeClass,
    courseMilestoneMinute: courseMilestoneMinute ?? this.courseMilestoneMinute,
    changedCourseOffsets: changedCourseOffsets ?? this.changedCourseOffsets,
    receiveRemote: receiveRemote ?? this.receiveRemote,
    mutedNotices: mutedNotices ?? this.mutedNotices,
    mutedRemoteNotices: mutedRemoteNotices ?? this.mutedRemoteNotices,
    mutedCourseChanges: mutedCourseChanges ?? this.mutedCourseChanges,
    offsets: offsets ?? this.offsets,
  );
  final Map<ReminderKind, List<int>> offsets;

  List<int> resolve(
    ReminderKind kind,
    LocalItem? item, {
    bool changedCourse = false,
  }) {
    final configured = changedCourse
        ? changedCourseOffsets ?? offsets[kind]
        : offsets[kind];
    if (configured?.isEmpty == true) return const [];
    final manual = item?.reminderMinutes;
    if (manual != null) return manual <= maxMinutes ? [manual] : const [];
    if (changedCourse && configured == null) return const [60, 15];
    return configured ?? kind.defaults;
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'courseEnd': courseEnd,
    'firstClass': firstClass,
    'resumeClass': resumeClass,
    'courseMilestoneMinute': courseMilestoneMinute,
    if (changedCourseOffsets != null)
      'changedCourseOffsets': changedCourseOffsets,
    'mutedNotices': mutedNotices.map((kind) => kind.name).toList(),
    'receiveRemote': receiveRemote,
    'mutedRemoteNotices': mutedRemoteNotices.map((kind) => kind.name).toList(),
    'mutedCourseChanges': mutedCourseChanges.map((kind) => kind.name).toList(),
    'offsets': {
      for (final entry in offsets.entries) entry.key.name: entry.value,
    },
  };

  factory ReminderRules.fromJson(Map<String, Object?> json) {
    final offsets = json['offsets'];
    final milestone = json['courseMilestoneMinute'];
    return ReminderRules(
      enabled: json['enabled'] == true,
      courseEnd: json['courseEnd'] == true,
      firstClass: json['firstClass'] != false,
      resumeClass: json['resumeClass'] != false,
      courseMilestoneMinute:
          milestone is int && milestone >= 0 && milestone < 1440
          ? milestone
          : 19 * 60,
      changedCourseOffsets: switch (json['changedCourseOffsets']) {
        final List values => values.whereType<int>().take(8).toList(),
        _ => null,
      },
      receiveRemote: json['receiveRemote'] != false,
      mutedNotices: {
        if (json['mutedNotices'] case final List values)
          for (final kind in NoticeKind.values)
            if (values.contains(kind.name)) kind,
      },
      mutedRemoteNotices: {
        if (json['mutedRemoteNotices'] case final List values)
          for (final kind in remoteKinds)
            if (values.contains(kind.name)) kind,
      },
      mutedCourseChanges: {
        if (json['mutedCourseChanges'] case final List values)
          for (final kind in CourseChangeNotice.values)
            if (values.contains(kind.name)) kind,
      },
      offsets: {
        if (offsets is Map)
          for (final kind in ReminderKind.values)
            if (offsets[kind.name] is List)
              kind: (offsets[kind.name] as List)
                  .whereType<int>()
                  .take(8)
                  .toList(),
      },
    );
  }
}

class ReminderEntry {
  const ReminderEntry({
    required this.id,
    required this.kind,
    required this.at,
    required this.event,
    required this.title,
    required this.item,
    required this.day,
    this.instance,
    this.milestone,
  });

  final String id;
  final ReminderKind kind;
  final DateTime at;
  final DateTime event;
  final String title;
  final String item;
  final String day;
  final String? instance;
  final String? milestone;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'at': at.millisecondsSinceEpoch,
    'event': event.millisecondsSinceEpoch,
    'title': title,
    'itemId': item,
    'day': day,
    if (instance != null) 'instanceId': instance,
    if (milestone != null) 'milestone': milestone,
  };

  String get token =>
      sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();
}

class ReminderPlanner {
  const ReminderPlanner();

  List<ReminderEntry> plan({
    required List<LocalItem> items,
    required AcademicSnapshot academic,
    required ReminderRules rules,
    required DateTime now,
    Duration lookback = Duration.zero,
    Duration horizon = const Duration(days: 14),
  }) {
    if (!rules.enabled || horizon.isNegative) return const [];
    final earliest = now.subtract(lookback);
    final until = now.add(horizon);
    // Query past the planning horizon so offsets that cross its end or midnight
    // are still eligible. No component-size quota applies here.
    final range = DayRange(
      civilDay(earliest),
      civilDay(until.add(const Duration(minutes: ReminderRules.maxMinutes))),
    );
    final candidates = WidgetProjection.notificationCandidates(
      academic,
      items,
      range,
    );
    final byId = <String, ReminderEntry>{};
    for (final entry in candidates) {
      final local = entry.local;
      if (entry.cancelled || local?.completedAt != null) continue;
      final kind = ReminderKind.values.byName(entry.kind.name);
      final day = entry.days?.first;
      if (day == null) continue;
      final start =
          entry.start ??
          (kind == ReminderKind.todo
              ? DateTime(day.year, day.month, day.day, 23, 59)
              : null);
      if (start == null || !start.isAfter(earliest)) continue;
      final offsets = rules.resolve(
        kind,
        local?.item,
        changedCourse:
            entry.lesson != null &&
            (entry.lesson!.date != entry.lesson!.origin ||
                entry.lesson!.key.split('/').length > 2 ||
                entry.lesson!.special &&
                    academic
                            .read<CoursePattern>(entry.lesson!.patternId)
                            ?.data
                            .singleDate ==
                        null),
      );
      final item = local?.item.id ?? entry.lesson?.courseId ?? entry.key;
      for (final offset in offsets) {
        final at = start.subtract(Duration(minutes: offset));
        if (at.isBefore(earliest) || at.isAfter(until)) continue;
        final key = sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  kind.name,
                  item,
                  local == null
                      ? entry.key
                      : local.completionKey ??
                            (local.item.repeat == null ? null : civilKey(day)),
                  offset,
                ]),
              ),
            )
            .toString()
            .substring(0, 32);
        byId[key] = ReminderEntry(
          id: key,
          kind: kind,
          at: at,
          event: start,
          title: entry.title,
          item: item,
          day: civilKey(day),
          instance: entry.key,
        );
      }
    }
    if (rules.offsets[ReminderKind.course]?.isEmpty != true) {
      for (final milestone in courseMilestones(
        academic,
        earliest,
        until,
        courseEnd: rules.courseEnd,
        firstClass: rules.firstClass,
        resumeClass: rules.resumeClass,
        minute: rules.courseMilestoneMinute,
      )) {
        final lesson = milestone.lesson;
        final id = sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  milestone.type,
                  lesson.courseId,
                  civilKey(lesson.date),
                ]),
              ),
            )
            .toString()
            .substring(0, 32);
        final location = lesson.displayLocation;
        byId[id] = ReminderEntry(
          id: id,
          kind: ReminderKind.course,
          at: milestone.at,
          event: milestone.type == '结课'
              ? milestone.at.add(const Duration(minutes: 5))
              : lesson.start!,
          title: '${milestone.type} · ${lesson.name}',
          item: lesson.courseId,
          day: civilKey(lesson.date),
          instance: lesson.key,
          milestone: location == null
              ? milestone.type
              : '${milestone.type} · $location',
        );
      }
    }
    return byId.values.toList()..sort((a, b) {
      final byTime = a.at.compareTo(b.at);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  }
}

abstract interface class ReminderTransport {
  Future<Map<String, String>> scheduled();
  Future<void> reconcile({
    required List<String> cancel,
    required List<ReminderEntry> upsert,
  });
}

/// Device state never becomes business or sync data. A transport publishes
/// only successfully registered tokens; future runs can retry partial failures.
class ReminderScheduler {
  const ReminderScheduler(this.transport);
  final ReminderTransport transport;

  Future<void> apply(
    List<ReminderEntry> plan, {
    DateTime? now,
    bool recoverRecent = false,
    Duration lateWindow = const Duration(minutes: 15),
    Duration elapsedEventWindow = const Duration(minutes: 5),
  }) async {
    final registered = await transport.scheduled();
    final desired = {
      for (final entry in plan)
        if (now == null ||
            !entry.at.isBefore(now) ||
            (recoverRecent || registered[entry.id] == entry.token) &&
                now.isBefore(entry.at.add(lateWindow)) &&
                now.isBefore(entry.event.add(elapsedEventWindow)))
          entry.id: entry,
    };
    final cancel = registered.keys
        .where((id) => !desired.containsKey(id))
        .toList();
    final upsert = desired.values
        .where((entry) => registered[entry.id] != entry.token)
        .toList();
    if (cancel.isNotEmpty || upsert.isNotEmpty) {
      await transport.reconcile(cancel: cancel, upsert: upsert);
    }
  }
}
