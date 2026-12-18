import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/education_update_runtime.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/app/studyflow_app.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'fixtures/demo_data.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/input_history_repository.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/input_history.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/demo_identity.dart';
import 'package:studyflow/domain/appearance.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/ui/pages/item_editor.dart';
import 'package:studyflow/integrations/generated/platform_host.g.dart';
import 'package:studyflow/ui/navigation/destinations.dart';
import 'package:studyflow/ui/navigation/navigation_widgets.dart';

class MemoryAppearance implements AppearanceRepository {
  Appearance stored = const Appearance();

  @override
  Future<Appearance> read() async => stored;

  @override
  Future<void> save(Appearance appearance) async => stored = appearance;
}

class _EducationSpy extends EducationUpdateRuntime {
  _EducationSpy(super.database) : super(changed: () {});

  bool resident = false;
  final ticks = <(DateTime, bool)>[];

  @override
  void setForeground(
    bool value, {
    bool transient = false,
    bool backgroundAllowed = false,
  }) {
    resident = backgroundAllowed;
  }

  @override
  Future<List<String>> run(
    DateTime now, {
    bool immediate = false,
    bool startup = false,
    bool resume = false,
  }) async {
    ticks.add((now, resident));
    return const [];
  }
}

Future<MemoryAppearance> start(
  WidgetTester tester,
  Size size, {
  Future<void> Function(StudyFlowDatabase)? seed,
  DateTime Function() clock = DateTime.now,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repo = MemoryAppearance();
  final database = StudyFlowDatabase(
    DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ),
  );
  addTearDown(database.close);
  if (seed != null) await seed(database);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appearanceRepositoryProvider.overrideWithValue(repo),
        databaseProvider.overrideWithValue(database),
        educationCapabilityProvider.overrideWith(
          (_) async => EducationCapability(
            backend: EducationBackend.unavailable,
            state: EducationAvailability.notConfigured,
          ),
        ),
      ],
      child: StudyFlowApp(clock: clock),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Finder control(String key) => find.byKey(ValueKey(key));

