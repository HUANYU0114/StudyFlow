/// 容错 HTML 解析器。
///
/// 目标不是规范完备，而是「教务页面能稳定解析，坏了也能给出结构化的坏」：
/// * 注释、`<!DOCTYPE>`、`<?xml>` 跳过；
/// * `script` / `style` 内容整体丢弃（不参与文本、不参与选择器）；
/// * 未闭合的 `td` / `tr` / `li` / `p` 按浏览器的隐式闭合规则收尾；
/// * 多余的结束标签忽略，缺失的结束标签在文档结束时统一闭合；
/// * 属性支持双引号、单引号、无引号三种写法。
library;

import '../core/text.dart';
import 'html_node.dart';

/// 解析入口。永不抛异常。
HtmlDocument parseHtml(String source) {
  final root = HtmlElement('#document', isSyntheticRoot: true);
  final stack = <HtmlElement>[root];
  final length = source.length;
  var index = 0;

  void addText(String raw) {
    if (raw.isEmpty) return;
    final node = HtmlTextNode(decodeEntities(raw))..parent = stack.last;
    stack.last.children.add(node);
  }

  while (index < length) {
    final lt = source.indexOf('<', index);
    if (lt == -1) {
      addText(source.substring(index));
      break;
    }
    if (lt > index) addText(source.substring(index, lt));

    if (_startsWith(source, lt, '<!--')) {
      final end = source.indexOf('-->', lt + 4);
      index = end == -1 ? length : end + 3;
      continue;
    }
    if (_startsWith(source, lt, '<!') || _startsWith(source, lt, '<?')) {
      final end = source.indexOf('>', lt);
      index = end == -1 ? length : end + 1;
      continue;
    }
    if (_startsWith(source, lt, '</')) {
      final nameStart = lt + 2;
      final nameEnd = _scanTagNameEnd(source, nameStart);
      final name = source.substring(nameStart, nameEnd).toLowerCase();
      final end = source.indexOf('>', nameEnd);
      index = end == -1 ? length : end + 1;
      _closeElement(stack, name);
      continue;
    }
    final next = lt + 1 < length ? source[lt + 1] : '';
    if (!_isNameStart(next)) {
      // 裸 `<`（如 `a < b`），当文本处理。
      addText('<');
      index = lt + 1;
      continue;
    }

    final nameStart = lt + 1;
    final nameEnd = _scanTagNameEnd(source, nameStart);
    final tag = source.substring(nameStart, nameEnd).toLowerCase();
    final parsed = _parseAttributes(source, nameEnd);
    index = parsed.next;

    final element = HtmlElement(
      tag,
      attributes: parsed.attributes,
      selfClosing: parsed.selfClosing,
    );
    _applyImplicitClose(stack, tag);
    element.parent = stack.last;
    stack.last.children.add(element);

    if (parsed.selfClosing || _voidElements.contains(tag)) {
      continue;
    }
    if (_rawTextElements.contains(tag)) {
      // script / style 的内容整体丢弃：既不进文本，也不参与选择器。
      final closeIndex = _indexOfClosingTag(source, index, tag);
      if (closeIndex == -1) {
        index = length;
        continue;
      }
      final closeEnd = source.indexOf('>', closeIndex);
      index = closeEnd == -1 ? length : closeEnd + 1;
      continue;
    }
    stack.add(element);
  }

  return HtmlDocument(root);
}

const Set<String> _voidElements = <String>{
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

const Set<String> _rawTextElements = <String>{'script', 'style'};

bool _isNameStart(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x5F;
}

int _scanTagNameEnd(String source, int start) {
  var index = start;
  while (index < source.length) {
    final code = source.codeUnitAt(index);
    final isName =
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x30 && code <= 0x39) ||
        code == 0x2D || // -
        code == 0x5F || // _
        code == 0x3A; // :
    if (!isName) break;
    index++;
  }
  return index;
}

bool _startsWith(String source, int index, String pattern) {
  if (index + pattern.length > source.length) return false;
  return source.startsWith(pattern, index);
}

