import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/developer_mode.dart';
import '../../app/education_update_runtime.dart';
import '../../app/cloud_sync_runtime.dart';
import '../../data/official_import.dart';
import '../../data/collected_education.dart';
import '../../data/local_database.dart';
import '../../data/local_repositories.dart';
import '../../data/education_update_state.dart';
import '../../data/grade_import.dart';
import '../../data/sync/cloud/sync_scheduler.dart';
import '../../domain/academic_projection.dart';
import '../../domain/item_timing.dart';
import '../../domain/jwxt/jwxt_parser.dart' as jwxt;
import '../../domain/local_item.dart';
import '../../integrations/education_boundary.dart';
import 'academic_page.dart';

class EducationImportPage extends ConsumerStatefulWidget {
  const EducationImportPage({super.key, this.studentPageAt});
  final DateTime? studentPageAt;

  @override
  ConsumerState<EducationImportPage> createState() =>
      _EducationImportPageState();
}

class _EducationImportPageState extends ConsumerState<EducationImportPage> {
  final _education = EducationBoundary();
  late final EducationUpdateRuntime _automation;
  EducationUpdateRepository get _updates =>
      EducationUpdateRepository(ref.read(databaseProvider));
  final _semester = TextEditingController();
  final _courses = TextEditingController();
  final _exams = TextEditingController();
  final _kinds = EducationDataset.values.toSet();
  final _results = <EducationDataset, EducationPageResult>{};
  List<jwxt.TermRef> _terms = const [];
  jwxt.TermRef? _selected;
  EducationDataset? _reading;
  bool _connected = false;
  DateTime? _catalogVerified;

  Future<bool> _restricted() async {
    if (!Platform.isAndroid) return false;
    final state = await _updates.read();
    if (!mounted) return true;
    if (!state.accessRestricted(DateTime.now())) return false;
    setState(() => _status = '学校限制了访问，本次已停止，请等到下次可更新时再试。');
    return true;
  }

  bool _termsReady = false;
  bool get _ready => _connected && _termsReady;
  bool _fetching = false;
  bool _cancelled = false;
  bool _busy = false;
  Completer<void>? _manualTask;
  bool _diagnoseExams = false;
  Map<String, Object?>? _examDiagnostics;
  String? _status;
  List<EffectiveLesson> _unplacedLessons = const [];

