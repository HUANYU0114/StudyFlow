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
    if (notice == null || !mounted) return;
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
                  SizedBox(
                    height: 58,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilterChip(
                            label: const Text('只看未读'),
                            selected: _unreadOnly,
                            onSelected: (value) =>
                                setState(() => _unreadOnly = value),
                          ),
                        ),
                        for (final kind in <NoticeKind?>[
                          null,
                          ...NoticeKind.values,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(kind?.label ?? '全部'),
                              selected: _kind == kind,
                              onSelected: (_) => setState(() => _kind = kind),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: snapshot.hasError
                        ? const Center(child: Text('暂时无法读取通知。'))
                        : !snapshot.hasData
                        ? const Center(child: CircularProgressIndicator())
                        : visible.isEmpty
                        ? Center(
                            child: Text(_unreadOnly ? '没有未读通知。' : '没有相关通知。'),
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
                                  '${notice.kind.label} · ${locale.formatShortDate(moment)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(moment))}',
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
