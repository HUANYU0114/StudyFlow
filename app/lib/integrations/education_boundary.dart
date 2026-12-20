import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/jwxt/jwxt_parser.dart' as jwxt;
import 'generated/platform_host.g.dart';

enum EducationDataset {
  schedule('课表', '/student/for-std/course-table'),
  exams('考试', '/student/for-std/exam-arrange'),
  grades('全部已发布成绩', '/student/for-std/grade/sheet/');

  const EducationDataset(this.label, this.route);
  final String label;
  final String route;
}

class EducationPageResult {
  const EducationPageResult(
    this.status, {
    this.body = const {},
    required this.stage,
  });

  final String status;
  final Map<String, dynamic> body;
  final String stage;

  bool get requiresManualAuthentication =>
      status == 'authentication_required' ||
      body['interruption'] == 'authentication_required';

  bool get networkFailure =>
      status == 'navigation_error' || status == 'timeout' && stage == '导航';
  bool get transportFailure => networkFailure || status == 'http_error';

  bool get restricted =>
      status == 'restricted' || body['interruption'] == 'restricted';

  bool get needsLogin =>
      requiresManualAuthentication ||
      status == 'unauthenticated' ||
      body['interruption'] == 'unauthenticated';
  Map<String, dynamic>? get structured =>
      body['structured'] is Map<String, dynamic>
      ? body['structured'] as Map<String, dynamic>
      : null;
  bool get hasRecords =>
      (status == 'ok' || status == 'partial') &&
      (structured != null || records.isNotEmpty);

  bool get available =>
      status == 'ok' || status == 'empty' || status == 'grades_empty';
  bool get stopsCollection => needsLogin || restricted;

  List<Map<String, dynamic>> get records =>
      (body['records'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();

  String? get scheduleDiagnostic {
    final trace = body['scheduleTrace'];
    if (trace is! Map || trace['installed'] != true) return null;
    String count(String key) {
      final value = trace[key];
      return value is int && value >= 0 && value <= 100000 ? '$value' : '未知';
    }

    final recognized = trace['recognized'] == true ? '已识别' : '未识别';
    final coverage = body['scheduleEvidence'];
    return '课表采集 · 请求 ${count('requests')} 次，响应 ${count('responses')} 次，'
        '观察器安装前完成 ${count('early')} 次，结构化排课$recognized。'
        '${coverage is Map ? ' 官方课表表格${coverage['table'] == true ? '存在' : '未识别'}，'
                  '查询控件${coverage['query'] == true ? '已触发' : '未触发'}。' : ''}';
  }

  String get message => switch (requiresManualAuthentication
      ? 'authentication_required'
      : body['interruption'] ?? status) {
    'ok' => '已获取',
    'login_incomplete' => '请在官方页面完成登录后重试',
    'grade_scope_empty' => '当前页面暂无已发布成绩，其他学期待核',
    'grades_empty' => '暂无已发布成绩',
    'partial' => '已获取部分成绩，已有记录保留',
    'empty' when body['emptyScope'] == 'unfinished' => '当前没有未结束的考试',
    'empty' => '该学期暂无记录',
    'unauthenticated' => '暂未恢复教务会话',
    'authentication_required' => '学校门户需要重新认证',
    'navigation_error' => _withReadEvidence('无法连接官方页面，请检查网络后重试'),
    'http_error' => _withReadEvidence('官方页面返回 HTTP 错误'),
    'restricted' => _withReadEvidence('学校页面限制了访问'),
    'term_unavailable' => '官方页面的学期范围无法确认',
    'current_term_unavailable' => '无法确认官方当前学期，已跳过课表与考试自动导入',
    'update_timeout' => '$stage超时',
    'timeout' => stage == '导航' ? '载入官方页面超时' : '读取官方页面超时',
    'parse_error' => '官方数据结构无法解析',
    'awaiting_data' || 'loading' => '官方页面未加载可用结果',
    'awaiting_route' => '未识别到对应的官方业务页',
    'wrong_page' => '未识别到对应的官方业务页',
    'cancelled' => '已取消',
    'update_failed' => '更新未完成，已保留之前的数据',
    _ => '读取失败',
  };

  String _withReadEvidence(String message) {
    final source = switch (body['phase']) {
      'portal' => '翱翔门户',
      'sso' => '教务单点登录',
      'business' => '教务业务页',
      _ => null,
    };
    final code = body['code'];
    final reason = switch (body['reason']) {
      'http' when code is int && code >= 400 && code <= 599 => 'HTTP $code',
      'response_http' when code == 403 || code == 412 || code == 429 =>
        '业务响应 HTTP $code',
      'webview' when code is int && code >= 0 && code <= 255 =>
        'WebView2 状态 $code',
      'page' => '页面提示',
      _ => null,
    };
    final evidence = [source, reason].nonNulls.join(' · ');
    return evidence.isEmpty ? message : '$message（$evidence）';
  }

  String get diagnostic {
    final data = body['diagnosis'];
    final values = data is Map ? data : const {};
    final rawRoute = values['route'];
    final route = EducationDataset.values
        .map((kind) => kind.route.replaceFirst(RegExp(r'/$'), ''))
        .expand((base) => [base, '$base/:detail'])
        .where((route) => route == rawRoute)
        .firstOrNull;
    final frame = switch (values['frame']) {
      'top' => '主页面',
      'frame' => '同源框架',
      _ => '未知',
    };
    final ready = values['ready'] == true ? '已就绪' : '未确认';
    return '${route == null ? "来源未确认" : "官方教务 $route"} · $frame · $ready · $stage';
  }
}

/// One portal-first session per user action or scheduled update.
class EducationReadSession {
  EducationReadSession({
    this.runtimeOwnsCancellation = false,
    this.backgroundWindows = false,
  });

