import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/providers.dart';
import 'app/reminder_runtime.dart';
import 'app/widget_runtime.dart';
import 'data/widget_data.dart';
import 'app/cloud_sync_runtime.dart';
import 'app/studyflow_app.dart';
import 'data/local_database.dart';
import 'data/sync/cloud/sync_vault.dart';
import 'data/sync/local_sync.dart';
import 'integrations/generated/platform_host.g.dart';

@pragma('vm:entry-point')
Future<void> syncBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('app.studyflow.mobile/sync-job');
  final database = StudyFlowDatabase.onDevice(
    LocalStorageHostApi().readSupportDirectory,
  );
  final runtime = CloudSyncRuntime(
    LocalSync(database),
    const PlatformSyncVault(),
  );
  bridge.setMethodCallHandler((call) async {
    if (call.method == 'cancel') {
      runtime.interruptTransport();
      unawaited(runtime.shutdown());
    }
  });
  try {
    final widgetOnly = await bridge.invokeMethod<bool>('widgetOnly') == true;
    try {
      if (!widgetOnly) await runtime.runBackground();
    } finally {
      try {
        await AndroidReminderRuntime(database).update();
      } finally {
        await WidgetRuntime.publishMobile(WidgetData(database), DateTime.now());
      }
    }
  } finally {
    await runtime.shutdown();
    runtime.dispose();
    await database.close();
    await bridge.invokeMethod<void>('finished');
  }
}

void main(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  // Native release smoke tests use the real runner and an isolated database.
  final smoke = Platform.isWindows && arguments.contains('--smoke-test');
  runApp(
    ProviderScope(
      overrides: [
        if (smoke)
          databaseProvider.overrideWith((ref) {
            final database = StudyFlowDatabase(NativeDatabase.memory());
            ref.onDispose(database.close);
            return database;
          }),
      ],
      child: StudyFlowApp(
        widgetsEnabled: !smoke,
        openWidgetSettings: arguments.contains('--widget-settings'),
      ),
    ),
  );
}
