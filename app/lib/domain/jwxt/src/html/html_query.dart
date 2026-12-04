/// 迷你 CSS 选择器。
///
/// 只实现解析教务 DOM 契约真正用得到的语法：
/// 标签、`*`、`.class`、`#id`、`[attr]`、`[attr=value]`、后代与 `>` 子代、
/// `,` 分组、`:not(...)`、`:nth-child(an+b)`、`:first-child`、`:last-child`。
///
/// 选择器由代码硬编码（不是外部输入），语法错误直接抛 [FormatException]，
/// 以便测试在开发期就炸出来，而不是线上静默返回空。
library;

import 'html_node.dart';

/// 逗号分隔的选择器组。
class SelectorGroup {
  SelectorGroup(this.selectors);

  final List<Selector> selectors;

  static SelectorGroup parse(String source) {
    final parser = _SelectorParser(source);
    final result = parser.parseGroup();
    if (result.selectors.isEmpty) {
      throw FormatException('空选择器：$source');
    }
    return result;
  }

  bool matches(HtmlElement element) =>
      selectors.any((selector) => selector.matches(element));
}

/// 单个选择器（一条组合链）。
class Selector {
  Selector._(this._steps);

  final List<_Step> _steps;

  bool matches(HtmlElement element) => _match(element, _steps.length - 1);

  bool _match(HtmlElement element, int index) {
    if (!_steps[index].compound.matches(element)) return false;
    if (index == 0) return true;
    if (_steps[index].child) {
      final owner = element.parent;
      return owner != null && _match(owner, index - 1);
    }
    var owner = element.parent;
    while (owner != null) {
      if (_match(owner, index - 1)) return true;
      owner = owner.parent;
    }
    return false;
  }

  @override
  String toString() => 'Selector(${_steps.length} steps)';
}

class _Step {
  _Step(this.compound, {this.child = false});

  final _Compound compound;

  /// 与左侧相邻步骤之间是否是 `>` 关系。
  final bool child;
}

class _Compound {
  String? tag;
  String? id;
  final List<String> classes = <String>[];
  final List<(String, String?)> attributes = <(String, String?)>[];
  final List<_Compound> nots = <_Compound>[];
  final List<(int, int)> nthChild = <(int, int)>[];
  bool firstChild = false;
  bool lastChild = false;

  bool get isEmpty =>
      tag == null &&
      id == null &&
      classes.isEmpty &&
      attributes.isEmpty &&
      nots.isEmpty &&
      nthChild.isEmpty &&
      !firstChild &&
      !lastChild;

  bool matches(HtmlElement element) {
    if (tag != null && element.tag != tag) return false;
    if (id != null && element.attr('id') != id) return false;
    if (classes.isNotEmpty) {
      final owned = element.classes;
      for (final name in classes) {
        if (!owned.contains(name)) return false;
      }
    }
    for (final (name, value) in attributes) {
      final actual = element.attr(name);
      if (actual == null) return false;
      if (value != null && actual != value) return false;
    }
    for (final negative in nots) {
      if (negative.matches(element)) return false;
    }
    if (nthChild.isNotEmpty) {
      final position = element.elementIndex;
      for (final (a, b) in nthChild) {
        if (!_matchAnPlusB(position, a, b)) return false;
      }
    }
    if (firstChild && element.elementIndex != 1) return false;
    if (lastChild && element.elementIndex != element.elementSiblingCount) {
      return false;
    }
    return true;
  }

  static bool _matchAnPlusB(int position, int a, int b) {
    if (a == 0) return position == b;
    final diff = position - b;
    return diff % a == 0 && diff ~/ a >= 0;
  }
}

class _SelectorParser {
  _SelectorParser(this.source);

  final String source;
  int index = 0;

  SelectorGroup parseGroup() {
    final selectors = <Selector>[];
    while (true) {
      _skipWhitespace();
      if (index >= source.length) break;
      selectors.add(_parseSelector());
      _skipWhitespace();
      if (index >= source.length) break;
      if (source[index] == ',') {
        index++;
        continue;
      }
      throw FormatException('选择器在 $index 处无法继续：$source');
    }
    return SelectorGroup(selectors);
  }

  Selector _parseSelector() {
    final steps = <_Step>[];
    while (true) {
      _skipWhitespace();
      var isChild = false;
      while (index < source.length && source[index] == '>') {
        isChild = true;
        index++;
        _skipWhitespace();
      }
      final compound = _parseCompound();
      steps.add(_Step(compound, child: steps.isEmpty ? false : isChild));
      _skipWhitespace();
      if (index >= source.length || source[index] == ',') break;
      // 既不是逗号也不是结尾，则继续读下一个复合选择器（后代或子代）。
    }
    return Selector._(steps);
  }

