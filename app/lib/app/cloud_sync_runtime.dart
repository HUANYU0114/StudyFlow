import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show TableUpdate, TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../data/sync/cloud/cloud_local_store.dart';
import '../data/notice_repository.dart';
import '../domain/business_notice.dart';
import '../domain/item_timing.dart';
import '../data/sync/cloud/dav_client.dart';
import '../data/sync/cloud/sync_pairing.dart';
import '../data/sync/cloud/sync_failure.dart';
import '../data/sync/cloud/sync_scheduler.dart';
import '../data/sync/cloud/sync_vault.dart';
import '../data/sync/cloud/webdav_sync_store.dart';
import '../data/sync/local_sync.dart';
import 'providers.dart';

final syncVaultProvider = Provider<SyncVault>(
  (ref) => const PlatformSyncVault(),
);

final cloudSyncRuntimeProvider = Provider<CloudSyncRuntime>((ref) {
  final runtime = CloudSyncRuntime(
    LocalSync(ref.watch(databaseProvider)),
    ref.watch(syncVaultProvider),
  );
  ref.onDispose(runtime.dispose);
  return runtime;
});

enum CloudSyncFailure {
  network('网络连接失败', '请检查网络，连接恢复后可重试同步。'),
  tls('安全连接失败', '请核对服务器证书、地址和设备时间。'),
  limited('服务端限流', '网盘暂时繁忙，将按服务器要求延后重试。'),
  authentication('网盘认证失败', '请检查网盘账号、应用授权密码与目录权限。'),
  directory('同步目录不可用', '请核对 WebDAV 目录地址，确认该目录已存在。'),
  pairingCode('配对码无效', '请从原设备重新复制或扫码填写配对码。'),
  space('同步空间不可用', '请核对配对码和网盘目录，确认原同步空间仍存在。'),
  password('无法解锁同步空间', '请核对同步密码或恢复密钥。若信息正确，请检查密钥文件是否受损。'),
  integrity('密文完整性检查失败', '同步对象可能损坏，已停止应用该数据。'),
  protocol('同步协议异常', '同步数据的版本或格式无法读取，请核对两端应用版本。'),
  storage('本机存储异常', '请检查可用空间和本机安全存储，再重新打开同步页。'),
  other('同步未完成', '请重新打开同步设置并检查同步状态。');

  const CloudSyncFailure(this.title, this.message);
  final String title;
  final String message;

  static CloudSyncFailure classify(Object error) => switch (error) {
    SyncDataException(:final kind) => switch (kind) {
      SyncFailureKind.authentication => authentication,
      SyncFailureKind.directory => directory,
      SyncFailureKind.pairingCode => pairingCode,
      SyncFailureKind.space => space,
      SyncFailureKind.password => password,
      SyncFailureKind.integrity => integrity,
      SyncFailureKind.protocol => protocol,
    },
    DavFailure(status: 401 || 403) => authentication,
    DavFailure(status: 404 || 405 || 409) => directory,
    DavFailure(status: 429 || 503) => limited,
    TlsException() => tls,
    SocketException() || HttpException() || TimeoutException() => network,
    DavIntegrityException() => integrity,
    SqliteException() ||
    FileSystemException() ||
    PlatformException() ||
    MissingPluginException() => storage,
    FormatException() => protocol,
    _ => other,
  };
}

class CloudSyncRuntime extends ChangeNotifier {
  CloudSyncRuntime(
    this.core,
    this.vault, {
    DavClient Function(DavCredentials)? connect,
  }) : _connect = connect ?? _openTransport;

  static DavClient _openTransport(DavCredentials credentials) => DavClient(
    credentials.endpoint,
    credentials.username,
    credentials.password,
  );

  final LocalSync core;
  final SyncVault vault;
  final DavClient Function(DavCredentials) _connect;
  DavClient? _transport;
  SyncSession? _session;
  SyncScheduler? _scheduler;
  StreamSubscription<SyncRunState>? _subscription;
  StreamSubscription<Set<TableUpdate>>? _businessChanges;
  Timer? _pendingProbe;
  Future<void>? _opening;
  bool _closed = false;
  bool _reconfiguring = false;
  bool _foreground = false;
  bool _online = true;
  bool _watchingNetwork = false;

  static const _platform = MethodChannel('app.studyflow.mobile/sync-platform');