  final bool runtimeOwnsCancellation;
  final bool backgroundWindows;
  bool _navigated = false;
  bool _studentPageVerified = false;

  // One action only. A verified student page is not a successful data read.
  void studentPageVerified() => _studentPageVerified = true;
  EducationPageResult? _interrupted;
  String? diagnostic;

  Future<EducationPageResult> _read(
    Future<EducationPageResult> Function(
      bool reusePortal,
      void Function() loaded,
    )
    read,
    bool Function() cancelled,
  ) async {
    if (cancelled()) return const EducationPageResult('cancelled', stage: '导航');
    if (_interrupted case final result?) return result;

    final startFromPortal = !_navigated && !_studentPageVerified;
    var result = await read(startFromPortal, () => _navigated = true);
    if (cancelled()) return const EducationPageResult('cancelled', stage: '导航');
    if (result.needsLogin && !result.requiresManualAuthentication) {
      result = EducationPageResult(
        'authentication_required',
        body: result.body,
        stage: result.stage,
      );
    }
    if (startFromPortal) {
      diagnostic = _navigated
          ? '导航 · 已进入官方教务业务页'
          : '认证 · 官方门户链路未完成 · ${result.message}';
    }
    if (!_navigated || result.stopsCollection) _interrupted = result;
    return result;
  }
}

class EducationBoundary {
  EducationBoundary({
    EducationHostApi? host,
    this.cleanupTimeout = const Duration(seconds: 5),
  }) : _host = host ?? EducationHostApi();

  final EducationHostApi _host;
  final Duration cleanupTimeout;
  static const _session = MethodChannel('app.studyflow.mobile/education');

  Future<String> officialLogin() async =>
      await _session.invokeMethod<String>('authenticate') ?? 'cancelled';

  Future<bool> authenticate() async => await officialLogin() == 'ready';

  Future<String> officialPageStatus() async =>
      await _session.invokeMethod<String>('openOfficial') ?? 'cancelled';

  Future<bool> openOfficial() async => await officialPageStatus() == 'ready';

