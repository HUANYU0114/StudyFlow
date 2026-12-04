import 'dart:math' as math;

/// 课程块排版档位。六档语义见 DESIGN_SPEC §3.1。
enum DayBlockMode {
  /// 独占整列。
  full,

  /// 并排，每栏 ≥ 41dp。
  side,

  /// 并排，每栏 34–41dp。
  sideT,

  /// 并排，每栏 22–34dp（手机 360 实测档）。
  sideN,

  /// 整列堆叠带（三路以上放不下全名时）。
  stack,

  /// 极窄兜底。
  chip,
}

/// 一档的排版参数。`fs/padX/padT/padB` 单位为 dp，`fs` 需再乘字体倍率 `ts`。
class BlockModeSpec {
  const BlockModeSpec({
    required this.fontSize,
    required this.padX,
    required this.padTop,
    required this.padBottom,
    required this.lineHeight,
    required this.maxLines,
    required this.showRoom,
  });

  final double fontSize;
  final double padX;
  final double padTop;
  final double padBottom;
  final double lineHeight;
  final int maxLines;

  /// 该档是否允许显示地点行。
  final bool showRoom;

  double get padY => padTop + padBottom;
}

/// 六档参数表（DESIGN_SPEC §3.1 原值）。
const Map<DayBlockMode, BlockModeSpec> blockModes =
    <DayBlockMode, BlockModeSpec>{
      DayBlockMode.full: BlockModeSpec(
        fontSize: 11,
        padX: 4,
        padTop: 4,
        padBottom: 3,
        lineHeight: 1.26,
        maxLines: 4,
        showRoom: true,
      ),
      DayBlockMode.side: BlockModeSpec(
        fontSize: 11,
        padX: 4,
        padTop: 4,
        padBottom: 3,
        lineHeight: 1.26,
        maxLines: 4,
        showRoom: true,
      ),
      DayBlockMode.sideT: BlockModeSpec(
        fontSize: 10,
        padX: 3,
        padTop: 3,
        padBottom: 2,
        lineHeight: 1.24,
        maxLines: 3,
        showRoom: true,
      ),
      DayBlockMode.sideN: BlockModeSpec(
        fontSize: 9,
        padX: 1.5,
        padTop: 2,
        padBottom: 1,
        lineHeight: 1.2,
        maxLines: 4,
        showRoom: false,
      ),
      DayBlockMode.stack: BlockModeSpec(
        fontSize: 9.5,
        padX: 3,
        padTop: 2,
        padBottom: 2,
        lineHeight: 1.2,
        maxLines: 3,
        showRoom: false,
      ),
      DayBlockMode.chip: BlockModeSpec(
        fontSize: 9,
        padX: 3,
        padTop: 3,
        padBottom: 2,
        lineHeight: 1.2,
        maxLines: 2,
        showRoom: false,
      ),
    };

/// 字宽估算：全角 1 单位，半角 0.55 单位。
///
/// 与引用原型 `unitLen` 同口径，用于「每行几个字 / 需要几行」的估算，
/// 不依赖真实字体度量，因此在无头测试与真机上结论一致。
double unitLength(String? text) {
  if (text == null || text.isEmpty) return 0;
  var sum = 0.0;
  for (final rune in text.runes) {
    sum += rune > 0x2E7F ? 1.0 : 0.55;
  }
  return sum;
}

/// 实际生效的左右内距。
///
/// 大字号下固定 4dp 内距的占比会翻倍，导致 320dp × 1.45× 时每行只剩 1 个字。
/// 规范要求「字号绝不回退」，因此在 `ts > 1.2` 时只压缩内距（4 → 2dp），
/// 把省下的宽度全部让给字段，属于布局层面的妥协而非字号妥协。
double effectivePadX(BlockModeSpec spec, double ts) =>
    ts > 1.2 ? math.min(spec.padX, 2.0) : spec.padX;

/// 每行可容纳的全角字数。
int charsPerLine({
  required double width,
  required DayBlockMode mode,
  required double textScale,
}) {
  final spec = blockModes[mode]!;
  final font = spec.fontSize * textScale;
  if (font <= 0) return 1;
  final usable = width - effectivePadX(spec, textScale) * 2;
  if (usable <= 0) return 1;
  return math.max(1, (usable / font).floor());
}

/// 行数分配结果。顺序恒定：标题 → 地点 → 教师。
class TextFit {
  const TextFit({
    required this.charsPerLine,
    required this.nameLines,
    required this.roomLine,
    required this.whoLine,
  });

  final int charsPerLine;
  final int nameLines;
  final int roomLine;
  final int whoLine;

  int get totalLines => nameLines + roomLine + whoLine;

  bool get isEmpty => nameLines == 0;

  @override
  String toString() =>
      'TextFit(cpl=$charsPerLine, name=$nameLines, room=$roomLine, who=$whoLine)';
}

