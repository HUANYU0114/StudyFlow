import 'dart:convert';

import '../domain/jwxt/jwxt_parser.dart' as jwxt;
import '../integrations/education_boundary.dart';

/// Evidence only available from a live, complete official page. Pasted HTML
/// never authorizes withdrawal. Bind the evidence to the exact parsed payload.
final class VerifiedExamList extends jwxt.RawPayload {
  VerifiedExamList._(this.term, this.count, this.capturedAt, String html)
    : super(body: html, source: 'official-visible');
  final int capturedAt;
  bool get fresh {
    final age = DateTime.now().millisecondsSinceEpoch - capturedAt;
    return age >= -5000 && age <= 300000;
  }

  final jwxt.TermRef term;
  final int count;
}

class CollectedEducation {
  const CollectedEducation._({
    required this.semester,
    required this.timetable,
    required this.catalog,
    required this.exams,
    required this.grades,
    required this.gradeLabels,
    required this.gradePage,
    required this.examsOutsideTerm,
  });

  factory CollectedEducation(
    jwxt.TermRef? term,
    Map<EducationDataset, EducationPageResult?> results,
  ) {
    final schedule = results[EducationDataset.schedule];
    final structuredSchedule = schedule?.structured;
    final courses = schedule?.records ?? const [];
    final activities = structuredSchedule?['activities'];
    final verifiedEmpty =
        schedule?.status == 'empty' && schedule?.body['termScoped'] == true;
    final schedulePayload = !verifiedEmpty && schedule?.hasRecords != true
        ? null
        : structuredSchedule?.containsKey('activities') == true &&
              (activities is! List || activities.isNotEmpty || courses.isEmpty)
        ? jwxt.RawPayload(body: jsonEncode(structuredSchedule))
        : courses.isNotEmpty || verifiedEmpty
        ? _scheduleData(courses)
        : null;
    final catalogPayload = structuredSchedule?['lessons'] is List
        ? jwxt.RawPayload(body: jsonEncode(structuredSchedule))
        : null;
    final suppliedTerm = schedule?.body['semester'];
    final semesterPayload = suppliedTerm is Map<String, dynamic>
        ? jwxt.RawPayload(body: jsonEncode(suppliedTerm))
        : null;
    final officialTerm = semesterPayload == null
        ? null
        : jwxt.parseSemesterDetail(semesterPayload).value;
    final effectiveTerm =
        officialTerm != null && officialTerm.termId == term?.termId
        ? officialTerm
        : term;
    final examPage = results[EducationDataset.exams];
    final examBody = examPage?.body;
    final rawRows = examBody?['records'];
    final allExams =
        rawRows is List &&
            examPage!.available &&
            !examPage.stopsCollection &&
            examBody?['interruption'] == null
        ? examPage.records
        : const <Map<String, dynamic>>[];
    final diagnosis = examBody?['diagnosis'];
    // Android WebView can encode Date.now() in scientific notation.
    // Accept only losslessly representable integral milliseconds, never round.
    final stamp = examBody?['examCapturedAt'];
    final capturedAt =
        stamp is num &&
            stamp.isFinite &&
            stamp > 0 &&
            stamp <= 9007199254740991 &&
            stamp == stamp.truncate()
        ? stamp.toInt()
        : null;
    final verified =
        capturedAt != null &&
        term != null &&
        term.termId.isNotEmpty &&
        !term.endDate.isBefore(term.startDate) &&
        examBody?['examTermId'] == term.termId &&
        examBody?['examComplete'] == true &&
        diagnosis is Map &&
        diagnosis['source'] == 'official_school' &&
        diagnosis['ready'] == true &&
        const {
          '/student/for-std/exam-arrange',
          '/student/for-std/exam-arrange/:detail',
        }.contains(diagnosis['route']) &&
        rawRows is List &&
        rawRows.length == allExams.length &&
        examBody?['examCount'] == rawRows.length &&
        !examPage!.stopsCollection &&
        examBody?['interruption'] == null &&
        (examPage.status == 'empty' &&
                allExams.isEmpty &&
                (examBody?['emptyScope'] == 'unfinished' ||
                    examBody?['termScoped'] == true) ||
            examPage.status == 'ok' &&
                allExams.isNotEmpty &&
                allExams.every(
                  (row) =>
                      row['courseName'] is String &&
                      (row['courseName'] as String).trim().isNotEmpty &&
                      jwxt.tryParseCivilDate(row['examDate']) != null &&
                      row['startTime'] is String &&
                      row['endTime'] is String,
                ));
    final exams = examPage?.body['termScoped'] == true
        ? allExams
        : allExams.where((row) {
            final date = jwxt.tryParseCivilDate(row['examDate']);
            return term != null &&
                date != null &&
                !date.isBefore(term.startDate) &&
                !date.isAfter(term.endDate);
          }).toList();
    final gradePage = results[EducationDataset.grades];
    final structuredGrades = gradePage?.structured;
    final gradesPayload = structuredGrades == null
        ? null
        : jsonEncode(structuredGrades);
    final gradeLabels =
        (gradePage?.body['termLabels'] as Map<String, String>?) ??
        const <String, String>{};
    return CollectedEducation._(
      semester:
          effectiveTerm == null ||
              (schedulePayload == null && catalogPayload == null)
          ? null
          : jwxt.RawPayload(
              body: jsonEncode({
                ...effectiveTerm.toJson(),
                'id': effectiveTerm.termId,
              }),
            ),
      timetable: schedulePayload,
      catalog: catalogPayload,
      exams: verified && exams.length == allExams.length
          ? VerifiedExamList._(
              term,
              exams.length,
              capturedAt,
              _examData(exams, term.termId).body,
            )
          : exams.isEmpty
          ? null
          : _examData(exams, term?.termId),
      grades: gradesPayload,
      gradeLabels: gradeLabels,
      gradePage: gradePage,
      examsOutsideTerm: allExams.length - exams.length,
    );
  }

