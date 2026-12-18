import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/appearance.dart';
import '../design/accent_picker.dart';
import '../design/components.dart';
import '../design/theme.dart';

class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(appearanceProvider)
      .when(
        data: (appearance) => _AppearanceEditor(initial: appearance),
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, _) => Scaffold(
          appBar: AppBar(title: const Text('外观与个性化')),
          body: StatePanel(
            kind: StateKind.error,
            title: '无法读取外观设置',
            action: TextButton(
              onPressed: () => ref.invalidate(appearanceProvider),
              child: const Text('重试'),
            ),
          ),
        ),
      );
}

class _AppearanceEditor extends ConsumerStatefulWidget {
  const _AppearanceEditor({required this.initial});
  final Appearance initial;

  @override
  ConsumerState<_AppearanceEditor> createState() => _AppearanceEditorState();
}

class _AppearanceEditorState extends ConsumerState<_AppearanceEditor> {
  late Appearance _draft = widget.initial;
  bool _saving = false;

  bool get _dirty =>
      _draft.mode != widget.initial.mode ||
      _draft.accent != widget.initial.accent ||
      _draft.glass != widget.initial.glass ||
      _draft.motion != widget.initial.motion;

  Future<void> _save() async {
    setState(() => _saving = true);
    final saved = await ref
        .read(appearanceProvider.notifier)
        .updateAppearance(_draft);
    if (!mounted) return;
    if (saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('外观设置已保存')));
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('外观设置保存失败，请重试。')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = switch (_draft.mode) {
      AppearanceMode.system => MediaQuery.platformBrightnessOf(context),
      AppearanceMode.light => Brightness.light,
      AppearanceMode.dark => Brightness.dark,
    };
    final accent = _draft.accent ?? brandPrimary.toARGB32();
    return Theme(
      data: studyFlowTheme(brightness, accent: _draft.accent),
      child: Builder(
        builder: (context) => SettingsDraftGuard(
          dirty: _dirty,
          child: Scaffold(
            appBar: AppBar(title: const Text('外观与个性化')),
            body: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: FlowMetrics.editorWidth,
                ),
                child: ListView(
                  padding: const EdgeInsets.all(FlowMetrics.field),
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.flow.panel,

                        borderRadius: BorderRadius.circular(
                          FlowMetrics.fieldRadius,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FlowMetrics.inset,
                              vertical: FlowMetrics.gap,
                            ),
                            child: Wrap(
                              spacing: FlowMetrics.gap,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text('颜色模式'),
                                for (final (mode, label) in const [
                                  (AppearanceMode.system, '跟随系统'),
                                  (AppearanceMode.light, '浅色'),
                                  (AppearanceMode.dark, '深色'),
                                ])
                                  ChoiceChip(
                                    key: ValueKey('mode-${mode.name}'),
                                    label: Text(label),
                                    showCheckmark: false,
                                    selected: _draft.mode == mode,
                                    onSelected: _saving
                                        ? null
                                        : (_) => setState(
                                            () =>
                                                _draft = _draft.withMode(mode),
                                          ),
                                  ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          ListTile(
                            title: const Text('主题色'),
                            subtitle: Text(
                              '#${(accent & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                            ),
                            trailing: CircleAvatar(
                              radius: 12,
                              backgroundColor: Color(accent),
                            ),
                            onTap: _saving
                                ? null
                                : () async {
                                    final color = await pickThemeColor(
                                      context,
                                      _draft.accent,
                                    );
                                    if (color == null || !mounted) return;
                                    final argb = color.toARGB32();
                                    setState(
                                      () => _draft = _draft.withAccent(
                                        argb == brandPrimary.toARGB32()
                                            ? null
                                            : argb,
                                      ),
                                    );
                                  },
                          ),
                          const Divider(height: 1),
                          SwitchListTile(
                            title: const Text('玻璃效果'),
                            value: _draft.glass,
                            onChanged: _saving
                                ? null
                                : (value) => setState(
                                    () => _draft = _draft.withGlass(value),
                                  ),
                          ),
                          const Divider(height: 1),
                          SwitchListTile(
                            title: const Text('界面动画'),
                            value: _draft.motion,
                            onChanged: _saving
                                ? null
                                : (value) => setState(
                                    () => _draft = _draft.withMotion(value),
                                  ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: FlowMetrics.field),
                    Wrap(
                      spacing: FlowMetrics.gap,
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () =>
                                    setState(() => _draft = const Appearance()),
                          child: const Text('恢复默认'),
                        ),
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: _dirty && !_saving ? _save : null,
                          child: const Text('保存设置'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
