import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pub_semver/pub_semver.dart';

import '../data/device_notice_settings.dart';
import 'providers.dart';

const currentRelease = String.fromEnvironment(
  'STUDYFLOW_RELEASE_VERSION',
  defaultValue: '0.10.0+10001',
);
const _repository = 'HUANYU0114/StudyFlow';
final releasesPage = Uri.https('github.com', '/$_repository/releases');
final _releaseApi = Uri.https(
  'api.github.com',
  '/repos/$_repository/releases',
  {'per_page': '30'},
);
final _testName = RegExp(
  r'(?:^|[^a-z0-9])(qa\d*|test(?:ing)?|debug|profile|nightly|snapshot|preview|alpha|beta|rc\d*)(?:$|[^a-z0-9])',
  caseSensitive: false,
);

Version? _version(Object? value) {
  if (value is! String) return null;
  try {
    final parsed = Version.parse(value.replaceFirst(RegExp(r'^[vV]'), ''));
    // Build metadata has no SemVer precedence.
    return Version.parse(parsed.toString().split('+').first);
  } on FormatException {
    return null;
  }
}

Uri? _githubLink(Object? value, String path) {
  final link = value is String ? Uri.tryParse(value) : null;
  return link != null &&
          link.scheme == 'https' &&
          link.host == 'github.com' &&
          link.userInfo.isEmpty &&
          !link.hasPort &&
          link.path.startsWith('/$_repository/releases/$path/')
      ? link
      : null;
}

enum ReleasePlatform { android, windows }

class PublicRelease {
  const PublicRelease(this.version, this.notes, this.page, this.download);

  final Version version;
  final String notes;
  final Uri page;
  final Uri? download;

  Map<String, Object?> toJson() => {
    'version': version.toString(),
    'notes': notes,
    'page': page.toString(),
    'download': download?.toString(),
  };

  static PublicRelease? fromJson(Object? value) {
    if (value is! Map) return null;
    final version = _version(value['version']);
    final page = _githubLink(value['page'], 'tag');
    if (version == null || version.isPreRelease || page == null) return null;
    return PublicRelease(
      version,
      value['notes'] as String? ?? '',
      page,
      _githubLink(value['download'], 'download'),
    );
  }
}

PublicRelease? latestPublicRelease(Object? payload, ReleasePlatform platform) {
  if (payload is! List) throw const FormatException('Expected releases list');
  PublicRelease? latest;
  for (final entry in payload.whereType<Map>()) {
    final tag = entry['tag_name'];
    final version = _version(tag);
    if (entry['draft'] != false ||
        entry['prerelease'] != false ||
        version == null ||
        version.isPreRelease ||
        _testName.hasMatch('$tag ${entry['name'] ?? ''}')) {
      continue;
    }
    final page = _githubLink(entry['html_url'], 'tag');
    if (page == null || latest != null && version <= latest.version) continue;
    final files = <(int, Uri)>[];
    var hasTestInstaller = false;
    var hasOfficialInstaller = false;
    final assets = entry['assets'];
    if (assets is List) {
      for (final asset in assets.whereType<Map>()) {
        final name = asset['name'];
        if (name is! String || asset['state'] != 'uploaded') continue;
        final file = name.toLowerCase();
        final android = file.endsWith('.apk');
        final windows =
            file.contains('windows') &&
            (file.endsWith('.exe') ||
                file.endsWith('.msi') ||
                file.endsWith('.zip'));
        if (!android && !windows) continue;
        if (_testName.hasMatch(name) || file.contains('symbols')) {
          hasTestInstaller |= _testName.hasMatch(name);
          continue;
        }
        final url = _githubLink(asset['browser_download_url'], 'download');
        if (url == null || url.pathSegments.last != name) continue;
        hasOfficialInstaller = true;
        if (platform == ReleasePlatform.android && android) {
          files.add((file.contains('arm64') ? 0 : 1, url));
        }
        if (platform == ReleasePlatform.windows && windows) {
          files.add((file.endsWith('.zip') ? 1 : 0, url));
        }
      }
    }
    if (hasTestInstaller && !hasOfficialInstaller) continue;
    files.sort((left, right) => left.$1.compareTo(right.$1));
    final notes = entry['body'] is String ? entry['body'] as String : '';
    latest = PublicRelease(
      version,
      notes.length > 16000 ? notes.substring(0, 16000) : notes,
      page,
      files.firstOrNull?.$2,
    );
  }
  return latest;
}

enum ReleaseCheckError { unavailable, rateLimited }

class ReleaseUpdateState {
  const ReleaseUpdateState({
    this.latest,
    this.checkedAt,
    this.error,
    this.checking = false,
  });

