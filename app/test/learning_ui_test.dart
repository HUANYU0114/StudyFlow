import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/app/studyflow_app.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/learning/prediction_plan.dart';
import 'package:studyflow/ui/design/theme.dart';
import 'package:studyflow/ui/pages/prediction_page.dart';

void main() {
  testWidgets(
    'new draft starts empty, adds only unposted courses and preserves saved plans',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      final repo = AcademicRepository(db);
      final day = academicDay('2026-11-30');
      await tester.runAsync(() async {
        final term = await repo.saveOfficialTerm(
          startYear: 2026,
          sourceId: 'jwxt:term:212',
          term: AcademicTerm(
            season: TermSeason.autumn,
            dates: DayRange(day, day),
            firstWeek: day,
            weekCount: 1,
          ),
        );
        await repo.refreshOfficial(term.id, [
          (
            sourceId: 'jwxt:212:c:SYN1',
            details: const CourseDetails(
              name: '合成无排课',
              code: 'SYN1',
              credits: 1.5,
              online: true,
            ),
            patterns: [],
          ),
          (
            sourceId: 'jwxt:212:c:SYN2',
            details: const CourseDetails(name: '已发布成绩课', code: 'SYN2'),
            patterns: [],
          ),
        ], complete: false);
        await repo.saveImportedGrades([
          ImportedGradeSheet('212', [
            {'name': '已发布成绩课', 'courseCode': 'SYN2', 'score': '90'},
          ]),
        ], null);
        await repo.save(
          PredictionPlan('保留旧方案', const [
            PredictionCourse(
              id: 'legacy-course',
              name: '既有预测',
              credits: 2,
              grade: '90',
            ),
          ]),
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: studyFlowTheme(Brightness.light),
            home: Scaffold(
              body: PredictionPage(clock: () => DateTime(2026, 11, 30)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('合成无排课'), findsNothing);
      expect(find.text('已发布成绩课'), findsNothing);
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('选择课程'));
      await tap(find.text('合成无排课'));
      await tap(find.text('加入 1 门'));
      expect(find.text('合成无排课'), findsOneWidget);
      expect(find.textContaining('计绩资格待确认'), findsOneWidget);
      await tap(find.byTooltip('移除预测课程'));
      expect(find.text('合成无排课'), findsNothing);
      await tap(find.text('加入本学期未出成绩课程'));
      expect(find.text('合成无排课'), findsOneWidget);
      final saved = (await repo.read()).of<PredictionPlan>().single;
      expect(saved.data.name, '保留旧方案');
      expect(saved.data.courses.single.name, '既有预测');
    },
  );

  testWidgets(
    'offline academic scope, archive detail, forecast and settings',
    (tester) async {
      final mobile = defaultTargetPlatform == TargetPlatform.android;
      await tester.binding.setSurfaceSize(
        mobile ? const Size(393, 840) : const Size(1100, 790),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      final repo = AcademicRepository(db);
      await tester.runAsync(() async {
        await repo.saveImportedGrades([
          ImportedGradeSheet('211', [
            {
              'name': '数值示例',
              'score': '90',
              'credits': 3.0,
              'points': 3.9,
              'countsTowardGpa': true,
              'courseCode': 'SYN01',
              'source': 'official',
            },
          ], termLabel: '历史示例学期'),
          ImportedGradeSheet('212', [
            {
              'name': '等级示例',
              'score': '良好',
              'credits': 3.0,
              'points': 3.0,
              'countsTowardGpa': true,
            },
          ], termLabel: '当前示例学期'),
          ImportedGradeSheet('unclassified', [
            {'name': '未核示例', 'score': '82', 'credits': 2.0},
          ]),
        ], null);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: StudyFlowApp(clock: () => DateTime(2026, 11, 29)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Finder field(String label) => find.widgetWithText(TextField, label);
      await tap(find.byKey(const ValueKey('nav-academics')));
      expect(find.text('3.450'), findsOneWidget);
      expect(find.textContaining('计绩资格待核'), findsNothing);
      await tap(find.text('全部学期').first);
      await tap(find.text('历史示例学期').last);
      expect(find.text('3.900'), findsOneWidget);

      await tap(find.byKey(const ValueKey('academic-grades')));
      await tester.enterText(field('搜索课程名称'), '数值示例');
      await tester.pumpAndSettle();
      expect(find.text('等级示例'), findsNothing);
      await tap(find.widgetWithText(ListTile, '数值示例'));
      expect(find.text('单科绩点 3.900'), findsOneWidget);
      expect(find.text('课程编号 SYN01'), findsOneWidget);
      expect(find.text('学校教务'), findsOneWidget);
      await tap(find.text('关闭'));
      await tap(find.byTooltip('返回学业总览'));
      await tap(find.byKey(const ValueKey('academic-prediction')));
      await tap(find.text('添加未来课程'));
      await tester.enterText(field('课程名称'), '预测示例');
      await tester.enterText(field('学分'), '2');
      await tester.enterText(field('预期成绩'), '95');
      await tap(find.text('锁定预期成绩'));
      await tap(find.text('确认课程'));
      expect(find.text('3.612'), findsOneWidget);
      await tap(find.text('目标规划'));
      await tester.enterText(field('目标 GPA（0–4.1）'), '3.6');
      await tester.pumpAndSettle();
      expect(find.text('数学上可实现'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('保存方案（有修改）'));
      await tester.enterText(field('方案名称'), '离线方案');
      await tap(find.text('确认'));
      expect(find.text('离线方案'), findsOneWidget);
      expect(
        (await repo.read())
            .of<PredictionPlan>()
            .single
            .data
            .courses
            .single
            .locked,
        isTrue,
      );
      await tap(find.byTooltip('返回学业总览'));
      await tap(find.text('绩点规则'));
      expect(find.text('西北工业大学 · 满绩 4.1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );
}
