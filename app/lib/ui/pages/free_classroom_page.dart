import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/free_classroom.dart';

class FreeClassroomPage extends StatefulWidget {
  const FreeClassroomPage({super.key});
  @override
  State<FreeClassroomPage> createState() => _Page();
}

class _Page extends State<FreeClassroomPage> {
  static const channel = MethodChannel('app.studyflow.mobile/education');
  String campus = '', detail = '', counts = '';
  DateTime date = DateTime.now();
  int first = 1, last = 13, minimum = 1, generation = 0;
  RoomSnapshot? result;
  RoomStatus state = RoomStatus.login;
  bool get loading => state == RoomStatus.loading;
  RoomScope get scope =>
      (campus: campus, date: date.toIso8601String().substring(0, 10));
  void clear() {
    result = null;
    detail = '';
    counts = '';
    state = RoomStatus.login;
  }

  Future<void> query({bool official = false}) async {
    final id = ++generation;
    final request = scope;
    setState(() {
      clear();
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
                'campus': campus,
                'both': campus.isEmpty,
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
          final parts = data['parts'] is List ? data['parts'] as List : [data];
          counts = parts
              .take(2)
              .whereType<Map>()
              .where(
                (p) =>
                    const ['友谊校区', '长安校区'].contains(p['campus']) &&
                    p['rows'] is List,
              )
              .map((p) => '${p['campus']} ${(p['rows'] as List).length} 行')
              .join(' · ');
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
      });
    }
  }

  Widget number(
    String title,
    int value,
    int low,
    int high,
    void Function(int) change,
  ) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelMedium),
          DropdownButton<int>(
            isExpanded: true,
            value: value,
            items: [
              for (var i = low; i <= high; i++)
                DropdownMenuItem(value: i, child: Text('$i 节')),
            ],
            onChanged: (v) => setState(() {
              change(v!);
              minimum = minimum.clamp(1, last - first + 1);
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = result;
    final rooms =
        snapshot
            ?.filter(first, last, minimum)
            .where((row) => campus.isEmpty || row.campus == campus)
            .toList(growable: false) ??
        [];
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
                    rooms[index - 1].campus,
                    rooms[index - 1].name,
                    rooms[index - 1].periods,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: '', label: Text('两校区')),
                        ButtonSegment(value: '友谊校区', label: Text('友谊校区')),
                        ButtonSegment(value: '长安校区', label: Text('长安校区')),
                      ],
                      selected: {campus},
                      onSelectionChanged: loading
                          ? null
                          : (s) => setState(() {
                              campus = s.single;
                              // Selecting a campus is a local projection of the last read.
                              if (result == null) clear();
                            }),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: loading ? null : pickDate,
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      label: Text(scope.date),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        number('起始', first, 1, last, (v) => first = v),
                        const SizedBox(width: 12),
                        number('截止', last, first, 13, (v) => last = v),
                        const SizedBox(width: 12),
                        number(
                          '至少连续',
                          minimum,
                          1,
                          last - first + 1,
                          (v) => minimum = v,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: loading
                          ? () => cancel(RoomStatus.cancelled)
                          : () => query(),
                      icon: Icon(loading ? Icons.close : Icons.search),
                      label: Text(loading ? '取消查询' : '查询空闲教室'),
                    ),
                    TextButton(
                      onPressed: loading ? null : () => query(official: true),
                      child: const Text('返回翱翔门户 · 打开官方查询页'),
                    ),
                    Text(
                      '官网请选择「按教室」，教学楼保持不限。结果仅反映官方空闲记录，不保证现场无人使用或实际开放。',
                      style: theme.textTheme.bodySmall,
                    ),
                    const Divider(height: 28),
                    if (loading) const LinearProgressIndicator(),
                    if (counts.isNotEmpty)
                      Text('官方总览 · $counts', style: theme.textTheme.bodySmall),
                    if (snapshot == null)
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
                      )
                    else ...[
                      Text(
                        '${snapshot.scope.campus} · ${scope.date} · ${snapshot.fetched.toString().substring(0, 19)} 获取',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      if (snapshot.omitted > 0)
                        Text(
                          '已排除同一校区内无法区分的重名记录，共 ${snapshot.omitted} 行。',
                          style: theme.textTheme.bodySmall,
                        ),
                      if (campus.isEmpty &&
                          snapshot.scope.campus != '两校区' &&
                          snapshot.incomplete == null)
                        Text('仅显示上次获取的${snapshot.scope.campus}，点击查询可获取两校区。'),
                      if (snapshot.incomplete != null)
                        Text(
                          '仅获取${snapshot.scope.campus}，另一个校区未完成。${snapshot.incomplete!.label}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      if (missing)
                        Text('上次未获取$campus，请点击查询，或切回已获取的校区。')
                      else if (state == RoomStatus.empty)
                        Text(state.label)
                      else if (rooms.isEmpty)
                        const Text('已读取总览，当前节次条件下没有匹配教室。')
                      else
                        Text(
                          '${rooms.length} 间 · 按最长连续空闲排序',
                          style: theme.textTheme.titleMedium,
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

  Widget roomCard(String roomCampus, String name, List<Period> spans) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(name, style: theme.textTheme.titleMedium),
                Text(roomCampus, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              spans
                  .map(
                    (p) => p.first == p.last
                        ? '第${p.first}节'
                        : '第${p.first}–${p.last}节',
                  )
                  .join('、'),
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
                          return Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(5),
                              color: active
                                  ? colors.primary
                                  : colors.surfaceContainerHighest,
                            ),
                            child: Text(
                              '$i',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: active
                                    ? colors.onPrimary
                                    : colors.onSurfaceVariant,
                              ),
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
