import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import '../domain/daily_quotes.dart';
import '../domain/widget_projection.dart';
import '../data/academic_repository.dart';
import '../data/local_database.dart';
import '../data/local_repositories.dart';
import '../data/widget_data.dart';
import '../data/widget_ipc.dart';
import '../integrations/generated/platform_host.g.dart';

/// Android-only metadata. Keep the Windows envelope and IPC schema unchanged.
Map<String, Object?> mobileWidgetEnvelope(WidgetFeed snapshot, DateTime now) {
  final payload = widgetEnvelope(snapshot);
  final feed = payload['feed']! as Map<String, Object?>;
  feed['schedules'] = [
    for (final slot in snapshot.schedules)
      {...slot.toJson(), 'isCourse': slot.isCourse},
  ];
  payload['statements'] = widgetStatements(
    now,
    empty: snapshot.totalCandidates == 0,
  );
  return payload;
}

const mobileWidgetChannel = MethodChannel('app.studyflow.mobile/widget');
const desktopWidgetChannel = MethodChannel('app.studyflow.desktop/widget');

class WidgetRuntime {
  WidgetRuntime(
    StudyFlowDatabase database, {
    this.clock = DateTime.now,
    String? desktopExecutable,
  }) : data = WidgetData(database),
       _desktopExecutable = desktopExecutable ?? Platform.resolvedExecutable;

  final String _desktopExecutable;
  final WidgetData data;
  final DateTime Function() clock;
  final _streams = <StreamSubscription<dynamic>>[];
  WidgetIpc? _ipc;
  Process? _drawer;
  Timer? _refresh;
  Future<void> _desktopTail = Future.value();
  final desktopState = ValueNotifier<(bool running, String? issue)>((
    false,
    null,
  ));
  Future<void> _mobileTail = Future.value();
  bool _closed = false;
  Future<void>? _closing;
  void Function(Map<String, dynamic>)? openItem;
  Future<void> Function()? requestExit;

  Future<File> _settingsFile() async => File(
    path.join(
      await LocalStorageHostApi().readSupportDirectory(),
      'widget-host.json',
    ),
  );

  Future<({bool enabled, bool startup, bool startMinimized})>
  desktopSettings() async {
    try {
      final file = await _settingsFile();
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return (
        enabled: json['enabled'] == true,
        startup: json['startup'] == true,
        startMinimized: (json['startMinimized'] ?? json['startup']) == true,
      );
    } catch (_) {
      return (enabled: false, startup: false, startMinimized: false);
    }
  }

  void listen() {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    _streams.add(
      DriftLocalItemRepository(data.db).watchActive().listen((_) => kick()),
    );
    _streams.add(AcademicRepository(data.db).watch().listen((_) => kick()));
    if (Platform.isAndroid) {
      mobileWidgetChannel.setMethodCallHandler((call) async {
        if (call.method == 'runWidget') await refreshMobile();
        if (call.method == 'widgetOpen') await takeOpen();
      });
      unawaited(takeOpen());
    } else {
      desktopWidgetChannel.setMethodCallHandler((call) async {
        if (call.method == 'clockChanged') kick();
        if (call.method == 'openSettings') {
          openItem?.call({'widgetSettings': true});
        }
        if (call.method == 'requestExit') unawaited(requestExit?.call());
      });
      unawaited(_restoreDesktop());
    }
  }

  Future<void> _restoreDesktop() async {
    await _desktopSerial(() async {
      final config = await desktopSettings();
      if (_closed) return;
      try {
        if (config.startup) {
          await _setStartup(true, config.startMinimized);
        }
        if (config.enabled) await _startDesktop();
      } catch (error) {
        desktopState.value = (
          _drawer != null,
          error is DrawerConfigurationException
              ? error.message
              : '无法恢复 Windows 后台或桌面组件，请在设置中重试。',
        );
      }
    });
  }

