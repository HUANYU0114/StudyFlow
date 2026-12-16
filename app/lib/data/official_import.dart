import 'dart:convert';

import '../domain/academic.dart';
import '../domain/academic_projection.dart';
import '../domain/course_identity.dart';
import '../domain/item_timing.dart';
import '../domain/jwxt/jwxt_parser.dart' as jwxt;
import '../domain/local_item.dart';
import 'academic_repository.dart';
import 'course_identity_repair.dart';
import 'collected_education.dart';
import 'exam_identity_repair.dart';
import 'notice_repository.dart';
import '../domain/notice_changes.dart';
import '../domain/course_notices.dart';
import '../domain/business_notice.dart';
import 'local_database.dart';
import 'local_repositories.dart';

String examArrangement(LocalItem item) {
  String clock(int stamp) => DateTime.fromMillisecondsSinceEpoch(
    stamp,
    isUtc: true,
  ).add(const Duration(hours: 8)).toIso8601String().substring(11, 16);
  return [
    item.civilDate ?? '日期待定',
    if (item.startsAtUtcMs case final start?)
      clock(start) +
          (item.endsAtUtcMs == null ? '' : '–${clock(item.endsAtUtcMs!)}'),
    if (item.location?.trim().isNotEmpty == true) item.location!,
  ].join(' · ');
}

typedef ExamImport = ({
  LocalItem incoming,
  LocalItem? previous,
  String courseName,
  String? courseCode,
  bool canLink,
});

enum OfficialScheduleCoverage {
  missing('未采集到排课，已保留现有课程安排。'),
  invalid('排课无法通过校验，已保留现有课程安排。'),
  partial('部分排课无法通过校验，已保留相关的现有安排。'),
  empty(null),
  ready(null);

  const OfficialScheduleCoverage(this.problem);

  final String? problem;
}

class OfficialImportPreview {
  const OfficialImportPreview._({
    required this.term,
    required this.courses,
    required this.exams,
    required this.withdrawals,
    VerifiedExamList? evidence,
    required this.warnings,
    required this.updatedCourses,
    required this.examMatchCounts,
    required this.receivedCourses,
    required this.receivedExams,
    required this.unchangedCourseSources,
    required this.scheduleCoverage,
    required String state,
    required this.examTermId,
  }) : _state = state,
       _evidence = evidence;

  final jwxt.TermRef? term;
  final List<OfficialCourse> courses;
  final List<ExamImport> exams;
  final List<LocalItem> withdrawals;
  final VerifiedExamList? _evidence;
  final String? examTermId;
  final List<String> warnings;
  final int updatedCourses;
  final Map<String, int> examMatchCounts;
  final int receivedCourses;
  final int receivedExams;
  final Set<String> unchangedCourseSources;
  final OfficialScheduleCoverage scheduleCoverage;
  final String _state;

  bool get canImport =>
      courses.isNotEmpty || exams.isNotEmpty || withdrawals.isNotEmpty;
}

class OfficialImportService {
  OfficialImportService(this.database)
    : _academic = AcademicRepository(database),
      _items = DriftLocalItemRepository(database);

  final StudyFlowDatabase database;
  final AcademicRepository _academic;
  final DriftLocalItemRepository _items;

