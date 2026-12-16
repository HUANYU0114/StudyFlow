import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/ai_import.dart';
import '../../domain/ai_candidate.dart';
import '../../domain/item_timing.dart';
import '../../integrations/ai_images.dart';
import '../../integrations/ai_provider.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'ai_settings_page.dart';
import 'settings_routes.dart';

class AiImportPage extends ConsumerStatefulWidget {
  const AiImportPage({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;

  @override
  ConsumerState<AiImportPage> createState() => _AiImportPageState();
}

class _AiImportPageState extends ConsumerState<AiImportPage> {
  final _text = TextEditingController();
  final _instruction = TextEditingController();
  final _images = <Uint8List>[];
  final _drafts = <AiSelection>[];
  final _selected = <int>{};
  List<String> _rejected = const [];
  AiImportWorkspace? _workspace;
  AiCancellation? _recognition;
  bool _busy = false;
  bool _writing = false;
  bool _review = false;
  String? _term;
  String? _status;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      aiImageChannel.setMethodCallHandler((call) async {
        if (call.method == 'drop' &&
            !_busy &&
            !_review &&
            mounted &&
            ModalRoute.of(context)?.isCurrent == true) {
          await _run(
            () => _readPaths((call.arguments as List).whereType<String>()),
          );
        }
      });
      _listenToDrop(true);
    }
    _run(_refresh);
  }

  Future<void> _listenToDrop(bool enabled) async {
    try {
      await aiImageChannel.invokeMethod<void>('acceptDrop', enabled);
    } on PlatformException {
      if (enabled && mounted) setState(() => _status = '拖入不可用，请选择图片文件。');
    } on MissingPluginException {
      // The input surface remains usable with external test harnesses.
    }
  }

