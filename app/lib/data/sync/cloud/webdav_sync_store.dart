import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../sync_model.dart';
import '../../../domain/business_notice.dart';
import 'dav_client.dart';
import 'sync_cipher.dart';
import 'sync_failure.dart';

enum SyncInitialization { merge, phone, computer }

enum SyncDeviceRole { phone, computer }

class SyncRef {
  SyncRef(this.sequence, this.id, this.digest) {
    if (sequence < 1 ||
        !validObjectId(id) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid remote batch reference.');
    }
  }

  final int sequence;
  final String id;
  final String digest;
  String get name => 'b-$sequence-$id.box';
  String get shard => 's-${(sequence - 1) ~/ 128}';

  JsonObject toJson() => {'seq': sequence, 'id': id, 'sha256': digest};

  static SyncRef? from(Object? value) {
    if (value == null) return null;
    final fields = objectValue(value);
    return SyncRef(
      fields['seq'] as int,
      fields['id'] as String,
      fields['sha256'] as String,
    );
  }

  bool same(SyncRef? other) =>
      other != null &&
      sequence == other.sequence &&
      id == other.id &&
      digest == other.digest;
}

class SyncMember {
  SyncMember(
    this.writer,
    this.role, {
    this.name,
    this.removed = false,
    this.closedTail,
  }) {
    if (!validObjectId(writer) ||
        (!removed && closedTail != null) ||
        name != null &&
            (name!.trim().isEmpty ||
                name!.length > 40 ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(name!))) {
      throw const FormatException('Invalid sync device registration.');
    }
  }

  final String writer;
  final SyncDeviceRole role;
  final String? name;
  final bool removed;
  final SyncRef? closedTail;

  JsonObject toJson() => {
    'writer': writer,
    'role': role.name,
    if (name != null) 'name': name,
    'removed': removed,
    'tail': closedTail?.toJson(),
  };

  factory SyncMember.from(Object? value) {
    final fields = objectValue(value);
    return SyncMember(
      fields['writer'] as String,
      SyncDeviceRole.values.byName(fields['role'] as String),
      name: fields['name'] as String?,
      removed: fields['removed'] as bool,
      closedTail: SyncRef.from(fields['tail']),
    );
  }
}

class SyncControl {
  SyncControl({
    required this.primary,
    required this.owner,
    required this.initialization,
    required this.seed,
    this.primarySelected = false,
    required Map<String, SyncMember> members,
  }) : members = Map.unmodifiable(members) {
    if (members[owner] == null ||
        members[primary]?.removed != false ||
        !members.keys.every(validDeviceId) ||
        members.values.map((value) => value.writer).toSet().length !=
            members.length ||
        (initialization == SyncInitialization.merge && seed != null)) {
      throw const FormatException('Invalid sync profile configuration.');
    }
  }

  final String primary;
  final String owner;
  final bool primarySelected;
  final SyncInitialization initialization;
  final SyncRef? seed;
  final Map<String, SyncMember> members;

  SyncControl update({
    String? primary,
    bool? primarySelected,
    Map<String, SyncMember>? members,
  }) => SyncControl(
    primary: primary ?? this.primary,
    primarySelected: primarySelected ?? this.primarySelected,
    owner: owner,
    initialization: initialization,
    seed: seed,
    members: members ?? this.members,
  );

  JsonObject toJson() => {
    'version': 1,
    'primary': primary,
    'owner': owner,
    'primarySelected': primarySelected,
    'mode': initialization.name,
    'seed': seed?.toJson(),
    'members': members.map((id, member) => MapEntry(id, member.toJson())),
  };

  factory SyncControl.from(JsonObject fields) {
    requireProtocol(fields);
    return SyncControl(
      primary: fields['primary'] as String,
      owner: fields['owner'] as String,
      primarySelected: fields['primarySelected'] == true,
      initialization: SyncInitialization.values.byName(
        fields['mode'] as String,
      ),
      seed: SyncRef.from(fields['seed']),
      members: objectValue(
        fields['members'],
      ).map((id, value) => MapEntry(id, SyncMember.from(value))),
    );
  }

