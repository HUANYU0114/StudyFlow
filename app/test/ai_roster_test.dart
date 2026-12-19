import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/ai_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/domain/ai_candidate.dart';
import 'package:studyflow/domain/reminders.dart';
import 'package:studyflow/integrations/ai_provider.dart';

// Synthetic material. No real students, school records or provider requests.
const _table = '''工程训练小项目名单
组别 项目 日期 时段 地点
甲组 数控 2027年1月2日 8：30-10:00 A101
乙组 焊接 2027/1/3 13:00-15:30 B202
甲组 车削 日期待通知
甲组 提交报告 2027/1/4 18:00''';

const _result = '''```json
{"items":[
  {"kind":"schedule","action":"add","name":"数控","date":"2027年1月2日","startTime":"8：30","endTime":"10:00","location":"A101","evidence":"甲组 数控 2027年1月2日 8：30-10:00 A101"},
  {"kind":"schedule","action":"add","fields":{},"evidence":"甲组 车削 日期待通知"},
  {"kind":"schedule","action":"add","fields":{"id":"invalid","title":"禁止指定数据库 ID"},"evidence":"车削"},
  {"kind":"todo","action":"add","fields":{"title":"提交报告","date":"2027/1/4","start":"18:00"},"evidence":"甲组 提交报告 2027/1/4 18:00"}
]}
```''';

