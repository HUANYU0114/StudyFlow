import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'fixtures/demo_data.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/demo_identity.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/today_projection.dart';

import 'today_page_test.dart' show control, openToday, reveal;
import 'today_projection_test.dart' show at, item;

AcademicTerm termAt(DateTime now, TermSeason season) {
  final day = civilDay(now);
  return AcademicTerm(
    season: season,
    dates: DayRange(day, shiftDay(day, 27)),
    firstWeek: day,
    weekCount: 4,
  );
}

void main() {
  test(
    'confirmed custom timetable and term removals cascade and survive reopen',
    () async {
      final dir = await Directory.systemTemp.createTemp('studyflow-removal-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/removal.sqlite');
      final db = StudyFlowDatabase(NativeDatabase(file));
      var closed = false;
      addTearDown(() async {
        if (!closed) await db.close();
      });
      final repo = AcademicRepository(db);
      final local = DriftLocalItemRepository(db);
      final now = at(27, 10);
      final day = civilDay(now);
      final other = await repo.saveTerm(2026, termAt(now, TermSeason.spring));
      final target = await repo.saveTerm(
        2026,
        termAt(now, TermSeason.autumn),
        select: true,
      );
      await repo.confirmCurrent(target.id, now);
      await repo.saveCalendarDisplay(density: 68);
      final course = await repo.save(
        const CourseDetails(name: '待删课'),
        termId: target.id,
      );
      final elsewhere = await repo.save(
        const CourseDetails(name: '保留课'),
        termId: other.id,
      );
      final pattern = await repo.save(
        CoursePattern(singleDate: day, time: const LessonTime.clock(600, 650)),
        termId: target.id,
        parentId: course.id,
      );
      final correction = await repo.save(
        CourseAdjustment(
          type: AdjustmentKind.cancel,
          scope: AdjustmentScope(ScopeKind.single, date: day),
          baseRevision: pattern.revision,
          baseCourseId: course.id,
        ),
        termId: target.id,
        parentId: pattern.id,
      );
      final overlay = await repo.save(
        CourseOverlay(
          const CourseDetails(name: '个人修正'),
          baseRevision: course.revision,
        ),
        termId: target.id,
        parentId: course.id,
      );
      final rule = await repo.save(
        SchoolRule(SchoolRuleKind.cancel, shiftDay(day, 1)),
        termId: target.id,
      );
      await local.add(
        LocalItem(
          id: '关联待办',
          kind: ItemKind.todo,
          title: '关联待办',
          source: ItemSource.manual,
          precision: TimePrecision.date,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
          civilDate: civilKey(day),
          courseId: course.id,
        ),
      );
      await local.add(item('独立考试', ItemKind.exam, at(27)));
      await local.add(item('普通日程', ItemKind.schedule, at(27)));
      final stale = await repo.previewRemoval(
        target.id,
        AcademicRemovalScope.timetable,
      );
      final newer = await repo.save(
        const CourseDetails(name: '随后新增'),
        termId: target.id,
      );
      await expectLater(repo.applyRemoval(stale, now), throwsFormatException);
      expect((await repo.read()).read<CourseDetails>(course.id), isNotNull);

      final table = await repo.previewRemoval(
        target.id,
        AcademicRemovalScope.timetable,
      );
      expect(table.count(AcademicKind.course), 2);
      expect(table.linkedItems, 1);
      await repo.applyRemoval(table, now);
      var state = await repo.read();
      for (final id in [
        course.id,
        pattern.id,
        correction.id,
        overlay.id,
        newer.id,
      ]) {
        expect(state.read<AcademicData>(id), isNull);
        expect(
          state.read<AcademicData>(id, includeDeleted: true)?.deletedAt,
          isNotNull,
        );
      }
      expect(state.read<SchoolRule>(rule.id), isNotNull);
      expect(state.read<AcademicTerm>(target.id), isNotNull);
      expect(state.preferences.browsingTermId, other.id);
      expect(state.preferences.confirmedTermId, other.id);
      expect(
        (await local.listActive())
            .singleWhere((row) => row.id == '关联待办')
            .courseId,
        isNull,
      );
      await repo.applyRemoval(
        await repo.previewRemoval(target.id, AcademicRemovalScope.term),
        now,
      );

      await db.close();
      closed = true;
      final reopened = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      state = await AcademicRepository(reopened).read();
      expect(state.read<AcademicTerm>(target.id), isNull);
      expect(state.read<SchoolRule>(rule.id), isNull);
      expect(state.read<CourseDetails>(elsewhere.id), isNotNull);
      expect(state.preferences.browsingTermId, other.id);
      expect(state.preferences.confirmedTermId, other.id);
      expect(state.preferences.timelineDensity, 68);
      expect(
        (await DriftLocalItemRepository(
          reopened,
        ).listActive()).map((row) => row.id),
        unorderedEquals(['关联待办', '独立考试', '普通日程']),
      );
    },
  );

  test(
    'demo presets reload atomically with relative times and never enter real context',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AcademicRepository(db);
      final local = DriftLocalItemRepository(db);
      final demos = DemoData(db);
      final now = at(27, 10);
      await local.add(item('SF-DEMO-V1:personal', ItemKind.todo, at(27)));
      await demos.load(now, scenario: DemoScenario.busy);
      expect(await demos.load(now), isFalse);
      final items = await local.listActive();
      final snapshot = await repo.read();
      final real = TodayProjection(items: items, now: now, academic: snapshot);
      final demo = TodayProjection(
        items: items,
        now: now,
        academic: snapshot,
        demo: true,
      );
      expect(real.todos.single.item.id, 'SF-DEMO-V1:personal');
      expect(real.agenda, isEmpty);
      expect(AcademicContext(snapshot, now).actual, isNull);
      expect(demo.agenda.length, greaterThan(12));
      expect(demo.conflicts, isNotEmpty);
      expect(
        demo.todos.any((entry) => entry.item.repeat == RepeatFrequency.daily),
        isTrue,
      );
      expect(demo.todoHistory, isNotEmpty);
      final begins = demo.agenda.singleWhere(
        (event) => event.entry.title.contains('一分钟后开始'),
      );
      expect(begins.entry.start, at(27, 10, 1));
      await expectLater(
        repo.refreshOfficial(demoTermId, [], complete: true),
        throwsFormatException,
      );
      await demos.load(at(27, 11), scenario: DemoScenario.busy, reload: true);
      expect(
        (await local.listActive())
            .singleWhere((row) => row.title.contains('一分钟后开始'))
            .startsAtUtcMs,
        at(27, 11, 1).millisecondsSinceEpoch,
      );
      await demos.load(now, scenario: DemoScenario.empty, reload: true);
      expect((await local.listActive()).single.id, 'SF-DEMO-V1:personal');
      await demos.load(now, scenario: DemoScenario.completed, reload: true);
      final complete = TodayProjection(
        items: await local.listActive(),
        now: now,
        academic: await repo.read(),
        demo: true,
      );
      expect(complete.todos, isEmpty);
      expect(complete.agenda, isEmpty);
      expect(complete.todoHistory, hasLength(5));
      expect(complete.examHistory, hasLength(1));
      await demos.clear();
      expect((await local.listActive()).single.id, 'SF-DEMO-V1:personal');
      expect((await repo.read()).read<AcademicTerm>(demoTermId), isNull);
    },
  );

  testWidgets(
    'delete custom timetable and term while keeping existing data isolated',
    (tester) async {
      final now = at(27, 10);
      final local = await openToday(
        tester,
        [item('真正的待办', ItemKind.todo, at(27))],
        () => now,
        size: const Size(550, 1000),
      );
      final repo = AcademicRepository(local.database);
      final term = await repo.saveTerm(
        2026,
        termAt(now, TermSeason.autumn),
        select: true,
      );
      await repo.save(const CourseDetails(name: '演练自定义课'), termId: term.id);
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await reveal(tester, finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await DemoData(local.database).load(now);
      await tester.pumpAndSettle();
      await tap(control('nav-calendar'));
      await tap(find.byKey(const ValueKey('nav-settings')));
      await tap(find.byKey(const ValueKey('settings-calendar')));
      await tap(find.text('课程管理'));
      await tap(find.byTooltip('删除自定义课表'));
      expect(find.textContaining('1 门课程'), findsOneWidget);
      await tap(find.text('取消'));
      expect(
        (await repo.read()).of<CourseDetails>(termId: term.id),
        hasLength(1),
      );
      await tap(find.byTooltip('删除自定义课表'));
      await tap(find.text('确认'));
      expect((await repo.read()).of<CourseDetails>(termId: term.id), isEmpty);
      expect((await repo.read()).preferences.browsingTermId, demoTermId);

      await tap(find.byType(BackButton).last);
      await tap(find.text('学期管理'));
      final browse = control('browse-term');
      await tap(browse);
      await tap(find.textContaining('秋季学期').last);
      await tap(find.text('删除自定义学期'));
      await tap(find.text('确认'));
      expect((await repo.read()).read<AcademicTerm>(term.id), isNull);
      expect((await repo.read()).preferences.browsingTermId, demoTermId);
      await tap(find.byType(BackButton).last);
      await tap(find.byType(BackButton).last);
      await tap(control('nav-today'));
      expect(find.text('真正的待办'), findsOneWidget);
      expect(find.text('示例 · 小组讨论'), findsNothing);
      expect(control('today-demo-mode'), findsNothing);
      expect((await repo.read()).of<AcademicTerm>(), hasLength(1));
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}
