import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../domain/local_item.dart';
import '../domain/widget_projection.dart';
import 'widget_data.dart';

typedef WidgetAction = ({
  String id,
  String item,
  String? occurrence,
  bool desired,
  int revision,
  String? afterActionId,
  int? requestedAt,
});

WidgetAction? decodeWidgetAction(Object? json) {
  if (json is! Map<String, dynamic> ||
      json.keys.any(
        (key) => !const {
          'v',
          'actionId',
          'itemId',
          'occurrenceKey',
          'type',
          'desired',
          'clientPid',
          'token',
          'expectedRevision',
          'afterActionId',
          'requestedAtMs',
        }.contains(key),
      ) ||
      json['v'] != 1 ||
      json['type'] != 'toggleTodo' ||
      json['actionId'] is! String ||
      json['itemId'] is! String ||
      json['desired'] is! bool ||
      json['expectedRevision'] is! int) {
    return null;
  }
  final id = json['actionId'] as String;
  final item = json['itemId'] as String;
  final occurrence = json['occurrenceKey'];
  final revision = json['expectedRevision'] as int;
  final after = json['afterActionId'];
  final at = json['requestedAtMs'];
  if (after != null &&
      (after is! String ||
          after == id ||
          !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(after))) {
    return null;
  }
  if (at != null && (at is! int || at < 0)) return null;
  if (!RegExp(
        r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
      ).hasMatch(id) ||
      item.isEmpty ||
      item.length > 180 ||
      revision < 1 ||
      (occurrence != null &&
          (occurrence is! String || !LocalItem.isCivilDate(occurrence)))) {
    return null;
  }
  return (
    id: id,
    item: item,
    occurrence: occurrence as String?,
    desired: json['desired'] as bool,
    revision: revision,
    afterActionId: after as String?,
    requestedAt: at as int?,
  );
}

Map<String, Object?> widgetEnvelope(
  WidgetFeed feed, {
  SlotPolicy policy = const SlotPolicy(),
}) => {
  'v': 2,
  'feed': feed.toJson(),
  'layout': WidgetProjection.layout(feed, policy).toJson(),
};

class WidgetIpc {
  WidgetIpc(this.root, this.data, {this.clock = DateTime.now, this.onOpen});
  final void Function(Map<String, dynamic>)? onOpen;
  final Directory root;
  final WidgetData data;
  final DateTime Function() clock;
  HttpServer? _server;
  RandomAccessFile? _lock;
  String? _token;
  Timer? _boundary;
  Timer? _queueRetry;
  StreamSubscription<FileSystemEvent>? _watch;
  Future<void> _tail = Future.value();
  int _rotation = 0;
  bool _closing = false;

  File _file(String name) => File('${root.path}/$name');

  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> start() async {
    await root.create(recursive: true);
    if (Platform.isWindows) await _restrictDirectory();
    _lock = await _file('host.lock').open(mode: FileMode.append);
    try {
      await _lock!.lock(FileLock.exclusive);
      final random = Random.secure();
      final token = base64UrlEncode(
        List.generate(32, (_) => random.nextInt(256)),
      ).replaceAll('=', '');
      _token = token;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      await refresh();
      server.listen((request) => unawaited(_handle(request)));
      _watch = root.watch(events: FileSystemEvent.all).listen((event) {
        if (event.path.endsWith('outbox.ndjson')) _tryQueue();
      });
      await _atomic('endpoint.json', {
        'v': 1,
        'port': server.port,
        'token': token,
        'pid': pid,
        'startedAtMs': clock().millisecondsSinceEpoch,
      });
    } catch (_) {
      if (_server != null) {
        await close();
      } else {
        await _lock?.close();
        _lock = null;
      }
      rethrow;
    }
  }

