import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/ui/pages/cloud_sync_page.dart';

void main() {
  testWidgets('opening unconfigured cloud settings only reads local storage', (
    tester,
  ) async {
    const channel = MethodChannel('app.studyflow.mobile/sync-storage');
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final memory = StudyFlowDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(memory.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(memory)],
        child: const MaterialApp(home: CloudSyncPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('WebDAV 目录地址'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('已配置同步空间'), findsNothing);
    expect(calls, ['read', 'read']);
    expect(tester.takeException(), isNull);
  });
}
