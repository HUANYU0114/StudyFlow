/// 导入规划：把「解析结果」变成「对数据库应该做什么」，但**不动数据库**。
///
/// 这一层存在的唯一理由是安全。三条红线：
///
/// 1. **不完整就绝不删除。** `Completeness.partial` 只能新增/更新，
///    tombstone 一律抑制。空抓取（`notAttempted`）连写都不写。
/// 2. **不碰用户的东西。** 手工记录（`source == manual`）永远不进任何变更列表；
///    有个人修正（overlay）的官方记录，宁可挂「待确认」也不覆盖、不删除。
/// 3. **周次没解析出来的课，不许参与删除判定。** 否则「解析失败」会被当成
///    「官方已删除」，一次网络抖动就能清掉用户的课表。
library;

import '../core/diagnostics.dart';
import '../core/result.dart';
import '../core/text.dart';
import '../model/course.dart';
import '../model/weeks.dart';

/// 记录类型。
enum RecordKind { course, pattern }

/// 现有记录的来源。
enum ExistingSource { official, manual, unknown }

/// 数据库里已有的一条记录（只读快照，供规划使用）。
class ExistingRecord {
  const ExistingRecord({
    required this.recordId,
    required this.kind,
    required this.source,
    this.sourceId,
    this.contentHash,
    this.revision = 1,
    this.parentCourseSourceId,
    this.fields = const <String, Object?>{},
    this.overlayFields = const <String>{},
    this.overlayBaseContentHash,
  });

  /// 数据库主键。
  final String recordId;

  final RecordKind kind;
  final ExistingSource source;

  /// 官方记录的稳定标识；手工记录为 null。
  final String? sourceId;

  /// 上次写入时的内容指纹。
  final String? contentHash;

  final int revision;

  /// 排课所属课程的 `sourceId`。
  final String? parentCourseSourceId;

  /// 上次写入的字段快照（可选，用于算出「改了哪些字段」）。
  final Map<String, Object?> fields;

  /// 个人修正涉及的字段名；非空即表示有 overlay。
  final Set<String> overlayFields;

  /// 个人修正所基于的官方内容指纹。
  final String? overlayBaseContentHash;

  bool get hasOverlay => overlayFields.isNotEmpty;
  bool get isManual => source == ExistingSource.manual;
}

/// 规划出的单个动作。
enum PlanAction {
  /// 新建。
  create,

  /// 更新（官方内容变了，且没有需要保护的修正）。
  update,

  /// 完全没变，不写库。
  unchanged,

  /// 官方已无此记录且本次抓取完整 → 标记删除。
  tombstone,

  /// 需要人来决定（官方改动与个人修正冲突 / 归属存疑）。
  review,

  /// 明确跳过（数据不完整，不能导入）。
  skip,
}

/// 一个动作。
class PlannedAction {
  const PlannedAction({
    required this.action,
    required this.kind,
    required this.sourceId,
    required this.reason,
    this.recordId,
    this.parentSourceId,
    this.changedFields = const <String>[],
    this.diagnostic,
    this.nextContentHash,
    this.nextFields = const <String, Object?>{},
  });

  final PlanAction action;
  final RecordKind kind;
  final String sourceId;
  final String reason;
  final String? recordId;
  final String? parentSourceId;
  final List<String> changedFields;
  final DiagnosticCode? diagnostic;

  /// 写入后的内容指纹（create / update 才有）。
  final String? nextContentHash;

  /// 写入后的字段快照（create / update 才有）。
  final Map<String, Object?> nextFields;

  bool get mutates =>
      action == PlanAction.create ||
      action == PlanAction.update ||
      action == PlanAction.tombstone;

  Map<String, Object?> toJson() => <String, Object?>{
    'action': action.name,
    'kind': kind.name,
    'sourceId': sourceId,
    if (recordId != null) 'recordId': recordId,
    if (parentSourceId != null) 'parentSourceId': parentSourceId,
    'reason': reason,
    if (changedFields.isNotEmpty) 'changedFields': changedFields,
    if (diagnostic != null) 'diagnostic': diagnostic!.code,
  };

