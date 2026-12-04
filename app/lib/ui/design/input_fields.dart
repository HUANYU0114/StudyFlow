import 'package:flutter/material.dart';

import '../../data/input_history_repository.dart';
import '../../domain/input_history.dart';
import 'theme.dart';

InputDecoration editorDecoration(
  BuildContext context,
  String label, {
  bool isRequired = false,
  String? hint,
  String? error,
  Widget? trailing,
}) => InputDecoration(
  label: isRequired
      ? Text.rich(
          TextSpan(
            children: [
              TextSpan(text: label),
              TextSpan(
                text: '  必填',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
          key: ValueKey(label),
        )
      : null,
  labelText: isRequired ? null : label,
  hintText: hint,
  errorText: error,
  suffixIcon: trailing,
  filled: true,
  fillColor: isRequired ? context.flow.selected : context.flow.field,
  isDense: true,
  contentPadding: EdgeInsets.symmetric(
    horizontal: FlowMetrics.field,
    vertical: 12,
  ),
);

typedef PickedInput = ({String text, String? campus});

Future<PickedInput?> pickInputHistory(
  BuildContext context,
  InputHistoryRepository repository,
  InputKind kind, {
  required String label,
  String? campus,
  Map<String, String> campuses = const {},
}) => showDialog<PickedInput>(
  context: context,
  builder: (_) => _InputHistoryDialog(
    repository: repository,
    kind: kind,
    label: label,
    campus: campus,
    campuses: campuses,
  ),
);

class _InputHistoryDialog extends StatefulWidget {
  const _InputHistoryDialog({
    required this.repository,
    required this.kind,
    required this.label,
    required this.campus,
    required this.campuses,
  });
  final InputHistoryRepository repository;
  final InputKind kind;
  final String label;
  final String? campus;
  final Map<String, String> campuses;

  @override
  State<_InputHistoryDialog> createState() => _InputHistoryDialogState();
}

class _InputHistoryDialogState extends State<_InputHistoryDialog> {
  late Future<InputHistory> history = widget.repository.read();
  late String? campus = widget.campus;
  String query = '';
  bool removing = false;

  @override
  Widget build(BuildContext context) {
    final places = widget.kind == InputKind.location;
    return AlertDialog(
      title: Text('${widget.label}候选'),
      contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      content: SizedBox(
        width: 420,
        height:
            (MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom) *
            .44,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('history-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: '搜索或直接输入',
                isDense: true,
              ),
              onChanged: (text) => setState(() => query = text),
            ),
            if (places && widget.campuses.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<String>(
                  tooltip: '优先校区',
                  onSelected: (code) =>
                      setState(() => campus = code.isEmpty ? null : code),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: '', child: Text('全部校区')),
                    for (final option in widget.campuses.entries)
                      PopupMenuItem(
                        value: option.key,
                        child: Text(option.value),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '优先校区 · ${widget.campuses[campus] ?? '全部校区'}',
                          ),
                        ),
                        const Icon(Icons.expand_more, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: FutureBuilder<InputHistory>(
                future: history,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(child: Text('无法读取候选'));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final matches = snapshot.data!.search(
                    widget.kind,
                    query,
                    campus: campus,
                  );
                  if (matches.isEmpty) {
                    return const Center(child: Text('暂无匹配，可直接输入'));
                  }
                  return ListView(
                    padding: const EdgeInsets.only(bottom: FlowMetrics.gap),
                    children: [
                      for (final candidate in matches)
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          title: Text(candidate.text),
                          subtitle: candidate.campus == null
                              ? null
                              : Text(
                                  widget.campuses[candidate.campus] ??
                                      candidate.campus!.replaceFirst(
                                        'campus:',
                                        '',
                                      ),
                                ),
                          onTap: () => Navigator.pop(context, (
                            text: candidate.text,
                            campus: candidate.campus,
                          )),
                          trailing: IconButton(
                            tooltip: '移除候选 ${candidate.text}',
                            icon: const Icon(Icons.close, size: 19),
                            onPressed: removing
                                ? null
                                : () async {
                                    final confirmed = await showDialog<bool>(
                                      context: context,
                                      builder: (dialog) => AlertDialog(
                                        title: const Text('移除录入候选？'),
                                        content: Text(candidate.text),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog),
                                            child: const Text('取消'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog, true),
                                            child: const Text('移除'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (!mounted ||
                                        removing ||
                                        confirmed != true) {
                                      return;
                                    }
                                    setState(() => removing = true);
                                    try {
                                      await widget.repository.remove(candidate);
                                      if (mounted) {
                                        setState(() {
                                          history = widget.repository.read();
                                        });
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => removing = false);
                                      }
                                    }
                                  },
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: query.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (
                  text: query.trim(),
                  campus: campus,
                )),
          child: const Text('使用输入值'),
        ),
      ],
    );
  }
}
