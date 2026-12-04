import 'dart:convert';
import 'dart:typed_data';

import 'sync_cipher.dart';
import 'sync_failure.dart';

const _qrPrefix = 'studyflow-pair:v1:';
const _recoveryFormat = 'studyflow-recovery-v1';

String normalizePairingCode(String input) {
  final code = input.replaceAll(RegExp(r'\s+'), '').toLowerCase();
  if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(code)) {
    throw const SyncDataException(
      SyncFailureKind.pairingCode,
      'Invalid sync profile code.',
    );
  }
  return code;
}

String pairingQr(String code) => '$_qrPrefix${normalizePairingCode(code)}';

String? readPairingQr(String value) {
  if (!value.startsWith(_qrPrefix)) return null;
  final code = value.substring(_qrPrefix.length);
  return RegExp(r'^[0-9a-f]{32}$').hasMatch(code) ? code : null;
}

Future<Uint8List> encryptRecoveryExport(
  String recovery,
  String password,
) async {
  final cipher = SyncCipher(
    _recoveryFormat,
    decodeBytes(recovery, expected: 32),
  );
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'type': _recoveryFormat,
        'version': 1,
        'password': await cipher.passwordWrap(password),
      }),
    ),
  );
}

Future<String> decryptRecoveryExport(List<int> data, String password) async {
  if (data.isEmpty || data.length > 4096) {
    throw const FormatException('Invalid recovery export size.');
  }
  final file = readObject(data);
  if (file['type'] != _recoveryFormat) {
    throw const FormatException('Invalid recovery export type.');
  }
  final cipher = await SyncCipher.fromPassword(_recoveryFormat, file, password);
  return cipher.exportLocalKey();
}
