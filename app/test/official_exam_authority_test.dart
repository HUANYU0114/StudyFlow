import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/collected_education.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/official_import.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:studyflow/data/sync/local_sync.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart' as jwxt;
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/domain/reminders.dart';
import 'package:studyflow/domain/widget_projection.dart';
import 'package:studyflow/integrations/education_boundary.dart';
import 'phase3_official_import_test.dart' as fx;

typedef Row = Map<String, dynamic>;
Row exam({
  String? id = 'E1',
  String date = '2026-11-29',
  String time = '14:00',
  String room = 'A2',
  String type = '期末',
}) => {
  'examId': ?id,
  'courseName': '合成考试',
  'examType': type,
  'examDate': date,
  'startTime': time,
  'endTime': '16:00',
  'location': room,
};

class _AlarmStore implements ReminderTransport {
  final Map<String, String> tokens = {};
  final cancelled = <String>[];
  int writes = 0;
  @override
  Future<Map<String, String>> scheduled() async => Map.of(tokens);
  @override
  Future<void> reconcile({
    required List<String> cancel,
    required List<ReminderEntry> upsert,
  }) async {
    cancelled.addAll(cancel);
    for (final id in cancel) {
      tokens.remove(id);
    }
    for (final entry in upsert) {
      tokens[entry.id] = entry.registration;
      writes++;
    }
  }
}

