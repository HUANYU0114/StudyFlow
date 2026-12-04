import 'academic.dart';
import 'academic_projection.dart';
import 'demo_identity.dart';
import 'item_timing.dart';
import 'local_item.dart';

enum TodayEventStatus {
  upcoming,
  ongoing,
  finishUnknown,
  startUnknown,
  untimed,
  ended,
}

class TodayEvent {
  TodayEvent(this.entry, DateTime now)
    : status = _status(entry, now),
      archiveDay = _archiveDay(entry);

  final CalendarEntry entry;
  final TodayEventStatus status;
  final DateTime archiveDay;

  bool get ended => status == TodayEventStatus.ended;

  double? progressAt(DateTime now) {
    if (status != TodayEventStatus.ongoing) return null;
    final start = entry.start!;
    return now.difference(start).inMilliseconds /
        entry.end!.difference(start).inMilliseconds;
  }

  String? label(DateTime now, {bool countdown = false}) {
    if (ended) return '已结束';
    if (status == TodayEventStatus.ongoing) return '进行中';
    if (countdown) return examCountdown(entry.local!, now);
    if (status == TodayEventStatus.finishUnknown) return '结束时间未定';
    if (status == TodayEventStatus.startUnknown) return '开始时间未定';
    if (status == TodayEventStatus.untimed) {
      return entry.allDay ? '全天' : '时间未定';
    }
    return null;
  }

  static TodayEventStatus _status(CalendarEntry entry, DateTime now) {
    final end = entry.end;
    final start = entry.start;
    final cutoff = end ?? _nextMidnight(entry.days!.last);
    if (!now.isBefore(cutoff)) return TodayEventStatus.ended;
    if (start == null) {
      return end == null
          ? TodayEventStatus.untimed
          : TodayEventStatus.startUnknown;
    }
    if (now.isBefore(start)) return TodayEventStatus.upcoming;
    return end == null
        ? TodayEventStatus.finishUnknown
        : TodayEventStatus.ongoing;
  }

  static DateTime _archiveDay(CalendarEntry entry) {
    final end = entry.end;
    if (end == null) return entry.days!.last;
    return civilDay(
      entry.start == null ? end : end.subtract(const Duration(milliseconds: 1)),
    );
  }

  static DateTime _nextMidnight(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1);
}

class TodayProjection {
  TodayProjection({
    required List<LocalItem> items,
    required DateTime now,
    AcademicSnapshot? academic,
    bool demo = false,
  }) {
    final day = civilDay(now);
    final scoped = items
        .where((item) => isDemoRecord(item.id) == demo)
        .toList();
    final snapshot = academic ?? AcademicSnapshot([]);
    final context = AcademicContext(snapshot, now);
    final termId = demo ? demoTermId : context.active?.id;

    for (final entry in CalendarQuery(snapshot, scoped).query(
      DayRange(day, day),
      includeCourses: termId != null,
      courseTermId: termId,
    )) {
      final event = TodayEvent(entry, now);
      if (!event.ended) {
        agenda.add(event);
      } else if (event.archiveDay == day) {
        agendaHistory.add(event);
      }
    }

    for (final item in scoped.where((item) => item.kind == ItemKind.exam)) {
      final occurrence = baseOccurrence(item);
      if (occurrence.day == null) continue;
      final event = TodayEvent(
        projectLocalOccurrence(item.id, occurrence),
        now,
      );
      if (!event.ended) {
        exams.add(event);
      } else if (event.archiveDay == day) {
        examHistory.add(event);
      }
    }

    int byDateAndClock(TodayEvent a, TodayEvent b) {
      final date = a.entry.days!.first.compareTo(b.entry.days!.first);
      if (date != 0) return date;
      final first = a.entry.calendarTime;
      final second = b.entry.calendarTime;
      if (first == null && second != null) return 1;
      if (first != null && second == null) return -1;
      final time = first == null ? 0 : first.compareTo(second!);
      return time == 0 ? a.entry.key.compareTo(b.entry.key) : time;
    }

    int byHistory(TodayEvent a, TodayEvent b) {
      final first = a.entry.end ?? a.entry.start;
      final second = b.entry.end ?? b.entry.start;
      if (first != null && second != null) {
        final time = second.compareTo(first);
        if (time != 0) return time;
      }
      return byDateAndClock(b, a);
    }

    exams.sort(byDateAndClock);
    agenda.sort((a, b) {
      final first = a.entry.start;
      final second = b.entry.start;
      if (first == null && second != null) return 1;
      if (first != null && second == null) return -1;
      if (first != null && second != null) {
        final time = first.compareTo(second);
        if (time != 0) return time;
      }
      if (first == null && second == null) {
        if (a.entry.end != null && b.entry.end == null) return -1;
        if (a.entry.end == null && b.entry.end != null) return 1;
      }
      return byDateAndClock(a, b);
    });
    examHistory.sort(byHistory);
    agendaHistory.sort(byHistory);
    todos = pendingTodos(scoped, now);
    todoHistory = completedTodos(scoped)
        .where((entry) => civilDay(localInstant(entry.completedAt!)) == day)
        .toList();

    final intervals = [
      for (final event in agenda)
        if (event.entry.start != null && event.entry.end != null) event.entry,
    ];
    for (var index = 0; index < intervals.length; index++) {
      final first = intervals[index];
      for (final second in intervals.skip(index + 1)) {
        if (!second.start!.isBefore(first.end!)) break;
        if (first.start!.isBefore(second.end!)) {
          conflicts.addAll([first.key, second.key]);
        }
      }
    }
  }

  final exams = <TodayEvent>[];
  final examHistory = <TodayEvent>[];
  final agenda = <TodayEvent>[];
  final agendaHistory = <TodayEvent>[];
  final conflicts = <String>{};
  late final List<ItemOccurrence> todos;
  late final List<ItemOccurrence> todoHistory;

  String? get agendaAnchor =>
      (agenda
                  .where((event) => event.status == TodayEventStatus.ongoing)
                  .firstOrNull ??
              agenda
                  .where((event) => event.status == TodayEventStatus.upcoming)
                  .firstOrNull ??
              agenda.firstOrNull)
          ?.entry
          .key;
}
