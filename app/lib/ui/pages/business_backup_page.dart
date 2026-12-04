import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../app/providers.dart';
import '../../data/sync/business_backup.dart';
import '../../integrations/generated/platform_host.g.dart';
import '../design/theme.dart';

class BusinessBackupPage extends ConsumerStatefulWidget {
  const BusinessBackupPage({super.key, this.historyOnly = false});
  final bool historyOnly;

  @override
  ConsumerState<BusinessBackupPage> createState() => _BusinessBackupPageState();
}

class _BusinessBackupPageState extends ConsumerState<BusinessBackupPage> {
  late final _backup = BusinessBackup(
    ref.read(databaseProvider),
    LocalStorageHostApi().readSupportDirectory,
  );

  late Future<List<File>> _history = _backup.history();
  bool _busy = false;
  String? _message;

  Future<void> _act(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      _message = error.message;
    } catch (_) {
      _message = '备份操作未完成，请检查文件及本机存储。';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _history = _backup.history();
        });
      }
    }
  }

  Future<void> _export() => _act(() async {
    final bytes = await _backup.snapshot();
    if (!mounted) return;
    final file = await FilePicker.platform.saveFile(
      dialogTitle: '导出学序业务备份',
      fileName: 'StudyFlow.sfbak',
      bytes: bytes,
    );
    if (file == null) return;
    await _backup.record(bytes);
    _message = '已导出并保留本机副本。';
  });

  Future<void> _restore([File? selected]) => _act(() async {
    final choice =
        selected?.path ??
        (await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['sfbak'],
        ))?.files.single.path;
    if (choice == null || !mounted) return;
    final changes = await _backup.read(File(choice));
    final impact = await _backup.preview(changes);
    if (!mounted) return;
    final approved = await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(
        name: '/settings/data/backup/restore-preview',
      ),
      builder: (context) => AlertDialog(
        title: const Text('预览恢复范围'),
        content: Text(
          '新增 ${impact.create} 条，更新 ${impact.replace} 条，保持 ${impact.unchanged} 条。'
          '\n恢复前会保存本机业务备份。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: impact.create + impact.replace == 0
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
    if (approved == true) {
      final changed = await _backup.restore(changes, approved: impact);
      _message = '已恢复 $changed 条业务记录。';
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.historyOnly ? '业务备份记录' : '本地备份与恢复')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FlowMetrics.editorWidth),
        child: ListView(
          padding: const EdgeInsets.all(FlowMetrics.field),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (!widget.historyOnly) ...[
              ListTile(
                title: const Text('导出业务备份'),
                onTap: _busy ? null : _export,
              ),
              ListTile(
                title: const Text('选择备份并预览恢复'),
                onTap: _busy ? null : _restore,
              ),
              ListTile(
                title: const Text('业务备份记录'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _busy
                    ? null
                    : () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          settings: const RouteSettings(
                            name: '/settings/data/backup/history',
                          ),
                          builder: (_) =>
                              const BusinessBackupPage(historyOnly: true),
                        ),
                      ),
              ),
            ] else
              FutureBuilder<List<File>>(
                future: _history,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const ListTile(title: Text('无法读取备份记录'));
                  }
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final files = snapshot.requireData;
                  if (files.isEmpty) {
                    return const ListTile(title: Text('暂无业务备份'));
                  }
                  return Column(
                    children: [
                      for (final file in files)
                        ListTile(
                          title: Text(
                            path.basename(file.path).contains('before-restore')
                                ? '恢复前自动备份'
                                : '手动导出备份',
                          ),
                          subtitle: Text(path.basename(file.path)),
                          onTap: _busy ? null : () => _restore(file),
                        ),
                    ],
                  );
                },
              ),
            if (_message case final message?) ListTile(title: Text(message)),
          ],
        ),
      ),
    ),
  );
}
