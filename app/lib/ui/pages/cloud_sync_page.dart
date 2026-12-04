import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../app/providers.dart';
import '../../app/cloud_sync_runtime.dart';
import '../../app/developer_mode.dart';
import '../../data/sync/cloud/cloud_local_store.dart';
import '../../data/sync/cloud/dav_client.dart';
import '../../data/sync/cloud/pairing_exchange.dart';
import '../../data/sync/cloud/sync_cipher.dart';
import '../../data/sync/cloud/sync_failure.dart';
import '../../data/sync/cloud/sync_pairing.dart';
import '../../data/sync/cloud/sync_vault.dart';
import '../../data/sync/cloud/webdav_sync_store.dart';
import '../../data/sync/local_sync.dart';
import '../../integrations/generated/platform_host.g.dart';
import '../design/components.dart';
import '../design/theme.dart';

import 'cloud_pairing_exchange.dart';
import 'cloud_sync_status.dart';

class CloudSyncPage extends ConsumerStatefulWidget {
  const CloudSyncPage({super.key});

  @override
  ConsumerState<CloudSyncPage> createState() => _CloudSyncPageState();
}

class _CloudSyncPageState extends ConsumerState<CloudSyncPage> {
  static const _pairingCredentials = 'pairing';
  final _server = TextEditingController();
  final _account = TextEditingController();
  final _authorization = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _code = TextEditingController();
  bool _busy = true;
  bool _joining = false;
  bool _showPairing = false;
  bool _recovery = false;
  String? _message;
  CloudSyncFailure? _failure;
  String? _profile;
  SyncInitialization _initialization = SyncInitialization.merge;
  SyncDeviceRole get _role =>
      Platform.isAndroid ? SyncDeviceRole.phone : SyncDeviceRole.computer;
  SyncVault get _vault => ref.read(syncVaultProvider);
  LocalSync get _core => LocalSync(ref.read(databaseProvider));

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final vault = _vault;
    final core = _core;
    try {
      final binding = await CloudLocalStore(core).binding();
      final saved = await DavCredentials.load(vault, _pairingCredentials);
      final pending = await vault.read('pending');
      if (pending == null && binding != null && saved != null) {
        if (await DavCredentials.load(vault, binding.profile) == null) {
          await saved.store(vault, binding.profile);
        }
        await vault.delete('dav.$_pairingCredentials');
      }
      if (!mounted) return;
      if (saved != null && (pending != null || binding == null)) {
        _server.text = saved.endpoint.toString();
        _account.text = saved.username;
        _authorization.text = saved.password;
      }
      if (pending != null) {
        final draft = readObject(utf8.encode(pending));
        _joining = draft['operation'] == 'join';
        _showPairing = true;
        if (_joining) _code.text = draft['profile'] as String;
        if (!_joining) {
          _initialization = SyncInitialization.values.byName(
            draft['mode'] as String,
          );
        }
        _message = '上次配对未完成。请用原服务器及档案重试。';
      }
      if (pending == null) {
        _profile = binding?.profile;
        if (_profile != null) {
          final runtime = ref.read(cloudSyncRuntimeProvider);
          await runtime.open();
          await runtime.refreshLocal();
        }
      }
    } catch (_) {
      _failure = CloudSyncFailure.storage;
      _message = _failure!.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    for (final field in [
      _server,
      _account,
      _authorization,
      _password,
      _confirmation,
      _code,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _failure = null;
    });
    try {
      await action();
    } catch (error) {
      _failure = CloudSyncFailure.classify(error);
      _message = _failure!.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect({required bool pairing}) async {
    final vault = _vault;
    final core = _core;
    final server = _server.text.trim();
    final endpoint = Uri.tryParse(server.endsWith('/') ? server : '$server/');
    if (endpoint == null) {
      throw const SyncDataException(
        SyncFailureKind.directory,
        'Invalid WebDAV directory.',
      );
    }
    final credentials = DavCredentials(
      endpoint,
      _account.text.trim(),
      _authorization.text,
    );
    final password = _password.text;
    final code = pairing && _joining ? normalizePairingCode(_code.text) : null;
    final dav = DavClient(endpoint, credentials.username, credentials.password);
    try {
      if (!pairing) {
        await dav.testConnection();
        _message = '连接成功，已确认目录可访问。';
        return;
      }
      final pending = await vault.read('pending');
      final saved = await DavCredentials.load(vault, _pairingCredentials);
      if (pending != null &&
          (saved == null ||
              saved.endpoint != endpoint ||
              saved.username != credentials.username)) {
        _message = '请使用上次配对的服务器目录和账号。';
        return;
      }
      final pair = SyncPairing(core, vault, dav);
      if (_joining) {
        final validatedCode = code!;
        final control = await pair.inspect(
          profile: validatedCode,
          password: _recovery ? null : password,
          recoveryKey: _recovery ? password : null,
        );
        ReplacementApproval? approval;
        if (control.initialization != SyncInitialization.merge &&
            await pair.local.binding() == null) {
          final preview = await pair.previewReplacement(
            profile: validatedCode,
            password: _recovery ? null : password,
            recoveryKey: _recovery ? password : null,
          );
          if (!mounted || !await _confirmReplacement(preview)) return;
          final directory = await LocalStorageHostApi().readSupportDirectory();
          final name = 'studyflow-before-sync-${randomObjectId()}.sqlite';
          approval = (
            preview: preview,
            backupPath: path.join(directory, name),
            confirmed: true,
          );
        }
        await credentials.store(vault, _pairingCredentials);
        try {
          await pair.join(
            profile: validatedCode,
            role: _role,
            password: _recovery ? null : password,
            recoveryKey: _recovery ? password : null,
            replacement: approval,
          );
        } catch (_) {
          final bound = await pair.local.binding();
          if (bound?.profile == validatedCode &&
              await vault.read('pending') == null) {
            await _complete(vault, credentials, validatedCode);
            _message = '设备已配对，首次同步尚未完成。';
            return;
          }
          rethrow;
        }
        await _complete(vault, credentials, validatedCode);
      } else {
        if (password.trim().length < 12 || password != _confirmation.text) {
          _message = '请使用至少 12 个字符的同步加密密码，并确认两次输入一致。';
          return;
        }
        await credentials.store(vault, _pairingCredentials);
        final created = await pair.create(
          password: password,
          role: _role,
          initialization: _initialization,
        );
        await _complete(vault, credentials, created.code);
        if (mounted) await _showCreated(created);
      }
    } finally {
      dav.close();
    }
  }

  Future<void> _complete(
    SyncVault vault,
    DavCredentials credentials,
    String code,
  ) async {
    _profile = code;
    await credentials.store(vault, code);
    await vault.delete('dav.$_pairingCredentials');
    if (mounted) {
      _authorization.clear();
      _password.clear();
      _confirmation.clear();
      await ref.read(cloudSyncRuntimeProvider).open();
    }
  }

  Future<bool> _confirmReplacement(ReplacementPlan plan) async {
    final source = plan.initialization == SyncInitialization.phone
        ? '手机'
        : '电脑';
    final kinds = {...plan.affected.keys, ...plan.incoming.keys}.toList()
      ..sort();
    return await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text('使用$source的初始业务数据？'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('将先创建本机一致性备份，再替换下列业务数据。设备独立设置会保留。'),
                  for (final kind in kinds)
                    Text(
                      '${_kindLabel(kind)} · 本机 ${plan.affected[kind] ?? 0} 条，导入 ${plan.incoming[kind] ?? 0} 条',
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('备份并替换'),
              ),
            ],
          ),
        ) ??
        false;
  }

