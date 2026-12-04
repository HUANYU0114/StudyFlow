/// 诊断信息与解析报告。
///
/// 设计原则：**任何被丢弃、被降级、被推断的东西都必须留下诊断**。
/// 解析器不允许「静默跳过」——要么产出数据，要么留下 error 级诊断。
library;

/// 严重程度。
///
/// * [info]：正常但值得记录（如门户下发了完全重复的行，已合并）。
/// * [warning]：数据可用，但语义不完整或与预期不符（如学分缺失）。
/// * [error]：该条数据不可用，已拒绝并记录，调用方必须能看到。
enum DiagnosticSeverity { info, warning, error }

/// 诊断码。`code` 是稳定字符串，供 Codex 侧做统计与回归比对，不要改。
enum DiagnosticCode {
  // ── 传输 / 信封 ────────────────────────────────────────────────
  emptyResponse('EMPTY_RESPONSE', DiagnosticSeverity.error),
  authFailure('AUTH_FAILURE', DiagnosticSeverity.error),
  httpError('HTTP_ERROR', DiagnosticSeverity.error),
  malformedPayload('MALFORMED_PAYLOAD', DiagnosticSeverity.error),
  unexpectedEnvelope('UNEXPECTED_ENVELOPE', DiagnosticSeverity.warning),
  unexpectedShape('UNEXPECTED_SHAPE', DiagnosticSeverity.warning),

  // ── 学期 ──────────────────────────────────────────────────────
  termIdMissing('TERM_ID_MISSING', DiagnosticSeverity.error),
  termDateMissing('TERM_DATE_MISSING', DiagnosticSeverity.error),
  termRangeInvalid('TERM_RANGE_INVALID', DiagnosticSeverity.error),
  termCodeUnparsable('TERM_CODE_UNPARSABLE', DiagnosticSeverity.warning),
  termSeasonAssumed('TERM_SEASON_ASSUMED', DiagnosticSeverity.warning),
  termSeasonConflict('TERM_SEASON_CONFLICT', DiagnosticSeverity.warning),
  termWeekCountRaised('TERM_WEEK_COUNT_RAISED', DiagnosticSeverity.info),
  semesterListMissing('SEMESTER_LIST_MISSING', DiagnosticSeverity.error),
  semesterListUnparsable('SEMESTER_LIST_UNPARSABLE', DiagnosticSeverity.error),

  // ── 教学周 ────────────────────────────────────────────────────
  weeksMissing('WEEKS_MISSING', DiagnosticSeverity.error),
  weeksEmpty('WEEKS_EMPTY', DiagnosticSeverity.error),
  weeksInvalidValue('WEEKS_INVALID_VALUE', DiagnosticSeverity.warning),
  weeksOutOfRange('WEEKS_OUT_OF_RANGE', DiagnosticSeverity.warning),
  weeksSignatureInvalid('WEEKS_SIGNATURE_INVALID', DiagnosticSeverity.warning),

  // ── 课表条目 ──────────────────────────────────────────────────
  activityNotObject('ACTIVITY_NOT_OBJECT', DiagnosticSeverity.error),
  courseNameMissing('COURSE_NAME_MISSING', DiagnosticSeverity.error),
  weekdayInvalid('WEEKDAY_INVALID', DiagnosticSeverity.error),
  unitInvalid('UNIT_INVALID', DiagnosticSeverity.error),
  creditsUnparsable('CREDITS_UNPARSABLE', DiagnosticSeverity.warning),
  teachersUnparsable('TEACHERS_UNPARSABLE', DiagnosticSeverity.warning),
  activityRejected('ACTIVITY_REJECTED', DiagnosticSeverity.error),
  duplicateActivityMerged('DUPLICATE_ACTIVITY_MERGED', DiagnosticSeverity.info),
  onlineCourseRetained('ONLINE_COURSE_RETAINED', DiagnosticSeverity.info),
  unknownFieldRetained('UNKNOWN_FIELD_RETAINED', DiagnosticSeverity.info),

  // ── 考试 ──────────────────────────────────────────────────────
  examTableMissing('EXAM_TABLE_MISSING', DiagnosticSeverity.error),
  examRowTimeMissing('EXAM_ROW_TIME_MISSING', DiagnosticSeverity.error),
  examTimeUnparsable('EXAM_TIME_UNPARSABLE', DiagnosticSeverity.error),
  examTimeInverted('EXAM_TIME_INVERTED', DiagnosticSeverity.error),
  examNameMissing('EXAM_NAME_MISSING', DiagnosticSeverity.warning),
  examRowSkipped('EXAM_ROW_SKIPPED', DiagnosticSeverity.warning),
  examFinishedFlagMissing('EXAM_FINISHED_FLAG_MISSING', DiagnosticSeverity.info),
  examLocationMissing('EXAM_LOCATION_MISSING', DiagnosticSeverity.warning),

  // ── 成绩 ──────────────────────────────────────────────────────
  gradeEntryNotObject('GRADE_ENTRY_NOT_OBJECT', DiagnosticSeverity.error),
  gradeCourseMissing('GRADE_COURSE_MISSING', DiagnosticSeverity.error),
  gradeTermKeyMissing('GRADE_TERM_KEY_MISSING', DiagnosticSeverity.warning),
  gradeCreditsMissing('GRADE_CREDITS_MISSING', DiagnosticSeverity.warning),
  gradeScoreUnparsable('GRADE_SCORE_UNPARSABLE', DiagnosticSeverity.warning),
  gradeGpaUnparsable('GRADE_GPA_UNPARSABLE', DiagnosticSeverity.warning),
  gradeUnpublishedRetained('GRADE_UNPUBLISHED_RETAINED', DiagnosticSeverity.info),
  gradeDetailUnstructured('GRADE_DETAIL_UNSTRUCTURED', DiagnosticSeverity.info),
  gradeDetailMissing('GRADE_DETAIL_MISSING', DiagnosticSeverity.info),
  gpaMissing('GPA_MISSING', DiagnosticSeverity.warning),
  gpaOutOfRange('GPA_OUT_OF_RANGE', DiagnosticSeverity.warning),
  gpaWrapperDeep('GPA_WRAPPER_DEEP', DiagnosticSeverity.warning),