/// DESIGN_SPEC §3.2 行数公式。
///
/// 标题优先，永不先砍；地点次之；教师只在「标题 + 地点都排下且仍有余行」时出现。
TextFit fitText({
  required String name,
  String? room,
  String? who,
  required double width,
  required double height,
  required DayBlockMode mode,
  required double textScale,
}) {
  final spec = blockModes[mode]!;
  final font = spec.fontSize * textScale;
  final lineBox = font * spec.lineHeight;
  final cpl = charsPerLine(width: width, mode: mode, textScale: textScale);
  final available = height - spec.padY;
  var lines = available <= 0 ? 0 : (available / lineBox).floor();
  if (lines < 1) {
    return TextFit(charsPerLine: cpl, nameLines: 0, roomLine: 0, whoLine: 0);
  }
  lines = math.min(lines, spec.maxLines);

  final need = (unitLength(name) / cpl).ceil();
  final nameLines = math.min(math.max(need, 1), lines);

  var roomLine = 0;
  if (spec.showRoom &&
      room != null &&
      room.trim().isNotEmpty &&
      lines - nameLines >= 1) {
    roomLine = 1;
  }

  var whoLine = 0;
  if (spec.showRoom &&
      who != null &&
      who.trim().isNotEmpty &&
      lines - nameLines - roomLine >= 1) {
    whoLine = 1;
  }

  return TextFit(
    charsPerLine: cpl,
    nameLines: nameLines,
    roomLine: roomLine,
    whoLine: whoLine,
  );
}

/// 档位选择。
///
/// 二路冲突**强制并排**（产品偏好，不接受纯数字聚合块）；
/// 三路以上且列宽足够时才做文字测量，放不下全名就改整列堆叠带。
DayBlockMode chooseMode({
  required double laneWidth,
  required int lanes,
  required Iterable<String> activeTitles,
  required double height,
  required double textScale,
}) {
  if (lanes <= 1) return DayBlockMode.full;
  final candidate = laneWidth / lanes;

  final DayBlockMode? probe = candidate >= 41
      ? DayBlockMode.side
      : candidate >= 34
      ? DayBlockMode.sideT
      : candidate >= 22
      ? DayBlockMode.sideN
      : null;

  if (probe == null) {
    return laneWidth >= 40 ? DayBlockMode.stack : DayBlockMode.chip;
  }

  if (lanes >= 3 && laneWidth >= 48) {
    final spec = blockModes[probe]!;
    final font = spec.fontSize * textScale;
    final cpl = math.max(
      1,
      ((candidate - effectivePadX(spec, textScale) * 2) / font).floor(),
    );
    final usable = height - spec.padY;
    final lines = math.min(
      spec.maxLines,
      usable <= 0 ? 0 : (usable / (font * spec.lineHeight)).floor(),
    );
    if (lines >= 1) {
      var worst = 0;
      for (final title in activeTitles) {
        worst = math.max(worst, (unitLength(title) / cpl).ceil());
      }
      if (worst > lines) return DayBlockMode.stack;
    }
  }

  return probe;
}

/// 教室编号降级阶梯：宁可丢「教」字，也不把房间号截成 `D-1…`。
///
/// `教西D-106 → 西D-106 → D-106 → D106 → 贪心截断`
String roomLabel(String room, double maxUnits, {bool Function(String)? fits}) {
  final fitsRoom = fits ?? (text) => unitLength(text) <= maxUnits;
  final trimmed = room.trim();
  if (trimmed.isEmpty) return '';
  if (fitsRoom(trimmed)) return trimmed;

  final match = RegExp(
    r'^(.*?)([A-Za-z]{0,3}\s*-?\s*\d{2,}[A-Za-z]?)$',
  ).firstMatch(trimmed);
  final variants = <String>[trimmed];
  if (match != null) {
    final prefix = match.group(1)!.trimRight();
    final core = match.group(2)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    variants.add('$prefix$core');
    if (prefix.runes.length >= 2) {
      variants.add('${prefix.substring(1)}$core');
    }
    variants.add(core);
    variants.add(core.replaceAll('-', ''));
    if (fits != null) variants.add(core.replaceFirst(RegExp(r'^[A-Z]+-?'), ''));
  }

  final seen = <String>{};
  for (final variant in variants) {
    if (!seen.add(variant)) continue;
    if (fitsRoom(variant)) return variant;
  }

  // 全部放不下：对最后一级（最短变体）按 unitLength 贪心截断。
  final shortest = variants.last;
  final buffer = StringBuffer();
  for (final rune in shortest.runes) {
    final next = '${buffer.toString()}${String.fromCharCode(rune)}';
    if (fits == null ? unitLength(next) > maxUnits - .5 : !fitsRoom('$next…')) {
      break;
    }
    buffer.write(String.fromCharCode(rune));
  }
  final kept = buffer.toString();
  if (kept.isNotEmpty && (fits == null || kept.runes.length >= 2)) {
    return '$kept…';
  }
  return fits != null || shortest.isEmpty
      ? ''
      : '${String.fromCharCode(shortest.runes.first)}…';
}