  Future<OfficialImportPreview> preview({
    jwxt.RawPayload? semester,
    jwxt.RawPayload? timetable,
    jwxt.RawPayload? catalog,
    jwxt.RawPayload? exams,
    String? examTermId,
    required DateTime now,
    bool partialSchedule = false,
  }) => database.transaction(() async {
    final snapshot = await _academic.read();
    final oldExams = await _items.listImportedExams();
    final warnings = <String>[];
    jwxt.TermRef? term;
    final courses = <OfficialCourse>[];
    final unchangedCourseSources = <String>{};
    var receivedCourses = 0;
    var updatedCourses = 0;
    var scheduleCoverage = timetable == null
        ? OfficialScheduleCoverage.missing
        : OfficialScheduleCoverage.invalid;

    if (semester != null && (timetable != null || catalog != null)) {
      final parsedTerm = jwxt.parseSemesterDetail(semester);
      if (parsedTerm.ok) {
        term = parsedTerm.value!;
        if (!RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(term.termId) ||
            term.weekCount < 1 ||
            term.weekCount > 60) {
          throw const FormatException('无法确认教务学期的标识或日期。');
        }
        final catalogCourses = catalog == null
            ? const <String, jwxt.CatalogCourse>{}
            : jwxt.parseCourseCatalog(catalog, term.termId);
        final parsed = timetable == null
            ? null
            : jwxt.parseScheduleTable(
                timetable,
                term: term,
                catalogCodes: catalogCourses.keys.toSet(),
              );
        final schedules = <jwxt.ParsedCourse>[];
        if (parsed != null && !parsed.ok) {
          warnings.add('课表：${_status(parsed.status, timetable?.httpStatus)}');
        } else if (parsed != null &&
            (parsed.report.has(jwxt.DiagnosticCode.courseKeyCollision) ||
                parsed.report.has(jwxt.DiagnosticCode.patternKeyCollision))) {
          warnings.add('课表存在同键不同内容，保留原课表，请核对后重新导入。');
        } else if (parsed != null) {
          final rejected =
              parsed.report.counters['schedule.activities.rejected'] ?? 0;
          if (rejected > 0) warnings.add('有 $rejected 条排课结构无效，已跳过。');
          schedules.addAll(parsed.value!);
          final validPatterns = schedules.fold<int>(
            0,
            (count, course) => count + _validPatterns(course, term!).length,
          );
          final totalPatterns =
              parsed.report.counters['schedule.patterns'] ?? 0;
          final activityCount =
              parsed.report.counters['schedule.activities.total'] ?? 0;
          scheduleCoverage = activityCount == 0
              ? OfficialScheduleCoverage.empty
              : validPatterns == 0
              ? OfficialScheduleCoverage.invalid
              : rejected > 0 || validPatterns < totalPatterns
              ? OfficialScheduleCoverage.partial
              : OfficialScheduleCoverage.ready;
        }
        if (catalog != null && catalogCourses.isEmpty) {
          warnings.add('未读取到本学期可用的课程资料。');
        }
        final scheduledCodes = schedules
            .map((course) => course.code)
            .nonNulls
            .toSet();
        final incoming = [
          ...schedules,
          for (final entry in catalogCourses.values)
            if (!scheduledCodes.contains(entry.code))
              jwxt.ParsedCourse(
                sourceId: jwxt.courseSourceId(
                  termId: term.termId,
                  name: entry.name,
                  code: entry.code,
                ),
                name: entry.name,
                code: entry.code,
                patterns: const [],
              ),
        ];
        final storedTerm = _findTerm(snapshot, term);
        receivedCourses = incoming.length;
        final prefix = 'jwxt:${term.termId}:';
        final stored = snapshot
            .of<CourseDetails>(termId: storedTerm?.id)
            .where((record) => storedTerm != null && _isSource(record, prefix))
            .toList();
        final used = <String>{};
        for (final course in incoming) {
          final entry = catalogCourses[course.code];
          final direct = stored
              .where((record) => record.sourceId == course.sourceId)
              .firstOrNull;
          final byCode = stored
              .where(
                (record) =>
                    course.code != null &&
                    record.data.code != null &&
                    record.data.officialCodeKey == course.code,
              )
              .toList();
          final byName = stored
              .where(
                (record) =>
                    (course.code == null || record.data.code == null) &&
                    (jwxt.identityNorm(record.data.name) ==
                            jwxt.identityNorm(course.name) ||
                        (jwxt.officialCourseNameKey(record.data.name) ==
                                jwxt.officialCourseNameKey(course.name) &&
                            snapshot
                                .of<CoursePattern>(parentId: record.id)
                                .any(
                                  (pattern) => course.importablePatterns.any(
                                    (slot) =>
                                        _sameOfficialSlot(pattern.data, slot),
                                  ),
                                ))),
              )
              .toList();
          final incomingByName = incoming
              .where(
                (record) =>
                    jwxt.officialCourseNameKey(record.name) ==
                    jwxt.officialCourseNameKey(course.name),
              )
              .length;
          if (direct == null &&
              byCode.isEmpty &&
              byName.isNotEmpty &&
              (byName.length != 1 || incomingByName != 1)) {
            warnings.add('有课程的身份无法唯一确认，已保留原记录。');
            continue;
          }
          final representative = byCode.length > 1 && storedTerm != null
              ? CourseProjection(snapshot)
                    .catalog(storedTerm.id)
                    .where(
                      (record) => byCode.any((alias) => alias.id == record.id),
                    )
                    .firstOrNull
              : byCode.firstOrNull;
          final oldSequence =
              representative != null &&
              representative.data.code != null &&
              representative.data.code != course.code &&
              representative.sourceId?.endsWith(
                    ':c:${representative.data.code}',
                  ) ==
                  true;
          final previous =
              direct ??
              (oldSequence ? null : representative) ??
              byName.firstOrNull;
          if (previous != null && !used.add(previous.id)) {
            warnings.add('有课程对应同一条已有记录，已跳过重复条目。');
            continue;
          }
          final planned = _course(
            snapshot,
            prefix,
            course,
            term,
            previous,
            warnings,
            partial: partialSchedule || scheduleCoverage.problem != null,
            catalog: entry,
          );
          if (planned != null) {
            if (previous != null) {
              final oldPatterns = {
                for (final pattern in snapshot.of<CoursePattern>(
                  parentId: previous.id,
                ))
                  if (_isSource(pattern, prefix))
                    pattern.sourceId: pattern.data,
              };
              if (_same(previous.data, planned.details) &&
                  planned.patterns.every((entry) {
                    final old = oldPatterns[entry.sourceId];
                    return old != null && _same(old, entry.pattern);
                  })) {
                unchangedCourseSources.add(planned.sourceId);
                if (partialSchedule) continue;
              }
              updatedCourses++;
            }
            courses.add(planned);
          }
        }
      } else {
        warnings.add('学期：${_status(parsedTerm.status, semester.httpStatus)}');
      }
    } else if (semester != null || timetable != null || catalog != null) {
      warnings.add('导入课表需要同一学期的学期详情与课表两份数据。');
    }

    final examWrites = <ExamImport>[];
    final withdrawals = <LocalItem>[];
    final examMatchCounts = <String, int>{};
    var receivedExams = 0;
    if (exams is VerifiedExamList &&
        (!exams.fresh ||
            oldExams.any(
              (item) =>
                  item.updatedAtUtcMs > exams.capturedAt &&
                  _pendingInTerm(item, exams.term, now),
            ))) {
      examMatchCounts['expiredSnapshot'] = 1;
      warnings.add('考试查询结果已过期，请重新读取考试安排。');
    } else if (exams != null) {
      final parsed = jwxt.parseExamArrangement(exams);
      if (!parsed.ok) {
        warnings.add('考试：${_status(parsed.status, exams.httpStatus)}');
      } else {
        receivedExams = parsed.value!.length;
        final rejected = parsed.report.counters['exam.rows.rejected'] ?? 0;
        if (rejected > 0) {
          examMatchCounts['invalidTime'] = rejected;
          warnings.add('有 $rejected 行考试时间无效，已跳过。');
        }
        final live =
            exams is VerifiedExamList &&
            exams.term.termId == examTermId &&
            exams.count == receivedExams &&
            rejected == 0 &&
            parsed.value!.every(
              (e) =>
                  e.name != null &&
                  !e.date.isBefore(exams.term.startDate) &&
                  !e.date.isAfter(exams.term.endDate),
            ) &&
            parsed.value!.map((e) => e.sourceId).toSet().length ==
                receivedExams;
        final bounds = live ? exams.term : null;
        final matched = <String>{};
        final manualLinks = await _items.manualExamCourseLinks();
        examWrites.addAll(
          _examWrites(
            parsed.value!,
            oldExams,
            now,
            warnings,
            snapshot,
            examTermId: examTermId ?? term?.termId,
            manualLinks: manualLinks,
            manualVenues: await _items.manualExamVenues(),
            importedCourses: courses,
            matchCounts: examMatchCounts,
            bounds: bounds,
            matched: matched,
            legacy: exams.source != 'official-visible',
          ),
        );
        const uncertain = {
          'unknownName',
          'ambiguousActiveSameSource',
          'ambiguousReschedule',
          'keptEditedIdentity',
          'conflictingIncomingRows',
          'conflictingCode',
        };
        if (bounds != null && !examMatchCounts.keys.any(uncertain.contains)) {
          withdrawals.addAll(
            oldExams.where(
              (item) =>
                  item.deletedAtUtcMs == null &&
                  !matched.contains(item.id) &&
                  _pendingInTerm(item, bounds, now),
            ),
          );
          if (withdrawals.isNotEmpty) {
            warnings.add(
              '教务未再列出 ${withdrawals.length} 场考试。确认后将撤回这些安排并取消对应提醒，个人备注会保留。',
            );
          }
        }
      }
    }
    return OfficialImportPreview._(
      term: term,
      courses: List.unmodifiable(courses),
      exams: List.unmodifiable(examWrites),
      withdrawals: List.unmodifiable(withdrawals),
      evidence:
          exams is VerifiedExamList &&
              (examWrites.isNotEmpty || withdrawals.isNotEmpty)
          ? exams
          : null,
      examTermId: examTermId ?? term?.termId,
      warnings: List.unmodifiable(warnings.toSet()),
      updatedCourses: updatedCourses,
      examMatchCounts: Map.unmodifiable(examMatchCounts),
      receivedCourses: receivedCourses,
      receivedExams: receivedExams,
      unchangedCourseSources: Set.unmodifiable(unchangedCourseSources),
      scheduleCoverage: scheduleCoverage,
      state: _state(snapshot, oldExams),
    );
  });

