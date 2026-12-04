import 'academic.dart';
import 'academic_projection.dart';
import 'item_timing.dart';

/// A week column begins at 06:00 local time and ends at the following 06:00.
/// Coordinates are wall-clock minutes on a continuous, 24-hour display axis.
class WeekDisplayDay {
  WeekDisplayDay(this.date)
    : from = DateTime(date.year, date.month, date.day, firstMinute ~/ 60),
      until = DateTime(date.year, date.month, date.day + 1, firstMinute ~/ 60);

  static const firstMinute = 6 * 60;
  static const lastMinute = firstMinute + 1440;

  final DateTime date;
  final DateTime from;
  final DateTime until;

  static DayRange queryRange(DayRange week) =>
      DayRange(week.first, shiftDay(week.last, 1));

  static int axisMinute(int clockMinute) =>
      clockMinute < firstMinute ? clockMinute + 1440 : clockMinute;

  int minute(DateTime value) =>
      value.hour * 60 + value.minute + (civilDay(value) == date ? 0 : 1440);

  bool contains(CalendarEntry entry) {
    final time = entry.calendarTime;
    if (time == null) return entry.days?.contains(date) ?? false;
    if (!time.isBefore(until)) return false;
    final end = entry.end;
    if (entry.start != null && end != null && end.isAfter(time)) {
      return end.isAfter(from);
    }
    return !time.isBefore(from);
  }
}

typedef CalendarSpan = ({CalendarEntry entry, int start, int end});
typedef CalendarLane = ({CalendarSpan span, int lane, int count});

List<CalendarLane> calendarLanes(List<CalendarSpan> spans) {
  final ordered = [...spans]
    ..sort((a, b) {
      final time = a.start.compareTo(b.start);
      return time == 0 ? b.end.compareTo(a.end) : time;
    });
  final result = <CalendarLane>[];
  final group = <({CalendarSpan span, int lane})>[];
  final ends = <int>[];
  var groupEnd = -1;
  void flush() {
    for (final entry in group) {
      result.add((span: entry.span, lane: entry.lane, count: ends.length));
    }
    group.clear();
    ends.clear();
  }

  for (final span in ordered) {
    if (span.start >= groupEnd) {
      flush();
      groupEnd = span.end;
    }
    if (span.end > groupEnd) groupEnd = span.end;
    final available = ends.indexWhere((end) => end <= span.start);
    final lane = available == -1 ? ends.length : available;
    if (lane == ends.length) {
      ends.add(span.end);
    } else {
      ends[lane] = span.end;
    }
    group.add((span: span, lane: lane));
  }
  flush();
  return result;
}

Map<int, List<String>> calendarPeriods(
  AcademicSnapshot snapshot,
  DateTime date,
) {
  final profiles =
      snapshot
          .of<CampusBells>()
          .where(
            (record) =>
                record.data.dates.contains(date) &&
                snapshot
                        .read<AcademicTerm>(record.termId)
                        ?.data
                        .dates
                        .contains(date) ==
                    true,
          )
          .toList()
        ..sort((a, b) {
          final starts = b.data.dates.first.compareTo(a.data.dates.first);
          return starts != 0 ? starts : b.updatedAt.compareTo(a.updatedAt);
        });
  final used = <(String?, String?)>{};
  final result = <int, List<String>>{};
  for (final record in profiles) {
    final data = record.data;
    if (!used.add((record.termId, campusKey(data.campus)))) continue;
    for (final entry in data.periods.entries) {
      (result[entry.value.first!] ??= []).add(
        '${snapshot.campusLabel(data.campus)} · 第 ${entry.key} 节',
      );
    }
  }
  return result;
}
