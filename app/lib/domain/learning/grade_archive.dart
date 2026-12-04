import '../jwxt/src/core/text.dart';

class ArchiveGrade {
  const ArchiveGrade(this.term, this.fields);
  final String term;
  final Map<String, Object?> fields;

  String get name => fields['name'] as String? ?? '';
  String get displayName => officialCourseTitle(name);
  String? get code => fields['courseCode'] as String?;
  String? get courseId => fields['courseId'] as String?;
  String? get attempt => fields['attemptId'] as String?;
  String? get score => fields['score'] as String?;
  double? get points {
    final value = fields['points'];
    return value is num && value.isFinite && value >= 0
        ? value.toDouble()
        : null;
  }

  String get sourceLabel => switch (fields['source']) {
    'official' => '学校教务',
    'local' => '本地导入',
    'manual' => '手动录入',
    _ => '历史导入 · 来源未记录',
  };
  double? get credits => (fields['credits'] as num?)?.toDouble();
  bool get adopted => fields['adopted'] != false;
  bool? get counts => fields['countsTowardGpa'] as bool?;
  String? get detail => fields['detail'] as String?;
  List<Map> get components =>
      (fields['components'] as List? ?? const []).whereType<Map>().toList();
}
