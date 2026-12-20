import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/academic_repository.dart';
import '../data/collected_education.dart';
import '../data/education_update_state.dart';
import '../data/grade_import.dart';
import '../data/local_database.dart';
import '../data/notice_repository.dart';
import '../data/official_import.dart';
import '../data/sync/cloud/sync_scheduler.dart';
import '../domain/item_timing.dart';
import '../integrations/education_boundary.dart';
import 'cloud_sync_runtime.dart';
import 'providers.dart';

class _EducationInterrupted implements Exception {
  const _EducationInterrupted();
}

final educationUpdateRevisionProvider = StateProvider<int>((ref) => 0);

final educationUpdateRuntimeProvider = Provider<EducationUpdateRuntime>(
  (ref) => EducationUpdateRuntime(
    ref.watch(databaseProvider),
    reuseWindowsSession: Platform.isWindows,
    clock: DateTime.now,
    noticeReady: () {
      if (Platform.isAndroid) ref.read(reminderRuntimeProvider).kick();
      if (Platform.isWindows) ref.read(windowsReminderRuntimeProvider).kick();
    },
    settled: () => ref.read(educationUpdateRevisionProvider.notifier).state++,
    changed: () {
      ref.read(widgetRuntimeProvider).kick();
      if (Platform.isAndroid) ref.read(reminderRuntimeProvider).kick();
      if (Platform.isWindows) ref.read(windowsReminderRuntimeProvider).kick();
      ref.read(cloudSyncRuntimeProvider).trigger(SyncTrigger.educationImport);
    },
  ),
);

class EducationUpdateRuntime {
  EducationUpdateRuntime(
    this.database, {
    required this.changed,
    this.settled,
    EducationBoundary? boundary,
    this.clock,
    this.noticeReady,
    this.stageTimeout,
    this.reuseWindowsSession = false,
  }) : _education = boundary ?? EducationBoundary();

  final StudyFlowDatabase database;
  final void Function() changed;
  final void Function()? settled;
  final DateTime Function()? clock;
  final void Function()? noticeReady;
  final Duration? stageTimeout;
  final bool reuseWindowsSession;
  static const androidSchedule = MethodChannel(
    'app.studyflow.mobile/education-schedule',
  );
  Future<void> _scheduleTail = Future.value();

  Future<void> refreshSchedule() {
    if (!Platform.isAndroid) return Future.value();
    return _scheduleTail = _scheduleTail
        .then((_) async {
          final state = await EducationUpdateRepository(
            database,
          ).initializeSchedule();
          await androidSchedule.invokeMethod<void>(
            'reconcile',
            state.canSchedule
                ? {
                    'due': state.nextDueAt ?? 0,
                    'eligible': state.eligibleAt,
                    'running': state.inFlight,
                  }
                : null,
          );
        })
        .catchError((Object _) {
          // Foreground recovery still uses the database if scheduler registration fails.
        });
  }

  final EducationBoundary _education;
  bool _foreground = false;
  bool _officialWindow = false;
  Completer<void>? _foregroundReady;
  Completer<void>? _abort;
  int _manual = 0;
  DateTime? _deferredResume;
  Future<List<String>>? _run;

  bool _backgroundAllowed = false;
  bool _scheduled = false;
  int _jobGeneration = 0;
  bool get _canReadEducation => _foreground || _backgroundAllowed || _scheduled;

  // Only an already-attached Android engine can receive this request.
  // No foreground login, credential handling or manual-page takeover.
  Future<String> scheduledRead(int eligible) async {
    if (_foreground || _scheduled || _manual != 0 || _run != null) {
      return 'pending';
    }
    final generation = ++_jobGeneration;
    final updates = EducationUpdateRepository(database);
    final state = await updates.read();
    final now = clock?.call() ?? DateTime.now();
    if (generation != _jobGeneration ||
        _foreground ||
        _scheduled ||
        _manual != 0 ||
        _run != null ||
        !state.automaticDue(now) ||
        state.eligibleAt != eligible ||
        state.failureKind == 'authentication' ||
        state.inFlight) {
      return 'pending';
    }
    _scheduled = true;
    try {
      await run(now);
      final result = await updates.read();
      if (result.lastAttempt != now.millisecondsSinceEpoch) return 'pending';
      return switch (result.phase) {
        'succeeded' => 'updated',
        'failed' => 'failed',
        _ => 'pending',
      };
    } finally {
      _scheduled = false;
    }
  }

