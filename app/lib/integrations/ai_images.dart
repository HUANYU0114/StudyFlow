import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import 'ai_provider.dart';

const aiImageChannel = MethodChannel('app.studyflow.mobile/ai-images');
const _maxSource = 8 * 1024 * 1024;

Future<Uint8List> readAiImageFile(String path) async {
  final file = File(path);
  if (await file.length() > _maxSource) {
    throw const AiFailure('单张原图须小于 8 MB。');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, _maxSource + 1)) {
    bytes.add(chunk);
  }
  return normalizeAiImage(bytes.takeBytes());
}

Future<Uint8List> normalizeAiImage(Uint8List data) async {
  if (data.isEmpty || data.length > _maxSource) {
    throw const AiFailure('单张原图须小于 8 MB。');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width < 1 || height < 1 || width * height > 48 * 1024 * 1024) {
      throw const AiFailure('原图分辨率过高，请裁剪后重试。');
    }
    for (final maximum in [1600, 1024]) {
      final landscape = width >= height;
      final codec = await descriptor.instantiateCodec(
        targetWidth: landscape && width > maximum ? maximum : null,
        targetHeight: !landscape && height > maximum ? maximum : null,
      );
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (png != null && png.lengthInBytes <= maxAiImageBytes) {
            return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          }
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
    throw const AiFailure('图片压缩后仍过大，请裁剪后重试。');
  } on AiFailure {
    rethrow;
  } catch (_) {
    throw const AiFailure('无法读取该图片，请使用 PNG、JPEG 或 WebP。');
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}
