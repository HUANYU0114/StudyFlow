/// 课表实体：课程 + 排课。
///
/// 对应 StudyFlow 的 `CourseDetails` + `CoursePattern`。
/// 这里额外保留了**原始 activity 字典**，因为 `weekIndexes` 之外还有一些
/// 未经证实、但将来可能用到的字段；保留原始记录比事后回头再抓一次便宜得多。
library;

import '../core/text.dart';
import 'weeks.dart';

/// 一条排课（同一门课在同一星期、同一节次、同一组周次下的一次「排法」）。
class ParsedPattern {
  ParsedPattern({
    required this.rawIndex,
    required this.sourceId,
    required this.weekday,
    required this.startUnit,
    required this.endUnit,
    required this.weeks,
    this.campus,
    this.building,
    this.room,
    this.location,
    this.teacher,
    this.classKey,
    this.rawCourseCode,
    this.lessonCode,
    this.notes,
    List<int> duplicateRawIndexes = const <int>[],
  }) : duplicateRawIndexes = List<int>.unmodifiable(duplicateRawIndexes);

  /// 在门户 `activities[]` 里的下标，便于对照原始响应定位问题。
  final int rawIndex;

  /// 稳定标识（见 `identity/stable_id.dart`）。
  final String sourceId;

  /// 1=周一 … 7=周日，与 Dart `DateTime.weekday`、教务 `weekday` 同口径。
  final int weekday;

  final int startUnit;
  final int endUnit;
  final TeachingWeeksDraft weeks;

  final String? campus;
  final String? building;
  final String? room;

  /// `building` 与 `room` 拼接后的展示串（去重，不重复写楼名）。
  final String? location;

  final String? teacher;

  /// 教学班标识（门户若下发班级/教学班字段则填，否则 null）。
  final String? classKey;
  final String? rawCourseCode;
  final String? lessonCode;

  final String? notes;

  /// 与它完全重复、已被合并的本条其他原始下标（不丢信息，只去冗余）。
  final List<int> duplicateRawIndexes;

  /// 是否具备导入条件：周次必须显式可解析。
  bool get isImportable => weeks.isResolved;

  /// 内容指纹（不含周次——周次在 [sourceId] 里）。
  ///
  /// 用于「同一条排课，官方改了什么」的判定，以及 overlay 是否过期。
  String get contentHash => shortHash(
    <String>[
      '$weekday',
      '$startUnit',
      '$endUnit',
      campus ?? '',
      building ?? '',
      room ?? '',
      teacher ?? '',
    ].join('|'),
  );

  /// StudyFlow `CoursePattern.toJson()` 的字段形状。
  Map<String, Object?> toStudyFlowJson() => <String, Object?>{
    'weekday': weekday,
    'weeks': weeks.toStudyFlowJson(),
    'time': <String, Object?>{
      'kind': 'periods',
      'first': startUnit,
      'last': endUnit,
    },
    'campus': campus,
    'location': location,
    if (room != null) 'officialRoom': room,
    if (building != null) 'officialBuilding': building,
    if (teacher != null) 'teacher': teacher,
    if (notes != null) 'notes': notes,
    if (rawCourseCode != null) 'rawCourseCode': rawCourseCode,
    if (lessonCode != null) 'lessonCode': lessonCode,
  };

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceId': sourceId,
    'rawIndex': rawIndex,
    if (duplicateRawIndexes.isNotEmpty)
      'duplicateRawIndexes': duplicateRawIndexes,
    'weekday': weekday,
    'startUnit': startUnit,
    'endUnit': endUnit,
    'weeks': <String, Object?>{
      'fidelity': weeks.fidelity.name,
      'encoded': weeks.encoded,
      'label': weeks.label,
      if (weeks.dropped.isNotEmpty) 'dropped': weeks.dropped,
    },
    if (campus != null) 'campus': campus,
    if (building != null) 'building': building,
    if (room != null) 'room': room,
    if (location != null) 'location': location,
    if (teacher != null) 'teacher': teacher,
    if (classKey != null) 'classKey': classKey,
    'importable': isImportable,
    'contentHash': contentHash,
  };
}