  final PublicRelease? latest;
  final DateTime? checkedAt;
  final ReleaseCheckError? error;
  final bool checking;

  PublicRelease? get update {
    final installed = _version(currentRelease);
    final release = latest;
    return installed != null && release != null && release.version > installed
        ? release
        : null;
  }
}

final releaseUpdatesProvider =
    StateNotifierProvider<ReleaseUpdates, ReleaseUpdateState>(
      (ref) => ReleaseUpdates(
        DeviceNoticeSettings(ref.watch(databaseProvider)),
        platform: Platform.isWindows
            ? ReleasePlatform.windows
            : ReleasePlatform.android,
      ),
    );

class ReleaseUpdates extends StateNotifier<ReleaseUpdateState> {
  ReleaseUpdates(
    this.settings, {
    required this.platform,
    Future<Object?> Function()? fetch,
    this.clock = DateTime.now,
  }) : _fetch = fetch ?? _fetchPublicReleases,
       super(const ReleaseUpdateState());

  static const _cacheKey = 'public-release-check';
  static const _noticeKey = 'public-release-announcements';
  final DeviceNoticeSettings settings;
  final ReleasePlatform platform;
  final Future<Object?> Function() _fetch;
  final DateTime Function() clock;
  late final Future<void> _ready = _load();
  Future<void>? _checking;
  final _announced = <String>{};

  Future<void> _load() async {
    try {
      final saved = await settings.read(_cacheKey);
      final notices = await settings.read(_noticeKey);
      final shown = notices['versions'];
      if (shown is List) _announced.addAll(shown.whereType<String>());
      final millis = saved['checkedAt'];
      if (mounted) {
        state = ReleaseUpdateState(
          latest: PublicRelease.fromJson(saved['latest']),
          checkedAt: millis is int
              ? DateTime.fromMillisecondsSinceEpoch(millis)
              : null,
        );
      }
    } catch (_) {
      // Local storage is independent of the rest of application startup.
    }
  }

  Future<void> check({bool manual = false}) =>
      _checking ??= _check(manual: manual).whenComplete(() => _checking = null);

  Future<void> _check({required bool manual}) async {
    await _ready;
    if (!mounted) return;
    final now = clock();
    final last = state.checkedAt;
    if (!manual &&
        last != null &&
        now.difference(last) < const Duration(hours: 24)) {
      return;
    }
    final cached = state.latest;
    state = ReleaseUpdateState(latest: cached, checkedAt: now, checking: true);
    var release = cached;
    ReleaseCheckError? error;
    try {
      // Record failed attempts too, so restarts cannot repeatedly hit the API.
      await _save(now, cached);
      release = latestPublicRelease(await _fetch(), platform);
      await _save(now, release);
    } on _RateLimited {
      error = ReleaseCheckError.rateLimited;
    } catch (_) {
      error = ReleaseCheckError.unavailable;
    }
    if (mounted) {
      state = ReleaseUpdateState(latest: release, checkedAt: now, error: error);
    }
  }

  Future<void> _save(DateTime now, PublicRelease? release) => settings.write(
    _cacheKey,
    {'checkedAt': now.millisecondsSinceEpoch, 'latest': release?.toJson()},
  );

  Future<bool> claimAnnouncement(PublicRelease release) async {
    await _ready;
    final version = release.version.toString();
    if (!mounted ||
        state.update?.version != release.version ||
        !_announced.add(version)) {
      return false;
    }
    try {
      await settings.write(_noticeKey, {'versions': _announced.toList()});
    } catch (_) {
      _announced.remove(version);
      return false;
    }
    return mounted;
  }
}

class _RateLimited implements Exception {}

Future<Object?> _fetchPublicReleases() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<Object?> request() async {
    final req = await client.getUrl(_releaseApi);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'StudyFlow/$currentRelease');
    final response = await req.close();
    if (response.statusCode == 429 ||
        response.statusCode == 403 &&
            (response.headers.value('x-ratelimit-remaining') == '0' ||
                response.headers.value('retry-after') != null)) {
      throw _RateLimited();
    }
    if (response.statusCode != 200) {
      throw const HttpException('Release request failed');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) {
        throw const FormatException('Release response too large');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  try {
    return await request().timeout(const Duration(seconds: 8));
  } finally {
    client.close(force: true);
  }
}

Future<bool> openReleaseLink(Uri url) async {
  if (url != releasesPage &&
      _githubLink(url.toString(), 'tag') == null &&
      _githubLink(url.toString(), 'download') == null) {
    return false;
  }
  try {
    return await const MethodChannel(
          'app.studyflow.mobile/release-links',
        ).invokeMethod<bool>('open', url.toString()) ==
        true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
