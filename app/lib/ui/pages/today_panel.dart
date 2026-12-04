import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../design/components.dart';
import '../design/theme.dart';

typedef TodayRow = ({String id, Widget Function(bool leaving) build});

class TodayPanel extends StatefulWidget {
  const TodayPanel({
    super.key,
    required this.id,
    required this.title,
    required this.icon,
    required this.glass,
    required this.rows,
    required this.history,
    required this.open,
    required this.empty,
    required this.maxHeight,
    this.emptyQuote,
    this.controller,
    this.notice,
  });

  final String id;
  final String title;
  final IconData icon;
  final bool glass;
  final List<TodayRow> rows;
  final List<TodayRow> history;
  final VoidCallback open;
  final String empty;
  final double maxHeight;
  final TodayQuote? emptyQuote;
  final ScrollController? controller;
  final Widget? notice;

  @override
  State<TodayPanel> createState() => _TodayPanelState();
}

class _TodayPanelState extends State<TodayPanel> {
  final _leaving = <String, ({TodayRow row, int index})>{};
  bool _expanded = false;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _motion = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (!_motion) _leaving.clear();
  }

  @override
  void didUpdateWidget(covariant TodayPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final history = widget.history.map((row) => row.id).toSet();
    _leaving.removeWhere((id, _) => !history.contains(id));
    if (!_motion) return;
    final current = widget.rows.map((row) => row.id).toSet();
    for (final (index, row) in oldWidget.rows.indexed) {
      if (history.contains(row.id) && !current.contains(row.id)) {
        _leaving[row.id] = (row: row, index: index);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller ?? _scroll;
    final active = [...widget.rows];
    for (final (:row, :index) in _leaving.values) {
      active.insert(index.clamp(0, active.length), row);
    }
    final history = widget.history.where(
      (row) => !_leaving.containsKey(row.id),
    );
    return GlassSurface(
      glass: false,
      background: widget.id == 'exam'
          ? Color.alphaBlend(
              context.flow.urgent.withValues(alpha: .08),
              context.flow.panel,
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            key: ValueKey('today-${widget.id}-header'),
            title: widget.title,
            icon: widget.icon,
            tint: widget.id == 'exam'
                ? context.flow.urgent
                : context.flow.positive,
            onOpen: widget.open,
          ),
          widget.notice ?? const SizedBox.shrink(),
          const Divider(height: 1),
          if (widget.history.isNotEmpty || _expanded)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('today-${widget.id}-history'),
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded ? Icons.expand_less : Icons.history,
                  size: 18,
                ),
                label: Text(
                  _expanded ? '收起今日历史' : '今日历史 · ${widget.history.length}',
                ),
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxHeight),
            child: Scrollbar(
              controller: controller,
              child: SingleChildScrollView(
                key: ValueKey('today-${widget.id}-scroll'),
                controller: controller,
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_expanded)
                      for (final row in history)
                        KeyedSubtree(
                          key: ValueKey('history-${row.id}'),
                          child: row.build(false),
                        ),
                    if (_expanded && widget.history.isEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Text('今天暂无历史'),
                      ),
                    for (final row in active)
                      if (_leaving.containsKey(row.id))
                        TweenAnimationBuilder<double>(
                          key: ValueKey('today-${widget.id}-leaving-${row.id}'),
                          tween: Tween(begin: 1, end: 0),
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeInOut,
                          onEnd: () => setState(() => _leaving.remove(row.id)),
                          child: IgnorePointer(child: row.build(true)),
                          builder: (context, value, child) => ClipRect(
                            child: Align(
                              alignment: Alignment.topCenter,
                              heightFactor: value,
                              child: Opacity(opacity: value, child: child),
                            ),
                          ),
                        )
                      else
                        KeyedSubtree(
                          key: ValueKey(row.id),
                          child: row.build(false),
                        ),
                    if (active.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 17,
                        ),
                        child: Column(
                          children: [
                            Text(
                              widget.empty,
                              key: ValueKey('today-${widget.id}-empty'),
                            ),
                            widget.emptyQuote ?? const SizedBox.shrink(),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TodayAgenda extends StatefulWidget {
  const TodayAgenda({
    super.key,
    required this.glass,
    required this.rows,
    required this.current,
    required this.day,
    required this.hasPendingTasks,
    required this.allFinished,
    required this.maxHeight,
    required this.open,
    this.notice,
  });

  final bool glass;
  final List<TodayRow> rows;
  final String? current;
  final DateTime day;
  final bool hasPendingTasks;
  final bool allFinished;
  final double maxHeight;
  final VoidCallback open;
  final Widget? notice;

  @override
  State<TodayAgenda> createState() => _TodayAgendaState();
}

class _TodayAgendaState extends State<TodayAgenda> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _anchor = GlobalKey();
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(covariant TodayAgenda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_paused) _follow();
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _paused || !_scroll.hasClients) return;
      final row = _anchor.currentContext?.findRenderObject();
      final viewport = row == null ? null : RenderAbstractViewport.maybeOf(row);
      if (row == null || viewport == null) return;
      final top = viewport.getOffsetToReveal(row, 0).offset;
      final offset = top.clamp(0.0, _scroll.position.maxScrollExtent);
      if ((_scroll.position.pixels - offset).abs() > .25) {
        _scroll.jumpTo(offset);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassSurface(
    glass: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          key: const ValueKey('today-agenda-header'),
          title: '当日时间轴',
          icon: Icons.calendar_today_outlined,
          tint: context.flow.info,
          onOpen: widget.open,
        ),
        widget.notice ?? const SizedBox.shrink(),
        if (widget.rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(FlowMetrics.inset),
            child: Column(
              children: [
                const Text('今日暂无日程'),
                TodayQuote.forDay(
                  widget.day,
                  widget.hasPendingTasks
                      ? TodayQuoteKind.agendaWithTasks
                      : TodayQuoteKind.agenda,
                ),
              ],
            ),
          )
        else ...[
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxHeight),
            child: NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (!_paused &&
                    notification.direction != ScrollDirection.idle) {
                  setState(() => _paused = true);
                }
                return false;
              },
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  key: const ValueKey('today-agenda-scroll'),
                  controller: _scroll,
                  primary: false,
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    children: [
                      for (final row in widget.rows)
                        KeyedSubtree(
                          key: row.id == widget.current
                              ? _anchor
                              : ValueKey(row.id),
                          child: row.build(false),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_paused)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  setState(() => _paused = false);
                  _follow();
                },
                icon: const Icon(Icons.my_location_outlined, size: 16),
                label: const Text('回到当前'),
              ),
            ),
          if (widget.allFinished)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 5),
              child: Column(
                children: [
                  const Text('今日安排已结束'),
                  TodayQuote.forDay(widget.day, TodayQuoteKind.finished),
                ],
              ),
            ),
        ],
      ],
    ),
  );
}

