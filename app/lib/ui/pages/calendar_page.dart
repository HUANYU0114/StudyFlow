import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/calendar_layout.dart';
import '../../domain/demo_identity.dart';
import '../../domain/festivals.dart';
import '../../domain/item_timing.dart';
import '../../domain/item_colors.dart';
import '../../domain/local_item.dart';
import '../../domain/timetable_display.dart';
import '../calendar/week_timetable.dart';
import '../calendar/timetable_appearance.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'academic_editors.dart';
import 'academic_page.dart';
import 'calendar_preferences.dart';
import 'item_editor.dart';

enum CalendarView { week, month }

DateTime _monday(DateTime day) => shiftDay(day, 1 - day.weekday);
DateTime _localDay(DateTime day, [int offset = 0]) =>
    DateTime(day.year, day.month, day.day + offset);
const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

class UnifiedCalendarPage extends ConsumerStatefulWidget {
  const UnifiedCalendarPage({
    super.key,
    required this.now,
    this.initial,
    this.session,
    this.desktopAdd,
  });
  final DateTime now;
  final DateTime? initial;
  final CalendarBrowseSession? session;
  final Widget? desktopAdd;

  @override
  ConsumerState<UnifiedCalendarPage> createState() =>
      UnifiedCalendarPageState();
}

class CalendarBrowseSession {
  DateTime? _date;
  String? _termId;
  String? _observedPreference;
  double? topMinute;
}

class UnifiedCalendarPageState extends ConsumerState<UnifiedCalendarPage> {
  static const _centerPage = 10000;
  final _pages = PageController(initialPage: _centerPage, keepPage: false);
  late final _session = widget.session ?? CalendarBrowseSession();
  DateTime get date =>
      _session._date ??= civilDay(widget.initial ?? widget.now);
  set date(DateTime value) => _session._date = value;
  String? get termId => _session._termId;
  int _timelineReset = 0;
  DateTime? _dateRequest;
  CalendarView? _temporaryView;
  CalendarView? _pageView;
  late DateTime _anchor = date;
  int _page = _centerPage;
  int _pagerRevision = 0;
  int? _requestedPage;
  double _reducedDrag = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  int _period(DateTime day, CalendarView view) => switch (view) {
    CalendarView.week =>
      _monday(day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay,
    CalendarView.month => day.year * 12 + day.month,
  };

  void _select(DateTime day) => setState(() {
    final view = _pageView;
    if (view != null && _period(date, view) != _period(day, view)) {
      date = day;
      _resetPager();
    } else {
      date = day;
      if (view == CalendarView.week) {
        _anchor = shiftDay(day, (_centerPage - _page) * 7);
      }
    }
  });

  void _resetPager() {
    _anchor = date;
    _page = _centerPage;
    _requestedPage = null;
    _pagerRevision++;
  }

  DateTime _dayForPage(CalendarView view, int page) {
    final offset = page - _centerPage;
    return switch (view) {
      CalendarView.week => shiftDay(_anchor, offset * 7),
      CalendarView.month => DateTime.utc(_anchor.year, _anchor.month + offset),
    };
  }

  void _step(int direction) {
    if (!_pages.hasClients) return;
    final next = ((_requestedPage ?? _page) + direction).clamp(
      0,
      2 * _centerPage,
    );
    _requestedPage = next;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(next);
      _requestedPage = null;
      return;
    }
    _pages
        .animateToPage(
          next,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        )
        .then((_) {
          if (_requestedPage == next) _requestedPage = null;
        });
  }

