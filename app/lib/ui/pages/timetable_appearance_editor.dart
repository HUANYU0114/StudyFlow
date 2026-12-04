import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../domain/timetable_display.dart';
import '../design/theme.dart';

enum _DisplaySection {
  layout('课表布局与背景'),
  content('课表内容');

  const _DisplaySection(this.title);
  final String title;
}

Future<void> editTimetableAppearance(
  BuildContext context,
  TimetableDisplay current, {
  required Widget Function(TimetableDisplay) preview,
  required Future<bool> Function(TimetableDisplay) save,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    settings: const RouteSettings(name: '/settings/calendar/display'),
    builder: (_) =>
        _DisplayIndex(initial: current, preview: preview, save: save),
  ),
);

class _DisplayIndex extends StatefulWidget {
  const _DisplayIndex({
    required this.initial,
    required this.preview,
    required this.save,
  });
  final TimetableDisplay initial;
  final Widget Function(TimetableDisplay) preview;
  final Future<bool> Function(TimetableDisplay) save;

  @override
  State<_DisplayIndex> createState() => _DisplayIndexState();
}

class _DisplayIndexState extends State<_DisplayIndex> {
  late var _current = widget.initial;

  Future<void> _open(_DisplaySection section) async {
    final saved = await Navigator.of(context).push<TimetableDisplay>(
      MaterialPageRoute(
        settings: RouteSettings(
          name: '/settings/calendar/display/${section.name}',
        ),
        builder: (_) => _TimetableAppearanceEditor(
          initial: _current,
          preview: widget.preview,
          save: widget.save,
          section: section,
        ),
      ),
    );
    if (saved != null && mounted) setState(() => _current = saved);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('课表显示')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FlowMetrics.editorWidth),
        child: ListView(
          padding: const EdgeInsets.all(FlowMetrics.field),
          children: [
            for (final section in _DisplaySection.values)
              ListTile(
                title: Text(section.title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(section),
              ),
          ],
        ),
      ),
    ),
  );
}

class _TimetableAppearanceEditor extends StatefulWidget {
  const _TimetableAppearanceEditor({
    required this.initial,
    required this.preview,
    required this.save,
    required this.section,
  });

  final TimetableDisplay initial;
  final Widget Function(TimetableDisplay) preview;
  final Future<bool> Function(TimetableDisplay) save;
  final _DisplaySection section;

  @override
  State<_TimetableAppearanceEditor> createState() =>
      _TimetableAppearanceEditorState();
}

