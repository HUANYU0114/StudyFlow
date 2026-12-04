import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'sync_failure.dart';

class DavFailure implements Exception {
  const DavFailure(this.status, {this.retryAfter});
  final int status;
  final Duration? retryAfter;
  @override
  String toString() => 'WebDAV request failed ($status).';
}

class DavIntegrityException implements Exception {
  const DavIntegrityException();
  @override
  String toString() => 'WebDAV content did not match the expected object.';
}

typedef DavVersion = ({Uint8List bytes, String etag});

class DavClient {
  DavClient(
    Uri base,
    String username,
    String password, {
    bool allowLoopbackHttp = false,
    HttpClient? client,
  }) : _base = base,
       _authorization =
           'Basic ${base64.encode(utf8.encode('$username:$password'))}',
       _client = client ?? HttpClient() {
    final loopback = const {
      'localhost',
      '127.0.0.1',
      '::1',
    }.contains(base.host);
    if ((base.scheme != 'https' &&
            !(allowLoopbackHttp && loopback && base.scheme == 'http')) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        !base.path.endsWith('/') ||
        base.path == '/' ||
        base.pathSegments.any(
          (segment) =>
              segment == '.' ||
              segment == '..' ||
              segment.contains('/') ||
              segment.contains('\\'),
        )) {
      _client.close(force: true);
      throw const SyncDataException(
        SyncFailureKind.directory,
        'Invalid WebDAV directory.',
      );
    }
    if (username.isEmpty || username.contains(':') || password.isEmpty) {
      _client.close(force: true);
      throw const SyncDataException(
        SyncFailureKind.authentication,
        'Missing or invalid WebDAV credentials.',
      );
    }
    _client.connectionTimeout = _timeout;
  }

  static const _timeout = Duration(seconds: 25);
  static const _limit = 32 * 1024 * 1024;
  static const _dav = 'DAV:';
  final Uri _base;
  final String _authorization;
  final HttpClient _client;

  void close() => _client.close(force: true);

  Future<void> testConnection() async {
    final properties = await _properties(const [], collection: true);
    if (properties == null) throw const DavFailure(404);
    if (!properties.collection) {
      throw const SyncDataException(
        SyncFailureKind.directory,
        'WebDAV resource is not a directory.',
      );
    }
  }

  Future<void> ensureCollection(List<String> path) async {
    final response = await _request('MKCOL', path, collection: true);
    if (response.status == 201 || response.status == 405) {
      final properties = await _properties(path, collection: true);
      if (properties?.collection == true) return;
      throw const DavIntegrityException();
    }
    throw response.failure;
  }

  Future<Uint8List?> get(List<String> path) async {
    final response = await _request('GET', path);
    if (response.status == 404) return null;
    if (response.status != 200) throw response.failure;
    return response.bytes;
  }