  @override
  String toString() => '${action.name}(${kind.name} $sourceId) $reason';
}

/// 策略开关。默认值一律选「保守」。
class ImportPolicy {
  const ImportPolicy({
    this.allowTombstoneWhenComplete = true,
    this.protectOverlay = true,
    this.importPatternsWithUnknownWeeks = false,
    this.createCoursesWithoutPatterns = false,
  });

  /// 完整抓取时是否允许 tombstone。
  final bool allowTombstoneWhenComplete;

  /// 有个人修正的记录是否保护（不覆盖、不删除，改挂待确认）。
  final bool protectOverlay;

  /// 周次未知的排课是否强行导入（默认不导）。
  final bool importPatternsWithUnknownWeeks;

  /// 没有任何可用排课的课程是否仍要建（默认不建，避免空壳课程）。
  final bool createCoursesWithoutPatterns;
}

/// 一次导入的完整计划。
class ImportPlan {
  ImportPlan({
    required this.completeness,
    required List<PlannedAction> actions,
    required this.report,
  }) : actions = List<PlannedAction>.unmodifiable(actions);

  final Completeness completeness;
  final List<PlannedAction> actions;
  final ParseReport report;

  List<PlannedAction> where(PlanAction action) =>
      actions.where((item) => item.action == action).toList(growable: false);

  int countOf(PlanAction action) => where(action).length;

  /// 是否会产生任何写操作。
  bool get mutates => actions.any((item) => item.mutates);

  /// tombstone 是否被允许（对外暴露，便于 UI 说明「为什么没删」）。
  bool get tombstoneAllowed => completeness.canTombstone;

  Map<String, Object?> toJson() => <String, Object?>{
    'completeness': completeness.name,
    'tombstoneAllowed': tombstoneAllowed,
    'counts': <String, Object?>{
      for (final action in PlanAction.values) action.name: countOf(action),
    },
    'actions': <Object?>[for (final item in actions) item.toJson()],
    'report': report.toJson(),
  };

  String summary() {
    final buffer = StringBuffer()
      ..write('完整度=${completeness.label} ')
      ..write('可删除=${tombstoneAllowed ? '是' : '否'} ');
    for (final action in PlanAction.values) {
      buffer.write('${action.name}=${countOf(action)} ');
    }
    return buffer.toString().trim();
  }
}

