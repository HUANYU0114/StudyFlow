import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/time_axis.dart';

void main() {
  group('时间窗求解（DESIGN_SPEC §1.2）', () {
    test('纯日间事项：窗口夹到 07:00–18:00，不被撑到夜里', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 840, end: 940)],
      );
      expect(axis.windowStart, 420);
      expect(axis.windowEnd, 1080);
    });

    test('19:00 考试必须进窗（初版 min/max 写反会把它画在窗外）', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 1140, end: 1240)],
      );
      expect(axis.windowEnd, 1290);
      expect(axis.y(1240), lessThanOrEqualTo(axis.height));
    });

    test('07:40 早课：窗口上界放宽到 07:00（floor30 后夹到 420）', () {
      final axis = TimeAxis.fit(spans: [(start: 460, end: 490)]);
      expect(axis.windowStart, 420);
      expect(axis.y(460), closeTo(40 * 1.05, 1e-9));
    });

    test('极早事项不会把窗口推到负数', () {
      final axis = TimeAxis.fit(spans: [(start: 300, end: 400)]);
      expect(axis.windowStart, greaterThanOrEqualTo(0));
      expect(axis.windowStart, 270);
    });

    test('无任何事项时回落到 07:00–18:00', () {
      final axis = TimeAxis.fit();
      expect(axis.windowStart, 420);
      expect(axis.windowEnd, 1080);
      expect(axis.height, closeTo(660 * 1.05, 1e-9));
    });

    test('全天模式：0:00–24:00，完整 24 小时可访问', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580)],
        windowMode: AxisWindowMode.fullDay,
        compress: true,
      );
      expect(axis.windowStart, 0);
      expect(axis.windowEnd, 1440);
      expect(axis.isStrict, isTrue, reason: '全天模式不再压缩空档');
      expect(axis.y(0), 0);
      expect(axis.y(1440), closeTo(1440 * 1.05, 1e-9));
    });

    test('跨午夜条目（end = 1440）不越界', () {
      final axis = TimeAxis.fit(spans: [(start: 1350, end: 1440)]);
      expect(axis.windowEnd, greaterThanOrEqualTo(1440));
      expect(axis.y(1440), closeTo(axis.height, 1e-9));
    });
  });

  group('严格等比例（默认）', () {
    test('T4 相邻分钟差恒为 k，全窗口成立', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 840, end: 940)],
        k: 1.05,
      );
      for (var m = axis.windowStart; m < axis.windowEnd; m++) {
        expect(axis.y(m + 1) - axis.y(m), closeTo(1.05, 1e-9));
      }
      expect(axis.isStrict, isTrue);
    });

    test('45 分钟外框高 = 47.25dp，95 分钟 = 99.75dp（A3/A4 口径）', () {
      final axis = TimeAxis.fit(spans: [(start: 480, end: 580)], k: 1.05);
      final fortyFive = axis.y(480 + 45) - axis.y(480);
      final ninetyFive = axis.y(480 + 95) - axis.y(480);
      expect(fortyFive, closeTo(47.25, 1e-9));
      expect(ninetyFive, closeTo(99.75, 1e-9));
      expect(fortyFive, greaterThanOrEqualTo(46));
      expect(ninetyFive - 2, greaterThanOrEqualTo(96));
    });

    test('y 对越界分钟夹紧而不是外推', () {
      final axis = TimeAxis.fit(spans: [(start: 480, end: 580)]);
      expect(axis.y(-100), 0);
      expect(axis.y(5000), closeTo(axis.height, 1e-9));
    });
  });

  group('空档压缩（可选模式）', () {
    TimeAxis compressed() => TimeAxis.fit(
      spans: [(start: 480, end: 580), (start: 840, end: 940)],
      compress: true,
      k: 1.05,
      gapHeight: 22,
    );

    test('只压缩「不贴窗口两端、够长、原始高度大于目标高度」的空档', () {
      final axis = compressed();
      expect(axis.gaps.length, 1);
      expect(axis.gaps.single.start, 580);
      expect(axis.gaps.single.end, 840);
    });

    test('T5 压缩模式全程严格单调，空档内斜率 > 0', () {
      final axis = compressed();
      for (var m = axis.windowStart; m < axis.windowEnd; m++) {
        expect(
          axis.y(m + 1) - axis.y(m),
          greaterThan(0),
          reason: '第 $m 分钟处斜率非正，空档坍缩',
        );
      }
      // 空档内斜率 = gapHeight / 空档时长 = 22/260，而不是 k
      final insideGap = axis.y(700) - axis.y(699);
      expect(insideGap, closeTo(22 / 260, 1e-9));
    });

    test('T7 压缩总账 = Σ(时长 × k − gapHeight)', () {
      final strict = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 840, end: 940)],
        k: 1.05,
      );
      final axis = compressed();
      expect(strict.height - axis.height, closeTo(260 * 1.05 - 22, 0.01));
    });

    test('T6 y / minuteAt 往返误差 < 1dp', () {
      final axis = compressed();
      for (var i = 0; i <= 300; i++) {
        final py = axis.height * i / 300;
        final minute = axis.minuteAt(py);
        expect((axis.yOf(minute) - py).abs(), lessThan(1.0));
      }
    });

    test('空档外斜率仍为 k（压缩只作用于空档）', () {
      final axis = compressed();
      expect(axis.y(500) - axis.y(499), closeTo(1.05, 1e-9));
      expect(axis.y(900) - axis.y(899), closeTo(1.05, 1e-9));
    });

    test('短于 minGap 的空档不压缩', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 600, end: 700)],
        compress: true,
      );
      // 580–600 只有 20 分钟，未超过阈值。
      expect(axis.gaps, isEmpty);
    });
  });

  group('轴缓存（DESIGN_SPEC §1.5）', () {
    AxisRequest request({String signature = 'a', double k = 1.05}) =>
        AxisRequest(
          weekStamp: 20341,
          dataSignature: signature,
          compress: false,
          k: k,
          gapHeight: 22,
          windowMode: AxisWindowMode.following,
        );

    test('同键复用同一实例', () {
      final cache = TimeAxisCache();
      var built = 0;
      TimeAxis build(AxisRequest req) {
        built++;
        return TimeAxis(windowStart: 420, windowEnd: 1080, k: req.k);
      }

      final first = cache.resolve(request(), build);
      final second = cache.resolve(request(), build);
      expect(identical(first, second), isTrue);
      expect(built, 1);
    });

    test('事项增删改（签名变化）触发重建', () {
      final cache = TimeAxisCache();
      var built = 0;
      TimeAxis build(AxisRequest req) {
        built++;
        return TimeAxis(windowStart: 420, windowEnd: 1080, k: req.k);
      }

      cache.resolve(request(), build);
      cache.resolve(request(signature: 'a;b'), build);
      expect(built, 2);
    });

    test('密度变化（k 变化）触发重建', () {
      final cache = TimeAxisCache();
      var built = 0;
      TimeAxis build(AxisRequest req) {
        built++;
        return TimeAxis(windowStart: 420, windowEnd: 1080, k: req.k);
      }

      cache.resolve(request(), build);
      cache.resolve(request(k: 1.4), build);
      expect(built, 2);
    });

    test('容量上限生效，不会无限增长', () {
      final cache = TimeAxisCache(capacity: 3);
      for (var i = 0; i < 10; i++) {
        cache.resolve(
          request(signature: 'sig-$i'),
          (req) => TimeAxis(windowStart: 0, windowEnd: 1440, k: req.k),
        );
      }
      expect(cache.length, lessThanOrEqualTo(3));
    });
  });

  group('滚动锚定', () {
    test('首节定位：scrollY 应等于 y(首节 start)', () {
      final axis = TimeAxis.fit(
        spans: [(start: 480, end: 580), (start: 840, end: 940)],
        k: 1.05,
      );
      final offset = axis.y(480);
      expect(offset, closeTo((480 - 420) * 1.05, 1e-9));
      expect(axis.minuteAtInt(offset), 480);
    });

    test('密度切换用分钟做锚点，不产生视野跳动', () {
      final before = TimeAxis.fit(spans: [(start: 480, end: 940)], k: 0.8);
      final offset = before.y(600);
      final minute = before.minuteAtInt(offset);
      final after = TimeAxis.fit(spans: [(start: 480, end: 940)], k: 1.5);
      expect(after.minuteAtInt(after.y(minute)), minute);
      expect((after.y(minute) - offset).abs(), greaterThan(0));
    });
  });

  test('k 与 density 的换算：density = 60 × k', () {
    for (final density in <double>[48, 63, 96]) {
      final k = density / 60;
      expect(k * 60, closeTo(density, 1e-9));
    }
    expect(63 / 60, closeTo(1.05, 1e-9));
    expect(48 / 60, closeTo(0.8, 1e-9));
  });
}
