import 'dart:ui';

import 'package:flutter/material.dart';

import 'theme.dart';

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    required this.glass,
    this.radius = FlowMetrics.panelRadius,
    this.padding,
    this.blur = false,
    this.background,
  });

  final Widget child;
  final bool glass;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final bool blur;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final colors = context.flow;
    final borderRadius = BorderRadius.circular(radius);
    final surface = background ?? colors.panel;
    final content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: glass ? surface.withValues(alpha: blur ? .87 : .8) : surface,
        border: glass
            ? Border.all(color: colors.border.withValues(alpha: .5))
            : null,
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          if (glass && blur)
            BoxShadow(
              color: colors.shadow,
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
        ],
      ),
      child: glass && blur
          ? ClipRRect(
              borderRadius: borderRadius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: content,
              ),
            )
          : content,
    );
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, required this.children, this.title});

  final List<Widget> children;
  final String? title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: FlowMetrics.field),
    child: GlassSurface(
      glass: false,
      radius: FlowMetrics.panelRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title case final label?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 6),
              child: Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          for (final (index, child) in children.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: 12,
                endIndent: 12,
                color: context.flow.border.withValues(alpha: .5),
              ),
            child,
          ],
        ],
      ),
    ),
  );
}

class FlowBrand extends StatelessWidget {
  const FlowBrand({super.key, this.markOnly = false});

  final bool markOnly;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '学序 StudyFlow',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset('assets/brand/mark.png', width: 34, height: 34),
        if (!markOnly) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '学序',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    height: 1.12,
                  ),
                ),
                Text(
                  'StudyFlow',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: .65,
                    color: context.flow.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

enum StateKind { empty, loading, error, offline }

class StatePanel extends StatelessWidget {
  const StatePanel({
    super.key,
    required this.kind,
    required this.title,
    this.description,
    this.action,
  });

  final StateKind kind;
  final String title;
  final String? description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.flow;
    final icon = switch (kind) {
      StateKind.empty => Icons.inbox_outlined,
      StateKind.loading => Icons.hourglass_top_rounded,
      StateKind.error => Icons.error_outline_rounded,
      StateKind.offline => Icons.cloud_off_outlined,
    };
    return Semantics(
      liveRegion: kind == StateKind.error || kind == StateKind.loading,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: kind == StateKind.error ? colors.urgent : colors.accent,
            ),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (description case final text?) ...[
              const SizedBox(height: 6),
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.muted),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 6), action!],
          ],
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    required this.icon,
    required this.onOpen,
    this.detail,
    this.tint,
  });

  final String title;
  final IconData icon;
  final VoidCallback onOpen;
  final String? detail;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final colors = context.flow;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 20, color: tint ?? colors.accent),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (detail case final text?)
                  Text(
                    text,
                    style: TextStyle(fontSize: 12, color: colors.muted),
                  ),
                const SizedBox(width: 3),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.muted,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FlowIconTile extends StatelessWidget {
  const FlowIconTile({super.key, required this.icon, required this.tint});

  final IconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: tint.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Icon(icon, size: 18, color: tint),
      ),
    ),
  );
}

class FlowField extends StatelessWidget {
  const FlowField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: FlowMetrics.field),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: FlowMetrics.compact),
        Semantics(label: label, child: child),
      ],
    ),
  );
}

/// Guards system back and the app bar. Explicit Save and Cancel may pop directly.
class SettingsDraftGuard extends StatelessWidget {
  const SettingsDraftGuard({
    super.key,
    required this.dirty,
    required this.child,
  });
  final bool dirty;
  final Widget child;
  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !dirty,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || !dirty || ModalRoute.of(context)?.isCurrent != true) return;
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('修改还没保存'),
          content: const Text('离开后，本次修改会丢失。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('继续编辑'),
            ),
          ],
        ),
      );
      if (discard == true &&
          context.mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    },
    child: child,
  );
}
