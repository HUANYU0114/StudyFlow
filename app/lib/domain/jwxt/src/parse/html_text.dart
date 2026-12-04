/// HTML 片段 → 展示文本。
///
/// 成绩构成（`gradeDetail`）是 HTML 片段，常见形态是
/// `平时成绩(30%)：85<br/>期末(70%)：92`。这里把它变成保留行结构的纯文本，
/// 再据此尽力拆出「构成项 / 权重 / 取值」。
library;

import '../core/text.dart';
import '../html/html_parser.dart';
import '../model/grade.dart';

/// 把 HTML 片段转成保留换行的纯文本。
String htmlFragmentToText(String html) {
  if (html.trim().isEmpty) return '';
  var prepared = html;
  for (final entry in _lineBreaks.entries) {
    prepared = prepared.replaceAll(entry.key, entry.value);
  }
  final document = parseHtml(prepared);
  final raw = document.root.text;
  final lines = raw
      .split('\n')
      .map(collapseSpaces)
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  return lines.join('\n');
}

final Map<RegExp, String> _lineBreaks = <RegExp, String>{
  RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false): '\n',
  RegExp(r'<\s*/\s*(?:p|div|li|tr|h[1-6])\s*>', caseSensitive: false): '\n',
  RegExp(r'<\s*(?:p|div|li|tr|h[1-6])\b[^>]*>', caseSensitive: false): '\n',
  RegExp(r'<\s*/\s*td\s*>', caseSensitive: false): ' ',
};

/// 解析成绩构成。
///
/// 只认「名称(权重%)：取值」这一种明确形态；认不出来的保留原文，
/// **不做猜测**（把「优秀」按 90 分算这种事绝对不能干）。
List<GradeComponent> parseGradeComponents(String? detailText) {
  if (detailText == null || detailText.trim().isEmpty) {
    return const <GradeComponent>[];
  }
  final components = <GradeComponent>[];
  for (final line in detailText.split('\n')) {
    for (final segment in line.split(RegExp(r'[;；]'))) {
      final piece = collapseSpaces(segment);
      if (piece.isEmpty) continue;
      final match = _componentPattern.firstMatch(piece);
      if (match == null) continue;
      final label = collapseSpaces(match.group(1)!);
      final weight = double.tryParse(match.group(2)!);
      final value = collapseSpaces(match.group(3)!);
      if (label.isEmpty || value.isEmpty) continue;
      components.add(
        GradeComponent(
          label: label,
          weightPercent: weight,
          rawValue: value,
          numeric: looksNumeric(value) ? double.tryParse(value) : null,
        ),
      );
    }
  }
  return components;
}

final RegExp _componentPattern = RegExp(
  r'^(.{1,24}?)\s*[（(]\s*(\d+(?:\.\d+)?)\s*%\s*[）)]\s*[:：]?\s*(.+)$',
);

/// 判断这段构成文本「看起来应该有构成项，但一个都没解析出来」。
bool looksLikeUnstructuredDetail(String? detailText) {
  if (detailText == null) return false;
  final text = detailText.trim();
  if (text.isEmpty) return false;
  if (!text.contains('%') && !text.contains('％')) return false;
  return parseGradeComponents(text).isEmpty;
}