/// 生成导入计划。
///
/// 纯函数：不改任何入参，不产生副作用。
ImportPlan planImport({
  required Iterable<ParsedCourse> courses,
  required Iterable<ExistingRecord> existing,
  required Completeness completeness,
  ImportPolicy policy = const ImportPolicy(),
  ParseReport? report,
}) {
  final collector = report ?? ParseReport();
  final actions = <PlannedAction>[];

  // 0) 抓取本身没成功：一条动作都不产生。
  if (completeness == Completeness.failed ||
      completeness == Completeness.notAttempted) {
    collector.add(
      DiagnosticCode.importAborted,
      '抓取未成功（${completeness.label}），本次不产生任何写入',
      hint: '保留全部旧数据，提示用户重试',
    );
    return ImportPlan(
      completeness: completeness,
      actions: const <PlannedAction>[],
      report: collector,
    );
  }

  final official = <String, ExistingRecord>{};
  final others = <String, ExistingRecord>{};
  for (final record in existing) {
    final sourceId = record.sourceId;
    if (sourceId == null) continue;
    if (record.source == ExistingSource.official) {
      official.putIfAbsent('${record.kind.name}:$sourceId', () => record);
    } else {
      others.putIfAbsent('${record.kind.name}:$sourceId', () => record);
    }
  }

  var tombstoneAllowed = completeness.canTombstone && policy.allowTombstoneWhenComplete;
  if (completeness == Completeness.complete && !policy.allowTombstoneWhenComplete) {
    collector.add(
      DiagnosticCode.tombstoneSuppressed,
      '抓取完整但策略禁止删除，本次只做新增与更新',
      severity: DiagnosticSeverity.info,
    );
  }
  if (completeness == Completeness.partial) {
    collector.add(
      DiagnosticCode.tombstoneSuppressed,
      '部分成功（${completeness.label}），不删除任何旧记录',
      hint: '只有全部周次/全部学期都成功返回，才允许判定「官方已删除」',
      severity: DiagnosticSeverity.info,
    );
    tombstoneAllowed = false;
  }

  final parsedCourseIds = <String>{};
  final coursesWithUnknownWeeks = <String>{};
  final parsedPatternIds = <String>{};

  for (final course in _sorted(courses)) {
    parsedCourseIds.add(course.sourceId);
    if (course.hasUnresolvedWeeks) {
      coursesWithUnknownWeeks.add(course.sourceId);
    }

    final importable = policy.importPatternsWithUnknownWeeks
        ? course.patterns
        : course.importablePatterns;

    if (importable.isEmpty) {
      for (final pattern in course.patterns) {
        if (pattern.isImportable) continue;
        actions.add(
          PlannedAction(
            action: PlanAction.skip,
            kind: RecordKind.pattern,
            sourceId: pattern.sourceId,
            parentSourceId: course.sourceId,
            reason: '周次未知（${pattern.weeks.label}），不导入',
            diagnostic: DiagnosticCode.patternNotImportable,
          ),
        );
        collector.add(
          DiagnosticCode.patternNotImportable,
          '${course.name}：${pattern.weeks.label}，跳过该排课',
          path: pattern.sourceId,
        );
      }
      if (!policy.createCoursesWithoutPatterns) {
        final hasExisting = official.containsKey(
          '${RecordKind.course.name}:${course.sourceId}',
        );
        if (!hasExisting) {
          collector.add(
            DiagnosticCode.courseWithoutPattern,
            '${course.name}：没有任何可用排课，先不建这门课',
            path: course.sourceId,
          );
          actions.add(
            PlannedAction(
              action: PlanAction.skip,
              kind: RecordKind.course,
              sourceId: course.sourceId,
              reason: '没有任何可用排课，先不建这门课',
              diagnostic: DiagnosticCode.courseWithoutPattern,
            ),
          );
          continue;
        }
      }
    }

    _planCourseUpsert(
      course: course,
      official: official,
      others: others,
      actions: actions,
      collector: collector,
      policy: policy,
    );

    for (final pattern in importable) {
      parsedPatternIds.add(pattern.sourceId);
      _planPatternUpsert(
        course: course,
        pattern: pattern,
        official: official,
        others: others,
        actions: actions,
        collector: collector,
        policy: policy,
      );
    }
  }

  // 5) tombstone：官方有、本次没有。
  if (completeness.canTombstone || completeness == Completeness.partial) {
    for (final record in official.values) {
      final key = record.kind == RecordKind.course
          ? parsedCourseIds.contains(record.sourceId)
          : parsedPatternIds.contains(record.sourceId!);
      if (key) continue;

      // 排课缺失，但它的课程本次「周次没解析出来」→ 不能判定为已删除。
      if (record.kind == RecordKind.pattern &&
          _belongsToUnknownWeeksCourse(record, coursesWithUnknownWeeks)) {
        collector.add(
          DiagnosticCode.tombstoneSuppressed,
          '排课 ${record.sourceId} 本次未解析到，但其所属课程存在周次缺失，抑制删除',
          path: record.recordId,
        );
        actions.add(
          PlannedAction(
            action: PlanAction.skip,
            kind: RecordKind.pattern,
            sourceId: record.sourceId!,
            recordId: record.recordId,
            parentSourceId: record.parentCourseSourceId,
            reason: '所属课程周次缺失，无法判断是否已删除',
            diagnostic: DiagnosticCode.tombstoneSuppressed,
          ),
        );
        continue;
      }

      if (record.hasOverlay && policy.protectOverlay) {
        collector.add(
          DiagnosticCode.overlayOrphaned,
          '官方已无 ${record.sourceId}，但该记录有个人修正，未删除，留待确认',
          path: record.recordId,
        );
        actions.add(
          PlannedAction(
            action: PlanAction.review,
            kind: record.kind,
            sourceId: record.sourceId!,
            recordId: record.recordId,
            parentSourceId: record.parentCourseSourceId,
            reason: '官方已删除但本地有个人修正，需用户决定',
            diagnostic: DiagnosticCode.overlayOrphaned,
          ),
        );
        continue;
      }

      if (!tombstoneAllowed) {
        actions.add(
          PlannedAction(
            action: PlanAction.skip,
            kind: record.kind,
            sourceId: record.sourceId!,
            recordId: record.recordId,
            parentSourceId: record.parentCourseSourceId,
            reason: '本次抓取不完整，保留旧记录',
            diagnostic: DiagnosticCode.tombstoneSuppressed,
          ),
        );
        continue;
      }

      actions.add(
        PlannedAction(
          action: PlanAction.tombstone,
          kind: record.kind,
          sourceId: record.sourceId!,
          recordId: record.recordId,
          parentSourceId: record.parentCourseSourceId,
          reason: '官方已无此记录',
        ),
      );
    }
  }

  actions.sort((a, b) {
    final byKind = a.kind.index.compareTo(b.kind.index);
    if (byKind != 0) return byKind;
    final byAction = a.action.index.compareTo(b.action.index);
    return byAction != 0 ? byAction : a.sourceId.compareTo(b.sourceId);
  });

  return ImportPlan(
    completeness: completeness,
    actions: actions,
    report: collector,
  );
}

