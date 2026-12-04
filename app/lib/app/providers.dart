import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'widget_runtime.dart';
import 'reminder_runtime.dart';
import 'windows_reminder_runtime.dart';
import '../data/academic_repository.dart';
import '../data/local_database.dart';
import '../data/device_notice_settings.dart';
import '../data/local_repositories.dart';
import '../domain/appearance.dart';
import '../domain/local_item.dart';
import '../domain/timetable_display.dart';
import '../integrations/education_boundary.dart';
import '../integrations/generated/platform_host.g.dart';

final databaseProvider = Provider<StudyFlowDatabase>((ref) {
  final database = StudyFlowDatabase.onDevice(() async {
    if (Platform.isAndroid) {
      const platform = MethodChannel('app.studyflow.mobile/sync-platform');
      await platform.invokeMethod<void>('awaitBackground');
    }
    return LocalStorageHostApi().readSupportDirectory();
  });
  ref.onDispose(() => unawaited(database.close()));
  return database;
});

final windowsReminderRuntimeProvider = Provider<WindowsReminderRuntime>((ref) {
  return WindowsReminderRuntime(ref.watch(databaseProvider));
});

final reminderRuntimeProvider = Provider<AndroidReminderRuntime>((ref) {
  return AndroidReminderRuntime(ref.watch(databaseProvider));
});

final widgetRuntimeProvider = Provider<WidgetRuntime>(
  (ref) => WidgetRuntime(ref.watch(databaseProvider)),
);

final localItemRepositoryProvider = Provider<LocalItemRepository>(
  (ref) => DriftLocalItemRepository(ref.watch(databaseProvider)),
);

final localItemsProvider = StreamProvider.autoDispose(
  (ref) => ref.watch(localItemRepositoryProvider).watchActive(),
);

final academicRepositoryProvider = Provider<AcademicRepository>(
  (ref) => AcademicRepository(ref.watch(databaseProvider)),
);

final academicSnapshotProvider = StreamProvider.autoDispose(
  (ref) => ref.watch(academicRepositoryProvider).watch(),
);

final appearanceRepositoryProvider = Provider<AppearanceRepository>(
  (ref) => DriftAppearanceRepository(ref.watch(databaseProvider)),
);

final educationCapabilityProvider = FutureProvider.autoDispose(
  (ref) => EducationBoundary().readCapability(),
);

final timetableDisplayProvider =
    AsyncNotifierProvider<TimetableDisplayController, TimetableDisplay>(
      TimetableDisplayController.new,
    );

class TimetableDisplayController extends AsyncNotifier<TimetableDisplay> {
  static const _key = 'timetable-display';

  @override
  Future<TimetableDisplay> build() async => TimetableDisplay.fromJson(
    await DeviceNoticeSettings(ref.watch(databaseProvider)).read(_key),
  );

  Future<bool> save(TimetableDisplay value) async {
    final previous = state.asData;
    if (previous == null || state.isLoading) return false;
    state = const AsyncLoading<TimetableDisplay>().copyWithPrevious(previous);
    try {
      await DeviceNoticeSettings(
        ref.read(databaseProvider),
      ).write(_key, value.toJson());
      state = AsyncData(value);
      return true;
    } catch (_) {
      state = previous;
      return false;
    }
  }
}

final appearanceProvider =
    AsyncNotifierProvider<AppearanceController, Appearance>(
      AppearanceController.new,
    );

class AppearanceController extends AsyncNotifier<Appearance> {
  @override
  Future<Appearance> build() => ref.watch(appearanceRepositoryProvider).read();

  Future<bool> updateAppearance(Appearance appearance) async {
    if (state.isLoading) return false;
    final previous = state.asData?.value;
    if (previous == null) return false;

    state = const AsyncLoading<Appearance>().copyWithPrevious(state);
    try {
      await ref.read(appearanceRepositoryProvider).save(appearance);
      state = AsyncData(appearance);
      return true;
    } catch (_) {
      state = AsyncData(previous);
      return false;
    }
  }
}
