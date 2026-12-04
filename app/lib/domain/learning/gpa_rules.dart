typedef GradeBand = ({String label, double minimum, double points});

class NwpuGpaRules {
  const NwpuGpaRules();
  static const maximum = 4.1;
  static const bands = <GradeBand>[
    (label: '95–100', minimum: 95, points: 4.1),
    (label: '90–低于95', minimum: 90, points: 3.9),
    (label: '85–低于90', minimum: 85, points: 3.7),
    (label: '81–低于85', minimum: 81, points: 3.3),
    (label: '78–低于81', minimum: 78, points: 3.0),
    (label: '75–低于78', minimum: 75, points: 2.7),
    (label: '72–低于75', minimum: 72, points: 2.3),
    (label: '68–低于72', minimum: 68, points: 2.0),
    (label: '64–低于68', minimum: 64, points: 1.7),
    (label: '60–低于64', minimum: 60, points: 1.3),
    (label: '低于60', minimum: 0, points: 0),
  ];
  static const levels = <String, double>{
    '优秀': 4,
    '良好': 3,
    '中等': 2,
    '及格': 1.3,
    '不及格': 0,
  };

  String normalized(String? grade) => (grade ?? '').trim().toUpperCase();
  double? percentage(String? grade) {
    final value = double.tryParse(
      normalized(grade).replaceFirst(RegExp(r'\s*分$'), ''),
    );
    return value != null && value.isFinite && value >= 0 && value <= 100
        ? value
        : null;
  }

  bool excluded(String? grade) => const {
    'P',
    'NP',
    '免修',
    '通过',
    '不通过',
    '合格',
    '不合格',
  }.contains(normalized(grade));

  bool? passed(String? grade) {
    final percent = percentage(grade);
    if (percent != null) return percent >= 60;
    return switch (normalized(grade)) {
      '优秀' || '良好' || '中等' || '及格' || 'P' || '通过' || '合格' => true,
      '不及格' || 'NP' || '不通过' || '不合格' => false,
      _ => null,
    };
  }

  double? points(String? grade) {
    final percent = percentage(grade);
    return percent == null
        ? levels[normalized(grade)]
        : bands.firstWhere((band) => percent >= band.minimum).points;
  }
}
