import 'dart:async';
import 'dart:convert';
import '../phase3_official_import_test.dart' show row, semester;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/education_update_runtime.dart';
import 'package:studyflow/app/reminder_runtime.dart';
import 'package:studyflow/domain/reminders.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/data/education_update_state.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart' as jwxt;
import 'package:studyflow/integrations/education_boundary.dart';
import 'package:studyflow/ui/pages/phase7_notice_diagnostics.dart';

final now = DateTime(2026, 12, 2, 9);
final term = jwxt.TermRef(
  termId: '19',
  startYear: 2026,
  season: jwxt.TermSeason.autumn,
  startDate: DateTime.utc(2026, 9, 7),
  endDate: DateTime.utc(2027, 1, 14),
  firstWeekMonday: DateTime.utc(2026, 9, 7),
  weekCount: 19,
);

class _Boundary extends EducationBoundary {
  @override
  Future<String> officialLogin() async {
    officialLogins++;
    return 'ready';
  }

  var officialLogins = 0;
  var portalReads = 0;
  var authenticationRequired = false;
  var networkFailure = false;
  var restricted = false;
  var restrictGrades = false;
  var missingTerm = false;
  String? explicitCurrent;
  final collectedTerms = <String>[];
  var gradeReads = 0;
  EducationPageResult scheduleResult = const EducationPageResult(
    'empty',
    stage: '读取',
    body: {'termScoped': true},
  );
  EducationPageResult? examOverride;
  String venue = '测试考场 A101';

  @override
  Future<
    ({List<jwxt.TermRef> terms, String? selected, EducationPageResult result})
  >
  readTerms({
    required bool Function() cancelled,
    EducationReadSession? session,
  }) async {
    portalReads++;
    if (authenticationRequired || networkFailure || restricted) {
      return (
        terms: <jwxt.TermRef>[],
        selected: null,
        result: EducationPageResult(
          authenticationRequired
              ? 'authentication_required'
              : restricted
              ? 'restricted'
              : 'navigation_error',
          stage: '导航',
        ),
      );
    }
    if (missingTerm) {
      return (
        terms: <jwxt.TermRef>[],
        selected: null,
        result: const EducationPageResult('empty', stage: '读取'),
      );
    }
    return (
      terms: [term],
      selected: term.termId,
      result: EducationPageResult(
        'ok',
        stage: '读取',
        body: {'currentTermId': explicitCurrent},
      ),
    );
  }

  @override
  Future<EducationPageResult> collect(
    EducationDataset kind,
    String termId, {
    required bool Function() cancelled,
    bool examDiagnostics = false,
    EducationReadSession? session,
  }) async {
    collectedTerms.add(termId);
    if (kind == EducationDataset.schedule) {
      return scheduleResult;
    }
    if (examOverride != null) return examOverride!;
    return EducationPageResult(
      'ok',
      stage: '读取',
      body: {
        'termScoped': true,
        'records': <Map<String, dynamic>>[
          {
            'courseName': '合成考试',
            'examDate': '2026-12-09',
            'startTime': '09:15',
            'endTime': '11:15',
            'location': venue,
            'examType': '期末',
          },
        ],
      },
    );
  }

  @override
  Future<EducationPageResult> collectGrades({
    required List<jwxt.TermRef> terms,
    required bool Function() cancelled,
    bool manual = false,
    EducationReadSession? session,
  }) async {
    gradeReads++;
    if (missingTerm) {
      return const EducationPageResult(
        'ok',
        stage: '读取',
        body: {
          'structured': {
            'semesterId2studentGrades': {
              '17': [
                {
                  'course': {'nameZh': '历史课程', 'code': 'H17', 'credits': 3},
                  'published': true,
                  'gp': 3.2,
                  'gaGrade': '85',
                },
              ],
              '18': [
                {
                  'course': {'nameZh': '历史课程', 'code': 'H18', 'credits': 2},
                  'published': true,
                  'gp': 0,
                  'gaGrade': '50',
                },
              ],
            },
          },
        },
      );
    }
    if (restrictGrades) {
      return const EducationPageResult('restricted', stage: '读取');
    }
    return const EducationPageResult('grades_empty', stage: '读取');
  }
}

