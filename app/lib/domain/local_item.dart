import 'location_display.dart';

enum ItemKind { schedule, todo, exam }

enum ItemSource { manual, official }

enum TimePrecision { unknown, date, minute }

enum DataCompleteness { unknown, partial, complete }

enum RepeatFrequency { daily, weekly }

typedef Subtask = ({String title, bool done});

/// A canonical local record. Calendar dates are civil dates (YYYY-MM-DD).
/// Minute-precision instants and mutation timestamps are Unix UTC milliseconds.
class LocalItem {
  const LocalItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.source,
    required this.precision,
    required this.completeness,
    required this.updatedAtUtcMs,
    this.sourceRecordId,
    this.civilDate,
    this.startsAtUtcMs,
    this.endsAtUtcMs,
    this.revision = 1,
    this.deletedAtUtcMs,
    this.createdAtUtcMs,
    this.endCivilDate,
    this.allDay = false,
    this.location,
    this.notes,
    this.color,
    this.courseId,
    this.repeat,
    this.repeatAnchorDate,
    this.repeatUntil,
    this.repeatStartMinute,
    this.repeatEndMinute,
    this.repeatEndDayOffset,
    this.reminderMinutes,
    this.subtasks = const [],
    this.completions = const {},
  });

  final String id;
  final ItemKind kind;
  final String title;
  final ItemSource source;
  final String? sourceRecordId;
  final TimePrecision precision;
  final String? civilDate;
  final int? startsAtUtcMs;
  final int? endsAtUtcMs;
  final DataCompleteness completeness;
  final int updatedAtUtcMs;
  final int revision;
  final int? deletedAtUtcMs;
  // Null is accepted for callers from Phase 1. Persistence uses updatedAt.
  final int? createdAtUtcMs;
  final String? endCivilDate;
  final bool allDay;
  final String? location;
  String? get displayLocation => courseDisplayLocation(location);
  final String? notes;
  final int? color;
  final String? courseId;
  final RepeatFrequency? repeat;
  final String? repeatAnchorDate;
  final String? repeatUntil;
  final int? repeatStartMinute;
  final int? repeatEndMinute;
  final int? repeatEndDayOffset;
  // Null means inherit the category. An out-of-range offset also disables
  // delivery on older clients without changing the sync or storage format.
  static const maxReminderMinutes = 7 * 24 * 60;
  static const reminderOff = maxReminderMinutes + 1;
  static const defaultReminderMinutes = 30;

  static int newReminder(int? start, {int minutes = defaultReminderMinutes}) =>
      start == null ? reminderOff : minutes;

  final int? reminderMinutes;
  final List<Subtask> subtasks;

  /// The empty key represents a single task. Recurring completions use dates.
  final Map<String, int> completions;

  void validate() {
    if (id.trim().isEmpty || title.trim().isEmpty || revision < 1) {
      throw ArgumentError('An item requires a stable ID, title and revision.');
    }
    for (final date in [
      civilDate,
      endCivilDate,
      repeatAnchorDate,
      repeatUntil,
      ...completions.keys.where((key) => key.isNotEmpty),
    ].nonNulls) {
      if (!isCivilDate(date)) {
        throw ArgumentError.value(date, 'civilDate', 'Use a valid YYYY-MM-DD.');
      }
    }
    final validTime = switch (precision) {
      TimePrecision.unknown =>
        civilDate == null && startsAtUtcMs == null && endsAtUtcMs == null,
      TimePrecision.date =>
        civilDate != null && startsAtUtcMs == null && endsAtUtcMs == null,
      TimePrecision.minute =>
        civilDate != null &&
            (startsAtUtcMs != null ||
                (kind == ItemKind.exam && endsAtUtcMs != null)),
    };
    if (!validTime ||
        (startsAtUtcMs != null &&
            endsAtUtcMs != null &&
            endsAtUtcMs! <= startsAtUtcMs!) ||
        (allDay &&
            (kind != ItemKind.schedule || precision != TimePrecision.date)) ||
        (endCivilDate != null &&
            (!allDay || endCivilDate!.compareTo(civilDate!) < 0))) {
      throw ArgumentError('The recorded time must match its precision.');
    }
    final anchor = civilDate ?? repeatAnchorDate;
    if ((repeat != null && (kind == ItemKind.exam || anchor == null)) ||
        (repeatUntil != null &&
            (repeat == null || repeatUntil!.compareTo(anchor!) < 0)) ||
        (repeat != null &&
            precision == TimePrecision.minute &&
            repeatStartMinute == null) ||
        [
          repeatStartMinute,
          repeatEndMinute,
        ].nonNulls.any((minute) => minute < 0 || minute >= 1440) ||
        (repeatEndDayOffset != null && repeatEndDayOffset! < 0) ||
        (reminderMinutes != null && reminderMinutes! < 0) ||
        (kind != ItemKind.todo &&
            (subtasks.isNotEmpty || completions.isNotEmpty)) ||
        subtasks.any((task) => task.title.trim().isEmpty)) {
      throw ArgumentError('Invalid local item options.');
    }
  }

  static bool isCivilDate(String date) {
    final parsed = DateTime.tryParse(date);
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
        parsed != null &&
        parsed.toIso8601String().split('T').first == date;
  }
}

abstract interface class LocalItemRepository {
  Future<List<LocalItem>> listActive();
  Stream<List<LocalItem>> watchActive();
  Future<void> add(LocalItem item, {String? locationCampus});
  Future<bool> update(LocalItem item, {String? locationCampus});
  Future<bool> markDeleted(String id, int deletedAtUtcMs);
  Future<bool> setTodoCompletion(
    String id,
    String? occurrenceDate,
    bool completed,
    int changedAtUtcMs,
  );
}