int _indexOfClosingTag(String source, int from, String tag) {
  final lower = source.toLowerCase();
  return lower.indexOf('</$tag', from);
}

void _closeElement(List<HtmlElement> stack, String tag) {
  if (tag.isEmpty) return;
  for (var depth = stack.length - 1; depth > 0; depth--) {
    if (stack[depth].tag == tag) {
      stack.removeRange(depth, stack.length);
      return;
    }
  }
  // 找不到对应开标签：忽略这个结束标签。
}

/// 隐式闭合：开新标签时先把该收的旧标签收掉，模拟浏览器行为。
///
/// 规则是「从栈顶往下，凡是目标集合里的标签就一直弹」，而不是只弹一个：
/// 遇到 `<tr>` 时需要同时收掉 `<td>` 和它外面那个 `<tr>`，否则新 `<tr>`
/// 会嵌进旧 `<tr>` 里，行数就多了一层。
void _applyImplicitClose(List<HtmlElement> stack, String tag) {
  const closeMap = <String, Set<String>>{
    'li': <String>{'li'},
    'p': <String>{'p'},
    'td': <String>{'td', 'th'},
    'th': <String>{'td', 'th'},
    'tr': <String>{'td', 'th', 'tr'},
    'thead': <String>{'td', 'th', 'tr', 'thead', 'tbody', 'tfoot'},
    'tbody': <String>{'td', 'th', 'tr', 'thead', 'tbody', 'tfoot'},
    'tfoot': <String>{'td', 'th', 'tr', 'thead', 'tbody', 'tfoot'},
    'option': <String>{'option'},
    'dt': <String>{'dt', 'dd'},
    'dd': <String>{'dt', 'dd'},
  };
  final targets = closeMap[tag];
  if (targets == null) return;

  while (stack.length > 1) {
    if (!targets.contains(stack.last.tag)) break;
    stack.removeLast();
  }
}

class _AttributeParseResult {
  _AttributeParseResult(this.attributes, this.next, this.selfClosing);

  final Map<String, String> attributes;
  final int next;
  final bool selfClosing;
}

_AttributeParseResult _parseAttributes(String source, int start) {
  final attributes = <String, String>{};
  var index = start;
  var selfClosing = false;

  while (index < source.length) {
    // 跳过空白
    while (index < source.length && _isSpace(source.codeUnitAt(index))) {
      index++;
    }
    if (index >= source.length) break;

    if (source[index] == '>') {
      index++;
      break;
    }
    if (source[index] == '/' && index + 1 < source.length) {
      if (source[index + 1] == '>') {
        selfClosing = true;
        index += 2;
        break;
      }
      index++;
      continue;
    }

    final nameStart = index;
    while (index < source.length) {
      final char = source[index];
      if (char == '=' || char == '>' || char == '/' || _isSpace(char.codeUnitAt(0))) {
        break;
      }
      index++;
    }
    final rawName = source.substring(nameStart, index);
    if (rawName.isEmpty) {
      index++;
      continue;
    }
    while (index < source.length && _isSpace(source.codeUnitAt(index))) {
      index++;
    }
    var value = '';
    if (index < source.length && source[index] == '=') {
      index++;
      while (index < source.length && _isSpace(source.codeUnitAt(index))) {
        index++;
      }
      if (index < source.length && (source[index] == '"' || source[index] == "'")) {
        final quote = source[index];
        index++;
        final valueStart = index;
        while (index < source.length && source[index] != quote) {
          index++;
        }
        value = source.substring(valueStart, index);
        if (index < source.length) index++;
      } else {
        final valueStart = index;
        while (index < source.length) {
          final char = source[index];
          if (char == '>' || _isSpace(char.codeUnitAt(0))) break;
          index++;
        }
        value = source.substring(valueStart, index);
      }
    }
    attributes[rawName.toLowerCase()] = decodeEntities(value);
  }

  return _AttributeParseResult(attributes, index, selfClosing);
}

bool _isSpace(int code) =>
    code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D || code == 0x0C;
