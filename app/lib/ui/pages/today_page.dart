import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/item_colors.dart';
import '../../domain/item_timing.dart';
import '../../domain/local_item.dart';
import '../../domain/today_projection.dart';
import '../design/components.dart';
import '../design/theme.dart';
import '../navigation/destinations.dart';
import 'item_editor.dart';
import 'local_items_page.dart';
import 'today_panel.dart';

const _digits = [FontFeature.tabularFigures()];

class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({
    super.key,
    required this.glass,
    required this.onOpen,
    required this.today,
    required this.items,
    required this.clock,
    this.onOpenNotices,
    this.onAiImport,
    this.addItemMenu,
  });

  final bool glass;
  final ValueChanged<Destination> onOpen;
  final DateTime today;
  final List<LocalItem> items;
  final DateTime Function() clock;
  final VoidCallback? onOpenNotices, onAiImport;
  final Widget? addItemMenu;

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _todoScroll = ScrollController();
  final _historyKeys = <String, GlobalKey>{};
  ({String restored, List<({GlobalKey key, double y})> anchors})? _restore;

  static String _taskId(ItemOccurrence entry) =>
      '${entry.item.id}/${entry.completionKey ?? ''}';

  double? _top(GlobalKey key) {
    final render = key.currentContext?.findRenderObject();
    return render is RenderBox && render.attached
        ? render.localToGlobal(Offset.zero).dy
        : null;
  }

  void _keepHistoryPosition(String restored, GlobalKey heading) {
    final origin = _historyKeys[restored];
    final top = origin == null ? null : _top(origin);
    if (top == null) return;
    final anchors =
        [
          for (final entry in _historyKeys.entries)
            if (entry.key != restored)
              if (_top(entry.value) case final y?) (key: entry.value, y: y),
        ]..sort((a, b) {
          final side = (a.y < top ? 1 : 0).compareTo(b.y < top ? 1 : 0);
          return side == 0
              ? (a.y - top).abs().compareTo((b.y - top).abs())
              : side;
        });
    if (_top(heading) case final y?) anchors.add((key: heading, y: y));
    _restore = (restored: restored, anchors: anchors);
  }

  final _todoPanel = GlobalKey();

  void _restorePosition(Set<String> history) {
    final saved = _restore;
    if (saved == null || history.contains(saved.restored)) return;
    _restore = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _scroll.position.isScrollingNotifier.value ||
          (_todoScroll.hasClients &&
              _todoScroll.position.isScrollingNotifier.value)) {
        return;
      }
      for (final anchor in saved.anchors) {
        final next = _top(anchor.key);
        if (next == null) continue;
        var delta = next - anchor.y;
        for (final controller in [_todoScroll, _scroll]) {
          if (!controller.hasClients) continue;
          final position = controller.position;
          final old = position.pixels;
          final offset = (old + delta).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          );
          if ((offset - old).abs() > .25) position.jumpTo(offset);
          delta -= offset - old;
        }
        break;
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _todoScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final academic = ref.watch(academicSnapshotProvider);
    final snapshot = academic.valueOrNull;
    final now = widget.today;
    final day = civilDay(now);

    final projection = TodayProjection(
      items: widget.items,
      now: now,
      academic: snapshot,
    );
    final historyIds = projection.todoHistory.map(_taskId).toSet();
    _restorePosition(historyIds);
    _historyKeys.removeWhere((id, _) => !historyIds.contains(id));
    final agenda = [...projection.agenda, ...projection.agendaHistory]
      ..sort(_compareTimelineEvents);
    final upcoming = agenda
        .where((event) => event.status == TodayEventStatus.upcoming)
        .firstOrNull;
    final current =
        agenda.where((row) => _isStarted(row, now)).firstOrNull ??
        upcoming ??
        agenda.where((row) => !row.ended).firstOrNull ??
        agenda.lastOrNull;

    void openCalendar() => widget.onOpen(Destination.calendar);

    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760;
        List<TodayRow> events(List<TodayEvent> items, {bool exam = false}) => [
          for (final (index, event) in items.indexed)
            (
              id: event.entry.key,
              build: (leaving) => Padding(
                padding: EdgeInsets.only(
                  top: exam ? 0 : _timelineGap(items, index, wide: wide),
                ),
                child: _EventRow(
                  event: event,
                  now: now,
                  countdown: exam,
                  leaving: leaving,
                  conflict: projection.conflicts.contains(event.entry.key),
                  next:
                      !exam &&
                      identical(event, upcoming) &&
                      event.status == TodayEventStatus.upcoming,
                  connectAbove:
                      index > 0 && items[index - 1].entry.calendarTime != null,
                  connectBelow:
                      index + 1 < items.length &&
                      items[index + 1].entry.calendarTime != null,
                  separateUntimed:
                      index > 0 &&
                      event.entry.calendarTime == null &&
                      items[index - 1].entry.calendarTime != null,
                  openCalendar: openCalendar,
                  snapshot: snapshot,
                  timelineWidth: wide && !exam
                      ? bounds.maxWidth * .60
                      : bounds.maxWidth,
                ),
              ),
            ),
        ];

        List<TodayRow> tasks(
          List<ItemOccurrence> items, {
          bool historical = false,
        }) => [
          for (final (index, entry) in items.indexed)
            (
              id: _taskId(entry),
              build: (leaving) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!historical &&
                      (index == 0 ||
                          dueGroup(items[index - 1], now) !=
                              dueGroup(entry, now)))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 3),
                      child: Text(
                        dueGroup(entry, now).label,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 3),
                    child: GlassSurface(
                      glass: false,
                      radius: FlowMetrics.fieldRadius,
                      child: LocalItemTile(
                        key: historical
                            ? _historyKeys.putIfAbsent(
                                _taskId(entry),
                                GlobalKey.new,
                              )
                            : null,
                        entry: entry,
                        clock: widget.clock,
                        finishing: leaving,
                        showActions: bounds.maxWidth >= 985,
                        onRestore: historical
                            ? () => _keepHistoryPosition(
                                _taskId(entry),
                                _todoPanel,
                              )
                            : null,
                        description: todoDescription(
                          entry,
                          overdue:
                              !historical &&
                              dueGroup(entry, now) == DueGroup.overdue,
                        ),
                        urgent:
                            entry.completedAt == null &&
                            !historical &&
                            dueGroup(entry, now) == DueGroup.overdue,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ];

        final examPanel = TodayPanel(
          key: ValueKey('exam/$day'),
          id: 'exam',
          glass: widget.glass,
          title: '考试倒计时',
          icon: Icons.school_outlined,
          rows: events(projection.exams, exam: true),
          history: events(projection.examHistory, exam: true),
          empty: '暂无待考',
          maxHeight: math.max(140, bounds.maxHeight * .27),
          open: openCalendar,
        );
        final agendaPanel = TodayAgenda(
          key: ValueKey('agenda/$day'),
          glass: widget.glass,
          rows: events(agenda),
          current: current?.entry.key,
          day: day,
          hasPendingTasks: projection.todos.isNotEmpty,
          allFinished:
              agenda.isNotEmpty && agenda.every((event) => event.ended),
          maxHeight: math.max(120, bounds.maxHeight * (wide ? .70 : .38)),
          open: openCalendar,
          notice: academic.hasError
              ? TextButton(
                  onPressed: () => ref.invalidate(academicSnapshotProvider),
                  child: const Text('课程读取失败 · 重试'),
                )
              : null,
        );
        final todoPanel = KeyedSubtree(
          key: _todoPanel,
          child: TodayPanel(
            key: ValueKey('todo/$day'),
            id: 'todo',
            controller: _todoScroll,
            glass: widget.glass,
            title: '待办事项',
            icon: Icons.check_box_outlined,
            rows: tasks(projection.todos),
            history: tasks(projection.todoHistory, historical: true),
            empty: projection.todoHistory.isEmpty ? '暂无待办' : '今日待办已全部完成',
            emptyQuote: projection.todoHistory.isEmpty
                ? null
                : TodayQuote.forDay(day, TodayQuoteKind.todo),
            maxHeight: math.max(140, bounds.maxHeight * .43),
            open: () => widget.onOpen(Destination.todo),
          ),
        );
        return Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            key: const ValueKey('today-page-scroll'),
            controller: _scroll,
            primary: false,
            padding: const EdgeInsets.only(bottom: FlowMetrics.gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: agendaPanel),
                      const SizedBox(width: FlowMetrics.field),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            examPanel,
                            const SizedBox(height: FlowMetrics.field),
                            todoPanel,
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  examPanel,
                  const SizedBox(height: FlowMetrics.field),
                  agendaPanel,
                  const SizedBox(height: FlowMetrics.field),
                  todoPanel,
                ],
                if (wide &&
                    widget.onOpenNotices != null &&
                    widget.onAiImport != null &&
                    widget.addItemMenu != null) ...[
                  const SizedBox(height: FlowMetrics.field),
                  GlassSurface(
                    glass: false,
                    child: Column(
                      children: [
                        ListTile(
                          title: const Text('通知中心'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: widget.onOpenNotices,
                        ),
                        const Divider(height: 1),
                        ListTile(
                          title: const Text('AI录入'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: widget.onAiImport,
                        ),
                        const Divider(height: 1),
                        widget.addItemMenu!,
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

double _timelineGap(List<TodayEvent> events, int index, {required bool wide}) {
  if (index == 0) return 0;
  final before = events[index - 1].entry.end;
  final after = events[index].entry.start;
  if (before == null || after == null) return 0;
  return (after.difference(before).inMinutes * (wide ? .20 : .12))
      .clamp(0.0, wide ? 16.0 : 10.0)
      .toDouble();
}

bool _isStarted(TodayEvent event, DateTime now) =>
    !event.ended && event.entry.start?.isAfter(now) == false;

int _compareTimelineEvents(TodayEvent a, TodayEvent b) {
  final first = a.entry.calendarTime;
  final second = b.entry.calendarTime;
  if (first != null && second != null) {
    final time = first.compareTo(second);
    if (time != 0) return time;
  } else if (first != null || second != null) {
    return first == null ? 1 : -1;
  }
  final date = a.entry.days!.first.compareTo(b.entry.days!.first);
  return date == 0 ? a.entry.key.compareTo(b.entry.key) : date;
}

class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.event,
    required this.now,
    this.countdown = false,
    this.leaving = false,
    this.conflict = false,
    this.next = false,
    this.connectAbove = false,
    this.connectBelow = false,
    this.separateUntimed = false,
    this.timelineWidth = double.infinity,
    required this.openCalendar,
    required this.snapshot,
  });

  final TodayEvent event;
  final DateTime now;
  final bool countdown;
  final bool leaving;
  final bool conflict;
  final bool next;
  final bool connectAbove;
  final bool connectBelow;
  final bool separateUntimed;
  final double timelineWidth;
  final VoidCallback openCalendar;
  final AcademicSnapshot? snapshot;

  String? get _location {
    final value =
        event.entry.lesson?.displayLocation ??
        event.entry.local?.item.displayLocation;
    return value == null || value.trim().isEmpty ? null : value;
  }

  String _time(DateTime value, {bool hideDate = false}) {
    final hours = value.hour.toString().padLeft(2, '0');
    final minutes = value.minute.toString().padLeft(2, '0');
    final prefix = hideDate || civilDay(value) == civilDay(now)
        ? ''
        : '${value.month}/${value.day} ';
    return '$prefix$hours:$minutes';
  }

  String get _description {
    final entry = event.entry;
    final start = entry.start;
    final end = entry.end;
    final date = entry.days!.first;
    final clock = switch ((start, end)) {
      (final start?, final end?) =>
        '${_time(start)}–${_time(end, hideDate: civilDay(start) == civilDay(end))}',
      (final start?, null) => '${_time(start)} 开始',
      (null, final end?) => '${_time(end)} 结束',
      _ => countdown ? civilKey(date) : '',
    };
    return [
      if (!countdown)
        switch (entry.kind) {
          CalendarBusinessKind.course => '课程',
          CalendarBusinessKind.schedule => '日程',
          CalendarBusinessKind.exam => '考试',
          CalendarBusinessKind.todo => '待办',
        },
      if (clock.isNotEmpty) clock,
      ?_location,
      if (conflict && !leaving) '时间重叠',
    ].join(' · ');
  }

  Future<void> _open(BuildContext context) async {
    final entry = event.entry;
    if (entry.local?.item case final item?) {
      await openItemEditor(context, item.kind, item: item);
      return;
    }
    final lesson = entry.lesson!;
    final goToCalendar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        content: Text(
          [
            _description,
            ?lesson.teacher,
            if (lesson.campus case final campus?)
              snapshot?.campusLabel(campus) ?? campus,
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('查看日历'),
          ),
        ],
      ),
    );
    if (goToCalendar == true && context.mounted) openCalendar();
  }

  @override
  Widget build(BuildContext context) {
    final entry = event.entry;
    final colors = context.flow;
    final progress = leaving ? null : event.progressAt(now);
    final item = entry.local?.item;
    final customColor = item == null
        ? entry.lesson?.color
        : localItemColor(item, snapshot);
    final marker = customColor != null
        ? colors.eventMarker(Color(customColor))
        : entry.kind == CalendarBusinessKind.exam
        ? colors.urgent
        : colors.positive;
    if (!countdown) {
      return _timeline(context, marker: marker, progress: progress);
    }
    final label = leaving ? '已结束' : event.label(now, countdown: true);
    return ListTile(
      dense: true,
      minTileHeight: 50,
      minVerticalPadding: 5,
      titleTextStyle: Theme.of(context).textTheme.titleSmall,
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _description.replaceAll(
              RegExp(r'(?<=[A-Za-z0-9])-(?=[A-Za-z0-9])'),
              '\u2011',
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: LinearProgressIndicator(
                value: progress,
                color: marker,
                minHeight: 2,
                semanticsLabel: '事项进行进度',
              ),
            ),
        ],
      ),
      onTap: () => _open(context),
      trailing: label == null
          ? null
          : Text(
              label,
              style: TextStyle(color: marker, fontWeight: FontWeight.w700),
            ),
    );
  }

  static const _timelineInset = 9.0;
  static const _railWidth = 18.0;
  static const _iconSize = 18.0;
  static const _iconGap = 8.0;
  static const _cardVertical = 7.0;
  static const _rowVertical = 3.0;

  bool get _timed => event.entry.calendarTime != null;
  bool get _started => !leaving && _isStarted(event, now);
  bool get _archived => event.ended || leaving;
  double _clockWidth(BuildContext context) => math.min(
    MediaQuery.textScalerOf(context).scale(12).clamp(12.0, 20.0) * 3.9,
    timelineWidth * .27,
  );

  TextStyle _titleStyle(BuildContext context) => TextStyle(
    color: _archived ? context.flow.muted : context.flow.ink,
    fontSize: 16,
    height: 1.15,
    fontWeight: _started ? FontWeight.w700 : FontWeight.w500,
  );

  TextStyle _detailsStyle(BuildContext context) =>
      TextStyle(color: context.flow.muted, fontSize: 12, height: 1.2);

  String get _timelineDetails => [
    if (_archived)
      '已结束'
    else if (_started && event.status == TodayEventStatus.finishUnknown)
      '进行中 · 结束时间未定'
    else if (next)
      '下一项'
    else if (_timed)
      ?event.label(now),
    ?_location,
    if (conflict) '时间重叠',
  ].join(' · ');

  Widget _timeline(
    BuildContext context, {
    required Color marker,
    required double? progress,
  }) {
    final entry = event.entry;
    final colors = context.flow;
    final details = _timelineDetails;
    final tint = _archived ? colors.muted.withValues(alpha: .55) : marker;
    final (icon, kind) = switch (entry.kind) {
      CalendarBusinessKind.course => (Icons.menu_book_outlined, '课程'),
      CalendarBusinessKind.exam => (Icons.school_outlined, '考试'),
      CalendarBusinessKind.schedule => (Icons.event_outlined, '日程'),
      CalendarBusinessKind.todo => (Icons.check_box_outlined, '待办'),
    };
    final clockStyle = _detailsStyle(context).copyWith(fontFeatures: _digits);
    final railColor = colors.muted.withValues(alpha: .42);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: separateUntimed
            ? Border(top: BorderSide(color: railColor.withValues(alpha: .24)))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _timelineInset),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _clockWidth(context),
                child: _timed
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (entry.start case final start?)
                            _TimelineClock(
                              time: _time(start),
                              label: '开始',
                              style: clockStyle,
                            ),
                          if (entry.end case final end?)
                            _TimelineClock(
                              time: _time(end),
                              label: '结束',
                              style: clockStyle,
                            ),
                        ],
                      )
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          entry.allDay ? '全天' : '时间未定',
                          textAlign: TextAlign.start,
                          style: clockStyle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
              if (_timed)
                SizedBox(
                  key: ValueKey('timeline-node-${entry.key}'),
                  width: _railWidth,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (connectAbove || connectBelow)
                        Align(
                          alignment: connectAbove
                              ? Alignment.topCenter
                              : Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: connectAbove && connectBelow ? 1 : .5,
                            child: SizedBox(
                              width: 2,
                              child: ColoredBox(color: railColor),
                            ),
                          ),
                        ),
                      Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: tint,
                          ),
                          child: SizedBox.square(dimension: _started ? 11 : 8),
                        ),
                      ),
                    ],
                  ),
                )
              else
                const SizedBox(width: _railWidth),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: _rowVertical),
                  child: Material(
                    key: ValueKey('today-agenda-card-${entry.key}'),
                    color: _started
                        ? colors.selected
                        : colors.field.withValues(alpha: _archived ? .22 : .44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                      side: BorderSide(
                        color: _started
                            ? marker.withValues(alpha: .45)
                            : colors.muted.withValues(alpha: .12),
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _open(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: _timelineInset,
                          vertical: _cardVertical,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              icon,
                              size: _iconSize,
                              color: tint,
                              semanticLabel: kind,
                            ),
                            const SizedBox(width: _iconGap),
                            Expanded(
                              child: Tooltip(
                                message: [
                                  entry.title,
                                  if (details.isNotEmpty) details,
                                ].join('\n'),
                                excludeFromSemantics: true,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title,
                                      style: _titleStyle(context),
                                    ),
                                    if (details.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        details,
                                        style: _detailsStyle(context),
                                      ),
                                    ],
                                    if (progress != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: LinearProgressIndicator(
                                          value: progress,
                                          color: marker,
                                          minHeight: 2,
                                          semanticsLabel: '事项进行进度',
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelineClock extends StatelessWidget {
  const _TimelineClock({
    required this.time,
    required this.label,
    required this.style,
  });

  final String time;
  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(time, semanticsLabel: '$label $time', style: style),
  );
}
