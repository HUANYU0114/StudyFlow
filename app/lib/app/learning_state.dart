import '../domain/academic.dart';
import '../domain/academic_projection.dart';
import '../domain/jwxt/src/core/text.dart';
import '../domain/demo_identity.dart';
import '../domain/learning/grade_archive.dart';
import '../domain/learning/learning_engine.dart';
import '../domain/learning/prediction_plan.dart';
import '../domain/local_item.dart';

typedef CourseCandidate = ({
  String id,
  String name,
  String term,
  String termId,
  String? code,
  double? credits,
});

class LearningState {
  LearningState(this.snapshot);
  final AcademicSnapshot snapshot;
  static const engine = LearningEngine();

  late final List<ImportedGradeSheet> sheets =
      snapshot.of<ImportedGradeSheet>().map((record) => record.data).toList()
        ..sort((a, b) => compareTerms(a.termKey, b.termKey));
  late final List<ArchiveGrade> grades = [
    for (final sheet in sheets)
      for (final row in sheet.rows) ArchiveGrade(sheet.termKey, row),
  ];
  late final Map<String, String> terms = {
    for (final term in snapshot.of<AcademicTerm>())
      if (term.sourceId?.startsWith('jwxt:term:') == true)
        term.sourceId!.substring('jwxt:term:'.length): snapshot.termLabel(term),
    for (final sheet in sheets) sheet.termKey: ?sheet.termLabel,
  };
  int compareTerms(String a, String b) {
    final aId = int.tryParse(a);
    final bId = int.tryParse(b);
    if (aId != null && bId != null) return bId.compareTo(aId);
    if (a == 'unclassified') return b == a ? 0 : 1;
    if (b == 'unclassified') return -1;
    return b.compareTo(a);
  }

  String label(String term) =>
      term == 'unclassified' ? '未分类' : terms[term] ?? '教务学期 $term';
  double? get officialGpa =>
      snapshot.of<ImportedOfficialGpa>().firstOrNull?.data.value;
  GradeStatistics statistics(String? term) =>
      engine.statistics(grades, term: term);
  late final List<CourseCandidate> candidates = _courses();

  List<CourseCandidate> currentCandidates(DateTime now) {
    final id = AcademicContext(snapshot, now).active?.id;
    return candidates.where((course) => course.termId == id).toList();
  }

  String? _termKey(AcademicRecord<CourseDetails> record) {
    final source = snapshot.read<AcademicTerm>(record.termId)?.sourceId;
    return source?.startsWith('jwxt:term:') == true
        ? source!.substring('jwxt:term:'.length)
        : null;
  }

  String? _code(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim().toUpperCase();

  String _identity(AcademicRecord<CourseDetails> record) {
    final code = record.data.officialCodeKey;
    return code == null ? record.id : '${record.termId}/$code';
  }

  bool _unposted(AcademicRecord<CourseDetails> record) {
    if (record.source != ItemSource.official ||
        isDemoRecord(record.id) ||
        CourseProjection(snapshot).isHidden(record)) {
      return false;
    }
    final key = _termKey(record);
    if (key == null) return false;
    final code = record.data.officialCodeKey;
    final name = officialCourseNameKey(record.data.name);
    final sameTerm = grades.where((grade) => grade.term == key);
    if (code != null && sameTerm.any((grade) => _code(grade.code) == code)) {
      return false;
    }
    if (name.isEmpty) return true;
    final sameNameGrades = sameTerm.where(
      (grade) => officialCourseNameKey(grade.name) == name,
    );
    if (sameNameGrades.length != 1) return true;
    final grade = sameNameGrades.single;
    if (code != null && _code(grade.code) != null) return true;
    final sameNameCourses = snapshot.of<CourseDetails>().where(
      (row) =>
          row.termId == record.termId &&
          row.source == ItemSource.official &&
          officialCourseNameKey(row.data.name) == name,
    );
    return sameNameCourses.map(_identity).toSet().length != 1;
  }

  List<CourseCandidate> _courses() {
    final projection = CourseProjection(snapshot);
    final records = snapshot.of<CourseDetails>().where(_unposted).toList()
      ..sort((a, b) {
        final quality = (b.data.officialInfo.containsKey('catalogName') ? 1 : 0)
            .compareTo(a.data.officialInfo.containsKey('catalogName') ? 1 : 0);
        if (quality != 0) return quality;
        final credits = (validCredits(b.data.credits) ? 1 : 0).compareTo(
          validCredits(a.data.credits) ? 1 : 0,
        );
        return credits != 0 ? credits : a.id.compareTo(b.id);
      });
    final seen = <String>{};
    return [
      for (final record in records)
        if (seen.add(_identity(record)))
          (
            id: record.id,
            name: projection.displayName(record),
            termId: record.termId!,
            term: label(_termKey(record)!),
            code: record.data.officialCodeKey,
            credits: validCredits(projection.details(record).credits)
                ? projection.details(record).credits
                : null,
          ),
    ];
  }

  List<PredictionCourse> eligiblePredictions(
    Iterable<PredictionCourse> courses,
  ) {
    final seen = <String>{};
    return courses.where((course) {
      if (course.courseRecordId == null) return true;
      final record = snapshot.read<CourseDetails>(course.courseRecordId);
      return record != null && _unposted(record) && seen.add(_identity(record));
    }).toList();
  }
}
