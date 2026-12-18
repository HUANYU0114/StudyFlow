import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/free_classroom.dart';
import 'classroom_filter_page.dart';

// Lives with the home shell. No database, sync job or persistent storage.
class ClassroomSession {
  final entries =
      <String, ({RoomSnapshot snapshot, Map<String, int> counts})>{};
  String campus = '';
  ClassroomFilter filter = const ClassroomFilter();
  final areas = <String, Set<String>>{};
}

class FreeClassroomPage extends StatefulWidget {
  const FreeClassroomPage({super.key, this.session});
  final ClassroomSession? session;
  @override
  State<FreeClassroomPage> createState() => _Page();
}

class _Page extends State<FreeClassroomPage> {
  static const channel = MethodChannel('app.studyflow.mobile/education');
  String campus = '', detail = '';
  Map<String, int> counts = {};
  late final session = widget.session ?? ClassroomSession();
  @override
  void initState() {
    super.initState();
    campus = session.campus;
    restore();
  }

  void restore() {
    session.entries.removeWhere(
      (_, entry) =>
          !DateUtils.isSameDay(entry.snapshot.fetched, DateTime.now()),
    );
    final entry = session.entries[scope.date];
    if (entry == null) return;
    result = entry.snapshot;
    counts = entry.counts;
    state = entry.snapshot.status;
    if (entry.snapshot.scope.campus != '两校区') {
      campus = entry.snapshot.scope.campus;
    }
  }

  DateTime date = DateTime.now();
  int generation = 0;
  RoomSnapshot? result;
  RoomStatus state = RoomStatus.login;
  bool get loading => state == RoomStatus.loading;
  RoomScope get scope =>
      (campus: '', date: date.toIso8601String().substring(0, 10));
  void clear() {
    result = null;
    detail = '';
    counts = {};
    state = RoomStatus.login;
  }

  Future<void> query({bool official = false}) async {
    final id = ++generation;
    final request = scope;
    setState(() {
      detail = '';
      state = RoomStatus.loading;
    });
    try {
      final script = official
          ? ''
          : (await rootBundle.loadString(
              'assets/free_classroom.js',
            )).replaceFirst(
              '__ROOM_QUERY__',
              jsonEncode({
                'date': request.date,
                'campus': '',
                'both': true,
                'generation': id,
              }),
            );
      if (!mounted || generation != id) return;
      final raw = await channel
          .invokeMethod<String>('queryRoom', script)
          .timeout(const Duration(minutes: 5));
      if (!mounted || generation != id) return;
      if (raw == null || raw.length > 200000) throw const FormatException();
      final data = raw.startsWith('{') ? jsonDecode(raw) : {'status': raw};
      final snapshot = RoomSnapshot.parse(request, id, data);
      setState(() {
        state = snapshot.status;
        if (data is Map) {
          detail = switch (data['reason']) {
            'mode' => ' 请切换到「按教室」。',
            'week' => ' 未确认本周的完整日期栏。',
            'building' => ' 请将教学楼恢复为不限。',
            'campus' => ' 请核对官网校区。',
            'day' => ' 请核对官网选中日期。',
            'stale' || 'order' => ' 条件已变，未确认新网格。',
            'grid' || 'structure' || 'cells' => ' 未确认完整的13节状态。',
            _ => '',
          };
        }
        if (state == RoomStatus.restricted && data is Map) {
          final site = switch (data['site']) {
            'portal' => '翱翔门户',
            'auth' => '身份认证',
            'service' => '教室服务',
            _ => '学校页面',
          };
          final code = data['code'];
          if (const [403, 412, 429].contains(code)) {
            detail = ' $site HTTP $code';
          }
        }
        if (state == RoomStatus.ready || state == RoomStatus.empty) {
          result = snapshot;
          final parts = data['parts'] is List ? data['parts'] as List : [data];
          counts = {
            for (final part in parts.whereType<Map>())
              if (part['campus'] is String && part['rows'] is List)
                part['campus'] as String: (part['rows'] as List).length,
          };
          if (snapshot.scope.campus != '两校区') {
            campus = snapshot.scope.campus;
          } else if (campus.isEmpty) {
            campus = counts.keys.first;
          }
          session.campus = campus;
          session.entries[request.date] = (snapshot: snapshot, counts: counts);
        }
      });
    } on TimeoutException {
      if (mounted && generation == id) cancel(RoomStatus.timeout);
    } on PlatformException catch (e) {
      if (mounted && generation == id) {
        setState(
          () => state = e.code == 'busy' ? RoomStatus.busy : RoomStatus.network,
        );
      }
    } catch (_) {
      if (mounted && generation == id) {
        setState(() => state = RoomStatus.invalid);
      }
    }
  }

  void cancel(RoomStatus next) {
    generation++;
    unawaited(channel.invokeMethod<void>('cancelRoom'));
    setState(() => state = next);
  }

  @override
  void dispose() {
    if (loading) unawaited(channel.invokeMethod<void>('cancelRoom'));
    super.dispose();
  }