  Future<void> takeOpen() async {
    try {
      final raw = await mobileWidgetChannel.invokeMethod<String>('takeOpen');
      if (raw != null && !_closed) {
        openItem?.call(jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  void kick() {
    if (_closed) return;
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 300), () {
      unawaited(
        (Platform.isAndroid
                ? refreshMobile()
                : _ipc?.refresh() ?? Future.value())
            .catchError((Object _) {}),
      );
    });
  }

  Future<void> refreshMobile() {
    final next = _mobileTail.then((_) => publishMobile(data, clock()));
    _mobileTail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  static Future<void> publishMobile(WidgetData data, DateTime now) async {
    if (await mobileWidgetChannel.invokeMethod<bool>('active') != true) return;
    final raw =
        await mobileWidgetChannel.invokeMethod<String>('pending') ?? '[]';
    final done = <String>[];
    for (final entry in jsonDecode(raw) as List<dynamic>) {
      final action = decodeWidgetAction(entry);
      if (action == null) continue;
      await data.complete(
        actionId: action.id,
        itemId: action.item,
        occurrence: action.occurrence,
        desired: action.desired,
        expectedRevision: action.revision,
        afterActionId: action.afterActionId,
        requestedAt: action.requestedAt,
        now: now,
      );
      done.add(action.id);
    }
    final snapshot = await data.snapshot(now);
    final payload = mobileWidgetEnvelope(snapshot, now);
    await mobileWidgetChannel.invokeMethod<void>(
      'publish',
      jsonEncode(payload),
    );
    if (done.isNotEmpty) {
      await mobileWidgetChannel.invokeMethod<void>('ack', done);
    }
  }

  Future<void> _desktopSerial(Future<void> Function() operation) {
    final result = _desktopTail.then((_) => operation());
    _desktopTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _startDesktop() async {
    final base = path.join(path.dirname(_desktopExecutable), 'widget');
    final runtime = path.join(base, 'runtime', 'dotnet.exe');
    final binary = path.join(base, 'StudyFlow.Widget.exe');
    final assembly = path.join(base, 'StudyFlow.Widget.dll');
    final useRuntime = await File(runtime).exists();
    if (useRuntime
        ? !await File(assembly).exists()
        : !await File(binary).exists()) {
      throw const DrawerConfigurationException(
        '发行包缺少抽屉程序。请完整解压 ZIP。',
        'package',
      );
    }

    late final Directory root;
    try {
      final local = await LocalStorageHostApi().readSupportDirectory();
      root = Directory(path.join(local, 'widget'));
      final disable = File(path.join(root.path, 'disable.request'));
      if (await disable.exists()) await disable.delete();
    } catch (error) {
      throw DrawerConfigurationException.from('读取或准备抽屉目录失败。', 'profile', error);
    }

    final ipc = WidgetIpc(
      root,
      data,
      clock: clock,
      onOpen: (target) {
        openItem?.call(target);
        unawaited(desktopWidgetChannel.invokeMethod<void>('show'));
      },
    );
    try {
      await ipc.start();
    } catch (error) {
      throw DrawerConfigurationException.from('无法建立抽屉本机连接。', 'ipc', error);
    }
    _ipc = ipc;
    try {
      Future<Process> launch() async {
        final process = await Process.start(useRuntime ? runtime : binary, [
          if (useRuntime) assembly,
          '--widget-dir',
          root.path,
          '--owner-pid',
          '$pid',
          '--no-tray',
        ], workingDirectory: base);
        unawaited(process.stdout.drain<void>());
        unawaited(process.stderr.drain<void>());
        return process;
      }

      Future<int?> probe(Process process) => process.exitCode
          .then<int?>((code) => code)
          .timeout(const Duration(milliseconds: 900), onTimeout: () => null);
      var process = await launch();
      _drawer = process;
      var early = await probe(process);
      if (early == 2) {
        // A pre-8003 drawer may still be running across a ZIP upgrade.
        // Ask the previous host in this profile to close before taking ownership.
        final signal = File(path.join(root.path, 'disable.request'));
        await signal.writeAsString('');
        for (var attempt = 0; attempt < 8 && early == 2; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          process = await launch();
          _drawer = process;
          early = await probe(process);
        }
        if (await signal.exists()) await signal.delete();
      }
      if (early != null) {
        throw DrawerConfigurationException('抽屉进程启动后退出。', 'launch/$early');
      }
      final owned = process;
      desktopState.value = (true, null);
      unawaited(
        owned.exitCode.then(
          (code) => _desktopSerial(() async {
            if (!identical(_drawer, owned)) return;
            try {
              await _stopDesktop(signal: false);
            } catch (_) {}
            if (!_closed) {
              desktopState.value = (false, '桌面组件已停止（$code），可在此重新启动。');
            }
          }),
        ),
      );
    } catch (error) {
      try {
        await _stopDesktop(signal: false);
      } catch (_) {}
      if (error is DrawerConfigurationException) rethrow;
      throw DrawerConfigurationException.from('无法启动抽屉。', 'launch', error);
    }
  }

  Future<void> _stopDesktop({bool signal = true}) async {
    final process = _drawer;
    _drawer = null;
    try {
      if (process != null) {
        if (signal) {
          try {
            final directory = await _drawerDirectory();
            await File(
              path.join(directory.path, 'disable.request'),
            ).writeAsString('');
          } on FileSystemException {
            process.kill();
          }
        }
        try {
          await process.exitCode.timeout(const Duration(milliseconds: 900));
        } on TimeoutException {
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 2));
        }
      }
    } finally {
      final ipc = _ipc;
      _ipc = null;
      try {
        await ipc?.close();
      } finally {
        desktopState.value = (false, null);
      }
    }
  }

  Future<Directory> _drawerDirectory() async => Directory(
    path.join(await LocalStorageHostApi().readSupportDirectory(), 'widget'),
  );

  Future<Map<String, dynamic>> drawerAppearance() async {
    final directory = await _drawerDirectory();
    Future<Map<String, dynamic>> read(String name) async {
      final file = File(path.join(directory.path, name));
      if (!await file.exists()) return {};
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    }

    return {
      ...await read('drawer.config.json'),
      ...await read('drawer.appearance.json'),
    };
  }

  Future<void> saveDrawerAppearance(Map<String, dynamic> appearance) =>
      _desktopSerial(() async {
        final directory = await _drawerDirectory();
        await directory.create(recursive: true);
        final destination = path.join(directory.path, 'drawer.appearance.json');
        final temporary = File('$destination.tmp');
        await temporary.writeAsString(jsonEncode(appearance), flush: true);
        await temporary.rename(destination);
      });

  Future<void> _setStartup(bool enabled, bool minimized) =>
      desktopWidgetChannel.invokeMethod<void>('startup', {
        'enabled': enabled,
        'minimized': minimized,
      });

  Future<void> configureDesktop(
    bool enabled,
    bool startup, {
    bool? startMinimized,
  }) => _desktopSerial(() async {
    if (_closed) return;
    final previous = await desktopSettings();
    final launchAtLogin = startup;
    final minimized = startMinimized ?? previous.startMinimized;
    final updateStartup =
        previous.startup != launchAtLogin ||
        launchAtLogin && previous.startMinimized != minimized;
    final wasRunning = _drawer != null;
    var stage = 'startup';
    try {
      if (enabled && !wasRunning) await _startDesktop();
      if (updateStartup) await _setStartup(launchAtLogin, minimized);
      stage = 'stop';
      if (!enabled && wasRunning) await _stopDesktop();
      stage = 'save';
      final file = await _settingsFile();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'enabled': enabled,
          'startup': launchAtLogin,
          'startMinimized': minimized,
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (error) {
      try {
        if (updateStartup) {
          await _setStartup(previous.startup, previous.startMinimized);
        }
      } catch (_) {}
      try {
        if (!wasRunning && _drawer != null) await _stopDesktop();
        if (wasRunning && _drawer == null) await _startDesktop();
      } catch (_) {}
      final issue = error is DrawerConfigurationException
          ? error
          : DrawerConfigurationException.from(
              switch (stage) {
                'startup' => '无法更改 Windows 自启动设置。',
                'stop' => '未能停止抽屉。',
                _ => '无法保存本机抽屉设置。',
              },
              stage,
              error,
            );
      desktopState.value = (_drawer != null, issue.message);
      throw issue;
    }
  });

  Future<void> restartDesktop() => _desktopSerial(() async {
    if (_closed || !(await desktopSettings()).enabled) return;
    try {
      if (_drawer != null) await _stopDesktop();
      await _startDesktop();
    } on DrawerConfigurationException catch (error) {
      desktopState.value = (false, error.message);
      rethrow;
    }
  });

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _refresh?.cancel();
    for (final stream in _streams) {
      await stream.cancel();
    }
    await _desktopTail;
    if (Platform.isWindows) await _stopDesktop();
    await _mobileTail;
    if (Platform.isWindows) desktopWidgetChannel.setMethodCallHandler(null);
    if (Platform.isAndroid) mobileWidgetChannel.setMethodCallHandler(null);
  }
}

class DrawerConfigurationException implements Exception {
  const DrawerConfigurationException(this.description, this.stage);

  factory DrawerConfigurationException.from(
    String description,
    String stage,
    Object error,
  ) {
    final code = switch (error) {
      FileSystemException(:final osError?) => osError.errorCode.toString(),
      ProcessException(:final errorCode) => errorCode.toString(),
      PlatformException(:final message?)
          when RegExp(r'^\d+$').hasMatch(message) =>
        message,
      _ => null,
    };
    return DrawerConfigurationException(
      description,
      code == null ? stage : '$stage/$code',
    );
  }

  final String description;
  final String stage;
  String get message => '$description（$stage）';
}