  SyncMember requireWriter(String device, String writer) {
    final member = members[device];
    if (member == null || member.removed || member.writer != writer) {
      throw const FormatException(
        'Device is not active or its identity is already claimed.',
      );
    }
    return member;
  }
}

class SyncHead {
  SyncHead(this.tail, Map<String, int> seen) : seen = Map.unmodifiable(seen) {
    if (seen.entries.any(
      (entry) => !validDeviceId(entry.key) || entry.value < 1,
    )) {
      throw const FormatException('Invalid remote checkpoint.');
    }
  }

  final SyncRef? tail;
  final Map<String, int> seen;

  JsonObject toJson() => {'version': 1, 'tail': tail?.toJson(), 'seen': seen};

  factory SyncHead.from(JsonObject fields) {
    requireProtocol(fields);
    return SyncHead(
      SyncRef.from(fields['tail']),
      Map<String, int>.from(objectValue(fields['seen'])),
    );
  }
}

typedef StagedSyncBatch = ({SyncRef ref, Uint8List bytes, SyncRef? previous});

class WebDavSyncStore {
  WebDavSyncStore(this.dav, this.cipher);

  final DavClient dav;
  final SyncCipher cipher;
  final _readyCollections = <String>{};

  static List<String> profilePath(String profile) {
    if (!validObjectId(profile)) {
      throw const SyncDataException(
        SyncFailureKind.pairingCode,
        'Invalid sync profile code.',
      );
    }
    return ['sf-v1-$profile'];
  }

  static List<String> keyPath(String profile) => [
    ...profilePath(profile),
    'keys.json',
  ];

  List<String> get _root => profilePath(cipher.profile);
  List<String> get _control => [..._root, 'control.box'];
  List<String> _writer(String writer) {
    if (!validObjectId(writer)) {
      throw const FormatException('Invalid writer identity.');
    }
    return [..._root, 'w-$writer'];
  }

  List<String> _head(String writer) => [..._writer(writer), 'head.box'];
  List<String> _path(String writer, SyncRef ref) => [
    ..._writer(writer),
    ref.shard,
    ref.name,
  ];

  String _headPurpose(String writer) => 'head/$writer';
  String _batchPurpose(String writer, SyncRef ref) =>
      'batch/$writer/${ref.name}';

  Future<void> ensureProfile() => dav.ensureCollection(_root);

  Future<void> writeKeys(JsonObject header) =>
      dav.writeUnique(keyPath(cipher.profile), _encode(header));

  Future<SyncControl> control() async {
    final bytes = await dav.get(_control);
    if (bytes == null) {
      throw const SyncDataException(
        SyncFailureKind.space,
        'Sync profile has not finished initialization.',
      );
    }
    return SyncControl.from(await cipher.open('control', bytes));
  }

  /// Genesis ciphertext is staged by the creator and is immutable across retries.
  Future<void> writeGenesis(Uint8List bytes) =>
      dav.writeUnique(_control, bytes);

