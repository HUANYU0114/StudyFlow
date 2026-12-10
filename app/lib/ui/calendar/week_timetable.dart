import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/block_metrics.dart';
import '../../domain/calendar_layout.dart' show WeekDisplayDay;
import '../../domain/conflict_layout.dart';
import '../../domain/item_timing.dart';
import '../../domain/time_axis.dart';
import '../../domain/timetable_display.dart';
import 'timetable_appearance.dart';
import '../design/theme.dart';
import '../design/components.dart';
import 'block_outline.dart';

class WeekTimetable extends StatefulWidget {
  const WeekTimetable({
    super.key,
    required this.range,
    required this.now,
    required this.selected,
    required this.density,
    required this.periods,
    required this.entries,
    required this.labelsOn,
    required this.tint,
    required this.summary,
    required this.open,
    required this.select,
    this.step,
    required this.topMinute,
    required this.onTopMinute,
    this.display = const TimetableDisplay(),
  });

  final DayRange range;
  final DateTime now;
  final DateTime selected;
  final int density;
  final TimetableDisplay display;
  final Map<int, LessonTime> periods;
  final List<CalendarEntry> entries;
  final List<String> Function(DateTime) labelsOn;
  final Color Function(BuildContext, CalendarEntry) tint;
  final String Function(CalendarEntry) summary;
  final ValueChanged<CalendarEntry> open;
  final ValueChanged<DateTime> select;
  final ValueChanged<int>? step;
  final double? topMinute;
  final ValueChanged<double> onTopMinute;

  @override
  State<WeekTimetable> createState() => _WeekTimetableState();
}

class _WeekTimetableState extends State<WeekTimetable> {
  late TimeAxis _axis;
  late final ScrollController _scroll;
  double _swipe = 0;

  TimeAxis _axisForDensity() => TimeAxis(
    windowStart: WeekDisplayDay.firstMinute,
    windowEnd: WeekDisplayDay.lastMinute,
    k: widget.density / 60,
  );

  int get _firstBell {
    final clock =
        widget.periods[1]?.first ??
        widget.periods.values
            .map((period) => period.first!)
            .fold<int?>(
              null,
              (earliest, start) =>
                  earliest == null ? start : math.min(earliest, start),
            );
    return clock == null
        ? WeekDisplayDay.firstMinute
        : WeekDisplayDay.axisMinute(clock);
  }

  int get _defaultAnchor {
    final days = _visibleDays;
    final positions = [for (final day in days) ...day.timedPositions];
    return positions.isEmpty ? _firstBell : positions.reduce(math.min);
  }

  List<_Day> get _visibleDays => [
    for (final date in widget.range.days)
      _Day(WeekDisplayDay(date), widget.entries, widget.labelsOn(date)),
  ];

