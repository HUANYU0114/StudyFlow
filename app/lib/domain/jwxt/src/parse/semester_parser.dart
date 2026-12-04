/// 学期解析。
///
/// 两个来源：
/// * `GET /student/ws/semester/get/{semesterId}` —— 标准 JSON；
/// * 课表页/成绩页 HTML 里的 `var semesters = JSON.parse('…')` —— **不是接口**，
///   只能正则抽取 JS 变量再反转义（见调研 02 §3）。
library;

import 'dart:convert';

import '../core/dates.dart';
import '../core/diagnostics.dart';
import '../core/payload.dart';
import '../core/result.dart';
import '../core/text.dart';
import '../model/term.dart';

/// 从课表页 / 成绩页 HTML 里抽学期列表。
ParseResult<List<TermRef>> parseSemesterListFromHtml(
  String html, {
  Map<String, int> maxObservedWeeks = const <String, int>{},
}) {
  final report = ParseReport();
  final items = _extractSemesterItems(html, report);
  if (items == null) {
    return ParseResult<List<TermRef>>(
      status: SourceStatus.malformed,
      report: report,
    );
  }
  final terms = <TermRef>[];
  for (var index = 0; index < items.length; index++) {
    final term = buildTermRef(
      items[index],
      report,
      path: 'semesters[$index]',
      maxObservedWeek: _maxWeekFor(items[index], maxObservedWeeks),
    );
    if (term != null) terms.add(term);
  }
  report.setCount('semester.declared', items.length);
  report.setCount('semester.accepted', terms.length);
  return ParseResult<List<TermRef>>(
    status: SourceStatus.ok,
    report: report,
    value: List<TermRef>.unmodifiable(terms),
  );
}

/// 解析学期详情接口（`/ws/semester/get/{id}`）。
ParseResult<TermRef> parseSemesterDetail(
  RawPayload payload, {
  int? maxObservedWeek,
}) {
  final report = ParseReport();
  final status = classifyPayload(payload);
  if (status != SourceStatus.ok) {
    report.add(
      _codeForStatus(status),
      '学期详情响应不可用：${status.label}',
      path: payload.source,
      hint: status == SourceStatus.authFailure ? '需要重新登录后重试' : null,
    );
    return ParseResult<TermRef>.failure(status, report);
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(payload.body);
  } on FormatException catch (error) {
    report.add(
      DiagnosticCode.malformedPayload,
      '学期详情不是合法 JSON：${error.message}',
      path: payload.source,
    );
    return ParseResult<TermRef>.failure(SourceStatus.malformed, report);
  }

  final map = _asMap(_unwrapData(decoded, report, payload.source));
  if (map == null) {
    report.add(
      DiagnosticCode.malformedPayload,
      '学期详情不是对象',
      path: payload.source,
    );
    return ParseResult<TermRef>.failure(SourceStatus.malformed, report);
  }

  final term = buildTermRef(
    map,
    report,
    path: payload.source,
    maxObservedWeek: maxObservedWeek,
  );
  if (term == null) {
    return ParseResult<TermRef>.failure(SourceStatus.malformed, report);
  }
  return ParseResult<TermRef>(
    status: SourceStatus.ok,
    report: report,
    value: term,
  );
}

/// 由一条学期记录构造 [TermRef]。缺关键字段时返回 null 并记 error。
TermRef? buildTermRef(
  Map<String, Object?> item,
  ParseReport report, {
  String path = 'semester',
  int? maxObservedWeek,
}) {
  final termId = _idText(item['id']);
  if (termId == null) {
    report.add(
      DiagnosticCode.termIdMissing,
      '缺少学期 ID，无法建立稳定标识',
      path: '$path.id',
    );
    return null;
  }

  final startRaw = item['startDate'];
  final endRaw = item['endDate'];
  final startDate = tryParseCivilDate(startRaw);
  final endDate = tryParseCivilDate(endRaw);
  if (startDate == null || endDate == null) {
    report.add(
      DiagnosticCode.termDateMissing,
      '学期起止日期缺失或无法解析（startDate=$startRaw, endDate=$endRaw）',
      path: path,
      hint: '学期日期是周次计算的基准，缺失时整学期课表都无法定位到具体日期',
    );
    return null;
  }
  if (endDate.isBefore(startDate)) {
    report.add(
      DiagnosticCode.termRangeInvalid,
      '学期结束日期早于开始日期（$endRaw < $startRaw）',
      path: path,
    );
    return null;
  }

  final code = nullIfBlank(item['code'] as String?);
  final nameZh = nullIfBlank((item['nameZh'] ?? item['name']) as String?);

  // 季别：优先按学期编号判定（校方自己的口径），编号不可用时才按日期推断。
  var seasonInferred = false;
  var season = TermSeason.autumn;
  var startYear = 0;
  final parsedCode = code == null ? null : parseTermCode(code);
  final inferred = inferSeasonFromDate(startDate);
  if (parsedCode != null) {
    season = parsedCode.season;
    startYear = parsedCode.startYear;
    if (parsedCode.season != inferred) {
      report.add(
        DiagnosticCode.termSeasonConflict,
        '学期编号（$code）判定的季别与起始日期推断不一致，采用编号口径',
        path: '$path.code',
        hint: '若校历口径特殊（如夏季学期），请人工确认',
      );
    }
  } else {
    season = inferred;
    seasonInferred = true;
    startYear = startDate.month >= 7 ? startDate.year : startDate.year - 1;
    report.add(
      DiagnosticCode.termCodeUnparsable,
      '学期编号${code == null ? '缺失' : '（$code）无法识别'}，季别与学年按起始日期推断',
      path: '$path.code',
    );
  }

  final firstWeekMonday = mondayOf(startDate);
  var weekCount = daysBetween(firstWeekMonday, endDate) ~/ 7 + 1;
  if (weekCount < 1) weekCount = 1;
  final observed = maxObservedWeek;
  if (observed != null && observed > weekCount) {
    report.add(
      DiagnosticCode.termWeekCountRaised,
      '课表中出现第 $observed 周，超出按结束日期推算的 $weekCount 周，已放宽学期周数',
      path: '$path.weekCount',
      hint: '通常说明教务 endDate 不含考试周，或跨学期选课',
    );
    weekCount = observed;
  }

  return TermRef(
    termId: termId,
    code: code,
    nameZh: nameZh,
    startYear: startYear,
    season: season,
    startDate: civilDay(startDate),
    endDate: civilDay(endDate),
    firstWeekMonday: firstWeekMonday,
    weekCount: weekCount,
    maxObservedWeek: observed,
    seasonInferred: seasonInferred,
  );
}

