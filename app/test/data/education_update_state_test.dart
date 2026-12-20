import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/education_update_state.dart';
import 'package:studyflow/data/device_notice_settings.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/integrations/education_boundary.dart';

void main() {
  for (final legacy in [false, true]) {
    test('verified login clears stale login block, legacy=$legacy', () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db, android: true);
      final now = DateTime(2026, 12, 20, 17);
      await repo.configure(true, 1);
      await repo.observed(
        const EducationPageResult('restricted', stage: '官方登录'),
        now,
      );
      if (legacy) {
        final store = DeviceNoticeSettings(db);
        final old = Map<String, dynamic>.of(
          await store.read('education-update'),
        )..remove('loginRestriction');
        await store.write('education-update', old);
      }
      await repo.authenticated(now: now);
      expect((await repo.read()).accessRestricted(now), isTrue);
      await repo.authenticated(now: now, verifiedOfficialLogin: true);
      final state = await repo.read();
      expect(state.blocked, isNull);
      expect(state.retryNotBefore, isNull);
      expect(state.lastFailure, isNull);
      expect(await repo.beginAutomatic(now, immediate: true), isNotNull);
    });
  }

  test(
    'manual sign-in succeeds during read cooldown without starting a fetch',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db, android: true);
      final now = DateTime(2026, 12, 20, 17);
      await repo.configure(true, 1);
      await repo.observed(
        const EducationPageResult('restricted', stage: '学期目录'),
        now,
      );
      final retry = (await repo.read()).retryNotBefore;
      final signedIn = now.add(const Duration(minutes: 1));
      await repo.authenticated(now: signedIn, verifiedOfficialLogin: true);
      final state = await repo.read();
      expect(state.authenticatedOnce, isTrue);
      expect(state.lastConnected, signedIn.millisecondsSinceEpoch);
      expect(state.retryNotBefore, retry);
      expect(await repo.beginAutomatic(signedIn, immediate: true), isNull);
    },
  );

  test(
    'Android keeps the eligible job timestamp during a delayed retry',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db, android: true);
      final now = DateTime(2026, 12, 2, 9);
      await repo.configure(true, 1);
      await repo.authenticated();
      await repo.beginAutomatic(now);
      await repo.observed(
        const EducationPageResult('timeout', stage: '导航'),
        now,
      );
      await repo.finishAttempt(now, now, false, ['超时']);
      final delayed = (await repo.read()).eligibleAt;
      expect(delayed, greaterThan(0));
      final due = DateTime.fromMillisecondsSinceEpoch(delayed);
      expect(await repo.beginAutomatic(due), isNotNull);
      expect((await repo.read()).eligibleAt, delayed);
      await repo.imported(due);
      expect((await repo.read()).retryNotBefore, isNull);
    },
  );

  test('Android blocks background reads after a definitive denial', () async {
    final db = StudyFlowDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = EducationUpdateRepository(db, android: true);
    final now = DateTime(2026, 12, 2, 9);
    await repo.configure(true, 1);
    await repo.authenticated();
    await repo.beginAutomatic(now);
    await repo.observed(
      const EducationPageResult('restricted', stage: '导航'),
      now,
    );
    await repo.finishAttempt(now, now, false, ['受限'], notifyFailure: true);
    await repo.authenticated(now: now, verifiedOfficialLogin: true);
    expect((await repo.read()).canSchedule, isFalse);
    expect(await repo.beginAutomatic(now, immediate: true), isNull);
    final later = now.add(const Duration(hours: 4));
    expect(await repo.beginAutomatic(later), isNull);
    expect(
      (await NoticeRepository(db).list(later)).single.title,
      contains('已暂停'),
    );
    expect(await repo.beginAutomatic(later, immediate: true), isNotNull);
    await repo.imported(later);
    expect((await repo.read()).canSchedule, isTrue);
  });
  test(
    'periodic settings and school response state are local and conservative',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final updates = EducationUpdateRepository(db);
      final notices = NoticeRepository(db);
      final now = DateTime(2026, 12, 2, 9);
      expect((await updates.read()).due(now), isFalse);
      await updates.configure(true, 2);
      expect((await updates.read()).interval(now), const Duration(hours: 1));
      expect((await updates.read()).due(now), isTrue);
      await updates.imported(now);
      expect(
        (await updates.read()).due(now.add(const Duration(minutes: 45))),
        isFalse,
      );
      const uncertain = EducationPageResult('unauthenticated', stage: '采集');
      await updates.observed(uncertain, now);
      final interim = await updates.read();
      expect(interim.blocked, isNull);
      expect(interim.lastSuccess, now.millisecondsSinceEpoch);
      expect(await notices.list(now), isEmpty);
      const expired = EducationPageResult(
        'authentication_required',
        stage: '采集',
      );
      await updates.observed(expired, now);
      await updates.observed(expired, now);
      expect(await notices.list(now), hasLength(1));
      expect(
        (await updates.read()).due(now.add(const Duration(days: 2))),
        isTrue,
      );
      await updates.signedOut();
      expect(
        (await updates.read()).due(now.add(const Duration(days: 2))),
        isFalse,
      );
      await updates.authenticated();
      expect(
        (await updates.read()).due(now.add(const Duration(days: 2))),
        isTrue,
      );
      expect(
        (await updates.read()).interval(DateTime(2026, 12, 6, 2)),
        const Duration(hours: 6),
      );
    },
  );
  test(
    '8009 migrates to fixed deadline across midnight and recovers interrupted runs',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db);
      final successful = DateTime(2026, 12, 4);
      final deadline = successful.add(const Duration(minutes: 30));
      await DeviceNoticeSettings(db).write('education-update', {
        'enabled': true,
        'automaticConsent': true,
        'lastSuccess': successful.millisecondsSinceEpoch,
      });
      final state = await repo.initializeSchedule();
      expect(state.nextDueAt, deadline.millisecondsSinceEpoch);
      final later = deadline.add(const Duration(minutes: 1));
      await repo.authenticated(now: later, verifiedOfficialLogin: true);
      expect((await repo.read()).automaticDue(later), true);
      expect(await repo.beginAutomatic(later), isNotNull);
      await repo.setStage(later, 'authenticating', ['等待认证']);
      await repo.recoverInterrupted();
      final pending = await repo.read();
      expect(pending.phase, 'pending');
      expect(pending.nextDueAt, deadline.millisecondsSinceEpoch);
      expect(pending.retryNotBefore, isNull);
      final retry = later.add(const Duration(minutes: 1));
      expect(await repo.beginAutomatic(retry), isNotNull);
      await repo.observed(
        const EducationPageResult('restricted', stage: '导航'),
        retry,
      );
      await repo.finishAttempt(retry, retry, false, ['受限']);
      final failed = await repo.read();
      expect(failed.phase, 'failed');
      expect(failed.nextDueAt, deadline.millisecondsSinceEpoch);
      expect(
        failed.retryNotBefore,
        retry.add(const Duration(hours: 3)).millisecondsSinceEpoch,
      );
      expect(await repo.beginAutomatic(retry, immediate: true), isNull);
    },
  );
}