void main() {
  final term = jwxt.parseSemesterDetail(fx.semester()).value!;
  final now = DateTime(2026, 11, 27, 7);
  late StudyFlowDatabase db;
  late OfficialImportService service;
  late DriftLocalItemRepository repo;
  setUp(() {
    db = StudyFlowDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    service = OfficialImportService(db);
    repo = DriftLocalItemRepository(db);
  });
  Future<OfficialImportPreview> preview(
    List<Row> rows, {
    String? status,
    Row extra = const {},
  }) {
    final page = EducationPageResult(
      status ?? (rows.isEmpty ? 'empty' : 'ok'),
      stage: '读取',
      body: {
        'examComplete': true,
        'examTermId': '212',
        'examCount': rows.length,
        'examCapturedAt': DateTime.now().millisecondsSinceEpoch,
        'diagnosis': {
          'source': 'official_school',
          'ready': true,
          'route': '/student/for-std/exam-arrange/:detail',
        },
        'records': rows,
        if (rows.isEmpty) 'emptyScope': 'unfinished',
        ...extra,
      },
    );
    final payload = CollectedEducation(term, {EducationDataset.exams: page});
    return service.preview(exams: payload.exams, examTermId: '212', now: now);
  }

  Future<void> apply(List<Row> rows) async {
    await service.apply(
      await preview(rows),
      now: now,
      activateCurrentTerm: false,
    );
  }

  Future<List<ReminderEntry>> reminders() async => const ReminderPlanner().plan(
    items: await repo.listActive(),
    academic: AcademicSnapshot([]),
    rules: ReminderRules(enabled: true),
    now: now,
  );
  test(
    'WebView integral double milliseconds retain authority, malformed or stale timestamps do not',
    () async {
      await apply([exam()]);
      final stamp = DateTime.now().millisecondsSinceEpoch.toDouble();
      expect(
        (await preview([], extra: {'examCapturedAt': stamp})).withdrawals,
        hasLength(1),
      );
      for (final invalid in [
        stamp + 0.5,
        stamp.toString(),
        double.nan,
        double.infinity,
        stamp - 310000,
        stamp + 60000,
        null,
      ]) {
        expect(
          (await preview([], extra: {'examCapturedAt': invalid})).withdrawals,
          isEmpty,
        );
      }
    },
  );

  test(
    'reschedule replaces one alarm, withdrawal cancels it, republication registers only once',
    () async {
      final store = _AlarmStore();
      final scheduler = ReminderScheduler(store);
      Future<void> refresh(List<Row> rows) async {
        await apply(rows);
        await scheduler.apply(await reminders(), now: now);
      }

      await refresh([exam()]);
      final first = store.tokens.values.single;
      await refresh([exam(date: '2026-12-03')]);
      expect(store.tokens.values.single, isNot(first));
      final moved = store.tokens.keys.single;
      await refresh([]);
      expect(store.cancelled, contains(moved));
      expect(store.tokens, isEmpty);
      await refresh([exam(date: '2026-12-04')]);
      await refresh([exam(date: '2026-12-04')]);
      expect(store.tokens, hasLength(1));
      expect(store.writes, 3);
    },
  );

  test('an earlier cached page cannot undo a fresher import', () async {
    await apply([exam()]);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    await db
        .update(db.localItems)
        .write(LocalItemsCompanion(updatedAtUtcMs: Value(stamp)));
    final stale = await preview([], extra: {'examCapturedAt': stamp - 1000});
    expect(stale.canImport, isFalse);
    expect(stale.examMatchCounts['expiredSnapshot'], 1);
  });

  test(
    'missed withdrawal then republished, ID appears and disappears',
    () async {
      await apply([exam(id: null)]);
      final old = (await repo.listActive()).single;
      await apply([exam(date: '2026-12-02')]);
      final republished = (await repo.listActive()).single;
      expect(republished.id, old.id);
      expect(examArrangement(republished), '2026-12-02 · 14:00–16:00 · A2');
      await apply([exam(id: null, date: '2026-12-02', room: 'B2')]);
      final latest = (await repo.listActive()).single;
      expect(latest.sourceRecordId, republished.sourceRecordId);
      expect(latest.location, 'B2');
      expect((await reminders()), hasLength(1));
    },
  );

  test(
    'old simultaneous records at different times converge to the one still listed',
    () async {
      await apply([exam(id: null), exam(id: null, date: '2026-12-01')]);
      expect(await repo.listActive(), hasLength(2));
      await apply([exam(id: null, date: '2026-12-01')]);
      expect((await repo.listActive()).single.civilDate, '2026-12-01');
      expect(await reminders(), hasLength(1));
    },
  );

  test(
    'two IDs for the same sitting are held, different types remain distinct',
    () async {
      await apply([exam()]);
      final conflict = await preview([exam(), exam(id: 'E2')]);
      expect(conflict.canImport, isFalse);
      expect(conflict.warnings.join(), contains('原安排'));
      await apply([exam(), exam(id: 'E2', type: '补考', date: '2026-12-01')]);
      expect(await repo.listActive(), hasLength(2));
    },
  );

  test(
    'withdraw and republish preserve personal fields, refresh reminders and widget',
    () async {
      await apply([exam()]);
      final original = (await repo.listActive()).single;
      final first = (await reminders()).single;
      await db
          .update(db.localItems)
          .write(const LocalItemsCompanion(notes: Value('带计算器')));
      expect((await preview([])).withdrawals.single.id, original.id);
      await apply([]);
      expect(await repo.listActive(), isEmpty);
      expect(await reminders(), isEmpty);
      expect(
        WidgetProjection.buildFeed(
          items: await repo.listActive(),
          now: now,
        ).exams,
        isEmpty,
      );
      expect((await preview([])).canImport, isFalse);
      await apply([exam(date: '2026-12-03', room: 'B3')]);
      final current = (await repo.listActive()).single;
      expect(current.id, original.id);
      expect(current.notes, '带计算器');
      expect(current.location, 'B3');
      expect(
        (await NoticeRepository(
          db,
        ).list(now)).any((n) => n.title.contains('重新发布')),
        isTrue,
      );
      expect(
        (await reminders()).single.at,
        first.at.add(const Duration(days: 4)),
      );
      expect(
        (await preview([exam(date: '2026-12-03', room: 'B3')])).canImport,
        isFalse,
      );
    },
  );
  test(
    'direct move with stable ID keeps separate sittings and venue',
    () async {
      await apply([exam(), exam(id: 'E2', date: '2026-12-01')]);
      final old = (await repo.listActive()).firstWhere(
        (e) => e.civilDate == '2026-11-29',
      );
      await apply([
        exam(time: '13:30', room: 'B4'),
        exam(id: 'E2', date: '2026-12-01'),
      ]);
      final rows = await repo.listActive();
      expect(rows, hasLength(2));
      final changed = rows.firstWhere((e) => e.id == old.id);
      expect(changed.location, 'B4');
      expect(changed.startsAtUtcMs, old.startsAtUtcMs! - 1800000);
      await apply([exam(id: 'E2', date: '2026-12-01')]);
      final notices = await NoticeRepository(db).list(now);
      expect(notices.any((n) => n.title.contains('已撤回')), isTrue);
      expect(notices.firstWhere((n) => n.title.contains('时间更新')).read, isTrue);
      expect((await repo.listActive()).single.id, isNot(old.id));
    },
  );
  test('without ID only an unambiguous matching exam type moves', () async {
    await apply([exam(id: null)]);
    final old = (await repo.listActive()).single;
    await apply([exam(id: null, date: '2026-12-02')]);
    expect((await repo.listActive()).single.id, old.id);
    await apply([]);
    await apply([exam(id: null, date: '2026-12-04')]);
    expect((await repo.listActive()).single.id, old.id);
  });
  test(
    'failed, incomplete, stale and wrong-scope snapshots never withdraw',
    () async {
      await apply([exam()]);
      for (final status in [
        'restricted',
        'http_error',
        'timeout',
        'navigation_error',
        'authentication_required',
        'partial',
        'parse_error',
      ]) {
        expect(
          (await preview(
            [],
            status: status,
            extra: {'httpStatus': 412},
          )).canImport,
          isFalse,
          reason: status,
        );
      }
      for (final extra in <Row>[
        {'examComplete': false},
        {'examCount': 1},
        {'examTermId': '213'},
        {'diagnosis': {}},
        {'examCapturedAt': 0},
        {'emptyScope': null},
        {'interruption': 'restricted'},
      ]) {
        expect((await preview([], extra: extra)).withdrawals, isEmpty);
      }
      for (final rows in [
        [exam(id: 'B', time: '?')],
        [exam(id: 'B'), exam(id: 'C', time: '?')],
        [exam(id: 'B', date: '2027-03-15')],
        [exam(id: 'B'), exam(id: 'B')],
      ]) {
        expect((await preview(rows)).withdrawals, isEmpty);
      }
      final stale = await preview([]);
      await apply([exam(room: 'A7')]);
      await expectLater(
        service.apply(stale, now: now, activateCurrentTerm: false),
        throwsFormatException,
      );
      expect((await repo.listActive()).single.location, 'A7');
    },
  );
  test(
    'manual, past and outside-term exams survive a verified empty list',
    () async {
      await apply([exam(), exam(id: 'past', date: '2026-11-22')]);
      for (final manual in [true, false]) {
        await repo.add(
          LocalItem(
            id: manual ? 'manual' : 'other',
            kind: ItemKind.exam,
            title: '合成考试',
            source: manual ? ItemSource.manual : ItemSource.official,
            sourceRecordId: manual ? null : 'jwxt:exam:other',
            precision: TimePrecision.minute,
            completeness: DataCompleteness.complete,
            civilDate: manual ? '2026-11-29' : '2027-02-20',
            startsAtUtcMs:
                (manual
                        ? DateTime(2026, 11, 29, 14)
                        : DateTime(2027, 2, 20, 14))
                    .millisecondsSinceEpoch,
            updatedAtUtcMs: now.millisecondsSinceEpoch,
          ),
        );
      }
      await apply([]);
      expect(
        (await repo.listActive()).map((i) => i.civilDate),
        unorderedEquals(['2026-11-22', '2026-11-29', '2027-02-20']),
      );
    },
  );
  test(
    'two local sync peers reject replay of stale baseline and accept republication',
    () async {
      final other = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      final a = LocalSync(db), b = LocalSync(other);
      final peer = DriftLocalItemRepository(other);
      final primary = await a.deviceId();
      await a.configurePrimary(primary);
      await b.configurePrimary(primary);
      await apply([exam()]);
      final baseline = await a.exportAfter({});
      await b.apply(baseline);
      expect(await peer.listActive(), hasLength(1));
      await apply([]);
      await b.apply(await a.exportAfter(await b.checkpoint()));
      await b.apply(baseline);
      await a.apply(await b.exportAfter({}));
      expect(await peer.listActive(), isEmpty);
      expect(await repo.listActive(), isEmpty);
      await apply([exam(date: '2026-12-08')]);
      await b.apply(await a.exportAfter(await b.checkpoint()));
      expect((await peer.listActive()).single.civilDate, '2026-12-08');
    },
  );
}
