/// 学期。
///
/// 对应 StudyFlow 的 `AcademicTerm(season, dates: DayRange, firstWeek, weekCount)`
/// 加上父级 `AcademicYear(startYear)`。这里多存了一份教务原始字段（[code]、
/// [nameZh]、[startDate]、[endDate]）以便追溯与排错。
library;

import '../core/dates.dart';

/// 学期季别，与 StudyFlow 的 `TermSeason` 同名同序。
enum TermSeason { autumn, spring, summer }

/// 一个学期的定位信息。
class TermRef {
  TermRef({
    required this.termId,
    required this.startYear,
    required this.season,
    required this.startDate,
    required this.endDate,
    required this.firstWeekMonday,
    required this.weekCount,
    this.code,
    this.nameZh,
    this.maxObservedWeek,
    this.seasonInferred = false,
  });

  /// 教务内部学期 ID（不是 `2026-2027-1` 这种可读编号，且随学期变化）。
  final String termId;

  /// 可读编号，如 `2026-2027-1`。
  final String? code;

  /// 中文名，如 `2026-2027学年第一学期`。
  final String? nameZh;

  /// 学年起始年，用于生成 `AcademicYear`。
  final int startYear;

  final TermSeason season;

  /// 教务下发的学期起始日期（原样，不归一化）。
  final DateTime startDate;

  /// 教务下发的学期结束日期。
  ///
  /// 注意：口径可能包含考试周，因此由它推出的 [weekCount] 可能比实际教学周多。
  final DateTime endDate;

  /// 第 1 周周一。**一定是周一**，不是 `startDate` 本身。
  final DateTime firstWeekMonday;

  /// 学期总周数（含考试周，见 [endDate] 的说明）。
  final int weekCount;

  /// 从课表里观测到的最大周号；用于兜住「endDate 不含考试周」的反向偏差。
  final int? maxObservedWeek;

  /// [season] 是否由日期推断（而非由学期编号确定）。
  final bool seasonInferred;

  /// 第 [week] 周 [weekday]（1=周一）的日期。
  DateTime? dateOf(int week, int weekday) =>
      dateOfWeekday(firstWeekMonday, week, weekday);

  /// 某天属于第几周；不在学期范围内返回 null。
  int? weekOf(DateTime day) {
    final target = civilDay(day);
    if (target.isBefore(firstWeekMonday) || target.isAfter(civilDay(endDate))) {
      return null;
    }
    final week = daysBetween(firstWeekMonday, target) ~/ 7 + 1;
    return week <= weekCount ? week : null;
  }

  /// StudyFlow `AcademicTerm` 的 JSON 形状（字段名与主工程 `toJson` 完全一致）。
  Map<String, Object?> toStudyFlowTermJson() => <String, Object?>{
    'season': season.name,
    'first': civilKey(startDate),
    'last': civilKey(endDate),
    'firstWeek': civilKey(firstWeekMonday),
    'weekCount': weekCount,
  };

  /// StudyFlow `AcademicYear` 的 JSON 形状。
  Map<String, Object?> toStudyFlowYearJson() => <String, Object?>{
    'startYear': startYear,
  };

  Map<String, Object?> toJson() => <String, Object?>{
    'termId': termId,
    if (code != null) 'code': code,
    if (nameZh != null) 'nameZh': nameZh,
    'startYear': startYear,
    'season': season.name,
    'seasonInferred': seasonInferred,
    'startDate': civilKey(startDate),
    'endDate': civilKey(endDate),
    'firstWeekMonday': civilKey(firstWeekMonday),
    'weekCount': weekCount,
    if (maxObservedWeek != null) 'maxObservedWeek': maxObservedWeek,
  };

  @override
  String toString() =>
      'TermRef(${code ?? termId}, ${season.name}, ${civilKey(firstWeekMonday)}+${weekCount}w)';
}

/// 由学期编号（`2026-2027-1`）推断学年与季别。
///
/// 只认末尾段 `1/2/3`；认不出返回 null，交给调用方按日期推断并留诊断。
({int startYear, TermSeason season})? parseTermCode(String code) {
  final match = RegExp(r'^(\d{4})\s*-\s*(\d{4})\s*-\s*(\d{1,2})$').firstMatch(
    code.trim(),
  );
  if (match == null) return null;
  final startYear = int.parse(match.group(1)!);
  return switch (match.group(3)) {
    '1' => (startYear: startYear, season: TermSeason.autumn),
    '2' => (startYear: startYear, season: TermSeason.spring),
    '3' => (startYear: startYear, season: TermSeason.summer),
    _ => null,
  };
}

/// 按起始日期推断季别：7 月及以后算秋季学期，1-6 月算春季学期。
TermSeason inferSeasonFromDate(DateTime startDate) =>
    startDate.month >= 7 ? TermSeason.autumn : TermSeason.spring;
