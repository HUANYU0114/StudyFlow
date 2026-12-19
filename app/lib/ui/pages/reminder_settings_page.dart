import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/developer_mode.dart';
import '../../app/reminder_runtime.dart';
import '../../app/windows_reminder_runtime.dart';
import '../design/theme.dart';
import '../design/components.dart';
import '../design/clock_picker.dart';
import '../../domain/reminders.dart';
import '../../domain/business_notice.dart';
import '../../domain/course_notices.dart';
import '../../data/grade_notice_presentation.dart';
import 'phase7_notice_diagnostics.dart';

enum _ReminderView {
  permission('系统通知权限'),
  timing('定时提醒'),
  business('业务变化通知'),
  sync('跨设备变更通知'),
  test('发送测试提醒');

  const _ReminderView(this.title);
  final String title;
}

class ReminderSettingsPage extends ConsumerStatefulWidget {
  const ReminderSettingsPage({super.key}) : _view = null;
  const ReminderSettingsPage._(this._view);
  const ReminderSettingsPage.permissions({super.key})
    : _view = _ReminderView.permission;
  const ReminderSettingsPage.timing({super.key}) : _view = _ReminderView.timing;
  const ReminderSettingsPage.business({super.key})
    : _view = _ReminderView.business;
  const ReminderSettingsPage.remote({super.key}) : _view = _ReminderView.sync;
  const ReminderSettingsPage.test({super.key}) : _view = _ReminderView.test;
  final _ReminderView? _view;

  @override
  ConsumerState<ReminderSettingsPage> createState() => _ReminderSettingsState();
}

