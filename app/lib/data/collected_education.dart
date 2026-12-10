import 'dart:convert';

import '../domain/jwxt/jwxt_parser.dart' as jwxt;
import '../integrations/education_boundary.dart';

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
    final allExams = examPage?.records ?? const [];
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
      exams: exams.isEmpty ? null : _examData(exams),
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

  static jwxt.RawPayload _examData(List<Map<String, dynamic>> records) {
    const escape = HtmlEscape();
    String text(Object? value) => escape.convert(value?.toString() ?? '');
    final rows = records
        .map(
          (row) =>
              '<tr data-exam-course-code="${text(row['courseCode'])}"><td></td><td><span>${text(row['courseName'])}</span>'
              '<span class="tag-span">${text(row['examType'])}</span></td><td>'
              '<div class="time">${text(row['examDate'])} ${text(row['startTime'])}~${text(row['endTime'])}</div>'
              '<div><span>${text(row['location'])}</span></div>'
              '<span data-exam-seat>${text(row['seatNumber'])}</span></tr>',
        )
        .join();
    return jwxt.RawPayload(
      body: '<table id="exams"><tbody>$rows</tbody></table>',
    );
  }
}