  Future<void> pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(date.year - 1),
      lastDate: DateTime(date.year + 2),
    );
    if (mounted && d != null && !loading && !DateUtils.isSameDay(d, date)) {
      setState(() {
        date = d;
        clear();
        restore();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = result;
    final available = {
      for (final row in snapshot?.rows ?? const <RoomRow>[])
        if (row.campus == campus) roomArea(row.name),
    };
    final areas = session.areas[campus] ?? const <String>{};
    final filter = session.filter;
    final rooms =
        snapshot
            ?.filter(filter.first, filter.last, filter.minimum)
            .where(
              (room) =>
                  room.campus == campus &&
                  (areas.isEmpty || areas.contains(roomArea(room.name))),
            )
            .toList(growable: false) ??
        [];
    final compact =
        snapshot != null &&
        (state == RoomStatus.ready || state == RoomStatus.empty);
    final missing =
        snapshot != null &&
        campus.isNotEmpty &&
        snapshot.scope.campus != '两校区' &&
        snapshot.scope.campus != campus;
    return Scaffold(
      appBar: AppBar(
        title: const Text('空闲教室'),
        actions: [
          IconButton(
            tooltip: '查询说明',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('查询说明'),
                content: Text(
                  [
                    '空闲教室使用独立的服务认证，首次查询可能需要再次登录门户。一次查询两个校区。',
                    '按最长连续空闲时间排序。绿色为符合条件的空闲节次，红色为已占用，灰色为未确认或未入选。请以现场开放情况为准。',
                    if (snapshot != null)
                      '获取时间 ${snapshot.fetched.toString().substring(0, 19)}',
                    if ((snapshot?.omitted ?? 0) > 0)
                      '已排除 ${snapshot!.omitted} 条同名记录。',
                  ].join('\n\n'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
          ),
          if (compact)
            IconButton(
              tooltip: '打开官方查询页',
              onPressed: () => query(official: true),
              icon: const Icon(Icons.open_in_new_rounded),
            ),
          IconButton(
            tooltip: '手动刷新',
            onPressed: loading ? null : () => query(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: rooms.length + 1,
              itemBuilder: (context, index) {
                if (index > 0) {
                  return roomCard(
                    rooms[index - 1].name,
                    rooms[index - 1].periods,
                    rooms[index - 1].mask,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: '友谊校区', label: Text('友谊校区')),
                        ButtonSegment(value: '长安校区', label: Text('长安校区')),
                      ],
                      emptySelectionAllowed: true,
                      selected: {if (campus.isNotEmpty) campus},
                      onSelectionChanged: loading
                          ? null
                          : (s) => setState(() {
                              if (s.isEmpty) return;
                              campus = s.single;
                              session.campus = campus;
                            }),
                    ),
                    const SizedBox(height: 12),
                    ClassroomFilters(
                      key: ValueKey(campus),
                      date: scope.date,
                      onDate: pickDate,
                      enabled: !loading,
                      filter: filter,
                      areas: {...available, ...areas}.toList()..sort(),
                      selected: areas,
                      onAreas: (next) =>
                          setState(() => session.areas[campus] = next),
                      onFilter: (next) => setState(() => session.filter = next),
                    ),
                    if (!compact) ...[
                      FilledButton.icon(
                        onPressed: loading
                            ? () => cancel(RoomStatus.cancelled)
                            : () => query(),
                        icon: Icon(loading ? Icons.close : Icons.search),
                        label: Text(
                          loading
                              ? '取消查询'
                              : state == RoomStatus.restricted
                              ? '重新查询'
                              : snapshot == null
                              ? '查询空闲教室'
                              : '刷新两校区',
                        ),
                      ),
                      TextButton(
                        onPressed: loading ? null : () => query(official: true),
                        child: const Text('打开官方查询页'),
                      ),
                    ],
                    if (loading) const LinearProgressIndicator(),
                    if (state == RoomStatus.login)
                      const Text('首次查询可能需要重新登录门户。', textAlign: TextAlign.center)
                    else if (!compact)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          state.label + detail,
                          style: state == RoomStatus.restricted
                              ? theme.textTheme.titleMedium?.copyWith(
                                  color: theme.colorScheme.error,
                                )
                              : null,
                        ),
                      ),
                    if (snapshot != null) ...[
                      if (state != RoomStatus.ready &&
                          state != RoomStatus.empty)
                        const Text('以下为上次成功查询的结果'),
                      if (snapshot.incomplete != null)
                        Text(
                          '仅获取${snapshot.scope.campus}，另一个校区未完成。${snapshot.incomplete!.label}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      if (missing)
                        Text('上次未获取$campus，请点击查询，或切回已获取的校区。')
                      else if (snapshot.status == RoomStatus.empty)
                        Text(snapshot.status.label)
                      else if (rooms.isEmpty)
                        const Text('当前区域和节次没有匹配教室，请调整筛选条件。')
                      else
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text(
                              '${rooms.length} 间',
                              style: theme.textTheme.titleMedium,
                            ),
                            Wrap(
                              spacing: 12,
                              children: [
                                for (final status in _Slot.values)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.circle,
                                        size: 10,
                                        color: status.color(context),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(status.label),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                    ],
                    const SizedBox(height: 8),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget roomCard(String name, List<Period> spans, String mask) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  spans
                      .map(
                        (p) => p.first == p.last
                            ? '第${p.first}节'
                            : '第${p.first}–${p.last}节',
                      )
                      .join('、'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ExcludeSemantics(
              child: Row(
                children: [
                  for (var i = 1; i <= 13; i++)
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final active = spans.any(
                            (p) => i >= p.first && i <= p.last,
                          );
                          final status = active
                              ? _Slot.free
                              : mask[i - 1] == '0'
                              ? _Slot.busy
                              : _Slot.other;
                          return Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            alignment: Alignment.center,
                            height: 7,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(3),
                              color: status.color(context),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Slot {
  free('空闲'),
  busy('占用'),
  other('其他');

  const _Slot(this.label);
  final String label;
  Color color(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (this) {
      free => dark ? const Color(0xff55d6a1) : const Color(0xff07835c),
      busy => dark ? const Color(0xffff8882) : const Color(0xffcf4944),
      other => dark ? const Color(0xff737780) : const Color(0xffc6cbd2),
    };
  }
}
