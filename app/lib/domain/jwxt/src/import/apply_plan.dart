/// 把 [ImportPlan] 应用到一份内存状态上。
///
/// 生产环境里这一步是数据库事务（StudyFlow 的 `refreshOfficial` 内部已经包了事务），
/// 这里提供一个**纯函数版本**，用途有两个：
/// * 证明计划是幂等的（应用两次，第二次全是 `unchanged`）；
/// * 让「部分导入不删数据」「个人修正不被覆盖」这两条可以被测试直接断言。
///
/// tombstone 在内存里表现为「从表里移除」；StudyFlow 实际是打 `deletedAt` 标记，
/// 对规划而言两者等价（都不会再出现在有效记录里）。
library;

import '../core/result.dart';
import 'import_plan.dart';

/// 一份只读的「数据库现状」快照。
class ImportState {
  ImportState(Iterable<ExistingRecord> records)
    : records = <String, ExistingRecord>{
        for (final record in records) record.recordId: record,
      };

  ImportState._(this.records);

  final Map<String, ExistingRecord> records;

  List<ExistingRecord> get all => records.values.toList(growable: false);

  ExistingRecord? bySourceId(RecordKind kind, String sourceId) {
    for (final record in records.values) {
      if (record.kind == kind && record.sourceId == sourceId) return record;
    }
    return null;
  }

  int countOf(RecordKind kind) =>
      records.values.where((record) => record.kind == kind).length;

  /// 应用计划，返回新状态（不改动当前实例）。
  ///
  /// [idFactory] 为新记录生成主键；默认用 `off-{时间戳}-{序号}`。
  ImportState apply(
    ImportPlan plan, {
    required int now,
    String Function(int sequence)? idFactory,
  }) {
    final next = <String, ExistingRecord>{...records};
    var sequence = 0;
    String newId() => (idFactory ?? (index) => 'off-$now-$index')(sequence++);

    for (final action in plan.actions) {
      switch (action.action) {
        case PlanAction.create:
          final id = newId();
          next[id] = ExistingRecord(
            recordId: id,
            kind: action.kind,
            source: ExistingSource.official,
            sourceId: action.sourceId,
            contentHash: action.nextContentHash,
            parentCourseSourceId: action.parentSourceId,
            fields: action.nextFields,
          );
        case PlanAction.update:
          final current = next[action.recordId];
          if (current == null) continue; // 计划与实际状态不一致，跳过而不是崩
          next[current.recordId] = ExistingRecord(
            recordId: current.recordId,
            kind: current.kind,
            source: current.source,
            sourceId: current.sourceId,
            contentHash: action.nextContentHash ?? current.contentHash,
            revision: current.revision + 1,
            parentCourseSourceId: current.parentCourseSourceId,
            fields: action.nextFields.isEmpty
                ? current.fields
                : action.nextFields,
            overlayFields: current.overlayFields,
            overlayBaseContentHash: current.overlayBaseContentHash,
          );
        case PlanAction.tombstone:
          next.remove(action.recordId);
        case PlanAction.unchanged:
        case PlanAction.review:
        case PlanAction.skip:
          break;
      }
    }
    return ImportState._(next);
  }
}

/// 应用结果的可读摘要，便于测试与日志。
String describePlan(ImportPlan plan) {
  final buffer = StringBuffer(plan.summary());
  final errors = plan.report.errors.toList(growable: false);
  if (errors.isNotEmpty) {
    buffer.write(' | errors=${errors.length}');
  }
  return buffer.toString();
}

/// 断言用：计划里是否只包含「不改数据」的动作。
bool isNoOp(ImportPlan plan) =>
    plan.actions.every((action) => !action.mutates);

/// 便捷：完整度 + 计划的一句话结论。
String verdictOf(Completeness completeness, ImportPlan plan) =>
    '${completeness.label}｜${plan.summary()}';
