import 'local_item.dart';

DateTime civilDay(DateTime local) =>
    DateTime.utc(local.year, local.month, local.day);
DateTime parseCivilDay(String value) => DateTime.parse('${value}T00:00:00Z');
DateTime shiftDay(DateTime day, int days) => day.add(Duration(days: days));
String civilKey(DateTime day) => day.toIso8601String().split('T').first;
DateTime localInstant(int value) => DateTime.fromMillisecondsSinceEpoch(value);

class ItemOccurrence {
  const ItemOccurrence(
    this.item, {
    this.day,
    this.lastDay,
    this.start,
    this.end,
    this.completionKey,
    this.completedAt,
  });

  final LocalItem item;
  final DateTime? day;
  final DateTime? lastDay;
  final DateTime? start;
  final DateTime? end;
  final String? completionKey;
  final int? completedAt;
}

enum DueGroup { overdue, today, nextSevenDays, later, undated }

DueGroup dueGroup(ItemOccurrence entry, DateTime now) {
  if (entry.day == null) return DueGroup.undated;
  final days = entry.day!.difference(civilDay(now)).inDays;
  if (days < 0 || (entry.start?.isBefore(now) ?? false)) {
    return DueGroup.overdue;
  }
  if (days == 0) return DueGroup.today;
  return days <= 7 ? DueGroup.nextSevenDays : DueGroup.later;
}

int compareOccurrences(ItemOccurrence a, ItemOccurrence b) {
  final date = (a.day?.millisecondsSinceEpoch ?? 8640000000000000).compareTo(
    b.day?.millisecondsSinceEpoch ?? 8640000000000000,
  );
  if (date != 0) return date;
  // Date-only items are grouped by day without assigning a time. All-day
  // schedules come first; other date-only items follow known times.
  if (a.item.allDay != b.item.allDay) return a.item.allDay ? -1 : 1;
  final time = (a.start?.millisecondsSinceEpoch ?? 8640000000000000).compareTo(
    b.start?.millisecondsSinceEpoch ?? 8640000000000000,
  );
  if (time != 0) return time;
  final creation = (a.item.createdAtUtcMs ?? a.item.updatedAtUtcMs).compareTo(
    b.item.createdAtUtcMs ?? b.item.updatedAtUtcMs,
  );
  return creation != 0 ? creation : a.item.id.compareTo(b.item.id);
}

DateTime? _readDay(String? value) =>
    value == null ? null : parseCivilDay(value);
DateTime? _readTime(int? value) => value == null ? null : localInstant(value);

ItemOccurrence baseOccurrence(LocalItem item) {
  if (item.repeat != null) return _repeatOccurrence(item, _anchor(item));
  final start = _readTime(item.startsAtUtcMs);
  final end = _readTime(item.endsAtUtcMs);
  return ItemOccurrence(
    item,
    day: start == null ? _readDay(item.civilDate) : civilDay(start),
    lastDay: _readDay(item.endCivilDate),
    start: start,
    end: end,
    completedAt: item.kind == ItemKind.todo ? item.completions[''] : null,
  );
}

DateTime _anchor(LocalItem item) =>
    parseCivilDay((item.civilDate ?? item.repeatAnchorDate)!);

int _step(LocalItem item) => item.repeat == RepeatFrequency.daily ? 1 : 7;

int _dateSpan(LocalItem item) => item.endCivilDate == null
    ? 0
    : parseCivilDay(item.endCivilDate!).difference(_anchor(item)).inDays;

DateTime _wallTime(DateTime day, int minutes) =>
    DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);

ItemOccurrence _repeatOccurrence(
  LocalItem item,
  DateTime day, {
  int? completedAt,
}) {
  final start = item.repeatStartMinute == null
      ? null
      : _wallTime(day, item.repeatStartMinute!);
  final end = item.repeatEndMinute == null
      ? null
      : _wallTime(
          shiftDay(day, item.repeatEndDayOffset ?? 0),
          item.repeatEndMinute!,
        );
  final dated = item.precision != TimePrecision.unknown;
  return ItemOccurrence(
    item,
    day: dated ? day : null,
    lastDay: item.endCivilDate == null ? null : shiftDay(day, _dateSpan(item)),
    start: start,
    end: start != null && end != null && !end.isAfter(start) ? null : end,
    completionKey: item.kind == ItemKind.todo ? civilKey(day) : null,
    completedAt: completedAt,
  );
}

bool canCompleteTodo(LocalItem item, String? occurrenceDate) {
  if (item.repeat == null) return occurrenceDate == null;
  if (occurrenceDate == null || !LocalItem.isCivilDate(occurrenceDate)) {
    return false;
  }
  final distance = parseCivilDay(
    occurrenceDate,
  ).difference(_anchor(item)).inDays;
  final until = item.repeatUntil;
  return distance >= 0 &&
      distance % _step(item) == 0 &&
      (until == null || occurrenceDate.compareTo(until) <= 0);
}

