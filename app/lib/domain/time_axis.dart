import 'dart:math' as math;

/// 一段「可压缩的空档」，单位为当日分钟（0–1440）。
///
/// 只在空档压缩模式下出现；严格等比例模式下 `TimeAxis.gaps` 恒为空。
class TimeGap {
  const TimeGap(this.start, this.end);

  final int start;
  final int end;

  int get length => end - start;

  @override
  String toString() => 'TimeGap($start–$end, ${length}min)';
}

/// 时间窗取值策略。
enum AxisWindowMode {
  /// 跟随本周事项自动取值（默认）。
  following,

  /// 强制 0:00–24:00，保证任何时刻都可访问。
  fullDay,
}

/// 分段线性时间轴：真实分钟 → 画布 y。
///
/// 核心不变量：在 `[windowStart, windowEnd]` 上 `y` **严格单调递增**。
/// - 严格模式（`gaps` 为空）：`y(m) = (m − start) × k`，纯线性。
/// - 压缩模式：空档按 `visible / length` 比例分摊压缩量，
///   空档内斜率 = `k × gapHeight / length > 0`，不会坍缩成一点。
///
/// 值对象：不可变，构建一次整屏复用，**禁止在 build() 内重算**。
class TimeAxis {
  TimeAxis({
    required this.windowStart,
    required this.windowEnd,
    required this.k,
    List<TimeGap> gaps = const <TimeGap>[],
    this.gapHeight = 22.0,
  }) : assert(windowEnd > windowStart, '窗口下界必须大于上界'),
       assert(k > 0, 'k 必须为正'),
       gaps = List<TimeGap>.unmodifiable(gaps);

  /// 基准密度：dp/分钟。`k = density / 60`。
  static const double baseK = 1.05;

  /// 压缩带的渲染高度（dp）。
  static const double defaultGapHeight = 22.0;

  final int windowStart;
  final int windowEnd;

  /// dp / 分钟。
  final double k;

  /// 已排序、互不重叠、时长大 `minGap`、且不贴窗口两端的空档。
  final List<TimeGap> gaps;

  final double gapHeight;

  bool get isStrict => gaps.isEmpty;

  /// 画布总高（dp）。
  double get height => yOf(windowEnd.toDouble());

  /// 可见窗口时长（分钟）。
  int get spanMinutes => windowEnd - windowStart;

  /// 某分钟对应的 y（dp）。超出窗口的输入被夹紧。
  double y(int minute) => yOf(minute.toDouble());

  /// 浮点版本，供插值与动画使用。
  double yOf(double minute) {
    final m = minute.clamp(windowStart.toDouble(), windowEnd.toDouble());
    if (isStrict) return (m - windowStart) * k;
    return (m - windowStart) * k - _collapsed(m);
  }

  /// 累计压缩量。严格模式恒为 0。
  ///
  /// `collapsed(m) = Σ min(m, g.end) − g.start 的可见部分 × k × (1 − H / L)`
  double _collapsed(double m) {
    if (gaps.isEmpty) return 0;
    var sum = 0.0;
    for (final gap in gaps) {
      if (m <= gap.start) break;
      final length = gap.length.toDouble();
      final visible = (m < gap.end ? m : gap.end.toDouble()) - gap.start;
      if (visible <= 0) continue;
      sum += visible * k - (visible / length) * gapHeight;
    }
    return sum;
  }

  /// 逆函数：y → 分钟（浮点，区间内线性插值）。
  ///
  /// `y` 严格单调 ⇒ 二分必收敛；窗口 ≤ 1440 分钟，11 次迭代足够。
  double minuteAt(double py) {
    if (py <= 0) return windowStart.toDouble();
    if (py >= height) return windowEnd.toDouble();
    var lo = windowStart;
    var hi = windowEnd;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (yOf(mid.toDouble()) <= py) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final yLo = yOf(lo.toDouble());
    final yHi = yOf(hi.toDouble());
    if (yHi - yLo <= 0) return lo.toDouble();
    return lo + (py - yLo) / (yHi - yLo);
  }

  /// 逆函数取整（滚动定位用）。
  int minuteAtInt(double py) =>
      minuteAt(py).round().clamp(windowStart, windowEnd);

  /// 当前 y 是否落在可见窗口内。
  bool containsMinute(int minute) =>
      minute >= windowStart && minute <= windowEnd;

