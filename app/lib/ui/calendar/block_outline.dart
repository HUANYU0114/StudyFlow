import 'dart:math' as math;
import 'dart:ui' show ClipOp;

import 'package:flutter/material.dart';

import '../../domain/conflict_layout.dart';
import '../../domain/time_axis.dart';

/// 由「若干首尾相接的矩形」构造一条连续外轮廓路径。
///
/// 为什么不用 `Path.combine(union, rrectA, rrectB)`：两个圆角矩形上下相接时，
/// 交界处的内侧圆角各自向内收缩，并集会在两侧留下 1–2dp 的「腰」，肉眼可见。
/// 这里改为手工走一遍阶梯轮廓，**只在整体最外层的四个角做圆角**，
/// 段与段之间是直线，天然没有接缝、也没有腰。
Path steppedBlockPath(List<Rect> rects, {double radius = 9}) {
  if (rects.isEmpty) return Path();
  if (rects.length == 1) {
    final rect = rects.single;
    final r = _clampRadius(radius, rect);
    return Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)));
  }

  final first = rects.first;
  final last = rects.last;
  final totalHeight = last.bottom - first.top;
  final rTop = math.min(_clampRadius(radius, first), totalHeight / 2);
  final rBottom = math.min(_clampRadius(radius, last), totalHeight / 2);

  final path = Path()..moveTo(first.left + rTop, first.top);
  path.lineTo(first.right - rTop, first.top);
  path.arcToPoint(
    Offset(first.right, first.top + rTop),
    radius: Radius.circular(rTop),
  );

  // 右侧：逐段下行，遇到宽度变化做一次水平位移（阶梯）。
  for (var i = 0; i < rects.length; i++) {
    final rect = rects[i];
    if (i == rects.length - 1) {
      path.lineTo(rect.right, rect.bottom - rBottom);
      path.arcToPoint(
        Offset(rect.right - rBottom, rect.bottom),
        radius: Radius.circular(rBottom),
      );
    } else {
      final next = rects[i + 1];
      path.lineTo(rect.right, next.top);
      path.lineTo(next.right, next.top);
    }
  }

  path.lineTo(last.left + rBottom, last.bottom);
  path.arcToPoint(
    Offset(last.left, last.bottom - rBottom),
    radius: Radius.circular(rBottom),
  );

  // 左侧：逐段上行，同样做阶梯。
  for (var i = rects.length - 1; i >= 0; i--) {
    final rect = rects[i];
    if (i == 0) {
      path.lineTo(rect.left, rect.top + rTop);
      path.arcToPoint(
        Offset(rect.left + rTop, rect.top),
        radius: Radius.circular(rTop),
      );
    } else {
      final previous = rects[i - 1];
      path.lineTo(rect.left, previous.bottom);
      path.lineTo(previous.left, previous.bottom);
    }
  }

  return path..close();
}

double _clampRadius(double radius, Rect rect) =>
    math.max(0, math.min(radius, math.min(rect.width / 2, rect.height / 2)));

/// 某块在画布上的各段矩形（相对当日列，x 已含 1dp 外缩进）。
///
/// `laneArea` = 列宽 − 2dp；`x` 为该列在画布中的左边界。
/// 栏与栏之间不额外留缝：外层已各留 1dp，块自身有 1dp 内描边，
/// 视觉上仍是 2dp 缝，但「并排每栏宽度」严格等于 `laneArea / lanes`。
List<Rect> blockRects(
  DayBlockLayout block, {
  required TimeAxis axis,
  required double laneArea,
  required double x,
}) {
  final rects = <Rect>[];
  final count = block.segments.length;
  for (var i = 0; i < count; i++) {
    final segment = block.segments[i];
    final laneWidth = laneArea / segment.lanes;
    final left = x + 1 + segment.lane * laneWidth;
    final start = axis.y(segment.start);
    final end = axis.y(segment.end);
    final inset = math.min(1.0, (end - start) / 4);
    final top = start + (i == 0 ? inset : 0);
    final bottom = end - (i == count - 1 ? inset : 0);
    rects.add(
      Rect.fromLTRB(left, top, left + laneWidth, math.max(bottom, top)),
    );
  }
  return rects;
}

/// 连续外轮廓绘制：一次填充 + 一次描边，因此段与段之间不会出现内部接缝。
class BlockOutlinePainter extends CustomPainter {
  const BlockOutlinePainter({
    required this.path,
    required this.fill,
    required this.stroke,
    this.strokeWidth = 1,
    this.dashed = false,
    this.strokeGap,
  });

  final Path path;
  final Color fill;
  final Color stroke;
  final double strokeWidth;
  final Rect? strokeGap;

  /// 停课等「虚线」块。虚线用 PathMetrics 手工切段，不用 border-style dashed。
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(path, Paint()..color = fill);

    final paint = Paint()
      ..color = stroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.save();
    canvas.clipPath(path, doAntiAlias: true);
    if (strokeGap case final gap?) {
      canvas.clipRect(gap, clipOp: ClipOp.difference);
    }
    paint.strokeWidth *= 2;
    if (!dashed) {
      canvas.drawPath(path, paint);
      canvas.restore();
      return;
    }

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      const dash = 3.0;
      const gap = 2.4;
      while (distance < metric.length) {
        final end = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gap;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BlockOutlinePainter oldDelegate) =>
      oldDelegate.path != path ||
      oldDelegate.fill != fill ||
      oldDelegate.stroke != stroke ||
      oldDelegate.dashed != dashed ||
      oldDelegate.strokeGap != strokeGap ||
      oldDelegate.strokeWidth != strokeWidth;
}