  Future<void> signOut() => _session.invokeMethod<void>('signOut');
  Future<void> cancelOfficialLogin() =>
      _session.invokeMethod<void>('cancelOfficialLogin');
  Future<void> close() => _session.invokeMethod<void>('closeEducation');

  Future<
    ({List<jwxt.TermRef> terms, String? selected, EducationPageResult result})
  >
  readTerms({
    required bool Function() cancelled,
    EducationReadSession? session,
  }) async {
    final readSession = session ?? EducationReadSession();
    Future<EducationPageResult> read(EducationDataset dataset) =>
        readSession._read(
          (reusePortal, loaded) => _read(
            'terms',
            dataset.route,
            runtimeOwnsCancellation: readSession.runtimeOwnsCancellation,
            cancelled: cancelled,
            reusePortal: reusePortal,
            backgroundWindows: readSession.backgroundWindows,
            loaded: loaded,
          ),
          cancelled,
        );
    var result = await read(EducationDataset.schedule);
    var terms = _terms(result);
    if (terms.isEmpty &&
        !cancelled() &&
        !result.stopsCollection &&
        !result.transportFailure &&
        result.status != 'cancelled') {
      result = await read(EducationDataset.grades);
      terms = _terms(result);
    }
    return (
      terms: terms,
      selected: result.body['termId'] as String?,
      result: result,
    );
  }

  List<jwxt.TermRef> _terms(EducationPageResult page) {
    final parsed = jwxt.parseSemesterListFromHtml(
      page.body['semesterScript'] as String? ?? '',
    );
    final terms = <String, jwxt.TermRef>{};
    for (final term in parsed.value ?? const <jwxt.TermRef>[]) {
      if (RegExp(r'^\d{1,12}$').hasMatch(term.termId)) {
        terms[term.termId] = term;
      }
    }
    return terms.values.toList()
      ..sort((a, b) => b.startDate.compareTo(a.startDate));
  }

  Future<EducationPageResult> collect(
    EducationDataset kind,
    String termId, {
    required bool Function() cancelled,
    bool examDiagnostics = false,
    EducationReadSession? session,
  }) {
    final readSession = session ?? EducationReadSession();
    return readSession._read(
      (reusePortal, loaded) => _read(
        kind.name,
        kind.route,
        termId: termId,
        runtimeOwnsCancellation: readSession.runtimeOwnsCancellation,
        cancelled: cancelled,
        examDiagnostics: kind == EducationDataset.exams && examDiagnostics,
        reusePortal: reusePortal,
        loaded: loaded,
      ),
      cancelled,
    );
  }

