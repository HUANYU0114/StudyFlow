/// 稳定标识（`sourceId`）。
///
/// StudyFlow 的 `refreshOfficial` 以 `(kind, sourceId)` 为主键做增量更新：
/// 同键同内容不写库，不同内容更新，缺席且 `complete` 则 tombstone。
/// 所以 `sourceId` 必须满足两条互相拉扯的要求：
///
/// 1. **跨次采集稳定**——同一实体今天和下周必须算出同一个键；
/// 2. **足够区分**——同一门课、同一节次但不同教学周/教学班的排课，必须不同键。
///
/// 取舍（写清楚，避免后人再猜）：
/// * 课程键用 `code`；无 code 时退化为 `name + teacher + campus` 的哈希。
/// * 排课键 = 课程键 + 星期 + 节次 + **周次签名** + 教学班。
///   周次进键是因为「同一课同一节次、A 班第 2-9 周、B 班第 10-17 周」必须共存；
///   周次一变就是另一组上课日，键跟着变是正确语义。
/// * **地点与教师不进排课键**——换教室不该让整条排课变成孤儿。
///   它们进的是内容指纹（`contentHash`），用来触发「官方已变更」提示。
library;

import '../core/text.dart';
import '../model/course.dart';
import '../model/term.dart';

/// 命名空间前缀。将来若接入别的数据源，用不同前缀即可共存。
const String jwxtNamespace = 'jwxt';

/// 课程级稳定标识。
///
/// * 有课程代码：`jwxt:{termId}:c:{code}`
/// * 无课程代码：`jwxt:{termId}:n:{nameHash}:t:{teacherHash}:k:{campus}`
///
/// 无代码时把教师与校区放进键里，是为了区分「同名但不同班」的课。
/// 代价：门户若改了任课教师，会生成新的课程键（旧键在完整导入时被 tombstone）。
/// 这个代价是刻意接受的——宁可多一条，也不要把两个班合成一门课。
String courseSourceId({
  required String termId,
  required String name,
  String? code,
  String? teacher,
  String? campus,
}) {
  final term = _segment(termId, fallback: 'term-unknown');
  final normalizedCode = code == null ? '' : _segment(code, fallback: '');
  if (normalizedCode.isNotEmpty) {
    return '$jwxtNamespace:$term:c:$normalizedCode';
  }
  final nameHash = shortHash(identityNorm(name));
  final teacherHash = teacher == null
      ? 'na'
      : shortHash(identityNorm(teacher));
  final campusSeg = _segment(studyFlowCampusKey(campus) ?? '', fallback: 'na');
  return '$jwxtNamespace:$term:n:$nameHash:t:$teacherHash:k:$campusSeg';
}

/// 排课级稳定标识。
///
/// `{courseSourceId}:p:{weekday}:{startUnit}-{endUnit}:{weeksSignature}[:x:{class}]`
///
/// [weeksSignature] 来自 `TeachingWeeksDraft.signature`；周次未解析时为 `w:?`，
/// 与任何真实周次都不相等——这样「周次未知」不会被误判成「与某条已知周次相同」。
String patternSourceId({
  required String courseSourceId,
  required int weekday,
  required int startUnit,
  required int endUnit,
  required String weeksSignature,
  String? classKey,
  String? campus,
}) {
  final weeks = weeksSignature.trim();
  final buffer = StringBuffer(courseSourceId)
    ..write(':p:')
    ..write(weekday)
    ..write(':')
    ..write(startUnit)
    ..write('-')
    ..write(endUnit)
    ..write(':')
    // 周次签名由本库生成（只含数字、`-`、`,`、`:`），原样写入以保持可读：
    // `…:p:3:5-6:w:2-9` 一眼能看出「周三 5-6 节、第 2-9 周」。
    ..write(weeks.isEmpty ? 'w-unknown' : weeks);
  if (classKey != null && classKey.trim().isNotEmpty) {
    buffer
      ..write(':x:')
      ..write(_segment(classKey, fallback: 'na'));
  }
  // 同一课程在不同校区的同名排课（极少）也应当分开。
  final campusSeg = _segment(studyFlowCampusKey(campus) ?? '', fallback: '');
  if (campusSeg.isNotEmpty) {
    buffer
      ..write(':k:')
      ..write(campusSeg);
  }
  return buffer.toString();
}

/// 成绩记录稳定标识。
///
/// 成绩接口不返回课程代码，只能用教务内部 `course.id`；两者都没有时退化为课程名哈希。
/// 同一学期同一门课出现多条（重修）时由调用方补 `#2`、`#3` 序号。
String gradeSourceId({
  required String termId,
  String? courseId,
  required String name,
}) {
  final term = _segment(termId, fallback: 'term-unknown');
  if (courseId != null && courseId.trim().isNotEmpty) {
    return '$jwxtNamespace:$term:g:${_segment(courseId, fallback: 'na')}';
  }
  return '$jwxtNamespace:$term:g:n:${shortHash(identityNorm(name))}';
}

/// 冲突消歧：给重复的键补一个稳定序号（按内容指纹排序后分配）。
String withOrdinal(String sourceId, int ordinal) =>
    ordinal <= 1 ? sourceId : '$sourceId#${ordinal.toString()}';

/// 把任意文本压成可以安全放进标识的片段。
String _segment(String input, {required String fallback}) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return fallback;
  final cleaned = trimmed
      .replaceAll(RegExp(r'[:\s|]+'), '_')
      .replaceAll(RegExp(r'[#]+'), '_');
  return cleaned.isEmpty ? fallback : cleaned;
}

/// 便于把学期 ID 直接用进键里（保留可读性，去掉不能出现的字符）。
String termSegment(TermRef term) =>
    _segment(term.termId, fallback: term.code ?? 'term-unknown');
