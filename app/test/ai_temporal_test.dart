import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/ai_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/domain/ai_candidate.dart';

void main() {
  final now = DateTime(2026, 12, 20, 14, 25);
  final ctx = AiContext(now, null);
  AiCandidate row(
    String source, {
    Map<String, dynamic> extra = const {},
    List<String> unsure = const [],
  }) {
    return parseAiBatch(
      jsonEncode({
        'kind': 'schedule',
        'action': 'add',
        'fields': {'title': '大班会', ...extra},
        'uncertain': unsure,
        'evidence': source.split('\n').first,
      }),
      ctx,
      sourceText: source,
    ).candidates.single;
  }

  test('local clock, timezone and ISO week anchor', () {
    final clock = jsonDecode(ctx.prompt);
    expect(clock['weekdayName'], '星期日');
    expect(clock['timeZone'], now.timeZoneName);
    expect(clock['monday'], '2026-12-14');
    expect(ctx.resolve('下周一'), '2026-12-21');
    expect(ctx.resolve('本周日'), '2026-12-20');
    expect(ctx.resolve('下下周日'), '2027-01-03');
  });

  test(
    'incomplete model output to preview, database, reminder and duplicate',
    () async {
      const notes = '线上签署提醒（全员覆盖），设备拆装注意事项，期末复习与考风考纪@全体成员';
      const input =
          '本周日（今天）晚7点临时召开大班会通知\n时间：19:00\n地点：教西 D206\n时长：30分钟\n班会议题：$notes';
      final c = row(
        input,
        extra: {
          'date': null,
          'start': '19:00',
          'location': '教西D206',
          'notes': '线上签署提醒',
        },
        unsure: ['date', 'end'],
      );
      expect(c.fields, {
        'title': '大班会',
        'date': '2026-12-20',
        'start': '19:00',
        'end': '19:30',
        'location': '教西 D206',
        'notes': notes,
      });
      expect(c.uncertain, isEmpty);
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = AiImportService(db);
      final w = await service.read(now);
      final entry = w.propose(c, {}, intent: input);
      expect(w.problem(entry), isNull);
      expect((await service.apply([entry], w, now)).written, 1);
      final saved = await service.read(now);
      expect(saved.items.single.reminderMinutes, 30);
      expect(
        saved.items.single.endsAtUtcMs,
        DateTime(2026, 12, 20, 19, 30).millisecondsSinceEpoch,
      );
      expect(saved.propose(c, {}, intent: input).target, saved.items.single.id);
      expect((await service.apply([entry], saved, now)).duplicates, 1);
    },
  );
  test('Chinese, week boundary, default and explicit midnight', () {
    final c = row('下周一晚上十一点半 会议 一个半小时');
    expect(c['date'], '2026-12-21');
    expect(c['start'], '23:30');
    expect(c['end'], '01:00');
    expect(c['lastDate'], '2026-12-22');
    expect(row('明天下午三点一刻 提前30分钟提醒')['end'], '16:15');
    expect(row('今天晚上七点到八点半')['end'], '20:30');
    expect(row('今晚23:30至次日0:00')['lastDate'], '2026-12-21');
    expect(row('今天24:00开会')['date'], '2026-12-21');
    expect(row('明天8:30到10:00')['end'], '10:00');
    expect(
      row(
        '今天19:00开会30分钟',
        extra: {'durationMinutes': 30, 'end': '19:30'},
      )['end'],
      '19:30',
    );
  });
  test('conflicting day and independent rows', () {
    expect(row('明天或后天晚上七点').uncertain, contains('date'));
    final batch = parseAiBatch(
      jsonEncode([
        for (final source in ['明天晚7点 半小时', '后天上午九点 两小时'])
          {
            'kind': 'schedule',
            'action': 'add',
            'fields': {'title': '排练'},
            'evidence': source,
          },
      ]),
      ctx,
      sourceText: '明天晚7点 半小时\n后天上午九点 两小时',
    );
    expect(batch.candidates.map((e) => e['end']), ['19:30', '11:00']);
  });
}
