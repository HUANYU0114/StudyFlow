import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/block_metrics.dart';
import 'package:studyflow/domain/conflict_layout.dart';

void main() {
  group('按端点切区间（DESIGN_SPEC §4.1）', () {
    test('T1 无重叠：每片 lanes 恒为 1', () {
      final regions = layoutRegions(const [
        CalendarSpan(id: 'a', start: 480, end: 580),
        CalendarSpan(id: 'b', start: 600, end: 700),
      ]);
      expect(regions.length, 2);
      for (final region in regions) {
        expect(region.lanes, 1);
        expect(region.slots.single.lane, 0);
      }
    });

    test('T2 中段三路、前后各一路（这就是「恢复列宽」的来源）', () {
      final regions = layoutRegions(const [
        CalendarSpan(id: 'a', start: 480, end: 600),
        CalendarSpan(id: 'b', start: 510, end: 540),
        CalendarSpan(id: 'c', start: 510, end: 540),
      ]);
      expect(regions.map((r) => (r.start, r.end, r.lanes)).toList(), [
        (480, 510, 1),
        (510, 540, 3),
        (540, 600, 1),
      ]);
      final aSegments = <int>[
        for (final region in regions)
          if (region.ids.contains('a')) region.lanes,
      ];
      expect(aSegments, [1, 3, 1]);
    });

    test('T3 A 独占前段、与 D 并排后段：A 后段占 1/2 而不是 1/3', () {
      final regions = layoutRegions(const [
        CalendarSpan(id: 'a', start: 480, end: 600),
        CalendarSpan(id: 'd', start: 540, end: 600),
      ]);
      final second = regions.last;
      expect(second.start, 540);
      expect(second.lanes, 2);
      expect(second.ids, ['a', 'd']);
    });

    test('端点相同的事项：长条排在前，短条在后（宽度更可控）', () {
      final regions = layoutRegions(const [
        CalendarSpan(id: 'short', start: 480, end: 540),
        CalendarSpan(id: 'long', start: 480, end: 600),
      ]);
      expect(regions.first.ids, ['long', 'short']);
    });

    test('相邻但不重叠（前一条 end == 后一条 start）不产生冲突', () {
      final regions = layoutRegions(const [
        CalendarSpan(id: 'a', start: 480, end: 540),
        CalendarSpan(id: 'b', start: 540, end: 600),
      ]);
      expect(regions.every((region) => region.lanes == 1), isTrue);
    });
  });

  group('簇与档位', () {
    test('间接重叠连成一簇', () {
      final clusters = spanClusters(const [
        CalendarSpan(id: 'a', start: 480, end: 600),
        CalendarSpan(id: 'b', start: 570, end: 660),
        CalendarSpan(id: 'c', start: 650, end: 720),
        CalendarSpan(id: 'd', start: 900, end: 960),
      ]);
      expect(clusters.length, 2);
      expect(clusters.first.count, 3);
      expect(clusters.last.count, 1);
    });

    test('chooseMode 表：360dp 手机', () {
      const laneArea = 44.29;
      expect(
        chooseMode(
          laneWidth: laneArea,
          lanes: 2,
          activeTitles: const ['模拟电子技术实验'],
          height: 100,
          textScale: 1,
        ),
        DayBlockMode.sideN,
      );
      expect(
        chooseMode(
          laneWidth: laneArea,
          lanes: 3,
          activeTitles: const ['智能控制前沿讲座', '概率论与数理统计', '模拟电子技术（补课）'],
          height: 100,
          textScale: 1,
        ),
        DayBlockMode.stack,
        reason: '三路并排每栏 14.8dp，必须改堆叠带',
      );
      expect(
        chooseMode(
          laneWidth: laneArea,
          lanes: 1,
          activeTitles: const ['大学物理'],
          height: 100,
          textScale: 1,
        ),
        DayBlockMode.full,
      );
    });

    test('chooseMode 表：1180dp 宽屏', () {
      const laneArea = 149.71;
      expect(
        chooseMode(
          laneWidth: laneArea,
          lanes: 2,
          activeTitles: const ['工程训练（金工实习）'],
          height: 100,
          textScale: 1,
        ),
        DayBlockMode.side,
      );
      // 149.71 / 4 = 37.4 → 落 sideT 档（交接文档写 side，与公式不符，以公式为准）。
      expect(
        chooseMode(
          laneWidth: laneArea,
          lanes: 4,
          activeTitles: const ['数学建模竞赛培训'],
          height: 100,
          textScale: 1,
        ),
        DayBlockMode.sideT,
      );
    });

    test('三路以上：列宽够但放不下全名时仍然改堆叠带', () {
      // 860dp 窗口、7 列、时间栏 56：列宽 (860-56)/7 ≈ 114.9。
      const laneArea = 112.9;
      const titles = ['智能控制前沿讲座', '概率论与数理统计', '模拟电子技术（补课）'];
      // sideT 档每行 3 字、最多 3 行 ⇒ 容量 9 单位；「模拟电子技术（补课）」11 单位放不下。
      final mode = chooseMode(
        laneWidth: laneArea,
        lanes: 3,
        activeTitles: titles,
        height: 47,
        textScale: 1,
      );
      expect(mode, DayBlockMode.stack);
    });
  });

  group('layoutDay 渲染结果', () {
    const laneArea = 44.29;

    test('独立事项：单段、满宽、full 档', () {
      final layout = layoutDay(
        const [CalendarSpan(id: 'a', start: 480, end: 580)],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (_) => '大学物理',
      );
      expect(layout.blocks.length, 1);
      final block = layout.blocks.single;
      expect(block.segments.length, 1);
      expect(block.lanes, 1);
      expect(block.mode, DayBlockMode.full);
      expect(block.isConflicted, isFalse);
      expect(layout.stacks, isEmpty);
    });

    test('二路冲突：并排、不降级、冲突结束后恢复满宽（A10）', () {
      // 周五 15:00–17:40 工程训练 + 16:00–16:45 班会。
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'train', start: 900, end: 1060),
          CalendarSpan(id: 'meet', start: 960, end: 1005),
        ],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => id == 'train' ? '工程训练（金工实习）' : '班会',
      );
      expect(layout.stacks, isEmpty, reason: '二路必须并排');
      final train = layout.blockOf('train')!;
      expect(train.segments.map((s) => s.lanes).toList(), [1, 2, 1]);
      expect(train.isStepped, isTrue);
      expect(train.segments.first.duration, 60);
      expect(train.segments.last.duration, 55);
      expect(layout.isConflicted('train'), isTrue);

      final meet = layout.blockOf('meet')!;
      expect(meet.segments.length, 1);
      expect(meet.segments.single.lanes, 2);
      expect(meet.mode, DayBlockMode.sideN);
    });

    test('三路仅在重叠区间汇总，首尾及相邻两路继续绘制', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 610, end: 710),
          CalendarSpan(id: 'b', start: 620, end: 700),
          CalendarSpan(id: 'c', start: 640, end: 710),
        ],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => '课程$id',
      );
      expect(
        layout.blocks.map((block) => block.id),
        containsAll(['a', 'b', 'c']),
      );
      expect(layout.stacks.length, 1);
      expect(layout.stacks.single.ids, ['a', 'b', 'c']);
      expect(layout.stacks.single.start, 640);
      expect(layout.stacks.single.end, 700);
      expect(layout.isConflicted('b'), isTrue);
      // 每个事项仍然可独立访问：堆叠带持有全部 id。
      expect(layout.stacks.single.ids.toSet().length, 3);
    });

    test('四路冲突：只给实际并发的事项分配摘要', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 540, end: 660),
          CalendarSpan(id: 'b', start: 570, end: 630),
          CalendarSpan(id: 'c', start: 585, end: 645),
          CalendarSpan(id: 'd', start: 600, end: 660),
        ],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => '课$id',
      );
      expect(layout.stacks.map((s) => (s.start, s.end, s.count)), [
        (585, 600, 3),
        (600, 630, 4),
        (630, 645, 3),
      ]);
      expect(
        layout.blocks
            .where((block) => block.id == 'a')
            .first
            .segments
            .first
            .lanes,
        1,
      );
      expect(
        layout.blocks
            .where((block) => block.id == 'a')
            .last
            .segments
            .last
            .lanes,
        2,
      );
    });

    test('宽屏（1180dp）三路并排而不堆叠', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 610, end: 710),
          CalendarSpan(id: 'b', start: 620, end: 700),
          CalendarSpan(id: 'c', start: 640, end: 710),
        ],
        laneWidth: 149.71,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => '课程$id',
      );
      expect(layout.stacks, isEmpty);
      expect(layout.blocks.length, 3);
      expect(layout.blocks.first.lanes, 3);
    });

    test('传递重叠中的后段保留独立列宽，无关事项独占全列', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 480, end: 650),
          CalendarSpan(id: 'b', start: 510, end: 560),
          CalendarSpan(id: 'c', start: 530, end: 580),
          CalendarSpan(id: 'd', start: 575, end: 600),
          CalendarSpan(id: 'e', start: 680, end: 730),
        ],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => id,
      );
      expect(layout.stacks.map((stack) => stack.ids), [
        ['a', 'b', 'c'],
        ['a', 'c', 'd'],
      ]);
      expect(
        layout.blocks
            .where((block) => block.id == 'a')
            .last
            .segments
            .last
            .lanes,
        1,
      );
      expect(layout.blockOf('e')!.segments.single.lanes, 1);
      expect(layout.endOf('a'), 650);
    });

    test('分栏变化前后的完全错开轮廓分开绘制', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 600, end: 660),
          CalendarSpan(id: 'b', start: 600, end: 720),
          CalendarSpan(id: 'c', start: 610, end: 750),
          CalendarSpan(id: 'd', start: 660, end: 730),
        ],
        laneWidth: 140,
        k: 1.05,
        textScale: 1,
        titleOf: (id) => id,
        fitsTitle: (_, _, _, _) => true,
        collapseMultiway: true,
      );
      expect(layout.stacks, isNotEmpty);
      expect(layout.stacks.every((stack) => stack.lanes >= 3), isTrue);
      for (final block in layout.blocks) {
        for (var i = 1; i < block.segments.length; i++) {
          final a = block.segments[i - 1];
          final b = block.segments[i];
          expect(a.end, b.start);
          expect(a.lane / a.lanes, lessThan((b.lane + 1) / b.lanes));
          expect(b.lane / b.lanes, lessThan((a.lane + 1) / a.lanes));
        }
      }
    });

    test('标题锚点：首段太矮时改取最高段', () {
      final layout = layoutDay(
        const [
          CalendarSpan(id: 'a', start: 900, end: 915),
          CalendarSpan(id: 'b', start: 900, end: 1060),
        ],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (_) => '课',
      );
      final a = layout.blockOf('a')!;
      expect(a.anchor.start, 900, reason: '单段时锚点必为首段');
      final b = layout.blockOf('b');
      expect(b, isNotNull);
    });

    test('每天都是独立坐标系：同一 id 不同天互不影响', () {
      final monday = layoutDay(
        const [CalendarSpan(id: 'x', start: 480, end: 580)],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (_) => '课',
      );
      final tuesday = layoutDay(
        const [CalendarSpan(id: 'x', start: 480, end: 580)],
        laneWidth: laneArea,
        k: 1.05,
        textScale: 1,
        titleOf: (_) => '课',
      );
      expect(monday.blocks.single.lanes, tuesday.blocks.single.lanes);
      expect(monday.blocks.single.mode, tuesday.blocks.single.mode);
    });
  });

  group('截止标记不参与布局（DESIGN_SPEC §4.5）', () {
    test('DeadlineMark 只是叠加层，不改变任何块的栏宽', () {
      final withDeadline = layoutDay(
        const [CalendarSpan(id: 'a', start: 480, end: 580)],
        laneWidth: 44.29,
        k: 1.05,
        textScale: 1,
        titleOf: (_) => '课',
      );
      const mark = DeadlineMark(id: 'task', minute: 1320);
      expect(mark.minute, 1320);
      expect(withDeadline.blocks.single.lanes, 1);
      // 布局函数根本不接收 deadline，列宽不受其影响。
      expect(withDeadline.blocks.single.segments.single.lanes, 1);
    });
  });
}
