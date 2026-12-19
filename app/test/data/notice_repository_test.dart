import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/business_notice.dart';
import 'package:studyflow/domain/reminders.dart';

void main() {
  final now = DateTime(2026, 12, 2);
  ImportedGradeSheet grades(List<(String, int)> rows) =>
      ImportedGradeSheet('winter', [
        for (final (name, value) in rows)
          {'key': name, 'attemptId': name, 'name': name, 'numeric': value},
      ]);

  test(
    'old grade baseline is silent and confirmed changes merge once',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final academic = AcademicRepository(db);
      final notices = NoticeRepository(db);
      await academic.saveImportedGrades(
        [
          grades([('代数', 83)]),
        ],
        null,
        observedAt: now,
      );
      expect(await notices.list(now), isEmpty);
      await academic.saveImportedGrades(
        [
          grades([('代数', 86), ('信号', 94)]),
        ],
        null,
        observedAt: now,
      );
      final created = await notices.list(now);
      expect(created, hasLength(2));
      expect(
        created.map((entry) => entry.title),
        everyElement(isNot(contains(RegExp(r'83|86|94')))),
      );
      expect(await notices.markRead(created.first.id), 1);
      await notices.merge(created, now);
      expect((await notices.list(now)).first.read, isTrue);
      await academic.saveImportedGrades(
        [
          grades([('代数', 86), ('信号', 94)]),
        ],
        null,
        observedAt: now,
      );
      expect(await notices.list(now), hasLength(2));
    },
  );

  test(
    'version 8 file is backed up before the version 9 tables are added',
    () async {
      final root = await Directory.systemTemp.createTemp('studyflow-notices-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/studyflow.sqlite');
      final old = _VersionEight(NativeDatabase(file));
      await AcademicRepository(old).saveImportedGrades([
        grades([('代数', 83)]),
      ], null);
      await old.close();
      final upgraded = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final notices = NoticeRepository(upgraded);
      expect(await notices.list(now), isEmpty);
      expect(
        (await AcademicRepository(
          upgraded,
        ).read()).of<ImportedGradeSheet>().single.data.rows.single['numeric'],
        83,
      );
      final backups = root
          .listSync()
          .whereType<File>()
          .where((file) => file.path.contains('before-notifications'))
          .toList();
      expect(backups, hasLength(1));
      final backup = _VersionEight(NativeDatabase(backups.single));
      addTearDown(backup.close);
      expect(
        (await backup.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        8,
      );
      expect(
        (await backup
            .customSelect(
              "SELECT name FROM sqlite_master WHERE name='business_notices'",
            )
            .get()),
        isEmpty,
      );
    },
  );

  test('retention and read merge are monotonic', () {
    final older = BusinessNotice.event(
      kind: NoticeKind.todo,
      type: 'deadline',
      identity: 'a',
      change: 0,
      title: '提交作业',
      now: now.subtract(const Duration(days: 91)),
    );
    final current = BusinessNotice.event(
      kind: NoticeKind.todo,
      type: 'deadline',
      identity: 'b',
      change: 0,
      title: '领取教材',
      now: now,
    );
    final read = BusinessNotice.fromJson({...current.toJson(), 'read': true});
    expect(retainedNotices([older, read, current], now).single.read, isTrue);
    expect(retainedNotices([current, read, older], now).single.read, isTrue);
  });

  test(
    'synced todo receipts remain history without firing as a second alarm',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final notices = NoticeRepository(db);
      await notices.mergeReceived([
        BusinessNotice.event(
          kind: NoticeKind.todo,
          type: 'scheduled',
          identity: 'old',
          change: 1,
          title: '过期待办',
          now: now,
          item: 'old',
          day: '2026-01-01',
        ),
      ], now);
      expect(await notices.list(now), hasLength(1));
      expect(
        await notices.listForDelivery(now, ReminderRules(enabled: true)),
        isEmpty,
      );
    },
  );
  test(
    'remote delivery categories are independent of local delivery',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final notices = NoticeRepository(db);
      BusinessNotice create(NoticeKind kind, String id) => BusinessNotice.event(
        kind: kind,
        type: 'changed',
        identity: id,
        change: 1,
        title: id,
        now: now,
      );
      final local = create(NoticeKind.exam, 'local');
      final shared = create(NoticeKind.exam, 'shared');
      final received = create(NoticeKind.todo, 'received');
      await notices.merge([local], now);
      await notices.merge([local, shared], now, remote: true);
      await notices.mergeReceived([received], now);

      final rules = ReminderRules.fromJson(
        ReminderRules(
          enabled: true,
          mutedRemoteNotices: {NoticeKind.exam},
        ).toJson(),
      );
      Future<Iterable<String>> deliver(ReminderRules rules) async =>
          (await notices.listForDelivery(
            now,
            rules,
          )).map((entry) => entry.title);
      expect(await deliver(rules), unorderedEquals(['local', 'received']));
      expect(await deliver(rules.copyWith(receiveRemote: false)), ['local']);
      expect(await deliver(rules.copyWith(mutedNotices: {NoticeKind.exam})), [
        'received',
      ]);
      expect(
        (await notices.listShared(now)).map((entry) => entry.title),
        unorderedEquals(['local', 'shared']),
      );
      expect(await notices.list(now), hasLength(3));
    },
  );
}

class _VersionEight extends StudyFlowDatabase {
  _VersionEight(super.executor);
  @override
  int get schemaVersion => 8;
}
