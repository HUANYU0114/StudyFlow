import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/item_timing.dart';
import '../../domain/local_item.dart';
import '../../domain/item_colors.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'item_editor.dart';

extension DueGroupLabel on DueGroup {
  String get label => switch (this) {
    DueGroup.overdue => '已逾期',
    DueGroup.today => '今天',
    DueGroup.nextSevenDays => '未来七天',
    DueGroup.later => '七天以后',
    DueGroup.undated => '无截止日期',
  };
}

class LocalDataView extends ConsumerWidget {
  const LocalDataView({super.key, required this.glass, required this.builder});

  final bool glass;
  final Widget Function(List<LocalItem>) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(localItemsProvider)
      .when(
        data: builder,
        loading: () => GlassSurface(
          glass: glass,
          child: const StatePanel(kind: StateKind.loading, title: '正在读取本地事项'),
        ),
        error: (_, _) => GlassSurface(
          glass: glass,
          child: StatePanel(
            kind: StateKind.error,
            title: '读取本地事项失败',
            action: TextButton(
              onPressed: () => ref.invalidate(localItemsProvider),
              child: const Text('重试'),
            ),
          ),
        ),
      );
}

class TodoListPage extends StatefulWidget {
  const TodoListPage({
    super.key,
    required this.items,
    required this.now,
    required this.glass,
  });

  final List<LocalItem> items;
  final DateTime now;
  final bool glass;

  @override
  State<TodoListPage> createState() => _TodoListPageState();
}

class _TodoListPageState extends State<TodoListPage> {
  DueGroup? _due;
  bool _completedOnly = false;

  void _filter(DueGroup? due, {bool completed = false}) => setState(() {
    _due = due;
    _completedOnly = completed;
  });

  @override
  Widget build(BuildContext context) {
    final pending = pendingTodos(widget.items, widget.now);
    final history = completedTodos(widget.items);
    final groups = <DueGroup, List<ItemOccurrence>>{};
    for (final entry in pending) {
      final group = dueGroup(entry, widget.now);
      if (!_completedOnly && (_due == null || _due == group)) {
        (groups[group] ??= []).add(entry);
      }
    }
    final showHistory = _due == null && history.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: FlowMetrics.gap,
          runSpacing: FlowMetrics.compact,
          children: [
            ChoiceChip(
              label: const Text('全部'),
              selected: _due == null && !_completedOnly,
              onSelected: (_) => _filter(null),
            ),
            for (final group in [
              DueGroup.today,
              DueGroup.nextSevenDays,
              DueGroup.later,
              DueGroup.overdue,
              DueGroup.undated,
            ])
              ChoiceChip(
                label: Text(group.label),
                selected: _due == group,
                onSelected: (_) => _filter(group),
              ),
            ChoiceChip(
              label: const Text('已完成'),
              selected: _completedOnly,
              onSelected: (_) => _filter(null, completed: true),
            ),
          ],
        ),
        const SizedBox(height: FlowMetrics.gap),
        if (groups.isEmpty && !showHistory)
          GlassSurface(
            glass: widget.glass,
            child: StatePanel(
              kind: StateKind.empty,
              title: _completedOnly ? '暂无已完成待办' : '暂无未完成待办',
            ),
          ),
        for (final group in groups.entries) ...[
          _TodoGroup(
            title: group.key.label,
            entries: group.value,
            glass: widget.glass,
          ),
          const SizedBox(height: 9),
        ],
        if (showHistory)
          _TodoGroup(
            key: const ValueKey('todo-completed-group'),
            title: '已完成',
            entries: history,
            glass: widget.glass,
          ),
      ],
    );
  }
}

class _TodoGroup extends StatelessWidget {
  const _TodoGroup({
    super.key,
    required this.title,
    required this.entries,
    required this.glass,
  });

  final String title;
  final List<ItemOccurrence> entries;
  final bool glass;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      for (final entry in entries) ...[
        GlassSurface(
          glass: glass,
          radius: FlowMetrics.fieldRadius,
          child: LocalItemTile(
            key: ValueKey((entry.item.id, entry.completionKey)),
            entry: entry,
            showActions: Theme.of(context).platform == TargetPlatform.windows,
            description: todoDescription(entry),
          ),
        ),
        const SizedBox(height: FlowMetrics.compact),
      ],
    ],
  );
}

String _clock(DateTime time) =>
    "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";

String eventDescription(ItemOccurrence entry, {bool hideDate = false}) {
  final day = entry.day;
  final start = entry.start;
  final end = entry.end;
  final item = entry.item;
  final startText = start == null
      ? (item.allDay ? '全天' : '时间未定')
      : _clock(start);
  final endText = end == null
      ? (start != null ? '结束时间未定' : null)
      : '${civilDay(end) == day ? '' : '${civilKey(civilDay(end))} '}${_clock(end)}';
  return [
    item.kind.label,
    if (!hideDate && day != null)
      entry.lastDay == null || entry.lastDay == day
          ? civilKey(day)
          : '${civilKey(day)} 至 ${civilKey(entry.lastDay!)}',
    if (start == null && end != null)
      '结束 $endText'
    else if (endText == null)
      startText
    else
      '$startText 至 $endText',
    item.displayLocation,
    if (item.repeat case final frequency?) repeatLabel(frequency),
  ].whereType<String>().join(' · ');
}