  Future<List<EffectiveLesson>> apply(
    OfficialImportPreview plan, {
    required DateTime now,
    required bool activateCurrentTerm,
  }) => database.transaction(() async {
    if (!plan.canImport) return const [];
    final snapshot = await _academic.read();
    final exams = await _items.listImportedExams();
    if (plan._evidence?.fresh == false ||
        _state(snapshot, exams) != plan._state) {
      throw const FormatException('导入预览已过期，请重新检查。');
    }
    AcademicRecord<AcademicTerm>? importedTerm;
    final notices = <BusinessNotice>[];
    if (plan.courses.isNotEmpty) {
      final term = plan.term!;
      final record = await _academic.saveOfficialTerm(
        startYear: term.startYear,
        sourceId: 'jwxt:term:${term.termId}',
        term:
            AcademicData.fromJson(AcademicKind.term, term.toStudyFlowTermJson())
                as AcademicTerm,
      );
      importedTerm = record;
      await _academic.refreshOfficial(
        record.id,
        plan.courses,
        // Saved responses cannot establish authoritative snapshot completeness.
        complete: false,
        sourcePrefix: 'jwxt:${term.termId}:',
      );
      await database.repairCourseIdentities();
      if (database.schemaVersion >= 9) {
        notices.addAll(
          courseChanges(
            before: snapshot,
            after: await _academic.read(),
            termId: record.id,
            now: now,
          ),
        );
      }
      if (activateCurrentTerm && record.data.dates.contains(civilDay(now))) {
        await _academic.setBrowsing(record.id, today: now);
      }
    }
    for (final item in plan.withdrawals) {
      if (item.startsAtUtcMs! <= now.millisecondsSinceEpoch) {
        throw const FormatException('考试已开始，请重新获取考试安排。');
      }
      await _items.withdrawImportedExam(item, now);
      await NoticeRepository(database).detachExam(item.id);
      notices.add(withdrawalNotice(item, now));
    }
    final priorExamBaseline = exams.any((item) => item.deletedAtUtcMs == null);
    final courseSnapshot = importedTerm == null || plan.exams.isEmpty
        ? snapshot
        : await _academic.read();
    final manualLinks = plan.exams.isEmpty
        ? const <String>{}
        : await _items.manualExamCourseLinks();
    for (final write in plan.exams) {
      final previous = write.previous;
      final item = write.incoming;
      final sameCourse =
          previous?.courseId ??
          (manualLinks.contains(item.id) || !write.canLink
              ? null
              : _examCourse(
                  courseSnapshot,
                  academicDay(item.civilDate!),
                  write.courseName,
                  write.courseCode,
                  plan.examTermId,
                ));
      if (previous == null) {
        await _items.add(
          LocalItem(
            id: item.id,
            kind: item.kind,
            source: item.source,
            sourceRecordId: item.sourceRecordId,
            title: item.title,
            completeness: item.completeness,
            precision: item.precision,
            civilDate: item.civilDate,
            startsAtUtcMs: item.startsAtUtcMs,
            endsAtUtcMs: item.endsAtUtcMs,
            reminderMinutes: LocalItem.newReminder(item.startsAtUtcMs),
            location: item.location,
            updatedAtUtcMs: item.updatedAtUtcMs,
            courseId: sameCourse,
          ),
        );
      } else if (previous.deletedAtUtcMs != null ||
          previous.sourceRecordId != item.sourceRecordId ||
          previous.courseId != sameCourse ||
          previous.title != item.title ||
          previous.civilDate != item.civilDate ||
          previous.startsAtUtcMs != item.startsAtUtcMs ||
          previous.endsAtUtcMs != item.endsAtUtcMs ||
          previous.location != item.location ||
          previous.completeness != item.completeness) {
        if (previous.startsAtUtcMs != item.startsAtUtcMs ||
            previous.endsAtUtcMs != item.endsAtUtcMs ||
            previous.location != item.location) {
          await NoticeRepository(database).detachExam(item.id);
        }
        await _items.updateImportedExam(previous, item, courseId: sameCourse);
      }
    }
    if (plan.exams.isNotEmpty) {
      final changed = {
        for (final exam in await _items.listImportedExams()) exam.id: exam,
      };
      for (final write in plan.exams) {
        final previous = write.previous;
        final current = changed[previous?.id ?? write.incoming.id];
        if (current != null && current.deletedAtUtcMs == null) {
          final notice = officialExamNotice(
            previous,
            current,
            now,
            hadBaseline: priorExamBaseline,
          );
          if (notice != null) notices.add(notice);
        }
      }
    }
    if (plan.exams.isNotEmpty) await database.repairExamIdentities();
    if (notices.isNotEmpty && database.schemaVersion >= 9) {
      await NoticeRepository(database).merge(notices, now);
    }
    if (importedTerm == null) return const [];
    final updated = await _academic.read();
    final importedIds = plan.courses.map((course) => course.sourceId).toSet();
    final courseIds = updated
        .of<CourseDetails>(termId: importedTerm.id)
        .where(
          (course) =>
              course.source == ItemSource.official &&
              importedIds.contains(course.sourceId),
        )
        .map((course) => course.id)
        .toSet();
    return CourseProjection(updated)
        .query(importedTerm.data.dates, termId: importedTerm.id)
        .where(
          (lesson) =>
              lesson.timeIssue != null && courseIds.contains(lesson.courseId),
        )
        .toList(growable: false);
  });

