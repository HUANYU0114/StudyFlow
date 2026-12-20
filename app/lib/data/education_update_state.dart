import 'dart:io';

import '../domain/business_notice.dart';
import '../domain/item_timing.dart';
import '../integrations/education_boundary.dart';
import 'device_notice_settings.dart';
import 'local_database.dart';
import 'notice_repository.dart';

class EducationUpdateState {
  const EducationUpdateState({
    this.enabled = false,
    this.multiplier = 1,
    this.lastSuccess,
    this.lastConnected,
    this.lastFailure,
    this.failureKind,
    this.loginRestriction,
    this.lastAttempt,
    this.nextDueAt,
    this.retryNotBefore,
    this.phase,
    this.automaticConsent = false,
    this.blocked,
    this.authenticatedOnce = false,
  });

  factory EducationUpdateState.from(Map<String, Object?> json) =>
      EducationUpdateState(
        enabled: json['enabled'] == true,
        multiplier: json['multiplier'] == 2 || json['multiplier'] == 4
            ? json['multiplier'] as int
            : 1,
        lastSuccess: json['lastSuccess'] as int?,
        lastConnected: json['lastConnected'] as int?,
        lastFailure: json['lastFailure'] as String?,
        failureKind: json['failureKind'] as String?,
        loginRestriction: json['loginRestriction'] as bool?,
        lastAttempt: json['lastAttempt'] as int?,
        nextDueAt: json['nextDueAt'] as int?,
        retryNotBefore: json['retryNotBefore'] as int?,
        phase: json['phase'] as String?,
        automaticConsent: json['automaticConsent'] == true,
        blocked: json['blocked'] as String?,
        authenticatedOnce:
            json['authenticatedOnce'] == true || json['lastSuccess'] != null,
      );

  final bool enabled;
  final int multiplier;
  final int? lastSuccess;
  final int? lastConnected;
  final String? lastFailure;
  final String? failureKind;
  // Older builds did not distinguish a login timeout from a rejected read.
  final bool? loginRestriction;
  final int? lastAttempt;
  final int? nextDueAt;
  final int? retryNotBefore;
  final String? phase;
  bool get inFlight => const {
    'running',
    'authenticating',
    'refreshing',
    'collecting',
    'comparing',
  }.contains(phase);
  bool get canSchedule =>
      automatic &&
      authenticatedOnce &&
      !requiresUserLogin &&
      blocked != 'restricted';
  int get eligibleAt {
    final due = nextDueAt ?? 0;
    final retry = retryNotBefore ?? 0;
    return due > retry ? due : retry;
  }

  final bool automaticConsent;
  bool get automatic => enabled && automaticConsent;
  final String? blocked;
  final bool authenticatedOnce;

  // An expired business session can be restored by the official login window.
  // Explicit sign-out still requires the user to sign in first.
  bool get requiresUserLogin =>
      blocked == 'authentication' && failureKind != 'authentication';

  bool due(DateTime now) =>
      enabled &&
      !requiresUserLogin &&
      (nextDueAt ?? 0) <= now.millisecondsSinceEpoch;

  bool automaticDue(DateTime now) =>
      canSchedule && eligibleAt <= now.millisecondsSinceEpoch;

  bool accessRestricted(DateTime now) =>
      failureKind == 'restricted' &&
      (retryNotBefore ?? 0) > now.millisecondsSinceEpoch;

  Duration interval(DateTime now) {
    final minute = now.hour * 60 + now.minute;
    final weekend = now.weekday >= DateTime.saturday;
    final minutes = minute < 30 || minute >= 8 * 60 ? (weekend ? 60 : 30) : 180;
    return Duration(minutes: minutes * multiplier);
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'multiplier': multiplier,
    'lastSuccess': lastSuccess,
    'lastConnected': lastConnected,
    'lastFailure': lastFailure,
    'failureKind': failureKind,
    if (failureKind == 'restricted') 'loginRestriction': loginRestriction,
    'lastAttempt': lastAttempt,
    'nextDueAt': nextDueAt,
    'retryNotBefore': retryNotBefore,
    'phase': phase,
    'automaticConsent': automaticConsent,
    'blocked': blocked,
    'authenticatedOnce': authenticatedOnce,
  };
}

class EducationUpdateRepository {
  const EducationUpdateRepository(this.database, {bool? android})
    : _android = android;
  final bool? _android;
  final StudyFlowDatabase database;
  DeviceNoticeSettings get _store => DeviceNoticeSettings(database);
  static const _key = 'education-update';

  Future<EducationUpdateState> read() async =>
      EducationUpdateState.from(await _store.read(_key));

