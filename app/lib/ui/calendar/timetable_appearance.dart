import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/timetable_display.dart';
import '../design/theme.dart';

Color timetableBackground(BuildContext context, TimetableDisplay display) =>
    display.backgroundColor != null
    ? Color(display.backgroundColor!)
    : context.flow.dark
    ? const Color(0xff12141c)
    : const Color(0xfffbfbff);

Color timetableCardFill(
  BuildContext context,
  TimetableDisplay display,
  Color tint,
  Color background,
) => Color.alphaBlend(
  tint.withValues(
    alpha: display.cardOpacity ?? (context.flow.dark ? .26 : .34),
  ),
  background,
);

Color timetableCardInk(
  BuildContext context,
  TimetableDisplay display,
  Color tint,
  Color fill,
) {
  if (display.textColor case final value?) return Color(value);
  final preferred = context.flow.dark
      ? const Color(0xffe9ecf8)
      : HSLColor.fromColor(tint).withLightness(.26).toColor();
  final a = preferred.computeLuminance();
  final b = fill.computeLuminance();
  final contrast = a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
  if (contrast >= 4.5) return preferred;
  return b > .179 ? Colors.black : Colors.white;
}

class TimetableBackgroundImage extends StatefulWidget {
  const TimetableBackgroundImage({super.key, required this.display});

  final TimetableDisplay display;

  @override
  State<TimetableBackgroundImage> createState() =>
      _TimetableBackgroundImageState();
}

class _TimetableBackgroundImageState extends State<TimetableBackgroundImage> {
  Uint8List? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TimetableBackgroundImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.display.backgroundImage != oldWidget.display.backgroundImage) {
      _load();
    }
  }

  void _load() {
    try {
      final source = widget.display.backgroundImage;
      _image = source == null ? null : base64Decode(source);
    } on FormatException {
      _image = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Image.memory(
        image,
        fit: BoxFit.cover,
        color: timetableBackground(
          context,
          widget.display,
        ).withValues(alpha: .58),
        colorBlendMode: BlendMode.srcOver,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }
}
