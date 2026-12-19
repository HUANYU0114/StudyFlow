import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/appearance.dart';
import '../domain/business_notice.dart';
import '../data/notice_repository.dart';
import '../ui/pages/notice_center_page.dart';
import '../domain/demo_identity.dart';
import '../domain/local_item.dart';
import '../domain/item_timing.dart';
import '../domain/academic.dart';
import '../data/sync/cloud/sync_scheduler.dart';
import '../ui/design/theme.dart';
import '../ui/navigation/destinations.dart';
import '../ui/navigation/navigation_widgets.dart';
import '../ui/pages/ai_import_page.dart';
import '../ui/pages/calendar_page.dart';
import '../ui/pages/settings_routes.dart';
import '../ui/pages/education_settings_page.dart';
import '../ui/pages/grades_page.dart';
import '../ui/pages/learning_page.dart';
import '../ui/pages/prediction_page.dart';
import '../ui/pages/item_editor.dart';
import '../ui/pages/local_items_page.dart';
import '../ui/pages/settings_page.dart';
import '../ui/pages/about_page.dart';
import '../ui/pages/today_page.dart';
import '../ui/pages/free_classroom_page.dart';
import 'providers.dart';
import 'education_update_runtime.dart';
import 'cloud_sync_runtime.dart';
import 'widget_runtime.dart';
import 'reminder_runtime.dart';
import 'release_updates.dart';
import 'windows_reminder_runtime.dart';

class StudyFlowApp extends ConsumerStatefulWidget {
  const StudyFlowApp({
    super.key,
    this.clock = DateTime.now,
    this.widgetsEnabled = false,
    this.openWidgetSettings = false,
  });

  final bool widgetsEnabled;
  final bool openWidgetSettings;

  final DateTime Function() clock;

  @override
  ConsumerState<StudyFlowApp> createState() => _StudyFlowAppState();
}

class _StudyFlowAppState extends ConsumerState<StudyFlowApp> {
  late final AppLifecycleListener _lifecycle;
  late final CloudSyncRuntime _sync;
  bool _visible = true;
  WidgetRuntime? _widgets;
  EducationUpdateRuntime? _educationUpdates;
  bool _educationStartupPending = true;
  AndroidReminderRuntime? _reminders;
  WindowsReminderRuntime? _windowsReminders;
  final _shell = GlobalKey<_AppScaffoldState>();
  final _navigator = GlobalKey<NavigatorState>();
  final _routes = _DesktopRouteTracker();
  final _activeDestination = ValueNotifier(Destination.today);
  bool? _desktopExpanded;
  bool _changingDestination = false;
  late final _now = ValueNotifier(widget.clock());
  Timer? _minuteTimer;
  bool _showingRelease = false;