  @override
  void initState() {
    super.initState();
    _automation = ref.read(educationUpdateRuntimeProvider);
    final ready = _automation.enterManual();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          _run(() async {
            await ready;
            if (mounted) {
              final verified = widget.studentPageAt;
              await _refreshTerms(
                verifiedOfficialLogin:
                    verified != null &&
                    DateTime.now().difference(verified) <
                        const Duration(minutes: 2),
              );
            }
          }),
        );
      }
    });
  }

  @override
  void dispose() {
    _cancelled = true;
    if (_fetching) unawaited(_education.close().catchError((Object _) {}));
    if (_manualTask case final task?) {
      unawaited(task.future.whenComplete(_automation.leaveManual));
    } else {
      _automation.leaveManual();
    }
    _semester.dispose();
    _courses.dispose();
    _exams.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
      _unplacedLessons = const [];
    });
    final task = _manualTask = Completer<void>();
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _status = error.message);
    } catch (_) {
      if (mounted) setState(() => _status = '操作未完成，已有数据保持原样。');
    } finally {
      _manualTask = null;
      task.complete();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshTerms({bool verifiedOfficialLogin = false}) async {
    if (await _restricted()) return;
    _catalogVerified = null;
    final session = EducationReadSession();
    if (Platform.isAndroid && verifiedOfficialLogin) {
      session.studentPageVerified();
    }
    final catalog = await _education.readTerms(
      cancelled: () => !mounted,
      session: session,
    );
    if (!mounted) return;
    final previous = _selected?.termId;
    final today = civilDay(DateTime.now());
    final terms = catalog.terms;
    final result = catalog.result;
    final connected =
        !result.stopsCollection &&
        (verifiedOfficialLogin && !Platform.isAndroid ||
            (terms.isNotEmpty || result.available) && !result.transportFailure);
    if (connected && terms.isNotEmpty) _catalogVerified = DateTime.now();
    if (connected && !result.transportFailure && !verifiedOfficialLogin) {
      await _updates.authenticated(now: DateTime.now());
    } else if (!connected || result.transportFailure) {
      await _updates.observed(result, DateTime.now());
    }
    if (!mounted) return;
    final selected =
        terms.where((term) => term.termId == previous).firstOrNull ??
        terms
            .where(
              (term) =>
                  !today.isBefore(term.startDate) &&
                  !today.isAfter(term.endDate),
            )
            .firstOrNull ??
        terms.where((term) => term.termId == catalog.selected).firstOrNull ??
        terms.firstOrNull;
    setState(() {
      _connected = connected;
      _termsReady = terms.isNotEmpty;
      if (_ready) {
        _terms = terms;
        _selected = selected;
        if (selected?.termId != previous) {
          _results.clear();
          _examDiagnostics = null;
        }
      }
      _status = _ready
          ? null
          : result.transportFailure
          ? result.message
          : _connected
          ? '当前未识别到可导入学期，可刷新后重试。'
          : result.requiresManualAuthentication
          ? '请在学校官方页面登录。'
          : result.message;
    });
  }

  Future<void> _login() => _run(() async {
    if (await _restricted()) return;
    final login = await _education.officialLogin();
    if (Platform.isAndroid && login == 'restricted') {
      const failure = EducationPageResult('restricted', stage: '官方登录');
      await _updates.observed(failure, DateTime.now());
      if (mounted) setState(() => _status = failure.message);
      return;
    }
    if (login == 'ready' && mounted) {
      await _updates.authenticated(
        now: DateTime.now(),
        verifiedOfficialLogin: true,
      );
      if (!mounted) return;
      setState(() {
        _connected = true;
        _termsReady = false;
        _status = '已登录，正在读取可导入学期。';
      });
      await _refreshTerms(verifiedOfficialLogin: true);
    } else if (mounted) {
      setState(() => _status = '登录未完成。');
    }
  });

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('退出本机教务会话？'),
        content: const Text('将清除 StudyFlow 浏览器中的门户和教务登录状态。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _education.signOut();
      await _updates.signedOut();
      if (mounted) {
        setState(() {
          _connected = false;
          _termsReady = false;
          _selected = null;
          _terms = const [];
          _results.clear();
          _examDiagnostics = null;
          _status = '已退出教务。';
        });
      }
    });
  }

  jwxt.RawPayload? _payload(TextEditingController entry, String label) =>
      entry.text.trim().isEmpty
      ? null
      : jwxt.RawPayload(body: entry.text, source: label);

  List<EducationDataset> get _unfinished =>
      _kinds.where((kind) => _results[kind]?.available != true).toList();

  bool get _canPreviewCollected =>
      _results.values.any((result) => result.hasRecords) ||
      _results[EducationDataset.exams]?.status == 'empty';

  Future<void> _collect() => _run(() async {
    if (await _restricted()) return;
    final term = _selected;
    if (term == null) return;
    final remaining = _unfinished;
    final queue = remaining.isEmpty ? _kinds.toList() : remaining;
    setState(() {
      if (remaining.isEmpty) _results.clear();
      _fetching = true;
      _cancelled = false;
      _examDiagnostics = null;
    });
    final session = EducationReadSession();
    final verified = _catalogVerified;
    _catalogVerified = null;
    if (Platform.isAndroid &&
        verified != null &&
        DateTime.now().difference(verified) < const Duration(minutes: 2)) {
      session.studentPageVerified();
    }
    try {
      for (final kind in queue) {
        if (_cancelled || !mounted) return;
        setState(() => _reading = kind);
        bool cancelled() => !mounted || _cancelled;
        final data = kind == EducationDataset.grades
            ? await _education.collectGrades(
                terms: _terms,
                cancelled: cancelled,
                session: session,
              )
            : await _education.collect(
                kind,
                term.termId,
                cancelled: cancelled,
                session: session,
                examDiagnostics: _diagnoseExams,
              );
        if (_cancelled || !mounted) return;
        await _updates.observed(data, DateTime.now());
        if (_cancelled || !mounted) return;
        setState(() {
          _results[kind] = data;
          if (_diagnoseExams && kind == EducationDataset.exams) {
            _examDiagnostics = _examCaptureSummary(data);
          }
          if (data.needsLogin) {
            _connected = false;
            _status = '教务会话已过期。重新登录后可继续获取。';
          }
        });
        if (data.stopsCollection) break;
      }
    } finally {
      if (mounted) {
        setState(() {
          _fetching = false;
          _reading = null;
        });
      }
    }
    if (!_cancelled && mounted && _canPreviewCollected) {
      await _previewCollected();
    }
  });

  Future<void> _cancel() async {
    setState(() {
      _cancelled = true;
      _results.clear();
      _examDiagnostics = null;
      _status = '已取消本次获取。';
    });
    await _education.close();
  }

  Map<String, Object?> _examCaptureSummary(EducationPageResult page) {
    final raw = page.body['examTrace'];
    final trace = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    final columns = trace['columns'];
    final rows = trace['rows'];
    final records = page.records;
    return {
      'version': 1,
      'result': page.message,
      'visibleTables': trace['visibleTables'] is int
          ? trace['visibleTables']
          : null,
      'examTable': trace['examTable'] == true,
      'structuredResponseObserved': false,
      'termScoped': page.body['termScoped'] == true,
      'columns': {
        if (columns is Map)
          for (final key in [
            'examCampus',
            'examBuilding',
            'examRoom',
            'location',
            'time',
            'examDate',
          ])
            if (columns[key] is int) key: columns[key],
      },
      'rows': [
        if (rows is List)
          for (final row in rows.whereType<Map>().take(24))
            {
              for (final key in ['timeCell', 'record'])
                if (row[key] is int) key: row[key],
              for (final key in [
                'room',
                'building',
                'campus',
                'timeCellVenue',
                'completeVenueSpans',
                'venueColumn',
                'capturedLocation',
              ])
                key: row[key] == true,
              'cells': [
                if (row['cells'] is List)
                  for (final cell
                      in (row['cells'] as List).whereType<Map>().take(20))
                    {
                      for (final key in ['visible', 'text', 'title', 'aria'])
                        key: cell[key] == true,
                      'childText': cell['childText'] is int
                          ? cell['childText']
                          : 0,
                    },
              ],
            },
      ],
      'capturedRows': records.length,
      'capturedWithVenue': records
          .where((row) => jwxt.nullIfBlank(row['location']) != null)
          .length,
    };
  }

  Future<void> _readOfficialGrades() => _run(() async {
    if (await _restricted()) return;
    final result = await _education.collectGrades(
      terms: _terms,
      cancelled: () => !mounted,
      manual: true,
    );
    if (!mounted || result.status == 'cancelled') return;
    await _updates.observed(result, DateTime.now());
    if (!mounted) return;
    setState(() {
      _results[EducationDataset.grades] = result;
      if (result.needsLogin) {
        _connected = false;
        _status = '教务会话已过期。请重新登录。';
      }
    });
    if (result.hasRecords) await _previewCollected(gradesOnly: true);
  });

  bool _campusOnly(String? location) =>
      location != null && RegExp(r'^[^\s]{1,12}校区$').hasMatch(location);

  Future<Map<String, LocalItem>> _uniqueActiveExams(
    StudyFlowDatabase db,
  ) async {
    final groups = <String, List<LocalItem>>{};
    for (final item in await DriftLocalItemRepository(db).listImportedExams()) {
      if (item.sourceRecordId case final key?
          when item.deletedAtUtcMs == null) {
        groups.putIfAbsent(key, () => []).add(item);
      }
    }
    return {
      for (final entry in groups.entries) entry.key: ?entry.value.singleOrNull,
    };
  }

  Future<void> _previewCollected({bool gradesOnly = false}) async {
    final term = _selected;
    if (term == null) return;
    final payload = CollectedEducation(
      term,
      gradesOnly
          ? {EducationDataset.grades: _results[EducationDataset.grades]}
          : _results,
    );
    final gradesPayload = payload.grades;
    final gradeLabels = payload.gradeLabels;
    final gradePage = payload.gradePage;
    final parsedGrades = gradesPayload == null
        ? null
        : jwxt.parseGradeSheets(jwxt.RawPayload(body: gradesPayload)).value;
    final previews = <Map<String, dynamic>>[
      for (final sheet in parsedGrades?.sheets ?? const <jwxt.GradeSheet>[])
        for (final grade in sheet.grades)
          {
            'courseName': grade.name,
            'rawGrade': grade.scoreText ?? '成绩未显示',
            'termLabel':
                gradeLabels[sheet.termId] ??
                (sheet.termId == jwxt.unclassifiedGradeTerm
                    ? '未分类'
                    : '教务学期 ${sheet.termId}'),
          },
    ];
    await _showPreview(
      semester: payload.semester,
      timetable: payload.timetable,
      catalog: payload.catalog,
      exams: payload.exams,
      examTermId: term.termId,
      examDiagnostics: !gradesOnly && _results[EducationDataset.exams] != null
          ? _examDiagnostics
          : null,
      grades: gradesPayload,
      gradeRows: previews,
      gradeLabels: gradeLabels,
      partialGrades: gradePage?.status == 'partial',
      notices: [
        if (!gradesOnly &&
            _results[EducationDataset.exams]?.status == 'empty' &&
            payload.exams is! VerifiedExamList)
          '考试列表为空，但未能确认查询范围和完整性，已保留原安排。',
        for (final entry in _results.entries)
          if ((!gradesOnly || entry.key == EducationDataset.grades) &&
              !entry.value.available)
            '${entry.key.label} · ${entry.value.message}',
        if (gradePage?.body['failedTerms'] case final int count when count > 0)
          '有 $count 个成绩学期未完成获取。',
        if (gradePage?.body['skipped'] case final int count when count > 0)
          '已跳过 $count 条无法识别的成绩。',
        if (payload.examsOutsideTerm > 0)
          '有 ${payload.examsOutsideTerm} 条考试无法按学期归属，已跳过。',
      ],
      partial: true,
    );
  }

  Future<void> _preview() => _run(() async {
    if ([
      _semester,
      _courses,
      _exams,
    ].any((entry) => entry.text.length > 4000000)) {
      throw const FormatException('单份资料过大，请选择单个学期或考试页。');
    }
    final semester = _payload(_semester, 'semester');
    final timetable = _payload(_courses, 'timetable');
    final exams = _payload(_exams, 'exam');
    _semester.clear();
    _courses.clear();
    _exams.clear();
    await _showPreview(semester: semester, timetable: timetable, exams: exams);
  });

  Future<void> _showPreview({
    jwxt.RawPayload? semester,
    jwxt.RawPayload? timetable,
    jwxt.RawPayload? catalog,
    jwxt.RawPayload? exams,
    String? examTermId,
    Map<String, Object?>? examDiagnostics,
    String? grades,
    List<Map<String, dynamic>> gradeRows = const [],
    Map<String, String> gradeLabels = const {},
    bool partialGrades = false,
    List<String> notices = const [],
    bool partial = false,
  }) async {
    final db = ref.read(databaseProvider);
    final data = OfficialImportService(db);
    final gradeService = GradeImportService(
      ref.read(academicRepositoryProvider),
    );
    GradeImportPreview? gradePlan;
    String? gradeProblem;
    if (grades != null) {
      try {
        gradePlan = await gradeService.preview(
          grades: grades,
          source: 'official',
          termLabels: gradeLabels,
          partial: partialGrades,
        );
      } on FormatException catch (error) {
        gradeProblem = error.message;
      }
    }
    final now = DateTime.now();
    final plan = await data.preview(
      semester: semester,
      timetable: timetable,
      catalog: catalog,
      exams: exams,
      examTermId: examTermId,
      now: now,
      partialSchedule: partial,
    );
    final parsed = examDiagnostics != null && exams != null
        ? jwxt.parseExamArrangement(exams)
        : null;
    final parsedExams = parsed?.value ?? const <jwxt.ParsedExam>[];
    if (examDiagnostics != null) {
      final stored = await _uniqueActiveExams(db);
      examDiagnostics.addAll({
        'dartParsedRows': parsedExams.length,
        'dartWithVenue': parsedExams
            .where((row) => row.location != null)
            .length,
        'parserCodes':
            parsed?.report.diagnostics
                .map((d) => d.code.code)
                .toSet()
                .toList() ??
            const [],
        'plannedWrites': plan.exams.length,
        'plannedWithVenue': plan.exams
            .where((write) => write.incoming.location != null)
            .length,
        'plannedMatchedExisting': plan.exams
            .where((write) => write.previous != null)
            .length,
        'plannerMatches': plan.examMatchCounts,
        'dartCampusOnly': parsedExams
            .where((row) => _campusOnly(row.location))
            .length,
        'priorMatched': parsedExams
            .where((row) => stored.containsKey(row.sourceId))
            .length,
        'priorSameVenue': parsedExams
            .where(
              (row) =>
                  row.location != null &&
                  stored[row.sourceId]?.location == row.location,
            )
            .length,
        'priorCampusOnly': parsedExams
            .where((row) => _campusOnly(stored[row.sourceId]?.location))
            .length,
        'confirmed': false,
      });
    }
    if (!mounted) return;
    final hasWrites = plan.canImport || gradePlan?.canImport == true;
    final today = civilDay(now);
    final term = plan.term;
    final canActivate =
        plan.courses.any((course) => course.patterns.isNotEmpty) &&
        term != null &&
        !today.isBefore(term.startDate) &&
        !today.isAfter(term.endDate);
    var activate = canActivate;
    final examUpdates = plan.exams.where((row) => row.previous != null).length;
    final examMatches = plan.examMatchCounts;
    final examHeld = [
      'ambiguousActiveSameSource',
      'ambiguousReschedule',
      'conflictingIncomingRows',
      'keptEditedIdentity',
    ].fold(0, (count, key) => count + (examMatches[key] ?? 0));
    final reviewNotes = [...plan.warnings, ...notices, ?gradeProblem];
    final scheduleProblem = timetable != null || catalog != null
        ? plan.scheduleCoverage.problem
        : null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('教务导入预览'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (term != null)
                    Text(
                      '${term.nameZh ?? term.startYear} · '
                      '${civilKey(term.startDate)} 至 ${civilKey(term.endDate)}',
                    ),
                  if (partial)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('仅导入当前页可识别的记录，历史记录保留。'),
                    ),
                  if (scheduleProblem != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(scheduleProblem),
                    ),
                  _ImportSection(
                    label: '课程',
                    icon: Icons.calendar_view_week_outlined,
                    received: timetable == null && catalog == null
                        ? null
                        : plan.receivedCourses,
                    added: plan.courses.length - plan.updatedCourses,
                    updated:
                        plan.updatedCourses -
                        plan.unchangedCourseSources.length,
                    unchanged: plan.unchangedCourseSources.length,
                    held: plan.receivedCourses - plan.courses.length,
                    details: [
                      for (final course in plan.courses)
                        if (!plan.unchangedCourseSources.contains(
                          course.sourceId,
                        ))
                          ListTile(
                            dense: true,
                            title: Text(
                              jwxt.officialCourseTitle(course.details.name),
                            ),
                            subtitle: Text(
                              '${course.patterns.length} 组有明确周次的安排',
                            ),
                          ),
                    ],
                  ),
                  if (plan.withdrawals.isNotEmpty) ...[
                    Text(
                      '将撤回 ${plan.withdrawals.length} 场考试并取消提醒',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final item in plan.withdrawals)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.event_busy_outlined),
                        title: Text(item.title),
                        subtitle: Text('原定  ${examArrangement(item)}'),
                      ),
                  ],
                  _ImportSection(
                    label: '考试',
                    icon: Icons.school_outlined,
                    received: exams == null ? null : plan.receivedExams,
                    added: plan.exams.length - examUpdates,
                    updated: examUpdates,
                    unchanged: examMatches['unchanged'] ?? 0,
                    held: examHeld,
                    initiallyExpanded:
                        examUpdates > 0 || plan.exams.length == 1,
                    details: [
                      for (final exam in plan.exams)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            exam.previous == null
                                ? Icons.add_circle_outline
                                : Icons.edit_outlined,
                          ),
                          title: Text(exam.incoming.title),
                          subtitle: Text(
                            [
                              if (exam.previous case final previous?)
                                '${previous.deletedAtUtcMs == null ? '原安排' : '撤回前'}  ${examArrangement(previous)}',
                              '${exam.previous?.deletedAtUtcMs != null
                                  ? '重新发布'
                                  : exam.previous == null
                                  ? '新增'
                                  : '更新后'}  ${examArrangement(exam.incoming)}',
                            ].join('\n'),
                          ),
                        ),
                    ],
                  ),
                  _ImportSection(
                    label: '成绩',
                    icon: Icons.assessment_outlined,
                    received: gradePlan?.received,
                    added: gradePlan?.added ?? 0,
                    updated: gradePlan?.updated ?? 0,
                    unchanged: gradePlan?.unchanged ?? 0,
                    held: gradePlan?.held ?? 0,
                    details: [
                      for (final row in gradeRows)
                        ListTile(
                          dense: true,
                          title: Text(
                            jwxt.officialCourseTitle(
                              row['courseName'] as String,
                            ),
                          ),
                          subtitle: Text(
                            '${row['termLabel']} · ${row['rawGrade']}',
                          ),
                        ),
                    ],
                  ),
                  if (!hasWrites || reviewNotes.isNotEmpty)
                    ExpansionTile(
                      leading: const Icon(Icons.info_outline),
                      tilePadding: EdgeInsets.zero,
                      title: Text(hasWrites ? '需要留意的记录' : '当前没有可导入的变更'),
                      initiallyExpanded: !hasWrites,
                      children: [
                        for (final note in reviewNotes)
                          ListTile(dense: true, title: Text(note)),
                        if (reviewNotes.isEmpty)
                          const ListTile(
                            dense: true,
                            title: Text('已有记录一致，或本次未读取到可写入的数据。'),
                          ),
                      ],
                    ),
                  if (canActivate)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('将该课表用于今天的首页和日历'),
                      value: activate,
                      onChanged: (value) =>
                          update(() => activate = value ?? false),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('返回'),
            ),
            FilledButton(
              onPressed: hasWrites ? () => Navigator.pop(dialog, true) : null,
              child: const Text('确认导入'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final sync = ref.read(cloudSyncRuntimeProvider);
    final unplaced = await db.transaction(() async {
      List<EffectiveLesson> unplaced = const [];
      if (plan.canImport) {
        unplaced = await data.apply(
          plan,
          now: DateTime.now(),
          activateCurrentTerm: activate,
        );
      }
      if (gradePlan case final preview? when preview.canImport) {
        await gradeService.apply(preview);
      }
      return unplaced;
    });
    if (examDiagnostics != null) {
      final stored = await _uniqueActiveExams(db);
      final parsedWithVenue = {
        for (final exam in parsedExams)
          if (exam.location != null) exam.sourceId: exam.location,
      };
      examDiagnostics.addAll({
        'confirmed': true,
        'databaseMatched': parsedExams
            .map((exam) => exam.sourceId)
            .toSet()
            .where(stored.containsKey)
            .length,
        'databaseWithSameVenue': parsedWithVenue.entries
            .where((exam) => stored[exam.key]?.location == exam.value)
            .length,
        'databaseWithDifferentVenue': parsedWithVenue.entries
            .where(
              (exam) =>
                  stored[exam.key]?.location != null &&
                  stored[exam.key]?.location != exam.value,
            )
            .length,
      });
    }
    if (mounted &&
        (plan.withdrawals.isNotEmpty ||
            _results.values.any((result) => result.hasRecords)) &&
        !_results.values.any((result) => result.stopsCollection)) {
      await _updates.imported(DateTime.now());
    }
    sync.trigger(SyncTrigger.educationImport);
    if (mounted) {
      setState(() {
        _status = plan.withdrawals.isEmpty
            ? '导入完成。请在首页、日历或课表查看。'
            : '已撤回 ${plan.withdrawals.length} 场考试，对应提醒已移出计划。';
        _unplacedLessons = unplaced;
      });
    }
  }

  Widget _unplacedNotice() {
    final counts = <LessonTimeIssue, int>{};
    for (final lesson in _unplacedLessons) {
      counts.update(lesson.timeIssue!, (count) => count + 1, ifAbsent: () => 1);
    }
    final courses = _unplacedLessons.map((lesson) => lesson.courseId).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${courses.length} 门课程共 ${_unplacedLessons.length} 次安排的时间待定，仍可在日历待定区和课程管理查看。',
        ),
        for (final entry in counts.entries)
          Text('${entry.key.label} · ${entry.value} 次'),
        Wrap(
          children: [
            for (final (section, title) in [
              (CalendarManagement.bells, '校区与作息'),
              (CalendarManagement.courses, '课程管理'),
            ])
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        AcademicPlannerPage(section: section, title: title),
                  ),
                ),
                child: Text(title),
              ),
          ],
        ),
      ],
    );
  }

  Widget _field(TextEditingController controller, String label) => TextField(
    controller: controller,
    minLines: 1,
    maxLines: 3,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('教务手动导入')),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                _connected ? '教务已连接' : '教务未连接',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (!_connected)
                    FilledButton(
                      onPressed: _busy ? null : _login,
                      child: const Text('官方账号登录'),
                    ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(_refreshTerms),
                    child: const Text('刷新登录状态'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _signOut,
                    child: const Text('退出教务'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_selected != null)
                DropdownButtonFormField<String>(
                  key: ValueKey(_selected!.termId),
                  initialValue: _selected!.termId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '课表与考试学期'),
                  items: [
                    for (final term in _terms)
                      DropdownMenuItem(
                        value: term.termId,
                        child: Text(
                          term.nameZh ??
                              term.code ??
                              '${civilKey(term.startDate)} 至 ${civilKey(term.endDate)}',
                        ),
                      ),
                  ],
                  onChanged: _busy || !_ready
                      ? null
                      : (id) {
                          if (id == null || id == _selected?.termId) return;
                          setState(() {
                            _selected = _terms.firstWhere(
                              (term) => term.termId == id,
                            );
                            _results.remove(EducationDataset.schedule);
                            _results.remove(EducationDataset.exams);
                            _examDiagnostics = null;
                          });
                        },
                ),
              for (final kind in EducationDataset.values)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(kind.label),
                  value: _kinds.contains(kind),
                  subtitle: _reading == kind
                      ? const Text('正在获取…')
                      : (_results[kind] == null
                            ? null
                            : Text(_results[kind]!.message)),
                  onChanged: _busy
                      ? null
                      : (selected) => setState(() {
                          if (selected == true) {
                            _kinds.add(kind);
                          } else {
                            _kinds.remove(kind);
                            _results.remove(kind);
                          }
                        }),
                ),
              if (ref.watch(developerModeProvider))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('生成脱敏考试诊断'),
                  subtitle: const Text('下次获取考试时记录字段位置和各步骤的计数。'),
                  value: _diagnoseExams,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _diagnoseExams = value;
                          _examDiagnostics = null;
                          if (value) {
                            _kinds.add(EducationDataset.exams);
                            _results.remove(EducationDataset.exams);
                          }
                        }),
                ),
              if (ref.watch(developerModeProvider) && _examDiagnostics != null)
                ExpansionTile(
                  title: const Text('考试采集诊断'),
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: jsonEncode(_examDiagnostics)),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制脱敏诊断')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('复制脱敏诊断'),
                    ),
                    SizedBox(
                      height: 200,
                      child: SingleChildScrollView(
                        primary: false,
                        child: SelectableText(
                          const JsonEncoder.withIndent(
                            '  ',
                          ).convert(_examDiagnostics),
                        ),
                      ),
                    ),
                  ],
                ),
              if (_results[EducationDataset.grades]?.body['gradeDiagnostics']
                  case final List<String> lines)
                ExpansionTile(
                  title: const Text('成绩获取诊断'),
                  children: [
                    for (final line in lines)
                      ListTile(dense: true, title: Text(line)),
                  ],
                ),
              if (Platform.isAndroid &&
                  _ready &&
                  _results[EducationDataset.grades]?.available == false)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _busy ? null : _readOfficialGrades,
                    child: const Text('在官方成绩页手动读取'),
                  ),
                ),
              if (_fetching) const LinearProgressIndicator(),
              Wrap(
                spacing: 8,
                children: [
                  if (_fetching)
                    OutlinedButton(
                      onPressed: _cancelled ? null : _cancel,
                      child: const Text('取消获取'),
                    )
                  else ...[
                    FilledButton(
                      onPressed: _busy || !_ready || _kinds.isEmpty
                          ? null
                          : _collect,
                      child: Text(
                        _results.isNotEmpty && _unfinished.isNotEmpty
                            ? '继续获取'
                            : '开始导入',
                      ),
                    ),
                    if (_canPreviewCollected)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _run(_previewCollected),
                        child: const Text('查看预览'),
                      ),
                  ],
                ],
              ),
              if (_results.isNotEmpty)
                ExpansionTile(
                  title: const Text('获取诊断'),
                  children: [
                    for (final entry in _results.entries)
                      ListTile(
                        title: Text(
                          '${entry.key.label} · ${entry.value.message}',
                        ),
                        subtitle: Text(entry.value.diagnostic),
                      ),
                  ],
                ),
              if (_status case final status?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(status),
                ),
              if (_unplacedLessons.isNotEmpty) _unplacedNotice(),
              const Divider(height: 28),
              ExpansionTile(
                title: const Text('辅助入口 · 本地资料'),
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('使用获准保存的本人学期详情、课表或考试页。教务内部接口采集待校方确认。'),
                  ),
                  _field(_semester, '学期详情 JSON'),
                  const SizedBox(height: 8),
                  _field(_courses, '课表 JSON'),
                  const SizedBox(height: 8),
                  _field(_exams, '考试安排 HTML'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : _preview,
                    child: const Text('预览导入'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ImportSection extends StatelessWidget {
  const _ImportSection({
    required this.label,
    required this.icon,
    required this.received,
    required this.added,
    required this.updated,
    required this.unchanged,
    required this.held,
    required this.details,
    this.initiallyExpanded = false,
  });

  final String label;
  final IconData icon;
  final int? received;
  final int added;
  final int updated;
  final int unchanged;
  final int held;
  final List<Widget> details;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final subtitle = received == null
        ? const Text('本次未获取')
        : Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              if (added > 0) Text('新增 $added', style: style),
              if (updated > 0) Text('更新 $updated', style: style),
              if (unchanged > 0) Text('无变化 $unchanged', style: style),
              if (held > 0) Text('待核对 $held', style: style),
              if (added + updated + unchanged + held == 0)
                const Text('没有可导入的记录'),
            ],
          );
    final title = Text(received == null ? label : '$label · 获取 $received 条');
    if (details.isEmpty) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: title,
        subtitle: subtitle,
      );
    }
    return ExpansionTile(
      leading: Icon(icon),
      tilePadding: EdgeInsets.zero,
      title: title,
      subtitle: subtitle,
      initiallyExpanded: initiallyExpanded,
      children: details,
    );
  }
}