void _planCourseUpsert({
  required ParsedCourse course,
  required Map<String, ExistingRecord> official,
  required Map<String, ExistingRecord> others,
  required List<PlannedAction> actions,
  required ParseReport collector,
  required ImportPolicy policy,
}) {
  final key = '${RecordKind.course.name}:${course.sourceId}';
  final existing = official[key];
  final foreign = others[key];
  if (foreign != null) {
    collector.add(
      DiagnosticCode.manualRecordProtected,
      '已存在非官方记录占用了同一个稳定标识，未覆盖',
      path: foreign.recordId,
    );
    actions.add(
      PlannedAction(
        action: PlanAction.skip,
        kind: RecordKind.course,
        sourceId: course.sourceId,
        recordId: foreign.recordId,
        reason: '非官方记录占用同一标识，跳过',
        diagnostic: DiagnosticCode.manualRecordProtected,
      ),
    );
    return;
  }

  if (existing == null) {
    actions.add(
      PlannedAction(
        action: PlanAction.create,
        kind: RecordKind.course,
        sourceId: course.sourceId,
        reason: '新课程',
        nextContentHash: course.contentHash,
        nextFields: course.toStudyFlowJson(),
      ),
    );
    return;
  }

  if (existing.contentHash == course.contentHash) {
    actions.add(
      PlannedAction(
        action: PlanAction.unchanged,
        kind: RecordKind.course,
        sourceId: course.sourceId,
        recordId: existing.recordId,
        reason: '内容未变',
      ),
    );
    return;
  }

  if (existing.hasOverlay && policy.protectOverlay) {
    collector.add(
      DiagnosticCode.overlayStale,
      '官方内容已变更，但本地有个人修正（${existing.overlayFields.join('、')}），未覆盖',
      path: existing.recordId,
    );
    actions.add(
      PlannedAction(
        action: PlanAction.review,
        kind: RecordKind.course,
        sourceId: course.sourceId,
        recordId: existing.recordId,
        reason: '官方变更与个人修正冲突，需用户决定',
        changedFields: _diffFields(existing.fields, course.toStudyFlowJson()),
        diagnostic: DiagnosticCode.overlayStale,
      ),
    );
    return;
  }

  actions.add(
    PlannedAction(
      action: PlanAction.update,
      kind: RecordKind.course,
      sourceId: course.sourceId,
      recordId: existing.recordId,
      reason: '官方内容已变更',
      changedFields: _diffFields(existing.fields, course.toStudyFlowJson()),
      nextContentHash: course.contentHash,
      nextFields: course.toStudyFlowJson(),
    ),
  );
}