  @override
  void initState() {
    super.initState();
    _sync = ref.read(cloudSyncRuntimeProvider);
    if (widget.widgetsEnabled && (Platform.isAndroid || Platform.isWindows)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(ref.read(releaseUpdatesProvider.notifier).check());
        }
      });
      final runtime = ref.read(widgetRuntimeProvider);
      _widgets = runtime;
      runtime.openItem = (target) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _shell.currentState?._openWidget(target),
        );
        WidgetsBinding.instance.scheduleFrame();
      };
      runtime.requestExit = () async {
        await _shutdown();
        await desktopWidgetChannel.invokeMethod<void>('exit');
      };
      runtime.listen();
      if (widget.openWidgetSettings) {
        runtime.openItem?.call({'widgetSettings': true});
      }
      if (Platform.isWindows) {
        final reminders = ref.read(windowsReminderRuntimeProvider);
        _windowsReminders = reminders;
        reminders.openItem = runtime.openItem;
        reminders.start();
      }
    }
    if (widget.widgetsEnabled && Platform.isAndroid) {
      final reminders = ref.read(reminderRuntimeProvider);
      _reminders = reminders;
      reminders.start();
    }
    if (widget.widgetsEnabled && (Platform.isAndroid || Platform.isWindows)) {
      _educationUpdates = ref.read(educationUpdateRuntimeProvider);
      if (Platform.isAndroid) _educationUpdates?.bindScheduledRead();
      final state = WidgetsBinding.instance.lifecycleState;
      final resident = _isWindowsResident(state);
      if (resident) _visible = false;
      if (state == AppLifecycleState.resumed || resident) {
        _educationUpdates?.setForeground(
          !resident,
          backgroundAllowed: resident,
        );
        _runEducationOnActivation();
      }
    }
    _sync.watchNetwork();
    _sync.setForeground(true);
    unawaited(_sync.open().then((_) => _sync.trigger(SyncTrigger.startup)));
    _scheduleTick();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final visible =
            state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive;
        final resident = _isWindowsResident(state);
        if (!visible && !resident) _minuteTimer?.cancel();
        if (state == AppLifecycleState.paused) _reminders?.flushPending();
        _sync.setForeground(visible);
        _educationUpdates?.setForeground(
          state == AppLifecycleState.resumed || Platform.isWindows && visible,
          transient: state == AppLifecycleState.inactive,
          backgroundAllowed: resident,
        );
        if (state == AppLifecycleState.resumed) {
          unawaited(_sync.open());
          _widgets?.kick();
          _reminders?.kick();
          _windowsReminders?.kick();
          _runEducationOnActivation();
        } else if (resident && _educationStartupPending) {
          _runEducationOnActivation();
        }
        if (visible != _visible || state == AppLifecycleState.resumed) {
          setState(() {
            _visible = visible;
          });
          if (visible) {
            _now.value = widget.clock();
            if (widget.widgetsEnabled) _queueReleaseAnnouncement();
          }
          if (visible || resident) _scheduleTick();
        }
        if (resident && _minuteTimer?.isActive != true) _scheduleTick();
      },
      onExitRequested: () async {
        await _shutdown();
        return AppExitResponse.exit;
      },
    );
  }

  void _queueReleaseAnnouncement() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final navigator = _navigator.currentState;
      if (!mounted ||
          !_visible ||
          navigator == null ||
          _showingRelease ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        return;
      }
      final update = ref.read(releaseUpdatesProvider).update;
      if (update == null) return;
      _showingRelease = true;
      try {
        if (!await ref
                .read(releaseUpdatesProvider.notifier)
                .claimAnnouncement(update) ||
            !mounted ||
            !navigator.mounted) {
          return;
        }
        final open = await showDialog<bool>(
          context: navigator.context,
          builder: (dialogContext) => AlertDialog(
            title: Text('学序 ${update.version} 已发布'),
            content: const Text('可以在「关于学序」查看更新说明和下载地址。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('稍后'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('查看更新'),
              ),
            ],
          ),
        );
        if (open == true && navigator.mounted) {
          await navigator.push<void>(
            MaterialPageRoute(builder: (_) => const AboutPage()),
          );
        }
      } finally {
        _showingRelease = false;
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool _isWindowsResident(AppLifecycleState? state) =>
      Platform.isWindows &&
      _educationUpdates != null &&
      state == AppLifecycleState.hidden;

  void _runEducationOnActivation() {
    final runtime = _educationUpdates;
    if (runtime == null) return;
    final startup = _educationStartupPending;
    _educationStartupPending = false;
    unawaited(runtime.run(widget.clock(), startup: startup, resume: !startup));
  }

  Future<void> _shutdown() async {
    _minuteTimer?.cancel();
    _educationUpdates?.setForeground(false);
    try {
      await _widgets?.close();
    } catch (error) {
      debugPrint('Desktop component cleanup failed: ${error.runtimeType}');
    }
    await _sync.shutdown();
  }

  void _scheduleTick() {
    _minuteTimer?.cancel();
    final now = widget.clock();
    _minuteTimer = Timer(
      Duration(milliseconds: 60000 - now.millisecondsSinceEpoch % 60000),
      () {
        final now = widget.clock();
        if (_visible) _now.value = now;
        unawaited(_educationUpdates?.run(now));
        _scheduleTick();
      },
    );
  }

  @override
  void dispose() {
    _minuteTimer?.cancel();
    if (Platform.isAndroid) _educationUpdates?.detachScheduledRead();
    _educationUpdates?.setForeground(false);
    unawaited(_widgets?.close());
    _reminders?.dispose();
    _windowsReminders?.dispose();
    _lifecycle.dispose();
    _now.dispose();
    _activeDestination.dispose();
    super.dispose();
  }

  Future<void> _navigateFromRail(Destination destination) async {
    if (_changingDestination) return;
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    _changingDestination = true;
    try {
      while (navigator.canPop()) {
        final top = _routes.top;
        _routes.lastPopped = null;
        await navigator.maybePop();
        if (!mounted || _routes.lastPopped != top) return;
      }
      _shell.currentState?._navigate(destination);
    } finally {
      _changingDestination = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasReleaseUpdate =
        widget.widgetsEnabled &&
        ref.watch(
          releaseUpdatesProvider.select((state) => state.update != null),
        );
    if (widget.widgetsEnabled) {
      ref.listen(
        releaseUpdatesProvider.select((state) => state.update?.version),
        (previous, next) {
          if (next != null) _queueReleaseAnnouncement();
        },
      );
    }
    final appearance =
        ref.watch(appearanceProvider).valueOrNull ?? const Appearance();
    final mode = switch (appearance.mode) {
      AppearanceMode.system => ThemeMode.system,
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
    };
    final motion =
        appearance.motion &&
        _visible &&
        !WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations;
    return MaterialApp(
      title: '学序',
      navigatorKey: _navigator,
      navigatorObservers: [_routes],
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: studyFlowTheme(Brightness.light, accent: appearance.accent),
      darkTheme: studyFlowTheme(Brightness.dark, accent: appearance.accent),
      themeMode: mode,
      themeAnimationDuration: motion
          ? const Duration(milliseconds: 180)
          : Duration.zero,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final theme = Theme.of(context);
        final body = defaultTargetPlatform != TargetPlatform.windows
            ? child!
            : LayoutBuilder(
                builder: (context, bounds) {
                  final expanded = _desktopExpanded ?? bounds.maxWidth >= 740;
                  return Row(
                    children: [
                      ValueListenableBuilder<Destination>(
                        valueListenable: _activeDestination,
                        builder: (context, selected, _) => DesktopNavigation(
                          selected: selected,
                          onSelect: _navigateFromRail,
                          onToggle: () =>
                              setState(() => _desktopExpanded = !expanded),
                          expanded: expanded,
                          glass: appearance.glass,
                          hasReleaseUpdate: hasReleaseUpdate,
                        ),
                      ),
                      Expanded(child: child!),
                    ],
                  );
                },
              );
        return MediaQuery(
          data: media.copyWith(
            alwaysUse24HourFormat: true,
            disableAnimations:
                media.disableAnimations || !appearance.motion || !_visible,
          ),
          child: Theme(
            data: theme.copyWith(
              snackBarTheme: theme.snackBarTheme.copyWith(
                behavior: SnackBarBehavior.floating,
                insetPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              ),
            ),
            child: TickerMode(
              enabled: _visible,
              child: defaultTargetPlatform == TargetPlatform.windows
                  ? Overlay.wrap(child: body)
                  : body,
            ),
          ),
        );
      },
      home: ValueListenableBuilder<DateTime>(
        valueListenable: _now,
        builder: (context, now, _) => _AppScaffold(
          key: _shell,
          glass: appearance.glass,
          hasReleaseUpdate: hasReleaseUpdate,
          now: now,
          clock: widget.clock,
          onDestinationChanged: (destination) =>
              _activeDestination.value = destination,
        ),
      ),
    );
  }
}