class _ReminderSettingsState extends ConsumerState<ReminderSettingsPage>
    with WidgetsBindingObserver {
  ReminderRules? _rules;
  ({bool enabled, Set<NoticeKind> muted})? _remoteDraft;
  bool _revealScores = false;
  GradeNoticePresentation get _gradePresentation =>
      GradeNoticePresentation(ref.read(databaseProvider));
  Map<String, Object?> _status = {};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final revealScores = await _gradePresentation.revealScores();
      final rules = Platform.isAndroid
          ? await AndroidReminderRuntime.readRules()
          : Platform.isWindows
          ? await ref.read(windowsReminderRuntimeProvider).rules()
          : null;
      final status = Platform.isAndroid
          ? await AndroidReminderRuntime.status()
          : <String, Object?>{};
      if (mounted) {
        setState(() {
          _rules = rules;
          _revealScores = revealScores;
          _status = status;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取本机通知状态。');
    }
  }

  String _diagnosticTime(String key) {
    final value = _status[key];
    return value is int && value > 0
        ? TimeOfDay.fromDateTime(
            DateTime.fromMillisecondsSinceEpoch(value),
          ).format(context)
        : '暂无';
  }

  String _channelLabel(Object? kind) => switch (kind) {
    'educationDue' => '教务待更新',
    _ =>
      NoticeKind.values
              .where((value) => value.name == kind)
              .firstOrNull
              ?.label ??
          '通知',
  };

  String _deliveryResult(Object? raw) {
    if (raw is! String || raw.isEmpty) return '暂无记录';
    final parts = raw.split(':');
    final result = switch (parts.last) {
      'submitted' => '已提交 Android 通知管理器',
      'blocked' => '未提交，请检查权限及渠道',
      'permission' => '通知权限关闭',
      'channel' => '分类渠道关闭',
      'retry' => '登记失败，等待下次核验',
      'early_rearmed' => '系统提前触发，已重新安排',
      'missing_registration' => '已找不到对应提醒',
      'expired' => '提醒已超出有效期',
      'stale' => '已取消或重复',
      _ => '提交失败',
    };
    return parts.length == 2
        ? '${_channelLabel(parts.first)} · $result'
        : result;
  }

  Future<void> _perform(Future<void> Function() run) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await run();
    } catch (_) {
      if (mounted) setState(() => _error = '本机操作未完成。可重新检查通知状态。');
    } finally {
      await _load();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runTestReminder() async {
    if (Platform.isWindows && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('将在一分钟后请求 Windows 显示测试提醒。')));
    }
    try {
      await scheduleTestNotification();
      if (Platform.isAndroid && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已安排测试提醒，投递时间取决于系统权限。')));
      }
    } catch (_) {
      if (mounted) setState(() => _error = '测试提醒安排失败，请检查系统通知权限。');
    }
  }

  Future<void> _editOffsets(
    String title,
    List<int> initial,
    Future<void> Function(List<int>) save,
  ) async {
    final values = initial.toList();
    final next = await showDialog<List<int>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, change) => AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Wrap(
                spacing: FlowMetrics.gap,
                runSpacing: FlowMetrics.gap,
                children: [
                  for (final value in values)
                    InputChip(
                      label: Text(_durationLabel(value)),
                      onPressed: () async {
                        final edited = await _pickOffset(context, value);
                        if (edited == null || !context.mounted) return;
                        change(() {
                          final index = values.indexOf(value);
                          values.removeAt(index);
                          if (!values.contains(edited)) {
                            values.insert(index, edited);
                          }
                        });
                      },
                      onDeleted: () => change(() => values.remove(value)),
                    ),
                  if (values.length < 8)
                    ActionChip(
                      avatar: const Icon(Icons.add),
                      label: const Text('添加提醒'),
                      onPressed: () async {
                        final added = await _pickOffset(context, 15);
                        if (added != null &&
                            context.mounted &&
                            !values.contains(added)) {
                          change(() => values.add(added));
                        }
                      },
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, values),
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    if (next == null || !mounted) return;
    await _perform(() => save(next));
  }

  Future<int?> _pickOffset(BuildContext context, int value) {
    final parts = [value ~/ 1440, value ~/ 60 % 24, value % 60];
    final labels = ['天', '小时', '分钟'];
    String? problem;
    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: const Text('提前时间'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: FlowMetrics.gap,
                  runSpacing: FlowMetrics.gap,
                  children: [
                    for (final (index, label) in labels.indexed)
                      SizedBox(
                        width: 74,
                        child: TextFormField(
                          initialValue: parts[index].toString(),
                          decoration: InputDecoration(labelText: label),
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(
                              index == 0 ? 1 : 2,
                            ),
                          ],
                          onChanged: (input) =>
                              parts[index] = int.tryParse(input) ?? 0,
                        ),
                      ),
                  ],
                ),
                if (problem != null) Text(problem!),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final [days, hours, minutes] = parts;
                final offset = days * 1440 + hours * 60 + minutes;
                if (days > 7 ||
                    hours > 23 ||
                    minutes > 59 ||
                    offset > ReminderRules.maxMinutes) {
                  redraw(() => problem = '请输入 0 至 7 天，小时小于 24，分钟小于 60。');
                } else {
                  Navigator.pop(context, offset);
                }
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveRules(ReminderRules rules) => Platform.isWindows
      ? ref.read(windowsReminderRuntimeProvider).save(rules)
      : ref.read(reminderRuntimeProvider).saveRules(rules);

  void _open(_ReminderView view) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          settings: RouteSettings(name: '/settings/reminders/${view.name}'),
          builder: (_) => ReminderSettingsPage._(view),
        ),
      )
      .then((_) {
        if (mounted) _load();
      });

  void _mute(ReminderRules rules, NoticeKind kind, bool enabled) {
    final muted = {...rules.mutedNotices};
    if (enabled) {
      muted.remove(kind);
    } else {
      muted.add(kind);
    }
    _perform(() => _saveRules(rules.copyWith(mutedNotices: muted)));
  }

  Widget _remoteControls(ReminderRules saved) {
    final draft =
        _remoteDraft ??
        (enabled: saved.receiveRemote, muted: saved.mutedRemoteNotices);
    final changed =
        draft.enabled != saved.receiveRemote ||
        !setEquals(draft.muted, saved.mutedRemoteNotices);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.all(FlowMetrics.field),
          child: Text('接收其他设备同步过来的变化。设置仅适用于本机。'),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('跨设备通知总开关'),
                value: draft.enabled,
                onChanged: _busy
                    ? null
                    : (enabled) => setState(() {
                        _remoteDraft = (enabled: enabled, muted: draft.muted);
                      }),
              ),
              for (final kind in ReminderRules.remoteKinds) ...[
                const Divider(height: 1),
                SwitchListTile(
                  title: Text('跨设备${kind.label}变更'),
                  value: !draft.muted.contains(kind),
                  onChanged: _busy || !draft.enabled
                      ? null
                      : (enabled) => setState(() {
                          final muted = {...draft.muted};
                          if (enabled) {
                            muted.remove(kind);
                          } else {
                            muted.add(kind);
                          }
                          _remoteDraft = (enabled: draft.enabled, muted: muted);
                        }),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FlowMetrics.field),
        Wrap(
          spacing: FlowMetrics.gap,
          runSpacing: FlowMetrics.gap,
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(
                      () => _remoteDraft = (enabled: true, muted: {}),
                    ),
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: _busy || !changed
                  ? null
                  : () => _perform(() async {
                      final current = _rules ?? saved;
                      await _saveRules(
                        current.copyWith(
                          receiveRemote: draft.enabled,
                          mutedRemoteNotices: draft.muted,
                        ),
                      );
                      if (mounted) Navigator.pop(context);
                    }),
              child: const Text('保存设置'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    final android = Platform.isAndroid;
    final view = widget._view;
    final children = <Widget>[
      if (view == null) ...[
        SettingsSection(
          children: [
            for (final entry in _ReminderView.values)
              ListTile(
                leading: Icon(switch (entry) {
                  _ReminderView.permission =>
                    Icons.notifications_active_outlined,
                  _ReminderView.timing => Icons.alarm_rounded,
                  _ReminderView.business => Icons.school_outlined,
                  _ReminderView.sync => Icons.devices_rounded,
                  _ReminderView.test => Icons.send_outlined,
                }),
                title: Text(entry.title),
                subtitle: Text(switch (entry) {
                  _ReminderView.permission =>
                    android ? '通知、自启动、后台耗电和精确闹钟' : '本机通知权限与投递状态',
                  _ReminderView.timing => '课程、考试、日程和待办的提醒时间',
                  _ReminderView.business => '考试调整、成绩发布和课表变化',
                  _ReminderView.sync => '选择接收哪些其他设备上的变更',
                  _ReminderView.test => '检查本机能否收到提醒',
                }),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _open(entry),
              ),
            ListTile(
              leading: const Icon(Icons.event_note_rounded),
              title: const Text('提醒计划'),
              subtitle: const Text('查看未来 14 天的提醒'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showUpcoming(rules),
            ),
            if (ref.watch(developerModeProvider))
              ListTile(
                title: const Text('教务通知测试'),
                onTap: _busy
                    ? null
                    : () => _perform(() => showNoticeScenarios(context)),
              ),
          ],
        ),
      ],
      if (view == _ReminderView.permission) ...[
        SettingsSection(
          title: '本机系统通知',
          children: [
            if (rules != null)
              SwitchListTile(
                title: Text(android ? '本机通知提醒' : 'Windows 系统提醒'),
                value: rules.enabled,
                onChanged: _busy
                    ? null
                    : (enabled) => _perform(() async {
                        await _saveRules(rules.copyWith(enabled: enabled));
                        if (android && enabled && _status['allowed'] != true) {
                          await AndroidReminderRuntime.nativeAction(
                            'permission',
                          );
                        }
                      }),
              ),
            ListTile(
              title: const Text('打开系统通知设置'),
              subtitle: android
                  ? Text(_status['allowed'] == true ? '系统通知已允许' : '系统通知尚未允许')
                  : null,
              onTap: _busy
                  ? null
                  : () => _perform(
                      android
                          ? () => AndroidReminderRuntime.nativeAction(
                              'notificationSettings',
                            )
                          : WindowsReminderRuntime.openNotificationSettings,
                    ),
            ),
            if (android)
              ListTile(
                title: Text(_status['exact'] == true ? '可精确调度' : '使用非精确调度'),
                subtitle: Text(
                  _status['postPermission'] == true
                      ? 'Android 通知权限已授予'
                      : 'Android 通知权限尚未授予',
                ),
                onTap: _busy || _status['exact'] == true
                    ? null
                    : () => _perform(
                        () => AndroidReminderRuntime.nativeAction(
                          'exactSettings',
                        ),
                      ),
              ),
          ],
        ),
      ],
      if (view == _ReminderView.permission && android)
        SettingsSection(
          title: 'Android 调度与投递',
          children: [
            ListTile(
              title: const Text('锁屏后收不到提醒？'),
              subtitle: Text(
                const {'vivo', 'iqoo'}.contains(
                      _status['manufacturer']?.toString().toLowerCase(),
                    )
                    ? '请在系统设置中为当前安装的学序分别检查「允许自启动」和「允许后台耗电」。可搜索「自启动管理」。测试版的权限不会自动授予正式版。点此查看应用信息。'
                    : '请检查系统的自启动、后台耗电和锁屏通知设置。精确闹钟权限只控制调度时间。点此查看应用信息。',
              ),
              onTap: _busy
                  ? null
                  : () => _perform(
                      () => AndroidReminderRuntime.nativeAction('appSettings'),
                    ),
            ),
            ListTile(
              title: const Text('后台提醒核验'),
              subtitle: Text(
                '${_status['auditPending'] == true ? '已安排定期核验' : '尚未安排定期核验'} · 最近核验 ${_diagnosticTime('lastAudit')}\n'
                '上次重新登记 ${_status['auditCount'] ?? 0} 条 · 最近补发 ${_diagnosticTime('lastRecovery')}',
              ),
            ),
            SwitchListTile(
              title: const Text('教务待更新通知'),
              subtitle: const Text('后台任务到期时提醒打开学序。同一期最多提醒一次。'),
              value: _status['educationNotify'] == true,
              onChanged: _busy
                  ? null
                  : (value) => _perform(
                      () =>
                          AndroidReminderRuntime.setPendingNotifications(value),
                    ),
            ),
            ListTile(
              title: const Text('教务系统任务'),
              subtitle: Text(
                '${_status['educationJob'] == true ? '已登记' : '当前无已登记任务'} · '
                '${_status['educationPending'] == true ? '后台已标记待更新' : '等待标记'}\n'
                '最近 Job 触发 ${_diagnosticTime('educationJobTriggered')} · ${_status['educationOutcome'] ?? '暂无记录'}',
              ),
            ),
            ListTile(
              title: const Text('定时事项提醒'),
              subtitle: Text(
                '本机记录 ${_status['count'] ?? 0} 条，登记错误 ${_status['errors'] ?? 0} 条\n'
                '最近闹钟触发 ${_diagnosticTime('lastAlarmTrigger')} · ${_deliveryResult(_status['alarmResult'])}',
              ),
            ),
            ListTile(
              title: const Text('原生投递记录'),
              subtitle: Text(
                '业务事件候选 ${_status['businessCandidates'] ?? 0} 条\n'
                '${_diagnosticTime('lastPost')} · ${_deliveryResult(_status['postResult'])}',
              ),
            ),
            if (_status['channels'] case final Map channels)
              for (final MapEntry(key: kind, value: importance)
                  in channels.entries)
                ListTile(
                  title: Text(_channelLabel(kind)),
                  subtitle: Text(switch (importance) {
                    -1 => '尚未创建',
                    0 => '已关闭',
                    1 || 2 => '静默',
                    _ => '已开启',
                  }),
                  onTap: _busy || importance == -1
                      ? null
                      : () => _perform(
                          () => AndroidReminderRuntime.openChannel(
                            kind as String,
                          ),
                        ),
                ),
          ],
        ),
      if (view == _ReminderView.timing && rules != null) ...[
        SettingsSection(
          title: '按事项类型设置',
          children: [
            for (final kind in ReminderKind.values)
              ListTile(
                title: Text(kind.label),
                subtitle: Text(
                  _offsetLabel(rules.offsets[kind] ?? kind.defaults),
                ),
                onTap: _busy
                    ? null
                    : () => _editOffsets(
                        '${kind.label}提前提醒',
                        rules.resolve(kind, null),
                        (values) => _saveRules(
                          rules.copyWith(
                            offsets: {...rules.offsets, kind: values},
                          ),
                        ),
                      ),
              ),
            ListTile(
              title: const Text('日程结束提醒'),
              subtitle: Text(
                '${_offsetLabel(rules.scheduleEndOffsets)} · 仅对有起止时间的日程生效，关闭事项提醒后不再发送',
              ),
              onTap: _busy
                  ? null
                  : () => _editOffsets(
                      '日程结束提醒',
                      rules.scheduleEndOffsets,
                      (values) => _saveRules(
                        rules.copyWith(scheduleEndOffsets: values),
                      ),
                    ),
            ),
            SwitchListTile(
              title: const Text('最后一节课结束后提醒'),
              value: rules.courseEnd,
              onChanged: _busy
                  ? null
                  : (enabled) => _perform(
                      () => _saveRules(rules.copyWith(courseEnd: enabled)),
                    ),
            ),
          ],
        ),
      ],
      if (view == _ReminderView.business && rules != null) ...[
        SettingsSection(
          title: '通知类别与隐私',
          children: [
            for (final kind in NoticeKind.values)
              SwitchListTile(
                title: Text(kind.label),
                value: !rules.mutedNotices.contains(kind),
                onChanged: _busy
                    ? null
                    : (enabled) => _mute(rules, kind, enabled),
              ),
            SwitchListTile(
              title: const Text('通知直接显示成绩'),
              subtitle: const Text('默认隐藏分数。此设置仅适用于本机。'),
              value: _revealScores,
              onChanged: _busy
                  ? null
                  : (value) =>
                        _perform(() => _gradePresentation.setReveal(value)),
            ),
          ],
        ),
        SettingsSection(
          title: '课程变化时点',
          children: [
            ListTile(
              title: const Text('调课提醒'),
              subtitle: Text(
                _offsetLabel(
                  rules.resolve(ReminderKind.course, null, changedCourse: true),
                ),
              ),
              onTap: _busy
                  ? null
                  : () => _editOffsets(
                      '调课提前提醒',
                      rules.resolve(
                        ReminderKind.course,
                        null,
                        changedCourse: true,
                      ),
                      (values) => _saveRules(
                        rules.copyWith(changedCourseOffsets: values),
                      ),
                    ),
            ),
            ListTile(
              title: const Text('开课或恢复提醒时间'),
              subtitle: Text('周日 ${clockLabel(rules.courseMilestoneMinute)}'),
              onTap: _busy
                  ? null
                  : () async {
                      final minute = await pickClock(
                        context,
                        rules.courseMilestoneMinute,
                        '星期日提醒时间',
                      );
                      if (minute != null && mounted) {
                        await _perform(
                          () => _saveRules(
                            rules.copyWith(courseMilestoneMinute: minute),
                          ),
                        );
                      }
                    },
            ),
            for (final change in CourseChangeNotice.values)
              SwitchListTile(
                title: Text(change.label),
                value: !rules.mutedCourseChanges.contains(change),
                onChanged: _busy
                    ? null
                    : (enabled) {
                        final muted = {...rules.mutedCourseChanges};
                        if (enabled) {
                          muted.remove(change);
                        } else {
                          muted.add(change);
                        }
                        _perform(
                          () => _saveRules(
                            rules.copyWith(mutedCourseChanges: muted),
                          ),
                        );
                      },
              ),
            SwitchListTile(
              title: const Text('开课提醒'),
              value: rules.firstClass,
              onChanged: _busy
                  ? null
                  : (enabled) => _perform(
                      () => _saveRules(rules.copyWith(firstClass: enabled)),
                    ),
            ),
            SwitchListTile(
              title: const Text('恢复上课提醒'),
              value: rules.resumeClass,
              onChanged: _busy
                  ? null
                  : (enabled) => _perform(
                      () => _saveRules(rules.copyWith(resumeClass: enabled)),
                    ),
            ),
          ],
        ),
      ],
      if (view == _ReminderView.sync && rules != null) _remoteControls(rules),
      if (view == _ReminderView.test && (android || Platform.isWindows)) ...[
        SettingsSection(
          title: '系统通知测试',
          children: [
            ListTile(
              title: const Text('立即发送系统测试通知'),
              onTap: _busy || (android && _status['allowed'] != true)
                  ? null
                  : () => _perform(
                      android
                          ? () => AndroidReminderRuntime.nativeAction('test')
                          : ref
                                .read(windowsReminderRuntimeProvider)
                                .testNotification,
                    ),
            ),
            ListTile(
              title: const Text('安排一分钟测试提醒'),
              onTap: _busy ? null : _runTestReminder,
            ),
          ],
        ),
      ],
      if (_error case final error?) ListTile(title: Text(error)),
      if (_error == null &&
          rules == null &&
          (view != null && view != _ReminderView.test))
        const LinearProgressIndicator(),
    ];
    final draft = _remoteDraft;
    final dirty =
        draft != null &&
        rules != null &&
        (draft.enabled != rules.receiveRemote ||
            !setEquals(draft.muted, rules.mutedRemoteNotices));
    return SettingsDraftGuard(
      dirty: dirty,
      child: Scaffold(
        appBar: AppBar(title: Text(view?.title ?? '通知与提醒')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: ListView(
              padding: const EdgeInsets.all(FlowMetrics.field),
              children: children,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showUpcoming(ReminderRules? rules) async {
    final open = ref.read(widgetRuntimeProvider).openItem;
    final future = buildReminderPlan(
      ref.read(databaseProvider),
      rules?.copyWith(enabled: true) ?? ReminderRules(enabled: true),
    );
    final selected = await showDialog<ReminderEntry>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('未来 14 天的提醒计划'),
        content: SizedBox(
          width: 440,
          height: 360,
          child: FutureBuilder<List<ReminderEntry>>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Text('暂时无法读取事项。');
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final entries = snapshot.requireData;
              if (entries.isEmpty) return const Text('此期间没有计划提醒。');
              final locale = MaterialLocalizations.of(context);
              return ListView.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final time = TimeOfDay.fromDateTime(entry.at).format(context);
                  return ListTile(
                    title: Text(entry.title),
                    subtitle: Text(
                      '${entry.kind.label} · ${locale.formatShortDate(entry.at)} $time',
                    ),
                    onTap: open == null
                        ? null
                        : () => Navigator.pop(context, entry),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted || open == null) return;
    open(selected.toJson());
  }

  String _offsetLabel(List<int> values) => values.isEmpty
      ? '关闭'
      : values
            .map(
              (minutes) => minutes == 0 ? '到点' : '提前${_durationLabel(minutes)}',
            )
            .join('、');

  String _durationLabel(int minutes) {
    if (minutes == 0) return '到点';
    final days = minutes ~/ 1440;
    final hours = minutes ~/ 60 % 24;
    final remainder = minutes % 60;
    return [
      if (days > 0) '$days天',
      if (hours > 0) '$hours小时',
      if (remainder > 0) '$remainder分钟',
    ].join();
  }
}