Future<void> quickCreate(
  WidgetTester tester,
  String action,
  String title,
) async {
  await tester.tap(control('quick-add'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(PopupMenuItem<QuickAction>, action));
  await tester.pumpAndSettle();
  await tester.enterText(control('item-title'), title);
  await tester.tap(find.widgetWithText(FilledButton, '保存'));
  await tester.pumpAndSettle();
}

Future<void> editTitle(WidgetTester tester, String from, String to) async {
  await tester.tap(find.textContaining(from).hitTestable().first);
  await tester.pumpAndSettle();
  await tester.enterText(control('item-title'), to);
  await tester.tap(find.widgetWithText(FilledButton, '保存'));
  await tester.pumpAndSettle();
}

Future<void> deleteItem(WidgetTester tester, String title) async {
  await tester.tap(find.textContaining(title).hitTestable().first);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('删除'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, '删除'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('uses a 24-hour clock even when the device prefers 12 hours', (
    tester,
  ) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await start(tester, const Size(360, 792));

    final context = tester.element(control('quick-add').first);
    expect(MediaQuery.alwaysUse24HourFormatOf(context), isTrue);
    expect(const TimeOfDay(hour: 17, minute: 6).format(context), '17:06');
  });

  testWidgets('Windows tray hiding retains the education timer', (
    tester,
  ) async {
    final database = StudyFlowDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(database.close);
    final runtime = _EducationSpy(database);
    var now = DateTime(2026, 12, 10, 14);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          educationUpdateRuntimeProvider.overrideWithValue(runtime),
        ],
        child: StudyFlowApp(widgetsEnabled: true, clock: () => now),
      ),
    );
    await tester.pumpAndSettle();
    expect(runtime.ticks, [(now, false)]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(runtime.ticks.last, (now, true));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    await tester.pump();
    final callCount = runtime.ticks.length;
    await tester.pump(const Duration(minutes: 1));
    expect(runtime.ticks, hasLength(callCount));
    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, skip: !Platform.isWindows);

  testWidgets(
    'home opens classroom with independent sign-in notice on both platforms',
    (tester) async {
      final desktop = defaultTargetPlatform == TargetPlatform.windows;
      final size = desktop ? const Size(1280, 800) : const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await start(tester, size);
      await tester.tap(desktop ? find.text('空闲教室') : find.byTooltip('空闲教室'));
      await tester.pumpAndSettle();
      expect(find.textContaining('独立的服务认证'), findsOneWidget);
      expect(find.text('查询空闲教室'), findsOneWidget);
      expect(find.text('友谊校区'), findsOneWidget);
      expect(find.text('长安校区'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'new timed items default to thirty minutes and off survives an edit',
    (tester) async {
      late DriftLocalItemRepository repo;
      final day = DateTime(2027, 3, 8, 10);
      await start(
        tester,
        const Size(600, 1050),
        clock: () => day,
        seed: (db) async {
          repo = DriftLocalItemRepository(db);
        },
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> open(ItemKind kind, {LocalItem? item}) async {
        openItemEditor(
          tester.element(control('quick-add').first),
          kind,
          initialDay: day,
          clock: () => day,
          item: item,
        );
        await tester.pumpAndSettle();
      }

      for (final kind in ItemKind.values) {
        await open(kind);
        await tester.enterText(control('item-title'), kind.name);
        await tap(find.text(kind == ItemKind.todo ? '截止时间' : '开始时间'));
        await tap(find.text('确定').last);
        await tap(find.widgetWithText(FilledButton, '保存'));
        final saved = (await repo.listActive()).singleWhere(
          (e) => e.title == kind.name,
        );
        expect(saved.reminderMinutes, 30);
        await open(kind, item: saved);
        await tap(find.text('提前 30 分钟').hitTestable().first);
        await tap(find.text('无提醒').last);
        await tap(find.widgetWithText(FilledButton, '保存'));
        final off = (await repo.listActive()).singleWhere(
          (e) => e.id == saved.id,
        );
        expect(off.reminderMinutes, LocalItem.reminderOff);
        await open(kind, item: off);
        await tester.enterText(control('item-title'), 'changed-${kind.name}');
        await tap(find.widgetWithText(FilledButton, '保存'));
        expect(
          (await repo.listActive())
              .singleWhere((e) => e.id == saved.id)
              .reminderMinutes,
          LocalItem.reminderOff,
        );
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'local exam and schedule changes reach week, month and today',
    (tester) async {
      final now = DateTime.now();
      final day = civilKey(civilDay(now));
      late AcademicRepository academic;
      await start(
        tester,
        const Size(400, 790),
        seed: (db) async {
          academic = AcademicRepository(db);
          await DemoData(db).load(now);
          await academic.setBrowsing(demoTermId);
        },
      );
      Future<void> tap(Finder target) async {
        if (target.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
        }
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> create(
        String action,
        String title, {
        int? hour,
        int? minute,
      }) async {
        await tap(control('quick-add'));
        await tap(find.widgetWithText(PopupMenuItem<QuickAction>, action));
        await tester.enterText(control('item-title'), title);
        if (hour != null) {
          await tap(find.text('开始时间'));
          final wheels = find.byType(CupertinoPicker);
          tester
              .widget<CupertinoPicker>(wheels.at(0))
              .scrollController!
              .jumpToItem(hour);
          tester
              .widget<CupertinoPicker>(wheels.at(1))
              .scrollController!
              .jumpToItem(minute!);
          await tester.pumpAndSettle();
          await tap(find.widgetWithText(TextButton, '确定'));
          await tap(find.byTooltip('清除结束时间'));
        }
        await tap(find.widgetWithText(FilledButton, '保存'));
      }

      Finder row(String title) => find.widgetWithText(ListTile, title);
      await tap(control('nav-calendar'));
      expect(find.text('示例学期'), findsOneWidget);
      await create('新建日程', '日期日程');
      expect((await academic.read()).preferences.browsingTermId, isNull);
      expect(find.text('示例学期'), findsNothing);
      expect(control('week-untimed-$day'), findsOneWidget);
      await create('新建考试', '日期考试');
      await create('新建日程', '定时日程', hour: 10, minute: 17);
      await create('新建考试', '定时考试', hour: 11, minute: 23);
      expect(control('week-point-$day-617'), findsOneWidget);
      expect(control('week-point-$day-683'), findsOneWidget);
      await tap(control('week-untimed-$day'));
      expect(row('日期日程'), findsOneWidget);
      expect(row('日期考试'), findsOneWidget);
      expect(row('定时日程'), findsNothing);
      await tap(find.byTooltip('关闭'));
      await tap(control('calendar-month'));
      await tap(control('month-$day'));
      for (final title in ['日期日程', '日期考试', '定时日程', '定时考试']) {
        expect(row(title), findsOneWidget);
      }

      await tap(row('定时考试'));
      await tester.enterText(control('item-title'), '已改考试');
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(row('已改考试'), findsOneWidget);
      expect(row('定时考试'), findsNothing);
      await tap(row('日期日程'));
      await tap(find.byTooltip('删除'));
      await tap(find.widgetWithText(FilledButton, '删除'));
      expect(row('日期日程'), findsNothing);
      await tap(control('calendar-week'));
      await tap(control('timeline-$day'));
      expect(row('已改考试'), findsOneWidget);
      expect(row('日期日程'), findsNothing);
      await tap(find.byTooltip('关闭'));
      await tap(control('nav-today'));
      expect(find.text('定时日程'), findsWidgets);
      expect(find.text('已改考试'), findsWidgets);
      expect(find.text('日期日程'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'legacy sample term remains isolated and settings omit sample tools',
    (tester) async {
      late StudyFlowDatabase db;
      late AcademicRecord<AcademicTerm> term;
      final now = DateTime(2026, 11, 25, 9);
      final today = civilDay(now);
      final monday = shiftDay(today, 1 - today.weekday);
      await start(
        tester,
        const Size(360, 792),
        clock: () => now,
        seed: (database) async {
          db = database;
          final repo = AcademicRepository(db);
          term = await repo.saveTerm(
            today.year,
            AcademicTerm(
              season: TermSeason.autumn,
              dates: DayRange(monday, shiftDay(monday, 27)),
              firstWeek: monday,
              weekCount: 4,
            ),
            select: true,
          );
          final course = await repo.save(
            const CourseDetails(name: '私人课程'),
            termId: term.id,
          );
          await repo.save(
            CoursePattern(
              weekday: today.weekday,
              weeks: TeachingWeeks(1, 4),
              time: const LessonTime.clock(520, 580),
            ),
            parentId: course.id,
            termId: term.id,
          );
          await DriftLocalItemRepository(db).add(
            LocalItem(
              id: 'private-calendar-item',
              kind: ItemKind.schedule,
              title: '个人全天事项',
              source: ItemSource.manual,
              precision: TimePrecision.date,
              civilDate: civilKey(today),
              allDay: true,
              completeness: DataCompleteness.complete,
              updatedAtUtcMs: 1,
            ),
          );
        },
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await DemoData(db).load(now);
      await AcademicRepository(db).setBrowsing(demoTermId);
      await tester.pumpAndSettle();
      await tap(control('nav-calendar'));
      expect(find.text('示例学期'), findsOneWidget);
      expect(control('calendar-week-number'), findsOneWidget);
      await tap(control('timeline-${civilKey(monday)}'));
      expect(find.widgetWithText(ListTile, '大学物理').hitTestable(), findsWidgets);
      expect(find.textContaining('示例 · 大学物理'), findsNothing);
      expect(find.widgetWithText(ListTile, '私人课程').hitTestable(), findsNothing);
      expect(
        find.widgetWithText(ListTile, '个人全天事项').hitTestable(),
        findsNothing,
      );
      await tap(find.byTooltip('关闭'));

      final repository = AcademicRepository(db);
      final browsing = await repository.read();
      expect(browsing.preferences.browsingTermId, demoTermId);
      expect(AcademicContext(browsing, now).actual?.id, term.id);

      await tap(find.byKey(const ValueKey('nav-settings')));
      await tap(find.byKey(const ValueKey('settings-calendar')));
      await tap(control('calendar-settings-browse-term'));
      await tap(control('choose-term-${term.id}'));
      expect((await repository.read()).preferences.browsingTermId, term.id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('示例学期'), findsNothing);

      await tap(control('nav-calendar'));
      await tap(control('calendar-week-number'));
      await tap(control('choose-term-$demoTermId'));
      expect(find.text('示例学期'), findsOneWidget);
      final timeline = control('timetable-scroll');
      final controller = tester
          .widget<SingleChildScrollView>(timeline)
          .controller!;
      controller.jumpTo(700);
      await tester.pumpAndSettle();
      await tap(control('nav-todo'));
      await tap(control('nav-calendar'));
      expect(
        tester.widget<SingleChildScrollView>(timeline).controller!.offset,
        closeTo(700, .01),
      );

      await tap(find.byTooltip('回到今天'));
      expect((await repository.read()).preferences.browsingTermId, isNull);
      await tap(control('timeline-${civilKey(today)}'));
      expect(
        find.widgetWithText(ListTile, '私人课程').hitTestable(),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(ListTile, '个人全天事项').hitTestable(),
        findsOneWidget,
      );
      expect(find.widgetWithText(ListTile, '大学物理').hitTestable(), findsNothing);
      await tap(find.byTooltip('关闭'));

      await tap(control('nav-settings'));
      expect(find.text('一键加载示例数据'), findsNothing);
      expect(find.text('加载验收案例'), findsNothing);
      expect(find.text('一键清除示例数据'), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'month highlights an exam while keeping earlier schedules first',
    (tester) async {
      final day = civilDay(DateTime.now());
      await start(
        tester,
        const Size(360, 792),
        seed: (db) async {
          for (final (id, kind, title, hour) in [
            ('early', ItemKind.schedule, '先办事项', 8),
            ('exam', ItemKind.exam, '稍后考试', 16),
            ('due', ItemKind.todo, '晚间截止', 21),
          ]) {
            final time = DateTime(day.year, day.month, day.day, hour);
            await DriftLocalItemRepository(db).add(
              LocalItem(
                id: id,
                kind: kind,
                title: title,
                source: ItemSource.manual,
                precision: TimePrecision.minute,
                civilDate: civilKey(day),
                startsAtUtcMs: time.millisecondsSinceEpoch,
                endsAtUtcMs: time
                    .add(const Duration(hours: 1))
                    .millisecondsSinceEpoch,
                completeness: DataCompleteness.complete,
                updatedAtUtcMs: 1,
              ),
            );
          }
        },
      );
      await tester.tap(control('nav-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(control('calendar-month'));
      await tester.pumpAndSettle();
      expect(control('month-important-${civilKey(day)}'), findsOneWidget);
      final important = tester
          .widget<Text>(control('month-selected-important'))
          .data!;
      expect(important, contains('16:00 稍后考试'));
      expect(important, contains('21:00 晚间截止'));
      final schedule = find.widgetWithText(ListTile, '先办事项');
      final exam = find.widgetWithText(ListTile, '稍后考试');
      expect(
        tester.getTopLeft(schedule).dy,
        lessThan(tester.getTopLeft(exam).dy),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'schedule keeps duration when start moves across midnight',
    (tester) async {
      late StudyFlowDatabase database;
      final day = civilDay(DateTime.now());
      await start(
        tester,
        const Size(400, 780),
        seed: (db) async {
          database = db;
          await DriftLocalItemRepository(db).add(
            LocalItem(
              id: 'shift-duration',
              kind: ItemKind.schedule,
              title: '延后讨论',
              source: ItemSource.manual,
              precision: TimePrecision.minute,
              civilDate: civilKey(day),
              completeness: DataCompleteness.complete,
              startsAtUtcMs: DateTime(
                day.year,
                day.month,
                day.day,
                20,
              ).millisecondsSinceEpoch,
              endsAtUtcMs: DateTime(
                day.year,
                day.month,
                day.day,
                21,
                30,
              ).millisecondsSinceEpoch,
              updatedAtUtcMs: 1,
            ),
          );
        },
      );
      final context = tester.element(find.byType(QuickAddMenu));
      final before = (await DriftLocalItemRepository(
        database,
      ).listActive()).single;
      openItemEditor(context, ItemKind.schedule, item: before);
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始时间'));
      await tester.pumpAndSettle();
      final wheels = find.byType(CupertinoPicker);
      tester
          .widget<CupertinoPicker>(wheels.first)
          .scrollController!
          .jumpToItem(23);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '确定'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      final saved = (await DriftLocalItemRepository(
        database,
      ).listActive()).single;
      expect(
        DateTime.fromMillisecondsSinceEpoch(saved.startsAtUtcMs!).hour,
        23,
      );
      expect(DateTime.fromMillisecondsSinceEpoch(saved.endsAtUtcMs!).hour, 0);
      expect(
        saved.endsAtUtcMs! - saved.startsAtUtcMs!,
        const Duration(minutes: 90).inMilliseconds,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'academic calendar entry supports manual course and exception management',
    (tester) async {
      final today = civilDay(DateTime.now());
      await start(
        tester,
        const Size(640, 940),
        seed: (db) async {
          final repository = AcademicRepository(db);
          await repository.saveTerm(
            today.year,
            AcademicTerm(
              season: TermSeason.autumn,
              dates: DayRange(today, shiftDay(today, 27)),
              firstWeek: today,
              weekCount: 4,
            ),
          );
        },
      );
      await tester.tap(control('nav-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(control('nav-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(control('settings-calendar'));
      await tester.tap(control('settings-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('课程管理'));
      await tester.pumpAndSettle();
      expect(find.textContaining('生效课表 ·'), findsNothing);
      expect(find.text('浏览学期'), findsOneWidget);
      await tester.tap(find.text('新增课程'));
      await tester.pumpAndSettle();
      Future<void> editField(String label, String value) async {
        final field = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              (widget.decoration?.labelText == label ||
                  widget.decoration?.label?.key == ValueKey(label)),
        );
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
      }

      Future<void> save() async {
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        await tester.pumpAndSettle();
      }

      await editField('课程名称', '合成手工课程');
      await save();
      await tester.tap(find.text('合成手工课程'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();
      await editField('课程名称', '修改的课程');
      await tester.ensureVisible(find.byTooltip('选择时间方式'));
      await tester.tap(find.byTooltip('选择时间方式'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义时间'));
      await tester.pumpAndSettle();
      Future<void> pickTime(String label, {bool later = false}) async {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        if (later) {
          if (defaultTargetPlatform == TargetPlatform.android) {
            await tester.drag(
              find.byType(CupertinoPicker).first,
              const Offset(0, -75),
            );
            await tester.pumpAndSettle();
          } else {
            await tester.tap(find.text('08 时'));
            await tester.pump(const Duration(milliseconds: 330));
            await tester.pumpAndSettle();
            await tester.tap(find.text('09 时').last);
            await tester.pumpAndSettle();
          }
        }
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
      }

      await pickTime('开始时刻');
      await pickTime('结束时刻', later: true);
      await save();
      final pattern = find.textContaining('第 1–4 周');
      expect(pattern, findsOneWidget);
      await tester.tap(pattern);
      await tester.pumpAndSettle();
      await tester.tap(find.text('调整安排'));
      await tester.pumpAndSettle();
      await editField('项目或显示名称', '当天合成项目');
      await save();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(control('nav-calendar'));
      await tester.pumpAndSettle();
      expect(find.text('当天合成项目'), findsOneWidget);
      expect(control('calendar-day'), findsNothing);
      await tester.tap(control('calendar-month'));
      await tester.pumpAndSettle();
      expect(find.text('当天合成项目'), findsWidgets);
      await tester.tap(control('nav-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(control('settings-calendar'));
      await tester.tap(control('settings-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('课程管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改的课程'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除课程'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '确认'));
      await tester.pumpAndSettle();
      expect(find.text('课程已移除'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'location picker shares, searches and removes candidates across forms',
    (tester) async {
      late StudyFlowDatabase database;
      await start(
        tester,
        const Size(411, 820),
        seed: (db) async {
          database = db;
          final today = civilDay(DateTime.now());
          final academic = AcademicRepository(db);
          final term = await academic.saveTerm(
            today.year,
            AcademicTerm(
              season: TermSeason.autumn,
              dates: DayRange(today, shiftDay(today, 27)),
              firstWeek: today,
              weekCount: 4,
            ),
          );
          await academic.saveCalendarDisplay(campusName: '北区校区');
          await academic.save(
            const CourseDetails(
              name: '地点夹具课程',
              location: '合成实验楼 A101',
              campus: '北区校区',
            ),
            termId: term.id,
          );
        },
      );

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> open(String action, String name) async {
        await tap(control('quick-add'));
        await tap(find.widgetWithText(PopupMenuItem<QuickAction>, action));
        await tester.enterText(control('item-title'), name);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tap(find.byTooltip('地点候选'));
      }

      Future<void> search(String value) async {
        await tester.enterText(control('history-search'), value);
        await tester.pumpAndSettle();
      }

      await open('新建日程', '合成日程候选');
      await search('实A1');
      await tap(find.text('合成实验楼 A101'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(
        (await DriftLocalItemRepository(database).listActive()).single.location,
        '合成实验楼 A101',
      );

      await open('新建考试', '合成考试候选');
      final remove = find.byTooltip('移除候选 合成实验楼 A101');
      await tap(remove);
      await tap(find.text('取消').last);
      expect(remove, findsOneWidget);
      await tap(remove);
      await tap(find.widgetWithText(FilledButton, '移除'));
      expect(remove, findsNothing);
      await search('新教室 C201');
      await tap(find.text('使用输入值'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      final items = await DriftLocalItemRepository(database).listActive();
      expect(
        items.map((item) => item.location),
        unorderedEquals(['合成实验楼 A101', '新教室 C201']),
      );
      final history = await InputHistoryRepository(database).read();
      expect(history.search(InputKind.location, '教C2').single.text, '新教室 C201');
      expect(history.search(InputKind.location, '实A1'), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android opens each destination and exactly four quick actions',
    (tester) async {
      await start(tester, const Size(393, 810));
      expect(find.byType(FloatingNavBar), findsOneWidget);
      for (final title in ['今日日程', '近期考试']) {
        expect(find.text(title).hitTestable(), findsOneWidget);
      }
      expect(control('today-todo-header').hitTestable(), findsOneWidget);
      expect(find.text('演示数据'), findsNothing);
      for (final (destination, title) in [
        ('calendar', '非教学期／待确认'),
        ('todo', '暂无未完成待办'),
        ('academics', '暂无本地学业数据'),
      ]) {
        await tester.tap(control('nav-$destination'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
      }
      await tester.tap(control('academic-prediction'));
      await tester.pumpAndSettle();
      expect(find.text('目标规划'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(control('academic-prediction'), findsOneWidget);
      await tester.tap(control('nav-today'));
      await tester.pumpAndSettle();
      await tester.tap(control('quick-add'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        findsNWidgets(4),
      );
      for (final title in ['AI 智能录入', '新建待办', '新建日程', '新建考试']) {
        expect(find.text(title), findsOneWidget);
      }
      await tester.tap(
        find.widgetWithText(PopupMenuItem<QuickAction>, 'AI 智能录入'),
      );
      await tester.pumpAndSettle();
      expect(find.text('AI 智能录入'), findsOneWidget);
      expect(find.text('输入或粘贴通知'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'offline forms use one database and propagate edits and completion',
    (tester) async {
      await start(tester, const Size(550, 1050));
      await quickCreate(tester, '新建待办', '合成离线待办');
      await quickCreate(tester, '新建日程', '合成离线日程');
      await quickCreate(tester, '新建考试', '合成离线考试');
      expect(find.text('合成离线日程'), findsOneWidget);
      expect(find.text('合成离线待办'), findsOneWidget);
      expect(find.text('合成离线考试'), findsNWidgets(2));
      await editTitle(tester, '合成离线考试', '修改后的考试');
      expect(find.text('合成离线考试'), findsNothing);
      expect(find.text('修改后的考试'), findsNWidgets(2));

      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('合成离线待办').hitTestable(), findsNothing);
      expect(find.text('今日待办已全部完成').hitTestable(), findsOneWidget);
      await tester.tap(control('nav-todo'));
      await tester.pumpAndSettle();
      expect(control('todo-completed-group'), findsOneWidget);
      expect(find.text('合成离线待办'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(control('todo-completed-group'), findsNothing);
      expect(find.text('合成离线待办'), findsOneWidget);
      await editTitle(tester, '合成离线待办', '修改后的待办');
      expect(find.text('修改后的待办'), findsOneWidget);
      await tester.tap(control('nav-calendar'));
      await tester.pumpAndSettle();
      Future<void> openUntimed() async {
        await tester.tap(
          control('timeline-${civilKey(civilDay(DateTime.now()))}'),
        );
        await tester.pumpAndSettle();
      }

      await openUntimed();
      expect(
        find.widgetWithText(ListTile, '修改后的考试').hitTestable(),
        findsOneWidget,
      );
      await deleteItem(tester, '修改后的考试');
      await openUntimed();
      expect(find.text('修改后的考试'), findsNothing);
      await editTitle(tester, '合成离线日程', '修改后的日程');
      await openUntimed();
      expect(
        find.widgetWithText(ListTile, '修改后的日程').hitTestable(),
        findsOneWidget,
      );
      await deleteItem(tester, '修改后的日程');
      await tester.tap(control('nav-today'));
      await tester.pumpAndSettle();
      expect(find.text('修改后的考试'), findsNothing);
      expect(find.textContaining('修改后的日程'), findsNothing);
      expect(find.text('修改后的待办'), findsOneWidget);
      await deleteItem(tester, '修改后的待办');
      expect(find.text('修改后的待办'), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'Windows supports wide and narrow rails and academic subpages',
    (tester) async {
      await start(tester, const Size(1100, 730));
      expect(find.byType(DesktopNavigation), findsOneWidget);
      expect(
        tester
            .widget<DesktopNavigation>(find.byType(DesktopNavigation))
            .expanded,
        isTrue,
      );
      final schedule = tester.getCenter(find.text('今日日程'));
      final exams = tester.getCenter(find.text('近期考试'));
      expect(schedule.dx, lessThan(exams.dx));
      expect(exams.dy, closeTo(schedule.dy, 1));
      final todos = tester.getCenter(
        find.descendant(
          of: control('today-todo-header'),
          matching: find.text('待办'),
        ),
      );
      expect(todos.dx, closeTo(exams.dx, 20));
      expect(todos.dy, greaterThan(exams.dy));
      await tester.binding.setSurfaceSize(const Size(600, 700));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DesktopNavigation>(find.byType(DesktopNavigation))
            .expanded,
        isFalse,
      );
      expect(
        tester.getCenter(find.text('近期考试')).dx,
        tester.getCenter(find.text('今日日程')).dx,
      );
      await tester.tap(find.byTooltip('展开导航'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DesktopNavigation>(find.byType(DesktopNavigation))
            .expanded,
        isTrue,
      );
      for (final (name, title) in [
        ('grades', '暂无本地学业数据'),
        ('analysis', '暂无本地学业数据'),
        ('prediction', '预测 GPA'),
      ]) {
        await tester.tap(control('nav-academics'));
        await tester.pumpAndSettle();
        await tester.tap(control('academic-$name'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '${platform.name} changes and persists all appearance controls',
      (tester) async {
        final repo = await start(tester, const Size(720, 760));
        final dispatcher = tester.binding.platformDispatcher;
        dispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(dispatcher.clearPlatformBrightnessTestValue);
        await tester.pumpAndSettle();
        await tester.tap(control('nav-settings'));
        await tester.pumpAndSettle();
        await tester.tap(control('settings-appearance'));
        await tester.pumpAndSettle();
        expect(
          find.byType(DesktopNavigation),
          platform == TargetPlatform.windows ? findsOneWidget : findsNothing,
        );
        Brightness brightness() =>
            Theme.of(tester.element(find.text('外观与个性化').last)).brightness;
        expect(brightness(), Brightness.dark);
        await tester.tap(control('mode-light'));
        await tester.pumpAndSettle();
        expect(brightness(), Brightness.light);
        await tester.tap(control('mode-dark'));
        await tester.pumpAndSettle();
        expect(brightness(), Brightness.dark);
        await tester.tap(find.text('主题色'));
        await tester.pumpAndSettle();
        final confirm = find.text('确认保存');
        await tester.enterText(control('accent-hex'), '123');
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '确认保存'))
              .onPressed,
          isNull,
        );
        await tester.enterText(control('accent-hex'), '#3C806F');
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(find.text('#3C806F'), findsOneWidget);
        await tester.tap(find.widgetWithText(SwitchListTile, '玻璃效果'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(SwitchListTile, '界面动画'));
        await tester.pumpAndSettle();
        await tester.tap(control('mode-system'));
        await tester.pumpAndSettle();
        expect(repo.stored.accent, isNull);
        await tester.tap(find.text('保存设置'));
        await tester.pumpAndSettle();
        expect(
          (
            repo.stored.mode,
            repo.stored.glass,
            repo.stored.motion,
            repo.stored.accent,
          ),
          (AppearanceMode.system, false, false, 0xff3c806f),
        );
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'compact mobile with large fonts remains scrollable',
    (tester) async {
      await start(tester, const Size(320, 620));
      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('近期考试'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