  AcademicRecord<AcademicTerm>? _findTerm(
    AcademicSnapshot snapshot,
    jwxt.TermRef term,
  ) => snapshot
      .of<AcademicTerm>()
      .where(
        (record) =>
            record.source == ItemSource.official &&
            record.sourceId == 'jwxt:term:${term.termId}',
      )
      .firstOrNull;

  bool _isSource(AcademicRecord record, String prefix) =>
      record.source == ItemSource.official &&
      record.sourceId?.startsWith(prefix) == true;

  Iterable<jwxt.ParsedPattern> _validPatterns(
    jwxt.ParsedCourse course,
    jwxt.TermRef term,
  ) => course.importablePatterns.where(
    (pattern) => pattern.weeks.weeks.every(
      (week) => week >= 1 && week <= term.weekCount,
    ),
  );

  OfficialCourse? _course(
    AcademicSnapshot snapshot,
    String prefix,
    jwxt.ParsedCourse course,
    jwxt.TermRef term,
    AcademicRecord<CourseDetails>? previous,
    List<String> warnings, {
    required bool partial,
    jwxt.CatalogCourse? catalog,
  }) {
    final fromDom =
        course.rawActivities.isNotEmpty &&
        course.rawActivities.every((row) => row['scheduleSource'] == 'dom');
    final fromStructured = course.rawActivities.isNotEmpty && !fromDom;
    final availableSlots = _validPatterns(course, term).toList();
    if (availableSlots.length != course.patterns.length) {
      warnings.add('有排课缺少明确周次或超出学期，相关旧安排继续保留。');
    }
    final sourceId = previous?.sourceId ?? course.sourceId;
    final oldDetails = previous?.data;
    final info = {
      ...?oldDetails?.officialInfo,
      if (course.code != null && fromStructured) 'verifiedCode': course.code!,
      if (fromStructured && availableSlots.isNotEmpty)
        'scheduleSource': 'structured',
      if (catalog != null &&
          oldDetails != null &&
          oldDetails.name != catalog.name &&
          oldDetails.officialInfo['catalogName'] == null)
        'priorName': oldDetails.name,
      ...?catalog?.info,
    };
    final keepKnown = !fromStructured;
    final details = CourseDetails.fromJson({
      'name':
          catalog?.name ??
          info['catalogName'] ??
          (keepKnown ? oldDetails?.name : null) ??
          course.name,
      'online':
          (catalog?.online ?? false) ||
          course.isOnline ||
          (oldDetails?.online ?? false),
      'code':
          (fromDom ? oldDetails?.code : null) ??
          course.code ??
          oldDetails?.code,
      'teacher':
          (keepKnown ? oldDetails?.teacher : null) ??
          course.teacherText ??
          catalog?.teacher ??
          oldDetails?.teacher,
      'credits':
          catalog?.credits ??
          double.tryParse(info['catalogCredits'] ?? '') ??
          (keepKnown ? oldDetails?.credits : null) ??
          course.credits ??
          oldDetails?.credits,
      'campus':
          catalog?.campus ??
          info['catalogCampus'] ??
          (keepKnown ? oldDetails?.campus : null) ??
          course.campus ??
          oldDetails?.campus,
      'location':
          (keepKnown ? oldDetails?.location : null) ??
          _preferredLocation(oldDetails?.location, course.location),
      'color': oldDetails?.color,
      'notes': oldDetails?.notes,
      'officialInfo': info,
    });
    final old = previous == null
        ? <AcademicRecord<CoursePattern>>[]
        : snapshot
              .of<CoursePattern>(parentId: previous.id)
              .where((record) => _isSource(record, prefix))
              .toList();
    // A fallback page can fill gaps in catalogue fields, but its alternative
    // segmentation cannot replace or augment a known structured timetable.
    if (fromDom &&
        old.isNotEmpty &&
        (oldDetails?.officialInfo['scheduleSource'] == 'structured' ||
            oldDetails?.officialInfo['verifiedCode'] != null &&
                old.any((row) => _storedSequence(row) == null))) {
      return (sourceId: sourceId, details: details, patterns: const []);
    }
    final slotData = {
      for (final slot in availableSlots)
        slot:
            AcademicData.fromJson(AcademicKind.pattern, slot.toStudyFlowJson())
                as CoursePattern,
    };
    final slots = fromStructured
        ? availableSlots
              .where(
                (slot) =>
                    slot.classKey != null ||
                    !availableSlots.any(
                      (other) =>
                          other.classKey == null &&
                          isCoveredInstructorWindow(
                            slotData[other]!,
                            slotData[slot]!,
                          ),
                    ),
              )
              .toList()
        : availableSlots;
    final splitFragments = <AcademicRecord<CoursePattern>>{};
    if (fromStructured) {
      for (final slot in slots) {
        final full = slotData[slot]!;
        final parts = old
            .where((row) => coversDomFragment(full, slot.classKey, row.data))
            .toList();
        if (parts.length > 1 &&
            parts.map((row) => domSequence(row.data)).toSet().length == 1 &&
            parts.every(
              (row) => snapshot.of<CourseAdjustment>(parentId: row.id).isEmpty,
            ) &&
            parts.every(
              (row) =>
                  slots
                      .where(
                        (other) => coversDomFragment(
                          slotData[other]!,
                          other.classKey,
                          row.data,
                        ),
                      )
                      .length ==
                  1,
            ) &&
            coversPeriodFragments(full, parts.map((row) => row.data))) {
          splitFragments.addAll(parts);
        }
      }
    }
    final unmatched = old.toSet().difference(splitFragments);
    final arrangementsOnOtherSources = previous == null
        ? const <AcademicRecord<CoursePattern>>[]
        : CourseProjection(snapshot)
              .aliases(previous)
              .expand((alias) => snapshot.of<CoursePattern>(parentId: alias.id))
              .where((record) => _isSource(record, prefix))
              .toList();
    final arranged = <OfficialPattern>[];
    for (final slot in slots) {
      if (arrangementsOnOtherSources.any(
        (record) =>
            record.sourceId == slot.sourceId ||
            (_compatibleClass(record.data, slot) &&
                _sameOfficialSlot(record.data, slot)),
      )) {
        continue;
      }
      final direct = unmatched
          .where(
            (record) =>
                record.sourceId == slot.sourceId &&
                _compatibleClass(record.data, slot),
          )
          .firstOrNull;
      final sameTime = unmatched
          .where(
            (record) =>
                _compatibleClass(record.data, slot) &&
                record.data.weekday == slot.weekday &&
                record.data.time.kind == LessonTimeKind.periods &&
                record.data.time.first == slot.startUnit &&
                record.data.time.last == slot.endUnit,
          )
          .toList();
      final freshAtSameTime = slots
          .where(
            (candidate) =>
                candidate.weekday == slot.weekday &&
                candidate.startUnit == slot.startUnit &&
                candidate.endUnit == slot.endUnit,
          )
          .length;
      final matchingRoom = sameTime
          .where((record) => _sameOfficialSlot(record.data, slot))
          .toList();
      final match =
          direct ??
          (matchingRoom.length == 1
              ? matchingRoom.single
              : sameTime.length == 1 && freshAtSameTime == 1
              ? sameTime.single
              : null);
      if ((match == null && sameTime.isNotEmpty) ||
          (match != null && !unmatched.remove(match))) {
        warnings.add('有排课发生分拆或合并，原课程安排已保留。');
        return (sourceId: sourceId, details: details, patterns: const []);
      }
      var pattern =
          AcademicData.fromJson(AcademicKind.pattern, {
                ...slot.toStudyFlowJson(),
                'campus': slot.campus ?? match?.data.campus,
                'location': _preferredLocation(
                  match?.data.location,
                  slot.location,
                ),
                'officialRoom': fromDom
                    ? match?.data.officialRoom
                    : slot.room ?? match?.data.officialRoom,
                'officialBuilding': fromDom
                    ? match?.data.officialBuilding
                    : slot.building ?? match?.data.officialBuilding,
                'teacher': slot.teacher ?? match?.data.teacher,
                'notes': match?.data.notes,
                'lessonCode': slot.lessonCode ?? match?.data.lessonCode,
                'rawCourseCode':
                    slot.rawCourseCode ?? match?.data.rawCourseCode,
              })
              as CoursePattern;
      if ((partial || fromDom) &&
          match != null &&
          (fromDom || !_sameScheduleShape(pattern, match.data)) &&
          !_same(pattern, match.data)) {
        pattern =
            AcademicData.fromJson(AcademicKind.pattern, {
                  ...pattern.toJson(),
                  ...match.data.toJson(),
                  'campus': match.data.campus ?? slot.campus,
                  'location': match.data.location ?? slot.location,
                  'lessonCode': match.data.lessonCode ?? slot.lessonCode,
                  'rawCourseCode':
                      match.data.rawCourseCode ?? slot.rawCourseCode,
                })
                as CoursePattern;
        warnings.add('当前页的安排与已有记录不同，保留原有排课。');
      }
      if (match != null &&
          snapshot.of<CourseAdjustment>(parentId: match.id).isNotEmpty &&
          !_sameScheduleShape(pattern, match.data)) {
        pattern = match.data;
        warnings.add('有变动涉及个人调课，原排课已保留。');
      }
      arranged.add((
        sourceId: match?.sourceId ?? slot.sourceId,
        pattern: pattern,
      ));
    }
    if (unmatched.isNotEmpty &&
        arranged.any(
          (entry) => !old.any((record) => record.sourceId == entry.sourceId),
        )) {
      warnings.add('有安排同时缺席和新增，无法确认是否改期，原课程安排已保留。');
      return (sourceId: sourceId, details: details, patterns: const []);
    }
    return (
      sourceId: sourceId,
      details: details,
      patterns: List.unmodifiable(arranged),
    );
  }

