import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../data/academic_repository.dart';
import '../data/local_database.dart';
import '../data/local_repositories.dart';
import '../data/notice_repository.dart';
import '../data/grade_notice_presentation.dart';
import '../domain/business_notice.dart';
import '../domain/reminder_message.dart';
import '../domain/reminders.dart';

class AndroidReminderRuntime implements ReminderTransport {
  AndroidReminderRuntime(this.database);

  static const _channel = MethodChannel('app.studyflow.mobile/reminders');
  // Match the native receiver's allowance for Android's inexact delivery.
  static const _lateWindow = Duration(minutes: 30);
  final StudyFlowDatabase database;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _pending;
  Future<void> _tail = Future.value();
  bool _disposed = false;
  bool failed = false;

  void start() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'runReminder') await update();
    });
    _subscriptions.add(
      DriftLocalItemRepository(database).watchActive().listen((_) => kick()),
    );
    _subscriptions.add(
      AcademicRepository(database).watch().listen((_) => kick()),
    );
    _subscriptions.add(
      NoticeRepository(database).watch().listen((_) => kick()),
    );
    kick();
  }

  void kick() {
    if (_disposed) return;
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 400), () {
      unawaited(update().catchError((Object _) {}));
    });
  }

  // Do not strand a just-edited reminder in the debounce timer on backgrounding.
  void flushPending() {
    if (_disposed || _pending?.isActive != true) return;
    _pending?.cancel();
    unawaited(update().catchError((Object _) {}));
  }

  void dispose() {
    _disposed = true;
    _pending?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _channel.setMethodCallHandler(null);
  }

  Future<void> update() {
    final next = _tail.then((_) async {
      if (_disposed) return;
      final rules = await readRules();
      try {
        final now = DateTime.now();
        final plan = await buildReminderPlan(
          database,
          rules,
          clock: () => now,
          lookback: _lateWindow,
        );
        await ReminderScheduler(this).apply(
          plan,
          now: now,
          recoverRecent: true,
          lateWindow: _lateWindow,
          elapsedEventWindow: _lateWindow,
        );
        await _reconcileNotices(rules, plan);
      } finally {
        await _channel.invokeMethod<void>('maintenance');
      }
      failed = false;
    });
    _tail = next.catchError((Object _) {
      failed = true;
    });
    return next;
  }

  Future<void> _reconcileNotices(ReminderRules rules, List<ReminderEntry> plan) async {
    final now = DateTime.now();
    final repository = NoticeRepository(database);
    final raw = await _channel.invokeMethod<String>('takeReceipts') ?? '{}';
    final receipts = (jsonDecode(raw) as Map).cast<String, Object?>();
    final confirmed = <String, String>{};
    final recorded = <BusinessNotice>[];
    final shared = <String>{};
    for (final MapEntry(key: key, value: value) in receipts.entries) {
      if (value is! Map) continue;
      final message = ReminderMessage.fromReceipt(value);
      if (message == null) continue;
      final entry = message.receipt;
      if (entry.kind == NoticeKind.todo || message.entry.milestone != null) {
        shared.add(entry.id);
      }
      recorded.add(entry);
      confirmed[key] = entry.id;
    }
    if (recorded.isNotEmpty) {
      await repository.recordReminders(recorded, now, shared: shared);
      await _channel.invokeMethod<void>('ackReceipts', confirmed);
    }
    if (!rules.enabled) return;
    final recent = now
        .subtract(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    // A synchronized receipt can arrive before this device's own alarm.
    // Let that alarm own the notification, not the business-change channel.
    final scheduled = {
      for (final entry in plan)
        if ((entry.kind == ReminderKind.todo || entry.milestone != null) &&
            !entry.at.isAfter(now) && now.difference(entry.at) < _lateWindow)
          ReminderMessage(entry, now).receipt.id,
    };
    final pending = (await repository.listForDelivery(
      now,
      rules,
    )).where((entry) => entry.observedAt >= recent && !scheduled.contains(entry.id)).toList();
    final remaining =
        (await _channel.invokeListMethod<String>('pendingBusinessIds', [
                  for (final entry in pending) entry.id,
                ]) ??
                const <String>[])
            .toSet();
    final undelivered = pending
        .where((entry) => remaining.contains(entry.id))
        .toList();
    final titles = await GradeNoticePresentation(database).titles(undelivered);
    final encoded = undelivered.map((entry) {
      final title = titles[entry.id];
      return jsonEncode({
        ...entry.toJson(),
        if (title != null && title.length <= 160) 'title': title,
      });
    }).toList();
    for (var offset = 0; offset < encoded.length; offset += 64) {
      await _channel.invokeMethod<void>(
        'businessNotices',
        encoded.skip(offset).take(64).toList(),
      );
    }
  }

  static Future<ReminderRules> readRules() async => ReminderRules.fromJson(
    (jsonDecode(await _channel.invokeMethod<String>('rules') ?? '{}') as Map)
        .cast<String, Object?>(),
  );

  Future<void> saveRules(ReminderRules rules) async {
    await _channel.invokeMethod<void>('saveRules', jsonEncode(rules.toJson()));
    await update();
  }

  static Future<Map<String, Object?>> status() async =>
      await _channel.invokeMapMethod<String, Object?>('status') ?? {};

  static Future<void> nativeAction(String action) =>
      _channel.invokeMethod<void>(action);

  static Future<void> setPendingNotifications(bool value) =>
      _channel.invokeMethod<void>('educationPendingNotifications', value);

  static Future<void> openChannel(String kind) =>
      _channel.invokeMethod<void>('openChannel', kind);

  @override
  Future<Map<String, String>> scheduled() async =>
      await _channel.invokeMapMethod<String, String>('scheduled') ?? {};

  @override
  Future<void> reconcile({
    required List<String> cancel,
    required List<ReminderEntry> upsert,
  }) async {
    var totalFailures = 0;
    for (
      var index = 0;
      index < cancel.length || index < upsert.length;
      index += 250
    ) {
      final failures = await _channel.invokeMethod<int>('reconcile', {
        'cancel': cancel.skip(index).take(250).toList(),
        'upsert': [
          for (final entry in upsert.skip(index).take(250))
            jsonEncode({
              ...entry.toJson(),
              'token': entry.token,
              'registration': entry.registration,
            }),
        ],
      });
      totalFailures += failures ?? 1;
    }
    if (totalFailures != 0) throw StateError('Reminder registration failed');
  }
}

Future<List<ReminderEntry>> buildReminderPlan(
  StudyFlowDatabase database,
  ReminderRules rules, {
  DateTime Function() clock = DateTime.now,
  Duration lookback = Duration.zero,
}) async {
  if (!rules.enabled) return const [];
  return database.transaction(
    () async => const ReminderPlanner().plan(
      items: await DriftLocalItemRepository(database).listActive(),
      academic: await AcademicRepository(database).read(),
      rules: rules,
      now: clock(),
      lookback: lookback,
    ),
  );
}