  Future<EducationUpdateState> initializeSchedule() =>
      database.transaction(() async {
        final raw = await _store.read(_key);
        final state = EducationUpdateState.from(raw);
        if (raw.containsKey('nextDueAt')) return state;
        final success = state.lastSuccess;
        final attempt = state.lastAttempt;
        final migrated = {
          ...state.toJson(),
          'nextDueAt': success == null ? null : _deadline(state, success),
          'retryNotBefore':
              state.failureKind != null &&
                  attempt != null &&
                  attempt > (success ?? 0)
              ? _deadline(state, attempt)
              : null,
        };
        await _store.write(_key, migrated);
        return EducationUpdateState.from(migrated);
      });

  int _deadline(EducationUpdateState state, int from) =>
      from +
      state.interval(DateTime.fromMillisecondsSinceEpoch(from)).inMilliseconds;

  Future<void> configure(
    bool enabled,
    int multiplier, {
    Set<EducationDataset>? datasets,
  }) => database.transaction(() async {
    if (!const {1, 2, 4}.contains(multiplier)) {
      throw ArgumentError.value(multiplier);
    }
    if (datasets?.isEmpty == true) {
      throw ArgumentError('At least one education dataset is required.');
    }
    final current = await initializeSchedule();
    final settings = {
      ...current.toJson(),
      'enabled': enabled,
      'automaticConsent': enabled,
      'multiplier': multiplier,
    };
    if (current.lastSuccess case final int anchor
        when current.multiplier != multiplier) {
      settings['nextDueAt'] = _deadline(
        EducationUpdateState.from(settings),
        anchor,
      );
    }
    await _store.write(_key, settings);
    if (datasets != null) {
      await _store.write('education-update-scopes', {
        for (final kind in EducationDataset.values)
          kind.name: datasets.contains(kind),
      });
    }
  });

  Future<Set<EducationDataset>> scopes() async {
    final settings = await _store.read('education-update-scopes');
    return {
      for (final kind in EducationDataset.values)
        if (settings[kind.name] != false) kind,
    };
  }

  Future<void> configureScope(EducationDataset dataset, bool enabled) =>
      database.transaction(() async {
        final current = await scopes();
        if (!enabled && current.length == 1 && current.contains(dataset)) {
          throw ArgumentError('At least one education dataset is required.');
        }
        await _store.write('education-update-scopes', {
          for (final kind in EducationDataset.values)
            kind.name: kind == dataset ? enabled : current.contains(kind),
        });
      });

  Future<EducationUpdateState?> beginAutomatic(
    DateTime now, {
    bool immediate = false,
  }) => database.transaction(() async {
    final current = await initializeSchedule();
    if (!current.authenticatedOnce ||
        current.requiresUserLogin ||
        current.accessRestricted(now) ||
        (!immediate && !current.automaticDue(now))) {
      return null;
    }
    await _patch(current, {
      'lastAttempt': now.millisecondsSinceEpoch,
      'phase': 'running',
      'lastFailure': null,
      'failureKind': null,
      'blocked': null,
      // Keep the fired job's eligibility stable while its reader is running.
      if (!(_android ?? Platform.isAndroid) || immediate)
        'retryNotBefore': null,
    });
    return current;
  });

  Future<void> setStage(DateTime started, String stage, List<String> trace) =>
      database.transaction(() async {
        final current = await read();
        if (current.lastAttempt != started.millisecondsSinceEpoch ||
            !current.inFlight) {
          return;
        }
        await _patch(current, {'phase': stage});
        await recordRun(trace);
      });

  Future<bool> finishAttempt(
    DateTime started,
    DateTime now,
    bool cancelled,
    List<String> trace, {
    bool notifyFailure = false,
  }) => database.transaction(() async {
    final current = await read();
    if (current.lastAttempt != started.millisecondsSinceEpoch) return false;
    final failed = current.inFlight && !cancelled;
    final kind = current.failureKind ?? 'data';
    if (current.inFlight) {
      await _patch(current, {
        'phase': cancelled ? 'pending' : 'failed',
        if (failed) ...{
          'lastFailure': current.lastFailure ?? '更新未完整完成',
          'failureKind': kind,
        },
        if (failed || current.failureKind == 'restricted')
          'retryNotBefore': _deadline(current, now.millisecondsSinceEpoch),
      });
    }
    await recordRun(trace);
    if (!failed ||
        !notifyFailure ||
        !current.automatic ||
        database.schemaVersion < 9) {
      return false;
    }
    // The explicit authentication branch has already recorded its own notice.
    if (kind == 'authentication') return true;
    final notice = BusinessNotice.event(
      kind: NoticeKind.education,
      type: 'automatic-update-$kind',
      identity: 'official-education',
      change: civilKey(now),
      title: switch (kind) {
        'official_login' => '教务官方登录未完成，请打开学序继续',
        'restricted' when current.blocked == 'restricted' =>
          '学校限制了访问，已暂停自动更新，请稍后在学序确认',
        'restricted' => '教务更新受访问限制，已安排稍后重试',
        'timeout' => '教务自动更新超时，请打开学序查看',
        _ => '教务自动更新未完成，请打开学序查看',
      },
      now: now,
    );
    final notices = NoticeRepository(database);
    if ((await notices.list(now)).any((entry) => entry.id == notice.id)) {
      return false;
    }
    await notices.merge([notice], now);
    return true;
  });

