import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../local_database.dart';
import '../local_repositories.dart';
import 'sync_model.dart';
import 'sync_rows.dart';

typedef BackupImpact = ({
  int create,
  int replace,
  int unchanged,
  String fingerprint,
});

class BusinessBackup {
  const BusinessBackup(this.database, this.supportDirectory);

  final StudyFlowDatabase database;
  final Future<String> Function() supportDirectory;

  static const maximumBytes = 24 * 1024 * 1024;
  static const _format = 'studyflow-business-backup';

  Future<Directory> _directory() async =>
      Directory(path.join(await supportDirectory(), 'business-backups'));

  Future<List<File>> history() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final files = await directory
        .list(followLinks: false)
        .where((entry) => entry is File && entry.path.endsWith('.sfbak'))
        .cast<File>()
        .toList();
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  Future<Uint8List> snapshot() => database.transaction(() async {
    final rows = await _rows();
    return _encode(rows);
  });

  Future<List<SyncChange>> read(File file) async {
    if (await file.length() > maximumBytes) {
      throw const FormatException('备份文件超出大小限制。');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > maximumBytes) throw const FormatException('备份文件过大。');
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map || value['format'] != _format || value['version'] != 1) {
      throw const FormatException('不支持的学序业务备份格式。');
    }
    final seen = <String>{};
    return [
      for (final row in value['records'] as List)
        _validatedRow(
          SyncChange.fromJson(Map<String, Object?>.from(row as Map)),
          seen,
        ),
    ];
  }

  Future<File> record(Uint8List bytes, {bool beforeRestore = false}) async {
    final directory = await _directory();
    await directory.create(recursive: true);
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    final label = beforeRestore ? 'before-restore' : 'manual';
    final file = File(path.join(directory.path, '$stamp-$label.sfbak'));
    final staging = File('${file.path}.tmp');
    await staging.create(exclusive: true);
    try {
      await staging.writeAsBytes(bytes, flush: true);
      return await staging.rename(file.path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<BackupImpact> preview(List<SyncChange> incoming) =>
      database.transaction(() async {
        final rows = await _rows();
        final prior = {
          for (final row in rows.read(_empty)) row.key: row.record,
        };
        var create = 0, replace = 0, unchanged = 0;
        for (final change in incoming) {
          final existing = prior[change.key];
          if (existing == null) {
            if (change.deleted) {
              unchanged++;
            } else {
              create++;
            }
          } else if (_same(change, existing)) {
            unchanged++;
          } else {
            replace++;
          }
        }
        final fingerprint = sha256
            .convert(
              utf8.encode(
                syncJson([
                  for (final change in incoming)
                    [
                      change.toJson(),
                      prior[change.key]?.deleted,
                      prior[change.key]?.fields,
                    ],
                ]),
              ),
            )
            .toString();
        return (
          create: create,
          replace: replace,
          unchanged: unchanged,
          fingerprint: fingerprint,
        );
      });

  Future<int> restore(
    List<SyncChange> incoming, {
    required BackupImpact approved,
  }) => database.transaction(() async {
    if (await preview(incoming) != approved) {
      throw const FormatException('本机资料已变化，请重新预览后再恢复。');
    }
    if (approved.create + approved.replace == 0) return 0;
    final rows = await _rows();
    final prior = {for (final row in rows.read(_empty)) row.key: row.record};
    final saved = <String, AcademicRow>{
      for (final row in rows.academic) row.id: row,
    };
    final items = <String, ItemRow>{for (final row in rows.items) row.id: row};
    final changes = incoming.where((change) {
      final current = prior[change.key];
      return current == null ? !change.deleted : !_same(change, current);
    }).toList()..sort((a, b) => _order(a.kind).compareTo(_order(b.kind)));
    await record(_encode(rows), beforeRestore: true);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final change in changes) {
      final record = (
        kind: change.kind,
        deleted: change.deleted,
        fields: change.fields,
      );
      if (isSyncItem(change.kind)) {
        final old = items[rows.itemIds[change.key]];
        final row = rows.itemRow(change.key, record, now, old);
        if (old == null && items.containsKey(row.id)) {
          throw const FormatException('备份事项与现有记录冲突。');
        }
        localItemFromRow(row).validate();
        await database
            .into(database.localItems)
            .insertOnConflictUpdate(row.toCompanion(false));
        items[row.id] = row;
      } else {
        final old = saved[rows.academicIds[change.key]];
        final row = rows.academicRow(change.key, record, now, old, saved);
        if (old == null && saved.containsKey(row.id)) {
          throw const FormatException('备份学业记录与现有资料冲突。');
        }
        await database
            .into(database.academicRecords)
            .insertOnConflictUpdate(row.toCompanion(false));
        saved[row.id] = row;
      }
    }
    return changes.length;
  });

  static int _order(String kind) => switch (kind) {
    'year' => 0,
    'term' => 1,
    'course' => 2,
    'adjustment' || 'courseOverlay' => 4,
    _ => 3,
  };

  static SyncChange _validatedRow(SyncChange row, Set<String> seen) {
    if (!seen.add(row.key)) throw const FormatException('备份包含重复记录。');
    validateSyncChange(row);
    return row;
  }

  static final _empty = SyncProjection(const [], '');

  Future<SyncRows> _rows() async => SyncRows(
    await database.select(database.academicRecords).get(),
    await database.select(database.localItems).get(),
  );

  static bool _same(SyncChange change, SyncRecord row) =>
      change.kind == row.kind &&
      change.deleted == row.deleted &&
      syncJson(change.fields) == syncJson(row.fields);

  static Uint8List _encode(SyncRows rows) => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': _format,
        'version': 1,
        'records': [
          for (final row in rows.read(_empty))
            SyncChange(
              row.key,
              row.record.kind,
              row.record.deleted,
              row.record.fields,
            ).toJson(),
        ],
      }),
    ),
  );
}
