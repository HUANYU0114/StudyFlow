import 'package:flutter/material.dart';

import '../../data/notice_repository.dart';
import '../../data/grade_notice_presentation.dart';
import '../../domain/business_notice.dart';

class NoticeCenterPage extends StatefulWidget {
  const NoticeCenterPage({
    super.key,
    required this.repository,
    required this.onOpen,
    this.exerciseMessage,
  });
  final NoticeRepository repository;
  final ValueChanged<BusinessNotice> onOpen;
  final String? exerciseMessage;

  @override
  State<NoticeCenterPage> createState() => _NoticeCenterState();
}

class _NoticeCenterState extends State<NoticeCenterPage> {
  late final _notices = widget.repository.watch();
  late final _grades = GradeNoticePresentation(widget.repository.database);
  List<BusinessNotice>? _previous;
  Future<Map<String, String>>? _titles;

  Future<Map<String, String>>? _present(List<BusinessNotice> notices) {
    if (!identical(_previous, notices)) {
      _previous = notices;
      _titles = _grades.titles(notices);
    }
    return _titles;
  }

  NoticeKind? _kind;
  bool _unreadOnly = false;

  Future<void> _read([BusinessNotice? notice]) async {
    try {
      await widget.repository.markRead(notice?.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂时无法保存已读状态。')));
      }
      return;
    }
    if (!mounted) return;
    if (notice == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已将全部通知标为已读')));
      return;
    }
    Navigator.of(context).pop();
    widget.onOpen(notice);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<BusinessNotice>>(
      stream: _notices,
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <BusinessNotice>[];
        final unread = all.where((record) => !record.read).length;
        final visible = all
            .where(
              (record) =>
                  (_kind == null || _kind == record.kind) &&
                  (!_unreadOnly || !record.read),
            )
            .toList();
        return Scaffold(
          appBar: AppBar(
            title: Text(
              widget.exerciseMessage != null
                  ? '教务通知演练'
                  : unread == 0
                  ? '通知中心'
                  : '通知中心 · $unread 条未读',
            ),
            actions: [
              TextButton(
                onPressed: unread == 0 ? null : _read,
                child: const Text('全部已读'),
              ),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  if (widget.exerciseMessage case final message?)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(message),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PopupMenuButton<int>(
                            tooltip: '按通知类型筛选',
                            initialValue: _kind?.index ?? -1,
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: -1,
                                child: Text('全部类型'),
                              ),
                              for (final kind in NoticeKind.values)
                                PopupMenuItem(
                                  value: kind.index,
                                  child: Text(kind.label),
                                ),
                            ],
                            onSelected: (index) => setState(
                              () => _kind = index < 0
                                  ? null
                                  : NoticeKind.values[index],
                            ),
                            child: Chip(
                              label: Text(_kind?.label ?? '全部类型'),
                              avatar: const Icon(Icons.expand_more_rounded),
                              side: BorderSide.none,
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.surface,
                            ),
                          ),
                          FilterChip(
                            label: const Text('只看未读'),
                            selected: _unreadOnly,
                            onSelected: (v) => setState(() => _unreadOnly = v),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: snapshot.hasError
                        ? const Center(child: Text('暂时无法读取通知。'))
                        : !snapshot.hasData
                        ? const Center(child: CircularProgressIndicator())
                        : visible.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.notifications_none_rounded,
                                    size: 36,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    all.isEmpty
                                        ? '暂时还没有通知'
                                        : _unreadOnly
                                        ? '没有未读通知'
                                        : '该类型暂无通知',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                  if (_kind != null || _unreadOnly)
                                    TextButton(
                                      onPressed: () => setState(() {
                                        _kind = null;
                                        _unreadOnly = false;
                                      }),
                                      child: const Text('查看全部通知'),
                                    )
                                  else
                                    const Padding(
                                      padding: EdgeInsets.all(12),
                                      child: Text('提醒和教务变更会显示在这里。'),
                                    ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: visible.length,
                            separatorBuilder: (context, index) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final notice = visible[index];
                              final moment =
                                  DateTime.fromMillisecondsSinceEpoch(
                                    notice.observedAt,
                                  );
                              final locale = MaterialLocalizations.of(context);
                              return ListTile(
                                tileColor: notice.read
                                    ? null
                                    : Theme.of(context).colorScheme.surface,
                                titleTextStyle: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      fontWeight: notice.read
                                          ? FontWeight.w400
                                          : FontWeight.w600,
                                    ),
                                leading: Icon(
                                  notice.read
                                      ? Icons.notifications_none
                                      : Icons.notifications,
                                ),
                                title: notice.kind != NoticeKind.grades
                                    ? Text(notice.title)
                                    : FutureBuilder<Map<String, String>>(
                                        future: _present(all),
                                        builder: (context, value) => Text(
                                          value.data?[notice.id] ??
                                              notice.title,
                                        ),
                                      ),
                                subtitle: Text(
                                  '${notice.kind.label} · ${locale.formatShortDate(moment)} ${TimeOfDay.fromDateTime(moment).format(context)}',
                                ),
                                trailing: !notice.read
                                    ? IconButton(
                                        icon: const Icon(Icons.done),
                                        tooltip: '标为已读',
                                        onPressed: () async {
                                          try {
                                            await widget.repository.markRead(
                                              notice.id,
                                            );
                                          } catch (_) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(
                                                context,
                                              ).showSnackBar(
                                                const SnackBar(
                                                  content: Text('暂时无法保存已读状态。'),
                                                ),
                                              );
                                            }
                                          }
                                        },
                                      )
                                    : null,
                                onTap: () => _read(notice),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
