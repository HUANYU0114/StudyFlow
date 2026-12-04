/// 显式教学周。
///
/// **本文件的核心约束：周次缺失绝不被解释为「全学期」。**
/// 教务 `weekIndexes` 缺失或为空时，只能产出 [WeeksFidelity.missing] /
/// [WeeksFidelity.empty]，下游据此拒绝导入或要求用户确认，而不是猜 1~17 周。
library;

/// 周次解析的可信度。
enum WeeksFidelity {
  /// 门户给了具体周号，全部有效。
  explicit,

  /// 门户给了周号，但其中有非法值已被剔除；剩下的仍然可用。
  partial,

  /// 字段存在但没有任何有效周号（空数组 / 全是垃圾值）。
  empty,

  /// 字段缺失或为 null。
  missing,
}

/// 一条排课的教学周。
class TeachingWeeksDraft {
  TeachingWeeksDraft({
    required Set<int> weeks,
    required this.fidelity,
    List<Object?> dropped = const <Object?>[],
    this.sourceText,
  }) : weeks = Set<int>.unmodifiable(weeks),
       dropped = List<Object?>.unmodifiable(dropped);

  /// 门户显式给出的周号（升序去重后）。
  final Set<int> weeks;

  final WeeksFidelity fidelity;

  /// 被判定为非法而剔除的原始值（原样，可能是字符串或 null），保留下来供报告核对。
  final List<Object?> dropped;

  /// 原始文本形态（如 `"1-16,18"`），仅在从文本解析时存在。
  final String? sourceText;

  /// 是否拿到了可用的周次集合。
  ///
  /// 只有它为 true 时，这条排课才可以写进课表；否则必须走「待确认」路径。
  bool get isResolved => weeks.isNotEmpty &&
      (fidelity == WeeksFidelity.explicit || fidelity == WeeksFidelity.partial);

  /// 连续段编码，如 `{2,3,11}` → `2-3,11`。空集合 → 空串。
  String get encoded => encodeWeeks(weeks);

  /// 稳定标识里的周次片段。未解析时是 `w:?`，与任何真实周次都不相等，
  /// 保证「周次未知」不会被误判成「周次相同」。
  String get signature => isResolved ? 'w:$encoded' : 'w:?';

  int get first => weeks.isEmpty ? 0 : weeks.reduce((a, b) => a < b ? a : b);
  int get last => weeks.isEmpty ? 0 : weeks.reduce((a, b) => a > b ? a : b);

  /// 转为 StudyFlow `TeachingWeeks` 的 JSON 形状。
  ///
  /// `include` 全量保留（不做压缩），因为 StudyFlow 的 `contains` 依赖它表达
  /// 「第 3、11 周」这种跳周；`parity` 恒为 `all`——门户已把单双周展开成具体周号，
  /// 再套 parity 会算错。
  Map<String, Object?>? toStudyFlowJson() {
    if (!isResolved) return null;
    final sorted = weeks.toList()..sort();
    return <String, Object?>{
      'first': sorted.first,
      'last': sorted.last,
      'include': sorted,
      'parity': 'all',
    };
  }

  /// 人类可读描述，如 `第 2-3、11 周`。
  String get label {
    if (fidelity == WeeksFidelity.missing) return '周次缺失';
    if (fidelity == WeeksFidelity.empty) return '周次为空';
    return '第 $encoded 周';
  }

  @override
  String toString() => 'TeachingWeeks($fidelity, $encoded)';
}

/// 连续段编码：`{2,3,11}` → `2-3,11`；`{5}` → `5`。
///
/// 这是**双射**：同一个周次集合永远得到同一个字符串，不同集合一定不同，
/// 因此可以安全地作为稳定标识的一部分。
String encodeWeeks(Set<int> weeks) {
  if (weeks.isEmpty) return '';
  final sorted = weeks.where((week) => week > 0).toList()..sort();
  if (sorted.isEmpty) return '';
  final buffer = StringBuffer();
  var runStart = sorted.first;
  var runEnd = sorted.first;
  for (var index = 1; index < sorted.length; index++) {
    final week = sorted[index];
    if (week == runEnd + 1) {
      runEnd = week;
      continue;
    }
    _writeRun(buffer, runStart, runEnd);
    runStart = week;
    runEnd = week;
  }
  _writeRun(buffer, runStart, runEnd);
  return buffer.toString();
}

void _writeRun(StringBuffer buffer, int start, int end) {
  if (buffer.isNotEmpty) buffer.write(',');
  if (start == end) {
    buffer.write(start);
  } else {
    buffer.write('$start-$end');
  }
}

/// 解析周次文本，支持 `1-16,18`、`第1-16周`、`1~16周`、`单周`（无法表达，返回 null）。
///
/// 用于用户手工录入与导出数据回读，不用于门户 JSON（门户给的是数组）。
Set<int>? decodeWeeks(String text) {
  var source = text.trim();
  if (source.isEmpty) return null;
  source = source
      .replaceAll('第', '')
      .replaceAll('周', '')
      .replaceAll('，', ',')
      .replaceAll('、', ',')
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('~', '-')
      .replaceAll('至', '-');
  final result = <int>{};
  for (final part in source.split(',')) {
    final piece = part.trim();
    if (piece.isEmpty) continue;
    final range = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(piece);
    if (range != null) {
      final start = int.parse(range.group(1)!);
      final end = int.parse(range.group(2)!);
      if (start <= 0 || end < start) return null;
      for (var week = start; week <= end; week++) {
        result.add(week);
      }
      continue;
    }
    final single = int.tryParse(piece);
    if (single == null || single <= 0) return null;
    result.add(single);
  }
  return result.isEmpty ? null : result;
}
