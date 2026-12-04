import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as path;

import '../../local_database.dart';
import '../local_sync.dart';
import '../sync_model.dart';
import '../sync_rows.dart';
import 'sync_cipher.dart';
import 'webdav_sync_store.dart';

typedef CloudBinding = ({String profile, String writer});

class ReplacementImpact {
  ReplacementImpact._(this._fingerprint, Map<String, int> affected)
    : affected = Map.unmodifiable(affected);

  final String _fingerprint;
  final Map<String, int> affected;
}

class CloudLocalStore {
  CloudLocalStore(this.core);

  final LocalSync core;
  StudyFlowDatabase get _db => core.database;

  Future<CloudBinding?> binding() async {
    final current = await _db
        .customSelect(
          'SELECT profile, writer FROM sync_cloud_binding WHERE id = 1',
        )
        .getSingleOrNull();
    return current == null
        ? null
        : (
            profile: current.read<String>('profile'),
            writer: current.read<String>('writer'),
          );
  }

  Future<void> requireBinding(CloudBinding expected) async {
    if (await binding() != expected) {
      throw StateError(
        'This device is not linked to the requested sync profile.',
      );
    }
  }

  Future<void> bind(CloudBinding requested, String primary) =>
      _db.transaction(() => _bind(requested, primary));

  Future<void> _bind(CloudBinding requested, String primary) async {
    final current = await binding();
    if (current != null) {
      if (current != requested) {
        throw StateError('Detach the existing sync profile first.');
      }
      return;
    }
    await _archiveLog();
    await core.configurePrimary(primary);
    await _db.customStatement(
      'INSERT INTO sync_cloud_binding (id, profile, writer) VALUES (1, ?, ?)',
      [requested.profile, requested.writer],
    );
  }

  Future<void> detach(CloudBinding current) => _db.transaction(() async {
    await requireBinding(current);
    await _archiveLog();
    await _db.customStatement('DELETE FROM sync_cloud_binding WHERE id = 1');
    await _db.customStatement('DELETE FROM sync_identity WHERE id = 1');
  });

  Future<void> _archiveLog() async {
    await _db.customStatement(
      'INSERT INTO sync_archived_batches SELECT ?, device, sequence, body FROM sync_batches',
      [randomObjectId()],
    );
    await _db.customStatement('DELETE FROM sync_batches');
    await _db.customStatement(
      'UPDATE sync_identity SET primary_device = NULL WHERE id = 1',
    );
  }

  Future<ReplacementImpact> previewReplacement() =>
      _db.transaction(() async => _impact(await _rows()));

  Future<SyncReceipt> replace({
    required CloudBinding requested,
    required String primary,
    required ReplacementImpact approved,
    required String backupPath,
    required bool confirmed,
    required List<SyncBatch> snapshot,
    required String source,
    required SyncRef? seed,
  }) async {
    if (!confirmed) {
      throw StateError('Local replacement requires confirmation.');
    }
    if (!path.isAbsolute(backupPath) ||
        Uri.file(backupPath, windows: Platform.isWindows).host.isNotEmpty ||
        await FileSystemEntity.type(backupPath) !=
            FileSystemEntityType.notFound) {
      throw const FormatException(
        'Choose an absolute path for a new local backup file.',
      );
    }
    if (await binding() != null) {
      throw StateError('Detach the existing sync profile first.');
    }
    // VACUUM INTO copies a consistent SQLite image and must run outside a transaction.
    await _db.customStatement('VACUUM INTO ?', [backupPath]);
    return _db.transaction(() async {
      final rows = await _rows();
      if (_impact(rows)._fingerprint != approved._fingerprint ||
          await binding() != null) {
        throw StateError('Local data changed after the replacement preview.');
      }
      await _bind(requested, primary);
      if (_db.schemaVersion >= 9) await _db.delete(_db.businessNotices).go();
      for (final row in rows.items) {
        if (rows.itemKeys.containsKey(row.id)) {
          await (_db.delete(
            _db.localItems,
          )..where((item) => item.id.equals(row.id))).go();
        }
      }
      for (final row in rows.academic) {
        if (!rows.academicKeys.containsKey(row.id)) continue;
        if (row.kind.name == 'preferences' && row.deletedAt == null) {
          final deviceFields = objectValue(jsonDecode(row.payload))
            ..removeWhere(
              (key, _) => const {
                'referenceCampus',
                'defaultCourseCampus',
                'friendshipSummer',
                'campuses',
              }.contains(key),
            );
          await (_db.update(
            _db.academicRecords,
          )..where((item) => item.id.equals(row.id))).write(
            AcademicRecordsCompanion(payload: Value(jsonEncode(deviceFields))),
          );
        } else {
          await (_db.delete(
            _db.academicRecords,
          )..where((item) => item.id.equals(row.id))).go();
        }
      }
      final receipt = await core.apply(snapshot);
      if (receipt.deferred.isNotEmpty) {
        throw const FormatException('Incomplete initial sync snapshot.');
      }
      if (seed != null) await rememberAnchor(requested.profile, source, seed);
      return receipt;
    });
  }

