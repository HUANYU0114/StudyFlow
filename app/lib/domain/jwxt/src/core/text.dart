/// 文本归一化、实体解码、转义还原与稳定哈希。
///
/// 这里的每个函数都必须**确定性**且**跨平台一致**（不用 hashCode，
/// 因为 Dart 的对象 hashCode 不保证跨进程稳定，不能进 `sourceId`）。
library;

import 'dart:convert';

const int _fnvOffsetBasis = 0xcbf29ce484222325;
const int _fnvPrime = 0x100000001b3;

/// FNV-1a 64 位哈希，输出 16 位小写十六进制。
///
/// 选它是因为实现只需几行、无依赖、跨平台稳定；这里不做密码学用途，
/// 只用于生成稳定标识与内容指纹。
String fnv1a64Hex(String input) {
  var hash = _fnvOffsetBasis;
  for (final byte in utf8.encode(input)) {
    hash ^= byte;
    // Dart 的 int 是 64 位有符号，乘法自然回绕，等价于 mod 2^64。
    hash = hash * _fnvPrime;
  }
  // 注意：64 位 VM 上 `toUnsigned(64)` 对负数是空操作，必须拆成高低两个 32 位字
  // 再各自转十六进制，否则会输出带负号的十进制。
  final high = (hash >> 32) & 0xFFFFFFFF;
  final low = hash & 0xFFFFFFFF;
  return high.toRadixString(16).padLeft(8, '0') +
      low.toRadixString(16).padLeft(8, '0');
}

/// 取哈希前 [length] 位，用于 `sourceId` 里的短摘要。
String shortHash(String input, [int length = 8]) {
  final hex = fnv1a64Hex(input);
  return length >= hex.length ? hex : hex.substring(0, length);
}

/// 空白折叠：所有空白（含不换行空格、全角空格、零宽空格）折成一个半角空格并去首尾。
///
/// 教务下发的课程名常带首尾空格与不换行空格，直接 trim 不够。
String collapseSpaces(String input) {
  if (input.isEmpty) return '';
  return input.replaceAll(_whitespaceRun, ' ').trim();
}

final RegExp _whitespaceRun = RegExp(r'[\s\u00A0\u3000\u200B\uFEFF]+');

/// 空串 / 纯空白 → null。
String? nullIfBlank(String? input) {
  if (input == null) return null;
  final value = collapseSpaces(input);
  return value.isEmpty ? null : value;
}

/// 标识用归一化：折叠空白后再**去掉所有空白**并小写。
///
/// 与展示名分开：`大学英语 （一）` 展示保留空格，标识里变成 `大学英语（一）`。
String identityNorm(String input) =>
    collapseSpaces(input).replaceAll(_whitespaceRun, '').toLowerCase();

/// Display spelling is separate from original names used by source IDs.
String officialCourseTitle(String value) {
  final name = collapseSpaces(value);
  if (!name.startsWith('本')) return name;
  final title = name.substring(1).trimLeft();
  return title.isEmpty ? name : title;
}

String officialCourseNameKey(String value) => identityNorm(
  officialCourseTitle(value).replaceAll('（', '(').replaceAll('）', ')'),
);

/// Portal timetable DOM appends a two-digit teaching sequence to course codes.
String officialCourseCode(String value) {
  final text = value.trim().toUpperCase();
  final suffix = RegExp(
    r'^([A-Z][A-Z0-9]*\d[A-Z0-9]*)\.\d{2}$',
  ).firstMatch(text);
  return suffix?[1] ?? text;
}

String? officialRoomKey(String? value) {
  final text = nullIfBlank(value);
  if (text == null) return null;
  final compact = identityNorm(text).replaceAll(RegExp(r'[－—–]'), '-');
  final canonical = RegExp(
    r'(教[东西南北][a-z]-\d{2,5}[a-z]?)$',
  ).firstMatch(compact)?[1];
  if (canonical == null) return compact;
  final prefix = compact.substring(0, compact.length - canonical.length);
  final direction = canonical[1];
  final block = canonical[2];
  return prefix.isEmpty || prefix == '教学$direction楼$block座'
      ? canonical
      : compact;
}

