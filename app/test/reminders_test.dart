import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:studyflow/app/reminder_runtime.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/reminders.dart';
import 'package:studyflow/domain/business_notice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 1, 22);
  final start = DateTime(2026, 12, 2, 23);
  final rules = ReminderRules(enabled: true);
  final academic = AcademicSnapshot(const []);

  LocalItem exam(String id, DateTime at) => LocalItem(
    id: id,
    kind: ItemKind.exam,
    title: '线性代数考试',
    source: ItemSource.manual,
    precision: TimePrecision.minute,
    completeness: DataCompleteness.complete,
    updatedAtUtcMs: 1,
    startsAtUtcMs: at.millisecondsSinceEpoch,
  );

  LocalItem todo(Map<String, int> completions) => LocalItem(
    id: 'todo',
    kind: ItemKind.todo,
    title: '提交实验报告',
    source: ItemSource.manual,
    precision: TimePrecision.minute,
    completeness: DataCompleteness.complete,
    updatedAtUtcMs: 1,
    repeat: RepeatFrequency.daily,
    repeatAnchorDate: '2026-12-02',
    repeatUntil: '2026-12-04',
    repeatStartMinute: 8 * 60,
    reminderMinutes: 60,
    completions: completions,
  );

  List<ReminderEntry> plan(List<LocalItem> items, {ReminderRules? withRules}) =>
      const ReminderPlanner().plan(
        items: items,
        academic: academic,
        rules: withRules ?? rules,
        now: now,
      );

  test(
    'explicit off suppresses category fallback and undated defaults are silent',
    () {
      expect(LocalItem.newReminder(null), LocalItem.reminderOff);
      expect(LocalItem.newReminder(1), 30);
      for (final kind in ItemKind.values) {
        LocalItem record(int? minutes) => LocalItem(
          id: kind.name,
          kind: kind,
          title: kind.name,
          source: ItemSource.manual,
          precision: TimePrecision.minute,
          completeness: DataCompleteness.complete,
          civilDate: '2026-12-02',
          startsAtUtcMs: start.millisecondsSinceEpoch,
          updatedAtUtcMs: 1,
          reminderMinutes: minutes,
        );
        expect(plan([record(LocalItem.reminderOff)]), isEmpty);
        expect(plan([record(null)]), isNotEmpty);
        expect(
          plan([record(30)]).single.at,
          start.subtract(const Duration(minutes: 30)),
        );
      }
    },
  );

  test('full query includes off-widget exams and previous-day alarm', () {
    final entries = plan([for (var i = 0; i < 9; i++) exam('exam-$i', start)]);
    expect(entries, hasLength(18));
    expect(entries.first.at, DateTime(2026, 12, 1, 23));
    expect(entries.first.event, start);
    expect(entries.map((entry) => entry.id).toSet(), hasLength(18));
    expect(
      plan([exam('one', start)], withRules: ReminderRules(enabled: false)),
      isEmpty,
    );
    expect(
      plan(
        [exam('one', start)],
        withRules: ReminderRules(
          enabled: true,
          offsets: {ReminderKind.exam: []},
        ),
      ),
      isEmpty,
    );
  });

  test('repeat completions remove just the selected occurrence', () {
    final old = plan([todo({})]);
    final changed = plan([
      todo({'2026-12-03': 42}),
    ]);
    expect(old.map((entry) => entry.day), [
      '2026-12-02',
      '2026-12-03',
      '2026-12-04',
    ]);
    expect(changed.map((entry) => entry.id), [old.first.id, old.last.id]);
  });

  test(
    'changing an existing reminder preserves personal notification choices',
    () {
      final previous = ReminderRules(
        enabled: true,
        courseEnd: true,
        mutedNotices: {NoticeKind.grades},
      );
      final next = ReminderRules.fromJson(
        previous.copyWith(enabled: false).toJson(),
      );
      expect(next.enabled, isFalse);
      expect(next.courseEnd, isTrue);
      expect(next.permitsNotice(NoticeKind.grades), isFalse);
      expect(next.permitsNotice(NoticeKind.sync), isTrue);
      expect(next.permitsNotice(NoticeKind.exam), isTrue);
    },
  );

  test('Android keeps only still-valid registered late alarms', () async {
    final transport = _MemoryTransport();
    final scheduler = ReminderScheduler(transport);
    final zeroOffset = ReminderRules(
      enabled: true,
      offsets: {
        ReminderKind.exam: [60, 0],
      },
    );
    final entries = plan([exam('one', start)], withRules: zeroOffset);
    final early = entries.first;
    final pending = entries.last;
    transport.state.addAll({early.id: early.token, pending.id: pending.token});
    final late = start.add(const Duration(minutes: 2));
    final desired = ReminderPlanner().plan(
      items: [exam('one', start)],
      academic: academic,
      rules: zeroOffset,
      now: late,
      lookback: const Duration(minutes: 15),
    );
    expect(desired.map((entry) => entry.id), contains(pending.id));
    await scheduler.apply(entries, now: late);
    expect(transport.state, {pending.id: pending.token});
    await scheduler.apply(entries, now: start.add(const Duration(minutes: 5)));
    expect(transport.state, isEmpty);
    expect(transport.written, 0);
  });

  test(
    'Android re-registers recent undelivered alarms after rebuild',
    () async {
      final transport = _MemoryTransport();
      final scheduler = ReminderScheduler(transport);
      final entries = plan(
        [exam('one', start)],
        withRules: ReminderRules(
          enabled: true,
          offsets: {
            ReminderKind.exam: [60, 0],
          },
        ),
      );
      await scheduler.apply(
        entries,
        now: start.add(const Duration(minutes: 2)),
        recoverRecent: true,
      );
      expect(transport.state, {entries.last.id: entries.last.token});
      await scheduler.apply(
        entries,
        now: start.add(const Duration(minutes: 5)),
        recoverRecent: true,
      );
      expect(transport.state, isEmpty);
    },
  );

  test(
    'already submitted events do not hide undelivered business notices',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final current = DateTime.now();
      final events = [
        for (var index = 0; index < 65; index++)
          BusinessNotice.event(
            kind: NoticeKind.exam,
            type: 'change',
            identity: index,
            change: 'room',
            title: '脱敏考试变更',
            now: current.subtract(Duration(seconds: index)),
          ),
      ];
      await NoticeRepository(db).merge(events, current);
      final submitted = <String>[];
      const channel = MethodChannel('app.studyflow.mobile/reminders');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'rules':
            return jsonEncode(ReminderRules(enabled: true).toJson());
          case 'scheduled':
            return <String, String>{};
          case 'takeReceipts':
            return '{}';
          case 'pendingBusinessIds':
            expect(call.arguments, hasLength(65));
            return [events.last.id];
          case 'businessNotices':
            submitted.addAll(
              (call.arguments as List).map(
                (value) => jsonDecode(value as String)['id'] as String,
              ),
            );
            return null;
          case 'maintenance':
            return null;
        }
        fail('Unexpected method ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await AndroidReminderRuntime(db).update();
      expect(submitted, [events.last.id]);
    },
  );

  test('device reconciliation no-ops, updates and cancels', () async {
    final transport = _MemoryTransport();
    final scheduler = ReminderScheduler(transport);
    final first = plan([exam('one', start)]);
    await scheduler.apply(first);
    expect(transport.written, 2);
    await scheduler.apply(first);
    expect(transport.calls, 1);
    final moved = plan([
      exam('one', start.subtract(const Duration(minutes: 20))),
    ]);
    expect(moved.map((entry) => entry.id), first.map((entry) => entry.id));
    await scheduler.apply(moved);
    expect(transport.calls, 2);
    expect(transport.written, 4);
    await scheduler.apply([]);
    expect(transport.state, isEmpty);
    expect(transport.calls, 3);
  });

  test(
    'Android keeps a delayed real event eligible until its grace expires',
    () async {
      const grace = Duration(minutes: 30);
      final transport = _MemoryTransport();
      final scheduler = ReminderScheduler(transport);
      final entry = plan(
        [exam('near', start)],
        withRules: ReminderRules(
          enabled: true,
          offsets: {
            ReminderKind.exam: [0],
          },
        ),
      ).single;
      await scheduler.apply(
        [entry],
        now: start.add(const Duration(minutes: 21)),
        recoverRecent: true,
        lateWindow: grace,
        elapsedEventWindow: grace,
      );
      expect(transport.state, {entry.id: entry.token});
      await scheduler.apply(
        [entry],
        now: start.add(grace),
        recoverRecent: true,
        lateWindow: grace,
        elapsedEventWindow: grace,
      );
      expect(transport.state, isEmpty);
    },
  );
}

class _MemoryTransport implements ReminderTransport {
  final state = <String, String>{};
  int calls = 0;
  int written = 0;

  @override
  Future<Map<String, String>> scheduled() async => Map.of(state);

  @override
  Future<void> reconcile({
    required List<String> cancel,
    required List<ReminderEntry> upsert,
  }) async {
    calls++;
    for (final id in cancel) {
      state.remove(id);
    }
    for (final entry in upsert) {
      state[entry.id] = entry.token;
    }
    written += upsert.length;
  }
}
