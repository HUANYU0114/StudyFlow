/// 成绩 JSON 解析。
///
/// 数据来源：
/// * `GET /student/for-std/grade/sheet/info/{studentId}?semester={sid}`
///   → `semesterId2studentGrades{ semesterId: [条目…] }`
/// * `GET /student/for-std/student-portrait/getMyGpa?studentAssoc={studentId}`
///   → `stdGpaRankDto.gpa`（学生级总 GPA，不是学期级）
///
/// 三条硬约束：
/// 1. `published == false` 的条目**保留**，只打标记——「教务处标了不采用」是信息，
///    不是垃圾；
/// 2. 学分缺失 → null，权重统计里单独计数，不做 0 学分兜底；
/// 3. 官方 GPA 只取校方给的数，本地加权分另算，两个口径分开输出。
library;

import 'dart:convert';

import '../core/diagnostics.dart';
import '../core/payload.dart';
import '../core/result.dart';
import '../core/text.dart';
import '../identity/stable_id.dart';
import '../model/grade.dart';
import 'html_text.dart';

/// 解析成绩单接口。
///
/// [officialGpa] 可选：由 [parseOfficialGpa] 单独解析后挂上。
ParseResult<GradeBatch> parseGradeSheets(
  RawPayload payload, {
  OfficialGpa? officialGpa,
}) {
  final report = ParseReport();
  final status = classifyPayload(payload);
  if (status != SourceStatus.ok) {
    report.add(
      switch (status) {
        SourceStatus.emptyResponse => DiagnosticCode.emptyResponse,
        SourceStatus.authFailure => DiagnosticCode.authFailure,
        SourceStatus.httpError => DiagnosticCode.httpError,
        _ => DiagnosticCode.malformedPayload,
      },
      '成绩响应不可用：${status.label}',
      path: payload.source,
    );
    return ParseResult<GradeBatch>.failure(status, report);
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(payload.body);
  } on FormatException catch (error) {
    report.add(
      DiagnosticCode.malformedPayload,
      '成绩响应不是合法 JSON：${error.message}',
      path: payload.source,
    );
    return ParseResult<GradeBatch>.failure(SourceStatus.malformed, report);
  }

  final byTerm = _extractGradeMap(decoded, report, payload.source);
  if (byTerm == null) {
    report.add(
      DiagnosticCode.malformedPayload,
      '找不到 semesterId2studentGrades 映射（可能校方改版）',
      path: payload.source,
    );
    return ParseResult<GradeBatch>.failure(SourceStatus.malformed, report);
  }

  final sheets = <GradeSheet>[];
  var totalEntries = 0;
  for (final entry in byTerm.entries) {
    final termId = entry.key;
    if (termId.trim().isEmpty) {
      report.add(
        DiagnosticCode.gradeTermKeyMissing,
        '成绩分组缺少学期 ID，仍保留记录但无法归属学期',
        path: 'semesterId2studentGrades',
      );
    }
    final rawList = entry.value;
    if (rawList is! List) {
      report.add(
        DiagnosticCode.unexpectedShape,
        '学期 $termId 的成绩不是数组（${rawList.runtimeType}）',
        path: 'semesterId2studentGrades[$termId]',
      );
      continue;
    }
    totalEntries += rawList.length;

    final grades = <ParsedGrade>[];
    for (var index = 0; index < rawList.length; index++) {
      final row = rawList[index];
      final nested = row is Map ? row['semester'] : null;
      final scopedId = nested is Map
          ? nested['id']
          : row is Map
          ? row['semesterId']
          : null;
      if (termId != unclassifiedGradeTerm &&
          scopedId != null &&
          scopedId.toString() != termId) {
        report.add(DiagnosticCode.unexpectedShape, '成绩学期与已读取的分组不符，已跳过。');
        continue;
      }
      final grade = _parseGrade(
        row,
        index,
        termId,
        report,
        'semesterId2studentGrades[$termId][$index]',
      );
      if (grade != null) grades.add(grade);
    }

    sheets.add(
      GradeSheet(termId: termId, grades: _dedupeGradeIds(grades, report)),
    );
  }

  report.setCount('grade.entries.total', totalEntries);
  report.setCount(
    'grade.entries.accepted',
    sheets.fold<int>(0, (sum, sheet) => sum + sheet.grades.length),
  );

  return ParseResult<GradeBatch>(
    status: SourceStatus.ok,
    report: report,
    value: GradeBatch(sheets: sheets, officialGpa: officialGpa),
  );
}