  Future<void> _save({CalendarView? view, Set<String>? filters}) async {
    // The persisted snapshot also drives settings when opened as a route.
    try {
      await ref
          .read(academicRepositoryProvider)
          .saveCalendarDisplay(view: view?.name, filters: filters?.toList());
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('保存显示设置失败。')));
    }
  }

  Future<void> _showFilters(BuildContext context, Set<String> current) async {
    final saved = await pickCalendarFilters(context, current);
    if (saved != null && mounted) await _save(filters: saved);
  }

  void _applyBrowsing(AcademicRecord<AcademicTerm>? term, {DateTime? target}) {
    final nextDate =
        target ??
        (term == null ? date : browsingDateFor(term.data, date, widget.now));
    if (term?.id == termId && nextDate == date) return;
    _session._termId = term?.id;
    date = nextDate;
    _resetPager();
    _session.topMinute = null;
    _timelineReset++;
  }

  void _syncBrowsing(AcademicSnapshot snapshot) {
    final term = snapshot.read<AcademicTerm>(
      snapshot.preferences.browsingTermId,
    );
    final requested = term == null ? _dateRequest : null;
    if (requested != null) _dateRequest = null;
    if (term?.id == _session._observedPreference && requested == null) return;
    final resetDemoDate =
        term == null && isDemoRecord(_session._observedPreference);
    _session._observedPreference = term?.id;
    _applyBrowsing(
      term,
      target: requested ?? (resetDemoDate ? civilDay(widget.now) : null),
    );
  }

  Future<void> _browseDate(DateTime day) async {
    _dateRequest = day;
    try {
      await ref.read(academicRepositoryProvider).setBrowsing(null);
      // A no-op preference write does not emit a new snapshot.
      if (mounted && _dateRequest != null) setState(() {});
    } catch (_) {
      _dateRequest = null;
      if (mounted) _browseError();
    }
  }

  void _browseError() => ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('切换浏览学期失败，请重试。')));

  Future<void> _jump(AcademicSnapshot snapshot, String action) async {
    if (action == 'date') {
      final picked = await pickAcademicDate(context, date, label: '跳转日期');
      if (mounted && picked != null) _select(picked);
      return;
    }
    final term = await pickBrowsingTerm(context, snapshot, termId);
    if (!mounted || term == null) return;
    try {
      await ref
          .read(academicRepositoryProvider)
          .setBrowsing(term.id, today: widget.now);
    } catch (_) {
      if (mounted) _browseError();
    }
  }

  @override
  Widget build(BuildContext context) => ref
      .watch(academicSnapshotProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => StatePanel(
          kind: StateKind.error,
          title: '读取课表失败',
          action: TextButton(
            onPressed: () => ref.invalidate(academicSnapshotProvider),
            child: const Text('重试'),
          ),
        ),
        data: (snapshot) => ref
            .watch(localItemsProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => StatePanel(
                kind: StateKind.error,
                title: '读取日历失败',
                action: TextButton(
                  onPressed: () => ref.invalidate(localItemsProvider),
                  child: const Text('重试'),
                ),
              ),
              data: (items) {
                final saved = snapshot.preferences;
                final display =
                    ref.watch(timetableDisplayProvider).valueOrNull ??
                    const TimetableDisplay();
                final viewName = display.rememberView
                    ? saved.calendarView ?? display.defaultView
                    : display.defaultView;
                final view =
                    (display.rememberView ? null : _temporaryView) ??
                    CalendarView.values
                        .where((v) => v.name == viewName)
                        .firstOrNull ??
                    CalendarView.week;
                final filters = calendarFilters(saved);
                _syncBrowsing(snapshot);
                if (_pageView != view) {
                  _pageView = view;
                  _resetPager();
                }
                final actual = AcademicContext(snapshot, widget.now);
                final monthFirst = DateTime.utc(date.year, date.month);
                final start = switch (view) {
                  CalendarView.week => _monday(date),
                  CalendarView.month => _monday(monthFirst),
                };
                final range = DayRange(
                  start,
                  shiftDay(start, view == CalendarView.month ? 41 : 6),
                );
                final actualTerm = actual.active;
                final term = snapshot.read<AcademicTerm>(termId) ?? actualTerm;
                final inDemo = isDemoRecord(term?.id);
                final todayDay = civilDay(widget.now);
                final preview = inDemo
                    ? '示例学期'
                    : term == null || term.data.dates.contains(todayDay)
                    ? null
                    : term.data.dates.last.isBefore(todayDay)
                    ? '历史预览'
                    : '未来预览';
                final desktop =
                    Theme.of(context).platform == TargetPlatform.windows;
                final query = CalendarQuery(snapshot, [
                  for (final item in items)
                    if (isDemoRecord(item.id) == inDemo) item,
                ]);
                final markRecords = snapshot
                    .of<CalendarMark>()
                    .where(
                      (mark) => mark.termId == term?.id || mark.termId == null,
                    )
                    .where(
                      (mark) =>
                          mark.termId == null ||
                          isDemoRecord(mark.id) == inDemo,
                    )
                    .toList();
                final unplaced = query.unplaced
                    .where((entry) => filters.contains(entry.kind.name))
                    .toList();
                final weekLabel = term?.data.weekOf(date);
                final description = term == null
                    ? actual.breakMark?.name ?? '非教学期／待确认'
                    : '${snapshot.termLabel(term)}${weekLabel == null ? ' · 非教学周' : ' · 第 $weekLabel 周'}';
                final termDescription =
                    term == null || actualTerm?.id != term.id
                    ? '$description\n生效课表：${actualTerm == null ? '非教学期／待确认' : snapshot.termLabel(actualTerm)}'
                    : description;
                void today() => _browseDate(civilDay(widget.now));
                final controls = _CalendarToolbar(
                  current: view,
                  rangeText: view == CalendarView.month
                      ? '${date.year}年${date.month}月'
                      : '${range.first.month}/${range.first.day} – ${range.last.month}/${range.last.day}',
                  termText:
                      preview ??
                      (term == null ? description : snapshot.termLabel(term)),
                  shortTermText:
                      preview ??
                      (term == null || inDemo
                          ? (term == null ? description : '示例学期')
                          : '${switch (term.data.season) {
                              TermSeason.autumn => '秋季',
                              TermSeason.spring => '春季',
                              TermSeason.summer => '夏季',
                            }}学期'),
                  weekText: term == null
                      ? null
                      : weekLabel == null
                      ? '非教学周'
                      : '第 $weekLabel 周',
                  termDescription: termDescription,
                  showDemo: inDemo,
                  hasUnplaced: unplaced.isNotEmpty,
                  onToday: date != todayDay || preview != null ? today : null,
                  onView: (option) {
                    if (display.rememberView) {
                      _temporaryView = null;
                      _save(view: option);
                    } else {
                      setState(() => _temporaryView = option);
                    }
                  },
                  onJumpTerm: () => _jump(snapshot, 'term'),
                  onMenu: (value) => switch (value) {
                    'filter' => _showFilters(context, filters),
                    'unplaced' => _showEntries(unplaced, snapshot),
                    _ => _jump(snapshot, value),
                  },
                  desktopAdd: widget.desktopAdd,
                  step: _step,
                );
                Widget buildPeriod(int page) {
                  final pageDate = page == _page
                      ? date
                      : _dayForPage(view, page);
                  final first = _monday(
                    view == CalendarView.week
                        ? pageDate
                        : DateTime.utc(pageDate.year, pageDate.month),
                  );
                  final range = DayRange(
                    first,
                    shiftDay(first, view == CalendarView.week ? 6 : 41),
                  );
                  final notes = <DateTime, Set<String>>{};
                  final cancelled = <CalendarEntry>[];
                  final entries = query
                      .query(
                        view == CalendarView.week
                            ? WeekDisplayDay.queryRange(range)
                            : range,
                        includeDeadlines: true,
                        personalCancellation: (lesson) {
                          if (!filters.contains('course')) return;
                          final day = lesson.origin;
                          if (!range.contains(day)) return;
                          cancelled.add(
                            CalendarEntry(
                              key: lesson.key,
                              kind: CalendarBusinessKind.course,
                              title:
                                  '停课 · ${displayItemTitle(lesson.courseId, lesson.name)}',
                              days: DayRange(day, day),
                              cancelled: true,
                              lesson: lesson,
                            ),
                          );
                        },
                        courseTermId: term?.id,
                        includeCourses: term != null,
                        notice: (day, message) {
                          if (range.contains(day) &&
                              filters.contains('course')) {
                            (notes[day] ??= {}).add(message);
                          }
                        },
                      )
                      .toList();
                  final marks = [
                    for (final personal in [true, false])
                      for (final record in markRecords)
                        if ((record.termId == null) == personal &&
                            (record.data.repeatsYearly ||
                                record.data.dates.overlaps(range)))
                          record.data,
                  ];
                  final sample = _CalendarData(
                    snapshot: snapshot,
                    now: widget.now,
                    range: range,
                    entries: [...entries, ...cancelled],
                    marks: marks,
                    notes: notes,
                  );
                  final dayCampuses = sample
                      .on(pageDate)
                      .map((entry) => campusKey(entry.lesson?.campus))
                      .nonNulls
                      .toSet();
                  return view == CalendarView.month
                      ? _MonthGrid(
                          data: sample,
                          display: display,
                          selected: pageDate,
                          select: _select,
                          open: (entry) => _open(entry, snapshot),
                          add: () => openItemEditor(
                            context,
                            ItemKind.schedule,
                            initialDay: pageDate,
                          ),
                          showCourses: filters.contains('monthCourses'),
                          filters: filters,
                        )
                      : WeekTimetable(
                          key: ValueKey((termId, _timelineReset)),
                          range: range,
                          now: widget.now,
                          selected: pageDate,
                          density:
                              display.density ?? saved.timelineDensity ?? 63,
                          display: display,
                          periods: calendarReferencePeriods(
                            snapshot,
                            term?.id,
                            pageDate,
                            campusHint: dayCampuses.singleOrNull,
                          ),
                          entries: sample.entries
                              .where(
                                (entry) => filters.contains(entry.kind.name),
                              )
                              .toList(),
                          labelsOn: sample.labels,
                          tint: sample.tint,
                          summary: _entrySummary,
                          topMinute: _session.topMinute,
                          onTopMinute: (value) {
                            if (page == _page) _session.topMinute = value;
                          },
                          select: _select,
                          open: (entry) => _open(entry, snapshot),
                        );
                }

                final reduceMotion = MediaQuery.disableAnimationsOf(context);
                final pager = NotificationListener<ScrollStartNotification>(
                  onNotification: (notification) {
                    if (notification.depth == 0 &&
                        notification.dragDetails != null) {
                      _requestedPage = null;
                    }
                    return false;
                  },
                  child: PageView.builder(
                    key: ValueKey(_pagerRevision),
                    controller: _pages,
                    itemCount: 2 * _centerPage + 1,
                    physics: reduceMotion
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    onPageChanged: (page) => setState(() {
                      _page = page;
                      date = _dayForPage(view, page);
                    }),
                    itemBuilder: (_, page) => buildPeriod(page),
                  ),
                );
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: desktop ? 30 : 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      controls,
                      Expanded(
                        child: reduceMotion
                            ? GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragStart: (_) => _reducedDrag = 0,
                                onHorizontalDragUpdate: (event) =>
                                    _reducedDrag += event.delta.dx,
                                onHorizontalDragEnd: (_) {
                                  if (_reducedDrag.abs() >= 36) {
                                    _step(_reducedDrag < 0 ? 1 : -1);
                                  }
                                },
                                child: pager,
                              )
                            : pager,
                      ),
                    ],
                  ),
                );
              },
            ),
      );

  Future<void> createCourse() async {
    final snapshot = ref.read(academicSnapshotProvider).asData?.value;
    if (snapshot == null) return;
    final target =
        snapshot.read<AcademicTerm>(termId) ??
        AcademicContext(snapshot, widget.now).active;
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('请先创建学期。'),
          action: SnackBarAction(
            label: '新增学期',
            onPressed: () => editTerm(
              context,
              ref.read(academicRepositoryProvider),
              snapshot,
              date,
            ),
          ),
        ),
      );
      return;
    }
    final repo = ref.read(academicRepositoryProvider);
    final saved = await editCourse(
      context,
      repo,
      snapshot,
      target,
      selectedDay: date,
    );
    if (!mounted || saved == null) return;
    final current = await repo.read();
    if (!mounted) return;
    final span = DayRange(_monday(date), shiftDay(_monday(date), 6));
    final lessons = CourseProjection(
      current,
    ).query(span, termId: target.id, courseId: saved.id);
    final undecided = lessons.any(
      (lesson) =>
          lesson.start == null && lesson.time.kind == LessonTimeKind.periods,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          undecided
              ? '课程已保存。缺少作息的安排显示为待定。'
              : lessons.isEmpty
              ? '课程已保存。安排不在所浏览的教学周。'
              : '课程已保存。',
        ),
        action: undecided
            ? SnackBarAction(
                label: '配置作息',
                onPressed: () => editBells(
                  context,
                  repo,
                  target,
                  initialCampus: campusKey(
                    lessons
                        .firstWhere(
                          (lesson) =>
                              lesson.start == null &&
                              lesson.time.kind == LessonTimeKind.periods,
                        )
                        .campus,
                  ),
                ),
              )
            : null,
      ),
    );
  }

  void _showEntries(List<CalendarEntry> items, AcademicSnapshot snapshot) {
    showDialog<void>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('未定日期事项'),
        children: [
          for (final entry in items)
            SimpleDialogOption(
              child: Text(entry.title),
              onPressed: () {
                Navigator.pop(context);
                _open(entry, snapshot);
              },
            ),
        ],
      ),
    );
  }

  Future<void> openWidgetInstance(DateTime day, String? instance) async {
    if (!mounted) return;
    _select(day);
    if (instance == null || instance.isEmpty) return;
    final snapshot = await ref.read(academicRepositoryProvider).read();
    final rows = await ref.read(localItemRepositoryProvider).listActive();
    if (!mounted) return;
    final entry = CalendarQuery(snapshot, rows)
        .query(DayRange(day, day))
        .where((entry) => entry.key == instance)
        .firstOrNull;
    if (entry != null) await _open(entry, snapshot);
  }

  Future<void> _open(CalendarEntry entry, AcademicSnapshot snapshot) async {
    final local = entry.local?.item;
    if (local != null) {
      await openItemEditor(context, local.kind, item: local);
      return;
    }
    final lesson = entry.lesson!;
    final pattern = snapshot.read<CoursePattern>(lesson.patternId);
    final course = snapshot.read<CourseDetails>(lesson.courseId);
    final term = snapshot.read<AcademicTerm>(lesson.termId);
    if (pattern == null || course == null || term == null) return;
    final details = CourseProjection(snapshot).details(course);
    final repository = ref.read(academicRepositoryProvider);
    final adjustment = snapshot.read<CourseAdjustment>(
      lesson.key.split('/').last,
    );
    Widget body(BuildContext panel) {
      final fields = [
        (
          '日期',
          '${civilKey(lesson.date)} · ${weekdayLabels[lesson.date.weekday]}',
        ),
        ('安排', patternLabel(pattern.data)),
        (
          '时间',
          lesson.start != null && lesson.end != null
              ? '${localClock(lesson.start!)}–${localClock(lesson.end!)}${lesson.time.kind == LessonTimeKind.periods ? ' · ${lessonTimeLabel(lesson.time)}' : ''}'
              : lesson.time.kind == LessonTimeKind.periods
              ? '${lessonTimeLabel(lesson.time)} · ${lesson.timeIssue?.label ?? '等待作息配置'}'
              : lesson.timeIssue?.label ?? '待定',
        ),
        ('教师', pattern.data.teacher ?? details.teacher),
        ('校区', snapshot.campusLabel(lesson.campus)),
        ('地点', lesson.displayLocation),
        ('学分', details.credits?.toString()),
        ('备注', details.notes),
        ('安排备注', pattern.data.notes),
      ];
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 12,
                  color: panel.flow.eventMarker(
                    Color(lesson.color ?? stableItemColor(lesson.courseId)),
                  ),
                ),
                const SizedBox(width: FlowMetrics.gap),
                Expanded(
                  child: Text(
                    displayItemTitle(lesson.courseId, lesson.name),
                    style: Theme.of(panel).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final (label, value) in fields)
              if (value != null && value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$label  ',
                          style: TextStyle(color: panel.flow.muted),
                        ),
                        TextSpan(text: value),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                FilledButton.tonal(
                  onPressed: () => Navigator.pop(panel, 2),
                  child: const Text('调整安排'),
                ),
                if (!entry.cancelled)
                  TextButton(
                    onPressed: () => Navigator.pop(panel, 4),
                    child: const Text('停课'),
                  ),
                if (entry.cancelled || adjustment != null)
                  TextButton(
                    onPressed: () => Navigator.pop(panel, 5),
                    child: const Text('恢复原安排'),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(panel, 1),
                  child: const Text('编辑课程'),
                ),
                if (!entry.cancelled && lesson.needsCampusConfirmation)
                  FilledButton.tonal(
                    onPressed: () => Navigator.pop(panel, 6),
                    child: const Text('确认上课校区'),
                  ),
                if (lesson.start == null &&
                    lesson.time.kind == LessonTimeKind.periods &&
                    campusKey(lesson.campus) != null)
                  TextButton(
                    onPressed: () => Navigator.pop(panel, 3),
                    child: const Text('配置作息'),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final desktop = Theme.of(context).platform == TargetPlatform.windows;
    final pending = desktop
        ? showDialog<int>(
            context: context,
            builder: (panel) => Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: body(panel),
              ),
            ),
          )
        : showModalBottomSheet<int>(
            context: context,
            useSafeArea: true,
            showDragHandle: true,
            isScrollControlled: true,
            builder: (panel) => SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(panel).height * .72,
                ),
                child: body(panel),
              ),
            ),
          );
    final action = await pending;
    if (!mounted) return;
    if (action == 1) {
      await editCourse(
        context,
        repository,
        snapshot,
        term,
        item: course,
        selectedDay: lesson.date,
      );
    } else if (action == 2 || action == 4 || action == 5) {
      await editAdjustment(
        context,
        repository,
        term,
        pattern,
        lesson: lesson,
        item: action == 2 ? adjustment : null,
        initialAction: switch (action) {
          4 => AdjustmentKind.cancel,
          5 => AdjustmentKind.restore,
          _ => null,
        },
      );
    } else if (action == 3) {
      await editBells(
        context,
        repository,
        term,
        initialCampus: campusKey(lesson.campus),
        lesson: lesson,
      );
    } else if (action == 6) {
      await confirmLessonCampus(
        context,
        repository,
        snapshot,
        term,
        pattern,
        lesson,
      );
    }
  }
}

