import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../data/sync/cloud/sync_vault.dart';

class AiFailure implements Exception {
  const AiFailure(this.message);
  final String message;
}

class AiSettings {
  AiSettings(String address, String model, String key, this.images)
    : base = _endpoint(address),
      model = model.trim(),
      key = key.trim() {
    if (this.model.isEmpty ||
        this.model.length > 150 ||
        this.key.isEmpty ||
        this.key.length > 1024 ||
        this.key.codeUnits.any((value) => value <= 32 || value >= 127)) {
      throw const AiFailure('请填写有效模型名称和 API Key。');
    }
    if (utf8.encode(encode()).length > 2400) {
      throw const AiFailure('服务配置过长。');
    }
  }

  final Uri base;
  final String model;
  final String key;
  final bool images;

  static Uri _endpoint(String value) {
    final input = value.trim();
    final uri = Uri.tryParse(input);
    if (uri == null ||
        input.length > 640 ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.any((s) => s == '.' || s == '..')) {
      throw const AiFailure('请填写 HTTPS Base URL，地址中不能含凭据、参数或片段。');
    }
    return uri;
  }

  Uri get completion => base.replace(
    pathSegments: [
      ...base.pathSegments.where((part) => part.isNotEmpty),
      'chat',
      'completions',
    ],
  );

  String encode() => jsonEncode({
    'base': base.toString(),
    'model': model,
    'key': key,
    'images': images,
  });
}

class AiSettingsStore {
  const AiSettingsStore([this.vault = const PlatformSyncVault()]);
  final SyncVault vault;
  static const _slot = 'ai.provider';

  Future<AiSettings?> read() async {
    final value = await vault.read(_slot);
    if (value == null) return null;
    final data = jsonDecode(value) as Map<String, dynamic>;
    return AiSettings(
      data['base'] as String,
      data['model'] as String,
      data['key'] as String,
      data['images'] == true,
    );
  }

  Future<void> save(AiSettings settings) =>
      vault.write(_slot, settings.encode());
  Future<void> clear() => vault.delete(_slot);
}

const maxAiText = 16000;
const maxAiImages = 6;
const maxAiImageBytes = 2 * 1024 * 1024;
const maxAiResponseBytes = 256 * 1024;

class AiCancellation {
  final _cancelled = Completer<void>();

  bool get cancelled => _cancelled.isCompleted;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  Future<T> watch<T>(Future<T> operation) => Future.any([
    operation,
    _cancelled.future.then<T>((_) {
      throw const AiFailure('已取消识别，输入和已有候选仍保留。');
    }),
  ]);
}

class AiRequest {
  AiRequest(
    this.rules,
    this.text, [
    Iterable<Uint8List> images = const [],
    this.cancellation,
  ]) : images = List.unmodifiable(images) {
    if (text.length > maxAiText * 6 + 4000 ||
        rules.length > maxAiText ||
        this.images.length > maxAiImages ||
        this.images.any(
          (image) => image.isEmpty || image.length > maxAiImageBytes,
        )) {
      throw const AiFailure('输入超出大小限制，请拆分后重试。');
    }
  }

  final String rules;
  final String text;
  final List<Uint8List> images;
  final AiCancellation? cancellation;
}

abstract interface class AiProvider {
  Future<String> complete(AiSettings settings, AiRequest request);
}

class OpenAiCompatibleProvider implements AiProvider {
  const OpenAiCompatibleProvider({this.timeout = const Duration(seconds: 45)});
  final Duration timeout;

