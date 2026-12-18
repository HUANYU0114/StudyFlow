import 'package:flutter/material.dart';

abstract final class FlowMetrics {
  static const compact = 4.0;
  static const gap = 8.0;
  static const field = 12.0;
  static const inset = 16.0;
  static const section = 24.0;
  static const editorFieldGap = inset;
  static const editorSectionTop = field;
  static const fieldRadius = 12.0;
  static const panelRadius = 18.0;
  static const editorWidth = 648.0;
}

const brandPrimary = Color(0xff9174d4);

class FlowColors {
  FlowColors(Brightness brightness, int? customAccent)
    : dark = brightness == Brightness.dark {
    accent = _legibleAccent(
      Color(
        customAccent ??
            (dark ? brandPrimary : const Color(0xff674999)).toARGB32(),
      ),
    );
  }

  final bool dark;
  late final Color accent;
  Color get background =>
      dark ? const Color(0xff191523) : const Color(0xfff6f4fa);
  Color get gradientEnd =>
      dark ? const Color(0xff181622) : const Color(0xfff1edf9);
  Color get panel => dark ? const Color(0xff251e33) : const Color(0xfffffdff);
  Color get border => dark ? const Color(0xff40384f) : const Color(0xffded7eb);
  Color get ink => dark ? const Color(0xfff0e9fa) : const Color(0xff272139);
  Color get muted => dark ? const Color(0xffc0b7cf) : const Color(0xff635a72);
  Color get selected => Color.alphaBlend(accent.withValues(alpha: .12), panel);
  Color get today =>
      Color.alphaBlend(accent.withValues(alpha: dark ? .25 : .15), panel);
  Color get grid => dark ? const Color(0xff434b67) : const Color(0xffdce1ef);
  Color get field => dark ? const Color(0xff302a3e) : const Color(0xfff2edf7);
  Color eventSurface(Color tint) => dark
      ? Color.alphaBlend(tint.withValues(alpha: .28), panel)
      : Color.alphaBlend(tint.withValues(alpha: .88), panel);

  Color eventMarker(Color tint) {
    var marker = tint;
    final target = dark ? Colors.white : Colors.black;
    for (var i = 0; i < 20; i++) {
      final a = marker.computeLuminance() + .05;
      final b = panel.computeLuminance() + .05;
      if (a / b >= 3 || b / a >= 3) return marker;
      marker = Color.lerp(marker, target, .12)!;
    }
    return target;
  }

  Color get info => dark ? const Color(0xff9ac6ed) : const Color(0xff286f9d);
  Color get positive =>
      dark ? const Color(0xffa0d5c2) : const Color(0xff2a6b57);
  Color get caution => dark ? const Color(0xffefc598) : const Color(0xff84501a);
  Color get urgent => dark ? const Color(0xfff6b2b9) : const Color(0xffa23b48);
  Color get examSurface =>
      dark ? const Color(0xff462a38) : const Color(0xfff8eaee);
  Color get shadow => dark ? const Color(0x26000000) : const Color(0x16606caa);

  Color _legibleAccent(Color color) {
    final target = dark ? Colors.white : Colors.black;
    final backgroundLuminance = panel.computeLuminance();
    for (var blend = 0; blend < 20; blend++) {
      final luminance = color.computeLuminance();
      final ratio = dark
          ? (luminance + .05) / (backgroundLuminance + .05)
          : (backgroundLuminance + .05) / (luminance + .05);
      if (ratio >= 5.5) return color;
      color = Color.lerp(color, target, .1)!;
    }
    return target;
  }
}

class FlowTheme extends ThemeExtension<FlowTheme> {
  const FlowTheme(this.colors);

  final FlowColors colors;

  @override
  FlowTheme copyWith({FlowColors? colors}) => FlowTheme(colors ?? this.colors);

  @override
  FlowTheme lerp(covariant FlowTheme? other, double t) =>
      other == null || t < .5 ? this : other;
}

extension FlowPalette on BuildContext {
  FlowColors get flow {
    final theme = Theme.of(this);
    return theme.extension<FlowTheme>()?.colors ??
        FlowColors(theme.brightness, null);
  }
}

ThemeData studyFlowTheme(Brightness brightness, {int? accent}) {
  final colors = FlowColors(brightness, accent);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent == null ? brandPrimary : Color(accent),
        brightness: brightness,
      ).copyWith(
        primary: colors.accent,
        onPrimary: colors.panel,
        primaryContainer: colors.selected,
        onPrimaryContainer: colors.accent,
        surface: colors.panel,
        onSurface: colors.ink,
        onSurfaceVariant: colors.muted,
        error: colors.urgent,
      );
  final base = ThemeData(colorScheme: scheme, brightness: brightness);
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
  );
  return base.copyWith(
    extensions: [FlowTheme(colors)],
    scaffoldBackgroundColor: colors.background,
    textTheme: base.textTheme.apply(
      bodyColor: colors.ink,
      displayColor: colors.ink,
    ),
    cardTheme: CardThemeData(
      color: colors.panel,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FlowMetrics.panelRadius),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: colors.ink.withValues(alpha: .08),
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: controlShape,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.panel,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
    ),
    appBarTheme: AppBarTheme(
      scrolledUnderElevation: 0,
      centerTitle: false,
      backgroundColor: colors.background,
      foregroundColor: colors.ink,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: colors.ink,
        fontWeight: FontWeight.w700,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: controlShape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        side: BorderSide(color: colors.accent.withValues(alpha: .34)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FlowMetrics.panelRadius),
      ),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      textColor: colors.ink,
      collapsedTextColor: colors.ink,
      iconColor: colors.accent,
      collapsedIconColor: colors.muted,
    ),
    listTileTheme: const ListTileThemeData(
      minTileHeight: 48,
      horizontalTitleGap: FlowMetrics.field,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.field,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: FlowMetrics.field,
        vertical: FlowMetrics.field,
      ),
      border: UnderlineInputBorder(
        borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
        borderSide: BorderSide.none,
      ),
      focusedBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
        borderSide: BorderSide(color: colors.accent, width: 2),
      ),
    ),
    dividerColor: colors.ink.withValues(alpha: .09),
  );
}
