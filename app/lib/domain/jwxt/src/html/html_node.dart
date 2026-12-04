/// 一个够用就好的 HTML DOM。
///
/// 主工程没有 `html` 依赖，而解析层要被原样拷进 `app/lib/`，所以这里自带一套
/// 最小实现：只保留标签、属性、文本三类节点，够解析教务的服务端渲染表格。
/// 不是通用 HTML5 实现，也不追求浏览器等价性——只求对教务页面稳定、可预测。
///
/// 选择器查询在 `html_query.dart`（以 extension 形式挂上来），避免循环导入。
library;

import '../core/text.dart';

/// 节点基类。
abstract class HtmlNode {
  HtmlElement? parent;

  /// 该节点及其后代拼接出的纯文本（实体已解码，未折叠空白）。
  String get text;
}

/// 文本节点。
class HtmlTextNode extends HtmlNode {
  HtmlTextNode(this.text);

  @override
  final String text;

  @override
  String toString() => 'text(${text.length})';
}

/// 元素节点。
class HtmlElement extends HtmlNode {
  HtmlElement(
    this.tag, {
    Map<String, String>? attributes,
    this.selfClosing = false,
    this.isSyntheticRoot = false,
  }) : attributes = attributes ?? <String, String>{};

  /// 小写标签名。
  final String tag;

  /// 小写属性名 → 原始属性值（实体已解码）。
  final Map<String, String> attributes;

  /// 自闭合（`<br/>` 与 void 元素）。
  final bool selfClosing;

  /// 文档根（虚拟节点，不对应任何标签）。
  final bool isSyntheticRoot;

  final List<HtmlNode> children = <HtmlNode>[];

  String? attr(String name) => attributes[name.toLowerCase()];

  String? get id => attributes['id'];

  List<String> get classes {
    final raw = attributes['class'];
    if (raw == null) return const <String>[];
    return raw
        .split(_classSeparator)
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
  }

  bool hasClass(String name) => classes.contains(name);

  /// 直接子元素。
  Iterable<HtmlElement> get childElements =>
      children.whereType<HtmlElement>();

  /// 所有后代元素（文档顺序，不含自身）。
  Iterable<HtmlElement> get descendants sync* {
    for (final child in children) {
      if (child is HtmlElement) {
        yield child;
        yield* child.descendants;
      }
    }
  }

  /// 该元素在兄弟元素中的序号（从 1 开始）。
  int get elementIndex {
    final owner = parent;
    if (owner == null) return 1;
    var index = 0;
    for (final sibling in owner.children) {
      if (sibling is! HtmlElement) continue;
      index++;
      if (identical(sibling, this)) return index;
    }
    return index;
  }

  int get elementSiblingCount {
    final owner = parent;
    if (owner == null) return 1;
    return owner.childElements.length;
  }

  @override
  String get text {
    final buffer = StringBuffer();
    for (final child in children) {
      buffer.write(child.text);
    }
    return buffer.toString();
  }

  /// 折叠空白后的文本，绝大多数场合用这个。
  String get normalizedText => collapseSpaces(text);

  @override
  String toString() {
    final idPart = id == null ? '' : '#$id';
    final classPart = classes.isEmpty ? '' : '.${classes.join('.')}';
    return '<$tag$idPart$classPart>';
  }
}

final RegExp _classSeparator = RegExp(r'[\s\u00A0]+');

/// 一个解析完成的文档。
class HtmlDocument {
  HtmlDocument(this.root);

  final HtmlElement root;

  /// 全文档纯文本，用于「这到底是不是登录页」这类判定。
  String get plainText => root.normalizedText;
}