  @override
  Future<String> complete(AiSettings settings, AiRequest request) async {
    if (request.images.isNotEmpty && !settings.images) {
      throw const AiFailure('当前配置未启用图片。请换用支持图片的模型，或手动输入通知。');
    }
    final client = HttpClient()..connectionTimeout = timeout;
    Future<String> send({bool structured = true}) async {
      if (request.cancellation?.cancelled == true) {
        throw const AiFailure('已取消识别。');
      }
      final connection = await client.postUrl(settings.completion);
      connection.followRedirects = false;
      connection.headers.contentType = ContentType.json;
      connection.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${settings.key}',
      );
      connection.add(
        utf8.encode(
          jsonEncode({
            'model': settings.model,
            'stream': false,
            if (structured) 'response_format': {'type': 'json_object'},
            'messages': [
              {'role': 'system', 'content': request.rules},
              {
                'role': 'user',
                'content': request.images.isEmpty
                    ? request.text
                    : [
                        {'type': 'text', 'text': request.text},
                        for (final image in request.images)
                          {
                            'type': 'image_url',
                            'image_url': {
                              'url':
                                  'data:image/png;base64,${base64Encode(image)}',
                            },
                          },
                      ],
              },
            ],
          }),
        ),
      );
      final response = await connection.close();
      // Retry once only when this endpoint explicitly rejects JSON mode.
      // Never retry transport, permission, quota, or generation failures.
      if (structured && {400, 422}.contains(response.statusCode)) {
        final error = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (error.length + chunk.length > 8192) break;
          error.add(chunk);
        }
        if (unsupportedAiJsonMode(
          utf8.decode(error.takeBytes(), allowMalformed: true),
        )) {
          return send(structured: false);
        }
      }
      if (response.statusCode != 200) {
        throw AiFailure(switch (response.statusCode) {
          401 || 403 => '服务拒绝授权，请检查 API Key 和模型权限。',
          402 || 429 => '服务额度不足或请求频率受限。',
          400 || 404 || 422 =>
            request.images.isEmpty
                ? '服务拒绝请求，请检查服务地址、模型名称或缩短材料。'
                : '图片识别失败，请确认模型支持图片，或改用文字。',
          >= 300 && < 400 => '服务地址发生重定向，请填写最终 HTTPS 地址。',
          _ => 'AI 服务暂时不可用。',
        });
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > maxAiResponseBytes) {
          throw const AiFailure('服务响应过大，请拆分材料后重试。');
        }
        bytes.add(chunk);
      }
      final content = readChatCompletion(utf8.decode(bytes.takeBytes()));
      if (containsAiKey(content, settings.key)) {
        throw const AiFailure('服务响应包含本机密钥，结果已丢弃。');
      }
      return content;
    }

    try {
      final operation = send().timeout(timeout);
      return await (request.cancellation?.watch(operation) ?? operation);
    } on AiFailure {
      rethrow;
    } on TimeoutException {
      throw const AiFailure('连接超时，输入已保留。');
    } on IOException {
      throw const AiFailure('无法建立安全连接，请检查网络和服务地址。');
    } on FormatException {
      throw const AiFailure('服务返回格式无效。');
    } finally {
      client.close(force: true);
    }
  }
}

bool unsupportedAiJsonMode(String errorBody) {
  try {
    if (jsonDecode(errorBody) case {'error': final Map error}) {
      final detail = [
        error['param'],
        error['code'],
        error['message'],
      ].whereType<String>().join(' ').toLowerCase();
      return RegExp(
            r'response_format|json_object|json mode',
          ).hasMatch(detail) &&
          RegExp(
            r'unsupported|not supported|does not support|unknown parameter|unrecognized|not permitted|不支持',
          ).hasMatch(detail);
    }
  } on FormatException {
    return false;
  }
  return false;
}

String unwrapAiJson(String response) {
  final value = response.trim();
  final fence = RegExp(
    r'^```(?:json)?\s*([\s\S]*?)\s*```$',
    caseSensitive: false,
  ).firstMatch(value);
  return fence?[1] ?? value;
}

String readChatCompletion(String body) {
  if (jsonDecode(body) case {
    'choices': [
      {'finish_reason': 'stop', 'message': {'content': final String content}},
      ...,
    ],
  } when content.isNotEmpty) {
    return content;
  }
  throw const AiFailure('模型没有返回完整的结构化结果。');
}

bool containsAiKey(String content, String key) {
  if (content.contains(key)) return true;
  try {
    final stack = <Object?>[jsonDecode(unwrapAiJson(content))];
    while (stack.isNotEmpty) {
      switch (stack.removeLast()) {
        case String value when value.contains(key):
          return true;
        case List<Object?> list:
          stack.addAll(list);
        case Map<String, Object?> map:
          stack.addAll(map.keys);
          stack.addAll(map.values);
      }
    }
  } on FormatException {
    return false;
  }
  return false;
}
