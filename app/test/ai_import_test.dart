import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/ai_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/cloud/sync_vault.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/ai_candidate.dart';
import 'package:studyflow/integrations/ai_provider.dart';
import 'package:studyflow/ui/pages/ai_import_page.dart';
import 'package:studyflow/ui/pages/ai_settings_page.dart';

final _now = DateTime(2026, 12, 31, 8);
final _term = AcademicTerm(
  season: TermSeason.autumn,
  dates: DayRange(DateTime.utc(2026, 9, 1), DateTime.utc(2027, 1, 31)),
  firstWeek: DateTime.utc(2026, 9, 7),
  weekCount: 20,
);

const _response = '''
{"items":[
  {"kind":"schedule","action":"add","fields":{"title":"社团会议","date":"+1d","start":"14:00","end":"15:00"},"uncertain":[],"evidence":"明天 14:00 至 15:00 开会"},
  {"kind":"todo","action":"add","fields":{"title":"交表","date":"W18-5","notes":"发给班长"},"uncertain":[],"evidence":"第18周周五交表"},
  {"kind":"exam","action":"add","fields":{"title":"考试","date":"2027-02-30","location":"不确定地点"},"uncertain":["location"],"evidence":"另行通知"}
]}
''';

AiCandidate draft(
  AiKind kind,
  Map<String, String> fields, [
  AiAction action = AiAction.add,
]) => AiCandidate(kind, action, fields);

