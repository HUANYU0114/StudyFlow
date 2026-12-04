import 'package:flutter/material.dart';

import '../../app/cloud_sync_runtime.dart';
import '../../data/sync/cloud/sync_scheduler.dart';
import '../../data/sync/cloud/webdav_sync_store.dart';
import 'cloud_pairing_exchange.dart';
import 'cloud_sync_management.dart';

class CloudSyncStatus extends StatelessWidget {
  const CloudSyncStatus({
    super.key,
    required this.profile,
    required this.runtime,
    required this.busy,
    required this.run,
    required this.onDetached,
  });

  final String profile;
  final CloudSyncRuntime runtime;
  final bool busy;
  final Future<void> Function(Future<void> Function()) run;
  final VoidCallback onDetached;

  Future<void> _updateAuthorization(BuildContext context) async {
    var entered = '';
    final value = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('更新网盘授权密码'),
        content: TextField(
          onChanged: (value) => entered = value,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: '应用授权密码'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, entered),
            child: const Text('验证并保存'),
          ),
        ],
      ),
    );
    if (context.mounted && value != null && value.isNotEmpty) {
      await run(() => runtime.updateAuthorization(value));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: runtime,
    builder: (context, _) {
      final failure = runtime.failure;
      final status = switch (runtime.state) {
        _ when runtime.connecting => '正在连接',
        SyncRunState.syncing => '正在同步',
        _ when runtime.paused => '已暂停',
        _ when failure != null => failure.title,
        SyncRunState.offline || SyncRunState.waiting => '等待网络',
        _ when runtime.pending == true => '存在本地待同步变更',
        _ when runtime.lastSuccess != null => '已同步',
        _ => '已配置 · 等待同步',
      };
      final last = runtime.lastSuccess;
      final recent = last == null
          ? '暂无记录'
          : '${MaterialLocalizations.of(context).formatCompactDate(last)} '
                '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(last))}';
      final devices = runtime.control?.members;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(status, style: Theme.of(context).textTheme.titleLarge),
          Text('最近成功同步 · $recent'),
          Text(
            '待上传变更 · ${switch (runtime.pending) {
              true => '有',
              false => '无',
              null => '待检查',
            }}',
          ),
          Text('待处理冲突 · ${runtime.conflictCount ?? '待检查'}'),
          if (failure != null) ...[
            Text(failure.message),
            ExpansionTile(
              title: const Text('技术诊断'),
              children: [Text('类别 · ${failure.name}')],
            ),
            if (failure == CloudSyncFailure.authentication)
              TextButton(
                onPressed: busy ? null : () => _updateAuthorization(context),
                child: const Text('更新网盘授权密码'),
              ),
          ],
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: busy || runtime.paused
                    ? null
                    : () async {
                        await runtime.open();
                        runtime.trigger(SyncTrigger.manual);
                      },
                child: const Text('立即同步'),
              ),
              OutlinedButton(
                onPressed: busy || runtime.session == null
                    ? null
                    : () => run(() => runtime.setPaused(!runtime.paused)),
                child: Text(runtime.paused ? '恢复同步' : '暂停同步'),
              ),
            ],
          ),
          const Divider(height: 28),
          Text('已配对设备', style: Theme.of(context).textTheme.titleMedium),
          for (final section in CloudManagementSection.values)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      final detached = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          settings: RouteSettings(
                            name: '/settings/sync/${section.name}',
                          ),
                          builder: (_) => CloudSyncManagement(
                            runtime: runtime,
                            section: section,
                          ),
                        ),
                      );
                      if (context.mounted && detached == true) onDetached();
                    },
              child: Text(
                section == CloudManagementSection.devices ? '设备管理' : '空间安全与恢复',
              ),
            ),
          if (devices == null) const Text('同步后可查看设备和主设备。'),
          if (devices != null)
            for (final entry in devices.entries.where(
              (entry) => !entry.value.removed,
            ))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  entry.value.name ??
                      (entry.value.role == SyncDeviceRole.phone ? '手机' : '电脑'),
                ),
                subtitle: Text(
                  [
                    if (entry.key == runtime.session?.device) '本机',
                    if (entry.key == runtime.control?.primary) '主设备',
                    entry.key.substring(
                      0,
                      entry.key.length < 8 ? entry.key.length : 8,
                    ),
                  ].join(' · '),
                ),
              ),
          const SizedBox(height: 8),
          const Text('配对码'),
          SelectableText(profile),
          PairingCodeActions(code: profile),
        ],
      );
    },
  );
}