  // ── 标识 ──────────────────────────────────────────────────────
  courseKeyCollision('COURSE_KEY_COLLISION', DiagnosticSeverity.warning),
  patternKeyCollision('PATTERN_KEY_COLLISION', DiagnosticSeverity.warning),

  // ── 导入规划 ──────────────────────────────────────────────────
  importAborted('IMPORT_ABORTED', DiagnosticSeverity.error),
  tombstoneSuppressed('TOMBSTONE_SUPPRESSED', DiagnosticSeverity.warning),
  manualRecordProtected('MANUAL_RECORD_PROTECTED', DiagnosticSeverity.warning),
  overlayStale('OVERLAY_STALE', DiagnosticSeverity.warning),
  overlayOrphaned('OVERLAY_ORPHANED', DiagnosticSeverity.warning),
  patternNotImportable('PATTERN_NOT_IMPORTABLE', DiagnosticSeverity.warning),
  courseWithoutPattern('COURSE_WITHOUT_PATTERN', DiagnosticSeverity.warning),
  completenessAssumed('COMPLETENESS_ASSUMED', DiagnosticSeverity.warning);

  const DiagnosticCode(this.code, this.defaultSeverity);

  /// 稳定字符串，出现在报告里，供跨版本比对。
  final String code;

  /// 默认级别。
  final DiagnosticSeverity defaultSeverity;
}

/// 一条诊断。
class Diagnostic {
  const Diagnostic({
    required this.code,
    required this.message,
    this.path,
    this.severity,
    this.hint,
  });

  final DiagnosticCode code;

  /// 定位，如 `activities[3].weekday`、`#exams tbody tr[5]`、`entry.published`。
  final String? path;

  /// 中文说明，写给看报告的人。
  final String message;

  /// 覆盖诊断码的默认级别（少数场景同一码需要不同强度）。
  final DiagnosticSeverity? severity;

  /// 处理建议，可为空。
  final String? hint;

  DiagnosticSeverity get effectiveSeverity => severity ?? code.defaultSeverity;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code.code,
    'severity': effectiveSeverity.name,
    if (path != null) 'path': path,
    'message': message,
    if (hint != null) 'hint': hint,
  };

  @override
  String toString() {
    final where = path == null ? '' : ' ($path)';
    final tip = hint == null ? '' : ' → $hint';
    return '[${effectiveSeverity.name.toUpperCase()}] ${code.code}$where $message$tip';
  }
}

/// 解析报告：诊断 + 计数器。
///
/// 解析过程中可累积（[add]、[count]），`parse` 返回后应视为只读。
class ParseReport {
  ParseReport();

  final List<Diagnostic> _diagnostics = <Diagnostic>[];
  final Map<String, int> _counters = <String, int>{};

  List<Diagnostic> get diagnostics => List<Diagnostic>.unmodifiable(_diagnostics);
  Map<String, int> get counters => Map<String, int>.unmodifiable(_counters);

  void add(
    DiagnosticCode code,
    String message, {
    String? path,
    DiagnosticSeverity? severity,
    String? hint,
  }) {
    _diagnostics.add(
      Diagnostic(
        code: code,
        message: message,
        path: path,
        severity: severity,
        hint: hint,
      ),
    );
  }

  void addDiagnostic(Diagnostic diagnostic) => _diagnostics.add(diagnostic);

  /// 计数器自增，用于「解析 27 条、拒绝 1 条」这类可核对的数字。
  void count(String key, [int delta = 1]) {
    _counters[key] = (_counters[key] ?? 0) + delta;
  }

  void setCount(String key, int value) {
    _counters[key] = value;
  }

  Iterable<Diagnostic> get errors =>
      _diagnostics.where((d) => d.effectiveSeverity == DiagnosticSeverity.error);
  Iterable<Diagnostic> get warnings => _diagnostics
      .where((d) => d.effectiveSeverity == DiagnosticSeverity.warning);

  bool get hasError => errors.isNotEmpty;
  bool get isClean => _diagnostics.isEmpty;

  int countOf(DiagnosticCode code) =>
      _diagnostics.where((d) => d.code == code).length;

  bool has(DiagnosticCode code) => countOf(code) > 0;

  /// 合并另一份报告（批量解析时聚合子报告）。
  void absorb(ParseReport other) {
    _diagnostics.addAll(other._diagnostics);
    for (final entry in other._counters.entries) {
      count(entry.key, entry.value);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'counters': Map<String, Object?>.from(_counters),
    'diagnostics': <Object?>[for (final d in _diagnostics) d.toJson()],
  };

  String toPlainText() {
    final buffer = StringBuffer();
    for (final entry in _counters.entries) {
      buffer.writeln('${entry.key} = ${entry.value}');
    }
    if (_diagnostics.isNotEmpty) buffer.writeln('---');
    for (final d in _diagnostics) {
      buffer.writeln(d);
    }
    return buffer.toString();
  }
}
