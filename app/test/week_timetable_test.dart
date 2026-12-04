import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/timetable_display.dart';
import 'package:studyflow/ui/calendar/block_outline.dart';
import 'package:studyflow/ui/calendar/week_timetable.dart';
import 'package:studyflow/ui/design/theme.dart';

final monday = DateTime.utc(2026, 11, 23);
final week = DayRange(monday, shiftDay(monday, 6));

DateTime at(int minute, {int day = 0}) =>
    DateTime(2026, 11, 23 + day, minute ~/ 60, minute % 60);

CalendarEntry timed(
  String title,
  int start,
  int end, {
  int day = 0,
  CalendarBusinessKind kind = CalendarBusinessKind.course,
  EffectiveLesson? lesson,
}) => CalendarEntry(
  key: title,
  title: title,
  kind: kind,
  days: DayRange(civilDay(at(start, day: day)), civilDay(at(end, day: day))),
  start: at(start, day: day),
  end: at(end, day: day),
  lesson: lesson,
);

Finder segment(String id, int minute, {int day = 0}) => find.byKey(
  ValueKey('segment-${civilKey(shiftDay(monday, day))}-$id-$minute'),
);
final timeline = find.byKey(const ValueKey('timetable-scroll'));

ScrollController scroll(WidgetTester tester) =>
    tester.widget<SingleChildScrollView>(timeline).controller!;

