import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/cloud_sync_runtime.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/cloud/dav_client.dart';
import 'package:studyflow/data/sync/cloud/sync_cipher.dart';
import 'package:studyflow/data/sync/cloud/sync_pairing.dart';
import 'package:studyflow/data/sync/cloud/sync_scheduler.dart';
import 'package:studyflow/data/sync/cloud/sync_vault.dart';
import 'package:studyflow/data/sync/cloud/webdav_sync_store.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/appearance.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/business_notice.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/learning/prediction_plan.dart';
import 'package:studyflow/domain/local_item.dart';

const _password = 'synthetic distinct password';
const _secondPassword = 'synthetic replacement password';

void main() {
  late _Dav server;
  late _Device phone;
  late _Device desktop;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() async {
    server = await _Dav.start();
    addTearDown(() => server.server.close(force: true));
    phone = _device(server);
    desktop = _device(server);
  });

  test(
    'independent DAV credentials survive a rejected peer and retry',
    () async {
      final endpoint = Uri.parse(
        'http://127.0.0.1:${server.server.port}/private/',
      );
      final pcVault = _Vault();
      final phoneVault = _Vault();
      server.allowedAccounts = {'synthetic:safe', 'phone-qa:old-phone'};
      final profile = await desktop.pair.create(
        password: _password,
        role: SyncDeviceRole.computer,
      );
      final pc = (await desktop.pair.resume())!;
      await DavCredentials(
        endpoint,
        'synthetic',
        'safe',
      ).store(pcVault, profile.code);
      await DavCredentials(
        endpoint,
        'phone-qa',
        'old-phone',
      ).store(phoneVault, profile.code);
      final oldClient = _clientFrom(
        (await DavCredentials.load(phoneVault, profile.code))!,
      );
      addTearDown(oldClient.close);
      final pairing = SyncPairing(phone.core, phoneVault, oldClient);
      final peer = await pairing.join(
        profile: profile.code,
        role: SyncDeviceRole.phone,
        recoveryKey: profile.recoveryKey,
      );
      final phoneId = peer.device;
      await phone.add('qa-phone-outbox');
      await desktop.add('qa-pc-timeline');
      server.allowedAccounts = {'synthetic:safe', 'phone-qa:new-phone'};
      await pc.sync();
      await expectLater(
        peer.sync(),
        throwsA(
          isA<DavFailure>().having((failure) => failure.status, 'status', 401),
        ),
      );
      expect(await phone.ids(), ['qa-phone-outbox']);
      expect(await desktop.ids(), ['qa-pc-timeline']);

      await DavCredentials(
        endpoint,
        'phone-qa',
        'new-phone',
      ).store(phoneVault, profile.code);
      expect(
        (await DavCredentials.load(pcVault, profile.code))!.password,
        'safe',
      );
      final newClient = _clientFrom(
        (await DavCredentials.load(phoneVault, profile.code))!,
      );
      addTearDown(newClient.close);
      final recovered = (await SyncPairing(
        phone.core,
        phoneVault,
        newClient,
      ).resume())!;
      expect(recovered.device, phoneId);
      await recovered.sync();
      await pc.sync();
      expect(
        await phone.ids(),
        unorderedEquals(['qa-phone-outbox', 'qa-pc-timeline']),
      );
      expect(
        await desktop.ids(),
        unorderedEquals(['qa-phone-outbox', 'qa-pc-timeline']),
      );
    },
  );

  test(
    'encrypted notification history and read state converge without business changes',
    () async {
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final owner = (await phone.pair.resume())!;
      final peer = await desktop.pair.join(
        profile: profile.code,
        role: SyncDeviceRole.computer,
        recoveryKey: profile.recoveryKey,
      );
      final now = DateTime.now();
      final phoneNotices = NoticeRepository(phone.core.database);
      final windowsNotices = NoticeRepository(desktop.core.database);
      final notice = BusinessNotice.event(
        kind: NoticeKind.grades,
        type: 'result',
        identity: 'synthetic-grade',
        change: 1,
        title: '有成绩待查收',
        now: now,
      );
      await phoneNotices.merge([notice], now);
      await windowsNotices.merge([notice], now);
      await owner.sync();
      await peer.sync();
      final remoteObjects = server.objects.entries.where(
        (entry) => entry.key.endsWith('notices-v1.box'),
      );
      expect(remoteObjects, isNotEmpty);
      expect(
        remoteObjects.map((entry) => utf8.decode(entry.value)),
        everyElement(isNot(contains(notice.title))),
      );
      expect((await windowsNotices.list(now)).single.id, notice.id);
      await windowsNotices.markRead(notice.id);
      await peer.sync();
      await owner.sync();
      expect((await phoneNotices.list(now)).single.read, isTrue);
      expect(await phone.ids(), isEmpty);
    },
  );

  test('connection check reads the configured private collection', () async {
    await phone.dav.testConnection();
    final missing = DavClient(
      Uri.parse('http://127.0.0.1:${server.server.port}/private/missing/'),
      'fixture',
      'fixture',
      allowLoopbackHttp: true,
    );
    addTearDown(missing.close);
    await expectLater(
      missing.testConnection(),
      throwsA(isA<DavFailure>().having((error) => error.status, 'status', 404)),
    );
    expect(server.putCounts, isEmpty);
  });

  test(
    'daily runtime tracks business writes and respects persisted pause',
    () async {
      final core = phone.pair.local.core;
      final vault = phone.pair.vault;
      final endpoint = Uri.parse(
        'http://127.0.0.1:${server.server.port}/private/',
      );
      var connections = 0;
      final runtime = CloudSyncRuntime(
        core,
        vault,
        connect: (credentials) {
          connections++;
          return DavClient(
            credentials.endpoint,
            credentials.username,
            credentials.password,
            allowLoopbackHttp: true,
          );
        },
      );
      addTearDown(runtime.dispose);
      await runtime.open();
      expect(connections, 0);
      final created = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      await DavCredentials(
        endpoint,
        'fixture',
        'fixture',
      ).store(vault, created.code);
      await runtime.open();
      expect(connections, 1);
      expect(runtime.pending, isFalse);
      final changed = Completer<void>();
      void completeOnWrite() {
        if (!changed.isCompleted && runtime.pending == true) changed.complete();
      }

      runtime.addListener(completeOnWrite);
      await phone.add('runtime-item');
      await changed.future.timeout(const Duration(seconds: 5));
      runtime.removeListener(completeOnWrite);
      expect(runtime.pending, isTrue);
      await runtime.setPaused(true);
      runtime.trigger(SyncTrigger.manual);
      expect(runtime.paused, isTrue);
      expect(await runtime.session!.paused(), isTrue);
      final synced = Completer<void>();
      void completeOnSync() {
        if (!synced.isCompleted &&
            runtime.lastSuccess != null &&
            runtime.state == SyncRunState.idle) {
          synced.complete();
        }
      }

      runtime.addListener(completeOnSync);
      await runtime.setPaused(false);
      await synced.future.timeout(const Duration(seconds: 5));
      runtime.removeListener(completeOnSync);
      expect(runtime.pending, isFalse);
      expect(runtime.control!.primary, runtime.session!.device);
      expect(runtime.conflictCount, 0);
      expect(await vault.read('lastsync.${created.code}'), isNotNull);
    },
  );

  test(
    'background jobs share foreground execution and honor restored backoff',
    () async {
      final running = Completer<void>();
      final started = Completer<void>();
      var attempts = 0;
      final scheduler = SyncScheduler(
        foregroundOnly: true,
        remainingBackoff: const Duration(milliseconds: 150),
        run: () async {
          attempts++;
          if (!started.isCompleted) started.complete();
          await running.future;
        },
      );
      addTearDown(scheduler.close);
      scheduler.trigger(SyncTrigger.educationImport);
      await scheduler.runBackground();
      expect(attempts, 0);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(attempts, 0);
      final first = scheduler.runBackground();
      await started.future;
      final concurrent = scheduler.runBackground();
      scheduler.trigger(SyncTrigger.manual);
      running.complete();
      await Future.wait([first, concurrent]);
      expect(attempts, 1);
    },
  );

  test(
    'WebDAV ignores create precondition, uses raw ETag, checks actual bytes',
    () async {
      final dav = phone.dav;
      await dav.ensureCollection(['scope']);
      await dav.ensureCollection(['scope']);
      final path = ['scope', 'item.bin'];
      final first = Uint8List.fromList([1, 2]);
      await dav.writeUnique(path, first);
      final version = (await dav.readVersion(path))!;
      expect(version.etag, startsWith('bare'));
      final second = Uint8List.fromList([2, 1]);
      expect(await dav.compareAndSet(path, version.etag, second), isTrue);
      expect(await dav.compareAndSet(path, version.etag, first), isFalse);
      expect(await dav.get(path), second);
      expect(server.ifNoneMatch, isEmpty);

      server.corruptNext = 'bad.bin';
      await expectLater(
        dav.writeUnique(['scope', 'bad.bin'], first),
        throwsA(isA<DavIntegrityException>()),
      );
      expect(server.putCounts['/private/scope/bad.bin'], 1);
    },
  );

  test(
    'profile envelopes reject wrong password, corruption, relocation and new versions',
    () async {
      final cipher = SyncCipher(randomObjectId(), randomBytes(32));
      final setup = await cipher.setup(_password);
      final bytes = await cipher.seal('body', {'name': 'synthetic value'});
      expect(utf8.decode(bytes), isNot(contains('synthetic value')));
      final unlocked = await SyncCipher.fromPassword(
        cipher.profile,
        setup.header,
        _password,
      );
      expect(await unlocked.open('body', bytes), {'name': 'synthetic value'});
      await expectLater(
        SyncCipher.fromPassword(cipher.profile, setup.header, _secondPassword),
        throwsFormatException,
      );
      final recovered = await SyncCipher.fromRecovery(
        cipher.profile,
        setup.header,
        setup.recovery,
      );
      final damaged = readObject(bytes);
      final tag = decodeBytes(damaged['tag']);
      tag[0] ^= 1;
      damaged['tag'] = encodeBytes(tag);
      await expectLater(
        recovered.open('body', utf8.encode(jsonEncode(damaged))),
        throwsFormatException,
      );
      await expectLater(
        recovered.open('different-path', bytes),
        throwsFormatException,
      );
      await expectLater(
        recovered.open(
          'body',
          utf8.encode(jsonEncode({...damaged, 'version': 99})),
        ),
        throwsFormatException,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'simultaneous initialization allocates independent profiles',
    () async {
      final results = await Future.wait([
        phone.pair.create(password: _password, role: SyncDeviceRole.phone),
        desktop.pair.create(password: _password, role: SyncDeviceRole.computer),
      ]);
      expect(results[0].code, isNot(results[1].code));
      final a = await phone.pair.resume();
      final b = await desktop.pair.resume();
      expect((await a!.remote.control()).members.keys, [a.device]);
      expect((await b!.remote.control()).members.keys, [b.device]);
      expect(server.ifNoneMatch, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'safe merge, joined writers, primary CAS conflict, pause and removal',
    () async {
      await phone.add('phone');
      await desktop.add('desktop');
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final phones = (await phone.pair.resume())!;
      final peer = await desktop.pair.join(
        profile: profile.code,
        role: SyncDeviceRole.computer,
        recoveryKey: profile.recoveryKey,
      );
      expect(await peer.offlineRecoveryKey(), profile.recoveryKey);
      await phones.renameDevice(peer.device, '合成电脑');
      expect((await peer.readDevices()).members[peer.device]?.name, '合成电脑');
      await phones.sync();
      expect(await phone.ids(), ['desktop', 'phone']);
      expect(await desktop.ids(), ['desktop', 'phone']);

      await phone.edit('phone', 'Phone edit');
      await desktop.edit('phone', 'Desktop edit');
      await Future.wait([phone.core.checkpoint(), desktop.core.checkpoint()]);
      await phones.sync();
      await peer.sync();
      await phones.sync();
      expect(await phone.title('phone'), 'Phone edit');
      server.failCasPath = 'control.box';
      await phones.setPrimary(peer.device);
      await peer.sync();
      expect(await desktop.title('phone'), 'Desktop edit');
      expect(await phone.title('phone'), 'Desktop edit');
      expect(server.casFailures, 1);
      final conflict = (await phone.core.conflicts()).single;
      await phone.core.resolveConflict(
        conflict,
        conflict.alternatives.singleWhere(
          (version) => version.value == 'Phone edit',
        ),
      );
      await phones.sync();
      await peer.sync();
      expect(await desktop.title('phone'), 'Phone edit');
      expect(await desktop.core.conflicts(), isEmpty);

      await peer.pause();
      await desktop.add('offline');
      await expectLater(peer.sync(), throwsStateError);
      await peer.unpause();
      await peer.sync();
      await phones.sync();
      expect(await phone.ids(), contains('offline'));

      await phones.removeDevice(peer.device, newPrimary: phones.device);
      final removed = phones.lastControl!.members[peer.device]!;
      expect(removed.removed, isTrue);
      expect(removed.name, '合成电脑');
      await expectLater(peer.sync(), throwsFormatException);
      await desktop.pair.detachLocal();
      expect(await desktop.ids(), ['desktop', 'offline', 'phone']);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'lost PUT response preserves outbox and a late device can replay history',
    () async {
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final session = (await phone.pair.resume())!;
      await phone.add('first');
      server.loseBatchResponse = true;
      await expectLater(
        session.sync(),
        throwsA(anyOf(isA<HttpException>(), isA<SocketException>())),
      );
      final paths = server.objects.keys
          .where((path) => path.contains('/b-'))
          .toList();
      expect(paths, hasLength(1));
      final first = paths.single;
      final bytes = Uint8List.fromList(server.objects[first]!);
      final resumed = (await phone.pair.resume())!;
      await resumed.sync();
      expect(server.putCounts[first], 1);
      expect(server.objects[first], bytes);
      for (var i = 0; i < 5; i++) {
        await phone.add('later-$i');
        await resumed.sync();
      }
      await desktop.pair.join(
        profile: profile.code,
        role: SyncDeviceRole.computer,
        recoveryKey: profile.recoveryKey,
      );
      expect(await desktop.ids(), await phone.ids());
      expect(await desktop.core.checkpoint(), {session.device: 6});
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'missing and corrupt batch prevent application until bytes are restored',
    () async {
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final session = (await phone.pair.resume())!;
      final peer = await desktop.pair.join(
        profile: profile.code,
        role: SyncDeviceRole.computer,
        recoveryKey: profile.recoveryKey,
      );
      await phone.add('one');
      await session.sync();
      await phone.add('two');
      await session.sync();
      final first = server.objects.keys.singleWhere(
        (path) => path.contains('/b-1-'),
      );
      final original = server.objects.remove(first)!;
      await expectLater(peer.sync(), throwsA(isA<DavIntegrityException>()));
      expect(await desktop.ids(), isEmpty);
      server.objects[first] = Uint8List.fromList(original)..[0] ^= 1;
      await expectLater(peer.sync(), throwsA(isA<DavIntegrityException>()));
      expect(await desktop.ids(), isEmpty);
      server.objects[first] = original;
      expect((await peer.sync()).applied, 2);
      expect((await peer.sync()).applied, 0);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final mode in [SyncInitialization.phone, SyncInitialization.computer]) {
    test(
      '${mode.name} baseline requires approval and backs up local data',
      () async {
        final creator = mode == SyncInitialization.phone ? phone : desktop;
        final joiner = identical(creator, phone) ? desktop : phone;
        final role = mode == SyncInitialization.phone
            ? SyncDeviceRole.phone
            : SyncDeviceRole.computer;
        final joiningRole = role == SyncDeviceRole.phone
            ? SyncDeviceRole.computer
            : SyncDeviceRole.phone;
        await creator.add('canonical');
        await joiner.add('personal');
        final appearance = DriftAppearanceRepository(joiner.db);
        await appearance.save(const Appearance(mode: AppearanceMode.dark));
        final profile = await creator.pair.create(
          password: _password,
          role: role,
          initialization: mode,
        );
        await expectLater(
          joiner.pair.join(
            profile: profile.code,
            role: joiningRole,
            recoveryKey: profile.recoveryKey,
          ),
          throwsStateError,
        );
        expect(await joiner.ids(), ['personal']);

        final dir = Directory.systemTemp.createTempSync('studyflow-cloud-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final preview = await joiner.pair.previewReplacement(
          profile: profile.code,
          recoveryKey: profile.recoveryKey,
        );
        expect(preview.affected, {'todo': 1});
        expect(preview.incoming, {'todo': 1});
        final backupPath = '${dir.path}/before.sqlite';
        final connection = await joiner.pair.join(
          profile: profile.code,
          role: joiningRole,
          recoveryKey: profile.recoveryKey,
          replacement: (
            preview: preview,
            backupPath: backupPath,
            confirmed: true,
          ),
        );
        expect(await joiner.ids(), ['canonical']);
        expect((await appearance.read()).mode, AppearanceMode.dark);
        final backup = StudyFlowDatabase(NativeDatabase(File(backupPath)));
        try {
          expect(
            (await DriftLocalItemRepository(backup).listActive()).single.id,
            'personal',
          );
        } finally {
          await backup.close();
        }
        await joiner.add('second');
        await connection.sync();
        await (await creator.pair.resume())!.sync();
        expect(await creator.ids(), ['canonical', 'second']);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'stale replacement preview and write failure roll back safely',
    () async {
      await phone.add('seed');
      await desktop.add('own');
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
        initialization: SyncInitialization.phone,
      );
      final stale = await desktop.pair.previewReplacement(
        profile: profile.code,
        recoveryKey: profile.recoveryKey,
      );
      await desktop.add('added-during-approval');
      final dir = Directory.systemTemp.createTempSync('studyflow-rollback-');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<SyncSession> replace(ReplacementPlan preview, String name) =>
          desktop.pair.join(
            profile: profile.code,
            role: SyncDeviceRole.computer,
            recoveryKey: profile.recoveryKey,
            replacement: (
              preview: preview,
              backupPath: '${dir.path}/$name.sqlite',
              confirmed: true,
            ),
          );
      await expectLater(replace(stale, 'stale'), throwsStateError);
      expect(await desktop.pair.local.binding(), isNull);
      expect(await desktop.ids(), ['added-during-approval', 'own']);
      final fresh = await desktop.pair.previewReplacement(
        profile: profile.code,
        recoveryKey: profile.recoveryKey,
      );
      await desktop.db.customStatement("""
      CREATE TRIGGER stop_sync BEFORE INSERT ON local_items
      WHEN NEW.id = 'seed' BEGIN SELECT RAISE(ABORT, 'synthetic fault'); END
    """);
      await expectLater(replace(fresh, 'rollback'), throwsException);
      expect(await desktop.ids(), ['added-during-approval', 'own']);
      expect(await desktop.pair.local.binding(), isNull);
      await desktop.db.customStatement('DROP TRIGGER stop_sync');
      await replace(fresh, 'retry');
      expect(await desktop.ids(), ['seed']);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'duplicate device claim is rejected and trusted device can reset password',
    () async {
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final active = (await phone.pair.resume())!;
      await desktop.core.deviceId();
      await desktop.db.customStatement(
        'UPDATE sync_identity SET device = ? WHERE id = 1',
        [active.device],
      );
      await expectLater(
        desktop.pair.join(
          profile: profile.code,
          role: SyncDeviceRole.computer,
          recoveryKey: profile.recoveryKey,
        ),
        throwsFormatException,
      );
      await active.changeForgottenPassword(_secondPassword);
      await expectLater(
        desktop.pair.inspect(profile: profile.code, password: _password),
        throwsFormatException,
      );
      expect(
        (await desktop.pair.inspect(
          profile: profile.code,
          password: _secondPassword,
        )).owner,
        active.device,
      );
      expect(
        (await desktop.pair.inspect(
          profile: profile.code,
          recoveryKey: profile.recoveryKey,
        )).owner,
        active.device,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'two new devices join one profile without losing membership',
    () async {
      final third = _device(server);
      await desktop.add('desktop');
      await third.add('third');
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final owner = (await phone.pair.resume())!;
      final joined = await Future.wait([
        desktop.pair.join(
          profile: profile.code,
          role: SyncDeviceRole.computer,
          recoveryKey: profile.recoveryKey,
        ),
        third.pair.join(
          profile: profile.code,
          role: SyncDeviceRole.phone,
          recoveryKey: profile.recoveryKey,
        ),
      ]);
      expect((await owner.remote.control()).members, hasLength(3));
      await owner.sync();
      for (final peer in joined) {
        await peer.sync();
      }
      expect(await phone.ids(), ['desktop', 'third']);
      expect(await desktop.ids(), ['desktop', 'third']);
      expect(await third.ids(), ['desktop', 'third']);
      expect(await owner.offlineRecoveryKey(), profile.recoveryKey);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'v4 business database upgrades directly and synced bells drive the calendar',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'studyflow-v4-cloud-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/v4.sqlite');
      final old = _Version4(NativeDatabase(file));
      final legacy = AcademicRepository(old);
      final dates = DayRange(
        academicDay('2026-08-31'),
        academicDay('2027-01-17'),
      );
      final date = academicDay('2026-11-27');
      final term = await legacy.saveTerm(
        2026,
        AcademicTerm(
          season: TermSeason.autumn,
          dates: dates,
          firstWeek: dates.first,
          weekCount: 20,
        ),
      );
      final course = await legacy.save(
        const CourseDetails(name: '合成课程', campus: changAnCampus),
        termId: term.id,
      );
      await legacy.save(
        CoursePattern(
          weekday: DateTime.friday,
          weeks: TeachingWeeks(9, 16, include: {9, 13, 15}),
          time: const LessonTime.periods(7, 8),
        ),
        termId: term.id,
        parentId: course.id,
      );
      CampusBells bells(int start) => CampusBells(
        campus: changAnCampus,
        dates: dates,
        periods: {
          7: LessonTime.clock(start, start + 40),
          8: LessonTime.clock(start + 50, start + 90),
        },
      );
      await legacy.save(bells(850), termId: term.id);
      await legacy.saveImportedGrades([
        ImportedGradeSheet('fixture2026', [
          {'key': 'grade-a', 'name': '合成课程', 'credits': 2, 'score': '90'},
        ]),
      ], 3.8);
      await legacy.save(
        PredictionPlan('合成预测', [
          PredictionCourse(
            id: 'pred-a',
            name: '合成课程',
            courseRecordId: course.id,
            credits: 2,
            grade: '90',
          ),
        ]),
      );
      final oldItems = DriftLocalItemRepository(old);
      for (final kind in [ItemKind.exam, ItemKind.todo]) {
        await oldItems.add(
          LocalItem(
            id: 'fixture-${kind.name}',
            kind: kind,
            title: '合成${kind.name}',
            source: ItemSource.manual,
            precision: TimePrecision.date,
            civilDate: '2026-11-27',
            completeness: DataCompleteness.complete,
            updatedAtUtcMs: 1,
          ),
        );
      }
      final before = (await legacy.read()).records.map(
        (id, record) => MapEntry(id, record.data.toJson()),
      );
      expect(
        (await old.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        4,
      );
      await old.close();
      final upgraded = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final upgradedState = AcademicRepository(upgraded);
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        9,
      );
      expect(
        (await upgradedState.read()).records.map(
          (id, row) => MapEntry(id, row.data.toJson()),
        ),
        before,
      );
      expect(
        (await DriftLocalItemRepository(
          upgraded,
        ).listActive()).map((row) => row.kind).toSet(),
        {ItemKind.exam, ItemKind.todo},
      );
      final pair = SyncPairing(LocalSync(upgraded), _Vault(), phone.dav);
      final created = await pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final local = (await pair.resume())!;
      final remote = await desktop.pair.join(
        profile: created.code,
        role: SyncDeviceRole.computer,
        recoveryKey: created.recoveryKey,
      );
      final peerRepository = AcademicRepository(desktop.db);
      final peer = await peerRepository.read();
      final agenda = CalendarQuery(
        peer,
        await desktop.items.listActive(),
      ).query(DayRange(date, date));
      expect(
        agenda.singleWhere((entry) => entry.lesson != null).start,
        DateTime(2026, 11, 27, 14, 10),
      );
      expect(
        peer.of<ImportedGradeSheet>().single.data.rows.single['name'],
        '合成课程',
      );
      expect(peer.of<ImportedOfficialGpa>().single.data.value, 3.8);
      expect(
        peer.of<PredictionPlan>().single.data.courses.single.courseRecordId,
        peer.of<CourseDetails>().single.id,
      );
      final profile = peer.of<CampusBells>().single;
      await peerRepository.save(bells(860), previous: profile);
      await remote.sync();
      await local.sync();
      expect(
        CourseProjection(
          await upgradedState.read(),
        ).query(DayRange(date, date)).single.start,
        DateTime(2026, 11, 27, 14, 20),
      );
    },
  );

  test(
    'concurrent deletion wins and explicit recovery propagates with history',
    () async {
      await phone.add('fixture-delete');
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final owner = (await phone.pair.resume())!;
      final peer = await desktop.pair.join(
        profile: profile.code,
        role: SyncDeviceRole.computer,
        password: _password,
      );
      expect(await peer.offlineRecoveryKey(), isNull);
      await peer.storeVerifiedRecoveryKey(profile.recoveryKey);
      expect(await peer.offlineRecoveryKey(), profile.recoveryKey);
      expect(await phone.items.markDeleted('fixture-delete', 2), isTrue);
      await desktop.edit('fixture-delete', '同时编辑');
      await Future.wait([phone.core.checkpoint(), desktop.core.checkpoint()]);
      await owner.sync();
      await peer.sync();
      await owner.sync();
      expect(await phone.ids(), isEmpty);
      expect(await desktop.ids(), isEmpty);
      final conflict = (await phone.core.conflicts()).singleWhere(
        (conflict) => conflict.field == 'deleted',
      );
      await phone.core.resolveConflict(conflict, conflict.alternatives.single);
      await owner.sync();
      await peer.sync();
      expect(await desktop.title('fixture-delete'), '同时编辑');
      expect(
        (await desktop.core.exportAfter(
          {},
        )).any((batch) => batch.changes.any((change) => change.deleted)),
        isTrue,
      );
    },
  );

  test(
    'unknown authenticated control protocol leaves local records intact',
    () async {
      await phone.add('fixture-offline');
      final profile = await phone.pair.create(
        password: _password,
        role: SyncDeviceRole.phone,
      );
      final owner = (await phone.pair.resume())!;
      final existing = await owner.readDevices();
      final key = server.objects.keys.singleWhere(
        (path) => path.endsWith('/control.box'),
      );
      server.objects[key] = await owner.remote.cipher.seal('control', {
        ...existing.toJson(),
        'version': 99,
      });
      await expectLater(owner.sync(), throwsFormatException);
      expect(await phone.ids(), ['fixture-offline']);
      expect((await owner.local.binding())?.profile, profile.code);
    },
  );

  test(
    'v5 database advances without discarding existing causal history',
    () async {
      final dir = Directory.systemTemp.createTempSync(
        'studyflow-phase4b-migrate-',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/fixture.sqlite');
      final old = _Version5(NativeDatabase(file));
      final original = LocalSync(old);
      final deviceId = await original.deviceId();
      await original.configurePrimary(deviceId);
      await DriftLocalItemRepository(old).add(
        const LocalItem(
          id: 'legacy',
          kind: ItemKind.todo,
          title: 'Legacy',
          source: ItemSource.manual,
          precision: TimePrecision.unknown,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
        ),
      );
      expect(await original.checkpoint(), {deviceId: 1});
      await old.close();
      final migrated = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(migrated.close);
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        9,
      );
      expect(await LocalSync(migrated).checkpoint(), {deviceId: 1});
      expect(
        (await DriftLocalItemRepository(migrated).listActive()).single.id,
        'legacy',
      );
      final pair = SyncPairing(LocalSync(migrated), _Vault(), phone.dav);
      await pair.create(password: _password, role: SyncDeviceRole.phone);
      expect(
        await migrated
            .customSelect('SELECT * FROM sync_archived_batches')
            .get(),
        hasLength(1),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'scheduler debounces and backs off, with no concurrent execution',
    () async {
      final attempts = <Duration>[];
      final clock = Stopwatch()..start();
      final done = Completer<void>();
      var active = 0;
      final scheduler = SyncScheduler(
        debounce: const Duration(milliseconds: 12),
        initialBackoff: const Duration(milliseconds: 12),
        run: () async {
          expect(active++, 0);
          attempts.add(clock.elapsed);
          await Future<void>.delayed(const Duration(milliseconds: 3));
          active--;
          if (attempts.length == 1) {
            throw const DavFailure(429, retryAfter: Duration(milliseconds: 55));
          }
          if (!done.isCompleted) done.complete();
        },
      );
      addTearDown(scheduler.close);
      scheduler.trigger(SyncTrigger.changed);
      scheduler.trigger(SyncTrigger.changed);
      await Future<void>.delayed(const Duration(milliseconds: 28));
      scheduler.trigger(SyncTrigger.manual);
      await done.future.timeout(const Duration(seconds: 2));
      expect(attempts, hasLength(2));
      expect(
        attempts[1] - attempts[0],
        greaterThanOrEqualTo(const Duration(milliseconds: 50)),
      );
      await scheduler.pause();
      scheduler.trigger(SyncTrigger.manual);
      expect(attempts, hasLength(2));
    },
  );
}

_Device _device(_Dav server) {
  final value = _Device(server);
  addTearDown(value.dav.close);
  addTearDown(value.db.close);
  return value;
}

DavClient _clientFrom(DavCredentials credentials) => DavClient(
  credentials.endpoint,
  credentials.username,
  credentials.password,
  allowLoopbackHttp: true,
);

class _Device {
  _Device(_Dav server)
    : dav = DavClient(
        Uri.parse('http://127.0.0.1:${server.server.port}/private/'),
        'synthetic',
        'safe',
        allowLoopbackHttp: true,
      );
  final DavClient dav;
  final db = StudyFlowDatabase(NativeDatabase.memory());
  late final core = LocalSync(db);
  late final pair = SyncPairing(core, _Vault(), dav);
  late final items = DriftLocalItemRepository(db);
  Future<void> add(String id) => items.add(
    LocalItem(
      id: id,
      kind: ItemKind.todo,
      title: id,
      source: ItemSource.manual,
      precision: TimePrecision.unknown,
      completeness: DataCompleteness.complete,
      updatedAtUtcMs: 1,
    ),
  );
  Future<void> edit(String id, String title) async {
    final current = (await items.listActive()).singleWhere(
      (item) => item.id == id,
    );
    expect(
      await items.update(
        LocalItem(
          id: id,
          kind: ItemKind.todo,
          title: title,
          source: ItemSource.manual,
          precision: TimePrecision.unknown,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: DateTime.now().millisecondsSinceEpoch + 100,
          revision: current.revision,
        ),
      ),
      isTrue,
    );
  }

  Future<List<String>> ids() async =>
      (await items.listActive()).map((item) => item.id).toList();
  Future<String> title(String id) async =>
      (await items.listActive()).singleWhere((value) => value.id == id).title;
}

class _Vault implements SyncVault {
  final _data = <String, String>{};
  @override
  Future<String?> read(String key) async => _data[key];
  @override
  Future<void> write(String key, String value) async {
    expect(key, matches(RegExp(r'^[a-z0-9.]{1,82}$')));
    expect(utf8.encode(value).length, lessThanOrEqualTo(2560));
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

class _Dav {
  _Dav(this.server) {
    server.listen(_handle);
  }
  static Future<_Dav> start() async =>
      _Dav(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  final HttpServer server;
  final directories = {'/private/'};
  final objects = <String, Uint8List>{};
  final etags = <String, String>{};
  final putCounts = <String, int>{};
  final ifNoneMatch = <String>[];
  var _revision = 0;
  var casFailures = 0;
  String? failCasPath;
  String? corruptNext;
  bool loseBatchResponse = false;
  Set<String>? allowedAccounts;

  Future<void> _handle(HttpRequest req) async {
    final response = req.response;
    final path = req.uri.path;
    final input = BytesBuilder();
    await req.forEach(input.add);
    if (allowedAccounts case final accounts?) {
      final header = req.headers.value(HttpHeaders.authorizationHeader);
      if (!accounts.any(
        (account) => header == 'Basic ${base64.encode(utf8.encode(account))}',
      )) {
        response.statusCode = HttpStatus.unauthorized;
        await response.close();
        return;
      }
    }
    if (req.headers.value('if-none-match') case final String value) {
      ifNoneMatch.add(value);
    }
    switch (req.method) {
      case 'MKCOL':
        directories.add(path);
        response.statusCode = 201;
      case 'PROPFIND':
        final collection = directories.contains(path);
        if (!collection && !objects.containsKey(path)) {
          response.statusCode = 404;
          break;
        }
        response.statusCode = 207;
        final prop = collection
            ? '<d:resourcetype><d:collection/></d:resourcetype>'
            : '<d:resourcetype/><d:getetag>${etags[path]}</d:getetag>';
        response.write(
          '<d:multistatus xmlns:d="DAV:"><d:response><d:href>$path</d:href>'
          '<d:propstat><d:prop>$prop</d:prop><d:status>HTTP/1.1 200 OK</d:status>'
          '</d:propstat></d:response></d:multistatus>',
        );
      case 'GET':
        final body = objects[path];
        if (body == null) {
          response.statusCode = 404;
        } else {
          response.add(body);
        }
      case 'PUT':
        final existed = objects.containsKey(path);
        final condition = req.headers.value('if-match');
        if (existed && req.headers.value('if-none-match') == '*') {
          response.statusCode = 412;
          break;
        }
        if (condition != null &&
            failCasPath != null &&
            path.endsWith(failCasPath!)) {
          failCasPath = null;
          etags[path] = 'bare${++_revision}';
          casFailures++;
          response.statusCode = 412;
          break;
        }
        if (condition != null && condition != etags[path]) {
          response.statusCode = 412;
          break;
        }
        final body = input.takeBytes();
        if (corruptNext != null && path.endsWith(corruptNext!)) {
          corruptNext = null;
          body[0] ^= 1;
        }
        objects[path] = body;
        etags[path] = 'bare${++_revision}';
        putCounts.update(path, (count) => count + 1, ifAbsent: () => 1);
        if (loseBatchResponse && path.contains('/b-')) {
          loseBatchResponse = false;
          (await response.detachSocket(writeHeaders: false)).destroy();
          return;
        }
        response.statusCode = existed ? 204 : 201;
      case 'DELETE':
        objects.remove(path);
        response.statusCode = 204;
      default:
        response.statusCode = 405;
    }
    await response.close();
  }
}

class _Version5 extends StudyFlowDatabase {
  _Version5(super.executor);
  @override
  int get schemaVersion => 5;
}

class _Version4 extends StudyFlowDatabase {
  _Version4(super.executor);
  @override
  int get schemaVersion => 4;
}