class _CalendarData {
  const _CalendarData({
    required this.snapshot,
    required this.now,
    required this.range,
    required this.entries,
    required this.marks,
    required this.notes,
  });
  final AcademicSnapshot snapshot;
  final DateTime now;
  final DayRange range;
  final List<CalendarEntry> entries;
  final List<CalendarMark> marks;
  final Map<DateTime, Set<String>> notes;

  Iterable<CalendarEntry> on(DateTime day) => entries.where((entry) {
    if (!entry.days!.contains(day)) return false;
    final end = entry.end;
    return end == null || entry.start == null || end.isAfter(_localDay(day));
  });

  List<String> labels(DateTime day, {bool ranges = true}) => {
    ...festivalsOn(day),
    ?_solarLabel(day),
    ?publicHolidayOn(day),
    for (final mark in marks)
      if (mark.occursOn(day) && (ranges || mark.dates.first == mark.dates.last))
        if (mark.dates.first == mark.dates.last)
          mark.name
        else
          '${mark.name} · ${dateSpan(mark.dates)}',
    ...?notes[day],
  }.toList();

  String? _solarLabel(DateTime day) {
    final label = solarTermOn(day);
    return label == '清明' && festivalsOn(day).contains('清明节') ? null : label;
  }

  Color tint(BuildContext context, CalendarEntry entry) {
    final base = context.flow;
    if (entry.kind == CalendarBusinessKind.exam) return base.urgent;
    final local = entry.local?.item;
    if (entry.lesson case final lesson?) {
      return Color(lesson.color ?? stableItemColor(lesson.courseId));
    }
    final value = local == null ? null : localItemColor(local, snapshot);
    return value == null ? base.positive : Color(value);
  }
}