void main() {
  final now = DateTime(2027, 1, 1);
  final context = AiContext(now, null);

  test(
    'midnight slot carries its finish day and flat updates still require a target',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = AiImportService(db);
      final preview = await service.read(now);
      final task = AiCandidate(AiKind.task, AiAction.add, {
        'title': '排程',
        'date': '2027-01-02',
        'start': '23:30',
        'end': '24:00',
        'duration': '30',
      });
      final slot = preview.slots(task, []).single;
      expect(slot['lastDate'], '2027-01-03');
      expect(slot['end'], '00:00');
      expect(preview.problem(AiSelection(slot)), isNull);
      final update = parseAiCandidates(
        '''{"kind":"todo","action":"修改","dueTime":"8:30","evidence":"8:30"}''',
        context,
      ).single;
      expect(update['start'], '08:30');
      expect(preview.problem(AiSelection(update)), isNotNull);
    },
  );
  test(
    'normalized midnight survives preview, write, edit, delete and re-add',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = AiImportService(db);
      final repo = DriftLocalItemRepository(db);
      final batch = parseAiBatch(
        """
    {"items":[
      {"kind":"待办","action":"新增","title":"报告","date":"2027/12/31","start":"24:00","evidence":"报告"},
      {"kind":"Schedule","action":"create","title":"实验","date":"2028-2-29","start":"8:30","end":"24:00","evidence":"实验"}
    ]}""",
        context,
        sourceText: '报告 2027/12/31 24:00 实验 2028-2-29 8:30-24:00',
      );
      expect(batch.rejected, isEmpty);
      final preview = await service.read(now);
      final rows = batch.candidates
          .map((c) => preview.propose(c, {}, intent: c.evidence!))
          .toList();
      expect(rows.first.candidate['date'], '2028-01-01');
      expect(rows.last.candidate['lastDate'], '2028-03-01');
      expect(rows.every((e) => preview.problem(e) == null), true);
      expect((await service.apply(rows, preview, now)).written, 2);
      final items = await repo.listActive();
      final todo = items.singleWhere((x) => x.title == '报告');
      expect(todo.startsAtUtcMs, DateTime(2028).millisecondsSinceEpoch);
      expect(
        items.singleWhere((x) => x.title == '实验').endsAtUtcMs,
        DateTime(2028, 3).millisecondsSinceEpoch,
      );
      final update = AiSelection(
        AiCandidate(AiKind.todo, AiAction.update, {'start': '24:00'}),
        target: todo.id,
      );
      expect(
        (await service.apply([update], await service.read(now), now)).written,
        1,
      );
      expect(
        (await repo.listActive()).singleWhere((x) => x.id == todo.id).civilDate,
        '2028-01-02',
      );
      expect(
        await repo.markDeleted(todo.id, now.millisecondsSinceEpoch + 10),
        true,
      );
      expect(
        (await service.apply(
          [rows.first],
          await service.read(now),
          now,
        )).written,
        1,
      );
      expect((await repo.listActive()).any((x) => x.id == todo.id), false);
      expect(
        (await service.apply(
          [rows.first],
          await service.read(now),
          now,
        )).duplicates,
        1,
      );
    },
  );

  test(
    'manual preview accepts common clocks and rejects invalid or unanchored midnight',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final workspace = await AiImportService(db).read(now);
      for (final value in [
        '0:00',
        '00:00',
        '8:30',
        '24:00',
        '24:01',
        '25:00',
        '8:60',
      ]) {
        final row = AiSelection(
          AiCandidate(AiKind.todo, AiAction.add, {
            'title': '作业',
            'date': '2027年1月2日',
            'start': value,
          }),
        );
        expect(
          workspace.problem(row) == null,
          ['0:00', '00:00', '8:30', '24:00'].contains(value),
        );
      }
      expect(
        workspace.problem(
          AiSelection(
            AiCandidate(AiKind.todo, AiAction.add, {
              'title': '作业',
              'start': '24:00',
            }),
          ),
        ),
        isNotNull,
      );
    },
  );

  test(
    'mixed roster previews valid rows only, confirms into SQLite and schedules real planner entries',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = AiImportService(db);
      final preview = await service.read(now);
      final batch = parseAiBatch(_result, context, sourceText: _table);
      expect(batch.rejected.single, contains('第3条'));
      expect(batch.candidates, hasLength(3));
      expect(batch.candidates.first['start'], '08:30');
      expect(batch.candidates.first['date'], '2027-01-02');
      final rows = batch.candidates
          .map((c) => preview.propose(c, {}, intent: c.evidence!))
          .toList();
      expect(preview.problem(rows[1]), contains('缺少事项内容'));
      final valid = rows.where((e) => preview.problem(e) == null).toList();
      expect(valid, hasLength(2));
      expect(await DriftLocalItemRepository(db).listActive(), isEmpty);
      await expectLater(
        service.apply(rows, preview, now),
        throwsA(isA<AiFailure>()),
      );
      expect(await DriftLocalItemRepository(db).listActive(), isEmpty);
      expect(await service.apply(valid, preview, now), (
        written: 2,
        duplicates: 0,
      ));
      final live = await service.read(now);
      expect(await service.apply(valid, live, now), (
        written: 0,
        duplicates: 2,
      ));
      final alarms = const ReminderPlanner().plan(
        items: live.items,
        academic: live.snapshot,
        rules: ReminderRules(enabled: true),
        now: now,
      );
      expect(
        alarms.map((e) => e.at),
        unorderedEquals([
          DateTime(2027, 1, 2, 8),
          DateTime(2027, 1, 4, 17, 30),
        ]),
      );
      expect(alarms.map((e) => e.title), unorderedEquals(['提交报告', '数控']));
    },
  );
  test('unsupported and invented fields never become scheduled values', () {
    final fake = parseAiBatch(
      '''[{"kind":"schedule","action":"add","fields":{"title":"车削","date":"2027-01-14","start":"08:00","location":"C502"},"evidence":"车削"}]''',
      context,
      sourceText: '车削 日期待通知',
    ).candidates.single;
    expect(fake.uncertain, containsAll(['date', 'start', 'location']));
    expect(fake.fields, {'title': '车削'});
    final missing = parseAiBatch(
      '{"kind":"todo","action":"add","title":"报告"}',
      context,
    );
    expect(missing.candidates.single.reviewReason, contains('材料摘录'));
    final malformed = parseAiBatch('''{"items":[
   {"kind":"exam","action":"add","fields":{"title":"考试","date":"2026-02-29"},"evidence":"考试"},
   {"kind":"todo","action":"add","fields":{"title":["错误"]}},
   {"kind":"todo","action":"update","fields":{"startTime":"14:00"},"clear":["start"]},
   {"kind":"todo","action":"cancel","fields":{},"match":"forged"},
   {"kind":"course","action":"supplement","fields":{}},
   {"kind":"todo","action":"add","fields":{"title":"报告","name":"矛盾"}},
   {"kind":"todo","action":"add","fields":{"title":"报告"},"execute":"x"}
  ]}''', context);
    expect(malformed.candidates.single.uncertain, contains('date'));
    expect(malformed.rejected, hasLength(6));
    expect(malformed.rejected.first, contains('名称'));
    expect(
      () => parseAiBatch('{"items":[],"execute":"x"}', context),
      throwsA(isA<AiFailure>()),
    );
    expect(
      () => parseAiBatch(jsonEncode(List.filled(61, {})), context),
      throwsA(isA<AiFailure>()),
    );
    expect(
      () => parseAiBatch('```json\n{}\n``` extra', context),
      throwsA(isA<AiFailure>()),
    );
    expect(
      containsAiKey(
        r'```json'
            '\n'
            r'{"items":["f\u0069xture"]}'
            '\n```',
        'fixture',
      ),
      isTrue,
    );
  });
  test(
    'misdirected updates require a new selection; conflicting intent requires review',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = AiImportService(db);
      await service.apply(
        [
          for (final title in ['数控', '车削'])
            AiSelection(
              AiCandidate(AiKind.schedule, AiAction.add, {
                'title': title,
                'date': '2027-01-02',
              }),
            ),
        ],
        await service.read(now),
        now,
      );
      final live = await service.read(now);
      final wrong = live.propose(
        AiCandidate(AiKind.schedule, AiAction.update, {
          'title': '数控',
          'location': 'A101',
        }, match: 'm1'),
        {'m1': live.items.firstWhere((i) => i.title == '车削')},
        intent: '修改数控',
      );
      expect(wrong.target, isNull);
      expect(live.problem(wrong), contains('原事项'));
      final action = live.propose(
        AiCandidate(AiKind.schedule, AiAction.cancel, {'title': '车削'}),
        {},
        intent: '新增车削',
      );
      expect(action.candidate.action, AiAction.add);
      expect(action.target, isNull);
      expect(live.problem(action), contains('操作'));
      final invalid = AiSelection(
        AiCandidate(AiKind.todo, AiAction.add, {
          'title': '报告',
          'date': '2027-01-02',
          'start': '28:88',
        }),
      );
      expect(live.problem(invalid), contains('截止时刻'));
      await expectLater(
        service.apply([action], live, now),
        throwsA(isA<AiFailure>()),
      );
      expect((await service.read(now)).items, hasLength(2));
    },
  );
  test(
    'compatible JSON fallback is restricted to explicit mode refusal, once',
    () async {
      const error = '{"error":{"message":"response_format is not supported"}}';
      const ok =
          '{"choices":[{"finish_reason":"stop","message":{"content":"{}"}}]}';
      final settings = AiSettings(
        'https://fixture.invalid',
        'local',
        'test-token',
        false,
      );
      Future<String> run(_Client client) => HttpOverrides.runZoned(
        () => const OpenAiCompatibleProvider().complete(
          settings,
          AiRequest('JSON', 'fixture'),
        ),
        createHttpClient: (_) => client,
      );
      final supported = _Client([(422, error), (200, ok)]);
      expect(await run(supported), '{}');
      expect(supported.sent.first, contains('response_format'));
      expect(supported.sent.last, isNot(contains('response_format')));
      expect(supported.sent.first['messages'], supported.sent.last['messages']);
      expect(supported.closed, isTrue);
      for (final code in [400, 401, 403, 429, 500]) {
        final denied = _Client([
          (code, code == 400 ? '{"error":{"message":"invalid model"}}' : error),
        ]);
        await expectLater(run(denied), throwsA(isA<AiFailure>()));
        expect(denied.sent, hasLength(1));
      }
      final twice = _Client([(400, error), (400, error)]);
      await expectLater(run(twice), throwsA(isA<AiFailure>()));
      expect(twice.sent, hasLength(2));
    },
  );
}

class _Client implements HttpClient {
  _Client(this.script);
  final List<(int, String)> script;
  final sent = <Map<String, dynamic>>[];
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _Request(this);
  @override
  void close({bool force = false}) => closed = force;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Headers implements HttpHeaders {
  @override
  set contentType(ContentType? type) {}
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Request implements HttpClientRequest {
  _Request(this.client);
  final _Client client;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  void add(List<int> data) =>
      client.sent.add(jsonDecode(utf8.decode(data)) as Map<String, dynamic>);
  @override
  Future<HttpClientResponse> close() async {
    final (code, body) = client.script.removeAt(0);
    return _Response(code, body);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.body);
  @override
  final int statusCode;
  final String body;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
