import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/app/studyflow_app.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/ui/pages/today_page.dart';

import 'today_projection_test.dart' show at, item;

Finder control(String id) => find.byKey(ValueKey(id));

Future<DriftLocalItemRepository> openToday(
  WidgetTester tester,
  List<LocalItem> items,
  DateTime Function() now, {
  Size size = const Size(390, 820),
  double textScale = 1,
  bool reduceMotion = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(() async {
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.binding.setSurfaceSize(null);
  });
  final db = StudyFlowDatabase(
    DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ),
  );
  addTearDown(db.close);
  final repo = DriftLocalItemRepository(db);
  for (final entry in items) {
    await repo.add(entry);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: StudyFlowApp(clock: now),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

final page = control('today-page-scroll');

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Finder checkbox(String title) => find.descendant(
  of: find.widgetWithText(ListTile, title),
  matching: find.byType(Checkbox),
);

void main() {
  testWidgets(
    'lower exam rows stay reachable inside the compact panel',
    (tester) async {
      const roomy = Size(390, 1140);
      await openToday(
        tester,
        [
          for (var i = 0; i < 9; i++)
            item('验收考试 $i', ItemKind.exam, at(28 + i)),
        ],
        () => at(27, 10),
        size: roomy,
      );
      final third = find.widgetWithText(ListTile, '验收考试 2');
      await tester.binding.setSurfaceSize(const Size(390, 620));
      await tester.pumpAndSettle();
      expect(find.text('验收考试 1').hitTestable(), findsOneWidget);
      await reveal(tester, third);
      expect(third.hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'the outer page and agenda scroll keep long rows reachable',
    (tester) async {
      final now = at(27, 10);
      final repo = await openToday(
        tester,
        [
          for (var i = 0; i < 14; i++) ...[
            item('待考 $i', ItemKind.exam, at(28 + i)),
            item(
              '长标题日程 $i · 准备项目复盘并核查所有实验成果',
              ItemKind.schedule,
              at(27),
              start: at(27, 11, i),
              end: at(27, 13, i),
            ),
            item('待办 $i', ItemKind.todo, at(27)),
          ],
        ],
        () => now,
        size: const Size(320, 660),
        textScale: 1.65,
      );
      final today = find.byType(TodayPage);
      final scrolls = find.descendant(
        of: today,
        matching: find.byType(Scrollable),
      );
      expect(scrolls, findsNWidgets(4));
      final date = find.text('2026年11月27日').first;
      expect(
        tester.getBottomLeft(date).dy,
        lessThanOrEqualTo(tester.getTopLeft(page).dy),
      );
      expect(find.text('回到今天'), findsNothing);
      expect(find.text('考试详情'), findsNothing);
      expect(find.text('历史事项'), findsNothing);
      final headers = [
        'exam',
        'agenda',
        'todo',
      ].map((name) => control('today-$name-header')).toList();
      expect(
        tester.getTopLeft(headers[0]).dy,
        lessThan(tester.getTopLeft(headers[1]).dy),
      );
      expect(
        tester.getTopLeft(headers[1]).dy,
        lessThan(tester.getTopLeft(headers[2]).dy),
      );
      expect(find.text('待考 13'), findsOneWidget);
      final title = find.text('长标题日程 13 · 准备项目复盘并核查所有实验成果');
      expect(tester.widget<Text>(title).maxLines, isNull);
      expect(tester.getSize(title).height, greaterThan(40));
      final last = find.text('待办 13');
      await reveal(tester, control('today-todo-header'));
      await reveal(tester, last);
      expect(last.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(last).dy,
        lessThan(tester.getBottomLeft(page).dy),
      );
      expect((await repo.listActive()).length, 42);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('short empty home starts at top and leaves excess space below', (
    tester,
  ) async {
    await openToday(tester, [], () => at(27, 10), size: const Size(900, 900));
    final date = find.text('2026年11月27日').first;
    final todo = control('today-todo-empty');
    expect(
      tester.getBottomLeft(date).dy,
      lessThanOrEqualTo(tester.getTopLeft(page).dy),
    );
    expect(
      tester.getBottomLeft(page).dy - tester.getBottomLeft(todo).dy,
      greaterThan(150),
    );
    expect(find.text('今日暂无日程'), findsOneWidget);
    expect(find.text('暂无待办'), findsOneWidget);
  });

  testWidgets('the continuous agenda follows now and supports manual review', (
    tester,
  ) async {
    var now = at(27, 10);
    await openToday(tester, [
      for (var i = 0; i < 12; i++)
        item(
          '日程 $i',
          ItemKind.schedule,
          at(27),
          start: at(27, 6 + i),
          end: at(27, 6 + i, 40),
        ),
    ], () => now);
    final agenda = control('today-agenda-scroll');
    final controller = tester.widget<SingleChildScrollView>(agenda).controller!;
    expect(controller.offset, greaterThan(50));
    expect(find.text('日程 4').hitTestable(), findsOneWidget);
    await tester.drag(agenda, const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(find.text('回到当前'), findsOneWidget);
    final manual = controller.offset;
    now = at(27, 11);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(manual, 1));
    final resume = find.text('回到当前');
    await reveal(tester, resume);
    await tester.tap(resume);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(manual));
    expect(find.text('回到当前'), findsNothing);
    expect(control('today-agenda-history'), findsNothing);
  });

  testWidgets(
    'completes a task and restores historical tasks without moving a surviving row',
    (tester) async {
      final now = at(27, 10);
      final repo = await openToday(
        tester,
        [
          for (var i = 0; i < 12; i++)
            item(
              '历史 $i',
              ItemKind.todo,
              at(26),
              completions: {'': at(27, 9, 30 - i).millisecondsSinceEpoch},
            ),
          item('最后一项', ItemKind.todo, at(27)),
        ],
        () => now,
        size: const Size(360, 700),
      );
      final pending = checkbox('最后一项');
      await reveal(tester, pending);
      final history = control('today-todo-history');
      expect(
        tester.getTopLeft(history).dy,
        lessThan(tester.getTopLeft(pending).dy),
      );
      await tester.tap(history);
      await tester.pumpAndSettle();
      final restored = checkbox('历史 0');
      expect(
        tester.getTopLeft(restored).dy,
        lessThan(tester.getTopLeft(pending).dy),
      );
      await tester.tap(history);
      await tester.pumpAndSettle();
      await reveal(tester, pending);
      await tester.tap(pending);
      await tester.pump();
      final leaving = control('today-todo-leaving-最后一项/');
      expect(leaving, findsOneWidget);
      expect(
        tester.widget<Text>(find.text('最后一项')).style?.decoration,
        TextDecoration.lineThrough,
      );
      await tester.pumpAndSettle();
      expect(find.text('待办已完成'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);
      expect(control('today-todo-empty'), findsOneWidget);
      expect(find.text('历史 1'), findsNothing);
      await tester.tap(control('today-todo-history'));
      await tester.pumpAndSettle();
      for (var i = 4; i < 7; i++) {
        final task = checkbox('历史 $i');
        await reveal(tester, task);
        final survivor = find.text('历史 ${i + 1}');
        final original = tester.getTopLeft(survivor).dy;
        expect(tester.widget<Checkbox>(task).value, isTrue);
        await tester.tap(task);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(survivor).dy, closeTo(original, 1));
        expect(
          (await repo.listActive())
              .singleWhere((row) => row.id == '历史 $i')
              .completions,
          isEmpty,
        );
      }
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}