  String _kindLabel(String kind) => switch (kind) {
    'schedule' => '日程',
    'todo' => '待办',
    'exam' => '考试',
    'course' => '课程',
    'pattern' || 'coursePattern' => '排课',
    'bells' => '校区作息',
    'term' || 'year' => '学年学期',
    'grade' => '成绩',
    'preferences' => '同步的校区设置',
    _ => '业务记录（$kind）',
  };

  Future<void> _showCreated(CreatedSyncProfile created) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('同步空间已创建'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('配对码用于定位同步空间。'),
            SelectableText(created.code),
            PairingCodeActions(code: created.code),
            const SizedBox(height: 12),
            const Text('忘记同步密码时可用恢复密钥解密。请将密钥保存在可信的离线位置，丢失密码及恢复密钥后将无法解密同步数据。'),
            TextButton(
              onPressed: () => showRecoveryKey(dialog, created.recoveryKey),
              child: const Text('查看及导出恢复密钥'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('完成'),
        ),
      ],
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool secret = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _profile != null
              ? '云同步'
              : !_showPairing
              ? '连接配置'
              : _joining
              ? '加入空间'
              : '创建空间',
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_message case final message?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(message),
                  ),
                if (_failure case final failure?
                    when ref.watch(developerModeProvider))
                  ExpansionTile(
                    title: const Text('技术诊断'),
                    children: [Text('类别 · ${failure.name}')],
                  ),
                if (_profile case final profile?)
                  CloudSyncStatus(
                    profile: profile,
                    runtime: ref.watch(cloudSyncRuntimeProvider),
                    busy: _busy,
                    run: _run,
                    onDetached: () {
                      if (!mounted) return;
                      setState(() {
                        _profile = null;
                        _joining = false;
                        _recovery = false;
                        _initialization = SyncInitialization.merge;
                        _message = '本机同步关系已解除，本地业务数据仍可使用。';
                        _code.clear();
                      });
                    },
                  )
                else ...[
                  SettingsSection(
                    title: 'WebDAV 连接',
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(FlowMetrics.inset),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text('使用独立的 WebDAV 同步目录和该应用的授权密码。'),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _server.text =
                                          'https://dav.jianguoyun.com/dav/StudyFlow/',
                                child: const Text('填入坚果云预设'),
                              ),
                            ),
                            _field(_server, 'WebDAV 目录地址'),
                            _field(_account, '账号'),
                            _field(_authorization, '应用授权密码', secret: true),
                            OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(() => _connect(pairing: false)),
                              child: const Text('测试连接'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!_showPairing)
                    Wrap(
                      spacing: FlowMetrics.gap,
                      runSpacing: FlowMetrics.gap,
                      children: [
                        FilledButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _showPairing = true;
                                  _joining = false;
                                }),
                          child: const Text('创建同步空间'),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _showPairing = true;
                                  _joining = true;
                                }),
                          child: const Text('加入已有同步空间'),
                        ),
                      ],
                    )
                  else
                    SettingsSection(
                      title: _joining ? '配对与恢复' : '初始化与加密',
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(FlowMetrics.inset),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_joining) ...[
                                _field(_code, '配对码'),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton.icon(
                                      icon: const Icon(Icons.content_paste),
                                      label: const Text('粘贴配对码'),
                                      onPressed: _busy
                                          ? null
                                          : () async {
                                              final value =
                                                  await Clipboard.getData(
                                                    Clipboard.kTextPlain,
                                                  );
                                              if (value?.text == null ||
                                                  !mounted) {
                                                return;
                                              }
                                              try {
                                                _code.text =
                                                    normalizePairingCode(
                                                      value!.text!,
                                                    );
                                              } on FormatException {
                                                setState(
                                                  () => _message =
                                                      '剪贴板里没有有效的配对码。',
                                                );
                                              }
                                            },
                                    ),
                                    if (Platform.isAndroid)
                                      TextButton.icon(
                                        icon: const Icon(Icons.qr_code_scanner),
                                        label: const Text('扫码填写'),
                                        onPressed: _busy
                                            ? null
                                            : () async {
                                                final code =
                                                    await Navigator.push<
                                                      String
                                                    >(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) =>
                                                            const PairingQrScanner(),
                                                      ),
                                                    );
                                                if (mounted && code != null) {
                                                  _code.text = code;
                                                }
                                              },
                                      ),
                                  ],
                                ),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('使用恢复密钥'),
                                  value: _recovery,
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(() {
                                          _recovery = value;
                                          _password.clear();
                                        }),
                                ),
                                _field(
                                  _password,
                                  _recovery ? '恢复密钥' : '同步加密密码',
                                  secret: true,
                                ),
                                if (_recovery)
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _run(() async {
                                            try {
                                              final key =
                                                  await readRecoveryKeyFile(
                                                    context,
                                                  );
                                              if (mounted && key != null) {
                                                _password.text = key;
                                              }
                                            } catch (_) {
                                              _message = '无法解锁恢复文件，请核对文件和文件密码。';
                                            }
                                          }),
                                    child: const Text('导入加密恢复文件'),
                                  ),
                              ] else ...[
                                const Text('推荐将手机作为主设备。首次数据来源在创建时确定。'),
                                DropdownButtonFormField<SyncInitialization>(
                                  initialValue: _initialization,
                                  decoration: const InputDecoration(
                                    labelText: '首次初始化',
                                  ),
                                  items: [
                                    const DropdownMenuItem(
                                      value: SyncInitialization.merge,
                                      child: Text('合并各设备的业务数据'),
                                    ),
                                    if (_role == SyncDeviceRole.phone)
                                      const DropdownMenuItem(
                                        value: SyncInitialization.phone,
                                        child: Text('以本机手机为业务数据来源'),
                                      )
                                    else
                                      const DropdownMenuItem(
                                        value: SyncInitialization.computer,
                                        child: Text('以本机电脑为业务数据来源'),
                                      ),
                                  ],
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(
                                          () => _initialization = value!,
                                        ),
                                ),
                                _field(_password, '同步加密密码', secret: true),
                                _field(_confirmation, '确认同步加密密码', secret: true),
                              ],
                              Wrap(
                                spacing: FlowMetrics.gap,
                                children: [
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => setState(() {
                                            _showPairing = false;
                                            _password.clear();
                                            _confirmation.clear();
                                          }),
                                    child: const Text('返回连接配置'),
                                  ),
                                  FilledButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _run(
                                            () => _connect(pairing: true),
                                          ),
                                    child: Text(_joining ? '检查并加入' : '创建并初始化'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