void _planPatternUpsert({
  required ParsedCourse course,
  required ParsedPattern pattern,
  required Map<String, ExistingRecord> official,
  required Map<String, ExistingRecord> others,
  required List<PlannedAction> actions,
  required ParseReport collector,
  required ImportPolicy policy,
}) {
  final key = '${RecordKind.pattern.name}:${pattern.sourceId}';
  final existing = official[key];
  final foreign = others[key];
  if (foreign != null) {
    actions.add(
      PlannedAction(
        action: PlanAction.skip,
        kind: RecordKind.pattern,
        sourceId: pattern.sourceId,
        recordId: foreign.recordId,
        parentSourceId: course.sourceId,
        reason: '非官方记录占用同一标识，跳过',
        diagnostic: DiagnosticCode.manualRecordProtected,
      ),
    );
    return;
  }

  if (existing == null) {
    actions.add(
      PlannedAction(
        action: PlanAction.create,
        kind: RecordKind.pattern,
        sourceId: pattern.sourceId,
        parentSourceId: course.sourceId,
        reason: '新排课',
        nextContentHash: pattern.contentHash,
        nextFields: pattern.toStudyFlowJson(),
      ),
    );
    return;
  }

  if (existing.contentHash == pattern.contentHash) {
    actions.add(
      PlannedAction(
        action: PlanAction.unchanged,
        kind: RecordKind.pattern,
        sourceId: pattern.sourceId,
        recordId: existing.recordId,
        parentSourceId: course.sourceId,
        reason: '内容未变',
      ),
    );
    return;
  }

  if (existing.hasOverlay && policy.protectOverlay) {
    actions.add(
      PlannedAction(
        action: PlanAction.review,
        kind: RecordKind.pattern,
        sourceId: pattern.sourceId,
        recordId: existing.recordId,
        parentSourceId: course.sourceId,
        reason: '官方排课变更与个人修正冲突，需用户决定',
        diagnostic: DiagnosticCode.overlayStale,
      ),
    );
    return;
  }

  actions.add(
    PlannedAction(
      action: PlanAction.update,
      kind: RecordKind.pattern,
      sourceId: pattern.sourceId,
      recordId: existing.recordId,
      parentSourceId: course.sourceId,
      reason: '官方排课已变更',
      changedFields: _diffFields(existing.fields, pattern.toStudyFlowJson()),
      nextContentHash: pattern.contentHash,
      nextFields: pattern.toStudyFlowJson(),
    ),
  );
}

bool _belongsToUnknownWeeksCourse(
  ExistingRecord record,
  Set<String> coursesWithUnknownWeeks,
) {
  final parent = record.parentCourseSourceId;
  if (parent != null) return coursesWithUnknownWeeks.contains(parent);
  final sourceId = record.sourceId;
  if (sourceId == null) return false;
  for (final courseId in coursesWithUnknownWeeks) {
    if (sourceId.startsWith('$courseId:p:')) return true;
  }
  return false;
}

List<String> _diffFields(
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  if (before.isEmpty) return const <String>['content'];
  final changed = <String>[];
  final keys = <String>{...before.keys, ...after.keys};
  for (final key in keys) {
    if (formatDeep(before[key]) != formatDeep(after[key])) changed.add(key);
  }
  changed.sort();
  return changed;
}

/// 深比较用的稳定字符串化（避免 Map/List 的 toString 顺序问题）。
String formatDeep(Object? value) {
  if (value == null) return 'null';
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return '{${keys.map((key) => '$key:${formatDeep(value[key])}').join(',')}}';
  }
  if (value is Iterable) {
    return '[${value.map(formatDeep).join(',')}]';
  }
  if (value is double) return formatNumber(value);
  return value.toString();
}

Iterable<ParsedCourse> _sorted(Iterable<ParsedCourse> courses) {
  final list = courses.toList(growable: false);
  list.sort((a, b) => a.sourceId.compareTo(b.sourceId));
  return list;
}

/// 便于「未解析周次」统计。
extension ParsedCourseWeeks on ParsedCourse {
  Iterable<TeachingWeeksDraft> get weekDrafts =>
      patterns.map((pattern) => pattern.weeks);
}
