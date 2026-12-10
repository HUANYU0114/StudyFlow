import 'dart:math' as math;

import 'block_metrics.dart';

/// 单个事项在某一天内的可见跨度（分钟，0–1440）。
///
/// 跨午夜的条目在投影阶段已被切成两条独立 span，因此这里不出现 `end > 1440`。
class CalendarSpan {
  const CalendarSpan({
    required this.id,
    required this.start,
    required this.end,
    this.order = 0,
  }) : assert(end > start, '空跨度不应参与布局');

  final String id;
  final int start;
  final int end;

  /// 同起点时的稳定排序依据（通常取创建顺序）。
  final int order;

  int get duration => end - start;

  @override
  String toString() => 'CalendarSpan($id, $start–$end)';
}

/// 一个「并发度恒定」的时间片内，某事项占据的一栏。
class CalendarSegment {
  const CalendarSegment({
    required this.id,
    required this.start,
    required this.end,
    required this.lane,
    required this.lanes,
  });

  final String id;
  final int start;
  final int end;

  /// 0-based 栏序号。
  final int lane;

  /// 该时间片的并发路数。
  final int lanes;

  int get duration => end - start;

  @override
  String toString() => 'CalendarSegment($id, $start–$end, lane $lane/$lanes)';
}

/// 并发度恒定的时间片。
class LayoutRegion {
  const LayoutRegion({
    required this.start,
    required this.end,
    required this.slots,
  });

  final int start;
  final int end;

  /// 已按栏序排列，长度即 `lanes`。
  final List<CalendarSegment> slots;

  int get lanes => slots.length;

  List<String> get ids => <String>[for (final slot in slots) slot.id];

  @override
  String toString() => 'LayoutRegion($start–$end, ${slots.length} lanes)';
}

/// 把一天的 span 切成「并发度恒定」的矩形块。
///
/// 做法：收集所有端点 → 逐区间求活跃集合 → 活跃集合内两两必然重叠，
/// 因此直接按下标分配栏位，无需贪心，也不存在「整簇峰值回写」导致的
/// 「冲突结束后列宽不恢复」。
List<LayoutRegion> layoutRegions(List<CalendarSpan> spans) {
  if (spans.isEmpty) return const <LayoutRegion>[];

  final edges = <int>{};
  for (final span in spans) {
    edges
      ..add(span.start)
      ..add(span.end);
  }
  final points = edges.toList()..sort();

  final regions = <LayoutRegion>[];
  for (var i = 0; i < points.length - 1; i++) {
    final from = points[i];
    final to = points[i + 1];
    if (to <= from) continue;

    final active =
        <CalendarSpan>[
          for (final span in spans)
            if (span.start <= from && span.end >= to) span,
        ]..sort((a, b) {
          final byStart = a.start.compareTo(b.start);
          if (byStart != 0) return byStart;
          final byEnd = b.end.compareTo(a.end);
          if (byEnd != 0) return byEnd;
          return a.order.compareTo(b.order);
        });

    if (active.isEmpty) continue;
    regions.add(
      LayoutRegion(
        start: from,
        end: to,
        slots: <CalendarSegment>[
          for (var lane = 0; lane < active.length; lane++)
            CalendarSegment(
              id: active[lane].id,
              start: from,
              end: to,
              lane: lane,
              lanes: active.length,
            ),
        ],
      ),
    );
  }
  return regions;
}

/// 互相（间接）重叠的一组事项。
class SpanCluster {
  const SpanCluster({
    required this.spans,
    required this.start,
    required this.end,
  });

  final List<CalendarSpan> spans;
  final int start;
  final int end;

  int get count => spans.length;

  @override
  String toString() => 'SpanCluster($start–$end, ${spans.length} items)';
}

