import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'sync_failure.dart';

const _envelopeVersion = 1;

typedef JsonObject = Map<String, Object?>;

class SyncCipher {
  SyncCipher(this.profile, List<int> dataKey)
    : _key = SecretKey(Uint8List.fromList(dataKey)) {
    if (dataKey.length != 32) throw const FormatException('Invalid sync key.');
  }

  final String profile;
  final SecretKey _key;

  Future<Uint8List> seal(String purpose, JsonObject payload) =>
      _seal(_key, '$profile/$purpose', utf8.encode(jsonEncode(payload)));

  Future<JsonObject> open(String purpose, List<int> envelope) async =>
      readObject(await _open(_key, '$profile/$purpose', envelope));

  Future<JsonObject> passwordWrap(String password) async {
    _checkPassword(password);
    final salt = randomBytes(16);
    final key = await _passwordKey(password, salt);
    return {
      'salt': encodeBytes(salt),
      'box': encodeBytes(
        await _seal(
          SecretKey(key),
          '$profile/password-key',
          await _key.extractBytes(),
        ),
      ),
    };
  }

  static Future<SyncCipher> fromPassword(
    String profile,
    JsonObject header,
    String password,
  ) async {
    _checkVersion(header);
    _checkPassword(password);
    final wrapping = objectValue(header['password']);
    final salt = decodeBytes(wrapping['salt'], expected: 16);
    final key = await _passwordKey(password, salt);
    return SyncCipher(
      profile,
      await _open(
        SecretKey(key),
        '$profile/password-key',
        decodeBytes(wrapping['box']),
        credential: true,
      ),
    );
  }

  static Future<SyncCipher> fromRecovery(
    String profile,
    JsonObject header,
    String recovery,
  ) async {
    _checkVersion(header);
    final Uint8List key;
    try {
      key = decodeBytes(recovery, expected: 32);
    } on FormatException {
      throw const SyncDataException(
        SyncFailureKind.password,
        'Invalid recovery key.',
      );
    }
    return SyncCipher(
      profile,
      await _open(
        SecretKey(key),
        '$profile/recovery-key',
        decodeBytes(header['recovery']),
        credential: true,
      ),
    );
  }

  Future<({JsonObject header, String recovery})> setup(String password) async {
    final recovery = randomBytes(32);
    return (
      header: {
        'version': _envelopeVersion,
        'password': await passwordWrap(password),
        'recovery': encodeBytes(
          await _seal(
            SecretKey(recovery),
            '$profile/recovery-key',
            await _key.extractBytes(),
          ),
        ),
      },
      recovery: encodeBytes(recovery),
    );
  }

  Future<String> exportLocalKey() async =>
      encodeBytes(await _key.extractBytes());
}

final _aead = Xchacha20.poly1305Aead();

Future<Uint8List> _seal(
  SecretKey key,
  String purpose,
  List<int> plaintext,
) async {
  final box = await _aead.encrypt(
    plaintext,
    secretKey: key,
    nonce: randomBytes(24),
    aad: utf8.encode(purpose),
  );
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'version': _envelopeVersion,
        'nonce': encodeBytes(box.nonce),
        'body': encodeBytes(box.cipherText),
        'tag': encodeBytes(box.mac.bytes),
      }),
    ),
  );
}

Future<List<int>> _open(
  SecretKey key,
  String purpose,
  List<int> envelope, {
  bool credential = false,
}) async {
  try {
    final value = readObject(envelope);
    _checkVersion(value);
    return await _aead.decrypt(
      SecretBox(
        decodeBytes(value['body']),
        nonce: decodeBytes(value['nonce'], expected: 24),
        mac: Mac(decodeBytes(value['tag'], expected: 16)),
      ),
      secretKey: key,
      aad: utf8.encode(purpose),
    );
  } on SecretBoxAuthenticationError {
    // A failed tag on a key envelope can mean a wrong credential or damage
    // to that envelope. Payload tag failures are classified separately.
    throw SyncDataException(
      credential ? SyncFailureKind.password : SyncFailureKind.integrity,
      'Authentication of encrypted sync data failed.',
    );
  } on SyncDataException {
    rethrow;
  } on FormatException {
    throw const SyncDataException(
      SyncFailureKind.integrity,
      'Malformed encrypted sync data.',
    );
  }
}

void _checkVersion(JsonObject value) {
  if (value['version'] != _envelopeVersion) {
    throw const SyncDataException(
      SyncFailureKind.protocol,
      'Unsupported sync encryption version.',
    );
  }
}

Future<List<int>> _passwordKey(String password, List<int> salt) =>
    Isolate.run(() async {
      final algorithm = Argon2id(
        memory: 65536,
        iterations: 3,
        parallelism: 1,
        hashLength: 32,
      );
      return (await algorithm.deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: salt,
      )).extractBytes();
    });

void _checkPassword(String password) {
  if (password.trim().length < 12 || utf8.encode(password).length > 1024) {
    throw const SyncDataException(
      SyncFailureKind.password,
      'Use a separate sync password of at least 12 characters.',
    );
  }
}

Uint8List randomBytes(int count) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(count, (_) => random.nextInt(256)));
}

String randomObjectId() => randomBytes(
  16,
).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

String encodeBytes(List<int> bytes) => base64Url.encode(bytes);
Uint8List decodeBytes(Object? value, {int? expected}) {
  if (value is! String) {
    throw const FormatException('Invalid encrypted sync data.');
  }
  final decoded = base64Url.decode(value);
  if (expected != null && decoded.length != expected) {
    throw const FormatException('Invalid encrypted sync data size.');
  }
  return decoded;
}

JsonObject readObject(List<int> bytes) =>
    objectValue(jsonDecode(utf8.decode(bytes)));
JsonObject objectValue(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Invalid sync object.');
  }
  return value;
}