/// 解析校方总 GPA。
ParseResult<OfficialGpa> parseOfficialGpa(RawPayload payload) {
  final report = ParseReport();
  final status = classifyPayload(payload);
  if (status != SourceStatus.ok) {
    report.add(
      switch (status) {
        SourceStatus.emptyResponse => DiagnosticCode.emptyResponse,
        SourceStatus.authFailure => DiagnosticCode.authFailure,
        SourceStatus.httpError => DiagnosticCode.httpError,
        _ => DiagnosticCode.malformedPayload,
      },
      'GPA 响应不可用：${status.label}',
      path: payload.source,
    );
    return ParseResult<OfficialGpa>.failure(status, report);
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(payload.body);
  } on FormatException catch (error) {
    report.add(
      DiagnosticCode.malformedPayload,
      'GPA 响应不是合法 JSON：${error.message}',
      path: payload.source,
    );
    return ParseResult<OfficialGpa>.failure(SourceStatus.malformed, report);
  }

  final candidates = <_GpaCandidate>[];
  _collectGpaCandidates(decoded, '', candidates, 0);

  if (candidates.isEmpty) {
    report.add(
      DiagnosticCode.gpaMissing,
      '响应里找不到 gpa 字段',
      path: payload.source,
      hint: '不同账号/学期的响应包装不一致，需保留“无官方 GPA”状态而非填 0',
    );
    return ParseResult<OfficialGpa>(
      status: SourceStatus.ok,
      report: report,
      value: const OfficialGpa(
        value: null,
        raw: null,
        sourcePath: '',
        trusted: false,
      ),
    );
  }

  // 优先取 stdGpaRankDto 里的，其次取路径最短的。
  candidates.sort((a, b) {
    final aPreferred = a.path.toLowerCase().contains('stdgparank') ? 0 : 1;
    final bPreferred = b.path.toLowerCase().contains('stdgparank') ? 0 : 1;
    if (aPreferred != bPreferred) return aPreferred - bPreferred;
    final byDepth = a.depth.compareTo(b.depth);
    return byDepth != 0 ? byDepth : a.path.compareTo(b.path);
  });
  final chosen = candidates.first;

  if (chosen.depth > 2) {
    report.add(
      DiagnosticCode.gpaWrapperDeep,
      'GPA 埋在较深的包装里（${chosen.path}，层深 ${chosen.depth}）',
      path: payload.source,
      hint: '说明响应包装不统一，接入时不要写死固定路径',
    );
  }

  final value = parseFlexibleDouble(chosen.value);
  var trusted = value != null;
  if (value != null && (value < 0 || value > 5)) {
    trusted = false;
    report.add(
      DiagnosticCode.gpaOutOfRange,
      'GPA 取值 $value 超出 0-5 常见范围',
      path: chosen.path,
      hint: '仍然原样保留，但不要直接用于展示为「官方值」',
    );
  }
  if (value == null) {
    report.add(
      DiagnosticCode.gradeGpaUnparsable,
      'GPA 无法解析为数字：${chosen.value}',
      path: chosen.path,
    );
  }

  return ParseResult<OfficialGpa>(
    status: SourceStatus.ok,
    report: report,
    value: OfficialGpa(
      value: value,
      raw: chosen.value,
      sourcePath: chosen.path,
      trusted: trusted,
    ),
  );
}