void main() {
  late StudyFlowDatabase database;
  late AiImportService service;
  late DriftLocalItemRepository items;

  setUp(() {
    database = StudyFlowDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    service = AiImportService(database);
    items = DriftLocalItemRepository(database);
  });
  tearDown(() => database.close());

  test(
    'relative dates cross years; teaching weeks use explicit term; unknowns stay absent',
    () {
      final parsed = parseAiCandidates(_response, AiContext(_now, _term));
      expect(parsed.map((e) => e.kind), [
        AiKind.schedule,
        AiKind.todo,
        AiKind.exam,
      ]);
      expect(parsed[0]['date'], '2027-01-01');
      expect(parsed[1]['date'], '2027-01-08');
      expect(parsed[2]['date'], isNull);
      expect(parsed[2]['location'], isNull);
      expect(parsed[2].uncertain, containsAll(['location', 'date']));
      expect(
        parseAiCandidates(_response, AiContext(_now, null))[1].uncertain,
        contains('date'),
      );
    },
  );

  test(
    'rejects malformed JSON, commands, foreign fields and oversized inputs',
    () {
      for (final input in [
        'not json',
        '{"items":[],"execute":"x"}',
        _response.replaceFirst('"title":"社团会议"', '"id":"attacker-supplied"'),
        _response.replaceFirst('"kind":"schedule"', '"kind":"sql"'),
        ' ' * (maxAiResponseBytes + 1),
      ]) {
        expect(
          () => parseAiCandidates(input, AiContext(_now, _term)),
          throwsA(isA<AiFailure>()),
        );
      }
      expect(
        () => AiRequest('', 'x' * (6 * maxAiText + 4001)),
        throwsA(isA<AiFailure>()),
      );
      expect(
        () => readChatCompletion(
          '{"error":{"message":"private provider error"}}',
        ),
        throwsA(isA<AiFailure>()),
      );
      expect(
        () => readChatCompletion(
          '{"choices":[{"finish_reason":"length","message":{"content":"{}"}}]}',
        ),
        throwsA(isA<AiFailure>()),
      );
    },
  );

  test(
    'config stays in vault, rejects insecure URLs and deletes the local slot',
    () async {
      final vault = _Vault();
      final store = AiSettingsStore(vault);
      final settings = AiSettings(
        'https://my-provider.example/v1/',
        'test-model',
        'fixture',
        true,
      );
      expect(
        settings.completion.toString(),
        'https://my-provider.example/v1/chat/completions',
      );
      for (final address in [
        'http://my-provider.example',
        'https://name@my-provider.example',
        'https://my-provider.example?v=1',
      ]) {
        expect(
          () => AiSettings(address, 'model', 'fixture', false),
          throwsA(isA<AiFailure>()),
        );
      }
      await store.save(settings);
      expect(vault.values.keys, ['ai.provider']);
      expect((await store.read())?.key, 'fixture');
      expect(await items.listActive(), isEmpty);
      expect((await AcademicRepository(database).read()).records, isEmpty);
      await store.clear();
      expect(await store.read(), isNull);
    },
  );

  test(
    'read-only preview, idempotent batch, overlap and local availability',
    () async {
      final initial = await service.read(_now);
      final parsed = parseAiCandidates(_response, AiContext(_now, _term));
      final first = AiSelection(parsed.first);
      final second = AiSelection(parsed[1]);
      expect(await items.listActive(), isEmpty);
      final written = await service.apply(
        [first, second, first],
        initial,
        _now,
      );
      expect(written, (written: 2, duplicates: 1));
      final live = await service.read(_now);
      expect(await service.apply([first], live, _now), (
        written: 0,
        duplicates: 1,
      ));
      final overlap = AiSelection(
        draft(AiKind.exam, {
          'title': '实验',
          'date': '2027-01-01',
          'start': '14:30',
          'end': '15:30',
        }),
      );
      expect(live.warnings(overlap, []), contains('时间冲突：社团会议'));
      final available = live.slots(
        draft(AiKind.task, {
          'title': '复习',
          'date': '2027-01-01',
          'start': '14:00',
          'end': '16:00',
          'duration': '30',
        }),
        [],
      );
      expect(available.single['start'], '15:00');
    },
  );

  test(
    'transaction rolls back if a later candidate fails and stale preview refuses writes',
    () async {
      final workspace = await service.read(_now);
      final first = AiSelection(draft(AiKind.schedule, {'title': '保留待确认'}));
      final invalid = AiSelection(
        draft(AiKind.exam, {'title': '无日期的考试', 'start': '13:00'}),
      );
      await expectLater(
        service.apply([first, invalid], workspace, _now),
        throwsA(isA<AiFailure>()),
      );
      expect(await items.listActive(), isEmpty);
      await service.apply([first], workspace, _now);
      await expectLater(
        service.apply([invalid], workspace, _now),
        throwsA(isA<AiFailure>()),
      );
      expect(await items.listActive(), hasLength(1));
    },
  );

  test(
    'change and cancellation require explicit matching, course repair uses existing records',
    () async {
      final academic = AcademicRepository(database);
      final term = await academic.saveTerm(2026, _term);
      final first = await service.read(_now);
      await service.apply(
        [
          AiSelection(
            draft(AiKind.course, {
              'title': '模电工训',
              'date': '2027-01-02',
              'start': '08:00',
              'end': '10:00',
            }),
            term: term.id,
          ),
          AiSelection(
            draft(AiKind.exam, {
              'title': '考试',
              'date': '2027-01-03',
              'start': '09:00',
            }),
          ),
        ],
        first,
        _now,
      );
      final second = await service.read(_now);
      final course = second.courses(term.id).single;
      final exam = draft(AiKind.exam, {
        'title': '考试',
        'previousDate': '2027-01-03',
        'date': '2027-01-04',
      }, AiAction.update);
      final adjustment = draft(AiKind.adjustment, {
        'title': '模电工训',
        'date': '2027-01-02',
        'category': 'change',
        'location': '实验室',
      }, AiAction.update);
      final target = second.targets(AiSelection(exam)).single;
      final pattern = second
          .targets(AiSelection(adjustment, term: term.id, course: course.id))
          .single;
      await expectLater(
        service.apply([AiSelection(exam)], second, _now),
        throwsA(isA<AiFailure>()),
      );
      expect(
        (await service.apply(
          [
            AiSelection(exam, target: target.id),
            AiSelection(
              adjustment,
              term: term.id,
              course: course.id,
              target: pattern.id,
            ),
          ],
          second,
          _now,
        )).written,
        2,
      );
      expect((await items.listActive()).single.civilDate, '2027-01-04');
      expect(
        (await academic.read()).of<CourseAdjustment>().single.data.location,
        '实验室',
      );
      final third = await service.read(_now);
      await service.apply(
        [
          AiSelection(
            draft(AiKind.exam, {}, AiAction.cancel),
            target: target.id,
          ),
        ],
        third,
        _now,
      );
      expect(await items.listActive(), isEmpty);
    },
  );

  test('transport times out and closes without returning raw errors', () async {
    final client = _StalledClient();
    final settings = AiSettings(
      'https://example.test/v1',
      'model',
      'fixture',
      false,
    );
    await HttpOverrides.runZoned(
      () => expectLater(
        const OpenAiCompatibleProvider(
          timeout: Duration(milliseconds: 5),
        ).complete(settings, AiRequest('rules', 'notice')),
        throwsA(
          isA<AiFailure>().having(
            (failure) => failure.message,
            'message',
            '连接超时，输入已保留。',
          ),
        ),
      ),
      createHttpClient: (_) => client,
    );
    expect(client.closed, isTrue);
    expect(containsAiKey(r'{"value":"fixture"}', 'fixture'), isTrue);
  });

  test(
    'confirmed records reach a peer over the existing sync projection',
    () async {
      final peer = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(peer.close);
      final sender = LocalSync(database);
      final receiver = LocalSync(peer);
      final primary = await sender.deviceId();
      await sender.configurePrimary(primary);
      await receiver.configurePrimary(primary);
      final reviewed = await service.read(_now);
      await service.apply(
        [
          AiSelection(
            draft(AiKind.exam, {
              'title': '同步考试',
              'date': '2027-01-05',
              'start': '08:00',
              'end': '10:00',
            }),
          ),
        ],
        reviewed,
        _now,
      );
      final batches = await sender.exportAfter({});
      await receiver.apply(batches);
      await receiver.apply(batches);
      final synced = await DriftLocalItemRepository(peer).listActive();
      expect(synced.single.title, '同步考试');
    },
  );

  testWidgets(
    'batch selection excludes invalid and overlapping rows and keeps the remainder',
    (tester) async {
      final provider = _FakeAi();
      final store = AiSettingsStore(_Vault());
      await store.save(
        AiSettings('https://example.test/v1', 'model', 'fixture', false),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(database),
            aiProvider.overrideWithValue(provider),
            aiSettingsStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AiImportPage(clock: () => _now),
                    ),
                  ),
                  child: const Text('Open AI'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open AI'));
      await tester.pumpAndSettle();
      expect(provider.calls, 0);
      const material = '今天上午九点 排练\n今天上午九点 练习\n明天下午三点 交流\n会面待定';
      provider.pending = Future.value(
        jsonEncode([
          for (final line in material.split('\n'))
            {
              'kind': 'schedule',
              'action': 'add',
              'fields': {'title': line.split(' ').last},
              'evidence': line,
            },
        ]),
      );
      await tester.enterText(find.byType(TextField).first, material);
      Future<void> recognize() async {
        final button = find.text('识别');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.textContaining('example.test'), findsOneWidget);
        await tester.tap(find.text('发送识别'));
        await tester.pumpAndSettle();
      }

      await recognize();
      final batch = find.text('勾选无警告新增项');
      await tester.ensureVisible(batch);
      await tester.tap(batch);
      await tester.pumpAndSettle();
      final confirm = find.text('导入已选（2）');
      await tester.scrollUntilVisible(confirm, 350);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认写入'));
      await tester.pumpAndSettle();
      expect(
        (await items.listActive()).map((e) => e.title),
        unorderedEquals(['排练', '交流']),
      );
      expect(find.textContaining('其余内容已保留'), findsOneWidget);
    },
  );

  testWidgets(
    'explicit request, network failure preserves input, cancellation writes nothing',
    (tester) async {
      final provider = _FakeAi();
      final store = AiSettingsStore(_Vault());
      await store.save(
        AiSettings('https://example.test/v1', 'model', 'fixture', false),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(database),
            aiProvider.overrideWithValue(provider),
            aiSettingsStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AiImportPage(clock: () => _now),
                    ),
                  ),
                  child: const Text('Open AI'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open AI'));
      await tester.pumpAndSettle();
      expect(provider.calls, 0);
      await tester.enterText(find.byType(TextField).first, '明天开会');
      Future<void> recognize({bool settle = true}) async {
        final button = find.text('识别');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.textContaining('example.test'), findsOneWidget);
        await tester.tap(find.text('发送识别'));
        if (settle) {
          await tester.pumpAndSettle();
        } else {
          await tester.pump(const Duration(milliseconds: 350));
        }
      }

      provider.fail = true;
      await recognize();
      expect(find.text('连接超时，输入已保留。'), findsOneWidget);
      expect(find.text('明天开会'), findsOneWidget);
      provider.fail = false;
      final slowResponse = Completer<String>();
      provider.pending = slowResponse.future;
      await recognize(settle: false);
      expect(find.text('识别进度'), findsOneWidget);
      await tester.tap(find.text('取消识别'));
      await tester.pumpAndSettle();
      slowResponse.complete(_response);
      await tester.pumpAndSettle();
      expect(find.text('已取消识别，输入和已有候选仍保留。'), findsOneWidget);
      expect(find.text('明天开会'), findsOneWidget);
      expect(await items.listActive(), isEmpty);
      provider.pending = null;
      await recognize();
      expect(provider.calls, 3);
      expect(provider.last!.text, contains('明天开会'));
      expect(provider.last!.text, isNot(contains('fixture')));
      expect(jsonDecode(provider.last!.text), {'notice': '明天开会', 'filter': ''});
      expect(find.text('识别结果'), findsOneWidget);
      final cancel = find.text('取消');
      await tester.scrollUntilVisible(cancel, 350);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.text('Open AI'), findsOneWidget);
      expect(await items.listActive(), isEmpty);

      await tester.tap(find.text('Open AI'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        '明天 14:00 至 15:00 开会',
      );
      await recognize();
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pump();
      final confirm = find.text('导入已选（1）');
      await tester.scrollUntilVisible(confirm, 350);
      await tester.tap(confirm);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(await items.listActive(), isEmpty);
      await tester.tap(find.text('确认写入'));
      await tester.pumpAndSettle();
      expect((await items.listActive()).single.title, '社团会议');
    },
  );
}

class _Vault implements SyncVault {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _FakeAi implements AiProvider {
  var calls = 0;
  var fail = false;
  AiRequest? last;
  Future<String>? pending;

  @override
  Future<String> complete(AiSettings settings, AiRequest request) async {
    calls++;
    last = request;
    if (fail) {
      return Future<String>.error(const AiFailure('连接超时，输入已保留。'));
    }
    return pending ?? Future.value(_response);
  }
}

class _StalledClient implements HttpClient {
  var closed = false;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      Completer<HttpClientRequest>().future;

  @override
  void close({bool force = false}) => closed = force;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
