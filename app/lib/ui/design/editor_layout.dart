import 'package:flutter/material.dart';

import 'theme.dart';

class EditorLayout extends StatelessWidget {
  const EditorLayout({
    super.key,
    required this.title,
    required this.busy,
    required this.onSave,
    required this.child,
    this.onDelete,
  });

  final String title;
  final bool busy;
  final VoidCallback onSave;
  final VoidCallback? onDelete;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FlowMetrics.editorWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    4,
                    4,
                    FlowMetrics.inset,
                    FlowMetrics.gap,
                  ),
                  child: Row(
                    children: [
                      BackButton(onPressed: busy ? () {} : null),
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      if (onDelete != null)
                        IconButton(
                          tooltip: '删除',
                          onPressed: busy ? null : onDelete,
                          icon: const Icon(Icons.delete_outline),
                        ),
                      FilledButton(
                        onPressed: busy ? null : onSave,
                        child: Text(busy ? '保存中' : '保存'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: IgnorePointer(ignoring: busy, child: child),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class EditorSectionTitle extends StatelessWidget {
  const EditorSectionTitle(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: FlowMetrics.inset,
      bottom: FlowMetrics.gap,
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: context.flow.accent,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
