import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'dav_client.dart';
import 'sync_pairing.dart';

enum SyncTrigger {
  startup,
  foreground,
  changed,
  poll,
  educationImport,
  online,
  manual,
}

enum SyncRunState { idle, syncing, waiting, offline, paused, failed }

class SyncScheduler {
  SyncScheduler({
    required Future<void> Function() run,
    Future<void> Function()? pauseProfile,
    Future<void> Function()? resumeProfile,
    this.debounce = const Duration(seconds: 10),
    this.foregroundInterval = const Duration(minutes: 5),
    this.initialBackoff = const Duration(seconds: 15),
    this.isPaused = false,
    this.onFailure,
    this.foregroundOnly = false,
    this.onBackoff,
    Duration remainingBackoff = Duration.zero,
  }) : _run = run,
       _pauseProfile = pauseProfile,
       _resumeProfile = resumeProfile,
       _notBefore = remainingBackoff;

  static Future<SyncScheduler> forSession(
    SyncSession session, {
    Future<void> Function()? afterSync,
    void Function(Object error)? onFailure,
    bool foregroundOnly = false,
    Duration remainingBackoff = Duration.zero,
    Future<void> Function(Duration)? onBackoff,
  }) async => SyncScheduler(
    run: () async {
      await session.sync();
      await afterSync?.call();
    },
    pauseProfile: session.pause,
    resumeProfile: session.unpause,
    isPaused: await session.paused(),
    onFailure: onFailure,
    foregroundOnly: foregroundOnly,
    remainingBackoff: remainingBackoff,
    onBackoff: onBackoff,
  );

  final Future<void> Function() _run;
  final Future<void> Function()? _pauseProfile;
  final Future<void> Function()? _resumeProfile;
  final void Function(Object error)? onFailure;
  final Future<void> Function(Duration)? onBackoff;
  final bool foregroundOnly;
  final Duration debounce;
  final Duration foregroundInterval;
  final Duration initialBackoff;
  final _events = StreamController<SyncRunState>.broadcast();
  final _clock = Stopwatch()..start();
  final _random = Random.secure();
  bool isPaused;
  bool _foreground = false;
  bool _online = true;
  bool _running = false;
  bool _closed = false;
  int _failures = 0;
  Duration _notBefore;
  Duration? _next;
  bool _nextChanged = false;
  Timer? _timer;
  Timer? _poll;
  Future<void>? _inFlight;

  Stream<SyncRunState> get states => _events.stream;

  void setForeground(bool value) {
    if (_closed || value == _foreground) return;
    _foreground = value;
    _poll?.cancel();
    if (_foreground) {
      _poll = Timer.periodic(
        foregroundInterval,
        (_) => trigger(SyncTrigger.poll),
      );
      trigger(SyncTrigger.foreground);
    } else if (foregroundOnly) {
      _timer?.cancel();
    }
  }

  void setOnline(bool value) {
    if (_closed || value == _online) return;
    _online = value;
    if (value) {
      trigger(SyncTrigger.online);
    } else {
      _timer?.cancel();
      _emit(SyncRunState.offline);
    }
  }

  void trigger(SyncTrigger reason) {
    if (_closed || isPaused) return;
    final changed = reason == SyncTrigger.changed;
    final delay = changed ? debounce : Duration.zero;
    if (_running && reason == SyncTrigger.manual && _next == null) return;
    final when = _clock.elapsed + delay;
    final queued = _next;
    if (queued == null ||
        when < queued ||
        changed && _nextChanged && queued > _clock.elapsed) {
      _next = when;
      _nextChanged = changed;
    }
    _schedule();
  }

  Future<void> pause() async {
    await _pauseProfile?.call();
    isPaused = true;
    _next = null;
    _nextChanged = false;
    _timer?.cancel();
    _emit(SyncRunState.paused);
  }

  Future<void> resume() async {
    await _resumeProfile?.call();
    isPaused = false;
    trigger(SyncTrigger.manual);
  }

  Future<void> runBackground() async {
    if (_closed || isPaused || !_online || _clock.elapsed < _notBefore) return;
    if (!_running) {
      _timer?.cancel();
      _inFlight = _execute();
    }
    await _inFlight;
  }

  void _schedule() {
    _timer?.cancel();
    final when = _next;
    if (_closed ||
        !_online ||
        isPaused ||
        _running ||
        when == null ||
        foregroundOnly && !_foreground) {
      return;
    }
    final due = when < _notBefore ? _notBefore : when;
    final remaining = due - _clock.elapsed;
    if (remaining > Duration.zero && _notBefore > _clock.elapsed) {
      _emit(SyncRunState.waiting);
    }
    _timer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      if (_closed ||
          !_online ||
          isPaused ||
          _running ||
          foregroundOnly && !_foreground) {
        return;
      }
      _inFlight = _execute();
    });
  }

  Future<void> _execute() async {
    _next = null;
    _nextChanged = false;
    _running = true;
    _emit(SyncRunState.syncing);
    try {
      await _run();
      _failures = 0;
      _notBefore = Duration.zero;
      if (!isPaused) _emit(SyncRunState.idle);
    } catch (error) {
      onFailure?.call(error);
      final failure = error is DavFailure ? error : null;
      final retry =
          failure?.status == 429 ||
          failure?.status == 503 ||
          error is SocketException ||
          error is HttpException ||
          error is TimeoutException;
      if (retry && !isPaused) {
        final delay = initialBackoff * (1 << min(_failures++, 6));
        final jitter = Duration(
          milliseconds: (delay.inMilliseconds * _random.nextDouble() / 4)
              .round(),
        );
        final supplied = failure?.retryAfter ?? Duration.zero;
        final backoff = supplied > delay + jitter ? supplied : delay + jitter;
        _notBefore = _clock.elapsed + backoff;
        _next ??= _notBefore;
        _emit(SyncRunState.waiting);
        await onBackoff?.call(backoff);
      } else if (!isPaused) {
        _emit(SyncRunState.failed);
      }
    } finally {
      _running = false;
      _schedule();
    }
  }

  void _emit(SyncRunState state) {
    if (!_closed) _events.add(state);
  }

  Future<void> close() async {
    _closed = true;
    _poll?.cancel();
    _timer?.cancel();
    await _inFlight;
    await _events.close();
  }
}