Iterable<ItemOccurrence> calendarDeadlines(
  Iterable<LocalItem> items,
  DateTime first,
  DateTime last,
) sync* {
  for (final item in items.where((item) => item.kind == ItemKind.todo)) {
    if (item.precision == TimePrecision.unknown) continue;
    if (item.repeat == null) {
      final occurrence = baseOccurrence(item);
      final day = occurrence.day!;
      if (!day.isBefore(first) && !day.isAfter(last)) yield occurrence;
      continue;
    }
    final anchor = _anchor(item);
    final step = _step(item);
    final distance = first.difference(anchor).inDays;
    final start = distance <= 0 ? 0 : (distance + step - 1) ~/ step * step;
    for (
      var date = shiftDay(anchor, start);
      !date.isAfter(last);
      date = shiftDay(date, step)
    ) {
      if (item.repeatUntil != null &&
          civilKey(date).compareTo(item.repeatUntil!) > 0) {
        break;
      }
      yield _repeatOccurrence(
        item,
        date,
        completedAt: item.completions[civilKey(date)],
      );
    }
  }
}

List<ItemOccurrence> pendingTodos(Iterable<LocalItem> items, DateTime now) {
  final result = <ItemOccurrence>[];
  for (final item in items.where((item) => item.kind == ItemKind.todo)) {
    if (item.repeat == null) {
      if (!item.completions.containsKey('')) result.add(baseOccurrence(item));
      continue;
    }
    // One pending occurrence per series. Earlier incomplete instances remain
    // actionable and completion advances only the selected series occurrence.
    var day = _anchor(item);
    while (item.completions.containsKey(civilKey(day))) {
      day = shiftDay(day, _step(item));
    }
    if (item.repeatUntil != null &&
        civilKey(day).compareTo(item.repeatUntil!) > 0) {
      continue;
    }
    if (item.precision != TimePrecision.unknown ||
        !day.isAfter(civilDay(now))) {
      result.add(_repeatOccurrence(item, day));
    }
  }
  return result..sort((a, b) {
    final group = dueGroup(a, now).index.compareTo(dueGroup(b, now).index);
    return group != 0 ? group : compareOccurrences(a, b);
  });
}

List<ItemOccurrence> completedTodos(Iterable<LocalItem> items) {
  final result = <ItemOccurrence>[];
  for (final item in items.where((item) => item.kind == ItemKind.todo)) {
    for (final entry in item.completions.entries) {
      if (entry.key.isNotEmpty && item.repeat != null) {
        result.add(
          _repeatOccurrence(
            item,
            parseCivilDay(entry.key),
            completedAt: entry.value,
          ),
        );
      } else {
        final base = baseOccurrence(item);
        result.add(
          ItemOccurrence(
            item,
            day: entry.key.isEmpty ? base.day : parseCivilDay(entry.key),
            start: entry.key.isEmpty ? base.start : null,
            completionKey: entry.key.isEmpty ? null : entry.key,
            completedAt: entry.value,
          ),
        );
      }
    }
  }
  return result..sort((a, b) {
    final time = b.completedAt!.compareTo(a.completedAt!);
    return time != 0 ? time : compareOccurrences(a, b);
  });
}

List<ItemOccurrence> scheduleForDay(Iterable<LocalItem> items, DateTime now) {
  final day = civilDay(now);
  final midnight = DateTime(day.year, day.month, day.day);
  final nextMidnight = DateTime(day.year, day.month, day.day + 1);
  bool overlaps(ItemOccurrence entry) {
    if (entry.start case final start?) {
      return start.isBefore(nextMidnight) &&
          (entry.end?.isAfter(midnight) ?? !start.isBefore(midnight));
    }
    if (entry.day case final date?) {
      return !date.isAfter(day) && !(entry.lastDay ?? date).isBefore(day);
    }
    return false;
  }

  final result = <ItemOccurrence>[];
  for (final item in items.where((item) => item.kind != ItemKind.todo)) {
    if (item.repeat == null) {
      final entry = baseOccurrence(item);
      if (overlaps(entry)) result.add(entry);
      continue;
    }
    final anchor = _anchor(item);
    final step = _step(item);
    final span = item.repeatEndDayOffset ?? _dateSpan(item);
    final until = _readDay(item.repeatUntil);
    final earliest = shiftDay(day, -span).difference(anchor).inDays;
    final initialOffset = earliest <= 0
        ? 0
        : ((earliest + step - 1) ~/ step) * step;
    for (
      var date = shiftDay(anchor, initialOffset);
      !date.isAfter(day) && (until == null || !date.isAfter(until));
      date = shiftDay(date, step)
    ) {
      final entry = _repeatOccurrence(item, date);
      if (overlaps(entry)) result.add(entry);
    }
  }
  return result..sort(compareOccurrences);
}

/// Null means the known end was reached or the civil exam day is past.
String? examCountdown(ItemOccurrence entry, DateTime now) => entry.day == null
    ? null
    : examCountdownAt(
        day: entry.day!,
        start: entry.start,
        end: entry.end,
        now: now,
      );

String? examCountdownAt({
  required DateTime day,
  required DateTime? start,
  required DateTime? end,
  required DateTime now,
}) {
  if (end != null && !end.isAfter(now)) return null;
  if (start != null && !start.isAfter(now) && end != null) return '进行中';
  final days = civilDay(
    start?.toLocal() ?? day,
  ).difference(civilDay(now)).inDays;
  if (days < 0) return null;
  if (days > 0) return '$days 天';
  if (start == null) return '今天 · 开始时间未定';
  if (!start.isAfter(now)) return '今天 · 结束时间未定';
  final minutes = (start.difference(now).inMilliseconds / 60000).ceil();
  if (minutes < 60) return '$minutes 分钟';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分钟';
}