  /// 由本周事项求解时间窗（数据驱动 + 双向 clamp）。
  ///
  /// ```
  /// lo = min(有起止时刻事项的 start)，无则 480
  /// hi = max(有起止时刻事项的 end)，无则 1080
  /// start = clamp(floor30(lo − 30), 0, 420)      // 最早上界 07:00
  /// end   = clamp(ceil30(hi + 30), 1080, 1440)   // 最晚下界 18:00
  /// ```
  factory TimeAxis.fit({
    Iterable<({int start, int end})> spans = const <({int start, int end})>[],
    double k = baseK,
    bool compress = false,
    double gapHeight = defaultGapHeight,
    int minGapMinutes = 20,
    AxisWindowMode windowMode = AxisWindowMode.following,
  }) {
    if (windowMode == AxisWindowMode.fullDay) {
      // 全天窗口不压缩：把整天空档压扁会让「几点」彻底失去意义。
      return TimeAxis(windowStart: 0, windowEnd: 1440, k: k);
    }

    final intervals = <({int start, int end})>[
      for (final span in spans)
        if (span.end > span.start) span,
    ];

    // 无事项：直接回落到 07:00–18:00，不要走「默认 hi + 30」再夹紧的老路。
    if (intervals.isEmpty) {
      return TimeAxis(windowStart: 420, windowEnd: 1080, k: k);
    }

    final lo = intervals.map((span) => span.start).reduce(math.min);
    final hi = intervals.map((span) => span.end).reduce(math.max);

    var start = _floorTo30(lo - 30);
    if (start < 0) start = 0;
    if (start > 420) start = 420;

    var end = _ceilTo30(hi + 30);
    if (end < 1080) end = 1080;
    if (end > 1440) end = 1440;
    if (end <= start) end = math.min(1440, start + 120);

    final gaps = compress
        ? _findGaps(intervals, start, end, k, gapHeight, minGapMinutes)
        : const <TimeGap>[];

    return TimeAxis(
      windowStart: start,
      windowEnd: end,
      k: k,
      gaps: gaps,
      gapHeight: gapHeight,
    );
  }

  /// 压缩模式：所有 `y` 相邻差恒为正（严格单调）。
  static List<TimeGap> _findGaps(
    List<({int start, int end})> intervals,
    int windowStart,
    int windowEnd,
    double k,
    double gapHeight,
    int minGapMinutes,
  ) {
    final clipped =
        <({int start, int end})>[
            for (final span in intervals)
              (
                start: math.max(span.start, windowStart),
                end: math.min(span.end, windowEnd),
              ),
          ]
          ..removeWhere((span) => span.end <= span.start)
          ..sort((a, b) => a.start.compareTo(b.start));

    final raw = <TimeGap>[];
    var cursor = windowStart;
    for (final span in clipped) {
      if (span.start > cursor) raw.add(TimeGap(cursor, span.start));
      cursor = math.max(cursor, span.end);
    }
    if (cursor < windowEnd) raw.add(TimeGap(cursor, windowEnd));

    return <TimeGap>[
      for (final gap in raw)
        // 不贴窗口两端（贴边压缩没有收益，只会让首末刻度变形）；
        // 且仅压缩「原始高度大于目标高度」的空档。
        if (gap.length > minGapMinutes &&
            gap.start > windowStart &&
            gap.end < windowEnd &&
            gap.length * k > gapHeight)
          gap,
    ];
  }

  static int _floorTo30(int minute) => (minute / 30).floor() * 30;

  static int _ceilTo30(int minute) => (minute / 30).ceil() * 30;

  @override
  String toString() =>
      'TimeAxis($windowStart–$windowEnd, k=$k, gaps=${gaps.length}, '
      'h=${height.toStringAsFixed(1)})';
}

/// 轴缓存键。任一字段变化即视为需要重建，见 DESIGN_SPEC §1.5 失效表。
class AxisRequest {
  const AxisRequest({
    required this.weekStamp,
    required this.dataSignature,
    required this.compress,
    required this.k,
    required this.gapHeight,
    required this.windowMode,
  });

  final int weekStamp;
  final String dataSignature;
  final bool compress;
  final double k;
  final double gapHeight;
  final AxisWindowMode windowMode;

  @override
  bool operator ==(Object other) =>
      other is AxisRequest &&
      other.weekStamp == weekStamp &&
      other.dataSignature == dataSignature &&
      other.compress == compress &&
      other.k == k &&
      other.gapHeight == gapHeight &&
      other.windowMode == windowMode;

  @override
  int get hashCode =>
      Object.hash(weekStamp, dataSignature, compress, k, gapHeight, windowMode);

  @override
  String toString() =>
      'AxisRequest(week=$weekStamp, sig=$dataSignature, compress=$compress, '
      'k=$k, mode=${windowMode.name})';
}

/// 小容量轴缓存：同键复用同一实例，异键重建。
///
/// 「新增 / 删除 / 修改事项」会改变 `dataSignature`，因此自然失效；
/// 仅滚动 / 切主题 / 开关详情面板不会走到这里，等价于不重建。
class TimeAxisCache {
  TimeAxisCache({this.capacity = 8});

  final int capacity;
  final Map<AxisRequest, TimeAxis> _entries = <AxisRequest, TimeAxis>{};

  int get length => _entries.length;

  TimeAxis resolve(
    AxisRequest request,
    TimeAxis Function(AxisRequest request) build,
  ) {
    final cached = _entries[request];
    if (cached != null) return cached;
    if (_entries.length >= capacity) {
      _entries.remove(_entries.keys.first);
    }
    final axis = build(request);
    _entries[request] = axis;
    return axis;
  }

  void clear() => _entries.clear();
}