  Future<SyncControl> updateControl(
    SyncControl Function(SyncControl) update,
  ) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      final current = await dav.readVersion(_control);
      if (current == null) {
        throw const SyncDataException(
          SyncFailureKind.space,
          'Missing sync control.',
        );
      }
      final existing = SyncControl.from(
        await cipher.open('control', current.bytes),
      );
      final next = update(existing);
      if (syncJson(next.toJson()) == syncJson(existing.toJson())) {
        return existing;
      }
      final ciphertext = await cipher.seal('control', next.toJson());
      if (!await dav.compareAndSet(_control, current.etag, ciphertext)) {
        continue;
      }
      final readBack = await dav.get(_control);
      if (readBack == null) throw const DavIntegrityException();
      if (sameBytes(readBack, ciphertext)) return next;
      final actual = SyncControl.from(await cipher.open('control', readBack));
      if (syncJson(update(actual).toJson()) == syncJson(actual.toJson())) {
        return actual;
      }
      // A winning concurrent writer may have changed unrelated properties.
      // Recompute from its new version on the next iteration.
    }
    throw const DavFailure(412);
  }

  Future<List<BusinessNotice>> readNotices(String writer) async {
    final data = await dav.get([..._writer(writer), 'notices-v1.box']);
    if (data == null) return const [];
    return _decodeNotices(writer, data);
  }

  Future<List<BusinessNotice>> _decodeNotices(
    String writer,
    Uint8List data,
  ) async {
    final value = await cipher.open('notices-v1/$writer', data);
    final rows = value['records'];
    if (value['version'] != 1 || rows is! List || rows.length > 2048) {
      throw const FormatException('Invalid notification history.');
    }
    return [for (final row in rows) BusinessNotice.fromJson(objectValue(row))];
  }

  Future<List<BusinessNotice>> publishNotices(
    String writer,
    List<BusinessNotice> local,
    DateTime now,
  ) async {
    final target = [..._writer(writer), 'notices-v1.box'];
    for (var attempt = 0; attempt < 4; attempt++) {
      final version = await dav.readVersion(target);
      final remote = version == null
          ? const <BusinessNotice>[]
          : await _decodeNotices(writer, version.bytes);
      final combined = retainedNotices([...remote, ...local], now);
      List<Object?> payload(List<BusinessNotice> notices) =>
          notices.map((entry) => entry.toJson()).toList();
      if (syncJson(payload(remote)) == syncJson(payload(combined))) {
        return combined;
      }
      final data = await cipher.seal('notices-v1/$writer', {
        'version': 1,
        'records': payload(combined),
      });
      final changed = version == null
          ? await dav.createIfAbsent(target, data)
          : await dav.compareAndSet(target, version.etag, data);
      if (changed) {
        final stored = await readNotices(writer);
        final safe = retainedNotices([...stored, ...combined], now);
        if (syncJson(payload(stored)) == syncJson(payload(safe))) return safe;
      }
    }
    throw const DavFailure(412);
  }

  Future<SyncHead> head(String writer) async {
    final data = await dav.get(_head(writer));
    return data == null
        ? SyncHead(null, {})
        : SyncHead.from(await cipher.open(_headPurpose(writer), data));
  }

  Future<StagedSyncBatch> sealBatch(
    String writer,
    SyncBatch batch,
    SyncRef? previous,
  ) async {
    if (batch.sequence != (previous?.sequence ?? 0) + 1) {
      throw const FormatException('Missing preceding upload.');
    }
    final id = randomObjectId();
    final reference = SyncRef(batch.sequence, id, '0' * 64);
    final bytes = await cipher.seal(_batchPurpose(writer, reference), {
      'version': 1,
      'previous': previous?.toJson(),
      'batch': batch.toJson(),
    });
    return (
      ref: SyncRef(batch.sequence, id, _digest(bytes)),
      bytes: bytes,
      previous: previous,
    );
  }

  Future<void> putBatch(String writer, StagedSyncBatch batch) async {
    final writerPath = _writer(writer);
    if (!_readyCollections.contains(writer)) {
      await dav.ensureCollection(writerPath);
      _readyCollections.add(writer);
    }
    final shard = '$writer/${batch.ref.shard}';
    if (!_readyCollections.contains(shard)) {
      await dav.ensureCollection([...writerPath, batch.ref.shard]);
      _readyCollections.add(shard);
    }
    await dav.writeUnique(_path(writer, batch.ref), batch.bytes);
  }

  Future<({SyncBatch batch, SyncRef? previous})> loadBatch(
    String device,
    String writer,
    SyncRef ref,
  ) async {
    final bytes = await dav.get(_path(writer, ref));
    if (bytes == null || _digest(bytes) != ref.digest) {
      throw const DavIntegrityException();
    }
    final decoded = await cipher.open(_batchPurpose(writer, ref), bytes);
    requireProtocol(decoded);
    final batch = SyncBatch.fromJson(objectValue(decoded['batch']));
    final previous = SyncRef.from(decoded['previous']);
    if (batch.device != device ||
        batch.sequence != ref.sequence ||
        (previous?.sequence ?? 0) != ref.sequence - 1) {
      throw const FormatException('Batch is linked to the wrong sync history.');
    }
    return (batch: batch, previous: previous);
  }

  Future<List<SyncBatch>> readChain(
    String device,
    String writer,
    SyncRef? from,
    int known, {
    SyncRef? anchor,
  }) async {
    final batches = <SyncBatch>[];
    var current = from;
    while (current != null && current.sequence > known) {
      final entry = await loadBatch(device, writer, current);
      batches.add(entry.batch);
      current = entry.previous;
    }
    if (anchor != null && (anchor.sequence != known || !anchor.same(current))) {
      throw const FormatException(
        'Remote history replaced its existing checkpoint.',
      );
    }
    return batches.reversed.toList(growable: false);
  }

  Future<SyncHead> advance(
    String writer, {
    StagedSyncBatch? batch,
    required Map<String, int> seen,
  }) async {
    final path = _head(writer);
    for (var attempt = 0; attempt < 6; attempt++) {
      final current = await dav.readVersion(path);
      final old = current == null
          ? SyncHead(null, {})
          : SyncHead.from(
              await cipher.open(_headPurpose(writer), current.bytes),
            );
      var tail = old.tail;
      if (batch != null) {
        if (tail?.same(batch.ref) != true) {
          if (!(tail?.same(batch.previous) ?? (batch.previous == null))) {
            throw const FormatException(
              'Conflicting sync writer or missing preceding batch.',
            );
          }
          tail = batch.ref;
        }
      }
      final merged = Map<String, int>.of(old.seen);
      for (final entry in seen.entries) {
        if (entry.value > (merged[entry.key] ?? 0)) {
          merged[entry.key] = entry.value;
        }
      }
      final next = SyncHead(tail, merged);
      if (syncJson(next.toJson()) == syncJson(old.toJson())) return old;
      final ciphertext = await cipher.seal(_headPurpose(writer), next.toJson());
      if (current == null) {
        throw const FormatException('Missing initial writer checkpoint.');
      }
      if (!await dav.compareAndSet(path, current.etag, ciphertext)) continue;
      final bytes = await dav.get(path);
      if (bytes == null) throw const DavIntegrityException();
      if (sameBytes(bytes, ciphertext)) return next;
      final actual = SyncHead.from(
        await cipher.open(_headPurpose(writer), bytes),
      );
      if ((next.tail?.same(actual.tail) ?? (actual.tail == null)) &&
          merged.entries.every(
            (entry) => (actual.seen[entry.key] ?? 0) >= entry.value,
          )) {
        return actual;
      }
    }
    throw const DavFailure(412);
  }

  Future<Uint8List> initialHead(String writer) =>
      cipher.seal(_headPurpose(writer), SyncHead(null, {}).toJson());

  Future<void> ensureInitialHead(String writer, Uint8List initial) async {
    await ensureWriter(writer);
    final bytes = await dav.get(_head(writer));
    if (bytes == null) {
      await dav.writeUnique(_head(writer), initial);
    } else {
      SyncHead.from(await cipher.open(_headPurpose(writer), bytes));
    }
  }

  Future<void> ensureWriter(String writer) async {
    if (_readyCollections.contains(writer)) return;
    await dav.ensureCollection(_writer(writer));
    _readyCollections.add(writer);
  }

  Future<void> rewritePassword(String password) async {
    final path = keyPath(cipher.profile);
    final wrap = await cipher.passwordWrap(password);
    for (var attempt = 0; attempt < 6; attempt++) {
      final version = await dav.readVersion(path);
      if (version == null) {
        throw const SyncDataException(
          SyncFailureKind.space,
          'Missing sync key envelope.',
        );
      }
      final current = readObject(version.bytes);
      requireProtocol(current);
      final next = _encode({...current, 'password': wrap});
      if (!await dav.compareAndSet(path, version.etag, next)) continue;
      final check = await dav.get(path);
      if (check != null && sameBytes(check, next)) return;
    }
    throw const DavFailure(412);
  }
}

bool validObjectId(String id) => RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
bool validDeviceId(String id) =>
    RegExp(r'^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$').hasMatch(id);

void requireProtocol(JsonObject object) {
  if (object['version'] != 1) {
    throw const SyncDataException(
      SyncFailureKind.protocol,
      'Unsupported sync protocol version.',
    );
  }
}

String _digest(List<int> bytes) => sha256.convert(bytes).toString();
Uint8List _encode(JsonObject value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));
