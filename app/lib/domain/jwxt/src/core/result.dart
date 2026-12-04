/// 解析结果与批量完整性。
library;

import 'diagnostics.dart';
import 'payload.dart';

/// 一次解析结果。
class ParseResult<T> {
  ParseResult({
    required this.status,
    required this.report,
    this.value,
  });

  factory ParseResult.failure(SourceStatus status, ParseReport report) =>
      ParseResult<T>(status: status, report: report);

  final SourceStatus status;
  final ParseReport report;

  /// 仅当 [status] 为 [SourceStatus.ok] 时非空。
  final T? value;

  bool get ok => status == SourceStatus.ok && value != null;

  /// 有值但为空集合（合法的「真的没有」）。
  bool get isEmptyCollection {
    final current = value;
    if (current is Iterable) return current.isEmpty;
    return false;
  }

  ParseResult<R> map<R>(R? Function(T value) transform) {
    final current = value;
    if (current == null) {
      return ParseResult<R>(status: status, report: report);
    }
    return ParseResult<R>(
      status: status,
      report: report,
      value: transform(current),
    );
  }

  @override
  String toString() =>
      'ParseResult(${status.name}, value=${value == null ? 'null' : 'set'}, '
      'errors=${report.errors.length})';
}

/// 一次导入所依赖的抓取完整度。
///
/// 这是**唯一**允许决定「能不能删旧记录」的开关。
enum Completeness {
  /// 一次都没抓（或没有可用分片）。绝不能当成「完整且为空」。
  notAttempted,

  /// 全部分片都成功（哪怕都是空结果）。
  complete,

  /// 部分成功。可以新增/更新，但**绝不删除**。
  partial,

  /// 全部失败。
  failed;

  bool get canTombstone => this == Completeness.complete;
  bool get canWrite => this == Completeness.complete || this == Completeness.partial;

  String get label => switch (this) {
    Completeness.notAttempted => '未尝试',
    Completeness.complete => '完整',
    Completeness.partial => '部分成功',
    Completeness.failed => '全部失败',
  };
}

/// 由各分片状态汇总完整度。
///
/// 规则：
/// * 没有分片 → [Completeness.notAttempted]（空集合不等于成功）；
/// * 全部 `ok` → [Completeness.complete]（含「所有分片都合法为空」）；
/// * 有成功有失败 → [Completeness.partial]；
/// * 全部失败 → [Completeness.failed]。
Completeness completenessOf(Iterable<SourceStatus> statuses) {
  final list = statuses.toList(growable: false);
  if (list.isEmpty) return Completeness.notAttempted;
  final okCount = list.where((s) => s == SourceStatus.ok).length;
  if (okCount == list.length) return Completeness.complete;
  if (okCount > 0) return Completeness.partial;
  return Completeness.failed;
}