  Future<void> recoverInterrupted() => database.transaction(() async {
    final current = await initializeSchedule();
    if (!current.inFlight) return;
    await _patch(current, {'phase': 'pending'});
    await recordRun(['上次教务更新中断，等待补更。']);
  });

  Future<void> authenticated({
    DateTime? now,
    bool verifiedOfficialLogin = false,
  }) => database.transaction(() async {
    final current = await initializeSchedule();
    final loginOnly =
        current.loginRestriction ??
        (current.lastFailure == '学校页面限制了访问' && !current.inFlight);
    if (current.blocked == 'restricted' &&
        (!verifiedOfficialLogin ||
            (!loginOnly && current.accessRestricted(now ?? DateTime.now())))) {
      // Record a verified sign-in independently of the data-read cooldown.
      if (verifiedOfficialLogin) {
        await _patch(current, {
          'authenticatedOnce': true,
          'lastConnected': (now ?? DateTime.now()).millisecondsSinceEpoch,
        });
      }
      return;
    }
    final recovered =
        current.blocked == 'authentication' ||
        (verifiedOfficialLogin && current.failureKind == 'restricted');
    await _patch(current, {
      'authenticatedOnce': true,
      'lastConnected': now?.millisecondsSinceEpoch ?? current.lastConnected,
      if (recovered) ...{
        if (!current.inFlight) 'phase': 'pending',
        'blocked': null,
        'lastFailure': null,
        'failureKind': null,
        'retryNotBefore': null,
      },
    });
  });

  Future<void> signedOut() => database.transaction(() async {
    final current = await initializeSchedule();
    await _patch(current, {
      'blocked': 'authentication',
      'failureKind': null,
      'lastFailure': null,
      'retryNotBefore': null,
      'phase': 'pending',
    });
  });

  Future<void> imported(DateTime now) => database.transaction(() async {
    final current = await initializeSchedule();
    final success = now.millisecondsSinceEpoch;
    await _patch(current, {
      'lastSuccess': success,
      'lastConnected': current.lastConnected ?? success,
      'nextDueAt': _deadline(current, success),
      'retryNotBefore': null,
      'blocked': null,
      'lastFailure': null,
      'failureKind': null,
      'phase': 'succeeded',
      'authenticatedOnce': true,
    });
  });

  Future<void> observed(EducationPageResult result, DateTime now) =>
      database.transaction(() async {
        if (result.available ||
            result.status == 'partial' && !result.stopsCollection ||
            result.status == 'cancelled') {
          return;
        }
        final current = await initializeSchedule();
        if (current.blocked == 'restricted' &&
            !result.restricted &&
            current.accessRestricted(now)) {
          return;
        }
        final type = switch (result) {
          _ when result.status == 'login_incomplete' => 'official_login',
          _ when result.requiresManualAuthentication => 'authentication',
          _ when result.restricted => 'restricted',
          _ when result.status == 'http_error' => 'http',
          _
              when result.status == 'timeout' ||
                  result.status == 'update_timeout' =>
            'timeout',
          _ when result.networkFailure => 'network',
          _ when result.needsLogin => 'session',
          _ => 'data',
        };
        final blocked = switch (type) {
          'restricted' when _android ?? Platform.isAndroid => 'restricted',
          'authentication' || 'official_login' => 'authentication',
          _ => current.blocked,
        };
        await _patch(current, {
          'lastFailure': result.message,
          'failureKind': type,
          if (type == 'restricted') 'loginRestriction': result.stage == '官方登录',
          'blocked': blocked,
          if (type == 'restricted')
            'retryNotBefore': _deadline(current, now.millisecondsSinceEpoch),
        });
        if (type != 'authentication' ||
            current.blocked == type ||
            !current.authenticatedOnce) {
          return;
        }
        if (database.schemaVersion < 9) return;
        await NoticeRepository(database).merge([
          BusinessNotice.event(
            kind: NoticeKind.education,
            type: type,
            identity: 'official-education',
            change: civilKey(now),
            title: '教务会话需要重新登录',
            now: now,
          ),
        ], now);
      });

  Future<List<String>> lastRun() async {
    final data = await _store.read('education-update-result');
    return (data['results'] as List? ?? const []).whereType<String>().toList();
  }

  Future<void> recordRun(List<String> results) =>
      _store.write('education-update-result', {'results': results});

  Future<void> _patch(
    EducationUpdateState state,
    Map<String, Object?> values,
  ) => _store.write(_key, {...state.toJson(), ...values});
}
