enum RoomStatus {
  login('登录翱翔门户后将自动进入空闲教室。若未跳转，请点击门户卡片。'),
  loading('正在读取官方总览，请等待校区和日期切换完成。'),
  expired('空闲教室认证已失效。请重新进入翱翔门户，完成登录及服务授权后再查询。'),
  restricted('官方访问受限，本次查询已停止。请稍后再进入门户，按提示登录后手动查询。若仍受限，请等待服务恢复。'),
  timeout('查询超时，请检查网络或稍后再试。'),
  network('无法连接官方服务，请检查网络。'),
  invalid('无法确认总览结构，请打开官方页面核对。'),
  mismatch('总览与所选范围不一致，或尚未确认网格更新。'),
  empty('官方总览确认没有记录。'),
  ready('已读取官方总览'),
  cancelled('已取消查询。'),
  busy('另一个官方窗口正在使用，请完成后再查询。');

  const RoomStatus(this.label);
  final String label;
}

typedef RoomScope = ({String campus, String date});
typedef Period = ({int first, int last});

class RoomRow {
  const RoomRow(this.name, this.mask, [this.campus = '']);
  final String campus;
  final String name;
  final String mask;

  List<Period> intervals(int first, int last, int minimum) {
    final result = <Period>[];
    int? start;
    for (var i = first; i <= last + 1; i++) {
      if (i <= last && mask[i - 1] == '1') {
        start ??= i;
      } else if (start != null) {
        if (i - start >= minimum) result.add((first: start, last: i - 1));
        start = null;
      }
    }
    return result;
  }
}

class RoomSnapshot {
  RoomSnapshot(
    this.scope,
    this.status, [
    this.rows = const [],
    this.incomplete,
    this.omitted = 0,
  ]);
  final RoomStatus? incomplete;
  final int omitted;
  final RoomScope scope;
  final RoomStatus status;
  final List<RoomRow> rows;
  final fetched = DateTime.now();

  static RoomSnapshot parse(RoomScope scope, int generation, Object? data) {
    RoomSnapshot failure([RoomStatus s = RoomStatus.invalid]) =>
        RoomSnapshot(scope, s);
    if (data is! Map) return failure();
    final state = data['status'];
    if (state == 'batch') {
      final parts = data['parts'];
      if (scope.campus.isNotEmpty ||
          parts is! List ||
          parts.isEmpty ||
          parts.length > 2) {
        return failure();
      }
      final parsed = <RoomSnapshot>[];
      RoomStatus? rejected;
      for (final part in parts) {
        if (part is! Map ||
            !const ['ready', 'empty'].contains(part['status'])) {
          return failure();
        }
        final item = parse(scope, generation, part);
        if (item.status != RoomStatus.ready &&
            item.status != RoomStatus.empty) {
          rejected = item.status;
          continue;
        }
        parsed.add(item);
      }
      if (parsed.isEmpty) return failure(rejected ?? RoomStatus.invalid);
      if (parsed.length == 1) {
        final item = parsed.single;
        final reason = RoomStatus.values.firstWhere(
          (s) => s.name == data['failure'],
          orElse: () => RoomStatus.mismatch,
        );
        return RoomSnapshot(
          item.scope,
          item.status,
          item.rows,
          rejected ?? reason,
          item.omitted,
        );
      }
      if (parsed.first.scope.campus == parsed.last.scope.campus) {
        return failure(RoomStatus.mismatch);
      }
      final rows = parsed.expand((s) => s.rows).toList(growable: false);
      return RoomSnapshot(
        (campus: '两校区', date: scope.date),
        rows.isEmpty ? RoomStatus.empty : RoomStatus.ready,
        rows,
        null,
        parsed.first.omitted + parsed.last.omitted,
      );
    }
    if (state != 'ready' && state != 'empty') {
      return failure(
        RoomStatus.values.firstWhere(
          (s) => s.name == state,
          orElse: () => RoomStatus.invalid,
        ),
      );
    }
    final actual = data['campus'];
    if (actual != '友谊校区' && actual != '长安校区') {
      return failure(RoomStatus.mismatch);
    }
    if (scope.campus.isEmpty) {
      scope = (campus: actual as String, date: scope.date);
    }
    if (data['generation'] != generation ||
        data['date'] != scope.date ||
        data['campus'] != scope.campus ||
        data['building'] != '' ||
        data['fresh'] != true) {
      return failure(RoomStatus.mismatch);
    }
    final rows = data['rows'];
    if (rows is! List || rows.length > 1500) return failure();
    if (state == 'empty') {
      return rows.isEmpty && data['explicit'] == true
          ? failure(RoomStatus.empty)
          : failure();
    }
    if (rows.isEmpty) return failure();
    final seen = <String>{};
    final repeated = <String>{};
    final parsed = <RoomRow>[];
    for (final row in rows) {
      if (row is! Map) return failure();
      final name = row['name'];
      final mask = row['mask'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.length > 80 ||
          mask is! String ||
          !RegExp(r'^[10?]{13}$').hasMatch(mask)) {
        return failure();
      }
      if (!seen.add(name.trim())) repeated.add(name.trim());
      parsed.add(RoomRow(name.trim(), mask, scope.campus));
    }
    // Identical display names cannot safely be attributed to either room.
    parsed.removeWhere((row) => repeated.contains(row.name));
    if (parsed.isEmpty) return failure();
    return RoomSnapshot(
      scope,
      RoomStatus.ready,
      List.unmodifiable(parsed),
      null,
      rows.length - parsed.length,
    );
  }

  List<({String campus, String name, String mask, List<Period> periods})>
  filter(int first, int last, int minimum) {
    final result = rows
        .map(
          (row) => (
            campus: row.campus,
            name: row.name,
            mask: row.mask,
            periods: row.intervals(first, last, minimum),
          ),
        )
        .where((row) => row.periods.isNotEmpty)
        .toList();
    int longest(List<Period> spans) =>
        spans.map((p) => p.last - p.first + 1).reduce((a, b) => a > b ? a : b);
    result.sort((a, b) {
      final order = longest(b.periods).compareTo(longest(a.periods));
      return order == 0 ? a.name.compareTo(b.name) : order;
    });
    return result;
  }
}