  Future<DavVersion?> readVersion(List<String> path) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final before = await _properties(path);
      if (before == null) return null;
      if (before.collection ||
          before.etag == null ||
          before.etag!.isEmpty ||
          before.etag!.startsWith('W/')) {
        throw const DavIntegrityException();
      }
      final body = await get(path);
      final after = await _properties(path);
      if (body != null && before.etag == after?.etag) {
        return (bytes: body, etag: before.etag!);
      }
    }
    throw const DavFailure(412);
  }

  /// Called only for randomly allocated objects or the initial head of an
  /// already claimed writer. A matching read is also an idempotent recovery.
  Future<void> writeUnique(List<String> path, Uint8List bytes) async {
    final existing = await get(path);
    if (existing != null) {
      if (!sameBytes(existing, bytes)) throw const DavIntegrityException();
      return;
    }
    final response = await _request('PUT', path, bytes: bytes);
    if (response.status != 201 &&
        response.status != 204 &&
        response.status != 200) {
      throw response.failure;
    }
    final actual = await get(path);
    if (actual == null || !sameBytes(actual, bytes)) {
      throw const DavIntegrityException();
    }
  }

  Future<bool> createIfAbsent(List<String> path, Uint8List bytes) async {
    final response = await _request(
      'PUT',
      path,
      bytes: bytes,
      createOnly: true,
    );
    if (response.status == 412) return false;
    if (response.status != 201 &&
        response.status != 204 &&
        response.status != 200) {
      throw response.failure;
    }
    return true;
  }

  /// A conditional write is always derived from an authenticated current read.
  /// The caller retries a 412 by fetching and merging a fresh version.
  Future<bool> compareAndSet(
    List<String> path,
    String etag,
    Uint8List bytes,
  ) async {
    final response = await _request('PUT', path, etag: etag, bytes: bytes);
    if (response.status == 412) return false;
    if (response.status != 201 &&
        response.status != 204 &&
        response.status != 200) {
      throw response.failure;
    }
    return true;
  }

  Future<({String? etag, bool collection})?> _properties(
    List<String> path, {
    bool collection = false,
  }) async {
    final target = _uri(path, collection);
    final response = await _request('PROPFIND', path, collection: collection);
    if (response.status == 404) return null;
    if (response.status != 207) throw response.failure;
    final xml = XmlDocument.parse(utf8.decode(response.bytes));
    if (xml.rootElement.name.local != 'multistatus' ||
        xml.rootElement.namespaceUri != _dav) {
      throw const DavIntegrityException();
    }
    for (final item in xml.rootElement.findElements(
      'response',
      namespace: _dav,
    )) {
      final href = item.getElement('href', namespace: _dav)?.innerText;
      if (href == null) continue;
      final uri = target.resolve(href);
      if (uri.origin != target.origin ||
          _withoutSlash(uri.path) != _withoutSlash(target.path) ||
          uri.hasQuery ||
          uri.hasFragment) {
        continue;
      }
      String? etag;
      var isCollection = false;
      var found = false;
      for (final propstat in item.findElements('propstat', namespace: _dav)) {
        final status = propstat
            .getElement('status', namespace: _dav)
            ?.innerText;
        final prop = propstat.getElement('prop', namespace: _dav);
        if (status == null ||
            !RegExp(r'^HTTP/\S+ 200(?: |$)').hasMatch(status) ||
            prop == null) {
          continue;
        }
        found = true;
        etag ??= prop.getElement('getetag', namespace: _dav)?.innerText;
        isCollection |=
            prop
                .getElement('resourcetype', namespace: _dav)
                ?.getElement('collection', namespace: _dav) !=
            null;
      }
      if (found) return (etag: etag, collection: isCollection);
    }
    throw const DavIntegrityException();
  }

  Future<_Response> _request(
    String method,
    List<String> path, {
    bool collection = false,
    Uint8List? bytes,
    String? etag,
    bool createOnly = false,
  }) async {
    final request = await _client
        .openUrl(method, _uri(path, collection))
        .timeout(_timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, _authorization);
    if (etag != null) request.headers.set(HttpHeaders.ifMatchHeader, etag);
    if (createOnly) request.headers.set(HttpHeaders.ifNoneMatchHeader, '*');
    if (method == 'PROPFIND') {
      request.headers.set('Depth', '0');
      request.headers.contentType = ContentType(
        'application',
        'xml',
        charset: 'utf-8',
      );
      bytes = Uint8List.fromList(
        utf8.encode(
          '<d:propfind xmlns:d="DAV:"><d:prop><d:getetag/><d:resourcetype/>'
          '</d:prop></d:propfind>',
        ),
      );
    } else if (bytes != null) {
      request.headers.contentType = ContentType.binary;
    }
    if (bytes != null) {
      if (bytes.length > _limit) {
        throw const FormatException('Sync object exceeds size limit.');
      }
      request.contentLength = bytes.length;
      request.add(bytes);
    } else {
      request.contentLength = 0;
    }
    try {
      final response = await request.close().timeout(_timeout);
      final builder = BytesBuilder(copy: false);
      await response
          .timeout(_timeout)
          .forEach((chunk) {
            if (builder.length + chunk.length > _limit) {
              throw const DavIntegrityException();
            }
            builder.add(chunk);
          })
          .timeout(_timeout);
      return _Response(
        response.statusCode,
        builder.takeBytes(),
        _retryAfter(response.headers.value(HttpHeaders.retryAfterHeader)),
      );
    } catch (_) {
      request.abort();
      rethrow;
    }
  }

  Uri _uri(List<String> parts, bool collection) {
    if (parts.isEmpty && collection) return _base;
    for (final part in parts) {
      if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,179}$').hasMatch(part)) {
        throw const FormatException('Invalid sync object path.');
      }
    }
    return _base.resolve('${parts.join('/')}${collection ? '/' : ''}');
  }
}

class _Response {
  const _Response(this.status, this.bytes, this.retryAfter);
  final int status;
  final Uint8List bytes;
  final Duration? retryAfter;
  DavFailure get failure => DavFailure(status, retryAfter: retryAfter);
}

String _withoutSlash(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

Duration? _retryAfter(String? header) {
  if (header == null) return null;
  final seconds = int.tryParse(header);
  if (seconds != null) return seconds < 0 ? null : Duration(seconds: seconds);
  try {
    final remaining = HttpDate.parse(header).difference(DateTime.now().toUtc());
    return remaining.isNegative ? Duration.zero : remaining;
  } on FormatException {
    return null;
  } on HttpException {
    return null;
  }
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
