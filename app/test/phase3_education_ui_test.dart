import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/app/studyflow_app.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/education_update_state.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/academic.dart';

import 'phase3_grade_import_test.dart' show batch, score;
import 'phase3_official_import_test.dart' show exam, row, schedule, semester;

void main() {
  testWidgets(
    'native education import retains partial results across login and supports cancellation',
    (tester) async {
      final mobile = defaultTargetPlatform == TargetPlatform.android;
      final mode = mobile ? 'android' : 'windows';
      await tester.binding.setSurfaceSize(
        mobile ? const Size(393, 844) : const Size(1160, 750),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final directory = Platform.environment['SF_PHASE3_VISUAL_DIR'];
      if (directory != null) {
        await tester.runAsync(() async {
          final text = File(r'C:\Windows\Fonts\msyh.ttc').readAsBytesSync();
          final marker = File(
            Platform.environment['SF_PHASE3_MATERIAL_ICONS']!,
          ).readAsBytesSync();
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(ByteData.sublistView(marker)))).load();
          for (final family in ['Roboto', 'Ahem', 'Segoe UI']) {
            await (FontLoader(
              family,
            )..addFont(Future.value(ByteData.sublistView(text)))).load();
          }
        });
      }

      final db = StudyFlowDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      const channel = MethodChannel('app.studyflow.mobile/education');
      var signedIn = false;
      var termsExposed = false;
      var interruptGrades = true;
      var delayNextLoad = false;
      Completer<String>? pendingLoad;
      final routes = <String>[];
      final portalStarts = <bool>[];
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const assetChannel = 'flutter/assets';
      for (final name in ['education_capture', 'education_page']) {
        rootBundle.evict('assets/$name.js');
      }
      messenger.setMockMessageHandler(assetChannel, (message) async {
        final path = const StringCodec().decodeMessage(message);
        if (path == 'assets/education_capture.js' ||
            path == 'assets/education_page.js') {
          return ByteData.sublistView(
            Uint8List.fromList(utf8.encode('function () {}')),
          );
        }
        return messenger.delegate.send(assetChannel, message);
      });
      addTearDown(() {
        messenger.setMockMessageHandler(assetChannel, null);
        for (final name in ['education_capture', 'education_page']) {
          rootBundle.evict('assets/$name.js');
        }
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'authenticate':
            signedIn = true;
            return 'ready';
          case 'signOut':
            signedIn = false;
            return null;
          case 'closeEducation':
            final loading = pendingLoad;
            pendingLoad = null;
            loading?.complete('cancelled');
            return null;
          case 'loadEducation':
            final args = call.arguments as Map;
            final route = args['route'] as String;
            routes.add(route);
            portalStarts.add(args['reusePortal'] == true);
            if (!signedIn) return 'unauthenticated';
            if (delayNextLoad) {
              delayNextLoad = false;
              pendingLoad = Completer<String>();
              return pendingLoad!.future;
            }
            if (route.endsWith('/grade/sheet/') &&
                interruptGrades &&
                termsExposed) {
              signedIn = false;
              interruptGrades = false;
              return 'unauthenticated';
            }
            return 'loaded';
          case 'evalEducation':
            final script = call.arguments as String;
            if (script.endsWith(', "terms", null)')) {
              if (!termsExposed) return '{"status":"ok"}';
              return jsonEncode({
                'status': 'ok',
                'termId': '212',
                'semesterScript':
                    "var semesters = JSON.parse('[${semester().body},${semester(id: 211, code: '2025-2026-2', first: '2026-02-23', last: '2026-07-02').body}]')",
              });
            }
            if (script.endsWith(', "schedule", "212")') ||
                script.endsWith(', "schedule", "211")')) {
              final historical = script.endsWith(', "schedule", "211")');
              return jsonEncode({
                'status': 'ok',
                'structured': {
                  'activities': [
                    {
                      'courseName': historical ? '历史学期课程' : '页面采集课程',
                      'courseCode': 'SYN8.2',
                      'weekday': 5,
                      'startUnit': 3,
                      'endUnit': 4,
                      'weekIndexes': [4, 6],
                      'building': 'A楼',
                      'room': 'A3',
                      'teachers': [
                        {'nameZh': '测试教师'},
                      ],
                      'credits': 2.5,
                    },
                  ],
                },
              });
            }
            if (script.endsWith(', "exams", "212")')) {
              return jsonEncode({
                'status': 'ok',
                'records': [
                  {
                    'courseName': '页面采集考试',
                    'examDate': '2026-11-28',
                    'startTime': '08:30',
                    'endTime': '10:30',
                    'location': 'A3',
                  },
                  {
                    'courseName': '历史考试',
                    'examDate': '2025-11-28',
                    'startTime': '08:30',
                    'endTime': '10:30',
                  },
                ],
              });
            }
            if (script.endsWith(', "grades", null)')) {
              return jsonEncode({
                'status': 'ok',
                'gradeCoverage': 'archive',
                'structured': {
                  'semesterId2studentGrades': {
                    '212': [],
                    '211': [
                      {
                        'course': {
                          'nameZh': '页面采集成绩',
                          'id': '55',
                          'credits': 2,
                        },
                        'published': true,
                        'gaGrade': '82',
                        'gp': 3.3,
                        'gradeDetail': '平时成绩(30%)：90<br/>期末成绩(70%)：79',
                      },
                    ],
                  },
                },
              });
            }
            return '{"status":"parse_error"}';
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: StudyFlowApp(clock: () => DateTime(2026, 11, 27, 7)),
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

      Finder field(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

      Future<void> capture(String name) async {
        expect(tester.takeException(), isNull);
        if (directory == null) return;
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 2);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          File(
            '$directory/$mode-$name.png',
          ).writeAsBytesSync(bytes.buffer.asUint8List());
          image.dispose();
        });
      }

      await tap(find.byKey(const ValueKey('nav-academics')));
      await tap(find.byKey(const ValueKey('education-import')));
      expect(find.text('教务接入'), findsOneWidget);
      await tap(find.widgetWithText(ListTile, '手动导入'));
      expect(find.text('教务未连接'), findsOneWidget);
      delayNextLoad = true;
      await tester.tap(find.text('官方账号登录'));
      for (var frame = 0; frame < 12 && pendingLoad == null; frame++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(pendingLoad, isNotNull);
      expect(find.text('教务已连接'), findsOneWidget);
      expect(find.text('已登录，正在读取可导入学期。'), findsOneWidget);
      final initialLoad = pendingLoad!;
      pendingLoad = null;
      initialLoad.complete('loaded');
      await tester.pumpAndSettle();
      expect(calls, contains('authenticate'));
      expect(find.text('教务已连接'), findsOneWidget);
      expect(find.text('官方账号登录'), findsNothing);
      expect(find.text('当前未识别到可导入学期，可刷新后重试。'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '开始导入'))
            .onPressed,
        isNull,
      );
      final state = await EducationUpdateRepository(db).read();
      expect(state.authenticatedOnce, isTrue);
      expect(state.lastConnected, isNotNull);
      termsExposed = true;
      final refreshStart = routes.length;
      await tap(find.text('刷新登录状态'));
      expect(routes.skip(refreshStart), ['/student/for-std/course-table']);
      expect(portalStarts.skip(refreshStart), [true]);
      expect(find.text('教务已连接'), findsOneWidget);
      expect(find.text('课表与考试学期'), findsOneWidget);
      await capture('01-portal');

      await tap(find.text('辅助入口 · 本地资料'));
      await tester.enterText(field('学期详情 JSON'), semester().body);
      await tester.enterText(field('课表 JSON'), schedule([row()]).body);
      await tester.enterText(field('考试安排 HTML'), exam().body);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tap(find.text('预览导入'));
      expect(await DriftLocalItemRepository(db).listActive(), isEmpty);
      await tap(find.text('确认导入'));
      expect(await DriftLocalItemRepository(db).listActive(), hasLength(1));

      await tap(find.text('开始导入'));
      expect(find.text('课程 · 获取 1 条'), findsOneWidget);
      await tap(find.text('课程 · 获取 1 条'));
      expect(find.text('页面采集课程'), findsOneWidget);
      expect(find.text('页面采集考试'), findsOneWidget);
      expect(find.text('历史考试'), findsNothing);
      await tap(find.text('需要留意的记录'));
      expect(find.textContaining('学校门户需要重新认证'), findsAtLeastNWidgets(1));
      expect(
        (await AcademicRepository(db).read()).of<CourseDetails>(),
        hasLength(1),
      );
      await capture('02-preview');
      await tap(find.text('确认导入'));
      expect(
        (await AcademicRepository(db).read()).of<CourseDetails>(),
        hasLength(2),
      );
      expect(await DriftLocalItemRepository(db).listActive(), hasLength(2));
      final course = (await AcademicRepository(db).read())
          .of<CourseDetails>()
          .singleWhere((entry) => entry.data.name == '页面采集课程')
          .data;
      expect(course.credits, 2.5);
      expect(course.teacher, '测试教师');
      expect(course.location, contains('A楼'));

      await tap(find.text('官方账号登录'));
      final beforeRetry = routes.length;
      await tap(find.text('继续获取'));
      expect(routes.skip(beforeRetry), ['/student/for-std/grade/sheet/']);
      await tap(find.text('成绩 · 获取 1 条'));
      expect(find.text('页面采集成绩'), findsOneWidget);
      expect(find.textContaining('· 82'), findsOneWidget);
      await tap(find.text('确认导入'));
      final grades = (await AcademicRepository(
        db,
      ).read()).of<ImportedGradeSheet>().single.data.rows;
      expect(grades.single['points'], 3.3);
      expect(grades.single['credits'], 2);
      expect(grades.single['components'], hasLength(2));

      delayNextLoad = true;
      final start = find.text('开始导入');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pump();
      await tester.pump();
      final cancel = find.text('取消获取');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.text('已取消本次获取。'), findsOneWidget);
      expect(await DriftLocalItemRepository(db).listActive(), hasLength(2));
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.text('2025-2026-2').last);
      await tap(find.widgetWithText(CheckboxListTile, '考试'));
      await tap(find.widgetWithText(CheckboxListTile, '全部已发布成绩'));
      final beforeHistory = routes.length;
      await tap(find.text('开始导入'));
      expect(routes.skip(beforeHistory), ['/student/for-std/course-table']);
      await tap(find.text('课程 · 获取 1 条'));
      expect(find.text('历史学期课程'), findsOneWidget);
      expect(find.text('将该课表用于今天的首页和日历'), findsNothing);
      await tap(find.text('确认导入'));
      expect(
        (await AcademicRepository(db).read()).of<CourseDetails>(),
        hasLength(3),
      );

      await tap(find.text('退出教务'));
      await tap(find.widgetWithText(FilledButton, '退出'));
      expect(calls, contains('signOut'));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('academic-grades')));
      await tap(find.text('导入本地成绩'));
      await tester.enterText(
        field('成绩 JSON'),
        batch({
          '212': [score(86), score('优秀', id: 44)],
        }),
      );
      await tester.enterText(
        field('官方总 GPA JSON'),
        '{"data":{"stdGpaRankDto":{"gpa":3.71}}}',
      );
      await tap(find.text('预览成绩'));
      await tap(find.text('确认写入'));
      expect(find.text('已导入的官方 GPA 参考值'), findsOneWidget);
      expect(find.text('搜索课程名称'), findsOneWidget);
      await capture('03-grades');
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}