  final jwxt.RawPayload? semester, timetable, catalog, exams;
  final String? grades;
  final Map<String, String> gradeLabels;
  final EducationPageResult? gradePage;
  final int examsOutsideTerm;

  static jwxt.RawPayload _scheduleData(List<Map<String, dynamic>> records) =>
      jwxt.RawPayload(
        body: jsonEncode({
          'activities': [
            for (final row in records)
              {
                'courseName': row['courseName'],
                'courseCode': row['courseCode'],
                'scheduleSource': 'dom',
                'weekday': row['weekday'],
                'startUnit': row['startPeriod'],
                'endUnit': row['endPeriod'],
                'weekIndexes': row['weeks'],
                'campus': row['campus'],
                'room': row['classroom'],
                'teachers': row['teachers'],
                'credits': row['credits'],
              },
          ],
        }),
      );

  static jwxt.RawPayload _examData(
    List<Map<String, dynamic>> records,
    String? termId,
  ) {
    String key(Object? id) =>
        id is String &&
            termId != null &&
            RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)
        ? jwxt.shortHash(jsonEncode([termId, id]), 16)
        : '';
    const escape = HtmlEscape();
    String text(Object? value) => escape.convert(value?.toString() ?? '');
    final rows = records
        .map(
          (row) =>
              '<tr data-sf-exam-key="${key(row['examId'])}" data-exam-course-code="${text(row['courseCode'])}"><td></td><td><span>${text(row['courseName'])}</span>'
              '<span class="tag-span">${text(row['examType'])}</span></td><td>'
              '<div class="time">${text(row['examDate'])} ${text(row['startTime'])}~${text(row['endTime'])}</div>'
              '<div><span>${text(row['location'])}</span></div>'
              '<span data-exam-seat>${text(row['seatNumber'])}</span></tr>',
        )
        .join();
    return jwxt.RawPayload(
      source: 'official-visible',
      body: '<table id="exams"><tbody>$rows</tbody></table>',
    );
  }
}
