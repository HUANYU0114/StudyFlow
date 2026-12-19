import 'dart:async';

import 'package:flutter/services.dart';

import '../data/academic_repository.dart';
import '../data/device_notice_settings.dart';
import '../data/local_database.dart';
import '../data/grade_notice_presentation.dart';
import '../data/local_repositories.dart';
import '../data/notice_repository.dart';
import '../domain/reminder_message.dart';
import '../domain/reminders.dart';
import 'reminder_runtime.dart';

class WindowsReminderRuntime {
  WindowsReminderRuntime(this.database);
  static const testClickTarget = 'windowsTestNotification';
  static const _channel = MethodChannel('app.studyflow.desktop/reminders');
  static const _rules = 'windows-reminder-rules';
  static const _history = 'windows-reminder-displays';
  final StudyFlowDatabase database;
  DeviceNoticeSettings get _settings => DeviceNoticeSettings(database);
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _attempts = <String, int>{};
  final _pendingShown = <String, ReminderMessage>{};
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool _closed = false;
  void Function(Map<String, dynamic>)? openItem;

  void start() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'clockChanged':
          kick();
        case 'opened':
          if (call.arguments is Map) {
            openItem?.call(Map<String, dynamic>.from(call.arguments as Map));
          }
        case 'shown':
          if (call.arguments case final String receipt when receipt != 'test') {
            await _shown(receipt);
          }
      }
    });
    _subscriptions.addAll([
      DriftLocalItemRepository(database).watchActive().listen((_) => kick()),
      AcademicRepository(database).watch().listen((_) => kick()),
      NoticeRepository(database).watch().listen((_) => kick()),
    ]);
    kick();
  }

  Future<ReminderRules> rules() async =>
      ReminderRules.fromJson(await _settings.read(_rules));

  Future<void> save(ReminderRules rules) async {
    await _settings.write(_rules, rules.toJson());
    if (!rules.enabled) {
      _pendingShown.clear();
      await _channel.invokeMethod<void>('reset');
    }
    kick();
  }

  static Future<void> openNotificationSettings() =>
      _channel.invokeMethod<void>('notificationSettings');

  Future<void> testNotification() => postTestNotification('学序 · 本机测试提醒');

  static Future<void> postTestNotification(String title) async {
    if (await _channel.invokeMethod<bool>('post', {
          'id': 'test',
          'title': title,
          'target': {testClickTarget: true},
        }) !=
        true) {
      throw StateError('Windows Shell did not accept the notification.');
    }
  }

  void kick() {
    if (_closed) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), () {
      unawaited(update().catchError((Object _) {}));
    });
  }

  void dispose() {
    _closed = true;
    _pendingShown.clear();
    _timer?.cancel();
    _channel.setMethodCallHandler(null);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }

  Future<void> _shown(String key) => database.transaction(() async {
    final now = DateTime.now();
    final entries = await _settings.read(_history);
    final old = now.subtract(const Duration(days: 2)).millisecondsSinceEpoch;
    entries.removeWhere((_, value) => value is! int || value < old);
    entries[key] = now.millisecondsSinceEpoch;
    await _settings.write(_history, entries);
    final message = _pendingShown.remove(key);
    if (message != null) {
      await NoticeRepository(database).recordReminders([message.receipt], now);
    }
  });

  Future<void> update() {
    final run = _tail.then((_) => _reconcile());
    _tail = run.catchError((Object _) {});
    return run;
  }

  Future<void> _reconcile() async {
    if (_closed) return;
    final rules = await this.rules();
    if (!rules.enabled) return;
    final timerBeforeRun = _timer;
    var next = const Duration(hours: 6);
    try {
      final now = DateTime.now();
      final stamp = now.millisecondsSinceEpoch;
      final history = await _settings.read(_history);
      _attempts.removeWhere((_, last) => stamp - last > 120000 || stamp < last);
      _pendingShown.removeWhere((key, _) => !_attempts.containsKey(key));
      final plan = await buildReminderPlan(
        database,
        rules,
        clock: () => now.subtract(const Duration(minutes: 2)),
      );
      final records = await NoticeRepository(
        database,
      ).listForDelivery(now, rules);
      final titles = await GradeNoticePresentation(database).titles(records);
      final recent = now
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      // A zero-minute reminder is never in the future once due. Accept it
      // within the same short Windows lookback as other delayed reminders.
      final scheduled = {
        for (final entry in plan)
          if (!entry.expiredTodo(now) && !entry.at.isAfter(now) && now.difference(entry.at).inMinutes < 2)
            entry.token: ReminderMessage(entry, now),
      };
      final receiptIds = scheduled.values.map((e) => e.receipt.id).toSet();
      final notifications =
          <({String id, String title, Map<String, Object?> target})>[
            for (final MapEntry(key: key, value: message) in scheduled.entries)
              (id: key, title: message.live, target: {
                'kind': message.entry.kind.name,
                'day': message.entry.day,
                'itemId': message.entry.item,
                if (message.entry.instance != null) 'instanceId': message.entry.instance,
              }),
            for (final notice in records.reversed)
              if (notice.observedAt >= recent &&
                  !receiptIds.contains(notice.id))
                (
                  id: notice.id,
                  title: titles[notice.id] ?? notice.title,
                  target: {'noticeId': notice.id},
                ),
          ];
      final due = notifications
          .where((entry) => !history.containsKey(entry.id))
          .toList();
      final selected = due
          .where((entry) => !_attempts.containsKey(entry.id))
          .firstOrNull;
      if (selected != null) {
        if (scheduled[selected.id] case final message?) {
          if (message.entry.kind == ReminderKind.todo) {
            final current = await buildReminderPlan(database, rules,
                lookback: const Duration(minutes: 2));
            if (!current.any((entry) => entry.registration == message.entry.registration &&
                !entry.expiredTodo(DateTime.now()))) {
              next = const Duration(seconds: 1);
              return;
            }
          }
          _pendingShown[selected.id] = message;
        }
        final accepted = await _channel.invokeMethod<bool>('post', {
          'id': selected.id,
          'title': selected.title,
          'target': selected.target,
        });
        if (accepted == true) {
          _attempts[selected.id] = stamp;
        } else {
          _pendingShown.remove(selected.id);
        }
        next = const Duration(seconds: 45);
      } else if (due.isNotEmpty) {
        next = const Duration(minutes: 2);
      }
      final future = plan.where((entry) => entry.at.isAfter(now)).firstOrNull;
      if (future != null && future.at.difference(now) < next) {
        next = future.at.difference(now);
      }
    } finally {
      // A refresh requested during this run already owns the next timer.
      if (!_closed && identical(_timer, timerBeforeRun)) {
        _timer?.cancel();
        _timer = Timer(
          next,
          () => unawaited(update().catchError((Object _) {})),
        );
      }
    }
  }
}
