enum InputKind { location, teacher, course }

String normalizedInput(String value) => String.fromCharCodes(
  value.runes.map(
    (rune) => rune == 0x3000
        ? 0x20
        : rune >= 0xff01 && rune <= 0xff5e
        ? rune - 0xfee0
        : rune,
  ),
).toLowerCase().replaceAll(RegExp(r'\s+'), '');

class InputCandidate {
  const InputCandidate(
    this.kind,
    this.text,
    this.campus,
    this.uses,
    this.lastUsed,
  );

  final InputKind kind;
  final String text;
  final String? campus;
  final int uses;
  final int lastUsed;

  String get key => '${kind.name}|${campus ?? ''}|${normalizedInput(text)}';

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'text': text,
    'campus': campus,
    'uses': uses,
    'lastUsed': lastUsed,
  };

  factory InputCandidate.fromJson(Map<String, dynamic> json) => InputCandidate(
    InputKind.values.byName(json['kind'] as String),
    json['text'] as String,
    json['campus'] as String?,
    json['uses'] as int,
    json['lastUsed'] as int,
  );

  bool matches(String query) {
    final text = normalizedInput(this.text);
    final needle = normalizedInput(query);
    var position = 0;
    for (final character in needle.runes) {
      position = text.indexOf(String.fromCharCode(character), position);
      if (position < 0) return false;
      position += character > 0xffff ? 2 : 1;
    }
    return true;
  }
}

class InputHistory {
  const InputHistory({
    this.candidates = const [],
    this.itemCampuses = const {},
  });
  final List<InputCandidate> candidates;
  final Map<String, String> itemCampuses;

  factory InputHistory.fromJson(Map<String, dynamic> json) => InputHistory(
    candidates: [
      for (final entry in json['candidates'] as List? ?? const [])
        InputCandidate.fromJson(entry as Map<String, dynamic>),
    ],
    itemCampuses:
        (json['itemCampuses'] as Map?)?.cast<String, String>() ?? const {},
  );

  Map<String, Object?> toJson() => {
    'candidates': candidates.map((entry) => entry.toJson()).toList(),
    'itemCampuses': itemCampuses,
  };

  List<InputCandidate> search(InputKind kind, String query, {String? campus}) {
    final results = candidates
        .where((entry) => entry.kind == kind && entry.matches(query))
        .toList();
    final needle = normalizedInput(query);
    return results..sort((a, b) {
      if (campus != null) {
        final priority = (b.campus == campus ? 1 : 0).compareTo(
          a.campus == campus ? 1 : 0,
        );
        if (priority != 0) return priority;
      }
      final prefix = (normalizedInput(b.text).startsWith(needle) ? 1 : 0)
          .compareTo(normalizedInput(a.text).startsWith(needle) ? 1 : 0);
      if (prefix != 0) return prefix;
      final frequency = b.uses.compareTo(a.uses);
      if (frequency != 0) return frequency;
      final recent = b.lastUsed.compareTo(a.lastUsed);
      return recent == 0 ? a.text.compareTo(b.text) : recent;
    });
  }
}
