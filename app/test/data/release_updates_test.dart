import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/release_updates.dart';
import 'package:studyflow/data/device_notice_settings.dart';
import 'package:studyflow/data/local_database.dart';

const _repo = 'https://github.com/HUANYU0114/StudyFlow/releases';

Map<String, Object?> _release(
  String tag, {
  bool draft = false,
  bool prerelease = false,
  List<String> downloads = const [],
}) => {
  'tag_name': tag,
  'html_url': '$_repo/tag/$tag',
  'body': '修订说明',
  'draft': draft,
  'prerelease': prerelease,
  'assets': [
    for (final name in downloads)
      {
        'name': name,
        'state': 'uploaded',
        'browser_download_url': '$_repo/download/$tag/$name',
      },
  ],
};

void main() {
  test('formal downloads support encoded build numbers on both platforms', () {
    const names = [
      'StudyFlow-Android-arm64-0.10.0+10001.apk',
      'StudyFlow-Windows-x64-0.10.0+10001-Setup.exe',
      'SHA256SUMS.txt',
    ];
    final entry = _release('v0.10.0', downloads: names);
    for (final asset in entry['assets'] as List) {
      asset['browser_download_url'] = (asset['browser_download_url'] as String)
          .replaceAll('+', '%2B');
    }
    for (final platform in [ReleasePlatform.android, ReleasePlatform.windows]) {
      final result = latestPublicRelease([
        entry,
        _release('v0.9.0'),
      ], platform)!;
      expect(result.version.toString(), '0.10.0');
      expect(
        result.download!.pathSegments.last,
        names[platform == ReleasePlatform.android ? 0 : 1],
      );
    }
  });

  test('chooses by SemVer and selects formal platform assets', () {
    final payload = [
      _release('v0.9.9'),
      _release('v9.0.0-rc.1', prerelease: true),
      _release('v8.0.0', draft: true),
      _release('v7.0.0', downloads: ['StudyFlow-Android-QA-R2.apk']),
      _release('v6.0.0+QA.3'),
      _release(
        'v0.9.10+9010',
        downloads: [
          'StudyFlow-Android-ARM64-QA.apk',
          'StudyFlow-Android-ARM64.apk',
          'StudyFlow-Windows-x64.zip',
          'StudyFlow-Windows-x64-Setup.exe',
        ],
      ),
    ];
    final android = latestPublicRelease(payload, ReleasePlatform.android)!;
    final windows = latestPublicRelease(payload, ReleasePlatform.windows)!;
    expect(android.version.toString(), '0.9.10');
    expect(android.download!.pathSegments.last, 'StudyFlow-Android-ARM64.apk');
    expect(
      windows.download!.pathSegments.last,
      'StudyFlow-Windows-x64-Setup.exe',
    );
    expect(windows.page.pathSegments.last, 'v0.9.10+9010');
    expect(windows.notes, '修订说明');
  });

  test(
    'updated version and request clock survive restart and failure',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DeviceNoticeSettings(db);
      final pending = Completer<Object?>();
      var now = DateTime(2026, 12, 11, 20);
      var requests = 0;
      final runtime = ReleaseUpdates(
        store,
        platform: ReleasePlatform.android,
        clock: () => now,
        fetch: () {
          requests++;
          return pending.future;
        },
      );
      final automatic = runtime.check();
      final manual = runtime.check(manual: true);
      pending.complete([_release('v0.10.1')]);
      await Future.wait([automatic, manual]);
      expect(requests, 1);
      final update = runtime.state.update!;
      expect(await runtime.claimAnnouncement(update), true);
      expect(await runtime.claimAnnouncement(update), false);
      runtime.dispose();

      final next = ReleaseUpdates(
        store,
        platform: ReleasePlatform.android,
        clock: () => now,
        fetch: () async {
          requests++;
          throw const SocketException('offline');
        },
      );
      addTearDown(next.dispose);
      await next.check();
      expect(requests, 1);
      expect(await next.claimAnnouncement(next.state.update!), false);
      expect(next.state.update?.notes, '修订说明');
      now = now.add(const Duration(hours: 24));
      await next.check();
      expect(next.state.error, ReleaseCheckError.unavailable);
      expect(next.state.checkedAt, now);
      expect(next.state.update?.version, update.version);
      await next.check();
      expect(requests, 2);
    },
  );

  test(
    'a matching formal version with different build metadata needs no update',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final runtime = ReleaseUpdates(
        DeviceNoticeSettings(db),
        platform: ReleasePlatform.windows,
        fetch: () async => [
          _release('v${currentRelease.split('+').first}+another'),
        ],
      );
      addTearDown(runtime.dispose);
      await runtime.check(manual: true);
      expect(runtime.state.latest, isNotNull);
      expect(runtime.state.latest!.download, isNull);
      expect(runtime.state.update, isNull);
    },
  );
}