  SyncSession? get session => _session;
  SyncControl? get control => _session?.lastControl;
  CloudSyncFailure? failure;
  SyncRunState state = SyncRunState.idle;
  DateTime? lastSuccess;
  bool? pending;
  int? conflictCount;
  bool get connecting => _opening != null;
  bool get paused => _scheduler?.isPaused ?? false;

  Future<void> open() {
    if (_closed || _reconfiguring || _session != null) return Future.value();
    final existing = _opening;
    if (existing != null) return existing;
    final operation = _open().whenComplete(() {
      _opening = null;
      _notify();
    });
    _opening = operation;
    _notify();
    return operation;
  }

  Future<void> _open() async {
    DavClient? transport;
    try {
      final binding = await CloudLocalStore(core).binding();
      if (binding == null || _closed) return;
      if (await vault.read('pending') != null || _closed) return;
      final credentials = await DavCredentials.load(vault, binding.profile);
      if (credentials == null) throw StateError('Missing stored credentials.');
      transport = _connect(credentials);
      final session = await SyncPairing(core, vault, transport).resume();
      if (session == null) throw StateError('Missing session key.');
      final stamp = int.tryParse(
        await vault.read('lastsync.${binding.profile}') ?? '',
      );
      final retryKey = 'retry.${binding.profile}';
      final retryAt = int.tryParse(await vault.read(retryKey) ?? '') ?? 0;
      final remaining = retryAt - DateTime.now().millisecondsSinceEpoch;
      final scheduler = await SyncScheduler.forSession(
        session,
        foregroundOnly: Platform.isAndroid,
        remainingBackoff: Duration(milliseconds: remaining > 0 ? remaining : 0),
        onBackoff: (delay) async {
          try {
            final until = DateTime.now().add(delay).millisecondsSinceEpoch;
            await vault.write(retryKey, until.toString());
          } catch (_) {
            // In-process backoff still applies if secure storage is unavailable.
          }
        },
        afterSync: () async {
          if (!await session.paused()) {
            lastSuccess = DateTime.now();
            try {
              await vault.write(
                'lastsync.${session.binding.profile}',
                lastSuccess!.millisecondsSinceEpoch.toString(),
              );
              await vault.delete(retryKey);
            } catch (_) {
              // The network transaction already finished.
            }
          }
          await refreshLocal();
        },
        onFailure: (error) {
          final status = CloudSyncFailure.classify(error);
          failure = status;
          if (core.database.schemaVersion >= 9 &&
              status != CloudSyncFailure.network &&
              status != CloudSyncFailure.limited) {
            final now = DateTime.now();
            final notice = BusinessNotice.event(
              kind: NoticeKind.sync,
              type: status.name,
              identity: binding.profile,
              change: civilKey(now),
              title: status.title,
              now: now,
            );
            unawaited(
              NoticeRepository(
                core.database,
              ).merge([notice], now).catchError((Object _) {}),
            );
          }
        },
      );
      if (_closed) {
        await scheduler.close();
        return;
      }
      _transport = transport;
      transport = null;
      _session = session;
      _scheduler = scheduler;
      lastSuccess = stamp == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(stamp);
      failure = null;
      state = scheduler.isPaused ? SyncRunState.paused : SyncRunState.idle;
      _subscription = scheduler.states.listen((next) {
        state = next;
        if (next == SyncRunState.syncing || next == SyncRunState.idle) {
          failure = null;
        }
        _notify();
      });
      scheduler.setOnline(_online);
      scheduler.setForeground(_foreground);
      _businessChanges = core.database
          .tableUpdates(
            TableUpdateQuery.onAllTables([
              core.database.localItems,
              core.database.academicRecords,
              if (core.database.schemaVersion >= 9)
                core.database.businessNotices,
            ]),
          )
          .listen((_) {
            scheduler.trigger(SyncTrigger.changed);
            _pendingProbe?.cancel();
            _pendingProbe = Timer(const Duration(milliseconds: 250), () {
              unawaited(refreshLocal());
            });
          });
      await refreshLocal();
      await _updateBackgroundSchedule();
    } catch (error) {
      final category = CloudSyncFailure.classify(error);
      failure = category == CloudSyncFailure.other
          ? CloudSyncFailure.storage
          : category;
    } finally {
      transport?.close();
    }
  }

