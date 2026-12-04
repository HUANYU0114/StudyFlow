import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/ai_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/ai_candidate.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/integrations/ai_provider.dart';

final now = DateTime(2026, 12, 1, 17);
AiCandidate draft(
  AiKind kind,
  AiAction action,
  Map<String, String> fields, {
  List<String> clear = const [],
  String? match,
}) => AiCandidate(kind, action, fields, clear: clear, match: match);

void main() {
  late StudyFlowDatabase db;
  late AiImportService service;
  late DriftLocalItemRepository store;
  setUp(() {
    db = StudyFlowDatabase(NativeDatabase.memory());
    service = AiImportService(db);
    store = DriftLocalItemRepository(db);
  });
  tearDown(() => db.close());

  Future<void> add(List<AiCandidate> input) async {
    await service.apply(
      input.map(AiSelection.new).toList(),
      await service.read(now),
      now,
    );
  }

  test(
    'scoped semantic reference refines CET and retains date, identity and other attributes',
    () async {
      await store.add(
        const LocalItem(
          id: 'original',
          kind: ItemKind.exam,
          source: ItemSource.manual,
          title: '四六级考试',
          precision: TimePrecision.date,
          civilDate: '2026-12-12',
          completeness: DataCompleteness.partial,
          updatedAtUtcMs: 1,
          courseId: 'associated-course',
          notes: '准考证',
          reminderMinutes: 30,
        ),
      );
      final world = await service.read(now);
      final original = world.recall('我只参加六级，15:00开始').single;
      expect(original.id, 'original');
      final context = world.matchingContext('m1', original);
      expect(context.keys, [
        'ref',
        'kind',
        'title',
        'date',
        'start',
        'end',
        'aliases',
      ]);
      expect(jsonEncode(context), isNot(contains('associated-course')));
      final proposed = world.propose(
        draft(AiKind.exam, AiAction.supplement, {
          'title': '六级考试',
          'start': '15:00',
          'end': '17:25',
        }, match: 'm1'),
        {'m1': original},
        intent: '我只参加六级',
      );
      expect(proposed.target, original.id);
      expect(world.differences(proposed).first.after, '六级考试');
      expect((await store.listActive()).single.title, '四六级考试');
      expect((await service.apply([proposed], world, now)).written, 1);
      final saved = (await store.listActive()).single;
      expect(saved.id, original.id);
      expect(saved.civilDate, '2026-12-12');
      expect(saved.reminderMinutes, 30);
      expect(saved.courseId, 'associated-course');
      expect(saved.notes, '准考证');
      final reopened = await AiImportService(db).read(now);
      expect(reopened.aliases[saved.id], ['四六级考试']);
      expect(reopened.recall('原来的四六级考试').single.id, saved.id);
      final replayOriginal = reopened.propose(
        draft(AiKind.exam, AiAction.add, {
          'title': '四六级考试',
          'date': '2026-12-12',
        }),
        {},
        intent: '',
      );
      expect(await service.apply([replayOriginal], reopened, now), (
        written: 0,
        duplicates: 1,
      ));
      expect((await store.listActive()).single.title, '六级考试');
      final retry = reopened.propose(
        draft(AiKind.exam, AiAction.add, {
          'title': '六级考试',
          'date': '2026-12-12',
          'start': '15:00',
          'end': '17:25',
        }),
        {},
        intent: '',
      );
      expect(await service.apply([retry], reopened, now), (
        written: 0,
        duplicates: 1,
      ));
    },
  );

  test(
    'ambiguity, explicit additions, absent update target and bad tokens',
    () async {
      await add([
        for (final date in ['2026-12-02', '2026-12-03'])
          draft(AiKind.schedule, AiAction.add, {'title': '会议', 'date': date}),
      ]);
      final world = await service.read(now);
      final update = draft(AiKind.schedule, AiAction.update, {
        'title': '会议',
        'location': '新场地',
      }, match: 'm1');
      final ambiguous = world.propose(update, {
        'm1': world.items.first,
      }, intent: '修改会议');
      expect(ambiguous.target, isNull);
      final targeted = world.propose(
        draft(AiKind.schedule, AiAction.update, {
          'title': '会议',
          'previousDate': '2026-12-03',
          'location': '新场地',
        }),
        {},
        intent: '修改会议',
      );
      expect(
        targeted.target,
        world.items.singleWhere((e) => e.civilDate == '2026-12-03').id,
      );
      final extra = world.propose(
        draft(AiKind.schedule, AiAction.add, {
          'title': '会议',
          'date': '2026-12-04',
        }),
        {},
        intent: '再新增一次会议',
      );
      expect(extra.candidate.action, AiAction.add);
      expect(extra.target, isNull);
      final missing = world.propose(
        draft(AiKind.exam, AiAction.add, {'title': '不存在的考试'}),
        {},
        intent: '修改考试',
      );
      expect(missing.candidate.action, AiAction.update);
      await expectLater(
        service.apply([missing], world, now),
        throwsA(isA<AiFailure>()),
      );
      await service.apply([extra, targeted], world, now);
      expect(await store.listActive(), hasLength(3));
      expect(
        () => parseAiCandidates(
          '{"items":[{"kind":"schedule","action":"update","fields":{},"evidence":"通知","uncertain":[],"match":"other"}]}',
          world.context,
          offered: {'m1': AiKind.schedule},
        ),
        throwsA(isA<AiFailure>()),
      );
    },
  );

  test(
    'timing updates, location patches and explicit clear survive synchronization',
    () async {
      final peer = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(peer.close);
      final from = LocalSync(db);
      final to = LocalSync(peer);
      final primary = await from.deviceId();
      await from.configurePrimary(primary);
      await to.configurePrimary(primary);
      await add([
        draft(AiKind.exam, AiAction.add, {
          'title': '考试',
          'date': '2026-12-03',
          'start': '14:00',
          'notes': '携带证件',
        }),
        draft(AiKind.todo, AiAction.add, {
          'title': '交表',
          'date': '2026-12-04',
          'start': '14:00',
        }),
      ]);
      await to.apply(await from.exportAfter({}));
      final world = await service.read(now);
      final exam = world.items.singleWhere((e) => e.kind == ItemKind.exam);
      final todo = world.items.singleWhere((e) => e.kind == ItemKind.todo);
      final changes = [
        AiSelection(
          draft(
            AiKind.exam,
            AiAction.update,
            {'start': '15:00', 'location': '教西C9-901'},
            clear: ['notes'],
          ),
          target: exam.id,
        ),
        AiSelection(
          draft(AiKind.todo, AiAction.update, {'start': '13:00'}),
          target: todo.id,
        ),
      ];
      await service.apply(changes, world, now);
      final after = await from.exportAfter({});
      await to.apply(after);
      await to.apply(after);
      final rows = await DriftLocalItemRepository(peer).listActive();
      final revised = rows.singleWhere((e) => e.id == exam.id);
      expect(rows, hasLength(2));
      expect(revised.location, '教西C9-901');
      expect(revised.notes, isNull);
      expect(revised.civilDate, exam.civilDate);
      expect(
        rows.singleWhere((e) => e.id == todo.id).startsAtUtcMs,
        DateTime(2026, 12, 4, 13).millisecondsSinceEpoch,
      );
      await expectLater(
        service.apply(changes, world, now),
        throwsA(isA<AiFailure>()),
      );
    },
  );

  test(
    'room presentation prefers intact official token and recognizes only proven legacy pairs',
    () {
      expect(
        courseDisplayLocation('教学西楼C座 教西C9-901', officialRoom: '教西C9-901'),
        '教西C9-901',
      );
      expect(courseDisplayLocation('教学西楼C座 教西C9-901'), '教西C9-901');
      expect(
        courseDisplayLocation('教学西楼C座 -204', officialRoom: '-204'),
        '教学西楼C座 -204',
      );
      expect(courseDisplayLocation('-204'), isNull);
      expect(courseDisplayLocation('教学西楼D座 教西C9-901'), '教学西楼D座 教西C9-901');
    },
  );
}
