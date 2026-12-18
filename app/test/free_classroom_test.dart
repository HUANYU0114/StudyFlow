import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/free_classroom.dart';
import 'package:studyflow/ui/pages/free_classroom_page.dart';
import 'package:studyflow/ui/pages/classroom_filter_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    rootBundle.evict('assets/free_classroom.js');
    final bytes = await rootBundle.load('assets/free_classroom.js');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async => bytes);
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
  });
  const scope = (campus: '友谊校区', date: '2026-12-13');
  final base = <String, Object>{
    'campus': scope.campus,
    'date': scope.date,
    'building': '',
    'fresh': true,
    'generation': 2,
    'status': 'ready',
    'rows': [
      {'name': '西馆XA103', 'mask': '0000110000111'},
    ],
  };
  RoomSnapshot read(Map<String, Object> patch) =>
      RoomSnapshot.parse(scope, 2, {...base, ...patch});
  test('two observed day excerpts, clipped ranges and unknowns', () {
    expect(const RoomRow('西馆XA103', '1111110000000').intervals(1, 13, 1), [
      (first: 1, last: 6),
    ]);
    expect(read({}).filter(1, 13, 1).single.periods, [
      (first: 5, last: 6),
      (first: 11, last: 13),
    ]);
    expect(read({}).filter(6, 12, 2).single.periods, [(first: 11, last: 12)]);
    expect(const RoomRow('A', '1?10000000001').intervals(1, 13, 1).length, 3);
  });
  test('reject stale and mismatched grids', () {
    for (final patch in <Map<String, Object>>[
      {'date': '2026-12-12'},
      {'generation': 1},
      {'campus': '长安校区'},
      {'building': '诚字楼'},
      {'fresh': false},
    ]) {
      expect(read(patch).status, RoomStatus.mismatch);
    }
  });
  test('only accept explicit empty and complete rows', () {
    for (final rows in [
      [],
      [
        {'name': 'A', 'mask': '11'},
      ],
      [
        {'name': 'A', 'mask': '111111111111X'},
      ],
      ...[
        [...base['rows'] as List, ...base['rows'] as List],
      ],
    ]) {
      expect(read({'rows': rows}).status, RoomStatus.invalid);
    }
    expect(read({'rows': [], 'status': 'empty'}).status, RoomStatus.invalid);
    expect(
      read({'rows': [], 'status': 'empty', 'explicit': true}).status,
      RoomStatus.empty,
    );
    for (final s in [
      RoomStatus.expired,
      RoomStatus.restricted,
      RoomStatus.cancelled,
      RoomStatus.network,
      RoomStatus.timeout,
    ]) {
      expect(read({'status': s.name}).status, s);
    }
  });
  test('accept only recognized campus labels', () {
    const auto = (campus: '', date: '2026-12-13');
    expect(
      RoomSnapshot.parse(auto, 2, {...base, 'campus': '长安校区'}).scope.campus,
      '长安校区',
    );
    expect(
      RoomSnapshot.parse(auto, 2, {...base, 'campus': '未知'}).status,
      RoomStatus.mismatch,
    );
  });
  test(
    'both campuses share a date and generation but keep separate room identities',
    () {
      const both = (campus: '', date: '2026-12-13');
      final other = {...base, 'campus': '长安校区'};
      RoomSnapshot batch(List<Object> parts) =>
          RoomSnapshot.parse(both, 2, {'status': 'batch', 'parts': parts});
      expect(
        batch([base, other]).filter(1, 13, 1).map((r) => r.campus).toSet(),
        {'友谊校区', '长安校区'},
      );
      expect(batch([base, base]).status, RoomStatus.mismatch);
      expect(
        batch([
          base,
          {...other, 'generation': 1},
        ]).incomplete,
        RoomStatus.mismatch,
      );
      expect(batch([base]).incomplete, RoomStatus.mismatch);
      final duplicate = {'name': 'X', 'mask': '1111111111111'};
      final except = batch([
        base,
        {
          ...other,
          'rows': [
            duplicate,
            duplicate,
            {'name': 'Y', 'mask': '0000111111111'},
          ],
        },
      ]);
      expect(except.omitted, 2);
      expect(except.rows.last.name, 'Y');
      final partial = batch([
        base,
        {
          ...other,
          'rows': [duplicate, duplicate],
        },
      ]);
      expect(partial.scope.campus, scope.campus);
      expect(partial.incomplete, RoomStatus.invalid);
    },
  );
  testWidgets(
    'expired classroom session asks for a new login without retrying',
    (tester) async {
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger = tester.binding.defaultBinaryMessenger;
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return 'expired';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: FreeClassroomPage()));
      await tester.tap(find.text('查询空闲教室'));
      await tester.pumpAndSettle();
      expect(find.textContaining('认证已失效'), findsOneWidget);
      expect(find.textContaining('官方访问受限'), findsNothing);
      expect(calls, 1);
    },
  );

  testWidgets('restriction is visible with the affected site and HTTP status', (
    tester,
  ) async {
    const channel = MethodChannel('app.studyflow.mobile/education');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          jsonEncode({'status': 'restricted', 'site': 'service', 'code': 412}),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: FreeClassroomPage()));
    await tester.tap(find.text('查询空闲教室'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.textContaining('教室服务 HTTP 412'), findsOneWidget);
    expect(find.text('重新查询'), findsOneWidget);
    expect(find.textContaining('请等待服务恢复'), findsOneWidget);
    expect(find.textContaining('独立的服务认证'), findsNothing);
    expect(find.textContaining('认证已失效'), findsNothing);
  });
  testWidgets(
    'two campuses filter locally and restore without another portal visit',
    (tester) async {
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger = tester.binding.defaultBinaryMessenger;
      var queries = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        queries++;
        final today = DateTime.now().toIso8601String().substring(0, 10);
        return jsonEncode({
          'status': 'batch',
          'parts': [
            for (final c in ['友谊校区', '长安校区'])
              {
                ...base,
                'date': today,
                'generation': 1,
                'campus': c,
                'rows': [
                  {'name': c == '友谊校区' ? 'A' : 'B', 'mask': '1111111111111'},
                ],
              },
          ],
        });
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final session = ClassroomSession();
      await tester.pumpWidget(
        MaterialApp(home: FreeClassroomPage(session: session)),
      );
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
      }

      await tap('查询空闲教室');
      expect(find.textContaining('1 间'), findsOneWidget);
      expect(find.text('两校区'), findsNothing);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsNothing);
      await tap('长安校区');
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(home: FreeClassroomPage(session: session)),
      );
      expect(find.text('B'), findsOneWidget);
      await tap('友谊校区');
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsNothing);
      expect(queries, 1);
    },
  );
  test(
    'official building prefixes share one area without merging other buildings',
    () {
      for (final side in ['东', '西']) {
        for (final wing in ['A', 'B', 'C', 'D']) {
          final expected = '教学$side楼$wing座';
          expect(roomArea('长安校区 · 教学$side楼$wing-101'), expected);
          expect(roomArea('教$side${wing}1-303'), expected);
          expect(roomArea('教$side${wing}2-106'), expected);
          expect(roomArea('$expected-104'), expected);
        }
      }
      expect(roomArea('教学东楼A110（报告厅）'), '教学东楼A座');
      expect(roomArea('教东A106操作间MS'), '教学东楼A座');
      expect(roomArea('东馆A101'), '东馆');
      expect(roomArea('分析测试中心117'), '分析测试中心');
    },
  );
  testWidgets('area selection is local, per campus and resettable', (
    tester,
  ) async {
    const channel = MethodChannel('app.studyflow.mobile/education');
    final messenger = tester.binding.defaultBinaryMessenger;
    var queries = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      queries++;
      final today = DateTime.now().toIso8601String().substring(0, 10);
      return jsonEncode({
        'status': 'batch',
        'parts': [
          for (final c in ['友谊校区', '长安校区'])
            {
              ...base,
              'date': today,
              'generation': 1,
              'campus': c,
              'rows': [
                for (final name in ['教西C1-204', '教东C1-204', '教学东楼A110（报告厅）'])
                  {'name': name, 'mask': '1111111111111'},
              ],
            },
        ],
      });
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final session = ClassroomSession();
    await tester.pumpWidget(
      MaterialApp(home: FreeClassroomPage(session: session)),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }

    await tap('查询空闲教室');
    Future<void> choose(String label) async {
      await tester.tap(find.byTooltip('选择教学楼'));
      await tester.pumpAndSettle();
      final item = label == '多选教学楼'
          ? find.widgetWithText(PopupMenuItem<String>, label)
          : find.widgetWithText(CheckedPopupMenuItem<String>, label);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await choose('教学东楼A座');
    expect(find.text('教学东楼A110（报告厅）'), findsOneWidget);
    expect(find.text('教东C1-204'), findsNothing);
    await choose('教学东楼C座');
    expect(find.text('教学东楼A110（报告厅）'), findsNothing);
    expect(find.text('教东C1-204'), findsOneWidget);
    expect(find.text('教西C1-204'), findsNothing);
    await choose('教学西楼C座');
    expect(find.text('教西C1-204'), findsOneWidget);
    expect(find.text('教东C1-204'), findsNothing);
    await tap('长安校区');
    expect(find.text('教东C1-204'), findsOneWidget);
    await tap('友谊校区');
    expect(find.text('教东C1-204'), findsNothing);
    await choose('多选教学楼');
    await tap('教学东楼C座');
    await tap('完成');
    expect(find.text('教东C1-204'), findsOneWidget);
    expect(find.text('教西C1-204'), findsOneWidget);
    expect(find.text('教学东楼A110（报告厅）'), findsNothing);
    await tap('第1–13节 · 连续至少 1 节');
    await tester.tap(find.byTooltip('增加一节'));
    await tester.pumpAndSettle();
    expect(session.filter.minimum, 2);
    await tap('重置');
    expect(session.filter.minimum, 1);
    expect(find.text('教学东楼A110（报告厅）'), findsOneWidget);
    expect(find.text('教东C1-204'), findsOneWidget);
    expect(queries, 1);
  });
  testWidgets('single campus does not display stale data for another campus', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('app.studyflow.mobile/education');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      expect(call.arguments, contains(today));
      return jsonEncode({
        ...base,
        'date': today,
        'generation': 1,
        'rows': [
          {'name': 'A', 'mask': '0?00110000111'},
          {'name': 'B', 'mask': '1111111111111'},
        ],
      });
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: FreeClassroomPage()));
    await tester.tap(find.text('查询空闲教室'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('第5–6节、第11–13节'), findsOneWidget);
    for (final label in ['空闲', '占用', '其他']) {
      expect(find.text(label), findsOneWidget);
    }
    final card = find.ancestor(of: find.text('A'), matching: find.byType(Card));
    final bars = tester
        .widgetList<Container>(
          find.descendant(of: card, matching: find.byType(Container)),
        )
        .where((c) => c.constraints?.maxHeight == 7)
        .map((c) => (c.decoration! as BoxDecoration).color)
        .toList();
    expect(bars, hasLength(13));
    expect(bars[0], const Color(0xffcf4944));
    expect(bars[1], const Color(0xffc6cbd2));
    expect(bars[4], const Color(0xff07835c));
    expect(find.textContaining('获取时间'), findsNothing);
    await tester.tap(find.byTooltip('查询说明'));
    await tester.pumpAndSettle();
    expect(find.textContaining('获取时间'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('B')).dy,
      lessThan(tester.getTopLeft(find.text('A')).dy),
    );
    await tester.tap(find.text('长安校区'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('B'), findsNothing);
    await tester.tap(find.text('友谊校区').first);
    await tester.pump();
    expect(find.text('B'), findsOneWidget);
  });
}