ParsedGrade? _parseGrade(
  Object? value,
  int index,
  String termId,
  ParseReport report,
  String path,
) {
  if (value is! Map) {
    report.add(
      DiagnosticCode.gradeEntryNotObject,
      '成绩条目不是对象（${value.runtimeType}）',
      path: path,
    );
    return null;
  }
  final raw = Map<String, Object?>.from(value);

  final course = raw['course'] is Map
      ? Map<String, Object?>.from(raw['course'] as Map)
      : const <String, Object?>{};

  final name =
      _text(course['nameZh']) ??
      _text(raw['lessonNameZh']) ??
      _text(course['name']) ??
      _text(course['lessonNameZh']);
  if (name == null) {
    report.add(
      DiagnosticCode.gradeCourseMissing,
      '缺少课程名，无法建立成绩记录',
      path: '$path.course',
    );
    return null;
  }

  final creditsRaw = course['credits'];
  final credits = parseFlexibleDouble(creditsRaw);
  if (creditsRaw != null && credits == null) {
    report.add(
      DiagnosticCode.gradeCreditsMissing,
      '学分无法解析：$creditsRaw（保留原文，不按 0 计权）',
      path: '$path.course.credits',
    );
  } else if (creditsRaw == null) {
    report.add(
      DiagnosticCode.gradeCreditsMissing,
      '学分缺失（保留 null，不按 0 计权）',
      path: '$path.course.credits',
      severity: DiagnosticSeverity.warning,
    );
  }

  final published = raw['published'];
  final adopted = published is bool ? published : true;
  if (published is bool && !published) {
    report.add(
      DiagnosticCode.gradeUnpublishedRetained,
      '教务标记为未采用（published=false），记录保留但不计入统计',
      path: '$path.published',
      severity: DiagnosticSeverity.info,
    );
  }

  final gpaRaw = raw['gp'];
  final gpa = parseFlexibleDouble(gpaRaw);
  if (gpaRaw != null && gpa == null) {
    report.add(
      DiagnosticCode.gradeGpaUnparsable,
      '单科绩点无法解析：$gpaRaw',
      path: '$path.gp',
    );
  }

  final scoreText = _text(raw['gaGrade']);
  final score = _parseScore(scoreText);
  if (scoreText != null && score.numeric == null && score.label == null) {
    report.add(
      DiagnosticCode.gradeScoreUnparsable,
      '成绩字段既不是数字也不像等级：$scoreText',
      path: '$path.gaGrade',
    );
  }

  final detailHtml = _text(raw['gradeDetail']);
  final detailText = detailHtml == null ? null : htmlFragmentToText(detailHtml);
  final components = parseGradeComponents(detailText);
  if (detailText == null || detailText.isEmpty) {
    report.add(
      DiagnosticCode.gradeDetailMissing,
      '没有成绩构成明细',
      path: '$path.gradeDetail',
      severity: DiagnosticSeverity.info,
    );
  } else if (looksLikeUnstructuredDetail(detailText)) {
    report.add(
      DiagnosticCode.gradeDetailUnstructured,
      '成绩构成含百分比但无法拆成「项目(权重)：取值」，已保留原文',
      path: '$path.gradeDetail',
      severity: DiagnosticSeverity.info,
    );
  }

  final courseId = _text(course['id']);
  final courseCode = _text(course['code']) ?? _text(raw['courseCode']);

  return ParsedGrade(
    termId: termId,
    name: name,
    sourceId: gradeSourceId(termId: termId, courseId: courseId, name: name),
    courseId: courseId,
    courseCode: courseCode,
    credits: credits,
    creditsRaw: creditsRaw?.toString(),
    gpa: gpa,
    gpaRaw: gpaRaw?.toString(),
    scoreText: scoreText,
    scoreNumeric: score.numeric,
    gradeLabel: score.label,
    adopted: adopted,
    detailHtml: detailHtml,
    detailText: detailText,
    components: components,
    raw: raw,
  );
}

/// 成绩字段：数字就用数字，等级就保留等级，**不互相折算**。
({double? numeric, String? label}) _parseScore(String? text) {
  if (text == null || text.isEmpty) {
    return (numeric: null, label: null);
  }
  final direct = double.tryParse(text);
  if (direct != null) return (numeric: direct, label: null);

  // 「90分」这类只带单位的写法可以安全识别为数值；「优秀」不算。
  final stripped = text.replaceFirst(RegExp(r'\s*分$'), '');
  if (stripped != text) {
    final withUnit = double.tryParse(stripped);
    if (withUnit != null) return (numeric: withUnit, label: null);
  }
  return (numeric: null, label: text);
}