class _DesktopRouteTracker extends NavigatorObserver {
  Route<dynamic>? top;
  Route<dynamic>? lastPopped;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    top = topRoute;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    lastPopped = route;
  }
}

class _AppScaffold extends StatefulWidget {
  const _AppScaffold({
    super.key,
    required this.glass,
    required this.hasReleaseUpdate,
    required this.now,
    required this.clock,
    required this.onDestinationChanged,
  });

  final ValueChanged<Destination> onDestinationChanged;
  final bool glass;
  final bool hasReleaseUpdate;
  final DateTime now;
  final DateTime Function() clock;

  @override
  State<_AppScaffold> createState() => _AppScaffoldState();
}

class _AppScaffoldState extends State<_AppScaffold> {
  void _openWidget(Map<String, dynamic> target) async {
    if (target['widgetSettings'] == true) {
      _navigate(Destination.settings);
      await openSettingsModule(context, SettingsModule.widget);
      return;
    }
    if (target[WindowsReminderRuntime.testClickTarget] == true ||
        target['educationTest'] == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已收到测试通知的点击回调。')));
      return;
    }
    final providers = ProviderScope.containerOf(context);
    if (target['noticeId'] case final String noticeId) {
      final record = (await _noticeRepository.list(
        DateTime.now(),
      )).where((notice) => notice.id == noticeId).firstOrNull;
      if (!mounted || record == null) return;
      await _noticeRepository.markRead(noticeId);
      _openNotice(record);
      return;
    }
    final id = target['itemId'];
    if (id is String) {
      final items = await providers
          .read(localItemRepositoryProvider)
          .listActive();
      final item = items.where((item) => item.id == id).firstOrNull;
      if (!mounted) return;
      if (item != null) {
        await _showItemDetails(item, target);
        return;
      }
    }
    if (mounted &&
        target['day'] is String &&
        LocalItem.isCivilDate(target['day'] as String)) {
      final day = parseCivilDay(target['day'] as String);
      _widgetCalendarDay = day;
      _navigate(Destination.calendar);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _calendar.currentState?.openWidgetInstance(
          day,
          target['instanceId'] is String
              ? target['instanceId'] as String
              : null,
        );
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    if (mounted) {
      _navigate(
        target['kind'] == 'todo' ? Destination.todo : Destination.calendar,
      );
    }
  }

  Future<void> _showItemDetails(LocalItem item, Map<String, dynamic> target) =>
      showDialog<void>(
        context: context,
        builder: (dialog) {
          final time = target['event'] as int? ?? item.startsAtUtcMs;
          final end = item.repeat == null ? item.endsAtUtcMs : null;
          final date = target['day'] as String? ?? item.civilDate;
          final locale = MaterialLocalizations.of(dialog);
          String clock(int milliseconds) => locale.formatTimeOfDay(
            TimeOfDay.fromDateTime(
              DateTime.fromMillisecondsSinceEpoch(milliseconds),
            ),
            alwaysUse24HourFormat: true,
          );
          return AlertDialog(
            title: Text(item.title),
            content: SingleChildScrollView(
              child: ListBody(
                children: [
                  if (date != null) Text(date),
                  if (time != null)
                    Text(
                      end == null
                          ? clock(time)
                          : '${clock(time)}–${clock(end)}',
                    ),
                  if (item.displayLocation case final location?) Text(location),
                  if (item.notes case final notes? when notes.isNotEmpty)
                    Text(notes),
                  for (final subtask in item.subtasks)
                    Text('${subtask.done ? '✓' : '○'} ${subtask.title}'),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('关闭'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(dialog);
                  openItemEditor(
                    context,
                    item.kind,
                    item: item,
                    clock: widget.clock,
                  );
                },
                child: const Text('编辑'),
              ),
            ],
          );
        },
      );

  late final _noticeRepository = NoticeRepository(
    ProviderScope.containerOf(context, listen: false).read(databaseProvider),
  );
  late final _notices = _noticeRepository.watch();

  void _openNoticeCenter() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/today/notices'),
        builder: (_) => NoticeCenterPage(
          repository: _noticeRepository,
          onOpen: _openNotice,
        ),
      ),
    );
  }

  Widget _noticeButton() => StreamBuilder<List<BusinessNotice>>(
    stream: _notices,
    builder: (context, snapshot) {
      final unread = snapshot.data?.where((entry) => !entry.read).length ?? 0;
      return IconButton(
        icon: Badge.count(
          count: unread,
          isLabelVisible: unread > 0,
          child: const Icon(Icons.notifications_none_outlined),
        ),
        tooltip: '通知中心',
        onPressed: _openNoticeCenter,
      );
    },
  );

  void _openNotice(BusinessNotice notice) {
    if (!mounted) return;
    switch (notice.kind) {
      case NoticeKind.grades:
        _navigate(Destination.grades);
      case NoticeKind.education:
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            settings: const RouteSettings(
              name: '/settings/education/automatic',
            ),
            builder: (_) => const EducationSettingsPage.automatic(),
          ),
        );
      case NoticeKind.sync:
        openSettingsModule(context, SettingsModule.sync);
      case NoticeKind.course ||
          NoticeKind.exam ||
          NoticeKind.todo ||
          NoticeKind.schedule:
        _openWidget({
          'itemId': notice.item,
          'day': notice.day,
          'kind': notice.kind.name,
        });
    }
  }

  Destination _destination = Destination.today;
  final _calendarSession = CalendarBrowseSession();
  final _classrooms = ClassroomSession();

  void _openClassrooms() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/today/classrooms'),
        builder: (_) => FreeClassroomPage(session: _classrooms),
      ),
    );
  }

  void _navigate(Destination destination) {
    if (_destination == destination) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _destination = destination);
    widget.onDestinationChanged(destination);
  }

  final _calendar = GlobalKey<UnifiedCalendarPageState>();
  DateTime? _widgetCalendarDay;

  void _showQuickAction(QuickAction action) {
    if (action == QuickAction.ai) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AiImportPage(clock: widget.clock),
          ),
        ),
      );
      return;
    }
    if (action == QuickAction.course) {
      final page = _calendar.currentState;
      if (page != null) unawaited(page.createCourse());
      return;
    }
    final kind = switch (action) {
      QuickAction.ai || QuickAction.course => null,
      QuickAction.todo => ItemKind.todo,
      QuickAction.schedule => ItemKind.schedule,
      QuickAction.exam => ItemKind.exam,
    };
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (kind == null) {
      messenger.showSnackBar(SnackBar(content: Text('${action.title}暂未开放。')));
    } else {
      unawaited(openItemEditor(context, kind, clock: widget.clock));
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = defaultTargetPlatform == TargetPlatform.windows;
    final colors = context.flow;
    final glass = widget.glass;
    final academicChild = Destination.academicChildren.contains(_destination);
    final content = switch (_destination) {
      Destination.today => LocalDataView(
        glass: glass,
        builder: (items) => TodayPage(
          glass: glass,
          onOpen: _navigate,
          today: widget.now,
          clock: widget.clock,
          items: items,
        ),
      ),
      Destination.calendar => UnifiedCalendarPage(
        initial: _widgetCalendarDay,
        key: _calendar,
        now: widget.now,
        session: _calendarSession,
        desktopAdd: QuickAddMenu(
          onSelect: _showQuickAction,
          includeCourse: true,
          toolbar: true,
          compact: true,
        ),
      ),
      Destination.todo => LocalDataView(
        glass: glass,
        builder: (items) => TodoListPage(
          glass: glass,
          now: widget.now,
          items: items.where((item) => !isDemoRecord(item.id)).toList(),
        ),
      ),
      Destination.settings => SettingsPage(now: widget.now),
      Destination.academics => _AcademicPage(onOpen: _navigate),
      Destination.grades => const GradesPage(),
      Destination.analysis => const LearningOverview(detailed: true),
      Destination.prediction => PredictionPage(clock: widget.clock),
      Destination.target => PredictionPage(
        clock: widget.clock,
        view: PredictionView.target,
      ),
    };

    final page = Column(
      children: [
        if (_destination != Destination.calendar)
          Padding(
            padding: EdgeInsets.fromLTRB(
              desktop ? 30 : 9,
              desktop ? 17 : 8,
              desktop ? 30 : 9,
              desktop ? 9 : 4,
            ),
            child: Row(
              children: [
                if (academicChild)
                  IconButton(
                    tooltip: '返回学业总览',
                    onPressed: () => _navigate(Destination.academics),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                Expanded(
                  child: _destination == Destination.today
                      ? _TodayHeading(now: widget.now)
                      : _PageTitle(_destination.title),
                ),
                if (_destination == Destination.today) ...[
                  if (desktop && MediaQuery.sizeOf(context).width >= 850)
                    TextButton.icon(
                      onPressed: _openClassrooms,
                      icon: const Icon(Icons.meeting_room_outlined),
                      label: const Text('空闲教室'),
                    )
                  else
                    IconButton(
                      tooltip: '空闲教室',
                      onPressed: _openClassrooms,
                      icon: const Icon(Icons.meeting_room_outlined),
                    ),
                  _noticeButton(),
                ],
                if (_destination == Destination.today ||
                    _destination == Destination.todo)
                  QuickAddMenu(
                    onSelect: _showQuickAction,
                    toolbar: true,
                    compact:
                        _destination == Destination.today &&
                        (MediaQuery.sizeOf(context).width <
                                (desktop ? 500 : 360) ||
                            MediaQuery.textScalerOf(context).scale(16) > 21),
                  ),
              ],
            ),
          ),
        Expanded(
          child: _destination == Destination.calendar
              ? content
              : _destination == Destination.today
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    desktop ? 30 : 9,
                    0,
                    desktop ? 30 : 9,
                    12,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: SizedBox.expand(child: content),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  key: ValueKey(_destination),
                  padding: EdgeInsets.fromLTRB(
                    desktop ? 30 : 9,
                    0,
                    desktop ? 30 : 9,
                    12,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [content],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
    return PopScope<void>(
      canPop: desktop || _destination == Destination.today,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !desktop) {
          _navigate(academicChild ? Destination.academics : Destination.today);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (colors.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarContrastEnforced: false,
                ),
        child: Scaffold(
          bottomNavigationBar: desktop || academicChild
              ? null
              : SafeArea(
                  top: false,

                  child: FloatingNavBar(
                    selected: _destination,
                    onSelect: _navigate,
                    glass: glass,
                    hasReleaseUpdate: widget.hasReleaseUpdate,
                  ),
                ),
          body: SafeArea(
            bottom: desktop || academicChild,
            child: _DestinationSlide(
              destination: _destination,
              page: page,
              reduceMotion: MediaQuery.disableAnimationsOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _DestinationSlide extends StatefulWidget {
  const _DestinationSlide({
    required this.destination,
    required this.page,
    required this.reduceMotion,
  });

  final Destination destination;
  final Widget page;
  final bool reduceMotion;

  @override
  State<_DestinationSlide> createState() => _DestinationSlideState();
}

class _DestinationSlideState extends State<_DestinationSlide>
    with SingleTickerProviderStateMixin {
  late final _motion =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 180),
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          setState(() => _outgoing = null);
        }
      });
  _DestinationSlide? _outgoing;
  double _direction = 1;

  @override
  void didUpdateWidget(covariant _DestinationSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion) {
      _outgoing = null;
      _motion.stop();
    } else if (oldWidget.destination != widget.destination) {
      final returning = _outgoing?.destination == widget.destination;
      final progress = returning ? 1 - _motion.value : 0.0;
      _direction = widget.destination.index > oldWidget.destination.index
          ? 1
          : -1;
      _outgoing = oldWidget;
      _motion.forward(from: progress);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final progress = _outgoing == null
            ? 1.0
            : Curves.easeInOutCubic.transform(_motion.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (_outgoing case final previous?)
              FractionalTranslation(
                key: ValueKey(previous.destination),
                translation: Offset(-_direction * progress, 0),
                child: IgnorePointer(
                  child: ExcludeSemantics(child: previous.page),
                ),
              ),
            FractionalTranslation(
              key: ValueKey(widget.destination),
              translation: Offset(_direction * (1 - progress), 0),
              child: IgnorePointer(
                ignoring: false,
                child: ExcludeSemantics(excluding: false, child: widget.page),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _TodayHeading extends ConsumerWidget {
  const _TodayHeading({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(academicSnapshotProvider).valueOrNull;
    final week = snapshot == null
        ? null
        : AcademicContext(snapshot, now).active?.data.weekOf(civilDay(now));
    return Row(
      children: [
        Image.asset(
          'assets/brand/mark.png',
          width: 31,
          height: 31,
          semanticLabel: '学序',
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${now.year}年${now.month}月${now.day}日',
                  maxLines: 1,
                  softWrap: false,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                [
                  '星期${'一二三四五六日'[now.weekday - 1]}',
                  if (week != null) '第 $week 周',
                ].join(' · '),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PageTitle extends StatelessWidget {
  const _PageTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
    ),
  );
}

class _AcademicPage extends StatelessWidget {
  const _AcademicPage({required this.onOpen});

  final ValueChanged<Destination> onOpen;

  @override
  Widget build(BuildContext context) {
    final links = Material(
      clipBehavior: Clip.antiAlias,
      color: context.flow.panel,
      borderRadius: BorderRadius.circular(FlowMetrics.panelRadius),
      child: Column(
        children: [
          for (final destination in Destination.academicChildren) ...[
            ListTile(
              key: ValueKey('academic-${destination.name}'),
              leading: Icon(destination.icon, color: context.flow.accent),
              title: Text(destination.title),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              onTap: () => onOpen(destination),
            ),
            const Divider(height: 1),
          ],
          ListTile(
            leading: Icon(Icons.calculate_outlined, color: context.flow.accent),
            title: const Text('绩点规则'),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: () => openSettingsModule(context, SettingsModule.gradeRules),
          ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('education-import'),
            leading: Icon(Icons.school_outlined, color: context.flow.accent),
            title: const Text('教务接入'),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: () => openSettingsModule(context, SettingsModule.education),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (_, bounds) => bounds.maxWidth >= 740
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(flex: 3, child: LearningOverview()),
                const SizedBox(width: FlowMetrics.field),
                Expanded(flex: 2, child: links),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [const LearningOverview(), links],
            ),
    );
  }
}