/// 把重叠关系连成簇：`[8:00-10:00]` 与 `[9:00-9:30]` 互相重叠即为同簇。
List<SpanCluster> spanClusters(List<CalendarSpan> spans) {
  if (spans.isEmpty) return const <SpanCluster>[];
  final sorted = [...spans]
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.order.compareTo(b.order);
    });

  final clusters = <SpanCluster>[];
  var current = <CalendarSpan>[];
  var clusterStart = 0;
  var clusterEnd = 0;

  void flush() {
    if (current.isEmpty) return;
    clusters.add(
      SpanCluster(
        spans: List<CalendarSpan>.unmodifiable(current),
        start: clusterStart,
        end: clusterEnd,
      ),
    );
    current = <CalendarSpan>[];
  }

  for (final span in sorted) {
    if (current.isEmpty) {
      current = <CalendarSpan>[span];
      clusterStart = span.start;
      clusterEnd = span.end;
      continue;
    }
    if (span.start < clusterEnd) {
      current.add(span);
      clusterEnd = math.max(clusterEnd, span.end);
    } else {
      flush();
      current = <CalendarSpan>[span];
      clusterStart = span.start;
      clusterEnd = span.end;
    }
  }
  flush();
  return clusters;
}

/// 某事项在一天内的渲染结果。
class DayBlockLayout {
  const DayBlockLayout({
    required this.id,
    required this.segments,
    required this.mode,
    required this.lanes,
    required this.anchorIndex,
  });

  final String id;

  /// 按时间升序、首尾相接（`segments[i].end == segments[i+1].start`）。
  final List<CalendarSegment> segments;

  final DayBlockMode mode;

  /// 该事项实际遇到的峰值并发度。
  final int lanes;

  /// 标题绘制在哪一段（优先首段；首段太矮则取最高段）。
  final int anchorIndex;

  CalendarSegment get anchor => segments[anchorIndex];

  int get start => segments.first.start;
  int get end => segments.last.end;

  bool get isConflicted => lanes > 1;

  /// 各段宽度不同 ⇒ 需要异形连续外轮廓。
  bool get isStepped {
    if (segments.length < 2) return false;
    final first = segments.first;
    for (final segment in segments.skip(1)) {
      if (segment.lane != first.lane || segment.lanes != first.lanes) {
        return true;
      }
    }
    return false;
  }

  @override
  String toString() =>
      'DayBlockLayout($id, ${segments.length} segs, ${mode.name}, lanes=$lanes)';
}

/// 整列堆叠带：三路以上放不下全名时，用一条满宽竖带表达「同时发生」。
class DayStackLayout {
  const DayStackLayout({
    required this.ids,
    required this.start,
    required this.end,
    required this.lanes,
  });

  final List<String> ids;
  final int start;
  final int end;
  final int lanes;

  int get count => ids.length;
}

/// 一天的完整布局结果。
class DayLayout {
  const DayLayout({required this.blocks, required this.stacks});

  static const DayLayout empty = DayLayout(
    blocks: <DayBlockLayout>[],
    stacks: <DayStackLayout>[],
  );

  final List<DayBlockLayout> blocks;
  final List<DayStackLayout> stacks;

  Iterable<DayBlockLayout> get _all => blocks;

  DayBlockLayout? blockOf(String id) {
    for (final block in _all) {
      if (block.id == id) return block;
    }
    return null;
  }

  /// 该事项是否处在冲突中（并排或堆叠带）。
  bool isConflicted(String id) {
    final block = blockOf(id);
    if (block != null) return block.isConflicted;
    for (final stack in stacks) {
      if (stack.ids.contains(id)) return true;
    }
    return false;
  }

  /// 该事项最后一个可见时间片的结束时刻。
  int? endOf(String id) {
    final ends = [
      for (final block in blocks)
        if (block.id == id) block.end,
      for (final stack in stacks)
        if (stack.ids.contains(id)) stack.end,
    ];
    return ends.isEmpty ? null : ends.reduce(math.max);
  }
}

