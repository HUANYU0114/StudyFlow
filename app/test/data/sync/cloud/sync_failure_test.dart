import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/cloud_sync_runtime.dart';
import 'package:studyflow/data/sync/cloud/dav_client.dart';
import 'package:studyflow/data/sync/cloud/pairing_exchange.dart';
import 'package:studyflow/data/sync/cloud/sync_cipher.dart';
import 'package:studyflow/data/sync/cloud/sync_failure.dart';

void main() {
  test('sync classifies failures without surfacing exception text', () {
    for (final (error, expected) in [
      (const SocketException('connection refused'), CloudSyncFailure.network),
      (TimeoutException('timeout'), CloudSyncFailure.network),
      (const HandshakeException('certificate error'), CloudSyncFailure.tls),
      (const DavFailure(401), CloudSyncFailure.authentication),
      (const DavFailure(404), CloudSyncFailure.directory),
      (const DavFailure(429), CloudSyncFailure.limited),
      (const DavFailure(503), CloudSyncFailure.limited),
      (const DavIntegrityException(), CloudSyncFailure.integrity),
      (PlatformException(code: 'storage-failed'), CloudSyncFailure.storage),
      (const FormatException('invalid fields'), CloudSyncFailure.protocol),
      (
        const SyncDataException(SyncFailureKind.space, 'space unavailable'),
        CloudSyncFailure.space,
      ),
    ]) {
      expect(CloudSyncFailure.classify(error), expected);
    }
    expect(
      () => normalizePairingCode('invalid-code'),
      throwsA(
        predicate<Object>(
          (error) =>
              CloudSyncFailure.classify(error) == CloudSyncFailure.pairingCode,
        ),
      ),
    );
  });

  test(
    'wrong key credentials and damaged ciphertext have separate categories',
    () async {
      final bytes = List.generate(32, (i) => i);
      final cipher = SyncCipher('synthetic', bytes);
      final sample = List.filled(4, 'seed').join('-');
      final configuration = await cipher.setup(sample);
      await expectLater(
        SyncCipher.fromPassword(
          'synthetic',
          configuration.header,
          '$sample-other',
        ),
        throwsA(
          predicate<Object>(
            (error) =>
                CloudSyncFailure.classify(error) == CloudSyncFailure.password,
          ),
        ),
      );
      final ciphertext = await cipher.seal('control', {'test': true});
      final differentKey = SyncCipher('synthetic', bytes.reversed.toList());
      await expectLater(
        differentKey.open('control', ciphertext),
        throwsA(
          predicate<Object>(
            (error) =>
                CloudSyncFailure.classify(error) == CloudSyncFailure.integrity,
          ),
        ),
      );
      await expectLater(
        cipher.open('control', ciphertext.sublist(0, 6)),
        throwsA(
          predicate<Object>(
            (error) =>
                CloudSyncFailure.classify(error) == CloudSyncFailure.integrity,
          ),
        ),
      );
    },
  );
}
