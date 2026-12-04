import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/ui/design/theme.dart';
import 'package:studyflow/domain/item_colors.dart';

double contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return first > second
      ? (first + .05) / (second + .05)
      : (second + .05) / (first + .05);
}

void main() {
  test(
    'automatic palette retains stable slots and supports readable event roles in both modes',
    () {
      expect(stableItemColor('A'), 0xffa6dfc4);
      expect(stableItemColor('I'), stableItemColor('A'));
      for (final brightness in Brightness.values) {
        final palette = FlowColors(brightness, null);
        for (final id in 'ABCDEFGH'.split('')) {
          final tint = Color(stableItemColor(id));
          expect(
            contrast(palette.ink, palette.eventSurface(tint)),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrast(palette.eventMarker(tint), palette.panel),
            greaterThanOrEqualTo(3),
          );
        }
      }
    },
  );

  test('light and dark text meets AA on base, glass and selected surfaces', () {
    for (final brightness in Brightness.values) {
      for (final accent in [null, 0xff7473bb, 0xff497fa0, 0xff3c806f]) {
        final palette = FlowColors(brightness, accent);
        final glass = Color.alphaBlend(
          palette.panel.withValues(alpha: .8),
          palette.gradientEnd,
        );
        for (final text in [palette.ink, palette.muted, palette.accent]) {
          for (final background in [palette.panel, glass, palette.selected]) {
            expect(contrast(text, background), greaterThanOrEqualTo(4.5));
          }
        }
      }
    }
  });
}
