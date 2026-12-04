import 'dart:convert';

import 'package:drift/drift.dart';

import 'local_database.dart';

class DeviceNoticeSettings {
  const DeviceNoticeSettings(this.database);
  final StudyFlowDatabase database;

  Future<void> _initialize() => database.customStatement(
    'CREATE TABLE IF NOT EXISTS phase7_device_settings ('
    'key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID',
  );

  Future<Map<String, Object?>> read(String key) async {
    await _initialize();
    final row = await database
        .customSelect(
          'SELECT value FROM phase7_device_settings WHERE key = ?',
          variables: [Variable(key)],
        )
        .getSingleOrNull();
    return row == null
        ? {}
        : (jsonDecode(row.read<String>('value')) as Map)
              .cast<String, Object?>();
  }

  Future<void> write(String key, Map<String, Object?> value) async {
    await _initialize();
    await database.customStatement(
      'INSERT INTO phase7_device_settings VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [key, jsonEncode(value)],
    );
  }
}