  Future<void> refreshLocal() async {
    final session = _session;
    if (_closed || session == null) return;
    try {
      pending = await session.hasPendingUpload();
      conflictCount = (await core.conflicts()).length;
    } catch (_) {
      pending = null;
      conflictCount = null;
    }
    _notify();
  }

  void trigger(SyncTrigger reason) => _scheduler?.trigger(reason);

  void setForeground(bool value) {
    _foreground = value;
    _scheduler?.setForeground(value);
  }

  void setOnline(bool value) {
    if (value && _online) _scheduler?.trigger(SyncTrigger.online);
    _online = value;
    _scheduler?.setOnline(value);
  }

  void watchNetwork() {
    if (_watchingNetwork || (!Platform.isAndroid && !Platform.isWindows)) {
      return;
    }
    _watchingNetwork = true;
    _platform.setMethodCallHandler((call) async {
      if (call.method == 'networkChanged' && call.arguments is bool) {
        setOnline(call.arguments as bool);
      }
      if (call.method == 'runBackground') {
        await runBackground();
      }
    });
    if (Platform.isAndroid) unawaited(_readNetwork());
  }

  Future<void> runBackground() async {
    await open();
    await _scheduler?.runBackground();
  }

  void interruptTransport() => _transport?.close();

  Future<void> _updateBackgroundSchedule() async {
    if (!_watchingNetwork || !Platform.isAndroid) return;
    try {
      await _platform.invokeMethod<void>(
        'setBackgroundScheduled',
        _session != null && !paused,
      );
    } on PlatformException {
      // Foreground sync stays available under system scheduling restrictions.
    } on MissingPluginException {
      // Native channels are absent in widget tests.
    }
  }

  Future<void> _readNetwork() async {
    try {
      final online = await _platform.invokeMethod<bool>('getNetwork');
      if (!_closed && online != null) setOnline(online);
    } on PlatformException {
      // The scheduler can recover from transport errors independently.
    } on MissingPluginException {
      // Native channels are absent in widget tests.
    }
  }

  Future<void> updateAuthorization(String password) async {
    final session = _session;
    if (session == null || _closed) return;
    final profile = session.binding.profile;
    final previous = await DavCredentials.load(vault, profile);
    if (previous == null) throw StateError('Missing stored credentials.');
    final credentials = DavCredentials(
      previous.endpoint,
      previous.username,
      password,
    );
    final probe = _connect(credentials);
    try {
      await probe.testConnection();
      await credentials.store(vault, profile);
    } finally {
      probe.close();
    }
    await _resetSession();
    await open();
    trigger(SyncTrigger.manual);
  }

  Future<void> readDevices() async {
    await _session?.readDevices();
    _notify();
  }

  Future<void> detachLocal() async {
    await _opening;
    final current = await CloudLocalStore(core).binding();
    if (current == null) return;
    _reconfiguring = true;
    try {
      await _resetSession();
      await CloudLocalStore(core).detach(current);
    } catch (_) {
      _reconfiguring = false;
      await open();
      rethrow;
    } finally {
      _reconfiguring = false;
    }
    await _updateBackgroundSchedule();
    try {
      await vault.delete('pending');
    } finally {
      state = SyncRunState.idle;
      failure = null;
      lastSuccess = null;
      pending = null;
      conflictCount = null;
      _notify();
    }
  }

  Future<void> _resetSession() async {
    await _close();
    _scheduler = null;
    _subscription = null;
    _session = null;
    _transport = null;
  }

  Future<void> setPaused(bool value) async {
    final scheduler = _scheduler;
    if (scheduler == null) return;
    try {
      if (value) {
        await scheduler.pause();
      } else {
        await scheduler.resume();
      }
      await _updateBackgroundSchedule();
    } catch (_) {
      failure = CloudSyncFailure.storage;
    }
    _notify();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }

  Future<void>? _shutdown;

  Future<void> shutdown() {
    _closed = true;
    if (_watchingNetwork) {
      _watchingNetwork = false;
      _platform.setMethodCallHandler(null);
    }
    return _shutdown ??= _close();
  }

  Future<void> _close() async {
    _pendingProbe?.cancel();
    await _businessChanges?.cancel();
    _businessChanges = null;
    await _scheduler?.close();
    await _subscription?.cancel();
    _transport?.close();
  }
}
