import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/block_metrics.dart';

void main() {
  group('字宽与行数（DESIGN_SPEC §3.2）', () {
    test('unitLength：全角 1、半角 0.55', () {
      expect(unitLength('大学物理'), 4);
      expect(unitLength('D-106'), closeTo(2.75, 1e-9));
      expect(unitLength(''), 0);
      expect(unitLength(null), 0);
    });

    test('45 分钟块：2 行标题，地点让位（标题优先，永不先砍）', () {
      final fit = fitText(
        name: '大学物理',
        room: '教西D-106',
        who: '陈涛',
        width: 44.29,
        height: 45.25,
        mode: DayBlockMode.full,
        textScale: 1,
      );
      expect(fit.charsPerLine, 3);
      expect(fit.nameLines, 2);
      expect(fit.roomLine, 0);
      expect(fit.whoLine, 0);
    });

    test('95 分钟块：标题 2 行 + 地点 1 行 + 教师 1 行', () {
      final fit = fitText(
        name: '大学物理',
        room: '教西D-106',
        who: '陈涛',
        width: 44.29,
        height: 98,
        mode: DayBlockMode.full,
        textScale: 1,
      );
      expect(fit.nameLines, 2);
      expect(fit.roomLine, 1);
      expect(fit.whoLine, 1);
      expect(fit.totalLines, 4);
    });

    test('16dp 短时条：不画字，退化为纯色条', () {
      final fit = fitText(
        name: '班会',
        width: 44.29,
        height: 16,
        mode: DayBlockMode.full,
        textScale: 1,
      );
      expect(fit.nameLines, 0);
      expect(fit.isEmpty, isTrue);
    });

    test('教师行是第三顺位：只有余行才出现', () {
      final tight = fitText(
        name: '工程训练（金工实习）',
        room: '工程训练中心',
        who: '马超',
        width: 44.29,
        height: 60,
        mode: DayBlockMode.full,
        textScale: 1,
      );
      expect(tight.nameLines, greaterThanOrEqualTo(1));
      expect(tight.whoLine, 0, reason: '60dp 块排不下教师行');

      final loose = fitText(
        name: '大学物理',
        room: '教西D-106',
        who: '陈涛',
        width: 149.71,
        height: 75,
        mode: DayBlockMode.side,
        textScale: 1,
      );
      expect(loose.whoLine, 1);
    });

    test('sideN 档不显示地点（每行 2 字优先给标题）', () {
      final fit = fitText(
        name: '模拟电子技术实验',
        room: '教西C-305',
        who: '刘洋',
        width: 22.14,
        height: 98,
        mode: DayBlockMode.sideN,
        textScale: 1,
      );
      expect(fit.charsPerLine, 2);
      expect(fit.nameLines, 4);
      expect(fit.roomLine, 0);
      expect(fit.whoLine, 0);
    });

    test('字体倍率 1.45× 时行数减少但不缩字号', () {
      final normal = fitText(
        name: '大学物理',
        width: 40.86,
        height: 47.25,
        mode: DayBlockMode.full,
        textScale: 1,
      );
      final scaled = fitText(
        name: '大学物理',
        width: 40.86,
        height: 47.25,
        mode: DayBlockMode.full,
        textScale: 1.45,
      );
      expect(normal.nameLines, greaterThanOrEqualTo(1));
      expect(scaled.nameLines, lessThanOrEqualTo(normal.nameLines));
      expect(scaled.nameLines, greaterThanOrEqualTo(1), reason: '不允许出现 0 行');
    });
  });

  group('教室编号降级阶梯（DESIGN_SPEC §3.3）', () {
    test('空间充足时完整显示', () {
      expect(roomLabel('教西D-106', 10), '教西D-106');
    });

    test('放不下时先丢「教」字，保住房间号', () {
      expect(roomLabel('教西D-106', 4.7), '西D-106');
      expect(roomLabel('教西D-106', 2.8), 'D-106');
      expect(roomLabel('教西D-106', 2.3), 'D106');
    });

    test('极端窄栏也不会返回 D-1… 这种空号', () {
      final label = roomLabel('教西D-106', 1.2);
      expect(label, 'D…');
      expect(label.contains('-'), isFalse);
    });

    test('不符合前缀规则的串按原样处理', () {
      expect(roomLabel('体育馆', 3), '体育馆');
      expect(roomLabel('', 3), '');
    });
  });
}