  /// Reads only official page responses and offered controls.
  Future<EducationPageResult> collectGrades({
    required List<jwxt.TermRef> terms,
    required bool Function() cancelled,
    bool manual = false,
    EducationReadSession? session,
  }) async {
    final readSession = session ?? EducationReadSession();
    Future<EducationPageResult> read([String? id]) => readSession._read(
      (reusePortal, loaded) => _read(
        'grades',
        EducationDataset.grades.route,
        termId: id,
        runtimeOwnsCancellation: readSession.runtimeOwnsCancellation,
        cancelled: cancelled,
        manualGrades: manual,
        reusePortal: reusePortal,
        loaded: loaded,
      ),
      cancelled,
    );

    final first = await read();
    if (first.status == 'cancelled') return first;
    final labels = <String, String>{
      for (final term in [...terms, ..._terms(first)])
        term.termId: ?(term.nameZh ?? term.code),
    };
    final gradeCatalog = _terms(first).map((term) => term.termId).toSet();
    final offered = <String>{};
    for (final option
        in (first.body['terms'] as List? ?? const []).whereType<Map>()) {
      final id = option['id'];
      final label = option['label'];
      if (id is! String || !RegExp(r'^\d{1,12}$').hasMatch(id)) continue;
      offered.add(id);
      if (label is String && label.trim().isNotEmpty && label.length <= 100) {
        labels.putIfAbsent(id, () => label.trim());
      }
    }

    String keyFor(Object? scope) {
      final value = scope?.toString().trim() ?? '';
      if (RegExp(r'^\d{1,12}$').hasMatch(value)) return value;
      final matches = {
        for (final term in terms)
          if (term.code == value || term.nameZh == value) term.termId,
        for (final entry in labels.entries)
          if (entry.value == value) entry.key,
      };
      return matches.length == 1 ? matches.single : jwxt.unclassifiedGradeTerm;
    }

    Map<String, List<Map>> extract(EducationPageResult page) {
      final groups = <String, List<Map>>{};
      final structured = page.structured?['semesterId2studentGrades'];
      if (structured is Map) {
        for (final entry in structured.entries) {
          if (entry.value case final List rows) {
            final key = keyFor(entry.key);
            groups.putIfAbsent(key, () => []);
            for (final row in rows.whereType<Map>()) {
              final explicitScope = row['semesterId'] ?? row['semesterName'];
              final scope = explicitScope == null ? key : keyFor(explicitScope);
              groups.putIfAbsent(scope, () => []).add(row);
            }
          }
        }
      } else {
        for (final row in page.records) {
          groups.putIfAbsent(keyFor(row['semester']), () => []).add({
            'course': {
              'id': row['courseId'],
              'code': row['courseCode'],
              'nameZh': row['courseName'],
              'credits': row['credits'],
            },
            'published': true,
            'gp': row['officialGradePoint'],
            'gaGrade': row['rawGrade'],
            'gradeDetail': row['gradeDetail'],
            'attemptType': row['attemptType'],
          });
        }
      }
      return groups;
    }

    final groups = extract(first);
    final discovered = {...offered, ...gradeCatalog, ...groups.keys}
      ..remove(jwxt.unclassifiedGradeTerm);
    final initialSkipped = first.body['skipped'] as int? ?? 0;
    final verified = <String>{};
    final failed = <String>{};
    final diagnostic = <String>[];
    var attempts = 0;
    var skipped = initialSkipped;
    var interruption = first.stopsCollection ? first.status : null;
    final coverage = first.body['gradeCoverage'];
    final explicitArchive =
        first.available &&
        initialSkipped == 0 &&
        (coverage == 'archive' ||
            coverage == 'grouped' &&
                gradeCatalog.isNotEmpty &&
                gradeCatalog.every(groups.containsKey));
    if (explicitArchive) {
      verified.addAll(groups.keys.where(discovered.contains));
      if (first.body['shape'] == 'table') verified.addAll(offered);
    }
    for (final id in offered) {
      if (manual || interruption != null || cancelled()) break;
      if (verified.contains(id)) continue;
      attempts++;
      final page = await read(id);
      final pageGroups = extract(page);
      final scoped = pageGroups[id] ?? const <Map>[];
      for (final entry in pageGroups.entries.where(
        (entry) => entry.key != id,
      )) {
        groups.putIfAbsent(entry.key, () => []).addAll(entry.value);
      }
      final rejected = page.body['skipped'] as int? ?? 0;
      if (page.available && rejected == 0) {
        verified.add(id);
        groups.putIfAbsent(id, () => []).addAll(scoped);
        diagnostic.add(
          '学期 $attempts · ${scoped.isEmpty ? '空结果' : '${scoped.length} 条'} · ${_gradeShape(page)}',
        );
      } else {
        failed.add(id);
        skipped += rejected;
        if (scoped.isNotEmpty && groups[id]?.isNotEmpty != true) {
          groups.putIfAbsent(id, () => []).addAll(scoped);
        }
        diagnostic.add(
          '学期 $attempts · ${page.message} · ${page.stage} · ${_gradeShape(page)}',
        );
      }
      if (Platform.isAndroid) diagnostic.add(_gradeTrace(page));
      if (page.stopsCollection) interruption = page.status;
    }
    if (cancelled()) return const EducationPageResult('cancelled', stage: '读取');
    final unverified = discovered.difference(verified);
    final complete =
        interruption == null &&
        failed.isEmpty &&
        unverified.isEmpty &&
        (explicitArchive || offered.isNotEmpty && gradeCatalog.isNotEmpty);
    final beforeDedup = groups.values.fold<int>(
      0,
      (sum, rows) => sum + rows.length,
    );
    final merged = {
      for (final entry in groups.entries)
        entry.key: {
          for (final row in entry.value) jsonEncode(row): row,
        }.values.toList(),
    }..removeWhere((_, rows) => rows.isEmpty);
    final afterDedup = merged.values.fold<int>(
      0,
      (sum, rows) => sum + rows.length,
    );
    final emptyTerms = verified
        .where((id) => merged[id]?.isNotEmpty != true)
        .length;
    final status = manual && first.status == 'partial' && afterDedup == 0
        ? 'grade_scope_empty'
        : complete
        ? (afterDedup == 0 ? 'grades_empty' : 'ok')
        : (afterDedup > 0 || verified.isNotEmpty)
        ? 'partial'
        : interruption ??
              (first.available || first.status == 'term_catalog'
                  ? 'parse_error'
                  : first.status);
    return EducationPageResult(
      status,
      stage: first.stage,
      body: {
        if (merged.isNotEmpty)
          'structured': {'semesterId2studentGrades': merged},
        'termLabels': labels,
        'failedTerms': failed.length,
        'skipped': skipped,
        'interruption': interruption,
        'diagnosis': first.body['diagnosis'],
        'gradeDiagnostics': [
          '发现 ${discovered.length} 个学期 · 逐学期尝试 $attempts 次',
          '有记录 ${verified.length - emptyTerms} · 空结果 $emptyTerms · 失败 ${failed.length} · 未确认 ${unverified.length}',
          '合并 $afterDedup 条 · 去重前 $beforeDedup 条 · 去重后 $afterDedup 条',
          '首次读取 · ${first.stage} · ${_gradeShape(first)}',
          for (final (index, id) in discovered.indexed)
            '发现学期 ${index + 1} · ${merged[id]?.length ?? 0} 条 · ${verified.contains(id) ? '范围已确认' : '范围待确认'}',
          if (Platform.isAndroid) _gradeTrace(first),
          ...diagnostic,
          if (Platform.isAndroid && merged.isNotEmpty) _gradeParsing(merged),
        ],
      },
    );
  }

