import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/developer_mode.dart';
import '../design/accent_picker.dart';
import '../design/components.dart';
import '../design/theme.dart';
import '../../app/widget_runtime.dart';
import '../../data/widget_data.dart';
import '../../domain/widget_projection.dart';

enum _DrawerSection {
  preview('抽屉预览'),
  appearance('Windows 组件外观'),
  content('Windows 组件内容'),
  interaction('Windows 组件交互');

  const _DrawerSection(this.title);
  final String title;
}

class WidgetSettingsPage extends ConsumerStatefulWidget {
  const WidgetSettingsPage({super.key, this.runtimeOnly = false})
    : _section = null;
  const WidgetSettingsPage._detail(this._section) : runtimeOnly = false;
  final bool runtimeOnly;
  final _DrawerSection? _section;
  @override
  ConsumerState<WidgetSettingsPage> createState() => _WidgetSettingsPageState();
}

class _WidgetSettingsPageState extends ConsumerState<WidgetSettingsPage> {
  bool _busy = false;
  bool _enabled = false;
  bool _startup = false;
  bool _startMinimized = false;
  bool _loaded = false;
  String? _status;
  WidgetFeed? _feed;
  var _appearance = Map<String, dynamic>.of(_defaults);

  static const _defaults = <String, dynamic>{
    'showBrand': true,
    'showNextSchedule': true,
    'showTodoCount': true,
    'showExamCountdown': true,
    'showExams': true,
    'showSchedules': true,
    'showTodos': true,
    'showExamVenue': true,
    'maximumRows': 6,
    'examRows': 6,
    'scheduleRows': 6,
    'todoRows': 6,
    'firstCategory': 'exam',
    'hoverExpands': true,
    'lockPosition': false,
    'darkMode': false,
    'reduceMotion': false,
    'enableShadow': false,
    'backgroundOpacity': 0.92,
    'accentColor': '#9174D4',
    'cornerRadius': 14,
    'fontSize': 13,
    'width': 320,
    'maxHeight': 420,
    'expandDelayMs': 120,
    'collapseDelayMs': 300,
    'expandAnimationMs': 220,
    'collapseAnimationMs': 160,
    'layerStrategy': 'auto',
  };