  @override
  void dispose() {
    _recognition?.cancel();
    if (Platform.isWindows) {
      aiImageChannel.setMethodCallHandler(null);
      _listenToDrop(false);
    }
    _text.dispose();
    _instruction.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await task();
    } on AiFailure catch (failure) {
      _status = failure.message;
    } on FormatException {
      _status = '所选事项无法通过本地业务校验，请核对学期、日期及原记录。';
    } catch (_) {
      _status = '操作失败，当前输入和候选仍保留。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  AiImportService get _service => AiImportService(ref.read(databaseProvider));

  Future<void> _refresh() async {
    final workspace = await _service.read(widget.clock(), term: _term);
    if (!mounted) return;
    _workspace = workspace;
    _selected.clear();
    if (_term == null && workspace.context.term != null) {
      _term = workspace.terms
          .where((row) => identical(row.data, workspace.context.term))
          .firstOrNull
          ?.id;
    }
  }

  Future<void> _recognize() async {
    if (_text.text.trim().isEmpty && _images.isEmpty) {
      throw const AiFailure('请输入或粘贴通知，也可以添加图片。');
    }
    if (_text.text.length > maxAiText || _instruction.text.length > 500) {
      throw const AiFailure('通知最多 16000 字，补充条件最多 500 字。');
    }
    final settings = await ref.read(aiSettingsStoreProvider).read();
    if (settings == null) throw const AiFailure('请先在 AI 服务中配置，或使用手动录入。');
    if (!mounted) return;
    final workspace = await _service.read(widget.clock(), term: _term);
    if (!mounted) return;
    final recalled = workspace.recall(
      '${_text.text} ${_instruction.text}',
      images: _images.isNotEmpty,
    );
    final consent = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('发送材料进行识别？'),
        content: SingleChildScrollView(
          child: Text(
            '材料会发给 ${settings.base.host} 的 ${settings.model}，请先隐去无关人员的信息。'
            '若服务明确不支持指定格式，会改用普通文本模式再发送一次。'
            '${recalled.isEmpty ? "" : "选择匹配时，还会发送 ${recalled.length} 条相关事项的名称、历史名称和日期时间。"}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'notice'),
            child: const Text('发送识别'),
          ),
          if (recalled.isNotEmpty)
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'matches'),
              child: const Text('发送并匹配已有事项'),
            ),
        ],
      ),
    );
    if (consent == null || !mounted) return;
    final offered = {
      if (consent == 'matches')
        for (final (i, item) in recalled.indexed) 'm${i + 1}': item,
    };
    final provider = ref.read(aiProvider);
    final recognition = AiCancellation();
    setState(() => _recognition = recognition);
    late final String response;
    try {
      response = await recognition.watch(
        provider.complete(
          settings,
          AiRequest(
            aiRules(workspace.context),
            jsonEncode({
              'notice': _text.text,
              'filter': _instruction.text,
              if (offered.isNotEmpty)
                'matches': [
                  for (final entry in offered.entries)
                    workspace.matchingContext(entry.key, entry.value),
                ],
            }),
            _images,
            recognition,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _recognition = null);
    }
    if (!mounted) return;
    if (containsAiKey(response, settings.key)) {
      throw const AiFailure('服务响应包含本机密钥，结果已丢弃。');
    }
    final batch = parseAiBatch(
      response,
      workspace.context,
      sourceText: _images.isEmpty
          ? '${_text.text}\n${_instruction.text}'
          : null,
      offered: {
        for (final entry in offered.entries)
          entry.key: AiKind.values.byName(entry.value.kind.name),
      },
    );
    final candidates = batch.candidates;
    if (candidates.isEmpty) {
      if (batch.rejected.isNotEmpty) {
        throw AiFailure(batch.rejected.take(3).join('\n'));
      }
      throw const AiFailure('没有找到可录入的事项。名单里有多个组时，请补充你所在的组、项目和日期。');
    }
    _rejected = batch.rejected;
    _workspace = workspace;
    _drafts.clear();
    _selected.clear();
    for (final candidate in candidates) {
      _drafts.add(
        workspace.propose(
          candidate,
          offered,
          // Do not apply a verb from one row to the rest of a batch.
          intent: candidates.length + batch.rejected.length > 1
              ? candidate.evidence ?? ''
              : _instruction.text.trim().isNotEmpty
              ? _instruction.text
              : _text.text,
          term: _term,
        ),
      );
    }
    _review = true;
  }

  Future<void> _readPaths(Iterable<String> paths) async {
    for (final path in paths.take(maxAiImages - _images.length)) {
      if (!mounted) return;
      final image = await readAiImageFile(path);
      if (mounted) _images.add(image);
    }
  }

  Future<void> _pick() async {
    if (Platform.isAndroid) {
      final data = await aiImageChannel.invokeListMethod<Uint8List>(
        'pick',
        maxAiImages - _images.length,
      );
      if (!mounted) return;
      for (final bytes in data ?? const <Uint8List>[]) {
        if (_images.length == maxAiImages) break;
        final image = await normalizeAiImage(bytes);
        if (mounted) _images.add(image);
      }
    } else {
      final selected = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: false,
      );
      if (mounted && selected != null) {
        await _readPaths(selected.files.map((file) => file.path).nonNulls);
      }
    }
  }

  Future<void> _paste({bool image = false}) async {
    if (image) {
      final bytes = await aiImageChannel.invokeMethod<Uint8List>('pasteImage');
      if (bytes == null) throw const AiFailure('剪贴板没有可读取的截图。');
      final png = await normalizeAiImage(bytes);
      if (mounted) _images.add(png);
      return;
    }
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    final combined = [
      _text.text,
      text,
    ].where((value) => value.isNotEmpty).join('\n');
    if (combined.length > maxAiText) throw const AiFailure('粘贴内容超过 16000 字。');
    _text.text = combined;
  }

  Future<void> _edit(int? index, AiKind kind) async {
    final workspace = _workspace;
    if (workspace == null) return;
    final existing = index == null ? null : _drafts[index];
    final initial = existing == null
        ? AiSelection(AiCandidate(kind, AiAction.add, {}), term: _term)
        : existing.candidate.kind == kind
        ? existing
        : AiSelection(
            AiCandidate(
              kind,
              AiAction.add,
              {
                for (final field in existing.candidate.fields.entries)
                  if (aiKindFields[kind]!.contains(field.key))
                    field.key: field.value,
              },
              evidence: existing.candidate.evidence,
              reviewReason: '已切换为${kind.label}，仅保留适用字段。请重新核对日期和时刻。',
            ),
            term: existing.term,
          );
    final value = await showDialog<AiSelection>(
      context: context,
      builder: (_) => _CandidateEditor(workspace: workspace, initial: initial),
    );
    if (value == null || !mounted) return;
    setState(() {
      if (index == null) {
        _drafts.add(value);
      } else {
        _drafts[index] = value;
        _selected.remove(index);
      }
      _review = true;
      _status = null;
    });
  }

  Future<void> _slots(int index) async {
    final entry = _drafts[index];
    final options = _workspace!.slots(entry.candidate, [
      for (final i in _selected)
        if (i != index) _drafts[i],
    ]);
    if (options.isEmpty) throw const AiFailure('范围内没有满足约束的已知空闲时间。');
    final chosen = await showDialog<AiCandidate>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('选择空闲时间'),
        children: [
          for (final option in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, option),
              child: Text(
                "${option['date']}  ${option['start']}–${option['end']}",
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      _drafts[index] = AiSelection(
        chosen,
        term: entry.term,
        course: entry.course,
      );
    }
  }

  Future<void> _confirm() async {
    final workspace = _workspace!;
    final selections = [for (final i in _selected.toList()..sort()) _drafts[i]];
    final warnings = {
      for (final entry in selections)
        ...workspace.warnings(
          entry,
          selections.where((other) => other != entry),
        ),
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('确认应用 ${selections.length} 条事项？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('所选事项会写入日历或学业记录，并按已有设置同步。'),
              for (final entry in selections)
                Text(
                  '${_actionLabel(entry.candidate)} · ${entry.candidate.kind.label}',
                ),
              for (final warning in warnings)
                Padding(
                  padding: const EdgeInsets.only(top: FlowMetrics.gap),
                  child: Text(
                    warning,
                    style: TextStyle(color: dialog.flow.caution),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('返回预览'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认写入'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _writing = true);
    try {
      final result = await _service.apply(
        selections,
        workspace,
        widget.clock(),
      );
      if (!mounted) return;
      final summary = '已写入 ${result.written} 条，跳过重复 ${result.duplicates} 条。';
      if (_selected.length < _drafts.length || _rejected.isNotEmpty) {
        for (final index
            in _selected.toList()..sort((a, b) => b.compareTo(a))) {
          _drafts.removeAt(index);
        }
        _selected.clear();
        try {
          await _refresh();
          _status = '$summary 其余内容已保留，可继续编辑。';
        } catch (_) {
          _status = '$summary 请先刷新本地预览，再继续编辑。';
        }
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(summary)));
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  void _delete(int index) {
    setState(() {
      _drafts.removeAt(index);
      _selected.clear();
    });
  }

  String get _zone {
    final now = _workspace?.context.now ?? widget.clock();
    final minutes = now.timeZoneOffset.inMinutes;
    return 'UTC${minutes < 0 ? '-' : '+'}${(minutes.abs() ~/ 60).toString().padLeft(2, '0')}:${(minutes.abs() % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_writing,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _recognition != null
              ? '识别进度'
              : _review
              ? '识别结果'
              : 'AI 智能录入',
        ),
        actions: [
          IconButton(
            tooltip: 'AI 服务',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _busy
                ? null
                : () => openSettingsModule(context, SettingsModule.ai),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1140),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_recognition case final recognition?)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('正在识别已确认提交的材料'),
                        const SizedBox(height: 12),
                        const LinearProgressIndicator(),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: recognition.cancel,
                            child: const Text('取消识别'),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_busy)
                const LinearProgressIndicator(),
              if (_status case final status?)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(status, key: const ValueKey('ai-status')),
                  ),
                ),
              if (_recognition == null)
                if (_review) ..._preview() else _input(),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _input() => LayoutBuilder(
    builder: (context, bounds) {
      final material = GlassSurface(
        glass: false,
        padding: const EdgeInsets.all(FlowMetrics.inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _materials(context),
        ),
      );
      final images = GlassSurface(
        glass: false,
        padding: const EdgeInsets.all(FlowMetrics.inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _imagePanel(context),
        ),
      );
      return bounds.maxWidth >= 760
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: material),
                const SizedBox(width: FlowMetrics.inset),
                Expanded(flex: 3, child: images),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                material,
                const SizedBox(height: FlowMetrics.field),
                images,
              ],
            );
    },
  );

  List<Widget> _materials(BuildContext context) => [
    Text('导入内容', style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: FlowMetrics.gap),
    TextField(
      controller: _text,
      minLines: 4,
      maxLines: 8,
      maxLength: maxAiText,
      enabled: !_busy,
      decoration: const InputDecoration(
        labelText: '输入或粘贴通知',
        border: OutlineInputBorder(),
      ),
    ),
    TextField(
      controller: _instruction,
      maxLength: 500,
      enabled: !_busy,
      decoration: const InputDecoration(
        labelText: '补充筛选条件（选填）',
        hintText: '例如，只录入第 3 组的工训日程',
      ),
    ),
    if (_workspace case final workspace?)
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: _term,
        decoration: const InputDecoration(labelText: '通知适用学期（选填）'),
        items: _terms(workspace),
        onChanged: _busy ? null : (value) => setState(() => _term = value),
      ),
    const SizedBox(height: FlowMetrics.field),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: _busy ? null : () => _run(_recognize),
          child: const Text('识别'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _run(_paste),
          child: const Text('粘贴文字'),
        ),
        _manual(),
        if (_drafts.isNotEmpty)
          TextButton(
            onPressed: _busy ? null : () => setState(() => _review = true),
            child: const Text('返回已有预览'),
          ),
      ],
    ),
  ];

  List<Widget> _imagePanel(BuildContext context) => [
    Text('图片', style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: FlowMetrics.gap),
    Text(_images.isEmpty ? '尚未添加图片' : '已添加 ${_images.length} 张图片'),
    const SizedBox(height: FlowMetrics.gap),
    Wrap(
      spacing: FlowMetrics.gap,
      runSpacing: FlowMetrics.gap,
      children: [
        OutlinedButton(
          onPressed: _busy || _images.length >= maxAiImages
              ? null
              : () => _run(_pick),
          child: const Text('选择图片'),
        ),
        if (Platform.isWindows)
          OutlinedButton(
            onPressed: _busy || _images.length >= maxAiImages
                ? null
                : () => _run(() => _paste(image: true)),
            child: const Text('粘贴截图'),
          ),
      ],
    ),
    if (Platform.isWindows)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: FlowMetrics.gap),
        child: Text('也可将图片文件拖入此窗口。'),
      ),
    if (_images.isNotEmpty)
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (index, bytes) in _images.indexed)
            Stack(
              children: [
                Image.memory(
                  bytes,
                  width: 96,
                  height: 96,
                  fit: BoxFit.contain,
                  semanticLabel: '已接收图片 ${index + 1}',
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton.filledTonal(
                    tooltip: '移除图片',
                    icon: const Icon(Icons.close),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _images.removeAt(index)),
                  ),
                ),
              ],
            ),
        ],
      ),
    const Divider(),
    const Text('确认发送后，材料才会提交给所配置的识别服务。'),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: _busy
            ? null
            : () => openSettingsModule(context, SettingsModule.ai),
        child: const Text('AI 服务设置'),
      ),
    ),
  ];

  Widget _manual() => PopupMenuButton<AiKind>(
    enabled: !_busy && _workspace != null && _drafts.length < 60,
    tooltip: '手动添加候选',
    onSelected: (kind) => _edit(null, kind),
    itemBuilder: (_) => [
      for (final kind in AiKind.values)
        PopupMenuItem(
          value: kind,
          child: Text(kind == AiKind.task ? '离线空闲排程' : kind.label),
        ),
    ],
    child: const Padding(padding: EdgeInsets.all(12), child: Text('手动录入／排程')),
  );

  List<Widget> _preview() {
    final workspace = _workspace!;
    return [
      Text('按设备时区 $_zone 显示。请勾选要导入的事项，待核对的内容可以稍后补充。'),
      if (_rejected.isNotEmpty)
        ExpansionTile(
          title: Text('${_rejected.length} 条未识别，可手动添加'),
          children: [
            for (final message in _rejected) ListTile(title: Text(message)),
            _manual(),
          ],
        ),
      for (final kind in AiKind.values)
        if (_drafts.any((entry) => entry.candidate.kind == kind)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              kind.label,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final (i, entry) in _drafts.indexed)
            if (entry.candidate.kind == kind) _card(i, entry, workspace),
        ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            onPressed: _busy || _selected.isEmpty ? null : () => _run(_confirm),
            child: Text('导入已选（${_selected.length}）'),
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _review = false),
            child: const Text('返回材料'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _run(_refresh),
            child: const Text('刷新本地预览'),
          ),
          _manual(),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    ];
  }

  Widget _card(int i, AiSelection entry, AiImportWorkspace workspace) {
    final candidate = entry.candidate;
    final problem = workspace.problem(entry);
    final warnings = problem != null
        ? [problem]
        : workspace.warnings(entry, [
            for (final index in _selected)
              if (index != i) _drafts[index],
          ]);
    final target = workspace
        .targets(entry)
        .where((match) => match.id == entry.target)
        .firstOrNull;
    final missing = [
      if (candidate.action == AiAction.add &&
          {
            AiKind.schedule,
            AiKind.exam,
            AiKind.todo,
          }.contains(candidate.kind)) ...[
        if (candidate['date'] == null) '日期未知',
        if (candidate['date'] != null &&
            candidate['start'] == null &&
            candidate['allDay'] != 'true')
          '未指定时刻',
        if (candidate.kind != AiKind.todo &&
            candidate['end'] == null &&
            candidate['allDay'] != 'true')
          '结束时刻未知',
        if (candidate.kind != AiKind.todo && candidate['location'] == null)
          '地点未知',
      ],
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_actionLabel(candidate)),
              value: _selected.contains(i),
              onChanged: _busy || problem != null
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selected.add(i);
                      } else {
                        _selected.remove(i);
                      }
                    }),
            ),
            if (target != null) Text('匹配原记录 · ${target.label}'),
            for (final diff in workspace.differences(entry))
              Text('${diff.field} · ${diff.before} → ${diff.after}'),
            if (candidate.clear.isNotEmpty)
              Text(
                '清空 · ${candidate.clear.map((key) => aiFields[key]).join('、')}',
              ),
            for (final field in candidate.fields.entries.where(
              (e) => e.key != 'title',
            ))
              Text(
                '${candidate.kind == AiKind.todo && field.key == "start" ? "截止时刻" : aiFields[field.key]} · ${field.value}',
              ),
            if (missing.isNotEmpty) Text(missing.join(' · ')),

            if (candidate.evidence case final evidence?)
              Text('材料摘录 · $evidence'),
            for (final warning in warnings)
              Text(
                warning,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _edit(i, candidate.kind),
                  child: const Text('编辑'),
                ),
                if (candidate.action == AiAction.add)
                  PopupMenuButton<AiKind>(
                    enabled: !_busy,
                    onSelected: (kind) => _edit(i, kind),
                    itemBuilder: (_) => [
                      for (final kind in [
                        AiKind.schedule,
                        AiKind.exam,
                        AiKind.todo,
                        AiKind.course,
                      ])
                        if (kind != candidate.kind)
                          PopupMenuItem(
                            value: kind,
                            child: Text('改为${kind.label}'),
                          ),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('更换类型'),
                    ),
                  ),
                if (candidate.kind == AiKind.task &&
                    candidate.uncertain.isEmpty &&
                    candidate.reviewReason == null)
                  TextButton(
                    onPressed: _busy ? null : () => _run(() => _slots(i)),
                    child: const Text('计算空闲'),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => _delete(i),
                  child: const Text('移除候选'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

List<DropdownMenuItem<String>> _terms(AiImportWorkspace workspace) => [
  const DropdownMenuItem<String>(value: null, child: Text('未指定')),
  for (final term in workspace.terms)
    DropdownMenuItem(
      value: term.id,
      child: Text(
        '${civilKey(term.data.dates.first)} – ${civilKey(term.data.dates.last)}',
      ),
    ),
];

String _actionLabel(AiCandidate candidate) => switch (candidate.action) {
  AiAction.add => '新增 ${candidate.title}',
  AiAction.supplement => '补充 ${candidate.title}',
  AiAction.update => '变更 ${candidate.title}',
  AiAction.cancel => '取消 ${candidate.title}',
};

class _CandidateEditor extends StatefulWidget {
  const _CandidateEditor({required this.workspace, required this.initial});
  final AiImportWorkspace workspace;
  final AiSelection initial;

  @override
  State<_CandidateEditor> createState() => _CandidateEditorState();
}

class _CandidateEditorState extends State<_CandidateEditor> {
  String? _problem;
  late AiAction _action = widget.initial.candidate.action;
  late String? _term = widget.initial.term;
  late String? _target = widget.initial.target;
  late String? _course = widget.initial.course;
  late final _cleared = {...widget.initial.candidate.clear};
  late final _fields = {
    for (final field in aiKindFields[widget.initial.candidate.kind]!)
      field: TextEditingController(text: widget.initial.candidate[field]),
  };

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  AiSelection _selection() => AiSelection(
    AiCandidate(
      widget.initial.candidate.kind,
      _action,
      {
        for (final field in _fields.entries)
          if (field.value.text.trim().isNotEmpty &&
              !(_action == AiAction.update && _cleared.contains(field.key)))
            field.key:
                const {
                  'date',
                  'lastDate',
                  'previousDate',
                  'until',
                  'firstWeek',
                }.contains(field.key)
                ? widget.workspace.context.resolve(field.value.text.trim()) ??
                      field.value.text.trim()
                : field.value.text.trim(),
      },
      evidence: widget.initial.candidate.evidence,
      clear: _action == AiAction.update ? _cleared : const [],
    ),
    term: _term,
    course: _course,
    target: _target,
  );

  @override
  Widget build(BuildContext context) {
    final kind = widget.initial.candidate.kind;
    final selection = _selection();
    final matches = widget.workspace.targets(selection).toList();
    final courses = widget.workspace.courses(_term).toList();
    return AlertDialog(
      title: Text('编辑${kind.label}'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.initial.candidate.evidence case final source?)
                Text('材料摘录 · $source'),
              if (widget.initial.candidate.reviewReason case final reason?)
                Text(reason),
              if (kind != AiKind.task)
                DropdownButtonFormField<AiAction>(
                  initialValue: _action,
                  decoration: const InputDecoration(labelText: '操作'),
                  items: [
                    const DropdownMenuItem(
                      value: AiAction.add,
                      child: Text('新增'),
                    ),
                    if ({
                      AiKind.schedule,
                      AiKind.todo,
                      AiKind.exam,
                    }.contains(kind))
                      const DropdownMenuItem(
                        value: AiAction.supplement,
                        child: Text('补充'),
                      ),
                    const DropdownMenuItem(
                      value: AiAction.update,
                      child: Text('修改'),
                    ),
                    const DropdownMenuItem(
                      value: AiAction.cancel,
                      child: Text('取消既有事项'),
                    ),
                  ],
                  onChanged: (value) => setState(() {
                    _action = value!;
                    _target = null;
                  }),
                ),
              if (_action == AiAction.update &&
                  {AiKind.schedule, AiKind.todo, AiKind.exam}.contains(kind))
                Wrap(
                  children: [
                    for (final key in aiKindFields[kind]!.where(
                      aiClearable.contains,
                    ))
                      FilterChip(
                        label: Text('清空${aiFields[key]!}'),
                        selected: _cleared.contains(key),
                        onSelected: (value) => setState(() {
                          if (value) {
                            _cleared.add(key);
                            _fields[key]!.clear();
                          } else {
                            _cleared.remove(key);
                          }
                        }),
                      ),
                  ],
                ),
              if (kind != AiKind.term && kind != AiKind.task)
                DropdownButtonFormField<String>(
                  key: ValueKey('term/$_term'),
                  initialValue: _term,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '适用学期'),
                  items: _terms(widget.workspace),
                  onChanged: (value) => setState(() {
                    _term = value;
                    _course = null;
                    _target = null;
                  }),
                ),
              if (courses.isNotEmpty &&
                  kind != AiKind.mark &&
                  kind != AiKind.rule &&
                  kind != AiKind.bells &&
                  kind != AiKind.term &&
                  kind != AiKind.task &&
                  (kind != AiKind.course || _action == AiAction.add))
                DropdownButtonFormField<String>(
                  key: ValueKey('course/$_course/$_term'),
                  initialValue: courses.any((item) => item.id == _course)
                      ? _course
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '关联／匹配课程'),
                  items: [
                    const DropdownMenuItem<String>(
                      value: null,
                      child: Text('未指定'),
                    ),
                    for (final item in courses)
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(
                          item.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _course = value;
                    _target = null;
                  }),
                ),
              for (final field in _fields.entries)
                TextField(
                  controller: field.value,
                  enabled:
                      !(_action == AiAction.update &&
                          _cleared.contains(field.key)),
                  maxLength: field.key == 'periods' ? 2000 : 500,
                  onChanged:
                      (field.key == 'date' && kind == AiKind.adjustment ||
                          field.key == 'previousDate')
                      ? (_) => setState(() => _target = null)
                      : null,
                  decoration: InputDecoration(
                    labelText: field.key == 'start' && kind == AiKind.todo
                        ? '截止时刻'
                        : aiFields[field.key],
                    counterText: '',
                    hintText:
                        const {
                          'date',
                          'lastDate',
                          'previousDate',
                          'until',
                          'firstWeek',
                        }.contains(field.key)
                        ? 'YYYY-MM-DD'
                        : {'start', 'end'}.contains(field.key)
                        ? '08:30'
                        : null,
                    helperText:
                        widget.initial.candidate.uncertain.contains(field.key)
                        ? '材料中不明确，可留空表示未知'
                        : null,
                  ),
                ),
              if (_action != AiAction.add || kind == AiKind.adjustment)
                DropdownButtonFormField<String>(
                  key: ValueKey(
                    'target/$_target/${matches.map((m) => m.id).join('/')}',
                  ),
                  isExpanded: true,
                  initialValue: matches.any((match) => match.id == _target)
                      ? _target
                      : null,
                  decoration: InputDecoration(
                    labelText: '原记录',
                    helperText: matches.isEmpty ? '暂无可选记录' : null,
                  ),
                  items: [
                    for (final match in matches)
                      DropdownMenuItem(
                        value: match.id,
                        child: Text(
                          match.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() => _target = value),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (_problem != null)
          Text(
            _problem!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消编辑'),
        ),
        FilledButton(
          onPressed: () {
            final selection = _selection();
            final issue = kind == AiKind.task
                ? null
                : widget.workspace.problem(selection);
            if (issue != null) {
              setState(() => _problem = issue);
              return;
            }
            Navigator.pop(context, selection);
          },
          child: const Text('更新预览'),
        ),
      ],
    );
  }
}
