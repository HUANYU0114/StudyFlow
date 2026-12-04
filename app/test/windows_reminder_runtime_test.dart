import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/windows_reminder_runtime.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/domain/business_notice.dart';
import 'package:studyflow/domain/reminders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows test notifications carry a distinct click target', () async {
    const channel = MethodChannel('app.studyflow.desktop/reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'post');
      expect(call.arguments, {
        'id': 'test',
        'title': 'Fixture test',
        'target': {WindowsReminderRuntime.testClickTarget: true},
      });
      return true;
    });
    await WindowsReminderRuntime.postTestNotification('Fixture test');
  });

  test('a refresh requested during a Windows post runs promptly', () async {
    final database = StudyFlowDatabase(NativeDatabase.memory());
    final runtime = WindowsReminderRuntime(database);
    final channel = const MethodChannel('app.studyflow.desktop/reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() async {
      runtime.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await database.close();
    });

    final now = DateTime.now();
    BusinessNotice event(String title) => BusinessNotice.event(
      kind: NoticeKind.course,
      type: 'change',
      identity: title,
      change: title,
      title: title,
      now: now,
    );
    final original = event('First notice');
    final next = event('New notice');
    final repository = NoticeRepository(database);
    await runtime.save(ReminderRules(enabled: true));
    await repository.merge([original], now);

    final firstPost = Completer<void>();
    final releaseFirstPost = Completer<bool>();
    final nextPost = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'post');
      final id = (call.arguments as Map)['id'];
      if (id == original.id) {
        firstPost.complete();
        return releaseFirstPost.future;
      }
      expect(id, next.id);
      nextPost.complete();
      return true;
    });

    await firstPost.future.timeout(const Duration(seconds: 5));
    await repository.merge([next], now);
    runtime.kick();
    releaseFirstPost.complete(true);
    await nextPost.future.timeout(const Duration(seconds: 3));
  });
}