  bool _compatibleClass(CoursePattern pattern, jwxt.ParsedPattern slot) {
    final existing = pattern.lessonCode;
    final incoming = slot.classKey;
    if (existing != null &&
        jwxt.officialCourseCode(existing) == existing.toUpperCase()) {
      return true;
    }
    return existing == null ||
        incoming == null ||
        existing.toUpperCase() == incoming.toUpperCase();
  }

  String? _storedSequence(AcademicRecord<CoursePattern> row) =>
      row.data.lessonCode ??
      RegExp(r':x:([^:#]+)').firstMatch(row.sourceId ?? '')?[1];

  bool _sameScheduleShape(CoursePattern incoming, CoursePattern current) =>
      incoming.weekday == current.weekday &&
      incoming.singleDate == current.singleDate &&
      jsonEncode(incoming.time.toJson()) == jsonEncode(current.time.toJson()) &&
      jsonEncode(incoming.weeks?.toJson()) ==
          jsonEncode(current.weeks?.toJson());

  String? _preferredLocation(String? previous, String? incoming) {
    final old = jwxt.nullIfBlank(previous);
    final next = jwxt.nullIfBlank(incoming);
    if (old == null || next == null) return next ?? old;
    final fragment = RegExp(r'^[-－—]\s*\d+[A-Za-z]?$');
    if (fragment.hasMatch(next) && !fragment.hasMatch(old)) return old;
    return old.length > next.length && sameOfficialLocation(old, next)
        ? old
        : next;
  }

