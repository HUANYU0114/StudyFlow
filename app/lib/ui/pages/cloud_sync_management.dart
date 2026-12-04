import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/cloud_sync_runtime.dart';
import '../../data/sync/cloud/sync_pairing.dart';
import '../../data/sync/cloud/sync_scheduler.dart';
import '../../data/sync/cloud/webdav_sync_store.dart';
import '../../data/sync/sync_model.dart';
import 'cloud_pairing_exchange.dart';
import '../design/theme.dart';

enum CloudManagementSection { devices, security }

class CloudSyncManagement extends StatefulWidget {
  const CloudSyncManagement({
    super.key,
    required this.runtime,
    this.section = CloudManagementSection.devices,
  });

  final CloudSyncRuntime runtime;
  final CloudManagementSection section;

  @override
  State<CloudSyncManagement> createState() => _CloudSyncManagementState();
}

class _CloudSyncManagementState extends State<CloudSyncManagement> {
  bool _busy = false;
  String? _notice;
  CloudSyncFailure? _failure;
  CloudSyncRuntime get _runtime => widget.runtime;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
      _failure = null;
    });
    try {
      await action();
    } catch (error) {
      _failure = CloudSyncFailure.classify(error);
      _notice = _failure!.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<String?> _input({
    required String title,
    required String label,
    String? initial,
    bool secret = false,
    bool confirmation = false,
  }) async {
    var entered = initial ?? '';
    var repeated = '';
    String? error;
    return showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: initial,
                onChanged: (value) => entered = value,
                obscureText: secret,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: label, errorText: error),
              ),
              if (confirmation)
                TextField(
                  onChanged: (value) => repeated = value,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '再次输入新密码'),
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
                if (entered.trim().isEmpty ||
                    confirmation &&
                        (entered.trim().length < 12 || entered != repeated)) {
                  update(
                    () =>
                        error = confirmation ? '至少 12 个字符，两次输入须一致。' : '请输入内容。',
                  );
                  return;
                }
                Navigator.pop(dialog, entered);
              },
              child: const Text('继续'),
            ),
          ],
        ),
      ),
    );
  }

  String _deviceName(String id, SyncMember member) =>
      member.name ??
      '${member.role == SyncDeviceRole.phone ? '手机' : '电脑'} ${_short(id)}';

  String _short(String value) =>
      value.length <= 8 ? value : value.substring(0, 8);

  Future<void> _changeDevice(
    SyncSession session,
    SyncControl control,
    String id,
    SyncMember member,
    String action,
  ) async {
    final name = _deviceName(id, member);
    switch (action) {
      case 'rename':
        final next = await _input(
          title: '修改设备显示名称',
          label: '设备名称',
          initial: member.name,
        );
        if (next == null) return;
        await session.renameDevice(id, next);
      case 'primary':
        if (!await _confirm(
          '将「$name」设为主设备？',
          '之后发生同字段冲突时优先使用该设备的版本。',
          '更换主设备',
        )) {
          return;
        }
        await session.setPrimary(id);
      case 'remove':
        String? next;
        if (control.primary == id) {
          if (!mounted) return;
          next = await showDialog<String>(
            context: context,
            builder: (dialog) => SimpleDialog(
              title: const Text('选择新的主设备'),
              children: [
                for (final entry in control.members.entries)
                  if (entry.key != id && !entry.value.removed)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(dialog, entry.key),
                      child: Text(_deviceName(entry.key, entry.value)),
                    ),
              ],
            ),
          );
          if (next == null) return;
        }
        if (!mounted ||
            !await _confirm(
              '移除「$name」？',
              '该设备保留本地业务数据。已持有共享密钥的设备仍可解密此前有权获取的数据，移除无法撤销已持有的密钥。',
              '移除设备',
            )) {
          return;
        }
        await session.removeDevice(id, newPrimary: next);
    }
    _notice = '设备设置已保存。';
    await _runtime.refreshLocal();
  }

  Future<void> _changePassword(SyncSession session) async {
    final value = await _input(
      title: '修改同步密码',
      label: '新同步密码',
      secret: true,
      confirmation: true,
    );
    if (value == null ||
        !mounted ||
        !await _confirm(
          '保存新的同步密码？',
          '随后加入或使用密码恢复同步空间时须使用新密码。已有配对和恢复密钥仍可使用。',
          '更新密码',
        )) {
      return;
    }
    await session.changeForgottenPassword(value);
    _notice = '同步密码已更新。';
  }

  Future<void> _exportKey(SyncSession session) async {
    final key = await session.offlineRecoveryKey();
    if (!mounted) return;
    if (key == null) {
      _notice = '本机没有恢复密钥。可从之前保存密钥的设备取得，并在此验证保存。';
      return;
    }
    if (!await _confirm(
          '查看恢复密钥？',
          '请确认当前环境私密，并妥善保存密钥。持有密钥和网盘访问权的人可解密同步数据。',
          '显示密钥',
        ) ||
        !mounted) {
      return;
    }
    await showRecoveryKey(context, key);
  }

  Future<void> _saveRecovery(SyncSession session) async {
    final key = await _input(title: '验证并保存恢复密钥', label: '恢复密钥', secret: true);
    if (key == null) return;
    await session.storeVerifiedRecoveryKey(key.trim());
    _notice = '恢复密钥已保存至本机安全存储。';
  }

  Future<void> _viewActivity({required bool history}) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: history ? '/settings/sync/history' : '/settings/sync/conflicts',
        ),
        builder: (_) => _CloudSyncActivity(runtime: _runtime, history: history),
      ),
    );
    await _runtime.refreshLocal();
  }

  Future<void> _detach() async {
    if (!await _confirm(
      '解除本机同步关系？',
      '本机业务数据和本地历史会保留。其他设备可继续同步。本机要重新加入时需重新配对。',
      '解除同步',
    )) {
      return;
    }
    await _runtime.detachLocal();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.section == CloudManagementSection.devices ? '设备管理' : '空间安全与恢复',
      ),
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListenableBuilder(
            listenable: _runtime,
            builder: (context, _) {
              final session = _runtime.session;
              final control = _runtime.control;
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_notice case final notice?)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(notice),
                    ),
                  if (_failure case final failure?)
                    ExpansionTile(
                      title: const Text('技术诊断'),
                      children: [Text('类别 · ${failure.name}')],
                    ),
                  if (widget.section == CloudManagementSection.devices) ...[
                    if (control == null)
                      const ListTile(
                        title: Text('设备列表尚未读取'),
                        subtitle: Text('当前同步空间连接后即可读取设备和主设备。'),
                      ),
                    OutlinedButton(
                      onPressed: _busy || session == null
                          ? null
                          : () => _run(_runtime.readDevices),
                      child: const Text('读取设备列表'),
                    ),
                    if (control != null && session != null)
                      for (final entry in control.members.entries.where(
                        (entry) => !entry.value.removed,
                      ))
                        ListTile(
                          title: Text(_deviceName(entry.key, entry.value)),
                          subtitle: Text(
                            [
                              if (entry.key == session.device) '本机',
                              if (entry.key == control.primary) '主设备',
                            ].join(' · '),
                          ),
                          trailing: PopupMenuButton<String>(
                            enabled: !_busy,
                            tooltip: '设备操作',
                            onSelected: (action) => _run(
                              () => _changeDevice(
                                session,
                                control,
                                entry.key,
                                entry.value,
                                action,
                              ),
                            ),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'rename',
                                child: Text('修改显示名称'),
                              ),
                              if (entry.key != control.primary)
                                const PopupMenuItem(
                                  value: 'primary',
                                  child: Text('设为主设备'),
                                ),
                              if (entry.key != session.device)
                                const PopupMenuItem(
                                  value: 'remove',
                                  child: Text('移除设备'),
                                ),
                            ],
                          ),
                        ),
                  ],
                  if (widget.section == CloudManagementSection.security) ...[
                    if (session == null)
                      const ListTile(
                        title: Text('同步空间尚未连接'),
                        subtitle: Text('连接后可以修改同步密码、导出或验证恢复密钥。'),
                      ),
                    ListTile(
                      title: const Text('修改同步密码'),
                      onTap: _busy || session == null
                          ? null
                          : () => _run(() => _changePassword(session)),
                    ),
                    ListTile(
                      title: const Text('导出恢复密钥'),
                      onTap: _busy || session == null
                          ? null
                          : () => _run(() => _exportKey(session)),
                    ),
                    ListTile(
                      title: const Text('验证并保存已有恢复密钥'),
                      onTap: _busy || session == null
                          ? null
                          : () => _run(() => _saveRecovery(session)),
                    ),
                    ListTile(
                      title: const Text('冲突解决'),
                      onTap: _busy || session == null
                          ? null
                          : () => _viewActivity(history: false),
                    ),
                    ListTile(
                      title: const Text('同步批次历史'),
                      onTap: _busy || session == null
                          ? null
                          : () => _viewActivity(history: true),
                    ),
                    ListTile(
                      title: const Text('解除本机同步关系'),
                      onTap: _busy || session == null
                          ? null
                          : () => _run(_detach),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _CloudSyncActivity extends StatefulWidget {
  const _CloudSyncActivity({required this.runtime, required this.history});

  final bool history;

  final CloudSyncRuntime runtime;

  @override
  State<_CloudSyncActivity> createState() => _CloudSyncActivityState();
}

class _CloudSyncActivityState extends State<_CloudSyncActivity> {
  late Future<({List<SyncConflict> conflicts, List<SyncBatch> batches})>
  _activity = _read();
  bool _saving = false;

  Future<({List<SyncConflict> conflicts, List<SyncBatch> batches})>
  _read() async {
    final core = widget.runtime.core;
    return (
      conflicts: widget.history
          ? const <SyncConflict>[]
          : await core.conflicts(),
      batches: widget.history ? await core.history() : const <SyncBatch>[],
    );
  }

  String _value(String field, Object? value) {
    if (field == 'deleted') return value == true ? '删除记录' : '保留或恢复记录';
    return value is String ? value : jsonEncode(value);
  }

  Future<void> _choose(SyncConflict conflict, SyncVersion version) async {
    if (_saving) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('采用此候选？'),
        content: SingleChildScrollView(
          child: Text(_value(conflict.field, version.value)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('采用并同步'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.runtime.core.resolveConflict(conflict, version);
      widget.runtime.trigger(SyncTrigger.changed);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('候选已更新或无法应用，请重新查看。')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _activity = _read();
        });
      }
    }
  }

  String _deviceLabel(String id) {
    if (id == widget.runtime.session?.device) return '本机';
    final member = widget.runtime.control?.members[id];
    return member?.name ??
        (member?.role == SyncDeviceRole.phone ? '手机' : '其他设备');
  }

  void _showBatch(SyncBatch batch) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/settings/sync/history/detail'),
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('同步批次详情')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FlowMetrics.editorWidth,
            ),
            child: ListView(
              padding: const EdgeInsets.all(FlowMetrics.field),
              children: [
                ListTile(
                  title: Text(
                    '${_deviceLabel(batch.device)} · 批次 ${batch.sequence}',
                  ),
                  subtitle: Text('${batch.changes.length} 条业务变更'),
                ),
                for (final change in batch.changes)
                  ListTile(
                    title: Text(
                      '${_kind(change.kind)} · ${change.deleted ? '删除' : '写入'}',
                    ),
                    subtitle: Text(
                      change.fields.keys.map(_fieldLabel).toSet().join('、'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  String _kind(String kind) => switch (kind) {
    'schedule' => '日程',
    'exam' => '考试',
    'todo' => '待办',
    'course' || 'pattern' || 'adjustment' || 'courseOverlay' => '课程及安排',
    'year' || 'term' => '学期',
    'gradeSheet' || 'officialGpa' => '成绩',
    'predictionPlan' => '预测方案',
    'mark' => '日历标记',
    _ => '业务配置',
  };

  String _fieldLabel(String key) => switch (key) {
    'title' || 'name' => '名称',
    'location' => '地点',
    'timing' || 'structure' => '日期与安排',
    'notes' => '备注',
    'subtasks' => '子任务',
    'relations' => '关联与来源',
    _ when key.startsWith('grade/') => '成绩明细',
    _ when key.startsWith('done/') => '完成状态',
    _ => '其他业务字段',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.history ? '同步批次历史' : '冲突解决')),
    body: SafeArea(
      child: FutureBuilder(
        future: _activity,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _activity = _read()),
                child: const Text('重新读取同步记录'),
              ),
            );
          }
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final conflict in data.conflicts)
                ExpansionTile(
                  title: Text('字段 ${conflict.field}'),
                  subtitle: Text('记录 ${conflict.key}'),
                  children: [
                    for (final version in [
                      conflict.winner,
                      ...conflict.alternatives,
                    ])
                      ListTile(
                        title: Text(
                          _value(conflict.field, version.value),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${version == conflict.winner ? '当前采用' : '候选'} · ${version.device} / ${version.sequence}',
                        ),
                        trailing: TextButton(
                          onPressed: _saving
                              ? null
                              : () => _choose(conflict, version),
                          child: const Text('查看并采用'),
                        ),
                      ),
                  ],
                ),
              if (!widget.history && data.conflicts.isEmpty)
                const Text('暂无待处理冲突'),
              if (widget.history) Text('本地已保留 ${data.batches.length} 个同步批次'),
              for (final batch in data.batches.reversed)
                ListTile(
                  title: Text('批次 ${batch.sequence}'),
                  subtitle: Text(
                    '${_deviceLabel(batch.device)} · ${batch.changes.length} 条变更',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showBatch(batch),
                ),
            ],
          );
        },
      ),
    ),
  );
}
