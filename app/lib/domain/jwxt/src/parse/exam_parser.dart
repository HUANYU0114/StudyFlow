/// 考试 HTML 解析。
///
/// 数据来源：`GET /student/for-std/exam-arrange/info/{studentId}`，返回**服务端渲染
/// 的表格**（`#exams`），不是 JSON。DOM 契约见调研 02 §5：
///
/// | 选择器 | 内容 |
/// | --- | --- |
/// | `#exams tbody tr` | 一行一场考试 |
/// | `.time` | `yyyy-MM-dd HH:mm~HH:mm` |
/// | `.time` 所在单元格内的 `span` | 校区 / 楼栋 / 教室 |
/// | 第 2 列的 `span` | 课程名 |
/// | 第 2 列的 `.tag-span` | 考试类型 |
/// | `tr.finished` / `tr.unfinished` | 是否已结束 |
///
/// 两类「看起来一样、实际完全不同」的情况必须分开：
/// * 表格存在但没有行 → **真的没有考试**（合法空结果，可以覆盖旧数据）；
/// * 表格本身找不到 → **页面改版或未登录**（错误，必须保留旧数据）。
library;

import '../core/dates.dart';
import '../core/diagnostics.dart';
import '../core/payload.dart';
import '../core/result.dart';
import '../core/text.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import '../model/exam.dart';

/// 解析考试安排页。
ParseResult<List<ParsedExam>> parseExamArrangement(RawPayload payload) {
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
      '考试页响应不可用：${status.label}',
      path: payload.source,
    );
    return ParseResult<List<ParsedExam>>.failure(status, report);
  }

  final body = payload.trimmed;
  if (body.startsWith('{') || body.startsWith('[')) {
    report.add(
      DiagnosticCode.malformedPayload,
      '考试页应返回 HTML 表格，实际收到 JSON',
      path: payload.source,
      hint: '可能是会话失效后返回了错误 JSON，或接口改成了 JSON',
    );
    return ParseResult<List<ParsedExam>>.failure(
      SourceStatus.malformed,
      report,
    );
  }

  final document = html.parse(body);
  final table = document.querySelector('#exams');
  if (table == null) {
    report.add(
      DiagnosticCode.examTableMissing,
      '页面里找不到 #exams 表格',
      path: payload.source,
      hint: '这**不是**「没有考试」：必须保留旧数据，不要覆盖为空',
    );
    return ParseResult<List<ParsedExam>>.failure(
      SourceStatus.malformed,
      report,
    );
  }

  var rows = table.querySelectorAll('tbody tr');
  if (rows.isEmpty) {
    // 没有 tbody 的写法（浏览器会自动补，我们不会）。
    rows = table
        .querySelectorAll('tr')
        .where((row) => row.querySelector('th') == null)
        .toList(growable: false);
  } else {
    rows = rows
        .where((row) => row.querySelector('th') == null)
        .toList(growable: false);
  }

  report.setCount('exam.rows.total', rows.length);
  final exams = <ParsedExam>[];
  var undecodable = 0;
  for (var index = 0; index < rows.length; index++) {
    final row = rows[index];
    final cells = row.querySelectorAll('td');
    if (cells.length == 1 &&
        _emptyExamNotice.hasMatch(cells.single.text.trim())) {
      continue;
    }
    final exam = _parseRow(row, index, report);
    if (exam == null) {
      undecodable++;
    } else {
      exams.add(exam);
    }
  }
  report.setCount('exam.rows.accepted', exams.length);
  report.count('exam.rows.rejected', undecodable);
  if (undecodable > 0 && exams.isEmpty) {
    return ParseResult<List<ParsedExam>>.failure(
      SourceStatus.malformed,
      report,
    );
  }

  exams.sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    final byStart = a.startMinute.compareTo(b.startMinute);
    if (byStart != 0) return byStart;
    return (a.name ?? '').compareTo(b.name ?? '');
  });

  return ParseResult<List<ParsedExam>>(
    status: SourceStatus.ok,
    report: report,
    value: List<ParsedExam>.unmodifiable(exams),
  );
}

final _emptyExamNotice = RegExp(
  r'^(?:暂无["“「『]?未结束["”」』]?的考试安排|(?:当前学期)?(?:暂无|无|没有)(?:考试(?:安排)?(?:数据|信息|记录)?|数据|记录)|查询结果为空|No (?:data|records)(?: available)?)[。！!]?$',
  caseSensitive: false,
);

