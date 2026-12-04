class PredictionCourse {
  const PredictionCourse({
    required this.id,
    required this.name,
    this.courseRecordId,
    this.credits,
    this.grade = '',
    this.counts = true,
    this.locked = false,
    this.examCompleted = false,
  });

  final String id;
  final String name;
  final String? courseRecordId;
  final double? credits;
  final String grade;
  final bool? counts;
  final bool locked;
  final bool examCompleted;

  factory PredictionCourse.fromJson(Map json) => PredictionCourse(
    id: json['id'] as String,
    name: json['name'] as String,
    courseRecordId: json['courseRecordId'] as String?,
    credits: (json['credits'] as num?)?.toDouble(),
    grade: json['grade'] as String? ?? '',
    counts: json['countsPending'] == true ? null : json['counts'] != false,
    locked: json['locked'] == true,
    examCompleted: json['examCompleted'] == true,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'courseRecordId': courseRecordId,
    'credits': credits,
    'grade': grade,
    'counts': counts ?? false,
    if (counts == null) 'countsPending': true,
    'locked': locked,
    if (examCompleted) 'examCompleted': true,
  };
}
