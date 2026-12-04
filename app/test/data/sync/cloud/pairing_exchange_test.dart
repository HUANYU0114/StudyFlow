import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/sync/cloud/pairing_exchange.dart';
import 'package:studyflow/data/sync/cloud/sync_cipher.dart';

void main() {
  test('only the normalized sync space code appears in the pairing QR', () {
    final code = List.filled(8, 'ab12').join();
    final pasted =
        '  ${code.substring(0, 16).toUpperCase()}\r\n${code.substring(16)}  ';
    expect(normalizePairingCode(pasted), code);
    expect(readPairingQr(pairingQr(pasted)), code);
    expect(readPairingQr('https://example.invalid/$code'), isNull);
    expect(readPairingQr('${pairingQr(code)}?extra=1'), isNull);
    expect(() => normalizePairingCode('$code?'), throwsFormatException);
  });

  test('recovery export round trips with its own passphrase', () async {
    final original = encodeBytes(List.generate(32, (index) => index));
    final passphrase = List.filled(4, 'seed').join('-');
    final exported = await encryptRecoveryExport(original, passphrase);
    expect(utf8.decode(exported), isNot(contains(original)));
    expect(await decryptRecoveryExport(exported, passphrase), original);
    await expectLater(
      decryptRecoveryExport(exported, '$passphrase-other'),
      throwsFormatException,
    );
    await expectLater(
      decryptRecoveryExport(List.filled(4097, 0), passphrase),
      throwsFormatException,
    );
  });
}