/// 同一学期里若出现重复的 sourceId（同课重修/多次考试），按内容指纹排序补序号。
List<ParsedGrade> _dedupeGradeIds(
  List<ParsedGrade> grades,
  ParseReport report,
) {
  final byId = <String, List<ParsedGrade>>{};
  for (final grade in grades) {
    byId.putIfAbsent(grade.sourceId, () => <ParsedGrade>[]).add(grade);
  }
  if (byId.values.every((list) => list.length == 1)) return grades;

  final result = <ParsedGrade>[];
  for (final entry in byId.entries) {
    if (entry.value.length == 1) {
      result.add(entry.value.first);
      continue;
    }
    final sorted = entry.value.toList()
      ..sort((a, b) => a.contentHash.compareTo(b.contentHash));
    for (var order = 0; order < sorted.length; order++) {
      final grade = sorted[order];
      if (order == 0) {
        result.add(grade);
        continue;
      }
      result.add(
        ParsedGrade(
          termId: grade.termId,
          name: grade.name,
          sourceId: withOrdinal(grade.sourceId, order + 1),
          courseId: grade.courseId,
          courseCode: grade.courseCode,
          credits: grade.credits,
          creditsRaw: grade.creditsRaw,
          gpa: grade.gpa,
          gpaRaw: grade.gpaRaw,
          scoreText: grade.scoreText,
          scoreNumeric: grade.scoreNumeric,
          gradeLabel: grade.gradeLabel,
          adopted: grade.adopted,
          detailHtml: grade.detailHtml,
          detailText: grade.detailText,
          components: grade.components,
          raw: grade.raw,
        ),
      );
      report.add(
        DiagnosticCode.patternKeyCollision,
        '同一课程在同一学期出现多条成绩（重修/多次考核），已加序号区分',
        path: 'semesterId2studentGrades[${grade.termId}]',
        severity: DiagnosticSeverity.info,
      );
    }
  }
  return result;
}

String? _text(Object? value) {
  if (value == null) return null;
  if (value is String) return nullIfBlank(value);
  if (value is num) return nullIfBlank(value.toString());
  return null;
}

Map<String, Object?>? _extractGradeMap(
  Object? decoded,
  ParseReport report,
  String path,
) {
  Object? current = decoded;
  for (var depth = 0; depth < 4; depth++) {
    if (current is! Map) return null;
    final map = Map<String, Object?>.from(current);
    final grades = map['semesterId2studentGrades'];
    if (grades is Map) return Map<String, Object?>.from(grades);
    final data = map['data'];
    if (data == null) return null;
    report.add(
      DiagnosticCode.unexpectedEnvelope,
      '成绩数据包裹在 data 字段里，已解包（层深 ${depth + 1}）',
      path: path,
    );
    current = data;
  }
  return null;
}

class _GpaCandidate {
  _GpaCandidate(this.path, this.value, this.depth);

  final String path;
  final Object? value;
  final int depth;
}

void _collectGpaCandidates(
  Object? node,
  String path,
  List<_GpaCandidate> out,
  int depth,
) {
  if (depth > 8) return;
  if (node is Map) {
    for (final entry in node.entries) {
      final key = entry.key.toString();
      final childPath = path.isEmpty ? key : '$path.$key';
      if (key.toLowerCase() == 'gpa' &&
          entry.value is! Map &&
          entry.value is! List) {
        out.add(_GpaCandidate(childPath, entry.value, depth));
        continue;
      }
      _collectGpaCandidates(entry.value, childPath, out, depth + 1);
    }
    return;
  }
  if (node is List) {
    for (var index = 0; index < node.length; index++) {
      _collectGpaCandidates(node[index], '$path[$index]', out, depth + 1);
    }
  }
}
