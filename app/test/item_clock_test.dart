import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/local_item.dart';

import 'today_page_test.dart' show control, openToday;
import 'today_projection_test.dart' show at;

void main() {
  testWidgets(
    'todo course picker starts with the current term and retains a prior link',
    (tester) async {
      final now = at(27, 9);
      final items = await openToday(tester, [], () => now);
      final academic = AcademicRepository(items.database);
      Future<AcademicRecord<AcademicTerm>> term(
        String first,
        String last,
        TermSeason season,
      ) {
        final day = academicDay(first);
        return academic.saveTerm(
          2026,
          AcademicTerm(
            season: season,
            dates: DayRange(day, academicDay(last)),
            firstWeek: day,
            weekCount: 12,
          ),
        );
      }

      final previous = await term(
        '2026-04-06',
        '2026-07-10',
        TermSeason.spring,
      );
      final current = await term('2026-09-07', '2027-01-15', TermSeason.autumn);
      final oldCourse = await academic.save(
        const CourseDetails(name: '历史设计课'),
        termId: previous.id,
      );
      await academic.refreshOfficial(current.id, [
        (
          sourceId: 'test-current-1',
          details: const CourseDetails(name: '本当前物理'),
          patterns: [],
        ),
        (
          sourceId: 'test-current-2',
          details: const CourseDetails(name: '当前物理'),
          patterns: [],
        ),
      ], complete: false);
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(control('quick-add'));
      await tap(find.text('新建待办'));
      await tester.enterText(control('item-title'), '测量数据整理');
      await tap(find.widgetWithText(ListTile, '关联课程'));
      expect(find.text('当前物理'), findsOneWidget);
      expect(find.text('历史设计课'), findsNothing);
      final search = find.widgetWithText(TextField, '搜索课程名称或编号');
      await tester.enterText(search, '物理');
      await tester.pumpAndSettle();
      expect(find.text('当前物理'), findsOneWidget);
      await tester.enterText(search, '');
      await tap(find.widgetWithText(DropdownButtonFormField<String>, '教学学期'));
      final label = (await academic.read()).termLabel(previous);
      await tap(find.text(label).last);
      await tap(find.text('历史设计课'));
      await tap(find.widgetWithText(FilledButton, '保存'));
      final saved = (await items.listActive()).single;
      expect(saved.kind, ItemKind.todo);
      expect(saved.courseId, oldCourse.id);
      await tap(find.text('测量数据整理').hitTestable());
      expect(find.text('历史设计课'), findsOneWidget);
    },
  );

  testWidgets(
    'new schedule enables device times over midnight and direct number editing validates',
    (tester) async {
      final now = at(27, 23, 59);
      final repo = await openToday(tester, [], () => now);
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Finder field(String title) => find.widgetWithText(ListTile, title);
      Finder confirm() => find.text('确定').hitTestable().last;
      await tap(control('quick-add'));
      await tap(find.text('新建日程'));
      await tester.enterText(control('item-title'), '跨午夜输入');
      expect(
        find.descendant(of: field('开始时间'), matching: find.text('未设置')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field('结束时间'), matching: find.text('未设置')),
        findsOneWidget,
      );
      await tap(field('开始时间'));
      expect(find.text('23 时').hitTestable(), findsOneWidget);
      expect(find.text('59 分').hitTestable(), findsOneWidget);
      await tap(confirm());
      expect(
        find.descendant(of: field('开始时间'), matching: find.text('23:59')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field('结束时间'), matching: find.text('00:00')),
        findsOneWidget,
      );
      expect(find.text('2026-11-28'), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, '保存'));
      final first = (await repo.listActive()).single;
      expect(first.startsAtUtcMs, now.millisecondsSinceEpoch);
      expect(first.endsAtUtcMs, at(28).millisecondsSinceEpoch);

      await tap(find.text('跨午夜输入').hitTestable());
      expect(
        find.descendant(of: field('开始时间'), matching: find.text('23:59')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field('结束时间'), matching: find.text('00:00')),
        findsOneWidget,
      );
      await tap(field('开始时间'));
      final platform = Theme.of(tester.element(control('clock-hour'))).platform;
      final input = control('clock-number-input');
      Future<void> editNumber(
        String key,
        String bad,
        String error,
        String good,
      ) async {
        final number = control(key);
        final center = tester.getCenter(number);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 55));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(input.hitTestable(), findsOneWidget);
        final editable = find.descendant(
          of: input,
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(editable).keyboardType,
          TextInputType.number,
        );
        await tester.enterText(input, bad);
        await tap(confirm());
        expect(find.text(error), findsOneWidget);
        await tester.enterText(input, good);
        if (platform == TargetPlatform.windows) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        } else {
          await tap(confirm());
        }
        expect(input, findsNothing);
      }

      await editNumber('clock-hour', '24', '请输入 00–23', '7');
      await editNumber('clock-minute', '60', '请输入 00–59', '5');
      expect(find.text('07 时').hitTestable(), findsOneWidget);
      expect(find.text('05 分').hitTestable(), findsOneWidget);
      await tap(confirm());
      expect(
        find.descendant(of: field('开始时间'), matching: find.text('07:05')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field('结束时间'), matching: find.text('07:06')),
        findsOneWidget,
      );
      await tap(find.widgetWithText(FilledButton, '保存'));
      final edited = (await repo.listActive()).single;
      expect(edited.startsAtUtcMs, at(27, 7, 5).millisecondsSinceEpoch);
      expect(edited.endsAtUtcMs, at(27, 7, 6).millisecondsSinceEpoch);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}