/// 仅在拥挤的时间片显示摘要。此前和此后的课程仍按实际并发分栏。
DayLayout layoutDay(
  List<CalendarSpan> spans, {
  required double laneWidth,
  required double k,
  required double textScale,
  required String Function(String id) titleOf,
  bool collapseMultiway = false,
  bool Function(String title, double width, double height, DayBlockMode mode)?
  fitsTitle,
}) {
  final blocks = <DayBlockLayout>[];
  final stacks = <DayStackLayout>[];
  final segmentsById = <String, List<CalendarSegment>>{};
  final peakById = <String, int>{};

  for (final region in layoutRegions(spans)) {
    final lanes = region.lanes;
    final titles = region.ids.map(titleOf).toList();
    final width = laneWidth / lanes;
    final height = (region.end - region.start) * k;
    final mode = chooseMode(
      laneWidth: laneWidth,
      lanes: lanes,
      activeTitles: fitsTitle == null ? titles : const [],
      height: height,
      textScale: textScale,
    );
    final unreadable =
        (collapseMultiway && lanes >= 3) ||
        mode == DayBlockMode.stack ||
        mode == DayBlockMode.chip ||
        (lanes == 2 &&
            charsPerLine(width: width, mode: mode, textScale: textScale) < 2) ||
        (lanes >= 3 &&
            fitsTitle != null &&
            titles.any((title) => !fitsTitle(title, width, height, mode)));
    if (unreadable) {
      stacks.add(
        DayStackLayout(
          ids: region.ids,
          start: region.start,
          end: region.end,
          lanes: lanes,
        ),
      );
    }
    for (final slot in region.slots) {
      peakById.update(
        slot.id,
        (peak) => math.max(peak, lanes),
        ifAbsent: () => lanes,
      );
      if (!unreadable) (segmentsById[slot.id] ??= []).add(slot);
    }
  }

  for (final span in spans) {
    final segments = <CalendarSegment>[];
    void finishBlock() {
      if (segments.isEmpty) return;
      final anchorIndex = _anchorIndex(segments, k);
      final anchor = segments[anchorIndex];
      blocks.add(
        DayBlockLayout(
          id: span.id,
          segments: List.unmodifiable(segments),
          mode: chooseMode(
            laneWidth: laneWidth,
            lanes: anchor.lanes,
            activeTitles: const [],
            height: anchor.duration * k,
            textScale: textScale,
          ),
          lanes: peakById[span.id]!,
          anchorIndex: anchorIndex,
        ),
      );
      segments.clear();
    }

    for (final slot in segmentsById[span.id] ?? const <CalendarSegment>[]) {
      if (segments.isNotEmpty) {
        final last = segments.last;
        if (last.end != slot.start || !_overlappingLanes(last, slot)) {
          finishBlock();
        } else if (last.lane == slot.lane && last.lanes == slot.lanes) {
          segments[segments.length - 1] = CalendarSegment(
            id: slot.id,
            start: last.start,
            end: slot.end,
            lane: slot.lane,
            lanes: slot.lanes,
          );
          continue;
        }
      }
      segments.add(slot);
    }
    finishBlock();
  }
  blocks.sort((a, b) => a.start.compareTo(b.start));
  return DayLayout(blocks: blocks, stacks: stacks);
}

bool _overlappingLanes(CalendarSegment a, CalendarSegment b) =>
    a.lane * b.lanes < (b.lane + 1) * a.lanes &&
    b.lane * a.lanes < (a.lane + 1) * b.lanes;

/// 标题落点：优先首段；首段高 < 34dp 时取最高段。
int _anchorIndex(List<CalendarSegment> segments, double k) {
  if (segments.length == 1) return 0;
  final firstHeight = segments.first.duration * k;
  if (firstHeight >= 34) return 0;
  var best = 0;
  var bestHeight = firstHeight;
  for (var i = 1; i < segments.length; i++) {
    final height = segments[i].duration * k;
    if (height > bestHeight) {
      best = i;
      bestHeight = height;
    }
  }
  return best;
}

/// 截止时间标记：只取时刻，不参与列宽计算。
///
/// 旧实现为此预留最多 30% 列宽，导致当天所有课程一起变窄；
/// 这里明确「截止标记是叠加层，不是布局元素」。
class DeadlineMark {
  const DeadlineMark({required this.id, required this.minute});

  final String id;
  final int minute;
}