  static const _layerStrategies = {
    'auto': '自动',
    'shellOwner': 'ShellOwner',
    'workerW': 'WorkerW',
    'insertBefore': 'InsertBefore',
    'fallback': 'Fallback',
  };

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _load();
  }

  Future<void> _load() async {
    final runtime = ref.read(widgetRuntimeProvider);
    final config = await runtime.desktopSettings();
    try {
      final stored = await runtime.drawerAppearance();
      _appearance = {
        for (final entry in _defaults.entries)
          entry.key: switch (stored[entry.key]) {
            final num value when entry.value is num => value,
            final bool value when entry.value is bool => value,
            final String value when entry.value is String => value,
            _ => entry.value,
          },
      };
    } catch (_) {
      _status = '无法读取抽屉外观配置';
    }
    WidgetFeed? feed;
    if (!widget.runtimeOnly) {
      try {
        feed = await WidgetData(
          ref.read(databaseProvider),
        ).snapshot(DateTime.now());
      } catch (_) {
        _status ??= '无法读取抽屉预览数据';
      }
    }
    if (!mounted) return;
    setState(() {
      _feed = feed;
      _enabled = config.enabled;
      _startup = config.startup;
      _startMinimized = config.startMinimized;
      _loaded = true;
    });
  }

  Future<void> _configure(bool enabled, bool startup, {bool? minimized}) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await ref
          .read(widgetRuntimeProvider)
          .configureDesktop(enabled, startup, startMinimized: minimized);
      if (!mounted) return;
      _enabled = enabled;
      _startup = startup;
      if (minimized != null) _startMinimized = minimized;
    } on DrawerConfigurationException catch (error) {
      _status = error.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restart() async {
    setState(() => _busy = true);
    try {
      await ref.read(widgetRuntimeProvider).restartDesktop();
    } catch (_) {
      if (mounted) setState(() => _status = '无法重新启动桌面组件。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAppearance() async {
    try {
      await ref
          .read(widgetRuntimeProvider)
          .saveDrawerAppearance(Map<String, dynamic>.of(_appearance));
      if (mounted && _status != null) setState(() => _status = null);
    } catch (_) {
      if (mounted) setState(() => _status = '无法保存抽屉外观设置，请重试。');
    }
  }

  Color get _accent => Color(
    0xff000000 |
        (int.tryParse(
              (_appearance['accentColor'] as String).replaceFirst('#', ''),
              radix: 16,
            ) ??
            0x9174d4),
  );

  Widget _toggle(String key, String title, {String? description}) =>
      SwitchListTile(
        title: Text(title),
        subtitle: description == null ? null : Text(description),
        value: _appearance[key] == true,
        onChanged: (value) {
          setState(() => _appearance[key] = value);
          _saveAppearance();
        },
      );

  Widget _slider(
    String key,
    String title,
    double min,
    double max,
    String unit, {
    int factor = 1,
  }) {
    final value = (_appearance[key] as num).toDouble().clamp(min, max);
    final label = '${(value * factor).round()}$unit';
    final slider = Slider(
      value: value,
      min: min,
      max: max,
      divisions: ((max - min) * factor).round(),
      label: label,
      onChanged: (next) =>
          setState(() => _appearance[key] = factor == 1 ? next.round() : next),
      onChangeEnd: (_) => _saveAppearance(),
    );
    return LayoutBuilder(
      builder: (context, bounds) => bounds.maxWidth >= 315
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FlowMetrics.field,
              ),
              child: Row(
                children: [
                  Expanded(flex: 5, child: Text('$title  $label')),
                  Expanded(flex: 6, child: slider),
                ],
              ),
            )
          : ListTile(title: Text('$title  $label'), subtitle: slider),
    );
  }

  Widget _previewState({required bool expanded}) => SettingsSection(
    title: expanded ? '展开状态' : '收起状态',
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 3, 12, 12),
        child: _preview(expanded: expanded),
      ),
    ],
  );

  Widget _previewPair({bool stacked = false}) => LayoutBuilder(
    builder: (context, bounds) => !stacked && bounds.maxWidth >= 572
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _previewState(expanded: false)),
              const SizedBox(width: FlowMetrics.field),
              Expanded(child: _previewState(expanded: true)),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _previewState(expanded: false),
              _previewState(expanded: true),
            ],
          ),
  );

  Widget _withPreview(List<Widget> controls) => LayoutBuilder(
    builder: (context, bounds) {
      final fields = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: controls,
      );
      if (bounds.maxWidth < 780) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [fields, _previewPair()],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 5, child: fields),
          const SizedBox(width: FlowMetrics.inset),
          Expanded(flex: 4, child: _previewPair(stacked: true)),
        ],
      );
    },
  );

  Widget _preview({required bool expanded}) {
    final dark = _appearance['darkMode'] == true;
    final alpha = (_appearance['backgroundOpacity'] as num).toDouble().clamp(
      0.35,
      1.0,
    );
    final foreground = dark ? const Color(0xffeceff6) : const Color(0xff1b1f2a);
    final fontSize = (_appearance['fontSize'] as num).toDouble().clamp(
      11.0,
      20.0,
    );
    final radius = (_appearance['cornerRadius'] as num).toDouble().clamp(
      0.0,
      28.0,
    );
    final width = (_appearance['width'] as num).toDouble().clamp(220.0, 640.0);
    final duration = Duration(
      milliseconds: _appearance['reduceMotion'] == true
          ? 0
          : (_appearance[expanded ? 'expandAnimationMs' : 'collapseAnimationMs']
                    as num)
                .round()
                .clamp(0, 600),
    );
    final style = TextStyle(color: foreground, fontSize: fontSize);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          colors: [context.flow.field, _accent.withValues(alpha: 0.25)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : duration,
            alignment: Alignment.topLeft,
            curve: Curves.easeOutCubic,
            child: Container(
              width: width,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color:
                    (dark ? const Color(0xff1d1a27) : const Color(0xfffaf9fe))
                        .withValues(alpha: alpha),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: Color(dark ? 0x33ffffff : 0x221b1f2a),
                ),
                boxShadow: _appearance['enableShadow'] == true
                    ? const [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 18,
                          offset: Offset(0, 2),
                        ),
                      ]
                    : const [],
              ),
              child: DefaultTextStyle(
                style: style,
                child: expanded
                    ? ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              (_appearance['maxHeight'] as num).toDouble() - 24,
                        ),
                        child: SingleChildScrollView(
                          child: _previewContent(true),
                        ),
                      )
                    : _previewContent(false),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewContent(bool expanded) {
    final feed = _feed;
    if (feed == null) return const Text('暂无可用预览');
    final now = DateTime.now();
    DateTime? examDate(WidgetSlot slot) => slot.startsAtUtcMs == null
        ? DateTime.tryParse(slot.dayKey)
        : DateTime.fromMillisecondsSinceEpoch(slot.startsAtUtcMs!);
    final exams = feed.exams.toList()
      ..sort((a, b) {
        final first = examDate(a);
        final second = examDate(b);
        if (first == null) return second == null ? 0 : 1;
        if (second == null) return -1;
        return first.compareTo(second);
      });
    final exam = exams.firstOrNull;
    final schedule = feed.schedules.firstOrNull;
    if (!expanded) {
      return Wrap(
        spacing: FlowMetrics.field,
        runSpacing: FlowMetrics.compact,
        children: [
          if (_appearance['showBrand'] == true)
            Text(
              '学序',
              style: TextStyle(fontWeight: FontWeight.w700, color: _accent),
            ),
          if (_appearance['showNextSchedule'] == true && schedule != null)
            Text(
              [
                SlotText.timeLabel(schedule, now),
                schedule.title,
              ].nonNulls.join(' '),
            ),
          if (_appearance['showTodoCount'] == true)
            Text('待办 ${feed.todos.length}'),
          if (_appearance['showExamCountdown'] == true && exam != null)
            Text('考试 ${SlotText.trailing(exam, now) ?? ''}'),
        ],
      );
    }
    final groups = <String, Iterable<WidgetSlot>>{
      'exam': exams,
      'schedule': feed.schedules,
      'todo': feed.todos,
    };
    final priority = _appearance['firstCategory'];
    final kinds = [
      if (groups.containsKey(priority)) priority as String,
      ...groups.keys.where((kind) => kind != priority),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '学序',
          style: TextStyle(fontWeight: FontWeight.w700, color: _accent),
        ),
        if (feed.totalCandidates == 0) const Text('暂无事项'),
        for (final slot in [
          for (final kind in kinds)
            if (_appearance[switch (kind) {
                  'exam' => 'showExams',
                  'schedule' => 'showSchedules',
                  _ => 'showTodos',
                }] ==
                true)
              ...groups[kind]!.take(
                (_appearance['${kind}Rows'] as num).round().clamp(1, 6),
              ),
        ].take((_appearance['maximumRows'] as num).round().clamp(1, 6))) ...[
          const SizedBox(height: FlowMetrics.compact),
          Text(
            '${slot.kind.label} · ${slot.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            [
              SlotText.timeLabel(slot, now),
              if (slot.kind != WidgetKind.exam ||
                  _appearance['showExamVenue'] == true)
                slot.location,
            ].nonNulls.where((text) => text.isNotEmpty).join(' · '),
          ),
        ],
      ],
    );
  }

  Future<void> _openSection(_DrawerSection section) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(
          name: '/settings/widget/windows/${section.name}',
        ),
        builder: (_) => WidgetSettingsPage._detail(section),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _confirmExit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('完全退出学序？'),
        content: const Text('关闭主窗口、后台服务和桌面抽屉。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('完全退出'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(widgetRuntimeProvider).requestExit?.call();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget._section?.title ?? (widget.runtimeOnly ? '应用运行' : '桌面组件'),
      ),
    ),
    body: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1070),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (Platform.isAndroid) ...[
              const Text(
                '在桌面长按空白处，添加学序 4×2 或 4×4。长按已添加的组件，拖动边框可调整宽高。可调整的范围取决于桌面应用。',
              ),
              ListTile(
                title: const Text('管理已添加的组件'),
                subtitle: const Text('分别调整显示内容、顺序、条数和外观'),
                onTap: () => mobileWidgetChannel.invokeMethod<void>('settings'),
              ),
            ],
            if (Platform.isWindows && widget.runtimeOnly) ...[
              SwitchListTile(
                title: const Text('登录 Windows 时启动'),
                subtitle: const Text('登录后启动学序和已启用的服务。'),
                value: _startup,
                onChanged: _busy || !_loaded
                    ? null
                    : (value) => _configure(_enabled, value),
              ),
              SwitchListTile(
                title: const Text('登录启动后最小化'),
                value: _startMinimized,
                onChanged: _busy || !_loaded
                    ? null
                    : (value) =>
                          _configure(_enabled, _startup, minimized: value),
              ),
              ListTile(
                title: const Text('完全退出学序'),
                onTap: _busy ? null : _confirmExit,
              ),
            ],
            if (Platform.isWindows &&
                !widget.runtimeOnly &&
                widget._section == null) ...[
              SwitchListTile(
                title: const Text('启用 Windows 桌面抽屉'),
                subtitle: const Text('启动后可在 Windows 桌面查看考试、日程和待办。'),
                value: _enabled,
                onChanged: _busy || !_loaded
                    ? null
                    : (value) => _configure(value, _startup),
              ),
              ValueListenableBuilder(
                valueListenable: ref.watch(widgetRuntimeProvider).desktopState,
                builder: (context, state, _) => ListTile(
                  title: Text(state.$1 ? '桌面抽屉运行中' : '桌面抽屉已停止'),
                  subtitle: state.$2 == null ? null : Text(state.$2!),
                  trailing: _enabled
                      ? TextButton(
                          onPressed: _busy ? null : _restart,
                          child: Text(state.$1 ? '重启' : '重新启动'),
                        )
                      : null,
                ),
              ),
              for (final section in _DrawerSection.values)
                ListTile(
                  title: Text(section.title),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openSection(section),
                ),
            ],
            if (widget._section == _DrawerSection.preview) _previewPair(),
            if (widget._section == _DrawerSection.appearance)
              LayoutBuilder(
                builder: (context, bounds) {
                  final controls = SettingsSection(
                    title: '外观',
                    children: [
                      _slider(
                        'backgroundOpacity',
                        '背景不透明度',
                        0.35,
                        1,
                        '%',
                        factor: 100,
                      ),
                      _slider('width', '抽屉宽度', 220, 640, ' 像素'),
                      _slider('maxHeight', '展开最大高度', 200, 900, ' 像素'),
                      _slider('cornerRadius', '背景圆角', 0, 28, ' 像素'),
                      _slider('fontSize', '内容字号', 11, 20, ' 像素'),
                      ListTile(
                        title: const Text('抽屉强调色'),
                        trailing: CircleAvatar(
                          backgroundColor: _accent,
                          radius: 12,
                        ),
                        onTap: () async {
                          final color = await pickThemeColor(
                            context,
                            _accent.toARGB32(),
                          );
                          if (color == null || !mounted) return;
                          final hex = (color.toARGB32() & 0xffffff)
                              .toRadixString(16)
                              .padLeft(6, '0');
                          setState(() => _appearance['accentColor'] = '#$hex');
                          await _saveAppearance();
                        },
                      ),
                      _toggle('darkMode', '深色外观'),
                      _toggle('enableShadow', '显示背景投影'),
                    ],
                  );
                  if (bounds.maxWidth < 780) {
                    return Column(children: [_previewPair(), controls]);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: controls),
                      const SizedBox(width: FlowMetrics.inset),
                      Expanded(flex: 4, child: _previewPair(stacked: true)),
                    ],
                  );
                },
              ),
            if (widget._section == _DrawerSection.content)
              _withPreview([
                SettingsSection(
                  title: '收起状态',
                  children: [
                    _toggle('showBrand', '收起时显示学序名称'),
                    _toggle('showNextSchedule', '收起时显示下一项日程'),
                    _toggle('showTodoCount', '收起时显示待办数量'),
                    _toggle('showExamCountdown', '收起时显示考试倒计时'),
                  ],
                ),
                SettingsSection(
                  title: '展开状态',
                  children: [
                    _toggle('showExams', '展开时显示考试'),
                    _toggle('showSchedules', '展开时显示日程和课程'),
                    _toggle('showTodos', '展开时显示待办'),
                    _toggle('showExamVenue', '展开时显示考场'),
                    _slider('maximumRows', '展开最多条数', 1, 6, ' 条'),
                    _slider('examRows', '考试最多条数', 1, 6, ' 条'),
                    _slider('scheduleRows', '日程最多条数', 1, 6, ' 条'),
                    _slider('todoRows', '待办最多条数', 1, 6, ' 条'),
                    ListTile(
                      title: const Text('优先显示类别'),
                      trailing: DropdownButton<String>(
                        value:
                            const {
                              'exam',
                              'schedule',
                              'todo',
                            }.contains(_appearance['firstCategory'])
                            ? _appearance['firstCategory'] as String
                            : 'exam',
                        items: const [
                          DropdownMenuItem(value: 'exam', child: Text('考试')),
                          DropdownMenuItem(
                            value: 'schedule',
                            child: Text('日程'),
                          ),
                          DropdownMenuItem(value: 'todo', child: Text('待办')),
                        ],
                        onChanged: _busy
                            ? null
                            : (value) {
                                if (value != null) {
                                  setState(
                                    () => _appearance['firstCategory'] = value,
                                  );
                                  _saveAppearance();
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ]),
            if (widget._section == _DrawerSection.interaction)
              _withPreview([
                SettingsSection(
                  title: '悬停与动效',
                  children: [
                    _toggle('hoverExpands', '悬停时展开'),
                    _toggle('lockPosition', '锁定抽屉位置'),
                    _toggle(
                      'reduceMotion',
                      '减少动效',
                      description: '启用后立即展开或收拢，仍遵循 Windows 的动效设置。',
                    ),
                    _slider('expandDelayMs', '悬停展开延时', 0, 1000, ' 毫秒'),
                    _slider('collapseDelayMs', '移出收拢延时', 0, 3000, ' 毫秒'),
                    _slider('expandAnimationMs', '展开动画时长', 0, 600, ' 毫秒'),
                    _slider('collapseAnimationMs', '收拢动画时长', 0, 600, ' 毫秒'),
                    ListTile(
                      title: const Text('恢复默认交互设置'),
                      onTap: () {
                        setState(() {
                          for (final key in [
                            'hoverExpands',
                            'lockPosition',
                            'reduceMotion',
                            'expandDelayMs',
                            'collapseDelayMs',
                            'expandAnimationMs',
                            'collapseAnimationMs',
                          ]) {
                            _appearance[key] = _defaults[key];
                          }
                        });
                        _saveAppearance();
                      },
                    ),
                  ],
                ),
              ]),
            if (Platform.isWindows && ref.watch(developerModeProvider))
              ListTile(
                title: const Text('桌面层策略'),
                subtitle: const Text('关闭并重新启用抽屉后生效。'),
                trailing: DropdownButton<String>(
                  value:
                      _layerStrategies.containsKey(_appearance['layerStrategy'])
                      ? _appearance['layerStrategy'] as String
                      : 'auto',
                  items: [
                    for (final entry in _layerStrategies.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _appearance['layerStrategy'] = value);
                    _saveAppearance();
                  },
                ),
              ),
            if (_status case final value?)
              ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(value),
                trailing: IconButton(
                  tooltip: '复制脱敏故障代码',
                  icon: const Icon(Icons.copy),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: value)),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
