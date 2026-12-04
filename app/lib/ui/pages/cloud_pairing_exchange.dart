import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/sync/cloud/pairing_exchange.dart';

class PairingCodeActions extends StatelessWidget {
  const PairingCodeActions({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      TextButton.icon(
        icon: const Icon(Icons.copy),
        label: const Text('复制配对码'),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: code));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('配对码已复制')));
          }
        },
      ),
      if (Platform.isWindows)
        TextButton.icon(
          icon: const Icon(Icons.qr_code),
          label: const Text('显示配对二维码'),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('扫描配对二维码'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  QrImageView(
                    data: pairingQr(code),
                    size: 228,
                    backgroundColor: Colors.white,
                  ),
                  const Text('在 Android 的云同步页面扫码填写配对码。'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class PairingQrScanner extends StatefulWidget {
  const PairingQrScanner({super.key});

  @override
  State<PairingQrScanner> createState() => _PairingQrScannerState();
}

class _PairingQrScannerState extends State<PairingQrScanner> {
  final _scanner = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _accepted = false;
  bool _invalid = false;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('扫描配对二维码')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              errorBuilder: (_, _) =>
                  const Center(child: Text('无法使用相机。请检查相机权限，或返回手动填写配对码。')),
              onDetect: (capture) {
                if (_accepted || !mounted) return;
                for (final barcode in capture.barcodes) {
                  final code = readPairingQr(barcode.rawValue ?? '');
                  if (code == null) continue;
                  _accepted = true;
                  Navigator.pop(context, code);
                  return;
                }
                if (!_invalid) setState(() => _invalid = true);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _invalid ? '请扫描 StudyFlow 的配对二维码。' : '将电脑上的配对二维码放入取景框。',
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> showRecoveryKey(BuildContext context, String key) =>
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('恢复密钥'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('持有密钥和网盘访问权的人可解密同步数据。'),
            const SizedBox(height: 8),
            SelectableText(key),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: dialog,
                builder: (prompt) => AlertDialog(
                  title: const Text('复制恢复密钥？'),
                  content: const Text('系统剪贴板历史或跨设备同步可能保留内容。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(prompt),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(prompt, true),
                      child: const Text('复制'),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                await Clipboard.setData(ClipboardData(text: key));
                if (dialog.mounted) Navigator.pop(dialog);
              }
            },
            child: const Text('复制密钥'),
          ),
          FilledButton(
            onPressed: () async {
              final password = await _filePassword(dialog, exporting: true);
              if (password == null || !dialog.mounted) return;
              try {
                final bytes = await encryptRecoveryExport(key, password);
                final saved = await FilePicker.platform.saveFile(
                  dialogTitle: '保存加密恢复文件',
                  fileName: 'StudyFlow-恢复密钥.sfrk',
                  bytes: bytes,
                );
                if (saved != null && dialog.mounted) Navigator.pop(dialog);
              } catch (_) {
                if (dialog.mounted) {
                  ScaffoldMessenger.of(dialog).showSnackBar(
                    const SnackBar(content: Text('无法保存加密恢复文件，请重试。')),
                  );
                }
              }
            },
            child: const Text('加密导出'),
          ),
        ],
      ),
    );

Future<String?> readRecoveryKeyFile(BuildContext context) async {
  final picked = await FilePicker.platform.pickFiles();
  final selected = picked?.files.single;
  if (selected == null || !context.mounted) return null;
  if (selected.size > 4096 || selected.path == null) {
    throw const FormatException('Invalid recovery export size.');
  }
  final password = await _filePassword(context, exporting: false);
  if (password == null) return null;
  final bytes = await File(selected.path!)
      .openRead(0, 4097)
      .fold<List<int>>([], (result, chunk) => result..addAll(chunk));
  return decryptRecoveryExport(bytes, password);
}

Future<String?> _filePassword(BuildContext context, {required bool exporting}) {
  var password = '';
  var confirmation = '';
  String? error;
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(exporting ? '设置恢复文件密码' : '解锁恢复文件'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (exporting) const Text('使用单独的密码保护导出文件。恢复时需要此密码。'),
            TextField(
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onChanged: (value) => password = value,
              decoration: InputDecoration(labelText: '文件密码', errorText: error),
            ),
            if (exporting)
              TextField(
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => confirmation = value,
                decoration: const InputDecoration(labelText: '再次输入文件密码'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (password.trim().length < 12 ||
                  (exporting && password != confirmation)) {
                update(
                  () => error = exporting
                      ? '请使用至少 12 个字符，两次输入须一致。'
                      : '请输入至少 12 个字符。',
                );
                return;
              }
              Navigator.pop(dialog, password);
            },
            child: Text(exporting ? '选择保存位置' : '解锁'),
          ),
        ],
      ),
    ),
  );
}