/// HTML 实体解码（单遍扫描，不会二次解码：`&amp;lt;` → `&lt;`）。
String decodeEntities(String input) {
  if (!input.contains('&')) return input;
  final buffer = StringBuffer();
  var index = 0;
  while (index < input.length) {
    final char = input[index];
    if (char != '&') {
      buffer.write(char);
      index++;
      continue;
    }
    final end = input.indexOf(';', index + 1);
    // 实体名最长 10 个字符（`&thetasym;`），超出范围就不是实体。
    if (end == -1 || end - index > 12) {
      buffer.write(char);
      index++;
      continue;
    }
    final body = input.substring(index + 1, end);
    final decoded = _decodeEntityBody(body);
    if (decoded == null) {
      buffer.write(char);
      index++;
      continue;
    }
    buffer.write(decoded);
    index = end + 1;
  }
  return buffer.toString();
}

String? _decodeEntityBody(String body) {
  if (body.isEmpty) return null;
  if (body.startsWith('#x') || body.startsWith('#X')) {
    final code = int.tryParse(body.substring(2), radix: 16);
    return _fromCodePoint(code);
  }
  if (body.startsWith('#')) {
    final code = int.tryParse(body.substring(1));
    return _fromCodePoint(code);
  }
  return _namedEntities[body];
}

String? _fromCodePoint(int? code) {
  if (code == null || code <= 0 || code > 0x10FFFF) return null;
  if (code >= 0xD800 && code <= 0xDFFF) return null; // 代理区不是合法码点
  return String.fromCharCode(code);
}

const Map<String, String> _namedEntities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
  'ensp': '\u2002',
  'emsp': '\u2003',
  'thinsp': '\u2009',
  'middot': '\u00B7',
  'bull': '\u2022',
  'hellip': '\u2026',
  'mdash': '\u2014',
  'ndash': '\u2013',
  'lsquo': '\u2018',
  'rsquo': '\u2019',
  'ldquo': '\u201C',
  'rdquo': '\u201D',
  'times': '\u00D7',
  'divide': '\u00F7',
  'plusmn': '\u00B1',
  'deg': '\u00B0',
  'laquo': '\u00AB',
  'raquo': '\u00BB',
  'sect': '\u00A7',
  'para': '\u00B6',
  'copy': '\u00A9',
  'reg': '\u00AE',
  'trade': '\u2122',
  'yen': '\u00A5',
  'euro': '\u20AC',
  'pound': '\u00A3',
  'rarr': '\u2192',
  'larr': '\u2190',
  'uarr': '\u2191',
  'darr': '\u2193',
  'harr': '\u2194',
  'le': '\u2264',
  'ge': '\u2265',
  'ne': '\u2260',
  'asymp': '\u2248',
  'infin': '\u221E',
  'check': '\u2713',
  'cross': '\u2717',
  'star': '\u2606',
  'hearts': '\u2665',
};