enum TodayQuoteKind { agenda, agendaWithTasks, finished, todo }

class TodayQuote extends StatelessWidget {
  const TodayQuote._(this.text, this.translation);

  factory TodayQuote.forDay(DateTime day, TodayQuoteKind kind) {
    final options = switch (kind) {
      TodayQuoteKind.agenda => const [
        ('此间无事，光阴由己。', 'The rest of the day is yours.'),
        ('日程留白，且听窗外。', 'An open calendar, a moment by the window.'),
        ('今天的日历，空着一页。', 'There is a blank page in today’s calendar.'),
      ],
      TodayQuoteKind.agendaWithTasks => const [
        ('今天的日历，空着一页。', 'There is a blank page in today’s calendar.'),
        ('日程暂空，清单还在。', 'The calendar is clear. The list is still here.'),
        ('今日没有约定的时间。', 'There are no appointments today.'),
      ],
      TodayQuoteKind.finished => const [
        ('日程告一段落，歇一刻也好。', 'The schedule is done. Take a moment.'),
        ('末项日程已过，且慢些走。', 'The last appointment has passed. No need to rush.'),
        (
          '日程已收尾，天色还早。',
          'The calendar is closed for today. There is still time.',
        ),
      ],
      TodayQuoteKind.todo => const [
        ('清单已合，笔可暂搁。', 'The list is done. Put down the pen for a while.'),
        ('今日待办，到此为止。', 'That is all for today’s list.'),
        ('清单里的事，已逐一做完。', 'Everything on this list has been checked off.'),
      ],
    };
    final index =
        DateTime.utc(
          day.year,
          day.month,
          day.day,
        ).difference(DateTime.utc(2020)).inDays %
        options.length;
    final (text, translation) = options[index];
    return TodayQuote._(text, translation);
  }

  final String text;
  final String translation;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Column(
      children: [
        Text(text, textAlign: TextAlign.center),
        Text(
          translation,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.flow.muted),
        ),
      ],
    ),
  );
}