  bool _sameOfficialSlot(CoursePattern pattern, jwxt.ParsedPattern slot) {
    final room = jwxt.officialRoomKey(slot.location);
    if (room == null ||
        !sameOfficialLocation(pattern.location, slot.location) ||
        pattern.weekday != slot.weekday ||
        pattern.time.kind != LessonTimeKind.periods ||
        pattern.time.first != slot.startUnit ||
        pattern.time.last != slot.endUnit ||
        pattern.weeks == null) {
      return false;
    }
    final oldCampus = campusKey(pattern.campus);
    final newCampus = campusKey(slot.campus);
    return (oldCampus == null || newCampus == null || oldCampus == newCampus) &&
        slot.weeks.weeks.every(pattern.weeks!.contains);
  }

  bool _pendingInTerm(LocalItem item, jwxt.TermRef bounds, DateTime now) {
    final day = item.civilDate;
    return item.source == ItemSource.official &&
        item.kind == ItemKind.exam &&
        item.repeat == null &&
        day != null &&
        day.compareTo(civilKey(bounds.startDate)) >= 0 &&
        day.compareTo(civilKey(bounds.endDate)) <= 0 &&
        (item.startsAtUtcMs ?? 0) > now.millisecondsSinceEpoch;
  }

  Iterable<ExamImport> _examWrites(
    List<jwxt.ParsedExam> candidates,
    List<LocalItem> old,
    DateTime now,
    List<String> warnings,
    AcademicSnapshot snapshot, {
    required String? examTermId,
    required Set<String> manualLinks,
    required Set<String> manualVenues,
    required List<OfficialCourse> importedCourses,
    required Map<String, int> matchCounts,
    required jwxt.TermRef? bounds,
    required bool legacy,
    required Set<String> matched,
  }) sync* {
    void count(String key) =>
        matchCounts.update(key, (value) => value + 1, ifAbsent: () => 1);

    final groups = <String, List<jwxt.ParsedExam>>{};
    for (final exam in candidates) {
      if (exam.name == null) {
        count('unknownName');
        warnings.add('已跳过无法识别名称的考试。');
        continue;
      }
      groups.putIfAbsent(exam.sourceId, () => []).add(exam);
    }
    final reserved = old
        .where(
          (item) => groups.containsKey(originalExamKey(item.sourceRecordId!)),
        )
        .map((item) => item.id)
        .toSet();
    for (final group in groups.values) {
      final exam = group.first;
      final day = civilKey(exam.date);
      final start = _schoolTime(exam.date, exam.startMinute);
      final end = _schoolTime(exam.date, exam.endMinute);
      final related = old
          .where(
            (item) =>
                item.title == exam.title &&
                item.deletedAtUtcMs == null &&
                (item.startsAtUtcMs ?? 0) > now.millisecondsSinceEpoch,
          )
          .toList();
      String compare(Iterable<LocalItem> local) {
        final before = local.map(examArrangement).join('、');
        final time = DateTime.utc(
          2000,
          1,
          1,
          0,
          exam.startMinute,
        ).toIso8601String().substring(11, 16);
        return '${exam.title} · 暂未合并\n${before.isEmpty ? '' : '原安排  $before\n'}教务  $day $time ${exam.location ?? ''}';
      }

      if (groups.values
              .where((g) => g.first.occurrenceId == exam.occurrenceId)
              .length >
          1) {
        count('conflictingIncomingRows');
        warnings.add('${compare(related)}\n同一时段有多个考试编号，请核对官网。');
        continue;
      }
      final rooms = group
          .map((row) => jwxt.nullIfBlank(row.location))
          .nonNulls
          .toSet();
      if (group.any(
            (other) =>
                other.title != exam.title ||
                other.date != exam.date ||
                other.startMinute != exam.startMinute ||
                other.endMinute != exam.endMinute,
          ) ||
          rooms.length > 1) {
        count('conflictingIncomingRows');
        warnings.add('有考试同键但内容不同，已跳过冲突记录。');
        continue;
      }
      final sameSource = old
          .where(
            (item) =>
                originalExamKey(item.sourceRecordId!) == exam.sourceId ||
                bounds != null &&
                    exam.officialKey == null &&
                    originalExamKey(
                      item.sourceRecordId!,
                    ).startsWith('jwxt:exam:id:') &&
                    item.title == exam.title &&
                    item.startsAtUtcMs == start &&
                    item.civilDate == day ||
                exam.officialKey != null &&
                    originalExamKey(item.sourceRecordId!) ==
                        exam.occurrenceId &&
                    candidates
                            .where((e) => e.occurrenceId == exam.occurrenceId)
                            .length ==
                        1,
          )
          .toList();
      final direct = sameSource
          .where((item) => item.deletedAtUtcMs == null)
          .toList();
      if (direct.isNotEmpty) count('activeSameSource');
      if (sameSource.length > direct.length) count('deletedSameSource');
      if (direct.isEmpty &&
          bounds != null &&
          sameSource.length == 1 &&
          sameSource.single.sourceRecordId!.startsWith(withdrawnExamPrefix)) {
        direct.add(sameSource.single);
      }
      if (direct.isEmpty && sameSource.isNotEmpty) {
        count('keptDeleted');
        continue;
      }
      if (direct.isEmpty && !legacy && bounds == null && related.isNotEmpty) {
        count('ambiguousReschedule');
        warnings.add('${compare(related)}\n本次列表不完整，请重新读取后核对。');
        continue;
      }
      final similar = old
          .where(
            (item) =>
                !reserved.contains(item.id) &&
                item.title == exam.title &&
                item.civilDate != null &&
                (exam.officialKey == null && bounds != null ||
                    !originalExamKey(
                      item.sourceRecordId!,
                    ).startsWith('jwxt:exam:id:')) &&
                (bounds == null
                    ? legacy && item.civilDate != day
                    : _pendingInTerm(item, bounds, now) &&
                          exam.type != null &&
                          start > now.millisecondsSinceEpoch) &&
                item.startsAtUtcMs != null &&
                item.endsAtUtcMs != null &&
                item.endsAtUtcMs! - item.startsAtUtcMs! == end - start &&
                academicDay(
                      item.civilDate!,
                    ).difference(exam.date).inDays.abs() <=
                    21,
          )
          .toList();
      final competing = groups.values
          .where(
            (items) =>
                items.first.title == exam.title &&
                items.first.date.difference(exam.date).inDays.abs() <= 21,
          )
          .length;
      if (direct.length > 1) {
        count('ambiguousActiveSameSource');
        warnings.add('${compare(direct)}\n匹配到多条旧记录，已保留原安排。');
        continue;
      }
      if (direct.isEmpty &&
          similar.isNotEmpty &&
          (similar.length != 1 || competing != 1)) {
        count('ambiguousReschedule');
        warnings.add('${compare(similar)}\n有多个可能的场次，已保留原安排。');
        continue;
      }
      final previous = direct.firstOrNull ?? similar.firstOrNull;
      if (previous?.deletedAtUtcMs != null &&
          (bounds == null ||
              !previous!.sourceRecordId!.startsWith(withdrawnExamPrefix))) {
        count('keptDeleted');
        continue;
      }
      if (direct.isNotEmpty &&
          previous != null &&
          !(bounds != null &&
              exam.officialKey != null &&
              originalExamKey(previous.sourceRecordId!) == exam.sourceId) &&
          (previous.civilDate != day ||
              previous.startsAtUtcMs != start ||
              jwxt.identityNorm(previous.title) !=
                  jwxt.identityNorm(exam.title))) {
        count('keptEditedIdentity');
        warnings.add('有考试已调整时间或名称，已保留原记录。');
        continue;
      }
      if (previous != null) {
        reserved.add(previous.id);
        matched.add(previous.id);
      }
      final priorVenue = previous?.location;
      final reported = rooms.firstOrNull;
      final manualVenue = manualVenues.contains(previous?.id);
      if (manualVenue && reported != null && reported != priorVenue) {
        count('keptManualVenue');
      }
      final location =
          manualVenue ||
              (priorVenue != null &&
                  reported != null &&
                  RegExp(r'^(?:长安|友谊|太仓|深圳)校区$').hasMatch(reported) &&
                  !RegExp(r'^(?:长安|友谊|太仓|深圳)校区$').hasMatch(priorVenue))
          ? priorVenue
          : _preferredLocation(priorVenue, reported);
      final eligibleForLink =
          previous?.courseId == null && !manualLinks.contains(previous?.id);
      final courseCode = group.map((row) => row.courseCode).nonNulls.toSet();
      if (courseCode.length > 1) {
        count('conflictingCode');
        warnings.add('同一考试的课程编号存在冲突，待确认关联。');
      }
      final reliableCode = courseCode.singleOrNull;
      final linked = !eligibleForLink || courseCode.length > 1
          ? previous?.courseId
          : _examCourse(
              snapshot,
              exam.date,
              exam.name!,
              reliableCode,
              examTermId,
            );
      final expectedNewCourse =
          courseCode.length <= 1 &&
          importedCourses
                  .where(
                    (course) => reliableCode != null
                        ? course.details.officialCodeKey ==
                              jwxt.officialCourseCode(reliableCode)
                        : jwxt.officialCourseNameKey(course.details.name) ==
                              jwxt.officialCourseNameKey(exam.name!),
                  )
                  .singleOrNull !=
              null;
      if (linked == null && eligibleForLink && !expectedNewCourse) {
        warnings.add('有考试未找到唯一的同学期课程，可在考试详情确认关联。');
      }
      final proposedId =
          previous?.id ??
          (exam.officialKey != null
              ? '${stableExamIdPrefix}id-${exam.officialKey}'
              : '$stableExamIdPrefix${jwxt.shortHash(jsonEncode([jwxt.identityNorm(exam.title), day, start]), 16)}');
      if (previous == null && old.any((e) => e.id == proposedId)) {
        count('ambiguousReschedule');
        warnings.add('考试与已有记录的标识冲突，请核对时间后再导入。');
        continue;
      }
      final item = LocalItem(
        id: proposedId,
        kind: ItemKind.exam,
        source: ItemSource.official,
        sourceRecordId:
            exam.officialKey == null &&
                previous != null &&
                originalExamKey(
                  previous.sourceRecordId!,
                ).startsWith('jwxt:exam:id:')
            ? originalExamKey(previous.sourceRecordId!)
            : exam.sourceId,
        title: exam.title,
        completeness: manualVenue
            ? previous!.completeness
            : location == null
            ? DataCompleteness.partial
            : DataCompleteness.complete,
        precision: TimePrecision.minute,
        civilDate: day,
        startsAtUtcMs: start,
        endsAtUtcMs: end,
        location: location,
        courseId: linked,
        updatedAtUtcMs: now.millisecondsSinceEpoch,
      );
      if (previous?.deletedAtUtcMs == null &&
          previous?.sourceRecordId == item.sourceRecordId &&
          previous?.title == item.title &&
          previous?.civilDate == item.civilDate &&
          previous?.startsAtUtcMs == item.startsAtUtcMs &&
          previous?.endsAtUtcMs == item.endsAtUtcMs &&
          previous?.location == item.location &&
          previous?.completeness == item.completeness &&
          previous?.courseId == item.courseId &&
          !(expectedNewCourse && eligibleForLink && linked == null)) {
        count('unchanged');
        continue;
      }
      count(previous == null ? 'new' : 'update');
      yield (
        incoming: item,
        previous: previous,
        courseName: exam.name!,
        courseCode: reliableCode,
        canLink: courseCode.length <= 1,
      );
    }
  }