/// 还原 JS 字符串字面量里的转义（教务页面把 JSON 塞进了 `JSON.parse('…')`）。
///
/// 只处理字符串转义，不执行任何 JS。
String jsUnescape(String input) {
  if (!input.contains(r'\')) return input;
  final buffer = StringBuffer();
  var index = 0;
  while (index < input.length) {
    final char = input[index];
    if (char != r'\' || index + 1 >= input.length) {
      buffer.write(char);
      index++;
      continue;
    }
    final next = input[index + 1];
    switch (next) {
      case 'n':
        buffer.write('\n');
        index += 2;
      case 'r':
        buffer.write('\r');
        index += 2;
      case 't':
        buffer.write('\t');
        index += 2;
      case 'b':
        buffer.write('\b');
        index += 2;
      case 'f':
        buffer.write('\f');
        index += 2;
      case 'v':
        buffer.write('\v');
        index += 2;
      case '0':
        buffer.write('\x00');
        index += 2;
      case r'\':
        buffer.write(r'\');
        index += 2;
      case "'":
        buffer.write("'");
        index += 2;
      case '"':
        buffer.write('"');
        index += 2;
      case '/':
        buffer.write('/');
        index += 2;
      case 'x':
        final hex = index + 3 < input.length
            ? input.substring(index + 2, index + 4)
            : '';
        final code = int.tryParse(hex, radix: 16);
        if (code == null) {
          buffer.write(next);
          index += 2;
        } else {
          buffer.write(String.fromCharCode(code));
          index += 4;
        }
      case 'u':
        if (index + 2 < input.length && input[index + 2] == '{') {
          final close = input.indexOf('}', index + 3);
          if (close == -1) {
            buffer.write(next);
            index += 2;
            break;
          }
          final code = int.tryParse(
            input.substring(index + 3, close),
            radix: 16,
          );
          final decoded = _fromCodePoint(code);
          if (decoded == null) {
            buffer.write(next);
            index += 2;
          } else {
            buffer.write(decoded);
            index = close + 1;
          }
          break;
        }
        final hex = index + 6 <= input.length
            ? input.substring(index + 2, index + 6)
            : '';
        final code = int.tryParse(hex, radix: 16);
        final decoded = _fromCodePoint(code);
        if (decoded == null) {
          buffer.write(next);
          index += 2;
        } else {
          buffer.write(decoded);
          index += 6;
        }
      default:
        // 未知转义（如 `\'` 之外的 `\z`）原样保留反斜杠后的字符。
        buffer.write(next);
        index += 2;
    }
  }
  return buffer.toString();
}

/// 宽松整数解析：接受 `12`、`"12"`、`12.0`、`"12节"`。
///
/// 只接受**能完整解释为整数**的输入，不做事后猜测。
int? parseFlexibleInt(Object? value) {
  if (value is int) return value;
  if (value is double) {
    if (value.isNaN || value.isInfinite) return null;
    return value == value.roundToDouble() ? value.toInt() : null;
  }
  if (value is String) {
    final text = collapseSpaces(value);
    if (text.isEmpty) return null;
    final direct = int.tryParse(text);
    if (direct != null) return direct;
    final match = _leadingNumber.firstMatch(text);
    if (match == null) return null;
    final number = double.tryParse(match.group(1)!);
    if (number == null || number != number.roundToDouble()) return null;
    return number.toInt();
  }
  return null;
}

/// 宽松小数解析：接受 `3`、`3.5`、`"3.5"`、`"3.5学分"`。
double? parseFlexibleDouble(Object? value) {
  if (value is num) {
    final result = value.toDouble();
    return result.isFinite ? result : null;
  }
  if (value is String) {
    final text = collapseSpaces(value).replaceAll(',', '.');
    if (text.isEmpty) return null;
    final direct = double.tryParse(text);
    if (direct != null) return direct.isFinite ? direct : null;
    final match = _leadingNumber.firstMatch(text);
    if (match == null) return null;
    final number = double.tryParse(match.group(1)!);
    return number != null && number.isFinite ? number : null;
  }
  return null;
}

final RegExp _leadingNumber = RegExp(r'^([+-]?\d+(?:\.\d+)?)');

/// 判断字符串是否整体就是一个数字（用于区分「87 分」与「优秀」）。
bool looksNumeric(String text) {
  final value = collapseSpaces(text);
  if (value.isEmpty) return false;
  return double.tryParse(value) != null;
}

/// 数字转可读字符串：去掉无意义的小数尾零（3.0 → 3，3.50 → 3.5）。
String formatNumber(num value) {
  if (value is int) return '$value';
  final asDouble = value.toDouble();
  if (asDouble == asDouble.roundToDouble() && asDouble.abs() < 1e15) {
    return asDouble.round().toString();
  }
  return asDouble
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