  String _gradeTrace(EducationPageResult page) {
    final trace = page.body['gradeTrace'];
    final values = trace is Map ? trace : const {};
    int count(String key) => values[key] is int ? values[key] as int : 0;
    final action = switch (values['action']) {
      'term_link' => '已打开官方学期入口',
      'term_select' => '已切换官方学期控件',
      'query' => '已点击官方查询',
      'manual' => '已确认手动读取',
      _ => '未记录官方查询操作',
    };
    final installed = values['installed'] == true
        ? switch (values['mode']) {
            'document_start' => '文档创建注入',
            'commit_or_finish' => '提交／完成补装',
            _ => '执行时补装',
          }
        : '未收到安装回执';
    final transfer = switch (page.body['gradeTransfer']) {
      'chunks' => '分块通过',
      'direct' => '直接通过',
      'error' => '失败',
      _ => '未进入结果传输',
    };
    final structure = values['recognized'] == true
        ? _gradeShape(page)
        : '未识别目标响应结构';
    return '$action · 观察器 $installed · 目标请求 ${count('requests')}、响应 ${count('responses')}'
        '、安装前完成 ${count('early')} · $structure · 传输 $transfer';
  }

  String _gradeParsing(Map<String, Object?> groups) {
    final parsed = jwxt.parseGradeSheets(
      jwxt.RawPayload(body: jsonEncode({'semesterId2studentGrades': groups})),
    );
    final count = parsed.value?.sheets.fold<int>(
      0,
      (sum, sheet) => sum + sheet.grades.length,
    );
    return parsed.ok ? 'Dart 已解析 $count 条成绩' : 'Dart 成绩解析失败';
  }