  String? _examCourse(
    AcademicSnapshot snapshot,
    DateTime date,
    String name,
    String? code,
    String? officialTermId,
  ) {
    final term = examAcademicTerm(
      snapshot,
      date,
      officialTermId: officialTermId,
    );
    if (term == null) return null;
    final projection = CourseProjection(snapshot);
    final candidates = snapshot
        .of<CourseDetails>(termId: term.id)
        .where(
          (row) =>
              !projection.isHidden(row) &&
              (code != null
                  ? row.data.officialCodeKey == jwxt.officialCourseCode(code)
                  : jwxt.officialCourseNameKey(row.data.name) ==
                        jwxt.officialCourseNameKey(name)),
        )
        .toList();
    return candidates.singleOrNull?.id;
  }

  int _schoolTime(DateTime day, int minute) => DateTime.utc(
    day.year,
    day.month,
    day.day,
    0,
    minute,
  ).subtract(const Duration(hours: 8)).millisecondsSinceEpoch;

  bool _same(AcademicData a, AcademicData b) =>
      jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  String _state(AcademicSnapshot snapshot, List<LocalItem> exams) =>
      jsonEncode([
        for (final record
            in snapshot.records.values.toList()
              ..sort((a, b) => a.id.compareTo(b.id)))
          [record.id, record.revision, record.deletedAt],
        for (final item in exams..sort((a, b) => a.id.compareTo(b.id)))
          [item.id, item.revision, item.deletedAtUtcMs],
      ]);

  String _status(jwxt.SourceStatus status, int? http) {
    if (http == 412 || http == 403) return '访问受限，已保留旧数据。';
    return switch (status) {
      jwxt.SourceStatus.authFailure => '认证页或会话已失效，已保留旧数据。',
      jwxt.SourceStatus.emptyResponse => '响应为空，已保留旧数据。',
      _ => '响应不符合可识别格式，已保留旧数据。',
    };
  }
}