/// 一门课（可能对应多条排课）。
class ParsedCourse {
  ParsedCourse({
    required this.sourceId,
    required this.name,
    required List<ParsedPattern> patterns,
    this.code,
    this.teacherText,
    this.credits,
    this.campus,
    this.location,
    this.isOnline = false,
    List<String> onlineMarkers = const <String>[],
    this.notes,
    List<Map<String, Object?>> rawActivities = const <Map<String, Object?>>[],
  }) : patterns = List<ParsedPattern>.unmodifiable(patterns),
       onlineMarkers = List<String>.unmodifiable(onlineMarkers),
       rawActivities = List<Map<String, Object?>>.unmodifiable(rawActivities);

  /// 课程级稳定标识。
  final String sourceId;

  final String name;
  final String? code;
  final String? teacherText;

  /// 学分。**缺失就是 null，绝不用 0 兜底**——0 学分与未知学分是两件事。
  final double? credits;

  final String? campus;
  final String? location;

  /// 是否网课。
  ///
  /// 注意：这里**不丢弃**网课。翱翔助手的做法是把网课排除出课表，但那是它的
  /// 产品选择；StudyFlow 的要求是保留有效数据，所以这里只打标记。
  final bool isOnline;

  /// 触发网课判定的关键词，便于 UI 解释「为什么标成网课」。
  final List<String> onlineMarkers;

  final String? notes;

  /// 该课全部排课（含周次缺失、暂不可导入的）。
  final List<ParsedPattern> patterns;

  /// 门户原始 activity 字典，原样保留。
  final List<Map<String, Object?>> rawActivities;

  List<ParsedPattern> get importablePatterns =>
      patterns.where((pattern) => pattern.isImportable).toList(growable: false);

  /// 是否存在「周次没解析出来」的排课。为 true 时，该课不能参与删除判定，
  /// 否则会把「没解析到」当成「官方已删除」，误删用户数据。
  bool get hasUnresolvedWeeks => patterns.any((p) => !p.isImportable);

  int get weekCountCovered => patterns
      .where((p) => p.isImportable)
      .expand((p) => p.weeks.weeks)
      .toSet()
      .length;

  /// 课程级内容指纹：只覆盖课程属性，不覆盖排课。
  String get contentHash => shortHash(
    <String>[
      name,
      code ?? '',
      teacherText ?? '',
      credits == null ? 'null' : formatNumber(credits!),
      campus ?? '',
      location ?? '',
    ].join('|'),
  );

  /// StudyFlow `CourseDetails.toJson()` 的字段形状。
  Map<String, Object?> toStudyFlowJson() => <String, Object?>{
    'name': name,
    'code': code,
    'teacher': teacherText,
    'credits': credits,
    'campus': campus,
    'location': location,
    'color': null,
    'notes': notes,
  };

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceId': sourceId,
    'name': name,
    if (code != null) 'code': code,
    if (teacherText != null) 'teacher': teacherText,
    if (credits != null) 'credits': credits,
    if (campus != null) 'campus': campus,
    if (location != null) 'location': location,
    'isOnline': isOnline,
    if (onlineMarkers.isNotEmpty) 'onlineMarkers': onlineMarkers,
    'contentHash': contentHash,
    'hasUnresolvedWeeks': hasUnresolvedWeeks,
    'patterns': <Object?>[for (final p in patterns) p.toJson()],
  };
}

/// 与 StudyFlow `campusKey()` 同口径的归一化。
///
/// 主工程把校区折叠成 `campus:长安` 这种键；这里复刻同一套规则，
/// 保证两边对「同一校区」的判断一致。
String? studyFlowCampusKey(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  if (value.startsWith('campus:')) return value;
  final normalized = value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceFirst(RegExp(r'校区$'), '');
  return 'campus:$normalized';
}
