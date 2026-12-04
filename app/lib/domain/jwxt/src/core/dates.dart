/// 民用日期工具。
///
/// 刻意使用 **UTC 零点** 表示「某一天」，避免任何时区/夏令时把日期挪一天。
/// 对外只输出 `yyyy-MM-dd` 字符串，与 StudyFlow 的 `civilKey` 口径一致。
library;

/// 归一化到当天 UTC 零点。
DateTime civilDay(DateTime value) => DateTime.utc(
  value.year,
  value.month,
  value.day,
);

/// 构造 UTC 零点日期。月份/日溢出会被 DateTime 自动进位。
DateTime civilDate(int year, int month, int day) =>
    DateTime.utc(year, month, day);

/// `yyyy-MM-dd`。
String civilKey(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}

/// 偏移若干天（纯日期运算，不受时区影响）。
DateTime shiftDay(DateTime value, int days) =>
    DateTime.utc(value.year, value.month, value.day + days);

/// 两个日期相差的天数（`later - earlier`）。
int daysBetween(DateTime earlier, DateTime later) =>
    civilDay(later).difference(civilDay(earlier)).inDays;

/// 该日期所在周的周一（周一为一周之首，与教务 `weekday` 1-7 同口径）。
DateTime mondayOf(DateTime value) =>
    shiftDay(civilDay(value), -(civilDay(value).weekday - 1));

/// 解析 `yyyy-MM-dd` / `yyyy/MM/dd` / `yyyy.MM.dd` / `yyyyMMdd`，
/// 允许尾部带时间（`2026-09-01 00:00:00`）。
///
/// 只接受**合法历法日期**：`2026-02-30` 会被拒绝，而不是悄悄进位成 3 月 2 日。
DateTime? tryParseCivilDate(Object? value) {
  if (value == null) return null;
  if (value is int) return _fromEpoch(value);
  if (value is double) return _fromEpoch(value.round());
  if (value is! String) return null;

  final text = value.trim();
  if (text.isEmpty) return null;

  final match = _datePattern.firstMatch(text);
  if (match == null) return null;

  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;

  final result = DateTime.utc(year, month, day);
  // 反向校验：进位过的日期视为非法。
  if (result.year != year || result.month != month || result.day != day) {
    return null;
  }
  return result;
}

/// 秒级或毫秒级时间戳（教务偶尔直接下发毫秒）。
DateTime? _fromEpoch(int raw) {
  if (raw <= 0) return null;
  // 1e11 秒 ≈ 5138 年，因此大于它一定是毫秒。
  final millis = raw > 100000000000 ? raw : raw * 1000;
  return civilDay(DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true));
}

final RegExp _datePattern = RegExp(
  r'^(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})',
);

/// 解析 `HH:mm` / `H:mm` / `HH:mm:ss` / `HHmm`，返回当天第几分钟。
int? tryParseMinuteOfDay(String? value) {
  if (value == null) return null;
  final text = value.trim();
  if (text.isEmpty) return null;
  final match = _timePattern.firstMatch(text);
  if (match == null) return null;
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  if (hour > 23 || minute > 59) return null;
  return hour * 60 + minute;
}

final RegExp _timePattern = RegExp(r'^(\d{1,2}):(\d{2})');

/// 分钟数转 `HH:mm`。
String formatMinuteOfDay(int minute) {
  final hour = (minute ~/ 60).toString().padLeft(2, '0');
  final rest = (minute % 60).toString().padLeft(2, '0');
  return '$hour:$rest';
}

/// 该学期第 [week] 周 [weekday] 的日期（[firstWeek] 必须是第 1 周周一）。
DateTime? dateOfWeekday(DateTime firstWeek, int week, int weekday) {
  if (week < 1 || weekday < 1 || weekday > 7) return null;
  return shiftDay(mondayOf(firstWeek), (week - 1) * 7 + (weekday - 1));
}