  void _accumulateGradeTrace(
    Map<String, dynamic> page,
    Map<String, dynamic> total,
  ) {
    final trace = page['gradeTrace'];
    if (trace is! Map) return;
    for (final key in ['requests', 'responses', 'early']) {
      final value = trace[key];
      if (value is int && value > (total[key] as int? ?? 0)) total[key] = value;
    }
    for (final key in ['installed', 'recognized', 'mode', 'action']) {
      if (trace[key] != null && trace[key] != false) total[key] = trace[key];
    }
    page['gradeTrace'] = Map<String, dynamic>.of(total);
  }

  String _gradeShape(EducationPageResult page) => switch (page.body['shape']) {
    'groups' => '学期分组',
    'wrapped_groups' => '嵌套学期分组',
    'unexpected_group' => '学期分组不匹配',
    'unknown_json' => '未识别的 JSON',
    'response_limit' => '响应超过读取上限',
    'table' => '官方表格',
    'bridge' => '桥接传输异常',
    _ => '结构未确认',
  };

  Future<EducationPageResult> _read(
    String kind,
    String route, {
    String? termId,
    required bool Function() cancelled,
    bool manualGrades = false,
    bool examDiagnostics = false,
    bool reusePortal = false,
    bool backgroundWindows = false,
    bool runtimeOwnsCancellation = false,
    required void Function() loaded,
  }) async {
    try {
      final adapter = await rootBundle.loadString(
        'assets/education_capture.js',
      );
      final page = await rootBundle.loadString('assets/education_page.js');
      if (cancelled()) {
        return const EducationPageResult('cancelled', stage: '导航');
      }
      final observer = switch (kind) {
        'grades' =>
          '($adapter)("observeGrades", window, ${jsonEncode(termId)})',
        'schedule' =>
          '($adapter)("observeSchedule", window, ${jsonEncode(termId)})',
        _ => '',
      };
      final navigation = await _session
          .invokeMethod<Object>('loadEducation', {
            'route': route,
            'observer': observer,
            if (Platform.isWindows &&
                (kind == 'schedule' || backgroundWindows && kind == 'terms'))
              'courseShell': true,
            if (Platform.isWindows && backgroundWindows && reusePortal)
              'startOfficialPortal': true,
            if (manualGrades) 'manualGrades': true,
            if (reusePortal) 'reusePortal': true,
          })
          .timeout(
            Duration(
              seconds: manualGrades
                  ? 175
                  : reusePortal
                  ? 40
                  : 24,
            ),
            onTimeout: () => "timeout",
          );
      if (navigation != 'loaded' || cancelled()) {
        final evidence = navigation is Map ? navigation : const {};
        final status = navigation is String ? navigation : evidence['status'];
        return EducationPageResult(
          cancelled()
              ? 'cancelled'
              : status is String
              ? status
              : 'navigation_error',
          body: {
            'reason': evidence['reason'],
            'phase': evidence['phase'],
            'code': evidence['code'],
          },
          stage: '导航',
        );
      }
      loaded();
      final script =
          '(${kind == 'grades' ? _gradeTransport(page, manualGrades: manualGrades) : page})(($adapter), ${jsonEncode(kind)}, ${jsonEncode(termId)}${examDiagnostics ? ', false, false, true' : ''})';
      final gradeTrace = <String, dynamic>{};
      var result = const EducationPageResult('awaiting_data', stage: '等待官方结果');
      for (var attempt = 0; attempt < 24 && !cancelled(); attempt++) {
        final raw = await _session
            .invokeMethod<String>('evalEducation', script)
            .timeout(const Duration(seconds: 5));
        final decoded = await _decodePage(raw, kind, cancelled);
        if (decoded is Map<String, dynamic>) {
          if (kind == 'grades' && Platform.isAndroid) {
            _accumulateGradeTrace(decoded, gradeTrace);
          }
          final state = decoded['status'] as String? ?? 'parse_error';
          if (!const {
            'loading',
            'awaiting_route',
            'awaiting_data',
          }.contains(state)) {
            return EducationPageResult(state, body: decoded, stage: '读取');
          }
          result = EducationPageResult(state, body: decoded, stage: '等待官方结果');
        } else {
          return const EducationPageResult('parse_error', stage: '读取');
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      return cancelled()
          ? const EducationPageResult('cancelled', stage: '读取')
          : result;
    } on TimeoutException {
      return const EducationPageResult('timeout', stage: '等待官方结果');
    } on PlatformException {
      return const EducationPageResult('navigation_error', stage: '浏览器');
    } on FormatException {
      return const EducationPageResult('parse_error', stage: '读取');
    } finally {
      // An expired automatic read must never close its successor's native reader.
      if (!runtimeOwnsCancellation || !cancelled()) {
        try {
          await close().timeout(cleanupTimeout);
        } on TimeoutException {
          if (runtimeOwnsCancellation) rethrow;
        } catch (_) {
          // A detached platform view has already been closed.
        }
      }
    }
  }

  // Both native hosts cap each evaluation result at 240,000 UTF-16 units.
  // Bound every response before the native bridge serializes it.
  String _gradeTransport(String page, {required bool manualGrades}) =>
      """
    (adapter, kind, term) => {
      const result = ($page)(adapter, kind, term, ${Platform.isAndroid}, $manualGrades);
      const payload = JSON.stringify(result);
      const key = Symbol.for("StudyFlow.gradeTransport");
      delete window[key];
      if (payload.length <= 24000) return result;
      if (payload.length > 2000000)
        return {status:"parse_error", shape:"bridge", gradeTrace:result.gradeTrace, gradeTransfer:"error"};
      window[key] = payload;
      return {status:"grade_chunks", length:payload.length, gradeTrace:result.gradeTrace};
    }
    """;

  Future<Object?> _decodePage(
    String? raw,
    String kind,
    bool Function() cancelled,
  ) async {
    final decoded = raw == null || raw.length > 240000 ? null : jsonDecode(raw);
    if (kind != 'grades' || decoded is! Map<String, dynamic>) return decoded;
    if (decoded['status'] != 'grade_chunks') {
      if (decoded['structured'] != null ||
          (decoded['records'] as List?)?.isNotEmpty == true ||
          decoded['status'] == 'empty') {
        decoded['gradeTransfer'] = 'direct';
      }
      return decoded;
    }
    final length = decoded['length'];
    final bridgeError = {
      'status': 'parse_error',
      'shape': 'bridge',
      'gradeTrace': decoded['gradeTrace'],
      'gradeTransfer': 'error',
    };
    if (length is! int || length <= 24000 || length > 2000000) {
      return bridgeError;
    }
    final buffer = StringBuffer();
    for (var offset = 0; offset < length; offset += 24000) {
      if (cancelled()) return const {'status': 'cancelled'};
      final end = offset + 24000 < length ? offset + 24000 : length;
      final part = await _session
          .invokeMethod<String>(
            'evalEducation',
            'window[Symbol.for("StudyFlow.gradeTransport")]?.slice($offset, $end) ?? null',
          )
          .timeout(const Duration(seconds: 5));
      final chunk = part == null ? null : jsonDecode(part);
      if (chunk is! String || chunk.length != end - offset) return bridgeError;
      buffer.write(chunk);
    }
    try {
      final result = jsonDecode(buffer.toString());
      if (result is! Map<String, dynamic>) return bridgeError;
      return result..['gradeTransfer'] = 'chunks';
    } on FormatException {
      return bridgeError;
    }
  }

  Future<EducationCapability> readCapability() async {
    try {
      return await _host.readCapability();
    } on PlatformException catch (error) {
      if (error.code != 'channel-error') rethrow;
      return EducationCapability(
        backend: EducationBackend.unavailable,
        state: EducationAvailability.notConfigured,
      );
    }
  }
}