  Future<void> _restrictDirectory() async {
    // Set a fresh protected DACL before placing any snapshots or credentials.
    const script = r'''
$ErrorActionPreference='Stop'
$p=$env:STUDYFLOW_WIDGET_ACL_DIR
$item=Get-Item -LiteralPath $p -Force
if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
$directory=[IO.DirectoryInfo]::new($p)
$acl=$directory.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
foreach ($entry in $acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier])) {
  $acl.PurgeAccessRules($entry.IdentityReference)
}
$acl.SetAccessRuleProtection($true,$false)
$rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow')
$acl.AddAccessRule($rule)
$directory.SetAccessControl($acl)
''';
    final result = await Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-EncodedCommand',
        base64.encode([
          for (final character in script.codeUnits) ...[
            character & 255,
            character >> 8,
          ],
        ]),
      ],
      environment: {'STUDYFLOW_WIDGET_ACL_DIR': root.path},
    );
    if (result.exitCode != 0) {
      throw FileSystemException(
        'Cannot secure widget directory (exit ${result.exitCode})',
      );
    }
  }

  Future<void> _atomic(String name, Map<String, Object?> payload) async {
    final temp = _file('$name.host.tmp');
    await temp.writeAsString(jsonEncode(payload), flush: true);
    await temp.rename(_file(name).path);
  }

  void _tryQueue() {
    if (_closing) return;
    _queueRetry?.cancel();
    _queueRetry = Timer(const Duration(milliseconds: 550), () async {
      try {
        await refresh();
      } on FileSystemException {
        if (!_closing) {
          _queueRetry = Timer(const Duration(seconds: 5), _tryQueue);
        }
      }
    });
  }

  Future<void> refresh() => _serial(() async {
    if (_closing) return;
    await _drain();
    await _publish();
  });

  Future<String> _publish() async {
    final feed = await data.snapshot(clock());
    await _atomic('feed.json', widgetEnvelope(feed));
    _boundary?.cancel();
    final at = feed.nextRecomputeAtUtcMs;
    if (!_closing && at != null) {
      final delay = max(1000, at - clock().millisecondsSinceEpoch);
      _boundary = Timer(Duration(milliseconds: delay), () {
        unawaited(refresh().catchError((Object _) {}));
      });
    }
    return feed.sourceFingerprint;
  }

  Future<({String status, int? revision})> _apply(WidgetAction action) =>
      data.complete(
        actionId: action.id,
        itemId: action.item,
        occurrence: action.occurrence,
        desired: action.desired,
        expectedRevision: action.revision,
        afterActionId: action.afterActionId,
        requestedAt: action.requestedAt,
        now: clock(),
      );

  Future<void> _drain() async {
    final active = _file('outbox.ndjson');
    if (await active.exists()) {
      try {
        await active.rename(
          _file(
            'outbox.processing.${clock().microsecondsSinceEpoch}.${_rotation++}',
          ).path,
        );
      } on FileSystemException {
        // WPF denies delete sharing during its durable append. Retry after the
        // writer closes, while preserving order relative to online actions.
        rethrow;
      }
    }
    final files = await root
        .list(followLinks: false)
        .where(
          (entry) =>
              entry is File &&
              entry.uri.pathSegments.last.startsWith('outbox.processing.'),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      if (await file.length() > 2 * 1024 * 1024) {
        // Retain the file for explicit recovery. Never delete unread actions.
        throw const FileSystemException('Widget queue exceeds limit');
      }
      final results = <Map<String, Object?>>[];
      for (final line in await file.readAsLines()) {
        if (line.length > 4096) continue;
        WidgetAction? action;
        try {
          action = decodeWidgetAction(jsonDecode(line));
        } on FormatException {
          continue;
        }
        if (action == null) continue;
        final result = await _apply(action);
        results.add({
          'actionId': action.id,
          'status': result.status,
          'revision': result.revision,
        });
      }
      await _publish();
      final receipts = <String, Object?>{};
      try {
        final previous = jsonDecode(
          await _file('outbox-receipts.json').readAsString(),
        );
        if (previous is Map && previous['receipts'] is List) {
          for (final row in previous['receipts'] as List) {
            if (row is Map && row['actionId'] is String) {
              receipts[row['actionId'] as String] = row;
            }
          }
        }
      } on FormatException {
        // An unreadable old receipt must not prevent a new terminal result.
      } on FileSystemException {
        // No prior receipt.
      }
      for (final row in results) {
        final key = row['actionId'] as String;
        receipts.remove(key);
        receipts[key] = row;
      }
      await _atomic('outbox-receipts.json', {
        'v': 1,
        'receipts': receipts.values
            .toList()
            .reversed
            .take(256)
            .toList()
            .reversed
            .toList(),
      });
      await file.delete();
    }
  }

  static bool _authenticated(String? expected, Object? given) {
    if (expected == null || given is! String) return false;
    var result = expected.length ^ given.length;
    for (var i = 0; i < expected.length; i++) {
      result |=
          expected.codeUnitAt(i) ^ (i < given.length ? given.codeUnitAt(i) : 0);
    }
    return result == 0;
  }

  Future<void> _handle(HttpRequest input) async {
    final response = input.response;
    response.headers.contentType = ContentType.json;
    response.persistentConnection = false;
    try {
      if (input.headers[HttpHeaders.hostHeader]?.singleOrNull !=
          '127.0.0.1:${_server?.port}') {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      if (input.method != 'POST' ||
          !{'/action', '/open'}.contains(input.uri.path) ||
          input.uri.hasQuery ||
          input.headers.contentType?.mimeType != ContentType.json.mimeType) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (input.contentLength > 4096) {
        response.statusCode = HttpStatus.requestEntityTooLarge;
        return;
      }
      final buffer = BytesBuilder();
      await for (final chunk in input.timeout(const Duration(seconds: 3))) {
        if (buffer.length + chunk.length > 4096) {
          response.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
        buffer.add(chunk);
      }
      final body = jsonDecode(utf8.decode(buffer.takeBytes()));
      if (body is! Map<String, dynamic>) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      if (!_authenticated(_token, body['token'])) {
        response.statusCode = HttpStatus.unauthorized;
        return;
      }
      if (input.uri.path == '/open') {
        if (onOpen == null ||
            body['itemId'] is! String ||
            (body['itemId'] as String).length > 180 ||
            !{'exam', 'schedule', 'todo'}.contains(body['kind']) ||
            body['day'] is! String ||
            !LocalItem.isCivilDate(body['day'] as String) ||
            body['instanceId'] != null &&
                (body['instanceId'] is! String ||
                    (body['instanceId'] as String).length > 400)) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        onOpen!({
          for (final key in ['itemId', 'kind', 'day', 'instanceId'])
            key: body[key],
        });
        response.write('{"v":1,"status":"opened"}');
        return;
      }
      final action = decodeWidgetAction(body);
      if (action == null) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      Map<String, Object?> receipt = {
        'v': 1,
        'actionId': action.id,
        'status': 'busy',
      };
      try {
        receipt = await _serial(() async {
          if (_closing) return receipt;
          await _drain();
          final result = await _apply(action);
          final fingerprint = await _publish();
          return {
            'v': 1,
            'actionId': action.id,
            'status': result.status,
            'revision': result.revision,
            'feedFingerprint': fingerprint,
            'serverTimeMs': clock().millisecondsSinceEpoch,
          };
        });
      } catch (_) {
        // The request can be retried with the same id after any local failure.
      }
      response.write(jsonEncode(receipt));
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
    } on TimeoutException {
      response.statusCode = HttpStatus.requestTimeout;
    } finally {
      await response.close();
    }
  }

  Future<void> close() async {
    _closing = true;
    _boundary?.cancel();
    _queueRetry?.cancel();
    await _watch?.cancel();
    await _server?.close(force: true);
    await _tail;
    final file = _file('endpoint.json');
    if (await file.exists()) await file.delete();
    await _lock?.close();
  }
}