  void bindScheduledRead() {
    androidSchedule.setMethodCallHandler((call) async {
      if (call.method == 'scheduledRead') {
        return scheduledRead(call.arguments as int);
      }
      if (call.method == 'stopScheduledRead') {
        _jobGeneration++;
        if (_scheduled) _interrupt();
      }
      return null;
    });
  }

  void detachScheduledRead() {
    _jobGeneration++;
    androidSchedule.setMethodCallHandler(null);
    if (_scheduled) _interrupt();
  }

  void setForeground(
    bool value, {
    bool transient = false,
    bool backgroundAllowed = false,
  }) {
    _foreground = value;
    _backgroundAllowed = backgroundAllowed;
    if (_canReadEducation) {
      _foregroundReady?.complete();
      _foregroundReady = null;
    } else if (!transient && !_officialWindow) {
      _interrupt();
    }
  }

  void _interrupt() {
    final signal = _abort;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  Future<void> enterManual() async {
    _manual++;
    _interrupt();
    await _run;
  }

  void leaveManual() {
    _manual--;
    unawaited(refreshSchedule());
    if (_deferredResume case final DateTime deferred when _manual == 0) {
      _deferredResume = null;
      unawaited(run(clock?.call() ?? deferred, resume: true));
    }
  }

  Future<List<String>> run(
    DateTime now, {
    bool immediate = false,
    bool startup = false,
    bool resume = false,
  }) {
    if (!_canReadEducation || immediate && !_foreground || _manual != 0) {
      if (resume && _canReadEducation && _manual != 0) _deferredResume = now;
      return Future.value(['等待教务可运行且未被手动页面占用。']);
    }
    if (_run case final running?) {
      return _abort?.isCompleted == true
          ? running.then(
              (_) => run(
                now,
                immediate: immediate,
                startup: startup,
                resume: resume,
              ),
            )
          : running;
    }
    final abort = Completer<void>();
    _abort = abort;
    return _run =
        _update(
          now,
          abort,
          immediate: immediate,
          startup: startup,
          resume: resume,
        ).whenComplete(() {
          _run = null;
          _abort = null;
        });
  }

  Future<List<String>> _update(
    DateTime now,
    Completer<void> abort, {
    required bool immediate,
    required bool startup,
    required bool resume,
  }) async {
    final status = <String>[];
    final updates = EducationUpdateRepository(database);
    bool expired = false;
    bool cancelled() => abort.isCompleted;
    bool stopReader() => expired || cancelled();
    String stage = '任务启动';

    Future<T> wait<T>(Future<T> operation, Duration limit) => Future.any<T>([
      operation,
      abort.future.then<T>((_) => throw const _EducationInterrupted()),
    ]).timeout(stageTimeout ?? limit);

    Future<void> waitUntilReadable() async {
      if (cancelled()) throw const _EducationInterrupted();
      if (!_canReadEducation) {
        final resumed = _foregroundReady ??= Completer<void>();
        await wait(resumed.future, const Duration(seconds: 30));
      }
      if (cancelled()) throw const _EducationInterrupted();
    }

    Future<void> publish(String phase, String label) async {
      stage = label.replaceFirst(' · 已开始', '');
      status.add(label);
      await updates.setStage(now, phase, status);
      settled?.call();
    }

    EducationUpdateState? previous;
    final session = EducationReadSession(
      runtimeOwnsCancellation: true,
      backgroundWindows: reuseWindowsSession && !_foreground,
    );
    var businessChanged = false;
    try {
      await updates.recoverInterrupted();
      if (cancelled()) throw const _EducationInterrupted();
      unawaited(refreshSchedule());
      previous = await updates.beginAutomatic(now, immediate: immediate);
      if (previous == null) {
        final state = await updates.read();
        final skipped = [
          if (immediate) "触发 · 手动更新",
          if (immediate) "未启动",
          switch (state.blocked) {
            'authentication' => '请在官方页面重新登录后更新。',
            _ when state.failureKind == 'restricted' =>
              '学校页面限制了访问，请等到下次可更新时再试。',
            _ when !state.authenticatedOnce => '请先在学校官方页面完成首次认证。',
            _ => '尚未到自动更新时间。',
          },
        ];
        if (immediate) {
          if (!state.inFlight && state.phase != 'failed') {
            await updates.recordRun(skipped);
          }
          settled?.call();
        }
        return skipped;
      }
      status.add(
        immediate
            ? "触发 · 手动更新"
            : _scheduled
            ? '触发 · Android 后台任务'
            : startup
            ? "触发 · 冷启动"
            : resume
            ? "触发 · 回到前台"
            : "触发 · 周期更新",
      );
      final openOfficialLogin =
          !_scheduled &&
          _foreground &&
          (!reuseWindowsSession || previous.failureKind == 'authentication');
      if (openOfficialLogin) {
        await publish('authenticating', '已启动 · 官方登录');
        unawaited(refreshSchedule());
      }
      await waitUntilReadable();
      if (openOfficialLogin) {
        late final String login;
        _officialWindow = true;
        try {
          login = await wait(
            _education.officialLogin(),
            const Duration(minutes: 3),
          );
          status.add(
            login == 'ready' ? '官方登录回调 · 已就绪' : '官方登录回调 · 未完成，请通过官方账号登录。',
          );
          if (!_canReadEducation) {
            await publish('authenticating', '等待应用恢复前台');
          }
          await waitUntilReadable();
        } on TimeoutException {
          await _cleanup(_education.cancelOfficialLogin);
          rethrow;
        } on _EducationInterrupted {
          await _cleanup(_education.cancelOfficialLogin);
          rethrow;
        } finally {
          _officialWindow = false;
        }
        if (login != 'ready') {
          final failure = EducationPageResult(
            login == 'restricted' ? 'restricted' : 'login_incomplete',
            stage: '官方登录',
          );
          status.add(failure.message);
          await updates.observed(failure, now);
          return status;
        }
        if (Platform.isAndroid) session.studentPageVerified();
      } else {
        status.add(
          _scheduled
              ? 'Android 后台 · 检查现有官方会话'
              : _foreground
              ? 'Windows · 检查现有官方会话'
              : 'Windows 驻留 · 检查现有官方会话',
        );
      }
      await publish('refreshing', '刷新教务连接 · 已开始');
      await waitUntilReadable();
      final selected = await updates.scopes();
      final termCatalog = await wait(
        _education.readTerms(cancelled: stopReader, session: session),
        const Duration(minutes: 4),
      );
      if (cancelled()) return [...status, '已停止本次更新。'];
      final terms = termCatalog.terms;
      final result = termCatalog.result;
      final catalogRead =
          (terms.isNotEmpty || result.available) &&
          !result.stopsCollection &&
          !result.transportFailure;
      status.add('学期目录 · ${catalogRead ? '读取完成' : result.message}');
      if (!catalogRead) {
        await updates.observed(result, now);
        if (session.backgroundWindows && result.restricted) {
          status.add('学校限制了本次后台读取。可打开学序，通过官方门户认证后使用手动导入。');
        }
        status.addAll(selected.map((kind) => '${kind.label} · 未执行'));
        return status;
      }
      await updates.authenticated(now: now);
      final today = civilDay(now);
      final currentId = termCatalog.result.body['currentTermId'];
      final dateMatches = terms.where(
        (term) =>
            !today.isBefore(term.startDate) && !today.isAfter(term.endDate),
      );
      final term =
          terms.where((term) => term.termId == currentId).firstOrNull ??
          dateMatches
              .where((term) => term.termId == termCatalog.selected)
              .firstOrNull ??
          dateMatches.singleOrNull;
      if (term == null &&
          selected.any((kind) => kind != EducationDataset.grades)) {
        const failure = EducationPageResult(
          'current_term_unavailable',
          stage: '读取',
        );
        await updates.observed(failure, now);
        status.add(failure.message);
      }
      final results = <EducationDataset, EducationPageResult>{};
      for (final kind in selected) {
        if (cancelled()) return [...status, '已停止本次更新。'];
        if (term == null && kind != EducationDataset.grades) continue;
        await publish('collecting', '数据采集 · ${kind.label}');
        await waitUntilReadable();
        final result = await wait(
          kind == EducationDataset.grades
              ? _education.collectGrades(
                  terms: terms,
                  cancelled: stopReader,
                  session: session,
                )
              : _education.collect(
                  kind,
                  term!.termId,
                  cancelled: stopReader,
                  session: session,
                ),
          kind == EducationDataset.grades
              ? const Duration(minutes: 10)
              : const Duration(minutes: 4),
        );
        if (cancelled()) return [...status, '已停止本次更新。'];
        if (result.available) await updates.authenticated(now: now);
        await updates.observed(result, now);
        if (results.isEmpty && session.diagnostic != null) {
          status.add(session.diagnostic!);
        }
        status.add('${kind.label} · ${result.message}');
        if (result.scheduleDiagnostic case final String diagnostic
            when kind == EducationDataset.schedule) {
          status.add(diagnostic);
        }
        results[kind] = result;
        if (result.stopsCollection) break;
      }
      status.addAll(
        selected
            .difference(results.keys.toSet())
            .map((kind) => '${kind.label} · 未执行'),
      );
      await publish('comparing', '数据比对 · 已开始');
      await waitUntilReadable();
      final comparison = Stopwatch()..start();
      void checkCommit() {
        if (cancelled()) throw const _EducationInterrupted();
        if (comparison.elapsed >= const Duration(minutes: 2)) {
          throw TimeoutException('数据比对');
        }
      }

      await database.transaction(() async {
        checkCommit();
        final consent = await updates.read();
        if (cancelled() || (!immediate && !consent.automatic)) return;
        final enabled = await updates.scopes();
        final payload = CollectedEducation(term, {
          for (final entry in results.entries)
            if (enabled.contains(entry.key) &&
                (entry.value.available || entry.value.status == 'partial'))
              entry.key: entry.value,
        });
        final official = OfficialImportService(database);
        final grades = GradeImportService(AcademicRepository(database));
        final plan = await official.preview(
          semester: payload.semester,
          timetable: payload.timetable,
          catalog: payload.catalog,
          exams: payload.exams,
          examTermId: term?.termId,
          now: now,
          partialSchedule: true,
        );
        GradeImportPreview? gradePlan;
        try {
          if (payload.grades != null ||
              payload.gradePage?.status == 'grades_empty') {
            gradePlan = await grades.preview(
              grades: payload.grades,
              source: 'official',
              termLabels: payload.gradeLabels,
              partial: payload.gradePage?.available != true,
            );
          }
        } on FormatException {
          status.add('成绩校验失败 · 保留上次成绩。');
        }
        status.add(
          '对比 · 收到课程 ${plan.receivedCourses} 条，匹配后无变化 ${plan.unchangedCourseSources.length} 条，待写入 ${plan.courses.length} 条。考试待写入 ${plan.exams.length} 条，待撤回 ${plan.withdrawals.length} 条，成绩待更新 ${gradePlan?.changes.length ?? 0} 组。',
        );
        checkCommit();
        final scheduleResult = results[EducationDataset.schedule];
        final scheduleProblem = plan.scheduleCoverage.problem;
        final scheduleRejected =
            enabled.contains(EducationDataset.schedule) &&
            (scheduleResult?.available == true ||
                scheduleResult?.status == 'partial') &&
            scheduleProblem != null;
        final rejected = <EducationDataset>{
          if (scheduleRejected) EducationDataset.schedule,
          if (enabled.contains(EducationDataset.exams) &&
              (results[EducationDataset.exams]?.status == 'ok' &&
                      plan.receivedExams == 0 ||
                  results[EducationDataset.exams]?.status == 'empty' &&
                      payload.exams is! VerifiedExamList ||
                  plan.examMatchCounts.keys.any(
                    const {
                      'expiredSnapshot',
                      'invalidTime',
                      'unknownName',
                      'conflictingCode',
                      'ambiguousReschedule',
                      'ambiguousActiveSameSource',
                      'conflictingIncomingRows',
                      'keptEditedIdentity',
                    }.contains,
                  )))
            EducationDataset.exams,
          if (results[EducationDataset.grades]?.available == true &&
              (gradePlan == null ||
                  gradePlan.skipped > 0 ||
                  gradePlan.held > 0))
            EducationDataset.grades,
        };
        for (final kind in rejected) {
          status.add(
            kind == EducationDataset.schedule
                ? '${kind.label} · $scheduleProblem'
                : '${kind.label} · 校验未完整通过，保留原有记录。',
          );
        }
        final complete =
            rejected.isEmpty &&
            enabled.every(
              (kind) =>
                  results[kind]?.available == true &&
                  (kind != EducationDataset.grades || gradePlan != null),
            );
        final mergeLabel = complete ? '归并完成' : '仅归并已通过校验的数据';
        if (plan.canImport || gradePlan?.canImport == true) {
          businessChanged = true;
          final notices = NoticeRepository(database);
          final prior = (await notices.list(
            now,
          )).map((notice) => notice.id).toSet();
          if (plan.canImport) {
            await official.apply(plan, now: now, activateCurrentTerm: false);
          }
          if (gradePlan case final preview? when preview.canImport) {
            await grades.apply(preview);
          }
          final created = (await notices.list(
            now,
          )).where((notice) => !prior.contains(notice.id)).length;
          status.add('$mergeLabel · 新增通知 $created 条。');
        } else {
          status.add(complete ? '校验完成 · 无数据变化。' : '本次更新未全部完成 · 无可写入的变化。');
        }
        checkCommit();
        if (complete) {
          await updates.imported(clock?.call() ?? now);
          checkCommit();
        } else if (rejected.isNotEmpty) {
          await updates.observed(
            const EducationPageResult('parse_error', stage: '校验'),
            now,
          );
        }
      });
      if (!cancelled() && businessChanged) changed();
      return status;
    } on _EducationInterrupted {
      status.add('已停止本次更新。');
      return status;
    } catch (error) {
      if (error is TimeoutException) {
        expired = true;
        status.add('$stage · 等待超时');
      }
      if (!cancelled() && previous != null) {
        try {
          await updates.observed(
            EducationPageResult(
              expired ? 'update_timeout' : 'update_failed',
              stage: stage,
            ),
            now,
          );
        } catch (_) {
          // The original operation may have failed because storage is unavailable.
        }
      }
      status.add('教务更新未完成，保留上次成功时间。');
      return status;
    } finally {
      if (previous != null) {
        try {
          if (stopReader()) await _cleanup(_education.close);
          if (cancelled()) status.add('已停止本次更新，等待补更。');
          final notify = await updates.finishAttempt(
            now,
            clock?.call() ?? now,
            cancelled(),
            status,
            notifyFailure: !immediate,
          );
          if (notify) noticeReady?.call();
          settled?.call();
          unawaited(refreshSchedule());
        } catch (_) {
          // Status storage can fail independently of the import.
        }
      }
    }
  }

  Future<void> _cleanup(Future<void> Function() operation) async {
    try {
      await operation().timeout(stageTimeout ?? const Duration(seconds: 5));
    } catch (_) {
      // Native dispatch may already be detached. The finished run no longer owns it.
    }
  }
}
