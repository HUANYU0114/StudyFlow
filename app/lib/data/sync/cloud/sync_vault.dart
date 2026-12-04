import 'dart:convert';

import 'package:flutter/services.dart';

import 'sync_cipher.dart';

abstract interface class SyncVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Native Android Keystore and Windows Credential Manager bridge.
class PlatformSyncVault implements SyncVault {
  const PlatformSyncVault();
  static const _channel = MethodChannel('app.studyflow.mobile/sync-storage');

  static String _name(String key) => 'studyflow.sync.v1.$key';

  @override
  Future<String?> read(String key) =>
      _channel.invokeMethod<String>('read', {'key': _name(key)});

  @override
  Future<void> write(String key, String value) =>
      _channel.invokeMethod<void>('write', {'key': _name(key), 'value': value});

  @override
  Future<void> delete(String key) =>
      _channel.invokeMethod<void>('delete', {'key': _name(key)});
}

class DavCredentials {
  const DavCredentials(this.endpoint, this.username, this.password);
  final Uri endpoint;
  final String username;
  final String password;

  Future<void> store(SyncVault vault, String profile) => vault.write(
    'dav.$profile',
    jsonEncode({
      'endpoint': endpoint.toString(),
      'user': username,
      'password': password,
    }),
  );

  static Future<DavCredentials?> load(SyncVault vault, String profile) async {
    final stored = await vault.read('dav.$profile');
    if (stored == null) return null;
    final json = objectValue(jsonDecode(stored));
    return DavCredentials(
      Uri.parse(json['endpoint'] as String),
      json['user'] as String,
      json['password'] as String,
    );
  }
}