Future<void> start(
  WidgetTester tester,
  List<CalendarEntry> entries, {
  Size size = const Size(360, 792),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  int density = 63,
  TimetableDisplay display = const TimetableDisplay(),
  ValueChanged<CalendarEntry>? open,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: studyFlowTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: WeekTimetable(
          range: week,
          selected: monday,
          now: at(630),
          density: density,
          display: display,
          periods: const {1: LessonTime.clock(505, 550)},
          entries: entries,
          labelsOn: (_) => const [],
          tint: (_, _) => Colors.indigo,
          summary: (entry) => entry.kind.name,
          open: open ?? (_) {},
          select: (_) {},
          step: (_) {},
          topMinute: null,
          onTopMinute: (_) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'course card keeps room text and prioritizes metadata by height',
    (tester) async {
      const title = '合成课程完整名称用于验证很长的课程标题超过两行时省略';
      const room = '示例教学楼西区三号楼 示例X3-202';
      const teacher = '示例课程教师长名称';
      final lesson = EffectiveLesson(
        courseId: 'course',
        patternId: 'pattern',
        termId: 'term',
        key: 'lesson',
        origin: monday,
        date: monday,
        name: title,
        time: const LessonTime.clock(510, 650),
        source: ItemSource.official,
        location: room,
        teacher: teacher,
        credits: 2.5,
      );
      CalendarEntry? opened;
      const examTitle = '很长的合成考试名称可多行显示';
      await start(
        tester,
        [
          timed(title, 510, 650, lesson: lesson),
          timed(examTitle, 520, 620, day: 1, kind: CalendarBusinessKind.exam),
        ],
        size: const Size(1000, 792),
        open: (entry) => opened = entry,
      );
      final card = segment(title, 510);
      Text line(String value) => tester.widget<Text>(find.text(value));
      expect(line(title).maxLines, 2);
      expect(line(room).maxLines, lessThanOrEqualTo(2));
      expect(line(teacher).maxLines, 1);
      expect(line('2.5学分').maxLines, 1);
      expect(
        tester.getBottomLeft(find.text('2.5学分')).dy,
        lessThanOrEqualTo(tester.getBottomLeft(card).dy),
      );
      expect(
        tester.getTopLeft(find.text(room)).dy,
        greaterThan(tester.getTopLeft(find.text(title)).dy),
      );
      expect(line(examTitle).maxLines, lessThanOrEqualTo(2));
      await tester.tap(card);
      expect(opened?.lesson?.location, room);
      expect(tester.takeException(), isNull);

      await start(
        tester,
        [timed(title, 510, 650, lesson: lesson)],
        size: const Size(1000, 792),
        display: const TimetableDisplay(showCredits: false),
      );
      expect(find.text('2.5学分'), findsNothing);
      await start(
        tester,
        [timed(title, 510, 650, lesson: lesson)],
        size: const Size(1000, 792),
        display: const TimetableDisplay(
          showTeacher: false,
          fontSize: TimetableFontSize.larger,
        ),
      );
      expect(find.text(teacher), findsNothing);
      expect(find.text('2.5学分'), findsOneWidget);
      await start(
        tester,
        [timed(title, 510, 564, lesson: lesson)],
        size: const Size(320, 640),
        textScale: 1.45,
      );
      expect(line(title).maxLines, lessThanOrEqualTo(2));
      expect(find.text(teacher), findsNothing);
      expect(find.text('-202'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('360dp two-way full-width recovery and disjoint tap targets', (
    tester,
  ) async {
    CalendarEntry? opened;
    await start(tester, [
      timed('Alpha', 510, 660),
      timed('Beta', 540, 610),
      timed('Solo', 510, 575, day: 1),
    ], open: (entry) => opened = entry);

    final aFull = tester.getRect(segment('Alpha', 510));
    final aHalf = tester.getRect(segment('Alpha', 540));
    final bHalf = tester.getRect(segment('Beta', 540));
    final aAfter = tester.getRect(segment('Alpha', 610));
    expect(aFull.width, closeTo((360 - 36) / 7 - 2, .01));
    expect(aAfter.width, closeTo(aFull.width, .01));
    expect(aHalf.width, closeTo(aFull.width / 2, .01));
    expect(bHalf.width, closeTo(aHalf.width, .01));
    expect(aHalf.overlaps(bHalf), isFalse);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is BlockOutlinePainter,
      ),
      findsNWidgets(3),
    );
    await tester.tap(segment('Beta', 540));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ListTile, 'Alpha').hitTestable(),
      findsOneWidget,
    );
    expect(find.widgetWithText(ListTile, 'Beta').hitTestable(), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Solo').hitTestable(), findsNothing);
    expect(opened, isNull);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(segment('Solo', 510, day: 1));
    expect(opened?.title, 'Solo');
  });

  testWidgets('320dp large dark text summarizes only the crowded interval', (
    tester,
  ) async {
    await start(
      tester,
      [
        timed('大学物理实验', 505, 740),
        timed('材料科学导论', 550, 655),
        timed('程序设计实验', 570, 680),
        timed('工程训练实习', 580, 650),
      ],
      size: const Size(320, 640),
      brightness: Brightness.dark,
      textScale: 1.45,
    );
    final summary = find.byKey(const ValueKey('stack-2026-11-23-580'));
    expect(summary.hitTestable(), findsOneWidget);
    expect(find.text('冲突'), findsNothing);
    expect(find.text('4 项冲突'), findsNothing);
    expect(segment('大学物理实验', 680), findsOneWidget);
    await tester.tap(summary);
    await tester.pumpAndSettle();
    for (final title in ['大学物理实验', '材料科学导论', '程序设计实验', '工程训练实习']) {
      expect(
        find.widgetWithText(ListTile, title).hitTestable(),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('midnight stays in its column and 06:00 splits a display day', (
    tester,
  ) async {
    final early = timed('Sunday early', 310, 350, day: 6);
    final midnight = timed('Night', 1380, 1500);
    final crossWeek = timed('Cross-week', 1717, 1845, day: 6);
    final startsAtBoundary = timed('Monday start', 1800, 1830, day: 6);
    final mondayEarly = timed('Monday early', 125, 140);
    await start(tester, [
      early,
      midnight,
      crossWeek,
      startsAtBoundary,
      mondayEarly,
    ]);
    final position = scroll(tester).position;
    final bottom = 1440 * 1.05 + 16 - position.viewportDimension;
    expect(position.pixels, closeTo(bottom, .01));
    expect(segment('Night', 1380).hitTestable(), findsOneWidget);
    expect(segment('Night', 1440, day: 1), findsNothing);
    expect(tester.getSize(segment('Night', 1380)).height, closeTo(124, .01));
    expect(segment('Sunday early', 1750, day: 5), findsOneWidget);
    expect(segment('Sunday early', 1750, day: 6), findsNothing);
    expect(segment('Monday early', 1565), findsNothing);
    expect(segment('Monday start', 1800, day: 6), findsNothing);
    scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.drag(timeline, const Offset(0, -1800));
    await tester.pumpAndSettle();
    expect(segment('Cross-week', 1717, day: 6).hitTestable(), findsOneWidget);
    expect(
      tester.getSize(segment('Cross-week', 1717, day: 6)).height,
      closeTo((1800 - 1717) * 1.05 - 2, .01),
    );
    expect(find.text('06:00').hitTestable(), findsOneWidget);
    expect(position.pixels, closeTo(bottom, .01));
    expect(position.maxScrollExtent, closeTo(bottom, .01));
    final lastTick = find.byKey(const ValueKey('week-tick-2026-11-23-1800'));
    expect(
      tester.getBottomLeft(timeline).dy - tester.getTopLeft(lastTick).dy,
      closeTo(16, .01),
    );
  });

  testWidgets('a continuation at 06:00 determines the topmost anchor', (
    tester,
  ) async {
    await start(tester, [
      timed('Continuation', 320, 401),
      timed('Later', 432, 478, day: 2),
    ]);
    expect(scroll(tester).offset, 0);
    expect(segment('Continuation', 360).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'deadline overlays visually without stealing course hits or width',
    (tester) async {
      final course = timed('Course', 510, 630);
      final deadline = CalendarEntry(
        key: 'deadline',
        kind: CalendarBusinessKind.todo,
        title: 'Submit',
        start: at(570),
        days: DayRange(monday, monday),
      );
      await start(tester, [course]);
      final initial = tester.getRect(segment('Course', 510));
      CalendarEntry? opened;
      await start(tester, [course, deadline], open: (entry) => opened = entry);
      expect(tester.getRect(segment('Course', 510)), initial);
      final marker = find.byKey(const ValueKey('deadline-2026-11-23-570'));
      expect(marker, findsOneWidget);
      expect(
        tester.getCenter(marker).dy - tester.getTopLeft(timeline).dy,
        closeTo((570 - 510) * 1.05, .01),
      );
      await tester.tapAt(tester.getCenter(marker) - const Offset(1, 0));
      expect(opened, course);
      await tester.tap(find.byKey(const ValueKey('timeline-2026-11-23')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Submit').hitTestable());
      expect(opened, deadline);
    },
  );

  testWidgets('changing density and font preserves the top wall-clock minute', (
    tester,
  ) async {
    await start(tester, [
      timed('Course', 620, 710),
    ], size: const Size(360, 630));
    scroll(tester).jumpTo((585 - 360) * 1.05);
    await tester.pumpAndSettle();
    await start(
      tester,
      [timed('Course', 620, 710)],
      size: const Size(360, 630),
      density: 48,
      textScale: 1.45,
    );
    expect(scroll(tester).offset, closeTo((585 - 360) * .8, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'initial anchor follows visible timed items and survives a data refresh',
    (tester) async {
      final evening = timed(
        'Evening exam',
        1280,
        1370,
        day: 2,
        kind: CalendarBusinessKind.exam,
      );
      final morning = timed(
        'Independent schedule',
        443,
        490,
        day: 6,
        kind: CalendarBusinessKind.schedule,
      );
      final undated = CalendarEntry(
        key: 'all-day',
        kind: CalendarBusinessKind.schedule,
        title: 'All day',
        days: DayRange(monday, monday),
        allDay: true,
        start: at(350),
      );
      await start(tester, [evening, undated], size: const Size(360, 610));
      expect(scroll(tester).offset, closeTo((1280 - 360) * 1.05, .01));
      expect(
        tester.getTopLeft(segment('Evening exam', 1280, day: 2)).dy,
        closeTo(tester.getTopLeft(timeline).dy + 1, .01),
      );
      scroll(tester).jumpTo(800);
      await tester.pumpAndSettle();
      await start(tester, [
        morning,
        evening,
        undated,
      ], size: const Size(360, 610));
      expect(scroll(tester).offset, 800);
      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, [morning, evening, undated]);
      expect(scroll(tester).offset, closeTo((443 - 360) * 1.05, .01));
    },
  );

  testWidgets(
    'blank week uses the first bell and the grid renders 49 half-hour ticks',
    (tester) async {
      await start(tester, []);
      expect(scroll(tester).offset, closeTo((505 - 360) * 1.05, .01));
      final lines = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'week-tick-2026-11-23-',
            ),
      );
      expect(lines, findsNWidgets(49));
      for (var minute = 390; minute <= 1800; minute += 30) {
        final line = find.byKey(ValueKey('week-tick-2026-11-23-$minute'));
        final previous = find.byKey(
          ValueKey('week-tick-2026-11-23-${minute - 30}'),
        );
        expect(
          tester.getTopLeft(line).dy - tester.getTopLeft(previous).dy,
          closeTo(31.5, .01),
        );
      }
      Color colorAt(int minute) => tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(ValueKey('week-tick-2026-11-23-$minute')),
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      expect(colorAt(390).a, lessThan(colorAt(360).a));
      expect(find.text('06:00'), findsNWidgets(2));
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('06:30'), findsNothing);
      expect(find.text('1 节'), findsOneWidget);
    },
  );

  test('outline has one contour and excludes the adjacent lane', () {
    final path = steppedBlockPath(const [
      Rect.fromLTWH(0, 0, 44, 52),
      Rect.fromLTWH(0, 52, 22, 42),
      Rect.fromLTWH(0, 94, 44, 56),
    ]);
    expect(path.computeMetrics(), hasLength(1));
    expect(path.computeMetrics().single.isClosed, isTrue);
    expect(path.contains(const Offset(39, 20)), isTrue);
    expect(path.contains(const Offset(39, 60)), isFalse);
    expect(path.contains(const Offset(39, 112)), isTrue);
  });
}
