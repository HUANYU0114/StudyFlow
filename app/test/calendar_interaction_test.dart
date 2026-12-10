import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/app/studyflow_app.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/festivals.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/ui/design/theme.dart';
import 'package:studyflow/ui/pages/calendar_page.dart';
import 'package:studyflow/ui/pages/academic_page.dart';
import 'package:studyflow/ui/navigation/destinations.dart';
import 'package:studyflow/ui/navigation/navigation_widgets.dart';

void main() {
  test('Qingming uses the published local day', () {
    expect(festivalsOn(DateTime(2026, 4, 5)), contains('清明节'));
    expect(festivalsOn(DateTime(2026, 4, 4)), isNot(contains('清明节')));
    expect(festivalsOn(DateTime(2024, 4, 4)), contains('清明节'));
  });

  testWidgets(
    'confirming the campus places a previously imported 7–8 period group',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 810));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(database.close);
      final repository = AcademicRepository(database);
      final friday = academicDay('2026-11-27');
      final first = academicDay('2026-08-31');
      final term = await repository.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(first, academicDay('2027-01-17')),
          firstWeek: first,
          weekCount: 20,
        ),
        select: true,
      );
      const title = '模拟电子技术基础 I';
      await repository.refreshOfficial(term.id, [
        (
          sourceId: 'fixture-official-course',
          details: const CourseDetails(name: title),
          patterns: [
            (
              sourceId: 'fixture-official-pattern',
              pattern: CoursePattern(
                weekday: DateTime.friday,
                weeks: TeachingWeeks(9, 16),
                time: const LessonTime.periods(7, 8),
                location: '合成教学楼 106',
              ),
            ),
          ],
        ),
      ], complete: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: studyFlowTheme(Brightness.light),
            home: Scaffold(
              body: UnifiedCalendarPage(
                now: DateTime(2026, 11, 27, 10),
                initial: friday,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        if (finder.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
        }
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('timeline-2026-11-27')));
      await tap(find.widgetWithText(ListTile, title));
      expect(find.textContaining('长安校区', findRichText: true), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, '确认上课校区'));
      expect(find.text('教务地点 合成教学楼 106'), findsOneWidget);
      await tap(find.text('请选择实际校区').hitTestable());
      await tap(find.text('长安校区').last);
      expect(find.text('2026-11-27 · 14:00–15:40'), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, '保存'));

      final snapshot = await repository.read();
      expect(snapshot.of<CoursePattern>().single.data.campus, isNull);
      final entries = CalendarQuery(
        snapshot,
        [],
      ).query(DayRange(friday, academicDay('2026-12-04')));
      expect(entries.map((entry) => entry.start), [
        DateTime(2026, 11, 27, 14),
        DateTime(2026, 12, 4, 14),
      ]);

      await repository.save(
        CampusBells(
          campus: changAnCampus,
          dates: term.data.dates,
          periods: {7: const LessonTime.clock(845, 890)},
        ),
        termId: term.id,
      );
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('timeline-2026-11-27')));
      await tap(find.widgetWithText(ListTile, title));
      expect(
        find.textContaining('适用作息缺少所需节次', findRichText: true),
        findsOneWidget,
      );
      await tap(find.widgetWithText(TextButton, '配置作息'));
      expect(find.text('编辑作息'), findsOneWidget);
      expect(find.text('第 7 节开始'), findsOneWidget);
      expect(find.text('第 8 节开始'), findsOneWidget);
      expect(find.text('14:05'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'record, adjust and browse a full week at phone width',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 810));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      final repo = AcademicRepository(db);
      final november = academicDay('2026-11-27');
      final term = await repo.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: DayRange(academicDay('2026-08-31'), academicDay('2027-01-17')),
          firstWeek: academicDay('2026-08-31'),
          weekCount: 20,
        ),
      );
      await repo.saveCalendarDisplay(
        campusName: '示例校区',
        referenceCampus: '示例校区',
      );
      await repo.save(
        CampusBells(
          campus: '示例校区',
          dates: term.data.dates,
          periods: {
            1: const LessonTime.clock(510, 555),
            2: const LessonTime.clock(565, 610),
            3: const LessonTime.clock(630, 675),
          },
        ),
        termId: term.id,
      );
      await DriftLocalItemRepository(db).add(
        LocalItem(
          id: 'fixture-conflict',
          kind: ItemKind.schedule,
          title: '合成冲突日程',
          source: ItemSource.manual,
          precision: TimePrecision.minute,
          civilDate: '2026-11-23',
          startsAtUtcMs: DateTime(2026, 11, 23, 8, 30).millisecondsSinceEpoch,
          endsAtUtcMs: DateTime(2026, 11, 23, 9, 15).millisecondsSinceEpoch,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
        ),
      );
      await DriftLocalItemRepository(db).add(
        const LocalItem(
          id: 'fixture-untimed',
          kind: ItemKind.schedule,
          title: '合成全天事项',
          source: ItemSource.manual,
          precision: TimePrecision.date,
          civilDate: '2026-11-23',
          allDay: true,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
        ),
      );
      final calendar = GlobalKey<UnifiedCalendarPageState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: studyFlowTheme(Brightness.light),
            home: Scaffold(
              floatingActionButton: QuickAddMenu(
                includeCourse: true,
                onSelect: (action) {
                  if (action == QuickAction.course) {
                    calendar.currentState!.createCourse();
                  }
                },
              ),
              body: UnifiedCalendarPage(
                key: calendar,
                now: DateTime(2026, 11, 27, 10),
                initial: november,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> field(String label, String text, {bool last = false}) async {
        final fields = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              (widget.decoration?.labelText == label ||
                  widget.decoration?.label?.key == ValueKey(label)),
        );
        final input = last ? fields.last : fields.first;
        await tester.ensureVisible(input);
        await tester.enterText(input, text);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
      }

      void wheel(int index, int item) {
        final picker = tester.widget<CupertinoPicker>(
          find.byType(CupertinoPicker).at(index),
        );
        picker.scrollController!.jumpToItem(item);
      }

      Future<void> time(String label, int hour, int minute) async {
        await tap(find.text(label).last);
        wheel(0, hour);
        wheel(1, minute);
        await tester.pumpAndSettle();
        await tap(find.widgetWithText(TextButton, '确定'));
      }

      final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar).first);
      expect(
        scrollbar.controller!.offset,
        closeTo((510 - 360) * 63 / 60, 0.01),
      );
      final today = find.byKey(
        const ValueKey('timeline-background-2026-11-27'),
      );
      final header = find.byKey(
        const ValueKey('week-header-background-2026-11-27'),
      );
      final untimed = find.byKey(
        const ValueKey('week-untimed-background-2026-11-27'),
      );
      final yesterday = find.byKey(
        const ValueKey('timeline-background-2026-11-26'),
      );
      final theme = Theme.of(
        tester.element(today),
      ).extension<FlowTheme>()!.colors;
      expect(
        (tester.widget<DecoratedBox>(today).decoration as BoxDecoration).color,
        theme.today,
      );
      expect(
        (tester.widget<DecoratedBox>(yesterday).decoration as BoxDecoration)
            .color,
        isNull,
      );
      expect(tester.widget<ColoredBox>(header).color, theme.today);
      expect(tester.widget<ColoredBox>(untimed).color, theme.today);
      expect(
        tester.getRect(header).left,
        closeTo(tester.getRect(today).left, .01),
      );
      expect(
        tester.getRect(untimed).left,
        closeTo(tester.getRect(today).left, .01),
      );
      expect(tester.getRect(header).bottom, tester.getRect(untimed).top);
      await tap(find.byKey(const ValueKey('timeline-2026-11-23')));
      expect(find.text('2026-11-23 当天事项'), findsOneWidget);
      expect(find.textContaining('08:30–09:15'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.byKey(const ValueKey('calendar-month')));
      await tap(find.byKey(const ValueKey('month-2026-11-26')));
      final monthToday = tester.widget<Container>(
        find.byKey(const ValueKey('month-background-2026-11-27')),
      );
      final selectedDay = tester.widget<Container>(
        find.byKey(const ValueKey('month-background-2026-11-26')),
      );
      expect((monthToday.decoration as BoxDecoration).color, theme.today);
      expect(monthToday.foregroundDecoration, isNull);
      expect(selectedDay.foregroundDecoration, isNotNull);
      await tap(find.byKey(const ValueKey('calendar-week')));

      for (final date in DayRange(
        academicDay('2026-11-23'),
        academicDay('2026-11-29'),
      ).days) {
        expect(
          find.byKey(ValueKey('timeline-${civilKey(date)}')).hitTestable(),
          findsOneWidget,
        );
      }
      expect(find.textContaining('第 13 周'), findsOneWidget);
      await tap(find.byTooltip('快速新增'));
      await tap(find.text('添加课程'));
      await field('课程名称', '合成编程实验');
      await tap(find.text('长安校区'));
      await tap(find.text('示例校区').last);
      await tap(find.text('教学周'));
      await tap(find.text('清除'));
      await tap(find.text('13'));
      await tap(find.text('14'));
      await tap(find.widgetWithText(FilledButton, '确定'));
      await tap(find.text('星期与节次'));
      expect(find.byType(CupertinoPicker), findsNWidgets(3));
      wheel(0, 0);
      wheel(2, 1);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, '确定'));
      await field('上课地点', '北区 A101');
      await field('授课教师', '讲师甲');
      await tap(find.byTooltip('安排 1 高级设置'));
      await field('安排备注', '合成安排备注');
      await tap(find.byTooltip('安排 1 高级设置'));
      await tap(find.text('新增上课安排'));
      await tap(find.text('星期与节次').last);
      wheel(0, 2);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, '确定'));
      await tap(find.byTooltip('选择时间方式').last);
      await tap(find.text('自定义时间'));
      await time('开始时刻', 10, 30);
      await time('结束时刻', 12, 10);
      await field('上课地点', '北区 B202', last: true);
      await tap(find.byTooltip('安排 2 高级设置'));
      await tap(find.text('沿用课程校区'));
      await tap(find.text('友谊校区').last);
      await tap(find.widgetWithText(FilledButton, '保存'));

      var snapshot = await repo.read();
      final course = snapshot.of<CourseDetails>().single;
      expect(snapshot.of<CoursePattern>(parentId: course.id), hasLength(2));
      List<EffectiveLesson> week(AcademicSnapshot data, String date) {
        final day = academicDay(date);
        return CourseProjection(
          data,
        ).query(DayRange(day, shiftDay(day, 6)), courseId: course.id);
      }

      final saved = week(snapshot, '2026-11-23');
      expect(saved.map((lesson) => lesson.date.weekday), [1, 3]);
      expect(saved.first.start, DateTime(2026, 11, 23, 8, 30));
      expect(saved.last.start, DateTime(2026, 11, 25, 10, 30));
      expect(saved.last.end, DateTime(2026, 11, 25, 12, 10));
      expect(saved.first.end, DateTime(2026, 11, 23, 10, 10));
      expect(saved.first.location, '北区 A101');
      expect(
        snapshot
            .of<CoursePattern>(parentId: course.id)
            .any((r) => r.data.notes == '合成安排备注'),
        isTrue,
      );
      expect(
        snapshot
            .of<CoursePattern>(parentId: course.id)
            .where((record) => record.data.campus != null)
            .map((record) => record.data.campus),
        [friendshipCampus],
      );
      await tester.binding.setSurfaceSize(const Size(320, 810));
      await tester.pumpAndSettle();
      await tap(find.byTooltip('2 项时间冲突').first);
      expect(find.textContaining('时间冲突').hitTestable(), findsWidgets);
      expect(find.text('合成冲突日程').hitTestable(), findsOneWidget);
      expect(find.text('合成编程实验').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.binding.setSurfaceSize(const Size(393, 810));
      await tester.pumpAndSettle();
      final monday = find.byKey(
        ValueKey('segment-2026-11-23-${saved.first.key}-510'),
      );
      final conflict = find.byKey(
        ValueKey(
          'segment-2026-11-23-fixture-conflict/${DateTime(2026, 11, 23, 8, 30).millisecondsSinceEpoch}-510',
        ),
      );
      final wednesday = find.byKey(
        ValueKey('segment-2026-11-25-${saved.last.key}-630'),
      );
      expect(
        tester.getTopLeft(wednesday).dy - tester.getTopLeft(monday).dy,
        closeTo(120 * 63 / 60, 1),
      );
      expect(
        tester.getRect(monday).overlaps(tester.getRect(conflict)),
        isFalse,
      );
      await tap(conflict);
      expect(find.textContaining('时间冲突').hitTestable(), findsWidgets);
      await tap(find.widgetWithText(ListTile, '合成冲突日程').hitTestable());
      expect(find.text('编辑日程'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(monday);
      await tap(find.widgetWithText(ListTile, '合成编程实验').hitTestable());
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.textContaining('合成安排备注', findRichText: true), findsOneWidget);
      expect(find.textContaining('讲师甲', findRichText: true), findsOneWidget);
      await tap(find.text('调整安排'));
      expect(find.text('仅本次'), findsWidgets);
      await field('地点', '临时教室');
      await tap(find.widgetWithText(FilledButton, '保存'));
      snapshot = await repo.read();
      expect(week(snapshot, '2026-11-23').first.location, '临时教室');
      expect(week(snapshot, '2026-11-30').first.location, '北区 A101');

      await tap(monday);
      await tap(find.widgetWithText(ListTile, '合成编程实验').hitTestable());
      await tap(find.text('停课'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(
        week(
          await repo.read(),
          '2026-11-23',
        ).map((lesson) => lesson.date.weekday),
        [3],
      );
      await tap(find.byKey(const ValueKey('timeline-2026-11-23')));
      await tap(find.widgetWithText(ListTile, '停课 · 合成编程实验').hitTestable());
      await tap(find.text('恢复原安排'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(week(await repo.read(), '2026-11-23').first.location, '北区 A101');

      await tester.drag(
        find.byKey(const ValueKey('timeline-2026-11-27')),
        const Offset(-260, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timeline-2026-12-04')), findsOneWidget);
      final timeline = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.controller?.keepScrollOffset == false,
      );
      await tester.drag(timeline, const Offset(0, -120));
      await tester.pumpAndSettle();
      final scrolled = tester
          .widget<SingleChildScrollView>(timeline)
          .controller!
          .offset;
      await tap(find.byKey(const ValueKey('calendar-month')));
      final cell = find.byKey(const ValueKey('month-2026-12-02'));
      expect(
        find.descendant(of: cell, matching: find.text('合成编程实验')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: cell,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon && widget.key.toString().contains('month-dot-'),
          ),
        ),
        findsWidgets,
      );
      await tap(cell);
      expect(find.text('合成编程实验'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('month-2026-12-01')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('month-2026-12-31')).hitTestable(),
        findsOneWidget,
      );
      final december = find.byKey(const ValueKey('month-2026-12-04'));
      final beforeDrag = tester.getTopLeft(december).dx;
      final drag = await tester.startGesture(tester.getCenter(december));
      await drag.moveBy(const Offset(-25, 0));
      await drag.moveBy(const Offset(-110, 0));
      await tester.pump();
      expect(tester.getTopLeft(december).dx, lessThan(beforeDrag - 70));
      expect(find.byKey(const ValueKey('month-2027-01-02')), findsWidgets);
      await drag.moveBy(const Offset(-130, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('2027年1月'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('month-2027-01-04')),
        const Offset(240, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2026年12月'), findsOneWidget);
      expect(find.byTooltip('后一月'), findsOneWidget);
      final next = find.byTooltip('后一月');
      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('2027年2月'), findsOneWidget);
      await tap(find.byTooltip('前一月'));
      await tap(find.byTooltip('前一月'));
      expect(find.text('2026年12月'), findsOneWidget);
      await tap(find.byKey(const ValueKey('month-2026-12-04')));
      await tap(find.byKey(const ValueKey('calendar-week')));
      expect(
        tester.widget<SingleChildScrollView>(timeline).controller!.offset,
        closeTo(scrolled, 1),
      );

      expect(
        find.byKey(const ValueKey('timeline-2026-12-04')).hitTestable(),
        findsOneWidget,
      );

      unawaited(
        Navigator.of(calendar.currentContext!).push<void>(
          MaterialPageRoute(
            builder: (_) => CalendarSettingsPage(
              date: november,
              now: DateTime(2026, 11, 27),
              termId: term.id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(find.textContaining('首教学周 2026-08-31'));
      await tap(find.text('开始日期').first);
      await tap(find.text('2026 年'));
      await tap(
        find.descendant(
          of: find.byType(YearPicker),
          matching: find.textContaining('2025'),
        ),
      );
      await tap(find.text('8 月'));
      await tap(find.text('9 月'));
      await tap(find.byKey(const ValueKey('pick-2025-09-01')));
      await tap(find.widgetWithText(FilledButton, '确定'));
      expect(find.text('2025-09-01'), findsOneWidget);
      // Leave the original term intact, then reselect its reference first week.
      await tap(find.text('开始日期').first);
      await tap(find.text('2025 年'));
      await tap(
        find.descendant(
          of: find.byType(YearPicker),
          matching: find.textContaining('2026'),
        ),
      );
      await tap(find.text('9 月'));
      await tap(find.text('8 月'));
      await tap(find.byKey(const ValueKey('pick-2026-08-31')));
      await tap(find.widgetWithText(FilledButton, '确定'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(
        (await repo.read()).read<AcademicTerm>(term.id)!.data.weekOf(november),
        13,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'settings applies changes and personal dates rank after holidays',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      final repository = AcademicRepository(db);
      final day = academicDay('2027-02-06');
      final privateDates = DriftLocalItemRepository(db);
      await privateDates.add(
        const LocalItem(
          id: 'fixture-month-exam',
          kind: ItemKind.exam,
          title: '合成考核',
          source: ItemSource.manual,
          precision: TimePrecision.date,
          civilDate: '2027-02-06',
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: studyFlowTheme(Brightness.light),
            home: StudyFlowApp(clock: () => DateTime(2027, 2, 6, 9)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('nav-calendar')));
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '今天'))
            .onPressed,
        isNull,
      );
      await tap(find.byKey(const ValueKey('nav-settings')));
      await tap(find.byKey(const ValueKey('settings-calendar')));
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, '生效课表（只读）'))
            .onTap,
        isNull,
      );
      await tap(find.widgetWithText(ListTile, '课表显示'));
      await tap(find.widgetWithText(ListTile, '课表布局与背景'));
      await tap(find.byType(DropdownButton<String>).first);
      await tap(find.text('月历').last);
      await tap(find.widgetWithText(SwitchListTile, '记忆上次视图'));
      final density = find.byType(Slider).first;
      await tester.ensureVisible(density);
      await tester.drag(density, const Offset(24, 0));
      await tester.pumpAndSettle();
      final changed = tester.widget<Slider>(density).value;
      expect(changed, isNot(52));
      await tap(find.widgetWithText(FilledButton, '保存'));
      await tap(find.widgetWithText(ListTile, '课表布局与背景'));
      expect(tester.widget<Slider>(density).value, changed);
      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byType(DropdownButton<String>).first,
            )
            .value,
        'month',
      );
      await tap(find.text('取消'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.widgetWithText(ListTile, '个人纪念日'));
      await tap(find.byTooltip('新增纪念日'));
      await tester.enterText(find.byType(TextField).first, '合成纪念日');
      await tap(find.text('仅一次'));
      await tap(find.text('每年').last);
      await tap(find.widgetWithText(FilledButton, '保存'));
      final mark = (await repository.read()).of<CalendarMark>().single;
      expect(mark.data.occursOn(day), isTrue);
      expect(mark.data.repeatsYearly, isTrue);
      expect(mark.termId, isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.byKey(const ValueKey('nav-calendar')));
      final cell = find.byKey(const ValueKey('month-2027-02-06'));
      expect(
        find.descendant(of: cell, matching: find.text('春节')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cell, matching: find.text('合成纪念日')),
        findsNothing,
      );
      expect(find.widgetWithText(ListTile, '合成纪念日'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('合成考核'),
          matching: find.byWidgetPredicate(
            (widget) => widget is ListTile && widget.onTap != null,
          ),
        ),
        findsOneWidget,
      );

      await tap(find.byKey(const ValueKey('nav-settings')));
      await tap(find.byKey(const ValueKey('settings-calendar')));
      await tap(find.widgetWithText(ListTile, '个人纪念日'));
      await tap(find.widgetWithText(ListTile, '合成纪念日'));
      await tester.enterText(find.byType(TextField).first, '更新纪念日');
      await tap(find.widgetWithText(FilledButton, '保存'));
      expect(
        (await repository.read()).of<CalendarMark>().single.data.name,
        '更新纪念日',
      );
      await tap(find.byTooltip('删除纪念日'));
      await tap(find.widgetWithText(FilledButton, '确认'));
      expect((await repository.read()).of<CalendarMark>(), isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
