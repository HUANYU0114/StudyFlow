import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/reminder_runtime.dart';
import 'package:studyflow/app/windows_reminder_runtime.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/business_notice.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/reminder_message.dart';
import 'package:studyflow/domain/reminders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final event = DateTime(2026, 1, 2, 8);
  ReminderEntry make(
    ReminderKind kind, {
    int minutes = 30,
    String? room,
    bool end = false,
    String? milestone,
    bool dateOnly = false,
    DateTime? time,
  }) {
    final moment = time ?? event;
    return ReminderEntry(
      id: kind.name,
      kind: kind,
      item: 'item-${kind.name}',
      day: civilKey(moment),
      at: moment.subtract(Duration(minutes: minutes)),
      event: milestone == '结课'
          ? moment.add(const Duration(minutes: 5))
          : moment,
      title: switch (kind) {
        ReminderKind.todo => '工程训练报告',
        ReminderKind.course => '模拟电子技术基础',
        ReminderKind.exam => '大学物理',
        ReminderKind.schedule => '图书馆自习',
      },
      milestone: milestone,
      location: room,
      ends: end,
      dateOnly: dateOnly,
    );
  }

  test(
    'real offset, calendar day, milestone, end and expiry match Android',
    () {
      String render(ReminderEntry entry, {int delay = 0}) => ReminderMessage(
        entry,
        entry.at.add(Duration(milliseconds: delay)),
      ).live;
      expect(
        render(make(ReminderKind.course, room: ' 教西C1-204 ')),
        '课程 · 模拟电子技术基础 · 30 分钟后开始（08:00） · 教西C1-204',
      );
      expect(
        render(make(ReminderKind.exam), delay: 310),
        '考试 · 大学物理 · 30 分钟后开考（08:00）',
      );
      expect(
        render(make(ReminderKind.todo, minutes: 0)),
        '待办 · 工程训练报告 · 现在截止（08:00）',
      );
      expect(
        render(make(ReminderKind.todo, minutes: 0), delay: 240000),
        '待办 · 工程训练报告 · 补发 · 已于 08:00 截止',
      );
      expect(
        render(make(ReminderKind.schedule, minutes: 10, end: true)),
        '日程 · 图书馆自习 · 10 分钟后结束（08:00）',
      );
      expect(
        render(make(ReminderKind.schedule, minutes: 10)),
        '日程 · 图书馆自习 · 10 分钟后开始（08:00）',
      );
      expect(
        render(
          make(ReminderKind.schedule, minutes: 0, end: true),
          delay: 60000,
        ),
        endsWith('补发 · 已于 08:00 结束'),
      );
      expect(
        render(make(ReminderKind.exam), delay: 240000),
        endsWith('补发 · 26 分钟后开考（08:00）'),
      );
      expect(
        render(
          make(
            ReminderKind.course,
            minutes: 1440,
            milestone: '首次上课 · 教西C1-204',
          ),
        ),
        endsWith('将于 1月2日 08:00 首次上课 · 教西C1-204'),
      );
      expect(
        render(make(ReminderKind.course, minutes: 0, milestone: '结课')),
        endsWith('现在结课（08:00）'),
      );
      expect(
        render(make(ReminderKind.todo, dateOnly: true)),
        endsWith('1月2日截止'),
      );
      expect(
        render(make(ReminderKind.exam, room: ' \r\n ')),
        endsWith('30 分钟后开考（08:00）'),
      );
      expect(
        render(make(ReminderKind.schedule, minutes: 1), delay: 5000),
        endsWith('不到 1 分钟后开始（08:00）'),
      );
      expect(
        render(make(ReminderKind.exam, minutes: 1), delay: 60000),
        endsWith('补发 · 现在开考（08:00）'),
      );
    },
  );

  test(
    'legacy id and delivery token survive venue change but payload is refreshed',
    () async {
      final old = make(ReminderKind.schedule);
      final current = make(ReminderKind.schedule, room: '新地点');
      final oldJson = {
        'id': old.id,
        'kind': 'schedule',
        'at': old.at.millisecondsSinceEpoch,
        'event': old.event.millisecondsSinceEpoch,
        'title': old.title,
        'itemId': old.item,
        'day': old.day,
      };
      expect(
        current.token,
        sha256.convert(utf8.encode(jsonEncode(oldJson))).toString(),
      );
      expect(current.registration, isNot(old.token));
      expect(current.toJson()['location'], '新地点');
      expect(old.toJson(), oldJson);
      final entry = ReminderMessage.fromReceipt({
        ...oldJson,
        'deliveredAt': old.at.millisecondsSinceEpoch,
      });
      expect(entry?.receipt.kind, NoticeKind.schedule);
      expect(entry?.receipt.title, '图书馆自习 · 08:00 开始');
      expect(
        ReminderMessage.fromReceipt({...oldJson, 'deliveredAt': 0}),
        isNull,
      );
      expect(
        ReminderMessage.fromReceipt({
          ...oldJson,
          'deliveredAt': 1,
          'milestone': [],
        }),
        isNull,
      );
    },
  );

  test(
    'schedule end offsets opt-in, work mid-session and honor explicit off',
    () {
      final rules = ReminderRules.fromJson({'enabled': true});
      expect(rules.scheduleEndOffsets, isEmpty);
      final enabled = ReminderRules.fromJson(
        rules
            .copyWith(scheduleEndOffsets: [10, 10, 0, -1, 10081, 60, 90])
            .toJson(),
      );
      expect(enabled.scheduleEndOffsets, [10, 0, 60, 90]);
      List<ReminderEntry> plan(
        ReminderRules config, {
        int minutes = 30,
        int current = -60,
      }) => const ReminderPlanner().plan(
        items: [
          LocalItem(
            id: 'library',
            kind: ItemKind.schedule,
            title: '图书馆自习',
            source: ItemSource.manual,
            precision: TimePrecision.minute,
            completeness: DataCompleteness.complete,
            updatedAtUtcMs: 1,
            location: '二楼',
            reminderMinutes: minutes,
            startsAtUtcMs: event.millisecondsSinceEpoch,
            endsAtUtcMs: event
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          ),
        ],
        academic: AcademicSnapshot(const []),
        rules: config,
        now: event.add(Duration(minutes: current)),
      );
      final basic = plan(rules).single;
      final entries = plan(enabled);
      expect(entries.map((e) => e.ends), [false, true, true]);
      expect(entries.map((e) => e.id).toSet(), hasLength(3));
      expect(entries.first.token, basic.token);
      expect(entries.last.at, DateTime(2026, 1, 2, 9));
      expect(entries[1].at, DateTime(2026, 1, 2, 8, 50));
      expect(entries.last.location, '二楼');
      expect(
        plan(enabled, current: 35).map((e) => e.id),
        entries.skip(1).map((e) => e.id),
      );
      expect(plan(enabled, minutes: LocalItem.reminderOff), isEmpty);
      expect(
        plan(enabled.copyWith(offsets: {ReminderKind.schedule: []})),
        isEmpty,
      );
    },
  );

  test(
    'Android receipts keep all types, no re-delivery or expanded sharing',
    () async {
      const channel = MethodChannel('app.studyflow.mobile/reminders');
      final now = DateTime.now();
      final db = StudyFlowDatabase(NativeDatabase.memory());
      final repository = NoticeRepository(db);
      final runtime = AndroidReminderRuntime(db);
      addTearDown(() async {
        runtime.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        await db.close();
      });
      final entries = [
        for (final kind in ReminderKind.values)
          make(kind, time: now, room: '不应进入云通知'),
      ];
      var acks = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'rules':
            return '{"enabled":true}';
          case 'scheduled':
            return <String, String>{};
          case 'takeReceipts':
            return jsonEncode({
              for (final e in entries)
                e.token: {
                  ...e.toJson(),
                  'deliveredAt': e.at.millisecondsSinceEpoch,
                },
            });
          case 'ackReceipts':
            expect((call.arguments as Map).keys, hasLength(4));
            acks++;
            return null;
          case 'pendingBusinessIds':
            expect(call.arguments, isEmpty);
            return <String>[];
          case 'maintenance':
            return null;
          default:
            fail(call.method);
        }
      });
      await runtime.update();
      final list = await repository.list(now);
      expect(
        list.map((e) => e.kind),
        unorderedEquals([
          NoticeKind.course,
          NoticeKind.schedule,
          NoticeKind.exam,
          NoticeKind.todo,
        ]),
      );
      await repository.markRead(list.first.id);
      await runtime.update();
      expect(acks, 2);
      expect((await repository.list(now)).where((e) => e.read), hasLength(1));
      final shared = await repository.listShared(now);
      expect(shared.single.kind, NoticeKind.todo);
      expect(shared.single.title, contains('截止'));
      expect(shared.single.title, isNot(contains('不应进入云通知')));
    },
  );

  test(
    'Windows posts a due reminder once, and only records a shown balloon',
    () async {
      const channel = MethodChannel('app.studyflow.desktop/reminders');
      final db = StudyFlowDatabase(NativeDatabase.memory());
      final runtime = WindowsReminderRuntime(db);
      final repository = NoticeRepository(db);
      final first = Completer<Map>();
      var count = 0;
      addTearDown(() async {
        runtime.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        await db.close();
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'post');
        count++;
        if (!first.isCompleted) first.complete(call.arguments as Map);
        return true;
      });
      final now = DateTime.now();
      final at = now.subtract(const Duration(seconds: 70));
      await DriftLocalItemRepository(db).add(
        LocalItem(
          id: 'fixture-1',
          kind: ItemKind.todo,
          title: '工程训练报告',
          source: ItemSource.manual,
          precision: TimePrecision.minute,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: at.millisecondsSinceEpoch,
          startsAtUtcMs: at.millisecondsSinceEpoch,
          reminderMinutes: 0,
          civilDate: civilKey(at),
        ),
      );
      runtime.start();
      await runtime.save(ReminderRules(enabled: true));
      await runtime.update();
      final posted = await first.future.timeout(const Duration(seconds: 4));
      expect(posted['title'], contains('待办 · 工程训练报告 · 补发 · 已于'));
      expect(posted['title'], endsWith('截止'));
      expect(posted['target']['itemId'], 'fixture-1');
      expect(await repository.list(now), isEmpty);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('shown', posted['id'])),
        (response) {},
      );
      expect((await repository.list(now)).single.title, contains('已于'));
      expect(await repository.listShared(now), isEmpty);
      await runtime.update();
      expect(count, 1);
    },
  );
}
