import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/developer_mode.dart';
import '../../app/education_update_runtime.dart';
import '../../app/providers.dart';
import '../../data/education_update_state.dart';
import '../../integrations/education_boundary.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'education_import_page.dart';

enum _EducationView {
  login('官方登录'),
  automatic('自动更新');

  const _EducationView(this.title);
  final String title;
}

class EducationSettingsPage extends ConsumerStatefulWidget {
  const EducationSettingsPage({super.key}) : _view = null;
  const EducationSettingsPage._(this._view);
  const EducationSettingsPage.login({super.key}) : _view = _EducationView.login;
  const EducationSettingsPage.automatic({super.key})
    : _view = _EducationView.automatic;
  final _EducationView? _view;

  @override
  ConsumerState<EducationSettingsPage> createState() =>
      _EducationSettingsPageState();
}

class _EducationSettingsPageState extends ConsumerState<EducationSettingsPage>
    with WidgetsBindingObserver {
  int _loadId = 0;
  Timer? _deadline;
  late final _updates = EducationUpdateRepository(ref.read(databaseProvider));
  late final _runtime = ref.read(educationUpdateRuntimeProvider);
  final _education = EducationBoundary();
  EducationUpdateState? _state;
  Set<EducationDataset> _scopes = const {};
  ({bool enabled, int multiplier, Set<EducationDataset> scopes})? _draft;
  String? _message;

  List<String> _lastRun = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final id = ++_loadId;
    try {
      final state = await _updates.initializeSchedule();
      final scopes = await _updates.scopes();
      final lastRun = await _updates.lastRun();
      if (mounted && id == _loadId) {
        _deadline?.cancel();
        final wait = state.eligibleAt - DateTime.now().millisecondsSinceEpoch;
        if (wait > 0 && (state.automatic || state.blocked == 'restricted')) {
          _deadline = Timer(Duration(milliseconds: wait + 1), _load);
        }
        setState(() {
          if (!_busy) _message = null;
          _state = state;
          _scopes = scopes;
          _lastRun = lastRun;
        });
      }
    } catch (_) {
      if (mounted && id == _loadId) setState(() => _message = '无法读取本机教务状态。');
    }
  }

  Future<void> _act(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _message = '教务操作未完成。');
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  DateTime? _studentPageAt;

  Future<void> _openOfficial({required bool direct}) => _act(() async {
    await _runtime.enterManual();
    try {
      _studentPageAt = null;
      final android = defaultTargetPlatform == TargetPlatform.android;
      if (android &&
          direct &&
          (await _updates.read()).accessRestricted(DateTime.now())) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('教务读取暂缓，可点“重新登录”进入官方认证。')),
          );
        }
        return;
      }
      if (!mounted) return;
      final login = direct
          ? await _education.officialPageStatus()
          : await _education.officialLogin();
      if (android && login == 'restricted') {
        const failure = EducationPageResult('restricted', stage: '官方登录');
        await _updates.observed(failure, DateTime.now());
        if (mounted) ref.read(educationUpdateRevisionProvider.notifier).state++;
        return;
      }
      if (login != 'ready' || !mounted) return;
      if (android) _studentPageAt = DateTime.now();
      await _updates.authenticated(
        now: DateTime.now(),
        verifiedOfficialLogin: !direct,
      );
      if (mounted) ref.read(educationUpdateRevisionProvider.notifier).state++;
    } finally {
      _runtime.leaveManual();
    }
  });

  Future<void> _manualImport() => _act(() async {
    final verified = _studentPageAt;
    _studentPageAt = null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/settings/education/import'),
        builder: (_) => EducationImportPage(studentPageAt: verified),
      ),
    );
  });

  Future<void> _runUpdate() => _act(() async {
    final trace = await _runtime.run(DateTime.now(), immediate: true);
    if (mounted && trace.contains('未启动')) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(trace.last)));
    }
  });

  Future<void> _open(_EducationView view) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: '/settings/education/${view.name}'),
        builder: (_) => EducationSettingsPage._(view),
      ),
    );
    if (mounted) await _load();
  }

  String _time(BuildContext context, int? epoch) {
    if (epoch == null) return '暂无记录';
    final locale = MaterialLocalizations.of(context);
    final date = DateTime.fromMillisecondsSinceEpoch(epoch);
    final time = TimeOfDay.fromDateTime(date).format(context);
    return '${locale.formatShortDate(date)} $time';
  }

  Widget _automatic(BuildContext context, EducationUpdateState state) {
    final draft =
        _draft ??
        (
          enabled: state.automatic,
          multiplier: state.multiplier,
          scopes: _scopes,
        );
    final changed =
        draft.enabled != state.automatic ||
        draft.multiplier != state.multiplier ||
        !setEquals(draft.scopes, _scopes);
    final now = DateTime.now();
    final retry = state.retryNotBefore;
    final phase = switch (state) {
      _ when state.phase == 'authenticating' => '等待登录完成',
      _ when state.phase == 'refreshing' => '正在刷新教务连接',
      _ when state.phase == 'collecting' => '正在读取教务数据',
      _ when state.phase == 'comparing' => '正在比对教务数据',
      _ when state.inFlight => '正在启动更新',
      _ when state.requiresUserLogin => '等待重新登录',
      _ when !state.automatic => '自动更新已关闭',
      _ when !state.authenticatedOnce => '等待首次官方登录',
      _ when retry != null && retry > now.millisecondsSinceEpoch =>
        '更新未完成，${_time(context, retry)}后可重试',
      _ when state.blocked == 'restricted' => '自动更新已暂停，请确认学校允许访问后点击立即更新',
      _ when state.automaticDue(now) => '已到期，待更新',
      _ when state.phase == 'failed' => '最近更新未完成',
      _ when state.phase == 'succeeded' => '最近一次更新成功',
      _ => '自动更新已开启',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: '更新状态',
          children: [
            ListTile(
              title: Text(phase),
              subtitle: Text('最近成功更新 · ${_time(context, state.lastSuccess)}'),
            ),
            if (state.lastFailure != null || state.blocked != null)
              ListTile(
                title: const Text('上次更新遇到问题'),
                subtitle: Text(
                  state.lastFailure ??
                      (state.blocked == 'authentication'
                          ? '需要重新登录'
                          : '学校暂时限制访问'),
                ),
                trailing:
                    state.blocked == 'authentication' ||
                        state.blocked == 'restricted'
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _openOfficial(direct: false),
                        child: const Text('重新登录'),
                      )
                    : null,
              ),

            if (state.lastAttempt != null &&
                state.lastAttempt != state.lastSuccess)
              ListTile(
                title: const Text('最近尝试'),
                subtitle: Text(_time(context, state.lastAttempt)),
              ),
            if (state.automatic && state.blocked != 'restricted')
              ListTile(
                title: const Text('下次检查时间'),
                subtitle: Text(
                  state.nextDueAt == null
                      ? '首次更新待执行'
                      : _time(context, state.nextDueAt),
                ),
              ),
            if (_lastRun.isNotEmpty && !state.automaticDue(now) ||
                _lastRun.isNotEmpty &&
                    (state.inFlight ||
                        state.phase == 'pending' ||
                        state.phase == 'failed'))
              ExpansionTile(
                title: const Text('查看上次更新详情'),
                children: [
                  ListTile(title: SelectableText(_lastRun.join('\n'))),
                ],
              ),
          ],
        ),
        SettingsSection(
          title: '更新方式',
          children: [
            SwitchListTile(
              title: const Text('周期自动更新'),
              subtitle: const Text('登录后定期尝试更新。后台受限时，回到学序补查。'),
              value: draft.enabled,
              onChanged: _busy
                  ? null
                  : (enabled) => setState(() {
                      _draft = (
                        enabled: enabled,
                        multiplier: draft.multiplier,
                        scopes: draft.scopes,
                      );
                    }),
            ),
            if (draft.enabled)
              ListTile(
                title: const Text('更新间隔'),
                trailing: DropdownButton<int>(
                  value: draft.multiplier,
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('标准')),
                    DropdownMenuItem(value: 2, child: Text('标准的 2 倍')),
                    DropdownMenuItem(value: 4, child: Text('标准的 4 倍')),
                  ],
                  onChanged: _busy
                      ? null
                      : (choice) {
                          if (choice != null) {
                            setState(
                              () => _draft = (
                                enabled: draft.enabled,
                                multiplier: choice,
                                scopes: draft.scopes,
                              ),
                            );
                          }
                        },
                ),
              ),
          ],
        ),
        SettingsSection(
          title: '更新范围',
          children: [
            for (final scope in EducationDataset.values)
              SwitchListTile(
                title: Text(scope.label),
                value: draft.scopes.contains(scope),
                onChanged:
                    _busy ||
                        draft.scopes.length == 1 && draft.scopes.contains(scope)
                    ? null
                    : (enabled) => setState(() {
                        final scopes = {...draft.scopes};
                        if (enabled) {
                          scopes.add(scope);
                        } else {
                          scopes.remove(scope);
                        }
                        _draft = (
                          enabled: draft.enabled,
                          multiplier: draft.multiplier,
                          scopes: scopes,
                        );
                      }),
              ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: FlowMetrics.gap,
          runSpacing: FlowMetrics.gap,
          children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(
                      () => _draft = (
                        enabled: false,
                        multiplier: 1,
                        scopes: EducationDataset.values.toSet(),
                      ),
                    ),
              child: const Text('恢复默认'),
            ),
            if (changed)
              TextButton(
                onPressed: _busy ? null : () => setState(() => _draft = null),
                child: const Text('撤销修改'),
              ),
            if (!changed)
              FilledButton.tonal(
                onPressed: _busy ? null : _runUpdate,
                child: const Text('立即更新'),
              ),
            if (changed)
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _act(() async {
                        await _updates.configure(
                          draft.enabled,
                          draft.multiplier,
                          datasets: draft.scopes,
                        );
                        await _runtime.refreshSchedule();
                        if (mounted) {
                          setState(() => _draft = null);
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(content: Text('教务更新设置已保存')),
                          );
                        }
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
    ref.listen(educationUpdateRevisionProvider, (_, _) => _load());
    final state = _state;
    final view = widget._view;
    final draft = _draft;
    final dirty =
        draft != null &&
        state != null &&
        (draft.enabled != state.automatic ||
            draft.multiplier != state.multiplier ||
            !setEquals(draft.scopes, _scopes));
    return SettingsDraftGuard(
      dirty: dirty,
      child: Scaffold(
        appBar: AppBar(title: Text(view?.title ?? '教务接入')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: ListView(
                padding: const EdgeInsets.all(FlowMetrics.inset),
                children: [
                  if (_busy || state == null && _message == null)
                    const LinearProgressIndicator(),
                  if (_message case final message?)
                    SettingsSection(children: [ListTile(title: Text(message))]),
                  if (view == _EducationView.automatic && state != null)
                    _automatic(context, state),
                  if (view != _EducationView.automatic && state != null)
                    SettingsSection(
                      title: '学校官方登录',
                      children: [
                        ListTile(
                          leading: const Icon(Icons.school_outlined),
                          title: Text(switch (state.blocked) {
                            'authentication' => '需要重新认证',
                            'restricted' => '教务读取暂缓，可重新登录',
                            _ when state.lastConnected != null => '已连接教务',
                            _ => '尚未确认教务连接',
                          }),
                          subtitle: Text(
                            '最近成功连接：${_time(context, state.lastConnected)}',
                          ),
                        ),
                        if (view == _EducationView.login)
                          Padding(
                            padding: const EdgeInsets.all(FlowMetrics.field),
                            child: Wrap(
                              spacing: FlowMetrics.gap,
                              runSpacing: FlowMetrics.gap,
                              children: [
                                FilledButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _openOfficial(direct: true),
                                  child: const Text('打开官方教务'),
                                ),
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _openOfficial(direct: false),
                                  child: const Text('重新登录'),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : _manualImport,
                                  child: const Text('前往手动导入'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  if (view == null)
                    SettingsSection(
                      children: [
                        for (final view in _EducationView.values)
                          ListTile(
                            title: Text(view.title),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: _busy ? null : () => _open(view),
                          ),
                        ListTile(
                          title: const Text('手动导入'),
                          subtitle: const Text('选择学期和资料，预览后再导入。'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _busy ? null : _manualImport,
                        ),
                      ],
                    ),
                  if (ref.watch(developerModeProvider) &&
                      _lastRun.isNotEmpty &&
                      view != _EducationView.automatic)
                    ExpansionTile(
                      title: const Text('历史更新日志'),
                      children: [
                        for (final line in _lastRun)
                          ListTile(title: Text(line)),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
