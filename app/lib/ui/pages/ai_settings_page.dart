import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../design/components.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/ai_candidate.dart';
import '../../integrations/ai_provider.dart';

final aiProvider = Provider<AiProvider>(
  (ref) => const OpenAiCompatibleProvider(),
);
final aiSettingsStoreProvider = Provider<AiSettingsStore>(
  (ref) => const AiSettingsStore(),
);

class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});

  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  final _base = TextEditingController(text: 'https://api.deepseek.com');
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _images = false;
  bool _saved = false;
  bool _busy = true;
  String? _status;
  (String, String, bool)? _baseline;
  (String, String, bool) get _fields => (_base.text, _model.text, _images);
  void _edited(String _) => setState(() {});

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final settings = await ref.read(aiSettingsStoreProvider).read();
      if (!mounted) return;
      if (settings != null) {
        _base.text = settings.base.toString();
        _model.text = settings.model;
        _images = settings.images;
        _saved = true;
      }
    } catch (_) {
      if (mounted) _status = '无法读取系统安全存储。';
    } finally {
      if (mounted) {
        setState(() {
          _baseline = _fields;
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _perform(String action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    final store = ref.read(aiSettingsStoreProvider);
    final provider = ref.read(aiProvider);
    try {
      if (action == 'clear') {
        await store.clear();
        if (!mounted) return;
        _key.clear();
        _saved = false;
        _baseline = _fields;
        _status = '本机 AI 配置及密钥已删除。';
        return;
      }
      final prior = _saved ? await store.read() : null;
      if (!mounted) return;
      final settings = AiSettings(
        _base.text,
        _model.text,
        _key.text.trim().isNotEmpty
            ? _key.text
            : prior?.base == Uri.tryParse(_base.text.trim())
            ? prior?.key ?? ''
            : '',
        _images,
      );
      if (action == 'save') {
        await store.save(settings);
        if (!mounted) return;
        _key.clear();
        _saved = true;
        _baseline = _fields;
        _status = '设置已保存到本机。';
        return;
      }
      final String result;
      String? expected;
      if (action == 'image') {
        const colors = {
          'red': Colors.red,
          'green': Colors.green,
          'blue': Colors.blue,
        };
        expected = colors.keys.elementAt(
          Random.secure().nextInt(colors.length),
        );
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(colors[expected]!, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(192, 192);
        picture.dispose();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (png == null) throw const AiFailure('无法生成图片测试材料。');
        result = await provider.complete(
          settings,
          AiRequest(
            'Device context: ${AiContext(DateTime.now(), null).prompt}\nReturn only a JSON object with string color set to red, green, or blue based on the image.',
            'Report the dominant color in the image.',
            [png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes)],
          ),
        );
      } else {
        result = await provider.complete(
          settings,
          AiRequest(
            'Device context: ${AiContext(DateTime.now(), null).prompt}\nReturn exactly one JSON object with a boolean ok field set to true.',
            'Connection test.',
          ),
        );
      }
      final decoded = jsonDecode(result);
      final valid =
          decoded is Map &&
          (action == 'image'
              ? decoded['color'] == expected
              : decoded['ok'] == true);
      if (!valid) throw const AiFailure('连接已建立，但模型未通过输出校验。');
      _status = action == 'image' ? '图片请求及结构化响应测试通过。' : '连接及 JSON 输出测试通过。';
    } on AiFailure catch (failure) {
      _status = failure.message;
    } catch (_) {
      _status = '操作失败，请检查系统安全存储或服务配置。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsDraftGuard(
    dirty: _baseline != null && (_fields != _baseline || _key.text.isNotEmpty),
    child: Scaffold(
      appBar: AppBar(title: const Text('AI 服务')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 648),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                '使用 DeepSeek 或自选 OpenAI 兼容服务。主动识别时材料将发往该服务，连接测试会发送测试数据。费用按你的服务配置计入。',
              ),
              const SizedBox(height: 12),
              FlowField(
                label: '服务地址（HTTPS）',
                child: TextField(
                  onChanged: _edited,
                  controller: _base,
                  enabled: !_busy,
                ),
              ),
              FlowField(
                label: '模型名称',
                child: TextField(
                  onChanged: _edited,
                  controller: _model,
                  enabled: !_busy,
                ),
              ),
              FlowField(
                label: '接口密钥（API Key）',
                child: TextField(
                  onChanged: _edited,
                  controller: _key,
                  enabled: !_busy,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: _saved ? '地址不变时，留空沿用已保存的密钥' : null,
                  ),
                ),
              ),
              SwitchListTile(
                value: _images,
                title: const Text('模型支持图片'),
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _images = value),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_status case final status?) Text(status),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _perform('save'),
                    child: const Text('保存'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _perform('text'),
                    child: const Text('测试识别'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || !_images
                        ? null
                        : () => _perform('image'),
                    child: const Text('测试图片'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: _busy || !_saved
                        ? null
                        : () async {
                            final clear = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('删除本机 AI 配置？'),
                                content: const Text('将移除本机保存的服务地址、模型和密钥。'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context),
                                    child: const Text('取消'),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    ),
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            );
                            if (clear == true && mounted) {
                              await _perform('clear');
                            }
                          },
                    child: const Text('删除本机配置'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
