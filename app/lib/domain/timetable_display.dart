enum TimetableFontSize {
  smaller(.9),
  automatic(1),
  larger(1.12);

  const TimetableFontSize(this.factor);
  final double factor;
}

class TimetableDisplay {
  const TimetableDisplay({
    this.showTeacher = true,
    this.showCredits = true,
    this.fontSize = TimetableFontSize.automatic,
    this.rememberView = true,
    this.defaultView = 'week',
    this.density,
    this.cardRadius,
    this.cardOpacity,
    this.backgroundColor,
    this.backgroundImage,
    this.textColor,
  });

  factory TimetableDisplay.fromJson(Map<String, Object?> json) =>
      TimetableDisplay(
        rememberView: json['rememberView'] != false,
        defaultView: json['defaultView'] == 'month' ? 'month' : 'week',
        density: _bounded(json['density'], 44, 84)?.round(),
        cardRadius: _bounded(json['cardRadius'], 0, 20),
        cardOpacity: _bounded(json['cardOpacity'], 0, 1),
        backgroundColor: _color(json['backgroundColor']),
        backgroundImage: json['backgroundImage'] is String
            ? json['backgroundImage'] as String
            : null,
        textColor: _color(json['textColor']),
        showTeacher: json['showTeacher'] != false,
        showCredits: json['showCredits'] != false,
        fontSize:
            TimetableFontSize.values
                .where((size) => size.name == json['fontSize'])
                .firstOrNull ??
            TimetableFontSize.automatic,
      );

  final bool showTeacher;
  final bool showCredits;
  final TimetableFontSize fontSize;

  final bool rememberView;
  final String defaultView;
  final int? density;
  final double? cardRadius;
  final double? cardOpacity;
  final int? backgroundColor;
  final String? backgroundImage;
  final int? textColor;

  static double? _bounded(Object? value, double min, double max) =>
      value is num && value.isFinite ? value.clamp(min, max).toDouble() : null;

  static int? _color(Object? value) =>
      value is int && value >= 0xff000000 && value <= 0xffffffff ? value : null;

  TimetableDisplay copyWith({
    bool? showTeacher,
    bool? showCredits,
    TimetableFontSize? fontSize,
    bool? rememberView,
    String? defaultView,
    int? density,
    double? cardRadius,
    double? cardOpacity,
    int? backgroundColor,
    bool automaticBackground = false,
    String? backgroundImage,
    bool removeImage = false,
    int? textColor,
    bool automaticInk = false,
  }) => TimetableDisplay(
    showTeacher: showTeacher ?? this.showTeacher,
    showCredits: showCredits ?? this.showCredits,
    fontSize: fontSize ?? this.fontSize,
    rememberView: rememberView ?? this.rememberView,
    defaultView: defaultView ?? this.defaultView,
    density: density ?? this.density,
    cardRadius: cardRadius ?? this.cardRadius,
    cardOpacity: cardOpacity ?? this.cardOpacity,
    backgroundColor: automaticBackground
        ? null
        : backgroundColor ?? this.backgroundColor,
    backgroundImage: removeImage
        ? null
        : backgroundImage ?? this.backgroundImage,
    textColor: automaticInk ? null : textColor ?? this.textColor,
  );

  Map<String, Object?> toJson() => {
    'showTeacher': showTeacher,
    'showCredits': showCredits,
    'fontSize': fontSize.name,
    'rememberView': rememberView,
    'defaultView': defaultView,
    'density': density,
    'cardRadius': cardRadius,
    'cardOpacity': cardOpacity,
    'backgroundColor': backgroundColor,
    'backgroundImage': backgroundImage,
    'textColor': textColor,
  };
}
