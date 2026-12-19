import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/reminder_runtime.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/reminders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.studyflow.mobile/reminders');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late StudyFlowDatabase db;
  late AndroidReminderRuntime runtime;
  late Map<String, Map<String, dynamic>> scheduled;
  late List<String> operations;
  late DateTime start;
  late StreamController<void> updates;

  LocalItem todo(int minutes, {String id = 'n03-todo'}) {
    final at = start.add(Duration(minutes: minutes));
    return LocalItem(
      id: id,
      kind: ItemKind.todo,
      title: 'fixture',
      source: ItemSource.manual,
      precision: TimePrecision.minute,
      completeness: DataCompleteness.complete,
      civilDate: civilKey(at),
      startsAtUtcMs: at.millisecondsSinceEpoch,
      updatedAtUtcMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  setUp(() {
    db = StudyFlowDatabase(NativeDatabase.memory());
    runtime = AndroidReminderRuntime(db);
    scheduled = {};
    operations = [];
    updates = StreamController.broadcast();
    start = DateTime.now();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'rules':
          return jsonEncode(
            ReminderRules(
              enabled: true,
              offsets: const {
                ReminderKind.todo: [0],
              },
            ).toJson(),
          );
        case 'scheduled':
          return {
            for (final x in scheduled.entries)
              x.key: x.value['registration'] as String,
          };
        case 'reconcile':
          final args = call.arguments as Map;
          for (final id in args['cancel'] as List) {
            operations.add('cancel');
            scheduled.remove(id);
          }
          for (final raw in args['upsert'] as List) {
            operations.add('upsert');
            final entry = jsonDecode(raw as String) as Map<String, dynamic>;
            scheduled[entry['id'] as String] = entry;
          }
          return 0;
        case 'takeReceipts':
          return '{}';
        case 'pendingBusinessIds':
          return <String>[];
        case 'maintenance':
          updates.add(null);
          return null;
        default:
          fail('unexpected method ${call.method}');
      }
    });
  });
  tearDown(() async {
    runtime.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await db.close();
    await updates.close();
  });

  test('backgrounding immediately flushes a pending change once', () async {
    await DriftLocalItemRepository(db).add(todo(120));
    final completed = updates.stream.first;
    runtime.kick();
    runtime.flushPending();
    runtime.flushPending();
    await completed.timeout(const Duration(seconds: 3));
    expect(operations, ['upsert']);
    expect(scheduled.values.single['at'], todo(120).startsAtUtcMs);
  });

  test(
    'sync add, edit, replay and tombstone reconcile Android from Drift watches',
    () async {
      final sender = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(sender.close);
      final from = LocalSync(sender);
      final to = LocalSync(db);
      final id = await from.deviceId();
      await from.configurePrimary(id);
      await to.configurePrimary(id);
      final source = DriftLocalItemRepository(sender);
      runtime.start();
      Future<void> nextUpdate() =>
          updates.stream.first.timeout(const Duration(seconds: 6));
      await nextUpdate();
      Future<void> sync() async {
        final update = nextUpdate();
        await to.apply(await from.exportAfter(await to.checkpoint()));
        await update;
      }

      await source.add(todo(120));
      await sync();
      final key = scheduled.keys.single;
      final token = scheduled[key]!['token'];
      expect(await source.update(todo(180)), isTrue);
      await sync();
      expect(scheduled.keys.single, key);
      expect(scheduled[key]!['token'], isNot(token));
      expect(scheduled[key]!['at'], todo(180).startsAtUtcMs);
      await to.apply(await from.exportAfter({}));
      await runtime.update();
      expect(operations, ['upsert', 'upsert']);
      expect(
        await source.markDeleted(
          'n03-todo',
          DateTime.now().millisecondsSinceEpoch,
        ),
        isTrue,
      );
      await sync();
      expect(scheduled, isEmpty);
      expect(operations, ['upsert', 'upsert', 'cancel']);
    },
  );

  test(
    'completed todo is cancelled; reopening rebuilds its current registration',
    () async {
      final repo = DriftLocalItemRepository(db);
      await repo.add(todo(90));
      await runtime.update();
      final first = scheduled.values.single;
      final changed = DateTime.now().millisecondsSinceEpoch + 100;
      expect(
        await repo.setTodoCompletion('n03-todo', null, true, changed),
        true,
      );
      await runtime.update();
      expect(scheduled, isEmpty);
      expect(
        await repo.setTodoCompletion('n03-todo', null, false, changed + 1),
        true,
      );
      await runtime.update();
      expect(
        scheduled.values.single['todoRevision'],
        greaterThan(first['todoRevision'] as int),
      );
      expect(scheduled.values.single['token'], first['token']);
    },
  );
  test(
    'restart excludes expired tasks and still maintains unchanged alarms',
    () async {
      final items = DriftLocalItemRepository(db);
      for (final minutes in [-180, -31, -10, 90]) {
        await items.add(todo(minutes, id: 'task-$minutes'));
      }
      await runtime.update();
      expect(
        scheduled.values.map((e) => e['itemId']),
        unorderedEquals(['task-90']),
      );
      final completed = updates.stream.first;
      await AndroidReminderRuntime(db).update();
      await completed.timeout(const Duration(seconds: 3));
      expect(operations, ['upsert']);
    },
  );
}