class _TimetableAppearanceEditorState
    extends State<_TimetableAppearanceEditor> {
  late TimetableDisplay _draft = widget.initial;
  bool _pickingImage = false;
  bool _saving = false;
  String? _imageError;

  Future<void> _pickImage() async {
    setState(() {
      _pickingImage = true;
      _imageError = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      );
      final selected = result?.files.single;
      if (selected == null || !mounted) return;
      final path = selected.path;
      if (path == null || selected.size > 4 * 1024 * 1024) {
        throw const FormatException('请选择 4 MB 以内的图片。');
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.length > 4 * 1024 * 1024) {
        throw const FormatException('请选择 4 MB 以内的图片。');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (descriptor.width > 4096 || descriptor.height > 4096) {
            throw const FormatException('图片的宽和高需小于或等于 4096 像素。');
          }
          final codec = await descriptor.instantiateCodec(targetWidth: 64);
          try {
            (await codec.getNextFrame()).image.dispose();
          } finally {
            codec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
      if (mounted) {
        setState(
          () => _draft = _draft.copyWith(backgroundImage: base64Encode(bytes)),
        );
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _imageError = error.message);
    } catch (_) {
      if (mounted) setState(() => _imageError = '无法读取这张图片。');
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      if (await widget.save(_draft)) {
        if (mounted) Navigator.pop(context, _draft);
        return;
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('课表显示设置未保存，请重试。')));
    }
  }

  void _restore() => setState(() {
    if (widget.section == _DisplaySection.layout) {
      _draft = TimetableDisplay(
        density: 63,
        showCredits: _draft.showCredits,
        showTeacher: _draft.showTeacher,
        fontSize: _draft.fontSize,
        textColor: _draft.textColor,
      );
    } else {
      _draft = _draft.copyWith(
        showCredits: true,
        showTeacher: true,
        fontSize: TimetableFontSize.automatic,
        automaticInk: true,
      );
    }
    _imageError = null;
  });

  @override
  Widget build(BuildContext context) {
    final radius = _draft.cardRadius ?? 8;
    final density = _draft.density ?? 63;
    final opacity =
        _draft.cardOpacity ??
        (Theme.of(context).brightness == Brightness.dark ? .26 : .34);
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.section == _DisplaySection.layout) ...[
          ListTile(
            title: const Text('默认打开视图'),
            trailing: DropdownButton<String>(
              value: _draft.defaultView,
              items: const [
                DropdownMenuItem(value: 'week', child: Text('周历')),
                DropdownMenuItem(value: 'month', child: Text('月历')),
              ],
              onChanged: (value) =>
                  setState(() => _draft = _draft.copyWith(defaultView: value)),
            ),
          ),
          SwitchListTile(
            title: const Text('记忆上次视图'),
            subtitle: const Text('开启后优先恢复上次选择的周历或月历。'),
            value: _draft.rememberView,
            onChanged: (value) =>
                setState(() => _draft = _draft.copyWith(rememberView: value)),
          ),
          ListTile(
            title: Text('时间轴格高 $density dp/小时'),
            subtitle: Slider(
              value: density.toDouble(),
              min: 44,
              max: 84,
              divisions: 40,
              label: '$density dp/小时',
              onChanged: (value) => setState(
                () => _draft = _draft.copyWith(density: value.round()),
              ),
            ),
          ),
          ListTile(
            title: Text('卡片圆角 ${radius.round()} dp'),
            subtitle: Slider(
              value: radius,
              min: 0,
              max: 20,
              divisions: 20,
              label: '${radius.round()} dp',
              onChanged: (value) =>
                  setState(() => _draft = _draft.copyWith(cardRadius: value)),
            ),
          ),
          ListTile(
            title: Text('课程色块不透明度 ${(opacity * 100).round()}%'),
            subtitle: Slider(
              value: opacity,
              min: 0,
              max: 1,
              divisions: 100,
              label: '${(opacity * 100).round()}%',
              onChanged: (value) =>
                  setState(() => _draft = _draft.copyWith(cardOpacity: value)),
            ),
          ),
          ListTile(
            title: const Text('背景颜色'),
            trailing: DropdownButton<int>(
              value: _draft.backgroundColor ?? 0,
              items: const [
                DropdownMenuItem(value: 0, child: Text('跟随主题')),
                DropdownMenuItem(value: 0xfff7f3e7, child: Text('米白')),
                DropdownMenuItem(value: 0xffe7f0fa, child: Text('浅蓝')),
                DropdownMenuItem(value: 0xffe5f2e9, child: Text('浅绿')),
                DropdownMenuItem(value: 0xff27334a, child: Text('深蓝')),
              ],
              onChanged: (value) => setState(
                () => _draft = _draft.copyWith(
                  backgroundColor: value,
                  automaticBackground: value == 0,
                ),
              ),
            ),
          ),
          ListTile(
            title: const Text('背景图片'),
            subtitle: Text(
              _imageError ??
                  (_draft.backgroundImage == null
                      ? '可选 JPG、PNG、WebP 图片'
                      : '已选择图片'),
            ),
            trailing: Wrap(
              children: [
                IconButton(
                  tooltip: '选择背景图片',
                  onPressed: _pickingImage ? null : _pickImage,
                  icon: const Icon(Icons.image_outlined),
                ),
                if (_draft.backgroundImage != null)
                  IconButton(
                    tooltip: '移除背景图片',
                    onPressed: _pickingImage
                        ? null
                        : () => setState(
                            () => _draft = _draft.copyWith(removeImage: true),
                          ),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
          ),
        ] else ...[
          ListTile(
            title: const Text('卡片文字颜色'),
            trailing: DropdownButton<int>(
              value: _draft.textColor ?? 0,
              items: const [
                DropdownMenuItem(value: 0, child: Text('自动对比')),
                DropdownMenuItem(value: 0xff192437, child: Text('深灰')),
                DropdownMenuItem(value: 0xfff7f8fa, child: Text('白色')),
              ],
              onChanged: (value) => setState(
                () => _draft = _draft.copyWith(
                  textColor: value,
                  automaticInk: value == 0,
                ),
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('显示教师姓名'),
            value: _draft.showTeacher,
            onChanged: (value) =>
                setState(() => _draft = _draft.copyWith(showTeacher: value)),
          ),
          SwitchListTile(
            title: const Text('显示课程学分'),
            value: _draft.showCredits,
            onChanged: (value) =>
                setState(() => _draft = _draft.copyWith(showCredits: value)),
          ),
          ListTile(
            title: const Text('卡片字号'),
            trailing: DropdownButton<TimetableFontSize>(
              value: _draft.fontSize,
              items: const [
                DropdownMenuItem(
                  value: TimetableFontSize.smaller,
                  child: Text('较小'),
                ),
                DropdownMenuItem(
                  value: TimetableFontSize.automatic,
                  child: Text('自动适配'),
                ),
                DropdownMenuItem(
                  value: TimetableFontSize.larger,
                  child: Text('较大'),
                ),
              ],
              onChanged: (value) =>
                  setState(() => _draft = _draft.copyWith(fontSize: value)),
            ),
          ),
        ],
      ],
    );
    final preview = SizedBox(
      height: 290,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
        child: widget.preview(_draft),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.section.title)),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: LayoutBuilder(
            builder: (_, bounds) => ListView(
              padding: const EdgeInsets.all(FlowMetrics.field),
              children: [
                if (bounds.maxWidth >= 790)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 2, child: controls),
                      const SizedBox(width: FlowMetrics.inset),
                      Expanded(flex: 3, child: preview),
                    ],
                  )
                else ...[
                  preview,
                  const SizedBox(height: FlowMetrics.gap),
                  controls,
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(FlowMetrics.gap),
        child: OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: FlowMetrics.gap,
          overflowSpacing: FlowMetrics.compact,
          children: [
            TextButton(
              onPressed: _pickingImage || _saving ? null : _restore,
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: _pickingImage || _saving ? null : _save,
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}