  Future<StagedSyncBatch> stage(
    CloudBinding binding,
    StagedSyncBatch candidate,
  ) => _db.transaction(() async {
    await requireBinding(binding);
    await _db.customStatement(
      'INSERT INTO sync_cloud_outbox VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(profile, writer, sequence) DO NOTHING',
      [
        binding.profile,
        binding.writer,
        candidate.ref.sequence,
        jsonEncode(candidate.ref.toJson()),
        candidate.previous == null
            ? null
            : jsonEncode(candidate.previous!.toJson()),
        candidate.bytes,
      ],
    );
    final selected = await _db
        .customSelect(
          'SELECT reference, previous, ciphertext FROM sync_cloud_outbox '
          'WHERE profile = ? AND writer = ? AND sequence = ?',
          variables: [
            Variable(binding.profile),
            Variable(binding.writer),
            Variable(candidate.ref.sequence),
          ],
        )
        .getSingle();
    final previous = selected.readNullable<String>('previous');
    final output = (
      ref: SyncRef.from(jsonDecode(selected.read<String>('reference')))!,
      previous: previous == null ? null : SyncRef.from(jsonDecode(previous)),
      bytes: selected.read<Uint8List>('ciphertext'),
    );
    if (output.ref.sequence != candidate.ref.sequence ||
        !(output.previous?.same(candidate.previous) ??
            (candidate.previous == null))) {
      throw const FormatException(
        'Local upload has a different preceding batch.',
      );
    }
    return output;
  });

  Future<SyncRef?> anchor(String profile, String device) async {
    final row = await _db
        .customSelect(
          'SELECT reference FROM sync_cloud_seen WHERE profile = ? AND device = ?',
          variables: [Variable(profile), Variable(device)],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : SyncRef.from(jsonDecode(row.read<String>('reference')));
  }

  Future<void> rememberAnchor(
    String profile,
    String device,
    SyncRef ref,
  ) => _db.customStatement(
    'INSERT INTO sync_cloud_seen VALUES (?, ?, ?) '
    'ON CONFLICT(profile, device) DO UPDATE SET reference = excluded.reference',
    [profile, device, jsonEncode(ref.toJson())],
  );

  Future<SyncRows> _rows() async => SyncRows(
    await _db.select(_db.academicRecords).get(),
    await _db.select(_db.localItems).get(),
  );

  ReplacementImpact _impact(SyncRows rows) {
    final affected = <String, int>{};
    final versions = <List<Object?>>[];
    for (final row in rows.items.where(
      (row) => rows.itemKeys.containsKey(row.id),
    )) {
      if (row.deletedAtUtcMs == null) {
        affected.update(row.kind.name, (count) => count + 1, ifAbsent: () => 1);
      }
      versions.add([
        'item',
        row.id,
        row.revision,
        row.deletedAtUtcMs,
        row.toString(),
      ]);
    }
    for (final row in rows.academic.where(
      (row) => rows.academicKeys.containsKey(row.id),
    )) {
      if (row.deletedAt == null) {
        affected.update(row.kind.name, (count) => count + 1, ifAbsent: () => 1);
      }
      versions.add([
        'academic',
        row.id,
        row.revision,
        row.deletedAt,
        row.toString(),
      ]);
    }
    versions.sort(
      (a, b) =>
          syncJson(a.take(2).toList()).compareTo(syncJson(b.take(2).toList())),
    );
    return ReplacementImpact._(
      sha256.convert(utf8.encode(syncJson(versions))).toString(),
      affected,
    );
  }
}