  @override
  void initState() {
    super.initState();
    _axis = _axisForDensity();
    _scroll = ScrollController(
      initialScrollOffset: _axis.yOf(
        widget.topMinute ?? _defaultAnchor.toDouble(),
      ),
      keepScrollOffset: false,
    )..addListener(_savePosition);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _savePosition();
    });
  }

  @override
  void didUpdateWidget(covariant WeekTimetable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.density == oldWidget.density) return;
    final top = _scroll.hasClients
        ? _axis.minuteAt(_scroll.offset)
        : widget.topMinute ?? _defaultAnchor.toDouble();
    _axis = _axisForDensity();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _jump(_axis.yOf(top));
    });
  }

  void _savePosition() {
    if (_scroll.hasClients) widget.onTopMinute(_axis.minuteAt(_scroll.offset));
  }

  void _jump(double offset) {
    if (_scroll.hasClients) {
      _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Theme.of(context).platform == TargetPlatform.windows;
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    final first = _firstBell;
    final days = _visibleDays;
    final early = [
      for (final day in days)
        ...day.timedPositions.where((minute) => minute < first),
    ];
    final background = timetableBackground(context, widget.display);
    final headerHeight = (desktop ? 43.0 : 37.0) * scale.clamp(1.0, 1.7);
    final firstEarly = early.isEmpty ? null : early.reduce(math.min);
    final axisHeight = _axis.height + math.max(16.0, 11 * scale + 3);
    return Material(
      color: background,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final baseGutter = bounds.maxWidth < 340 ? 34.0 : 36.0;
          final gutter = desktop
              ? 56.0
              : baseGutter + (scale - 1).clamp(0.0, .7) * 12;
          final column = (bounds.maxWidth - gutter) / 7;
          final hasUntimed = days.any((day) => day.untimed.isNotEmpty);
          return GestureDetector(
            onHorizontalDragStart: widget.step == null
                ? null
                : (_) => _swipe = 0,
            onHorizontalDragUpdate: widget.step == null
                ? null
                : (event) {
                    _swipe += event.delta.dx;
                  },
            onHorizontalDragEnd: widget.step == null
                ? null
                : (_) {
                    if (_swipe.abs() >= 36) {
                      widget.step?.call(_swipe < 0 ? 1 : -1);
                    }
                  },
            child: Column(
              children: [
                SizedBox(
                  height: headerHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: gutter,
                        child: firstEarly == null
                            ? const SizedBox.shrink()
                            : IconButton(
                                tooltip: '查看首节前事项',
                                padding: EdgeInsets.zero,
                                icon: const Icon(
                                  Icons.vertical_align_top,
                                  size: 19,
                                ),
                                onPressed: () => _jump(_axis.y(firstEarly) - 3),
                              ),
                      ),
                      for (final day in days)
                        Expanded(child: _dayHeader(context, day)),
                    ],
                  ),
                ),
                if (hasUntimed)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: gutter),
                        for (final day in days)
                          Expanded(
                            child: ColoredBox(
                              key: ValueKey(
                                'week-untimed-background-${civilKey(day.date)}',
                              ),
                              color: _dayBackground(context, day),
                              child: _untimedCell(context, day),
                            ),
                          ),
                      ],
                    ),
                  ),
                SizedBox(
                  height: 1,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: gutter,
                        child: ColoredBox(color: _grid(context)),
                      ),
                      for (final day in days)
                        Expanded(
                          child: ColoredBox(
                            color: day.date == civilDay(widget.now)
                                ? _dayBackground(context, day)
                                : _grid(context),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      key: const ValueKey('timetable-scroll'),
                      controller: _scroll,
                      primary: false,
                      child: SizedBox(
                        height: axisHeight,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: TimetableBackgroundImage(
                                display: widget.display,
                              ),
                            ),
                            Positioned(
                              left: 0,
                              top: 0,
                              width: gutter,
                              height: axisHeight,
                              child: _timeGutter(
                                context,
                                gutter,
                                desktop && column >= 85,
                              ),
                            ),
                            for (var index = 0; index < days.length; index++)
                              Positioned(
                                left: gutter + column * index,
                                top: 0,
                                width: column,
                                height: axisHeight,
                                child: _dayColumn(
                                  context,
                                  days[index],
                                  column,
                                  background,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _dayHeader(BuildContext context, _Day day) {
    final colors = context.flow;
    final today = day.date == civilDay(widget.now);
    final extra = day.labels.length + day.untimed.length;
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    final name = names[day.date.weekday - 1];
    StrutStyle strut(double size, double height) =>
        StrutStyle(fontSize: size, height: height, forceStrutHeight: true);
    return Semantics(
      key: ValueKey('timeline-${civilKey(day.date)}'),
      selected: day.date == widget.selected,
      label:
          '星期$name ${civilKey(day.date)}'
          '${today ? ' 今天' : ''}${extra == 0 ? '' : ' 全天及待定 $extra 项'}',
      child: InkWell(
        onTap: () {
          widget.select(day.date);
          _showDay(day);
        },
        child: ColoredBox(
          key: ValueKey('week-header-background-${civilKey(day.date)}'),
          color: _dayBackground(context, day),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    strutStyle: strut(10, 1.08),
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.08,
                      color: colors.muted,
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: today ? colors.accent : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '${day.date.day}',
                        maxLines: 1,
                        strutStyle: strut(12, 1.08),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.08,
                          fontWeight: FontWeight.w700,
                          color: today ? _onAccent(context) : colors.ink,
                        ),
                      ),
                    ),
                  ),
                  if (day.labels.isNotEmpty)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.caution.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Text(
                          day.labels.length == 1
                              ? day.labels.first
                              : '另有${day.labels.length}项',
                          key: ValueKey('day-extra-${civilKey(day.date)}'),
                          strutStyle: strut(8, 1.05),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 8,
                            height: 1.05,
                            color: colors.caution,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (day.deadlines.isNotEmpty)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Icon(
                    Icons.flag_rounded,
                    size: 8,
                    color: colors.caution,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _dayBackground(BuildContext context, _Day day) =>
      day.date == civilDay(widget.now)
      ? Theme.of(context).platform == TargetPlatform.windows
            ? context.flow.accent.withValues(
                alpha: context.flow.dark ? .12 : .055,
              )
            : context.flow.today
      : Colors.transparent;

  Color _onAccent(BuildContext context) =>
      context.flow.dark ? const Color(0xff12141c) : Colors.white;

  Color _grid(BuildContext context) =>
      context.flow.dark ? const Color(0xff292d3b) : const Color(0xffe8eaf2);

  Widget _untimedCell(BuildContext context, _Day day) {
    if (day.untimed.isEmpty) return const SizedBox.shrink();
    final first = day.untimed.first;
    final extra = day.untimed.length - 1;
    return Semantics(
      label:
          '未定时 · ${day.untimed.map((entry) => '${entry.title} · ${widget.summary(entry)}').join('、')}',
      button: true,
      child: InkWell(
        key: ValueKey('week-untimed-${civilKey(day.date)}'),
        onTap: () {
          widget.select(day.date);
          _showDay(day, untimedOnly: true);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: Row(
            children: [
              Icon(
                _kindIcon(first.kind),
                size: 10,
                color: widget.tint(context, first),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Text(
                  first.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 9, color: context.flow.ink),
                ),
              ),
              if (extra > 0)
                Text(
                  '+$extra',
                  style: TextStyle(fontSize: 8, color: context.flow.muted),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _kindIcon(CalendarBusinessKind kind) => switch (kind) {
    CalendarBusinessKind.course => Icons.menu_book_outlined,
    CalendarBusinessKind.schedule => Icons.event_outlined,
    CalendarBusinessKind.exam => Icons.school_outlined,
    CalendarBusinessKind.todo => Icons.flag_rounded,
  };

  Widget _timeGutter(BuildContext context, double width, bool wide) {
    final style = TextStyle(fontSize: wide ? 10.5 : 9, height: 1.12);
    final scaler = MediaQuery.textScalerOf(context);
    final labelHeight = scaler.scale(style.fontSize!) * style.height!;
    final halfHourLabels =
        wide && width >= scaler.scale(45) && 30 * _axis.k > labelHeight + 3;
    final step = halfHourLabels ? 30 : 60;
    final periods = widget.periods.entries.toList()
      ..sort((a, b) => a.value.first!.compareTo(b.value.first!));
    if (periods.isNotEmpty) {
      return Stack(
        children: [
          for (final minute in [_axis.windowStart, 1440, _axis.windowEnd])
            Positioned(
              left: 2,
              top: _axis.y(minute),
              child: Text(
                _clock(minute % 1440),
                style: style.copyWith(color: context.flow.muted),
              ),
            ),
          for (final (index, period) in periods.indexed)
            Positioned(
              top: _axis.y(WeekDisplayDay.axisMinute(period.value.first!)),
              left: 2,
              right: 2,
              child: Semantics(
                label:
                    '第 ${period.key} 节 ${_clock(period.value.first!)} 至 ${_clock(period.value.last!)}',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${period.key} 节',
                      style: style.copyWith(
                        color: context.flow.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _clock(period.value.first!),
                      style: style.copyWith(color: context.flow.muted),
                    ),
                    if (labelHeight * 3 <
                        (index + 1 < periods.length
                                ? periods[index + 1].value.first! -
                                      period.value.first!
                                : period.value.last! - period.value.first!) *
                            _axis.k)
                      Text(
                        _clock(period.value.last!),
                        style: style.copyWith(color: context.flow.muted),
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return Stack(
      children: [
        for (
          var minute = _axis.windowStart;
          minute <= _axis.windowEnd;
          minute += step
        )
          Positioned(
            top: _axis.y(minute),
            left: 2,
            right: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _clock(minute % 1440),
                style: style.copyWith(color: context.flow.muted),
              ),
            ),
          ),
      ],
    );
  }

  Widget _dayColumn(
    BuildContext context,
    _Day day,
    double width,
    Color background,
  ) {
    final colors = context.flow;
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    final grid = _grid(context);
    final layout = layoutDay(
      day.spans,
      laneWidth: width - 2,
      k: _axis.k,
      textScale: scale,
      titleOf: (id) => day.byId[id]!.title,
      collapseMultiway: true,
      fitsTitle: (title, width, height, mode) {
        final spec = blockModes[mode]!;
        final pad = effectivePadX(spec, scale);
        return _fits(
          context,
          title,
          _titleStyle(spec, colors.ink),
          width - pad * 2,
          height - spec.padY - 2,
          spec.maxLines,
        );
      },
    );
    final positioned = <Widget>[
      for (final block in layout.blocks)
        ..._courseBlock(context, day, block, width, background),
      for (final stack in layout.stacks) _stackBand(context, day, stack, width),
    ];
    final deadlines = day.deadlines.map((mark) => mark.minute).toSet();
    return DecoratedBox(
      key: ValueKey('timeline-background-${civilKey(day.date)}'),
      decoration: BoxDecoration(
        color: day.date == civilDay(widget.now)
            ? _dayBackground(context, day)
            : null,
      ),
      child: Stack(
        children: [
          for (
            var minute = _axis.windowStart;
            minute <= _axis.windowEnd;
            minute += 30
          )
            Positioned(
              key: ValueKey('week-tick-${civilKey(day.date)}-$minute'),
              left: 0,
              right: 0,
              top: _axis.y(minute),
              child: IgnorePointer(
                child: ColoredBox(
                  color: minute % 60 == 0 ? grid : grid.withValues(alpha: .55),
                  child: const SizedBox(height: .6),
                ),
              ),
            ),
          ...positioned,
          for (final point in day.points.entries)
            Positioned(
              key: ValueKey('week-point-${civilKey(day.date)}-${point.key}'),
              top: _axis.y(point.key) - 6,
              left: 1,
              child: _pointMarker(context, day, point.value, background),
            ),
          for (final minute in deadlines)
            Positioned(
              key: ValueKey('deadline-${civilKey(day.date)}-$minute'),
              top: _axis.y(minute) - 4.5,
              right: 1,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.caution,
                      shape: BoxShape.circle,
                      border: Border.all(color: background, width: 1.5),
                    ),
                    child: const SizedBox.square(dimension: 9),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pointMarker(
    BuildContext context,
    _Day day,
    List<CalendarEntry> entries,
    Color background,
  ) {
    final entry = entries.first;
    final label = entries
        .map((item) => '${item.title} · ${widget.summary(item)}')
        .join('、');
    void open() => entries.length == 1
        ? widget.open(entry)
        : _showDay(day, points: entries);
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: open,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(3),
            ),
            child: Icon(
              entries.length == 1 ? _kindIcon(entry.kind) : Icons.layers,
              size: 12,
              color: widget.tint(context, entry),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _courseBlock(
    BuildContext context,
    _Day day,
    DayBlockLayout block,
    double column,
    Color background,
  ) {
    final entry = day.byId[block.id]!;
    final rects = blockRects(block, axis: _axis, laneArea: column - 2, x: 0);
    final bounds = rects.reduce((a, b) => a.expandToInclude(b));
    final anchor = rects[block.anchorIndex];
    final tint = widget.tint(context, entry);
    final fill = timetableCardFill(context, widget.display, tint, background);
    final ink = timetableCardInk(context, widget.display, tint, fill);
    final contents = _blockText(context, entry, ink, block.mode, anchor.size);
    final path = steppedBlockPath(
      rects.map((rect) => rect.shift(-bounds.topLeft)).toList(),
      radius: math.min(
        widget.display.cardRadius ?? 8,
        rects.map((rect) => rect.width).reduce(math.min) / 4,
      ),
    );
    final conflicts = day.conflictsOf(block.id);
    final label = [
      entry.title,
      widget.summary(entry),
      if (conflicts.length > 1) '时间冲突',
    ].join(' · ');
    void open() => conflicts.length > 1
        ? _showDay(day, conflicts: conflicts)
        : widget.open(entry);
    return [
      Positioned.fromRect(
        rect: bounds,
        child: IgnorePointer(
          child: CustomPaint(
            painter: BlockOutlinePainter(
              path: path,
              fill: fill,
              stroke: tint.withValues(alpha: context.flow.dark ? .55 : .62),
              dashed: entry.cancelled,
            ),
          ),
        ),
      ),
      for (var index = 0; index < rects.length; index++)
        Positioned.fromRect(
          rect: rects[index],
          child: Semantics(
            button: true,
            label: label,
            onTap: open,
            child: Tooltip(
              message: label,
              excludeFromSemantics: true,
              child: GestureDetector(
                key: ValueKey(
                  'segment-${civilKey(day.date)}-${block.id}-${block.segments[index].start}',
                ),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: open,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      Positioned.fromRect(
        rect: anchor,
        child: IgnorePointer(child: ExcludeSemantics(child: contents)),
      ),
    ];
  }

  Widget _blockText(
    BuildContext context,
    CalendarEntry entry,
    Color ink,
    DayBlockMode mode,
    Size size,
  ) {
    final spec = blockModes[mode]!;
    final titleStyle = _titleStyle(spec, ink);
    final detailStyle = titleStyle.copyWith(fontWeight: FontWeight.w400);
    final scale =
        MediaQuery.textScalerOf(context).scale(spec.fontSize) / spec.fontSize;
    final pad = size.width < 60
        ? math.min(2.0, effectivePadX(spec, scale))
        : effectivePadX(spec, scale);
    final width = size.width - pad * 2;
    final height = size.height - spec.padY;
    final lineHeight = math.max(
      _lineHeight(context, titleStyle),
      _lineHeight(context, detailStyle),
    );
    var remaining = height ~/ lineHeight;
    if (width <= 0 || remaining < 1) return const SizedBox.shrink();

    final lesson = entry.lesson;
    final location =
        (lesson?.displayLocation ?? entry.local?.item.displayLocation)?.trim();
    final suffix = location?.split(RegExp(r'\s+')).lastOrNull;
    // In small cards keep the complete room identifier if the longer display
    // location would truncate it. The details page retains the original value.
    final compactLocation =
        suffix != null &&
            suffix != location &&
            RegExp(r'^[A-Za-z\u4e00-\u9fff][^\s]*\d').hasMatch(suffix)
        ? suffix
        : location;
    int linesFor(String text, TextStyle style) =>
        _fits(context, text, style, width, lineHeight, 1) ? 1 : 2;
    var room = location;
    var roomLines = room == null || room.isEmpty || remaining < 2
        ? 0
        : linesFor(room, detailStyle);
    if (roomLines == 2 &&
        (remaining == 2 ||
            !_fits(context, room!, detailStyle, width, lineHeight * 2, 2))) {
      room = compactLocation;
      roomLines = remaining == 2 ? 1 : linesFor(room!, detailStyle);
    }
    remaining -= 1 + roomLines;
    final teacher = widget.display.showTeacher ? lesson?.teacher?.trim() : null;
    final credits = widget.display.showCredits ? lesson?.credits : null;
    final creditText = credits == null || !credits.isFinite
        ? null
        : '${credits == credits.roundToDouble() ? credits.toInt() : credits}学分';
    final showCredit =
        remaining > 0 &&
        creditText != null &&
        _fits(context, creditText, detailStyle, width, lineHeight, 1);
    if (showCredit) remaining--;
    final showTeacher = remaining > 0 && teacher != null && teacher.isNotEmpty;
    if (showTeacher) remaining--;
    final titleLines = remaining > 0 ? linesFor(entry.title, titleStyle) : 1;
    final unusedHeight =
        height -
        (titleLines +
                roomLines +
                (showTeacher ? 1 : 0) +
                (showCredit ? 1 : 0)) *
            lineHeight;
    final detailRows =
        (roomLines > 0 ? 1 : 0) + (showTeacher ? 1 : 0) + (showCredit ? 1 : 0);
    final fieldGap = (unusedHeight / (detailRows + 2))
        .clamp(0.0, 4.0)
        .toDouble();

    return ClipRect(
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, spec.padTop, pad, spec.padBottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _blockLine(entry.title, titleStyle, titleLines),
            if (roomLines > 0) ...[
              SizedBox(height: fieldGap),
              _blockLine(room!, detailStyle, roomLines),
            ],
            if (showTeacher) ...[
              SizedBox(height: fieldGap * .5),
              _blockLine(teacher, detailStyle, 1),
            ],
            if (showCredit) ...[
              SizedBox(height: fieldGap * .5),
              _blockLine(creditText, detailStyle, 1),
            ],
          ],
        ),
      ),
    );
  }

  Widget _blockLine(String text, TextStyle style, int lines) => Text(
    text,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
    strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
    style: style,
  );

  TextStyle _titleStyle(BlockModeSpec spec, Color ink) => TextStyle(
    fontSize: spec.fontSize * widget.display.fontSize.factor,
    height: spec.lineHeight,
    fontWeight: FontWeight.w600,
    color: ink,
  );

  double _lineHeight(BuildContext context, TextStyle style) {
    final line = _textPainter(context, 'M', style, 1)..layout();
    final height = line.height;
    line.dispose();
    return height;
  }

  TextPainter _textPainter(
    BuildContext context,
    String text,
    TextStyle style,
    int lines,
  ) => TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
    maxLines: lines,
    ellipsis: '…',
  );

  bool _fits(
    BuildContext context,
    String title,
    TextStyle style,
    double width,
    double height,
    int maxLines,
  ) {
    if (width <= 0 || height <= 0) return false;
    final measured = _textPainter(context, title, style, maxLines)
      ..layout(maxWidth: width);
    final fits = !measured.didExceedMaxLines && measured.height <= height + .1;
    measured.dispose();
    return fits;
  }

  Widget _stackBand(
    BuildContext context,
    _Day day,
    DayStackLayout stack,
    double column,
  ) {
    final colors = context.flow;
    final entries = stack.ids.map((id) => day.byId[id]!).toList();
    final top = _axis.y(stack.start);
    final height = _axis.y(stack.end) - top;
    final inset = math.min(1.0, height / 4);
    final contentHeight = height - inset * 2;
    final description = '${entries.length} 项时间冲突';
    final title =
        '$description · ${entries.map((entry) => entry.title).join('、')}';
    final lineStyle = TextStyle(color: colors.ink, fontSize: 9.5, height: 1.12);
    final headingStyle = lineStyle.copyWith(
      color: colors.accent,
      fontWeight: FontWeight.w700,
    );
    final lineHeight = math.max(
      _lineHeight(context, lineStyle),
      _lineHeight(context, headingStyle),
    );
    final heading = '${entries.length}项';
    final showHeading =
        contentHeight >= lineHeight + 3 &&
        _fits(context, heading, headingStyle, column - 6, lineHeight, 1);
    final showGlyph = !showHeading && contentHeight >= lineHeight + 13;
    final headerHeight = showHeading
        ? lineHeight
        : showGlyph
        ? 9.0
        : 0.0;
    final lines = math.max(0, (contentHeight - 3 - headerHeight) ~/ lineHeight);
    final shown = math.min(entries.length, lines);
    return Positioned(
      key: ValueKey('stack-${civilKey(day.date)}-${stack.start}'),
      top: top + inset,
      left: 1,
      width: column - 2,
      height: contentHeight,
      child: Tooltip(
        message: description,
        child: Semantics(
          label: title,
          button: true,
          child: Material(
            color: colors.field,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: _grid(context)),
            ),
            clipBehavior: Clip.hardEdge,
            child: InkWell(
              onTap: () => _showDay(day, conflicts: entries),
              child: ClipRect(
                child: OverflowBox(
                  maxHeight: double.infinity,
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: math.min(3, contentHeight),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final entry in entries)
                              Expanded(
                                child: ColoredBox(
                                  color: widget.tint(context, entry),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (showHeading)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: _blockLine(heading, headingStyle, 1),
                        )
                      else if (showGlyph)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Icon(
                            Icons.layers,
                            size: 9,
                            color: colors.accent,
                          ),
                        ),
                      for (final entry in entries.take(shown))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: _blockLine(
                            entry.title,
                            lineStyle,
                            math.min(3, lines ~/ shown),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showDay(
    _Day day, {
    List<CalendarEntry>? conflicts,
    List<CalendarEntry>? points,
    bool untimedOnly = false,
  }) {
    final entries = [
      ...(conflicts ?? points ?? (untimedOnly ? day.untimed : day.entries)),
    ];
    entries.sort((a, b) {
      final order = (a.calendarTime ?? day.date).compareTo(
        b.calendarTime ?? day.date,
      );
      return order == 0 ? a.key.compareTo(b.key) : order;
    });
    final heading = conflicts != null
        ? '时间冲突'
        : untimedOnly
        ? '全天与未定时'
        : points != null
        ? '同一时刻'
        : '当天事项';
    final title = '${civilKey(day.date)} $heading';
    if (conflicts != null &&
        Theme.of(context).platform == TargetPlatform.windows) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/calendar/conflicts'),
          builder: (panel) => Scaffold(
            appBar: AppBar(title: const Text('冲突事项')),
            body: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 930),
                child: ListView(
                  padding: const EdgeInsets.all(FlowMetrics.inset),
                  children: [
                    SettingsSection(
                      title: '${civilKey(day.date)} · ${entries.length} 项时间重叠',
                      children: [
                        for (final entry in entries)
                          ListTile(
                            leading: Icon(
                              _kindIcon(entry.kind),
                              color: widget.tint(panel, entry),
                            ),
                            title: Text(entry.title),
                            subtitle: Text(
                              [
                                if (entry.start case final start?)
                                  _clock(start.hour * 60 + start.minute),
                                if (entry.end case final end?)
                                  _clock(end.hour * 60 + end.minute),
                                widget.summary(entry),
                              ].where((value) => value.isNotEmpty).join(' · '),
                            ),
                            trailing: TextButton(
                              onPressed: () => widget.open(entry),
                              child: const Text('查看详情'),
                            ),
                            onTap: () => widget.open(entry),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    Widget list(BuildContext panel) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(panel).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(panel),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            primary: false,
            children: [
              if (conflicts != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                  child: Text(
                    '${entries.length} 项时间重叠 · 请选择要查看的事项',
                    style: TextStyle(color: panel.flow.muted),
                  ),
                ),
              if (conflicts == null && points == null && !untimedOnly)
                for (final label in day.labels)
                  ListTile(dense: true, title: Text(label)),
              if (entries.isEmpty && day.labels.isEmpty)
                const ListTile(title: Text('当天暂无事项')),
              for (final entry in entries)
                ListTile(
                  leading: Icon(
                    _kindIcon(entry.kind),
                    size: 10,
                    color: widget.tint(panel, entry),
                  ),
                  title: Text(entry.title),
                  subtitle: Text(widget.summary(entry)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pop(panel);
                    widget.open(entry);
                  },
                ),
            ],
          ),
        ),
      ],
    );
    if (Theme.of(context).platform == TargetPlatform.windows) {
      showDialog<void>(
        context: context,
        builder: (panel) =>
            Dialog(child: SizedBox(width: 420, child: list(panel))),
      );
    } else {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (panel) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(panel).height * .72,
            ),
            child: list(panel),
          ),
        ),
      );
    }
  }
}

String _clock(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

class _Day {
  _Day(WeekDisplayDay display, List<CalendarEntry> source, this.labels)
    : date = display.date,
      entries = source.where(display.contains).toList() {
    for (final (order, entry) in entries.indexed) {
      byId[entry.key] = entry;
      final time = entry.calendarTime;
      final end = entry.end;
      if (time == null) {
        untimed.add(entry);
        continue;
      }
      final lo = time.isBefore(display.from)
          ? WeekDisplayDay.firstMinute
          : display.minute(time);
      if (entry.kind == CalendarBusinessKind.todo) {
        deadlines.add(DeadlineMark(id: entry.key, minute: lo));
      } else if (entry.start == null || end == null || !end.isAfter(time)) {
        (points[lo] ??= []).add(entry);
      } else {
        final hi = !end.isBefore(display.until)
            ? WeekDisplayDay.lastMinute
            : display.minute(end) +
                  (end.second != 0 || end.millisecond != 0 ? 1 : 0);
        spans.add(
          CalendarSpan(
            id: entry.key,
            start: lo,
            end: math.min(WeekDisplayDay.lastMinute, math.max(lo + 1, hi)),
            order: order,
          ),
        );
      }
    }
  }

  final DateTime date;
  final List<CalendarEntry> entries;
  final List<String> labels;
  final byId = <String, CalendarEntry>{};
  final spans = <CalendarSpan>[];
  final deadlines = <DeadlineMark>[];
  final points = <int, List<CalendarEntry>>{};
  final untimed = <CalendarEntry>[];

  Iterable<int> get timedPositions sync* {
    yield* spans.map((span) => span.start);
    yield* deadlines.map((mark) => mark.minute);
    yield* points.keys;
  }

  List<CalendarEntry> conflictsOf(String id) {
    final active = spans.firstWhere((span) => span.id == id);
    return [
      for (final span in spans)
        if (span.start < active.end && active.start < span.end) byId[span.id]!,
    ];
  }
}
