/// 考试安排。
///
/// 教务考试页是服务端渲染的 HTML 表格，不是 JSON，因此这里的数据来自 DOM 解析。
///
/// 座位号仅在页面明确提供时保留，与地点分开。
library;

import '../core/dates.dart';
import '../core/text.dart';

/// 一场考试。
class ParsedExam {
  ParsedExam({
    required this.rowIndex,
    required this.date,
    required this.startMinute,
    required this.endMinute,
    required this.rawTimeText,
    this.name,
    this.courseCode,
    this.officialKey,
    this.type,
    this.seatNumber,
    this.locationParts = const <String>[],
    this.finished = false,
    this.finishedKnown = true,
  });

  /// 在 `#exams tbody tr` 里的下标（0 基，已剔除表头行）。
  final int rowIndex;

  final String? name;
  final String? courseCode;
  final String? officialKey;

  /// 考试类型（`期末` / `补考` …），来自 `.tag-span`。
  final String? type;
  final String? seatNumber;

  final DateTime date;

  /// 当天第几分钟。
  final int startMinute;
  final int endMinute;

  /// 原始时间文本，保留用于排错。
  final String rawTimeText;

  /// 地点片段（校区 / 楼栋 / 教室），保持页面上的顺序。
  final List<String> locationParts;

  /// 行上是否有 `finished` / `unfinished` 类。
  final bool finished;

  /// 是否读到了结束标记。读不到时 [finished] 为 false，但调用方应知道这是未知。
  final bool finishedKnown;

  String? get location =>
      locationParts.isEmpty ? null : locationParts.join(' ');

  /// 校区提示：只有片段以「校区」结尾时才给出，不做猜测。
  String? get campusHint {
    for (final part in locationParts) {
      if (part.endsWith('校区')) return part;
    }
    return null;
  }

  int get durationMinutes => endMinute - startMinute;

  /// 列表标题：带类型，避免「期末」与「补考」在列表里看起来是重复项。
  String get title {
    final base = name ?? '未知课程';
    if (type == null || type!.isEmpty) return base;
    return '$base（$type）';
  }

  /// 优先使用学期内的考试编号。无编号时只能识别同一场次的快照。
  ///
  /// 用「课程 + 日期 + 开始时刻 + 类型」而不是「行号」——行号会随页面排序变化。
  String get sourceId =>
      officialKey == null ? occurrenceId : 'jwxt:exam:id:$officialKey';
  String get occurrenceId =>
      'jwxt:exam:${shortHash(<String>[identityNorm(name ?? ''), civilKey(date), '$startMinute', identityNorm(type ?? '')].join('|'))}';

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceId': sourceId,
    'rowIndex': rowIndex,
    if (name != null) 'name': name,
    if (courseCode != null) 'courseCode': courseCode,
    if (type != null) 'type': type,
    if (seatNumber != null) 'seatNumber': seatNumber,
    'title': title,
    'date': civilKey(date),
    'startMinute': startMinute,
    'endMinute': endMinute,
    'startTime': formatMinuteOfDay(startMinute),
    'endTime': formatMinuteOfDay(endMinute),
    'rawTimeText': rawTimeText,
    if (locationParts.isNotEmpty) 'locationParts': locationParts,
    if (location != null) 'location': location,
    if (campusHint != null) 'campusHint': campusHint,
    'finished': finished,
    'finishedKnown': finishedKnown,
  };
}