String todoDescription(ItemOccurrence entry, {bool overdue = false}) {
  final task = entry.item;
  return [
    if (overdue) '已逾期',
    if (entry.day case final day?) civilKey(day) else '无截止日期',
    if (entry.start case final start?) _clock(start),
    if (task.repeat case final frequency?) repeatLabel(frequency),
    if (task.subtasks.isNotEmpty)
      '${task.subtasks.where((subtask) => subtask.done).length}/${task.subtasks.length} 子任务',
  ].join(' · ');
}

class LocalItemTile extends ConsumerStatefulWidget {
  const LocalItemTile({
    super.key,
    required this.entry,
    required this.description,
    this.status,
    this.urgent = false,
    this.compact = false,
    this.finishing = false,
    this.showActions = false,
    this.onRestore,
    this.clock = DateTime.now,
  });

  final ItemOccurrence entry;
  final String description;
  final String? status;
  final bool urgent;
  final bool compact;
  final bool finishing;
  final bool showActions;
  final VoidCallback? onRestore;
  final DateTime Function() clock;

  @override
  ConsumerState<LocalItemTile> createState() => _LocalItemTileState();
}

class _LocalItemTileState extends ConsumerState<LocalItemTile> {
  bool _busy = false;

  Future<void> _complete(bool value) async {
    if (_busy) return;
    if (!value) widget.onRestore?.call();
    final entry = widget.entry;
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(localItemRepositoryProvider);
    final clock = widget.clock;
    Future<bool> change(bool completed) => repository.setTodoCompletion(
      entry.item.id,
      entry.completionKey,
      completed,
      clock().millisecondsSinceEpoch,
    );

    setState(() => _busy = true);
    try {
      if (!await change(value)) throw StateError('Task changed');
      if (value && messenger.mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('待办已完成'),
              action: SnackBarAction(
                label: '撤销',
                onPressed: () async {
                  try {
                    if (!await change(false)) throw StateError('Task changed');
                  } catch (_) {
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('恢复失败，请重试。')),
                      );
                    }
                  }
                },
              ),
            ),
          );
      }
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(value ? '更新待办失败，请重试。' : '恢复失败，请重试。')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final item = entry.item;
    final done = entry.completedAt != null || widget.finishing;
    final academic = item.kind == ItemKind.todo && item.courseId != null
        ? ref.watch(academicSnapshotProvider).asData?.value
        : null;
    final color = localItemColor(item, academic);
    final tint = color == null
        ? (item.kind == ItemKind.exam
              ? context.flow.urgent
              : context.flow.positive)
        : context.flow.eventMarker(Color(color));
    return ListTile(
      key: ValueKey('${item.id}/${entry.completionKey ?? ''}/$done'),
      dense: widget.compact ? true : null,
      onTap: widget.finishing
          ? null
          : () => openItemEditor(context, item.kind, item: item),
      leading: item.kind == ItemKind.todo
          ? Checkbox(
              semanticLabel: done ? '恢复未完成' : '完成待办',
              activeColor: tint,
              checkColor: color != null
                  ? const Color(0xff151929)
                  : context.flow.dark
                  ? context.flow.panel
                  : Colors.white,
              value: done,
              onChanged: _busy || widget.finishing
                  ? null
                  : (value) => _complete(value!),
            )
          : Icon(
              item.kind == ItemKind.exam
                  ? Icons.school_outlined
                  : Icons.event_outlined,
              color: tint,
            ),
      title: Text(
        item.title,
        maxLines: widget.compact ? 1 : null,
        overflow: widget.compact ? TextOverflow.ellipsis : null,
        style: done
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(
        widget.description,
        maxLines: widget.compact ? 2 : null,
        overflow: widget.compact ? TextOverflow.ellipsis : null,
        style: TextStyle(
          color: widget.urgent ? context.flow.urgent : context.flow.muted,
        ),
      ),
      trailing: widget.showActions && item.kind == ItemKind.todo
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: widget.finishing ? null : () => _showDetails(item),
                  child: const Text('详情'),
                ),
                OutlinedButton(
                  onPressed: _busy || widget.finishing
                      ? null
                      : () => _complete(!done),
                  child: Text(done ? '恢复' : '完成'),
                ),
              ],
            )
          : widget.status == null
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                widget.status!,
                textAlign: TextAlign.end,
                style: TextStyle(color: tint),
              ),
            ),
    );
  }

  Future<void> _showDetails(LocalItem item) => showDialog<void>(
    context: context,
    routeSettings: const RouteSettings(name: '/todo/detail'),
    builder: (dialog) => AlertDialog(
      title: Text(item.title),
      content: Text(widget.description),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(dialog);
            openItemEditor(context, item.kind, item: item);
          },
          child: const Text('编辑'),
        ),
      ],
    ),
  );
}
