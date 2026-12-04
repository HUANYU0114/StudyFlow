import 'dart:convert';

import '../local_sync.dart';
import '../../notice_repository.dart';
import '../../../domain/business_notice.dart';
import '../sync_model.dart';
import 'cloud_local_store.dart';
import 'dav_client.dart';
import 'sync_cipher.dart';
import 'sync_failure.dart';
import 'sync_vault.dart';
import 'webdav_sync_store.dart';

typedef ReplacementApproval = ({
  ReplacementPlan preview,
  String backupPath,
  bool confirmed,
});

typedef CreatedSyncProfile = ({String code, String recoveryKey});

class ReplacementPlan {
  ReplacementPlan._(
    this.profile,
    this.initialization,
    this._owner,
    this._seed,
    this._local,
    this._batches,
    Map<String, int> incoming,
  ) : incoming = Map.unmodifiable(incoming);

  final String profile;
  final SyncInitialization initialization;
  final String _owner;
  final SyncRef? _seed;
  final ReplacementImpact _local;
  final List<SyncBatch> _batches;
  final Map<String, int> incoming;
  Map<String, int> get affected => _local.affected;

  bool _matches(String profile, SyncControl control) =>
      this.profile == profile &&
      initialization == control.initialization &&
      _owner == control.owner &&
      (_seed?.same(control.seed) ?? control.seed == null);
}

class SyncPairing {
  SyncPairing(LocalSync core, this.vault, this.dav)
    : local = CloudLocalStore(core);

  final SyncVault vault;
  final DavClient dav;
  final CloudLocalStore local;
  bool _busy = false;