DiagnosticCode _codeForStatus(SourceStatus status) => switch (status) {
  SourceStatus.ok => DiagnosticCode.unexpectedShape,
  SourceStatus.emptyResponse => DiagnosticCode.emptyResponse,
  SourceStatus.authFailure => DiagnosticCode.authFailure,
  SourceStatus.httpError => DiagnosticCode.httpError,
  SourceStatus.malformed => DiagnosticCode.malformedPayload,
};

int? _maxWeekFor(Map<String, Object?> item, Map<String, int> maxObservedWeeks) {
  final id = _idText(item['id']);
  if (id == null) return null;
  return maxObservedWeeks[id];
}

String? _idText(Object? value) {
  if (value == null) return null;
  if (value is String) return nullIfBlank(value);
  if (value is int) return '$value';
  if (value is double && value == value.roundToDouble()) {
    return '${value.toInt()}';
  }
  return nullIfBlank(value.toString());
}

Map<String, Object?>? _asMap(Object? value) {
  if (value is Map) return Map<String, Object?>.from(value);
  return null;
}

Object? _unwrapData(Object? decoded, ParseReport report, String path) {
  if (decoded is Map) {
    final map = Map<String, Object?>.from(decoded);
    if (map.containsKey('id') || map.containsKey('startDate')) return map;
    final data = map['data'];
    if (data != null) {
      report.add(
        DiagnosticCode.unexpectedEnvelope,
        '学期详情包裹在 data 字段里，已解包',
        path: path,
      );
      return data;
    }
    return map;
  }
  return decoded;
}

/// 从 HTML 中抽取 `semesters` 变量。
List<Map<String, Object?>>? _extractSemesterItems(
  String html,
  ParseReport report,
) {
  final jsonParsed =
      _jsonParseSingleQuotePattern.firstMatch(html) ??
      _jsonParseDoubleQuotePattern.firstMatch(html);
  if (jsonParsed != null) {
    final literal = jsonParsed.group(1)!;
    final decoded = _decodeJsonText(jsUnescape(literal));
    final items = _asItemList(decoded);
    if (items != null) return items;
    report.add(
      DiagnosticCode.semesterListUnparsable,
      'semesters 变量存在但内容不是学期数组',
      path: 'semesters',
    );
    return null;
  }

  final rawArray = _rawArrayPattern.firstMatch(html);
  if (rawArray != null) {
    final decoded = _decodeJsonText(rawArray.group(1)!);
    final items = _asItemList(decoded);
    if (items != null) return items;
    report.add(
      DiagnosticCode.semesterListUnparsable,
      'semesters 数组字面量无法解析',
      path: 'semesters',
    );
    return null;
  }

  report.add(
    DiagnosticCode.semesterListMissing,
    '页面里找不到 semesters 变量',
    path: 'html',
    hint: '校方改版后变量名可能变化，或该页需要登录后才渲染',
  );
  return null;
}

/// `var semesters = JSON.parse('…')`：单引号与双引号两种写法分开写，
/// 因为字符串内部会出现另一种引号（JSON 的键都是双引号），共用字符类会提前截断。
final RegExp _jsonParseSingleQuotePattern = RegExp(
  r'''(?:var|const|let)\s+semesters\s*=\s*JSON\.parse\(\s*'((?:[^'\\]|\\.)*)'\s*\)''',
  dotAll: true,
);

final RegExp _jsonParseDoubleQuotePattern = RegExp(
  r'''(?:var|const|let)\s+semesters\s*=\s*JSON\.parse\(\s*"((?:[^"\\]|\\.)*)"\s*\)''',
  dotAll: true,
);

final RegExp _rawArrayPattern = RegExp(
  r'(?:var|const|let)\s+semesters\s*=\s*(\[[\s\S]*?\])\s*;',
);

Object? _decodeJsonText(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

List<Map<String, Object?>>? _asItemList(Object? decoded) {
  if (decoded is! List) return null;
  final result = <Map<String, Object?>>[];
  for (final item in decoded) {
    if (item is Map) result.add(Map<String, Object?>.from(item));
  }
  return result;
}