class _PausedLogin extends _Boundary {
  _PausedLogin(this.opened, this.callback);
  final Completer<void> opened;
  final Completer<String> callback;
  @override
  Future<String> officialLogin() {
    opened.complete();
    return callback.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android scheduled read requires consent, a current job and no manual owner',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      var changed = 0;
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        clock: () => now,
        changed: () => changed++,
      );
      expect(await runtime.scheduledRead(0), 'pending');
      await updates.configure(true, 1, datasets: {EducationDataset.exams});
      await updates.authenticated();
      final eligible = (await updates.read()).eligibleAt;
      expect(await runtime.scheduledRead(eligible + 1), 'pending');
      await runtime.enterManual();
      expect(await runtime.scheduledRead(eligible), 'pending');
      runtime.leaveManual();
      expect(boundary.portalReads, 0);
      expect(await runtime.scheduledRead(eligible), 'updated');
      expect(changed, 1);
      expect(
        await DriftLocalItemRepository(database).listActive(),
        hasLength(1),
      );
      expect(await runtime.scheduledRead(eligible), 'pending');
      expect(boundary.officialLogins, 0);
      expect(boundary.portalReads, 1);
    },
  );
  test(
    'Android restricted SSO stops the run, notifies once and holds retries',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final boundary = _Boundary()..restricted = true;
      final updates = EducationUpdateRepository(db);
      await updates.configure(true, 1);
      await updates.authenticated();
      var notified = 0;
      final runtime = EducationUpdateRuntime(
        db,
        boundary: boundary,
        clock: () => now,
        changed: () => fail('unexpected write'),
        noticeReady: () => notified++,
      );
      final due = (await updates.read()).eligibleAt;
      expect(await runtime.scheduledRead(due), 'failed');
      final state = await updates.read();
      expect(state.accessRestricted(now), isTrue);
      expect(state.lastSuccess, isNull);
      expect(await runtime.scheduledRead(due), 'pending');
      expect(await runtime.scheduledRead(state.eligibleAt), 'pending');
      expect(boundary.portalReads, 1);
      expect(boundary.officialLogins, 0);
      expect(notified, 1);
      expect(await NoticeRepository(db).list(now), hasLength(1));
    },
  );

  test('verified student page skips portal only for this session', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.studyflow.mobile/education');
    final entries = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'loadEducation') {
        entries.add(call.arguments['reusePortal'] == true);
        return {
          'status': 'restricted',
          'reason': 'http',
          'phase': 'sso',
          'code': 412,
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final reader = EducationBoundary();
    final verified = EducationReadSession()..studentPageVerified();
    final first = await reader.readTerms(
      cancelled: () => false,
      session: verified,
    );
    expect(first.result.message, contains('教务单点登录 · HTTP 412'));
    await reader.readTerms(cancelled: () => false, session: verified);
    await reader.readTerms(cancelled: () => false);
    expect(entries, [false, true]);
  });
  test(
    'Android scheduled authentication failure never opens an Activity',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final boundary = _Boundary()..authenticationRequired = true;
      final updates = EducationUpdateRepository(db);
      await updates.configure(true, 1, datasets: {EducationDataset.exams});
      await updates.authenticated();
      var notified = 0;
      final runtime = EducationUpdateRuntime(
        db,
        boundary: boundary,
        clock: () => now,
        changed: () => fail('unexpected write'),
        noticeReady: () => notified++,
      );
      expect(
        await runtime.scheduledRead((await updates.read()).eligibleAt),
        'failed',
      );
      expect(notified, 1);
      expect(boundary.officialLogins, 0);
      expect((await updates.read()).lastSuccess, isNull);
      expect(await NoticeRepository(db).list(now), isNotEmpty);
    },
  );
  test(
    'Windows automatic update reuses the session and skips an out-of-date default term',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        reuseWindowsSession: true,
        changed: () {},
      )..setForeground(true);
      await updates.configure(true, 1, datasets: {EducationDataset.schedule});
      await updates.authenticated();
      final outside = DateTime(2027, 3, 1, 9);
      final report = await runtime.run(outside, immediate: true);
      expect(report.join(), contains('无法确认官方当前学期'));
      expect(boundary.collectedTerms, isEmpty);
      expect(boundary.officialLogins, 0);
      boundary.explicitCurrent = term.termId;
      await runtime.run(
        outside.add(const Duration(minutes: 40)),
        immediate: true,
      );
      expect(boundary.collectedTerms, [term.termId]);
      expect(boundary.officialLogins, 0);
    },
  );
  test(
    'background update holds unverified empty then withdraws on verified empty',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final items = DriftLocalItemRepository(database);
      var changes = 0;
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () => changes++,
      )..setForeground(true);
      await updates.configure(true, 1, datasets: {EducationDataset.exams});
      await updates.authenticated();
      await runtime.run(now, immediate: true);
      expect(await items.listActive(), hasLength(1));
      boundary.examOverride = const EducationPageResult('empty', stage: '读取');
      await runtime.run(now.add(const Duration(minutes: 36)), immediate: true);
      expect(await items.listActive(), hasLength(1));
      expect((await updates.read()).lastSuccess, now.millisecondsSinceEpoch);
      boundary.examOverride = EducationPageResult(
        'empty',
        stage: '读取',
        body: {
          'examComplete': true,
          'examTermId': boundary.collectedTerms.first,
          'examCount': 0,
          'examCapturedAt': DateTime.now().millisecondsSinceEpoch,
          'diagnosis': {
            'source': 'official_school',
            'ready': true,
            'route': '/student/for-std/exam-arrange/:detail',
          },
          'records': [],
          'emptyScope': 'unfinished',
        },
      );
      await runtime.run(now.add(const Duration(minutes: 76)), immediate: true);
      expect(await items.listActive(), isEmpty);
      expect(changes, 2);
    },
  );

  test(
    'resident Windows uses the existing session and reports expiry without signing in',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      var changes = 0;
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () => changes++,
      )..setForeground(false, backgroundAllowed: true);
      await updates.configure(true, 1, datasets: {EducationDataset.exams});
      await updates.authenticated();

      final report = await runtime.run(now, startup: true);
      expect(report, contains('Windows 驻留 · 检查现有官方会话'));
      expect(report.join(), contains('归并完成'));
      expect(boundary.officialLogins, 0);
      expect(changes, 1);
      expect((await updates.read()).lastSuccess, now.millisecondsSinceEpoch);
      expect(
        (await DriftLocalItemRepository(
          database,
        ).listImportedExams()).single.location,
        boundary.venue,
      );

      boundary.authenticationRequired = true;
      final later = now.add(const Duration(minutes: 35));
      final expired = await runtime.run(later);
      expect(expired.join(), contains('学校门户需要重新认证'));
      expect(boundary.officialLogins, 0);
      expect(changes, 1);
      final state = await updates.read();
      expect(state.lastSuccess, now.millisecondsSinceEpoch);
      expect(state.failureKind, 'authentication');
      expect(
        (await NoticeRepository(
          database,
        ).list(later)).map((notice) => notice.title),
        contains('教务会话需要重新登录'),
      );
    },
  );
  test(
    'catalog-only update remains incomplete and a later schedule repairs it',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final academic = AcademicRepository(database);
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () {},
      )..setForeground(true);
      await updates.configure(true, 1, datasets: {EducationDataset.schedule});
      await updates.authenticated();
      const lessons = [
        {
          'semester': {'id': 19},
          'nameZh': '合成课程',
          'code': 'FIXTURE-1',
        },
      ];
      boundary.scheduleResult = const EducationPageResult(
        'ok',
        stage: '读取',
        body: {
          'structured': {'lessons': lessons},
        },
      );

      final first = await runtime.run(now, immediate: true);
      expect(first, contains('课表 · 未采集到排课，已保留现有课程安排。'));
      expect(first.join(), contains('仅归并已通过校验的数据'));
      expect((await updates.read()).lastSuccess, isNull);
      final catalogCourse = (await academic.read()).of<CourseDetails>().single;
      expect((await academic.read()).of<CoursePattern>(), isEmpty);

      boundary.scheduleResult = EducationPageResult(
        'ok',
        stage: '读取',
        body: {
          'structured': {
            'lessons': lessons,
            'activities': [row()],
          },
        },
      );
      final later = now.add(const Duration(minutes: 2));
      final recovered = await runtime.run(later, immediate: true);
      expect(recovered.join(), contains('归并完成'));
      expect((await updates.read()).lastSuccess, later.millisecondsSinceEpoch);
      final snapshot = await academic.read();
      expect(snapshot.of<CourseDetails>().single.id, catalogCourse.id);
      expect(snapshot.of<CoursePattern>().single.parentId, catalogCourse.id);
    },
  );
  test(
    'unknown timetable term does not block history grades or mutate repeated data',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary()..missingTerm = true;
      final updates = EducationUpdateRepository(database);
      var writes = 0;
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () => writes++,
      )..setForeground(true);
      await updates.configure(true, 1);
      await updates.authenticated();
      final partial = await runtime.run(now, startup: true);
      expect(partial, containsAll(['课表 · 未执行', '考试 · 未执行']));
      final grades = (await AcademicRepository(
        database,
      ).read()).of<ImportedGradeSheet>();
      expect(
        grades.map((sheet) => sheet.data.termKey),
        unorderedEquals(['17', '18']),
      );
      expect(writes, 1);
      expect((await updates.read()).lastSuccess, isNull);
      await updates.configure(true, 1, datasets: {EducationDataset.grades});
      final later = now.add(const Duration(minutes: 40));
      await runtime.run(later);
      expect(boundary.gradeReads, 2);
      expect(writes, 1);
      expect((await updates.read()).lastSuccess, later.millisecondsSinceEpoch);
    },
  );

  test(
    'automation is opted in, keeps exam identity, and blocks only on confirmed authentication',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final exams = DriftLocalItemRepository(database);
      var changes = 0;
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () => changes++,
      );
      runtime.setForeground(true);
      await runtime.run(now, immediate: true);
      expect(boundary.portalReads, 0);
      await updates.configure(true, 1);
      await runtime.run(now);
      expect(boundary.portalReads, 0);
      await updates.authenticated();
      final first = await runtime.run(now);
      expect(first.join(), contains('归并完成'));
      final prior = (await exams.listImportedExams()).single;
      expect(prior.location, boundary.venue);
      expect(await NoticeRepository(database).list(now), isEmpty);
      boundary.venue = '测试考场 B202';
      await runtime.run(now.add(const Duration(minutes: 5)));
      expect(boundary.portalReads, 1);
      await runtime.run(now.add(const Duration(minutes: 31)));
      final after = (await exams.listImportedExams()).single;
      expect(after.id, prior.id);
      expect(after.location, boundary.venue);
      expect(
        (await NoticeRepository(database).list(now)).single.title,
        contains('考试地点更新'),
      );
      expect(changes, 2);
      boundary.networkFailure = true;
      await runtime.run(now.add(const Duration(minutes: 62)));
      expect((await updates.read()).blocked, isNull);
      expect((await updates.read()).failureKind, 'network');
      await runtime.run(now.add(const Duration(minutes: 65)));
      expect(boundary.portalReads, 3);
      boundary.networkFailure = false;
      boundary.authenticationRequired = true;
      final expired = now.add(const Duration(minutes: 95));
      await runtime.run(expired);
      expect((await updates.read()).blocked, 'authentication');
      await runtime.run(expired.add(const Duration(hours: 3)), immediate: true);
      expect(boundary.portalReads, 5);
      expect(await NoticeRepository(database).list(expired), hasLength(3));
    },
  );

  test(
    'restrictions preserve data, report each scope, and allow a later update',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () {},
      )..setForeground(true);
      await updates.authenticated();
      await updates.configure(true, 1);
      boundary.restricted = true;
      final denied = await runtime.run(now, startup: true);
      expect(denied, containsAll(['课表 · 未执行', '考试 · 未执行', '全部已发布成绩 · 未执行']));
      final restricted = await updates.read();
      expect(restricted.blocked, isNull);
      expect(restricted.failureKind, 'restricted');
      expect(restricted.lastSuccess, isNull);
      expect(restricted.retryNotBefore, isNotNull);
      boundary.restricted = false;
      final beforeRetry = now.add(const Duration(minutes: 1));
      expect((await updates.read()).automaticDue(beforeRetry), isFalse);
      await runtime.run(beforeRetry);
      expect((await updates.read()).lastSuccess, isNull);
      boundary.restrictGrades = true;
      final partial = await runtime.run(now.add(const Duration(minutes: 31)));
      expect(partial.join(), contains('仅归并已通过校验的数据'));
      expect(partial.join(), isNot(contains('归并完成')));
      expect((await updates.read()).lastSuccess, isNull);
      expect(await updates.lastRun(), partial);
      boundary.restrictGrades = false;
      final completedAt = now.add(const Duration(minutes: 62));
      final completed = await runtime.run(completedAt);
      expect(completed.join(), contains('校验完成 · 无数据变化'));
      expect(
        (await updates.read()).lastSuccess,
        completedAt.millisecondsSinceEpoch,
      );
    },
  );

  test(
    'cold start preserves an existing deadline and updates once at expiry',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final boundary = _Boundary();
      final updates = EducationUpdateRepository(database);
      final runtime = EducationUpdateRuntime(
        database,
        boundary: boundary,
        changed: () {},
      )..setForeground(true);
      await updates.authenticated();
      await updates.imported(now);
      final shortlyAfter = now.add(const Duration(minutes: 1));
      await runtime.run(shortlyAfter, startup: true);
      expect(boundary.portalReads, 0);
      await updates.configure(true, 1);
      await updates.configureScope(EducationDataset.schedule, false);
      await updates.configureScope(EducationDataset.grades, false);
      await runtime.run(shortlyAfter);
      expect(boundary.portalReads, 0);
      await runtime.run(shortlyAfter, startup: true);
      expect(boundary.portalReads, 0);
      final due = now.add(const Duration(minutes: 30));
      await runtime.run(due, startup: true);
      expect(boundary.portalReads, 1);
      expect((await updates.read()).lastSuccess, due.millisecondsSinceEpoch);
      expect(await updates.scopes(), {EducationDataset.exams});
    },
  );

  test(
    'each trigger enters the portal once, then reuses that read session',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final updates = EducationUpdateRepository(database);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.studyflow.mobile/education');
      final stages = <String>[];
      var loginReply = 'ready';
      late EducationUpdateRuntime runtime;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'authenticate':
            stages.add('官方登录');
            runtime.setForeground(false);
            Timer(
              const Duration(milliseconds: 10),
              () => runtime.setForeground(true),
            );
            stages.add('回调');
            return loginReply;
          case 'loadEducation':
            expect(stages.last, anyOf('回调', '刷新'));
            expect(call.arguments['reusePortal'] == true, stages.last == '回调');
            return 'loaded';
          case 'evalEducation':
            if ((call.arguments as String).endsWith(', "terms", null)')) {
              stages.add('刷新');
              return jsonEncode({
                'status': 'ok',
                'semesterScript':
                    "var semesters = JSON.parse('[${semester().body}]')",
              });
            }
            stages.add('成绩');
            return '{"status":"empty","gradeCoverage":"archive"}';
          case 'closeEducation':
            fail('官方窗口打开期间不应取消登录');
        }
        fail('Unexpected method: ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      runtime = EducationUpdateRuntime(database, changed: () {})
        ..setForeground(true);
      await updates.configure(true, 1, datasets: {EducationDataset.grades});
      await updates.authenticated();

      for (final trigger in ['冷启动', '周期更新', '回到前台', '手动更新']) {
        final at = now.add(Duration(hours: stages.length));
        final trace = await runtime.run(
          at,
          startup: trigger == '冷启动',
          resume: trigger == '回到前台',
          immediate: trigger == '手动更新',
        );
        expect(trace, contains('触发 · $trigger'));
        expect(stages.sublist(stages.length - 4), ['官方登录', '回调', '刷新', '成绩']);
        expect(trace, contains('校验完成 · 无数据变化。'));
        expect((await updates.read()).lastSuccess, at.millisecondsSinceEpoch);
      }
      final at = now.add(const Duration(days: 1));
      stages.clear();
      loginReply = 'restricted';
      await runtime.run(at, immediate: true);
      expect(stages, ['官方登录', '回调']);
      expect((await updates.read()).failureKind, 'restricted');
      await updates.authenticated(now: at);
      expect(await runtime.run(at, immediate: true), contains('未启动'));
      expect(stages.length, 2);
      await updates.authenticated(now: at, verifiedOfficialLogin: true);
      loginReply = 'ready';
      expect(await runtime.run(at, immediate: true), contains('校验完成 · 无数据变化。'));
      expect(await NoticeRepository(database).list(at), isEmpty);
    },
  );

  test(
    '16:40 success keeps the 17:10 deadline during 18:20 catch-up',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db);
      final initial = DateTime(2026, 12, 4, 16, 40);
      final deadline = DateTime(2026, 12, 4, 17, 10).millisecondsSinceEpoch;
      final resume = DateTime(2026, 12, 4, 18, 20);
      await repo.configure(true, 1, datasets: {EducationDataset.exams});
      await repo.imported(initial);
      await repo.recordRun(['触发 · 冷启动']);
      final opened = Completer<void>();
      final callback = Completer<String>();
      final boundary = _PausedLogin(opened, callback);
      final runtime = EducationUpdateRuntime(
        db,
        boundary: boundary,
        changed: () {},
      );
      await runtime.run(resume);
      expect(opened.isCompleted, false);
      runtime.setForeground(true);
      final run = runtime.run(resume, resume: true);
      await opened.future;
      final coalesced = runtime.run(resume, resume: true);
      expect(identical(run, coalesced), true);
      final waiting = await repo.read();
      expect(waiting.phase, 'authenticating');
      expect(waiting.nextDueAt, deadline);
      expect(waiting.lastSuccess, initial.millisecondsSinceEpoch);
      expect(waiting.lastAttempt, resume.millisecondsSinceEpoch);
      expect(await repo.lastRun(), contains('触发 · 回到前台'));
      callback.complete('ready');
      await run;
      final complete = await repo.read();
      expect(complete.phase, 'succeeded');
      expect(
        complete.nextDueAt,
        DateTime(2026, 12, 4, 18, 50).millisecondsSinceEpoch,
      );
    },
  );

  test(
    'no connection probe before the official callback, cancelled login preserves data',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final updates = EducationUpdateRepository(db);
      await updates.configure(true, 1);
      await updates.imported(now);
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final opened = Completer<void>();
      final callback = Completer<String>();
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method != 'authenticate') fail('unexpected data access');
        opened.complete();
        return callback.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final runtime = EducationUpdateRuntime(
        db,
        changed: () => fail('unexpected change'),
      )..setForeground(true);
      final later = now.add(const Duration(hours: 2));
      final run = runtime.run(later);
      await opened.future;
      runtime.setForeground(false);
      runtime.setForeground(true);
      final resume = runtime.run(later, resume: true);
      expect(methods, ['authenticate']);
      callback.complete('cancelled');
      expect(await run, contains('请在官方页面完成登录后重试'));
      await resume;
      expect(methods, ['authenticate']);
      final state = await updates.read();
      expect(state.lastSuccess, now.millisecondsSinceEpoch);
      expect(state.requiresUserLogin, true);
      expect(
        (await NoticeRepository(db).list(later)).single.title,
        contains('登录未完成'),
      );
    },
  );

  test(
    'a lost native close reply ends refresh, notifies once, and permits immediate retry',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final updates = EducationUpdateRepository(db);
      await updates.configure(true, 1, datasets: {EducationDataset.grades});
      await updates.authenticated();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.studyflow.mobile/education');
      final close = Completer<void>();
      final reachedClose = Completer<void>();
      var failClose = true;
      var alerts = 0;
      var logins = 0;
      var closes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'authenticate':
            logins++;
            closes = 0;
            return 'ready';
          case 'loadEducation':
            return 'loaded';
          case 'evalEducation':
            if ((call.arguments as String).endsWith(', "terms", null)')) {
              return jsonEncode({
                'status': 'ok',
                'semesterScript':
                    "var semesters = JSON.parse('[${semester().body}]')",
              });
            }
            return '{"status":"empty","gradeCoverage":"archive"}';
          case 'closeEducation':
            if (failClose && closes++ == 0) {
              if (!reachedClose.isCompleted) reachedClose.complete();
              await close.future;
              return null;
            }
            return null;
        }
        fail('Unexpected method ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final runtime = EducationUpdateRuntime(
        db,
        changed: () {},
        noticeReady: () => alerts++,
        boundary: EducationBoundary(
          cleanupTimeout: const Duration(milliseconds: 120),
        ),
      )..setForeground(true);
      final current = DateTime.now();
      final observedAt = DateTime(
        current.year,
        current.month,
        current.day - (current.hour < 9 ? 1 : 0),
        9,
      );
      final automatic = runtime.run(observedAt, resume: true);
      await reachedClose.future;
      expect((await updates.read()).phase, 'refreshing');
      expect(
        identical(runtime.run(observedAt, immediate: true), automatic),
        isTrue,
      );
      expect(await automatic, contains('刷新教务连接 · 等待超时'));
      final failed = await updates.read();
      expect(failed.phase, 'failed');
      expect(failed.failureKind, 'timeout');
      expect(failed.lastSuccess, isNull);
      expect(failed.requiresUserLogin, isFalse);
      expect(alerts, 1);
      const reminderChannel = MethodChannel('app.studyflow.mobile/reminders');
      final posted = <String>[];
      messenger.setMockMethodCallHandler(reminderChannel, (call) async {
        switch (call.method) {
          case 'rules':
            return jsonEncode(ReminderRules(enabled: true).toJson());
          case 'scheduled':
            return <String, String>{};
          case 'takeReceipts':
            return '{}';
          case 'pendingBusinessIds':
            return call.arguments;
          case 'businessNotices':
            posted.addAll(
              (call.arguments as List).map(
                (value) => jsonDecode(value as String)['title'] as String,
              ),
            );
            return null;
          case 'maintenance':
            return null;
        }
        fail('Unexpected method ${call.method}');
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(reminderChannel, null),
      );
      await AndroidReminderRuntime(db).update();
      expect(posted.single, contains('自动更新超时'));

      expect(
        (await NoticeRepository(db).list(observedAt)).single.title,
        contains('自动更新超时'),
      );
      final retry = observedAt.add(const Duration(hours: 4));
      await runtime.run(retry);
      expect(alerts, 1);
      expect(await NoticeRepository(db).list(observedAt), hasLength(1));
      failClose = false;
      expect(
        await runtime.run(retry, immediate: true),
        contains('校验完成 · 无数据变化。'),
      );
      close.complete();
      expect(logins, 3);
      expect((await updates.read()).phase, 'succeeded');
    },
  );

  test('a timed-out read cannot close the reader of its successor', () async {
    final db = StudyFlowDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = EducationUpdateRepository(db);
    await repo.configure(true, 1, datasets: {EducationDataset.grades});
    await repo.authenticated();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.studyflow.mobile/education');
    final lostLoad = Completer<String>();
    var runs = 0;
    var closures = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'authenticate':
          runs++;
          return 'ready';
        case 'loadEducation':
          if (runs == 1) return lostLoad.future;
          if (!lostLoad.isCompleted) lostLoad.complete('loaded');
          return 'loaded';
        case 'closeEducation':
          closures++;
          return null;
        case 'evalEducation':
          if ((call.arguments as String).endsWith(', "terms", null)')) {
            return jsonEncode({
              'status': 'ok',
              'semesterScript':
                  "var semesters = JSON.parse('[${semester().body}]')",
            });
          }
          return '{"status":"empty","gradeCoverage":"archive"}';
      }
      fail('Unexpected method ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final runtime = EducationUpdateRuntime(
      db,
      changed: () {},
      stageTimeout: const Duration(milliseconds: 180),
    )..setForeground(true);
    await runtime.run(now, resume: true);
    expect((await repo.read()).failureKind, 'timeout');
    expect(closures, 1);
    final retry = await runtime.run(
      now.add(const Duration(minutes: 1)),
      immediate: true,
    );
    expect(retry, contains('校验完成 · 无数据变化。'));
    expect(closures, 3);
    expect((await repo.read()).phase, 'succeeded');
  });

  test(
    'foreground recovery may become inactive after callback without canceling',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final updates = EducationUpdateRepository(db);
      await updates.configure(true, 1, datasets: {EducationDataset.exams});
      await updates.authenticated();
      final boundary = _Boundary();
      final refreshing = Completer<void>();
      var stages = 0;
      late EducationUpdateRuntime runtime;
      runtime = EducationUpdateRuntime(
        db,
        changed: () {},
        boundary: boundary,
        settled: () {
          if (++stages == 2) {
            runtime.setForeground(false, transient: true);
            refreshing.complete();
          }
        },
      )..setForeground(true);
      final future = runtime.run(now, resume: true);
      await refreshing.future;
      runtime.setForeground(true);
      expect(identical(runtime.run(now, resume: true), future), true);
      expect(await future, contains('官方登录回调 · 已就绪'));
      expect((await updates.read()).phase, 'succeeded');
      expect(boundary.portalReads, 1);
    },
  );

  test(
    'foreground resumption replaces a cancelled run without a false cooldown',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final updates = EducationUpdateRepository(database);
      await updates.configure(true, 1, datasets: {EducationDataset.grades});
      await updates.authenticated();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.studyflow.mobile/education');
      final firstStarted = Completer<void>();
      final firstReply = Completer<String>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'authenticate') return 'ready';
        if (call.method == 'loadEducation') {
          calls++;
          if (calls == 1) {
            firstStarted.complete();
            return firstReply.future;
          }
          return 'loaded';
        }
        if (call.method == 'evalEducation') {
          return '{"status":"empty","gradeCoverage":"archive"}';
        }
        if (!firstReply.isCompleted) firstReply.complete('cancelled');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final runtime = EducationUpdateRuntime(database, changed: () {})
        ..setForeground(true);
      final first = runtime.run(now);
      await firstStarted.future;
      runtime.setForeground(false);
      runtime.setForeground(true);
      final resumed = now.add(const Duration(seconds: 4));
      final next = runtime.run(resumed, resume: true);
      expect(await first, contains('已停止本次更新。'));
      expect(await next, contains('触发 · 回到前台'));
      expect(calls, 4);
      expect(
        (await updates.read()).lastSuccess,
        resumed.millisecondsSinceEpoch,
      );
    },
  );

  test(
    'synthetic diagnostic uses grade, adjustment and exam notification generators',
    () {
      final notices = preNoticeScenarios(now);
      expect(
        notices.map((notice) => notice.title),
        containsAll([
          contains('成绩待查收'),
          contains('调课'),
          contains('停课'),
          contains('考试地点更新'),
        ]),
      );
    },
  );
}