  Future<ReplacementPlan> previewReplacement({
    required String profile,
    String? password,
    String? recoveryKey,
  }) async {
    final cipher = await _unlock(profile, password, recoveryKey);
    final remote = WebDavSyncStore(dav, cipher);
    final control = await remote.control();
    if (control.initialization == SyncInitialization.merge) {
      throw StateError('This profile uses safe merge.');
    }
    final snapshot = await remote.readChain(
      control.owner,
      control.members[control.owner]!.writer,
      control.seed,
      0,
    );
    final projection = SyncProjection(snapshot, control.owner);
    final keys = {
      for (final batch in snapshot)
        for (final change in batch.changes) change.key,
    };
    final incoming = <String, int>{};
    for (final key in keys) {
      final record = projection.read(key)!;
      if (!record.deleted) {
        incoming.update(record.kind, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    return ReplacementPlan._(
      profile,
      control.initialization,
      control.owner,
      control.seed,
      await local.previewReplacement(),
      List.unmodifiable(snapshot),
      incoming,
    );
  }

  Future<CreatedSyncProfile> create({
    required String password,
    required SyncDeviceRole role,
    SyncInitialization initialization = SyncInitialization.merge,
  }) => _exclusive(() async {
    if ((initialization == SyncInitialization.phone &&
            role != SyncDeviceRole.phone) ||
        (initialization == SyncInitialization.computer &&
            role != SyncDeviceRole.computer)) {
      throw const FormatException(
        'Create the profile on the chosen source device.',
      );
    }
    final saved = await _draft();
    final device = await local.core.deviceId();
    late final JsonObject draft;
    if (saved != null) {
      if (saved['operation'] != 'create' ||
          saved['role'] != role.name ||
          saved['mode'] != initialization.name ||
          saved['device'] != device) {
        throw StateError('A different pairing operation is already pending.');
      }
      await SyncCipher.fromPassword(
        saved['profile'] as String,
        objectValue(saved['header']),
        password,
      );
      draft = saved;
    } else {
      if (await local.binding() != null) {
        throw StateError('A sync profile is already linked.');
      }
      final code = randomObjectId();
      final cipher = SyncCipher(code, randomBytes(32));
      final keys = await cipher.setup(password);
      final writer = randomObjectId();
      draft = {
        'operation': 'create',
        'profile': code,
        'device': device,
        'writer': writer,
        'role': role.name,
        'mode': initialization.name,
        'key': await cipher.exportLocalKey(),
        'header': keys.header,
        'recovery': keys.recovery,
        'emptyHead': encodeBytes(
          await WebDavSyncStore(dav, cipher).initialHead(writer),
        ),
      };
      await _saveDraft(draft);
    }
    final session = _session(draft);
    await session.remote.ensureProfile();
    await session.remote.writeKeys(objectValue(draft['header']));
    await local.bind(session.binding, device);
    await session.remote.ensureInitialHead(
      session.binding.writer,
      decodeBytes(draft['emptyHead']),
    );
    if (draft['genesis'] == null) {
      final checkpoint = await local.core.checkpoint();
      final head = await session._publish(checkpoint, session.binding.writer);
      final control = SyncControl(
        primary: device,
        owner: device,
        initialization: initialization,
        seed: initialization == SyncInitialization.merge ? null : head.tail,
        members: {device: SyncMember(session.binding.writer, role)},
      );
      draft['genesis'] = encodeBytes(
        await session.remote.cipher.seal('control', control.toJson()),
      );
      await _saveDraft(draft);
    }
    await session.remote.writeGenesis(decodeBytes(draft['genesis']));
    await _finish(draft);
    return (
      code: session.binding.profile,
      recoveryKey: draft['recovery'] as String,
    );
  });

  Future<SyncControl> inspect({
    required String profile,
    String? password,
    String? recoveryKey,
  }) async {
    final cipher = await _unlock(profile, password, recoveryKey);
    return WebDavSyncStore(dav, cipher).control();
  }

  Future<SyncSession> join({
    required String profile,
    required SyncDeviceRole role,
    String? password,
    String? recoveryKey,
    ReplacementApproval? replacement,
  }) => _exclusive(() async {
    final device = await local.core.deviceId();
    final saved = await _draft();
    late final JsonObject draft;
    if (saved != null) {
      if (saved['operation'] != 'join' ||
          saved['profile'] != profile ||
          saved['device'] != device ||
          saved['role'] != role.name) {
        throw StateError('A different pairing operation is already pending.');
      }
      draft = saved;
    } else {
      if (await local.binding() != null) {
        throw StateError('Detach before joining another sync profile.');
      }
      final cipher = await _unlock(profile, password, recoveryKey);
      final current = await WebDavSyncStore(dav, cipher).control();
      if (current.members.containsKey(device)) {
        throw const FormatException(
          'This device identity is already registered.',
        );
      }
      _requireApproval(profile, current, replacement);
      final writer = randomObjectId();
      draft = {
        'operation': 'join',
        'profile': profile,
        'device': device,
        'writer': writer,
        'role': role.name,
        'key': await cipher.exportLocalKey(),
        'recovery': ?recoveryKey,
        'emptyHead': encodeBytes(
          await WebDavSyncStore(dav, cipher).initialHead(writer),
        ),
      };
      await _saveDraft(draft);
    }
    final session = _session(draft);
    final current = await session.remote.control();
    final bound = await local.binding();
    if (bound == null) _requireApproval(profile, current, replacement);
    if (bound != null && bound != session.binding) {
      throw StateError('A different sync profile is already linked.');
    }
    // Reserve a randomly allocated writer slot via the existing If-Match
    // control object before touching the device's business data.
    final control = await session.remote.updateControl((control) {
      final existing = control.members[device];
      if (existing != null) {
        control.requireWriter(device, session.binding.writer);
        return control;
      }
      final firstPhone =
          role == SyncDeviceRole.phone &&
          !control.primarySelected &&
          !control.members.values.any(
            (member) => !member.removed && member.role == SyncDeviceRole.phone,
          );
      return control.update(
        primary: firstPhone ? device : null,
        members: {
          ...control.members,
          device: SyncMember(session.binding.writer, role),
        },
      );
    });
    await session.remote.ensureInitialHead(
      session.binding.writer,
      decodeBytes(draft['emptyHead']),
    );
    if (bound == null && control.initialization != SyncInitialization.merge) {
      await local.replace(
        requested: session.binding,
        primary: control.primary,
        approved: replacement!.preview._local,
        backupPath: replacement.backupPath,
        confirmed: replacement.confirmed,
        snapshot: replacement.preview._batches,
        source: control.owner,
        seed: control.seed,
      );
    } else {
      await local.bind(session.binding, control.primary);
    }
    await _finish(draft);
    await session.sync();
    return session;
  });

  Future<SyncSession?> resume() async {
    final binding = await local.binding();
    if (binding == null) return null;
    final key = await vault.read('key.${binding.profile}');
    if (key == null) return null;
    return SyncSession(
      local,
      vault,
      binding,
      await local.core.deviceId(),
      WebDavSyncStore(
        dav,
        SyncCipher(binding.profile, decodeBytes(key, expected: 32)),
      ),
    );
  }

  /// For abandoned or removed sessions, keep all local business data and
  /// archive causal history while rotating the local device ID on re-enrollment.
  Future<void> detachLocal() => _exclusive(() async {
    final binding = await local.binding();
    if (binding != null) await local.detach(binding);
    await vault.delete('pending');
    // Key and DAV credentials stay in system storage for explicit recovery.
  });

  Future<T> _exclusive<T>(Future<T> Function() action) async {
    if (_busy) throw StateError('A pairing operation is already running.');
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }

  Future<JsonObject?> _draft() async {
    final encoded = await vault.read('pending');
    return encoded == null ? null : objectValue(jsonDecode(encoded));
  }

  Future<void> _saveDraft(JsonObject draft) =>
      vault.write('pending', jsonEncode(draft));

  Future<void> _finish(JsonObject draft) async {
    await vault.write('key.${draft['profile']}', draft['key'] as String);
    if (draft['recovery'] case final String recovery) {
      await vault.write('recovery.${draft['profile']}', recovery);
    }
    await vault.delete('pending');
  }

  SyncSession _session(JsonObject draft) {
    final binding = (
      profile: draft['profile'] as String,
      writer: draft['writer'] as String,
    );
    return SyncSession(
      local,
      vault,
      binding,
      draft['device'] as String,
      WebDavSyncStore(
        dav,
        SyncCipher(binding.profile, decodeBytes(draft['key'], expected: 32)),
      ),
    );
  }

  Future<SyncCipher> _unlock(
    String profile,
    String? password,
    String? recovery,
  ) async {
    if ((password == null) == (recovery == null)) {
      throw const SyncDataException(
        SyncFailureKind.password,
        'Provide one sync password or recovery key.',
      );
    }
    final bytes = await dav.get(WebDavSyncStore.keyPath(profile));
    if (bytes == null) {
      await dav.testConnection();
      throw const SyncDataException(
        SyncFailureKind.space,
        'Sync profile was not found.',
      );
    }
    final header = readObject(bytes);
    return recovery == null
        ? SyncCipher.fromPassword(profile, header, password!)
        : SyncCipher.fromRecovery(profile, header, recovery);
  }

  void _requireApproval(
    String profile,
    SyncControl control,
    ReplacementApproval? approval,
  ) {
    if (control.initialization != SyncInitialization.merge &&
        (approval?.confirmed != true ||
            !approval!.preview._matches(profile, control))) {
      throw StateError('Review and confirm the local replacement first.');
    }
  }
}

class SyncSession {
  SyncSession(this.local, this.vault, this.binding, this.device, this.remote);

  final CloudLocalStore local;
  final SyncVault vault;
  final CloudBinding binding;
  final String device;
  final WebDavSyncStore remote;
  Future<SyncReceipt>? _running;
  Future<void> _queue = Future.value();
  SyncControl? lastControl;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  String get _pauseKey => 'paused.${binding.profile}';

  Future<String?> offlineRecoveryKey() =>
      vault.read('recovery.${binding.profile}');

  Future<bool> paused() async => await vault.read(_pauseKey) == '1';

  Future<void> pause() => vault.write(_pauseKey, '1');

  Future<void> unpause() => vault.delete(_pauseKey);

  Future<SyncReceipt> sync() {
    final running = _running;
    if (running != null) return running;
    final task = _serialize(_sync).whenComplete(() => _running = null);
    _running = task;
    return task;
  }

  Future<SyncReceipt> _sync() async {
    if (await paused()) throw StateError('Sync is paused.');
    final control = await _active();
    await local.core.switchPrimary(control.primary);
    final before = await local.core.checkpoint();
    final received = <SyncBatch>[];
    final anchors = <String, SyncRef>{};
    for (final entry in control.members.entries) {
      if (entry.key == device) continue;
      final member = entry.value;
      final published = (await remote.head(member.writer)).tail;
      final tail =
          member.removed &&
              (member.closedTail?.sequence ?? 0) > (published?.sequence ?? 0)
          ? member.closedTail
          : published;
      final known = before[entry.key] ?? 0;
      if ((tail?.sequence ?? 0) < known) {
        throw const FormatException('Remote device checkpoint regressed.');
      }
      final anchor = await local.anchor(binding.profile, entry.key);
      received.addAll(
        await remote.readChain(
          entry.key,
          member.writer,
          tail,
          known,
          anchor: anchor,
        ),
      );
      if (tail != null) anchors[entry.key] = tail;
    }
    final receipt = await local.core.database.transaction(() async {
      await local.requireBinding(binding);
      final applied = await local.core.apply(
        received,
        notifyRemoteChanges: true,
      );
      if (applied.deferred.isNotEmpty) {
        throw const FormatException(
          'Sync history is missing a preceding batch.',
        );
      }
      for (final entry in anchors.entries) {
        await local.rememberAnchor(binding.profile, entry.key, entry.value);
      }
      return applied;
    });
    // Do not start an upload after a pause or device removal during downloads.
    if (!await paused()) {
      await _active();
      await _publish(receipt.checkpoint, binding.writer);
      if (local.core.database.schemaVersion >= 9) await _syncNotices(control);
    }
    return receipt;
  }

  Future<void> _syncNotices(SyncControl control) async {
    final repository = NoticeRepository(local.core.database);
    final now = DateTime.now();
    final incoming = <BusinessNotice>[];
    for (final entry in control.members.entries) {
      if (entry.key != device && !entry.value.removed) {
        incoming.addAll(await remote.readNotices(entry.value.writer));
      }
    }
    await local.requireBinding(binding);
    await repository.prune(now);
    final current = await repository.listShared(now);
    if (incoming.isEmpty && current.isEmpty) return;
    if (incoming.isNotEmpty) {
      await repository.merge(incoming, now, remote: true);
    }
    if (await paused()) return;
    await _active();
    final published = await remote.publishNotices(
      binding.writer,
      await repository.listShared(now),
      now,
    );
    await local.requireBinding(binding);
    await repository.merge(published, now);
  }

  Future<SyncHead> _publish(Map<String, int> checkpoint, String writer) async {
    await local.requireBinding(binding);
    var head = await remote.head(writer);
    final exported = await local.core.exportAfter({});
    final own = exported.where((batch) => batch.device == device).toList()
      ..sort((a, b) => a.sequence.compareTo(b.sequence));
    final last = own.lastOrNull?.sequence ?? 0;
    final remoteTail = head.tail;
    if (remoteTail != null) {
      if (remoteTail.sequence > last) {
        throw const FormatException(
          'Device history is ahead of this installation.',
        );
      }
      final copy = await remote.loadBatch(device, writer, remoteTail);
      if (syncJson(copy.batch.toJson()) !=
          syncJson(own[remoteTail.sequence - 1].toJson())) {
        throw const FormatException(
          'Duplicate device identity has different content.',
        );
      }
    }
    for (final batch in own.where(
      (batch) => batch.sequence > (remoteTail?.sequence ?? 0),
    )) {
      final candidate = await remote.sealBatch(writer, batch, head.tail);
      final staged = await local.stage(binding, candidate);
      await remote.putBatch(writer, staged);
      head = await remote.advance(writer, batch: staged, seen: checkpoint);
    }
    if (checkpoint.entries.any(
      (entry) => (head.seen[entry.key] ?? 0) < entry.value,
    )) {
      head = await remote.advance(writer, seen: checkpoint);
    }
    if (head.tail case final tail?) {
      await local.rememberAnchor(binding.profile, device, tail);
    }
    return head;
  }

  Future<void> setPrimary(String selected) => _serialize(() async {
    await local.requireBinding(binding);
    final control = await remote.updateControl((current) {
      current.requireWriter(device, binding.writer);
      if (current.members[selected]?.removed != false) {
        throw const FormatException('Choose an active primary device.');
      }
      return current.update(primary: selected, primarySelected: true);
    });
    lastControl = control;
    await local.core.switchPrimary(control.primary);
  });

  Future<SyncControl> readDevices() => _serialize(_active);

  Future<void> renameDevice(String target, String name) => _serialize(() async {
    await local.requireBinding(binding);
    lastControl = await remote.updateControl((current) {
      current.requireWriter(device, binding.writer);
      final member = current.members[target];
      if (member == null || member.removed) {
        throw const FormatException('Choose an active device.');
      }
      return current.update(
        members: {
          ...current.members,
          target: SyncMember(member.writer, member.role, name: name.trim()),
        },
      );
    });
  });

  Future<void> removeDevice(String target, {String? newPrimary}) =>
      _serialize(() async {
        await local.requireBinding(binding);
        final active = await _active();
        final victim = active.members[target];
        if (victim == null || victim.removed) return;
        final closed = (await remote.head(victim.writer)).tail;
        lastControl = await remote.updateControl((control) {
          control.requireWriter(device, binding.writer);
          final current = control.members[target];
          if (current == null || current.removed) return control;
          if (current.writer != victim.writer) {
            throw const FormatException('Device claim changed.');
          }
          final selected = control.primary == target
              ? newPrimary
              : control.primary;
          if (selected == null ||
              selected == target ||
              control.members[selected]?.removed != false) {
            throw const FormatException(
              'Select a remaining primary device before removal.',
            );
          }
          return control.update(
            primary: selected,
            primarySelected: control.primary == target ? true : null,
            members: {
              ...control.members,
              target: SyncMember(
                current.writer,
                current.role,
                name: current.name,
                removed: true,
                closedTail: closed,
              ),
            },
          );
        });
      });

  Future<void> storeVerifiedRecoveryKey(String recovery) =>
      _serialize(() async {
        await _active();
        final header = await remote.dav.get(
          WebDavSyncStore.keyPath(binding.profile),
        );
        if (header == null) {
          throw const FormatException('Missing recovery envelope.');
        }
        final cipher = await SyncCipher.fromRecovery(
          binding.profile,
          readObject(header),
          recovery,
        );
        if (await cipher.exportLocalKey() !=
            await remote.cipher.exportLocalKey()) {
          throw const FormatException(
            'Recovery envelope does not match this session.',
          );
        }
        await vault.write('recovery.${binding.profile}', recovery);
      });

  Future<void> changeForgottenPassword(String newPassword) =>
      _serialize(() async {
        await _active();
        await remote.rewritePassword(newPassword);
      });

  Future<SyncControl> _active() async {
    await local.requireBinding(binding);
    final control = await remote.control();
    control.requireWriter(device, binding.writer);
    lastControl = control;
    return control;
  }

  Future<bool> hasPendingUpload() async {
    final checkpoint = await local.core.checkpoint();
    final uploaded = await local.anchor(binding.profile, device);
    return (checkpoint[device] ?? 0) > (uploaded?.sequence ?? 0);
  }
}