ParsedExam? _parseRow(Element row, int index, ParseReport report) {
  final path = '#exams tbody tr[$index]';
  final timeElement = row.querySelector('.time');
  if (timeElement == null) {
    report.add(
      DiagnosticCode.examRowTimeMissing,
      '这一行没有 .time 元素，无法确定考试时间',
      path: path,
      hint: '可能是表头残留或说明行；已跳过但计数',
    );
    report.add(
      DiagnosticCode.examRowSkipped,
      '跳过无法解析的行',
      path: path,
      severity: DiagnosticSeverity.warning,
    );
    return null;
  }

  final rawTime = timeElement.normalizedText;
  final time = _parseTimeRange(rawTime);
  if (time == null) {
    report.add(
      DiagnosticCode.examTimeUnparsable,
      '考试时间无法解析：`$rawTime`',
      path: path,
      hint: '期望形如 2026-01-12 09:00~11:00；格式变化是页面改版的首要信号',
    );
    return null;
  }
  if (time.endMinute <= time.startMinute) {
    report.add(
      DiagnosticCode.examTimeInverted,
      '考试结束时间不晚于开始时间（$rawTime）',
      path: path,
      hint: '不猜测、不交换，交给人确认',
    );
    return null;
  }

  final cell = _cellOf(timeElement) ?? timeElement;
  final locationParts = _locationParts(cell);
  if (locationParts.isEmpty) {
    report.add(DiagnosticCode.examLocationMissing, '没有解析到考场地点', path: path);
  }

  final cells = row.querySelectorAll('td');
  final secondCell = cells.length >= 2 ? cells[1] : null;
  final type = secondCell?.querySelector('.tag-span')?.normalizedText;
  final name = _examName(secondCell, type);
  if (name == null) {
    report.add(DiagnosticCode.examNameMissing, '没有解析到课程名', path: path);
  }

  final finished = row.classes.contains('finished');
  final unfinished = row.classes.contains('unfinished');
  if (!finished && !unfinished) {
    report.add(
      DiagnosticCode.examFinishedFlagMissing,
      '行上没有 finished / unfinished 标记，考试状态未知',
      path: path,
      severity: DiagnosticSeverity.info,
    );
  }

  return ParsedExam(
    rowIndex: index,
    date: time.date,
    startMinute: time.startMinute,
    endMinute: time.endMinute,
    rawTimeText: rawTime,
    name: name,
    officialKey:
        RegExp(
          r'^[a-f0-9]{16}$',
        ).hasMatch(row.attributes['data-sf-exam-key'] ?? '')
        ? row.attributes['data-sf-exam-key']
        : null,
    courseCode: nullIfBlank(row.attributes['data-exam-course-code']),
    type: nullIfBlank(type),
    locationParts: locationParts,
    seatNumber:
        nullIfBlank(cell.querySelector('[data-exam-seat]')?.normalizedText) ??
        RegExp(
          r'座位(?:号)?\s*[：:]\s*([A-Za-z0-9-]{1,16})',
        ).firstMatch(cell.normalizedText)?.group(1),
    finished: finished,
    finishedKnown: finished || unfinished,
  );
}

String? _examName(Element? cell, String? type) {
  if (cell == null) return null;
  for (final span in cell.querySelectorAll('span')) {
    if (span.classes.contains('tag-span')) continue;
    if (_hasAncestorClass(span, 'tag-span')) continue;
    final text = span.normalizedText;
    if (text.isEmpty) continue;
    if (type != null && text == type) continue;
    return text;
  }
  final fallback = cell.normalizedText;
  if (fallback.isEmpty) return null;
  if (type != null && type.isNotEmpty) {
    final trimmed = fallback.replaceFirst(type, '').trim();
    return trimmed.isEmpty ? null : collapseSpaces(trimmed);
  }
  return fallback;
}

bool _hasAncestorClass(Element element, String className) {
  var current = element.parent;
  while (current != null) {
    if (current.classes.contains(className)) return true;
    current = current.parent;
  }
  return false;
}

/// 找到包含该元素的单元格（td / th）。
Element? _cellOf(Element element) {
  Element? current = element;
  while (current != null) {
    if (current.localName == 'td' || current.localName == 'th') return current;
    current = current.parent;
  }
  return null;
}

/// 考点片段：单元格内不在 `.time` 里的 span，保持页面顺序。
List<String> _locationParts(Element cell) {
  final parts = <String>[];
  for (final span in cell.querySelectorAll('span')) {
    if (span.classes.contains('time') || _hasAncestorClass(span, 'time')) {
      continue;
    }
    if (span.attributes.containsKey('data-exam-seat') ||
        span.querySelector('span') != null) {
      continue;
    }
    final text = span.normalizedText
        .replaceAll(RegExp(r'座位(?:号)?\s*[：:]\s*[A-Za-z0-9-]{1,16}'), '')
        .trim();
    if (text.isEmpty) continue;
    if (parts.isNotEmpty && parts.last == text) continue; // 连续重复去掉
    parts.add(text);
  }
  return List<String>.unmodifiable(parts);
}

/// 解析 `2026-01-12 09:00~11:00`。
///
/// 分隔符容忍 `~ ～ 〜 - — – 至`；日期与时间之间允许任意空白。
_TimeRange? _parseTimeRange(String text) {
  final match = _timeRangePattern.firstMatch(text);
  if (match == null) return null;

  final date = tryParseCivilDate(match.group(1));
  if (date == null) return null;
  final start = tryParseMinuteOfDay(match.group(2));
  final end = tryParseMinuteOfDay(match.group(3));
  if (start == null || end == null) return null;

  return _TimeRange(date: date, startMinute: start, endMinute: end);
}

final RegExp _timeRangePattern = RegExp(
  r'(\d{4}\s*[-/.]\s*\d{1,2}\s*[-/.]\s*\d{1,2})'
  r'\s*'
  r'(\d{1,2}:\d{2})'
  r'\s*[~～〜\-—–至]\s*'
  r'(\d{1,2}:\d{2})',
);

class _TimeRange {
  const _TimeRange({
    required this.date,
    required this.startMinute,
    required this.endMinute,
  });

  final DateTime date;
  final int startMinute;
  final int endMinute;
}

extension on Element {
  String get normalizedText => collapseSpaces(text);
}