  _Compound _parseCompound() {
    final compound = _Compound();
    final start = index;

    if (index < source.length && source[index] == '*') {
      index++;
    } else if (index < source.length && _isNameChar(source[index])) {
      compound.tag = _readName().toLowerCase();
    }

    while (index < source.length) {
      final char = source[index];
      if (char == '.') {
        index++;
        compound.classes.add(_readName());
      } else if (char == '#') {
        index++;
        compound.id = _readName();
      } else if (char == '[') {
        index++;
        _parseAttribute(compound);
      } else if (char == ':') {
        index++;
        _parsePseudo(compound);
      } else {
        break;
      }
    }

    if (compound.isEmpty && index == start) {
      throw FormatException('选择器在 $index 处缺少选择器主体：$source');
    }
    return compound;
  }

  void _parseAttribute(_Compound compound) {
    _skipWhitespace();
    final name = _readName().toLowerCase();
    _skipWhitespace();
    String? value;
    if (index < source.length && source[index] == '=') {
      index++;
      _skipWhitespace();
      if (index < source.length &&
          (source[index] == '"' || source[index] == "'")) {
        final quote = source[index];
        index++;
        final start = index;
        while (index < source.length && source[index] != quote) {
          index++;
        }
        value = source.substring(start, index);
        if (index < source.length) index++;
      } else {
        final start = index;
        while (index < source.length &&
            source[index] != ']' &&
            !_isWhitespace(source[index])) {
          index++;
        }
        value = source.substring(start, index);
      }
      _skipWhitespace();
    }
    if (index >= source.length || source[index] != ']') {
      throw FormatException('属性选择器缺少 `]`：$source');
    }
    index++;
    compound.attributes.add((name, value));
  }

  void _parsePseudo(_Compound compound) {
    final name = _readName().toLowerCase();
    switch (name) {
      case 'first-child':
        compound.firstChild = true;
      case 'last-child':
        compound.lastChild = true;
      case 'not':
        _expect('(');
        compound.nots.add(_parseCompound());
        _expect(')');
      case 'nth-child':
        _expect('(');
        compound.nthChild.add(_readAnPlusB());
        _expect(')');
      default:
        throw FormatException('不支持伪类 `:$name`：$source');
    }
  }

  (int, int) _readAnPlusB() {
    _skipWhitespace();
    final start = index;
    while (index < source.length && source[index] != ')') {
      index++;
    }
    final raw = source
        .substring(start, index)
        .replaceAll(' ', '')
        .toLowerCase();
    if (raw.isEmpty) throw FormatException('`:nth-child()` 缺少参数：$source');
    if (raw == 'odd') return (2, 1);
    if (raw == 'even') return (2, 0);

    final match = RegExp(r'^([+-]?\d*)n([+-]\d+)?$').firstMatch(raw);
    if (match != null) {
      final aText = match.group(1)!;
      final a = switch (aText) {
        '' || '+' => 1,
        '-' => -1,
        _ => int.parse(aText),
      };
      final b = int.tryParse(match.group(2) ?? '') ?? 0;
      return (a, b);
    }
    final plain = int.tryParse(raw);
    if (plain == null) {
      throw FormatException('`:nth-child()` 参数无法解析：$raw');
    }
    return (0, plain);
  }

  void _expect(String char) {
    _skipWhitespace();
    if (index >= source.length || source[index] != char) {
      throw FormatException('选择器缺少 `$char`：$source');
    }
    index++;
  }

  String _readName() {
    final start = index;
    while (index < source.length && _isNameChar(source[index])) {
      index++;
    }
    if (start == index) {
      throw FormatException('选择器在 $index 处缺少名称：$source');
    }
    return source.substring(start, index);
  }

  void _skipWhitespace() {
    while (index < source.length && _isWhitespace(source[index])) {
      index++;
    }
  }

  static bool _isWhitespace(String char) =>
      char == ' ' || char == '\t' || char == '\n' || char == '\r';

  static bool _isNameChar(String char) {
    final code = char.codeUnitAt(0);
    return (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x30 && code <= 0x39) ||
        code == 0x2D || // -
        code == 0x5F || // _
        code > 0x7F; // 中文类名/属性值
  }
}

/// 在元素上执行选择器查询。
extension HtmlElementQuery on HtmlElement {
  HtmlElement? query(String selector) {
    final group = SelectorGroup.parse(selector);
    for (final element in descendants) {
      if (group.matches(element)) return element;
    }
    return null;
  }

  List<HtmlElement> queryAll(String selector) {
    final group = SelectorGroup.parse(selector);
    final result = <HtmlElement>[];
    for (final element in descendants) {
      if (group.matches(element)) result.add(element);
    }
    return result;
  }
}

/// 在文档上执行选择器查询。
extension HtmlDocumentQuery on HtmlDocument {
  HtmlElement? query(String selector) => root.query(selector);

  List<HtmlElement> queryAll(String selector) => root.queryAll(selector);
}