class _CalendarToolbar extends StatelessWidget {
  const _CalendarToolbar({
    required this.current,
    required this.rangeText,
    required this.termText,
    required this.shortTermText,
    required this.weekText,
    required this.termDescription,
    required this.showDemo,
    required this.hasUnplaced,
    required this.onToday,
    required this.onView,
    required this.onJumpTerm,
    required this.onMenu,
    required this.desktopAdd,
    required this.step,
  });

  final CalendarView current;
  final String rangeText;
  final String termText;
  final String shortTermText;
  final String? weekText;
  final String termDescription;
  final bool showDemo;
  final bool hasUnplaced;
  final VoidCallback? onToday;
  final ValueChanged<CalendarView> onView;
  final VoidCallback onJumpTerm;
  final ValueChanged<String> onMenu;
  final Widget? desktopAdd;
  final ValueChanged<int> step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.flow;
    final range = Tooltip(
      message: termDescription,
      child: TextButton(
        onPressed: onJumpTerm,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(72, 44),
          alignment: Alignment.centerLeft,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              rangeText,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Wrap(
              spacing: FlowMetrics.compact,
              children: [
                Text(
                  showDemo ? termText : shortTermText,
                  style: TextStyle(fontSize: 11, color: colors.accent),
                ),
                if (weekText != null)
                  Text(
                    weekText!,
                    key: const ValueKey('calendar-week-number'),
                    style: TextStyle(fontSize: 11, color: colors.accent),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    final navigation = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final direction in [-1, 1]) ...[
          if (direction == 1) Flexible(child: range),
          IconButton(
            tooltip:
                '${direction < 0 ? '前' : '后'}一${current == CalendarView.week ? '周' : '月'}',
            onPressed: () => step(direction),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 44),
            padding: EdgeInsets.zero,
            icon: Icon(
              direction < 0 ? Icons.chevron_left : Icons.chevron_right,
              size: 19,
            ),
          ),
        ],
      ],
    );
    final todayAction = Tooltip(
      message: '回到今天',
      child: TextButton(
        onPressed: onToday,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        child: const Text('今天'),
      ),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        SegmentedButton<CalendarView>(
          showSelectedIcon: false,
          segments: [
            for (final option in CalendarView.values)
              ButtonSegment(
                value: option,
                label: Text(
                  option == CalendarView.week ? '周' : '月',
                  key: ValueKey('calendar-${option.name}'),
                ),
              ),
          ],
          selected: {current},
          onSelectionChanged: (selection) => onView(selection.single),
          style: SegmentedButton.styleFrom(
            side: BorderSide(color: colors.border),
            backgroundColor: colors.panel,
            selectedBackgroundColor: colors.selected,
            selectedForegroundColor: colors.accent,
            minimumSize: const Size(34, 38),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            textStyle: theme.textTheme.labelMedium,
          ),
        ),
        PopupMenuButton<String>(
          tooltip: '日历操作',
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.filter_list_rounded, size: 20),
          onSelected: onMenu,
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'filter', child: Text('事项筛选')),
            const PopupMenuItem(value: 'date', child: Text('跳转日期')),
            const PopupMenuItem(value: 'term', child: Text('跳转学期')),
            if (hasUnplaced)
              const PopupMenuItem(value: 'unplaced', child: Text('未定日期事项')),
          ],
        ),
        todayAction,
        ?desktopAdd,
      ],
    );
    final heading = Text(
      current == CalendarView.week ? '周历' : '月历',
      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context);
          final width = constraints.maxWidth;
          final headingRow = Row(
            children: [
              heading,
              const SizedBox(width: 12),
              Flexible(child: navigation),
            ],
          );
          if (width >= scale.scale(760)) {
            return Row(
              children: [
                Expanded(child: headingRow),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (width >= scale.scale(330))
                headingRow
              else ...[
                heading,
                navigation,
              ],
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: width),
                  child: actions,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _entrySummary(CalendarEntry entry) => [
  calendarDisplayTypes[entry.kind]!,
  if (entry.start case final start?)
    entry.end == null
        ? localClock(start)
        : '${localClock(start)}–${localClock(entry.end!)}',
  if (entry.end case final end? when entry.start == null)
    '${localClock(end)} 结束',
  if (entry.lesson?.displayLocation ?? entry.local?.item.displayLocation
      case final location?)
    if (location.trim().isNotEmpty) location,
].join(' · ');

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.data,
    required this.display,
    required this.selected,
    required this.select,
    required this.open,
    required this.add,
    required this.showCourses,
    required this.filters,
  });
  final _CalendarData data;
  final TimetableDisplay display;
  final DateTime selected;
  final ValueChanged<DateTime> select;
  final ValueChanged<CalendarEntry> open;
  final VoidCallback add;
  final bool showCourses;
  final Set<String> filters;

  bool _important(CalendarEntry entry) =>
      entry.kind == CalendarBusinessKind.exam ||
      entry.kind == CalendarBusinessKind.todo;

  bool _visible(CalendarEntry entry) => filters.contains(entry.kind.name);

  List<Widget> _dayItems(BuildContext context) {
    final entries = data.on(selected).where(_visible);
    return [
      for (final label in data.labels(selected))
        ListTile(dense: true, title: Text(label)),
      for (final entry in entries)
        ListTile(
          dense: true,
          title: Text(entry.title),
          subtitle: Text(_entrySummary(entry)),
          leading: Icon(
            _important(entry) ? Icons.flag_rounded : Icons.circle,
            size: _important(entry) ? 16 : 10,
            color: data.tint(context, entry),
          ),
          onTap: () => open(entry),
        ),
      if (entries.isEmpty && data.labels(selected).isEmpty)
        const ListTile(title: Text('当天没有事项')),
    ];
  }

  void _openDay(BuildContext context) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/calendar/day'),
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text('${selected.month} 月 ${selected.day} 日')),
        body: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(
              padding: const EdgeInsets.all(FlowMetrics.inset),
              children: [
                GlassSurface(
                  glass: false,
                  child: Column(children: _dayItems(context)),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _dateContents(BuildContext context, DateTime day, int shownMonth) {
    final highlight = day == civilDay(data.now);
    final entries = data.on(day).where(_visible);
    final personal = entries.where(_important).toList()
      ..sort(
        (a, b) => (a.kind == CalendarBusinessKind.exam ? 0 : 1).compareTo(
          b.kind == CalendarBusinessKind.exam ? 0 : 1,
        ),
      );
    final courses = showCourses
        ? entries
              .where(
                (entry) =>
                    entry.kind == CalendarBusinessKind.course &&
                    !entry.cancelled,
              )
              .toList()
        : const <CalendarEntry>[];
    final label =
        data.labels(day, ranges: false).firstOrNull ??
        personal.firstOrNull?.title ??
        entries
            .where((entry) => entry.kind == CalendarBusinessKind.schedule)
            .firstOrNull
            ?.title;
    return LayoutBuilder(
      builder: (context, bounds) {
        final dotCount = bounds.maxWidth < 32 ? 2 : 3;
        return Stack(
          children: [
            Align(
              alignment: Alignment.topLeft,
              child: Text(
                '${day.day}',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
                  color: highlight
                      ? context.flow.accent
                      : day.month != shownMonth
                      ? context.flow.muted
                      : context.flow.ink,
                ),
              ),
            ),
            if (personal.isNotEmpty)
              Positioned(
                right: 0,
                top: 2,
                child: Icon(
                  Icons.flag_rounded,
                  size: 9,
                  color: context.flow.urgent,
                  key: ValueKey('month-important-${civilKey(day)}'),
                ),
              ),
            if (bounds.maxHeight >= 32 && label != null)
              Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: context.flow.accent),
                ),
              ),
            if (bounds.maxHeight >= 43 && courses.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 3,
                child: Semantics(
                  label: '${courses.length} 节课',
                  child: Row(
                    children: [
                      for (final course in courses.take(dotCount))
                        Padding(
                          padding: const EdgeInsets.only(right: 2),
                          child: Icon(
                            Icons.circle,
                            key: ValueKey(
                              'month-dot-${civilKey(day)}-${course.key}',
                            ),
                            size: 5,
                            color: data.tint(context, course),
                          ),
                        ),
                      if (courses.length > dotCount)
                        Expanded(
                          child: Text(
                            '+${courses.length - dotCount}',
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: const TextStyle(fontSize: 8),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = data.range.days.toList();
    final importantDays = {
      for (final day in days)
        if (data.on(day).where(_visible).any(_important)) day,
    };
    final shownMonth = selected.month;
    final important = data
        .on(selected)
        .where(_visible)
        .where(_important)
        .toList();
    final grid = LayoutBuilder(
      builder: (context, bounds) => ListView(
        padding: const EdgeInsets.only(bottom: FlowMetrics.inset),
        children: [
          GlassSurface(
            glass:
                display.backgroundColor != null ||
                display.backgroundImage != null,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: FlowMetrics.gap,
                  ),
                  child: Row(
                    children: [
                      for (final weekday in _weekdays)
                        Expanded(child: Center(child: Text(weekday))),
                    ],
                  ),
                ),
                for (var week = 0; week < 6; week++) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final day in days.skip(week * 7).take(7))
                        Expanded(
                          child: Semantics(
                            label: day == civilDay(data.now)
                                ? '今天 ${civilKey(day)}'
                                : civilKey(day),
                            hint: importantDays.contains(day) ? '有重要事项' : null,
                            selected: day == selected,
                            child: InkWell(
                              key: ValueKey('month-${civilKey(day)}'),
                              onTap: () => select(day),
                              child: Container(
                                key: ValueKey(
                                  'month-background-${civilKey(day)}',
                                ),
                                height: (bounds.maxHeight * .54 / 6).clamp(
                                  39.0,
                                  68.0,
                                ),
                                decoration: BoxDecoration(
                                  color: day == selected
                                      ? context.flow.selected
                                      : day == civilDay(data.now)
                                      ? context.flow.today
                                      : null,
                                  border: Border(
                                    right: BorderSide(
                                      color: context.flow.border,
                                    ),
                                    bottom: BorderSide(
                                      width:
                                          data.marks.any(
                                            (mark) =>
                                                mark.dates.first !=
                                                    mark.dates.last &&
                                                mark.dates.contains(day),
                                          )
                                          ? 2
                                          : 1,
                                      color:
                                          data.marks.any(
                                            (mark) =>
                                                mark.dates.first !=
                                                    mark.dates.last &&
                                                mark.dates.contains(day),
                                          )
                                          ? context.flow.accent
                                          : context.flow.border,
                                    ),
                                  ),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                foregroundDecoration: day == selected
                                    ? BoxDecoration(
                                        border: Border.all(
                                          color: context.flow.accent,
                                          width: 1.25,
                                        ),
                                      )
                                    : null,
                                child: ClipRect(
                                  child: _dateContents(
                                    context,
                                    day,
                                    shownMonth,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: FlowMetrics.field),
          GlassSurface(
            glass:
                display.backgroundColor != null ||
                display.backgroundImage != null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  dense: true,
                  title: Text(
                    '${selected.month} 月 ${selected.day} 日',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: important.isEmpty
                      ? null
                      : Text(
                          [
                            for (final entry in important.take(2))
                              '${entry.calendarTime == null ? '' : '${localClock(entry.calendarTime!)} '}${entry.title}',
                            if (important.length > 2)
                              '另有 ${important.length - 2} 项',
                          ].join(' · '),
                          key: const ValueKey('month-selected-important'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.flow.urgent),
                        ),
                ),
                ..._dayItems(context),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(FlowMetrics.gap),
                  child: Wrap(
                    spacing: FlowMetrics.gap,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => _openDay(context),
                        child: const Text('打开日期详情'),
                      ),
                      FilledButton(onPressed: add, child: const Text('新建事项')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (display.backgroundColor == null && display.backgroundImage == null) {
      return grid;
    }
    return ColoredBox(
      color: timetableBackground(context, display),
      child: Stack(
        children: [
          Positioned.fill(child: TimetableBackgroundImage(display: display)),
          grid,
        ],
      ),
    );
  }
}
