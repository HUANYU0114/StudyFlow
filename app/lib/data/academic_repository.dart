import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../domain/academic.dart';
import '../domain/demo_identity.dart';
import '../domain/academic_projection.dart' show lessonKey;
import '../domain/item_timing.dart';
import '../domain/local_item.dart';
import 'local_database.dart';
import 'notice_repository.dart';
import '../domain/notice_changes.dart';
import '../domain/course_notices.dart';
import 'input_history_repository.dart';

typedef OfficialPattern = ({String sourceId, CoursePattern pattern});
typedef OfficialCourse = ({
  String sourceId,
  CourseDetails details,
  List<OfficialPattern> patterns,
});

class CourseArrangementFailure extends FormatException {
  const CourseArrangementFailure(this.index, String message) : super(message);

  final int index;
}

enum AcademicRemovalScope { timetable, term }

class AcademicRemoval {
  const AcademicRemoval._(this.term, this.scope, this._records, this._items);

  final AcademicRecord<AcademicTerm> term;
  final AcademicRemovalScope scope;
  final List<AcademicRecord> _records;
  final List<ItemRow> _items;

  int count(AcademicKind kind) =>
      _records.where((record) => record.data.kind == kind).length;
  int get linkedItems => _items.length;
  String get _version => jsonEncode([
    term.revision,
    for (final record in _records) [record.id, record.revision],
    for (final item in _items) [item.id, item.revision],
  ]);
}

class AcademicRepository {
  const AcademicRepository(this.database);
  final StudyFlowDatabase database;

  Stream<AcademicSnapshot> watch() =>
      database.select(database.academicRecords).watch().map(_snapshot);

  Future<AcademicSnapshot> read() async =>
      _snapshot(await database.select(database.academicRecords).get());

  Future<AcademicRecord<AcademicTerm>> saveTerm(
    int yearStart,
    AcademicTerm term, {
    AcademicRecord<AcademicTerm>? previous,
    bool select = false,
    DateTime? today,
  }) => database.transaction(() async {
    final snapshot = await read();
    final year =
        snapshot
            .of<AcademicYear>()
            .where(
              (record) =>
                  !isDemoRecord(record.id) &&
                  record.data.startYear == yearStart,
            )
            .firstOrNull ??
        await _save(snapshot, AcademicYear(yearStart));
    final saved = await _save(
      await read(),
      term,
      parentId: year.id,
      previous: previous,
    );
    if (select) {
      final current = (await read()).of<AcademicPreferences>().firstOrNull;
      await _save(
        await read(),
        AcademicPreferences(
          browsingTermId: saved.id,
          confirmedTermId: today != null && term.dates.contains(civilDay(today))
              ? saved.id
              : current?.data.confirmedTermId,
          calendarView: current?.data.calendarView,
          timelineDensity: current?.data.timelineDensity,
          referenceCampus: current?.data.referenceCampus,
          defaultCourseCampus: current?.data.defaultCourseCampus,
          friendshipSummer: current?.data.friendshipSummer ?? false,
          referenceTimetables: current?.data.referenceTimetables ?? const {},
          defaultTimetables: current?.data.defaultTimetables ?? const {},
          calendarFilters: current?.data.calendarFilters,
          campuses: current?.data.campuses ?? const {},
        ),
        previous: current,
      );
    }
    return saved;
  });

  Future<AcademicRecord<T>> save<T extends AcademicData>(
    T data, {
    String? termId,
    String? parentId,
    AcademicRecord<T>? previous,
  }) => database.transaction(() async {
    final snapshot = await read();
    final history = InputHistoryRepository(database);
    final demo = isDemoRecord(previous?.id) || isDemoRecord(parentId);
    if (!demo &&
        (data is CourseDetails ||
            data is CoursePattern ||
            data is CourseOverlay)) {
      await history.initialize();
    }
    final record = await _save(
      snapshot,
      data,
      termId: termId ?? previous?.termId,
      parentId: parentId ?? previous?.parentId,
      previous: previous,
    );
    if (demo) return record;
    final samples = switch (data) {
      CourseDetails course => InputHistoryRepository.courseSamples(course),
      CourseOverlay overlay => InputHistoryRepository.courseSamples(
        overlay.details,
      ),
      CoursePattern pattern => InputHistoryRepository.patternSamples(
        pattern,
        snapshot.read<CourseDetails>(record.parentId)!.data,
      ),
      _ => const <InputSample>[],
    };
    await history.remember(samples, record.updatedAt);
    if (database.schemaVersion >= 9 &&
        (data is CourseAdjustment || data is SchoolRule)) {
      final now = DateTime.fromMillisecondsSinceEpoch(record.updatedAt);
      final notices = courseChanges(
        before: snapshot,
        after: await read(),
        termId: record.termId,
        now: now,
        patternId: data is CourseAdjustment ? record.parentId : null,
        explicitCancellation:
            data is CourseAdjustment && data.type == AdjustmentKind.cancel ||
            data is SchoolRule && data.type == SchoolRuleKind.cancel,
        explicitSupplement:
            data is CourseAdjustment &&
                (data.type == AdjustmentKind.makeup ||
                    data.type == AdjustmentKind.restore) ||
            data is SchoolRule && data.type == SchoolRuleKind.makeup,
      );
      if (notices.isNotEmpty) {
        await NoticeRepository(database).merge(notices, now);
      }
    }
    return record;
  });

  Future<AcademicRecord<CourseDetails>> saveCourseWithArrangements({
    required String termId,
    required CourseDetails details,
    required AcademicRecord<CourseDetails>? current,
    required Iterable<AcademicRecord<CoursePattern>> removed,
    required AcademicRecord<CourseOverlay>? expectedOverlay,
    required List<
      ({CoursePattern pattern, AcademicRecord<CoursePattern>? previous})
    >
    edits,
    Map<String, CourseAdjustment> corrections = const {},
  }) => database.transaction(() async {
    final snapshot = await read();
    final live = snapshot.read<CourseDetails>(current?.id);
    if (current != null && live?.revision != current.revision) {
      throw const FormatException('课程已更新，请重新打开。');
    }
    final overlay = current == null
        ? null
        : snapshot.of<CourseOverlay>(parentId: current.id).firstOrNull;
    if (overlay?.id != expectedOverlay?.id ||
        overlay?.revision != expectedOverlay?.revision) {
      throw const FormatException('课程修正已更新，请重新打开。');
    }
    var parent = current;
    if (current == null || current.source == ItemSource.manual) {
      if (current == null ||
          jsonEncode(current.data.toJson()) != jsonEncode(details.toJson())) {
        parent = await save(details, termId: termId, previous: current);
      }
    } else {
      final raw = current.data.toJson();
      final fields = details
          .toJson()
          .entries
          .where((entry) => entry.value != raw[entry.key])
          .map((entry) => entry.key)
          .toSet();
      final hidden = overlay?.data.hidden ?? false;
      if (fields.isEmpty && !hidden) {
        if (overlay != null) await remove(overlay);
      } else {
        await save(
          CourseOverlay(
            details,
            baseRevision: current.revision,
            fields: fields,
            hidden: hidden,
          ),
          termId: termId,
          parentId: current.id,
          previous: overlay,
        );
      }
    }
    for (final pattern in removed) {
      await remove(pattern);
    }
    for (final (index, edit) in edits.indexed) {
      try {
        final previous = edit.previous;
        if (previous != null &&
            jsonEncode(previous.data.toJson()) ==
                jsonEncode(edit.pattern.toJson())) {
          continue;
        }
        await save(
          edit.pattern,
          termId: termId,
          parentId: parent!.id,
          previous: edit.previous,
        );
      } on FormatException catch (failure) {
        throw CourseArrangementFailure(index, failure.message);
      }
    }
    for (final entry in corrections.entries) {
      await save(entry.value, termId: termId, parentId: entry.key);
    }
    return parent!;
  });

  Future<void> setBrowsing(String? id, {DateTime? today}) =>
      _savePreferences(browsing: id, updateBrowsing: true, now: today);

  Future<void> confirmCurrent(String id, DateTime now) =>
      _savePreferences(confirmed: id, now: now);

  Future<void> _savePreferences({
    String? browsing,
    bool updateBrowsing = false,
    String? confirmed,
    DateTime? now,
  }) => database.transaction(() async {
    final snapshot = await read();
    final previous = snapshot.of<AcademicPreferences>().firstOrNull;
    final current = snapshot.preferences;
    if ((browsing != null && snapshot.read<AcademicTerm>(browsing) == null) ||
        (confirmed != null &&
            !AcademicContext(
              snapshot,
              now!,
            ).candidates.any((term) => term.id == confirmed))) {
      throw const FormatException('所选学期已不可用。');
    }
    final selected = snapshot.read<AcademicTerm>(browsing);
    final activates =
        now != null &&
        selected != null &&
        !isDemoRecord(selected.id) &&
        selected.data.dates.contains(civilDay(now));
    final active =
        confirmed ?? (activates ? selected.id : current.confirmedTermId);
    if (updateBrowsing &&
        browsing == current.browsingTermId &&
        active == current.confirmedTermId) {
      return;
    }
    await _save(
      snapshot,
      AcademicPreferences(
        browsingTermId: updateBrowsing ? browsing : current.browsingTermId,
        confirmedTermId: active,
        calendarView: current.calendarView,
        timelineDensity: current.timelineDensity,
        referenceCampus: current.referenceCampus,
        defaultCourseCampus: current.defaultCourseCampus,
        friendshipSummer: current.friendshipSummer,
        referenceTimetables: current.referenceTimetables,
        defaultTimetables: current.defaultTimetables,
        calendarFilters: current.calendarFilters,
        campuses: current.campuses,
      ),
      previous: previous,
    );
  });

  Future<void> saveCalendarDisplay({
    String? view,
    List<String>? filters,
    String? campusName,
    int? density,
    String? referenceCampus,
    String? defaultCourseCampus,
    bool? friendshipSummer,
    String? timetableTerm,
    String? termDefaultTimetable,
    String? termReferenceTimetable,
  }) => database.transaction(() async {
    final snapshot = await read();
    final current = snapshot.preferences;
    final key = campusKey(campusName);
    await _save(
      snapshot,
      AcademicPreferences(
        browsingTermId: current.browsingTermId,
        confirmedTermId: current.confirmedTermId,
        calendarView: view ?? current.calendarView,
        timelineDensity: density ?? current.timelineDensity,
        referenceCampus: referenceCampus ?? current.referenceCampus,
        defaultCourseCampus: defaultCourseCampus ?? current.defaultCourseCampus,
        friendshipSummer: friendshipSummer ?? current.friendshipSummer,
        referenceTimetables: {
          ...current.referenceTimetables,
          if (timetableTerm != null && termReferenceTimetable != null)
            timetableTerm: termReferenceTimetable,
        },
        defaultTimetables: {
          ...current.defaultTimetables,
          if (timetableTerm != null && termDefaultTimetable != null)
            timetableTerm: termDefaultTimetable,
        },
        calendarFilters: filters ?? current.calendarFilters,
        campuses: {...current.campuses, ?key: campusName!.trim()},
      ),
      previous: snapshot.of<AcademicPreferences>().firstOrNull,
    );
  });

  Future<void> remove(AcademicRecord record) => database.transaction(() async {
    final saved = (await read()).records[record.id];
    if (saved == null ||
        saved.deletedAt != null ||
        saved.revision != record.revision) {
      throw const FormatException('记录已更新，请重新打开。');
    }
    if (saved.source == ItemSource.official ||
        {
          AcademicKind.year,
          AcademicKind.term,
          AcademicKind.preferences,
          AcademicKind.inputHistory,
        }.contains(saved.data.kind)) {
      throw const FormatException('请在个人修正中调整此记录。');
    }
    await _tombstone(saved);
  });

  Future<AcademicRemoval> previewRemoval(
    String termId,
    AcademicRemovalScope scope,
  ) => database.transaction(() async => _removal(await read(), termId, scope));

  Future<AcademicRemoval> _removal(
    AcademicSnapshot snapshot,
    String termId,
    AcademicRemovalScope scope,
  ) async {
    final term = snapshot.read<AcademicTerm>(termId);
    final scoped = snapshot.of<AcademicData>(termId: termId).toList();
    if (term == null ||
        isDemoRecord(termId) ||
        term.source != ItemSource.manual ||
        scoped.any((record) => record.source == ItemSource.official)) {
      throw const FormatException('请选择可删除的自定义学期或课表。');
    }
    const timetableKinds = {
      AcademicKind.course,
      AcademicKind.pattern,
      AcademicKind.adjustment,
      AcademicKind.courseOverlay,
    };
    final records = [
      if (scope == AcademicRemovalScope.term) term,
      for (final record in scoped)
        if (scope == AcademicRemovalScope.term ||
            timetableKinds.contains(record.data.kind))
          record,
    ]..sort((a, b) => a.id.compareTo(b.id));
    final courseIds = snapshot.records.values
        .where(
          (record) => record.termId == termId && record.data is CourseDetails,
        )
        .map((record) => record.id)
        .toList();
    final linked = courseIds.isEmpty
        ? <ItemRow>[]
        : await (database.select(database.localItems)
                ..where((row) => row.courseId.isIn(courseIds))
                ..orderBy([(row) => OrderingTerm.asc(row.id)]))
              .get();
    return AcademicRemoval._(term, scope, records, linked);
  }

  Future<void> applyRemoval(AcademicRemoval expected, DateTime now) =>
      database.transaction(() async {
        final snapshot = await read();
        final termId = expected.term.id;
        final live = await _removal(snapshot, termId, expected.scope);
        if (live._version != expected._version) {
          throw const FormatException('删除范围已变化，请重新确认。');
        }
        for (final record in live._records) {
          await _tombstone(record);
        }
        for (final item in live._items) {
          await (database.update(
            database.localItems,
          )..where((row) => row.id.equals(item.id))).write(
            LocalItemsCompanion(
              courseId: const Value(null),
              updatedAtUtcMs: Value(
                max(now.millisecondsSinceEpoch, item.updatedAtUtcMs + 1),
              ),
              revision: Value(item.revision + 1),
            ),
          );
        }
        final current = snapshot.preferences;
        final replaceBrowsing =
            AcademicContext(snapshot, now).browsing?.id == termId;
        final clearConfirmed =
            AcademicContext(snapshot, now).active?.id == termId ||
            (live.scope == AcademicRemovalScope.term &&
                current.confirmedTermId == termId);
        if (!replaceBrowsing && !clearConfirmed) return;
        final alternatives = AcademicSnapshot(
          snapshot.records.values.where((record) => record.id != termId),
        );
        final activeFallback = AcademicContext(alternatives, now).active;
        final fallback =
            activeFallback ??
            AcademicContext(alternatives, now).browsing ??
            alternatives.read<AcademicTerm>(demoTermId);
        await _save(
          await read(),
          AcademicPreferences(
            browsingTermId: replaceBrowsing
                ? fallback?.id
                : current.browsingTermId,
            confirmedTermId: clearConfirmed
                ? activeFallback?.id
                : current.confirmedTermId,
            calendarView: current.calendarView,
            timelineDensity: current.timelineDensity,
            referenceCampus: current.referenceCampus,
            defaultCourseCampus: current.defaultCourseCampus,
            friendshipSummer: current.friendshipSummer,
            referenceTimetables: current.referenceTimetables,
            defaultTimetables: current.defaultTimetables,
            calendarFilters: current.calendarFilters,
            campuses: current.campuses,
          ),
          previous: snapshot.of<AcademicPreferences>().firstOrNull,
        );
      });

  /// Accepts a validated, term-scoped snapshot through the future importer
  /// boundary. Partial refreshes never interpret absence as deletion.
  Future<AcademicRecord<AcademicTerm>> saveOfficialTerm({
    required int startYear,
    required String sourceId,
    required AcademicTerm term,
  }) => database.transaction(() async {
    var snapshot = await read();
    final previous = snapshot
        .of<AcademicTerm>()
        .where(
          (entry) =>
              entry.source == ItemSource.official && entry.sourceId == sourceId,
        )
        .firstOrNull;
    final year =
        snapshot
            .of<AcademicYear>()
            .where(
              (entry) =>
                  !isDemoRecord(entry.id) && entry.data.startYear == startYear,
            )
            .firstOrNull ??
        await _save(snapshot, AcademicYear(startYear));
    if (previous != null &&
        previous.parentId == year.id &&
        jsonEncode(previous.data.toJson()) == jsonEncode(term.toJson())) {
      return previous;
    }
    snapshot = await read();
    return _save(
      snapshot,
      term,
      parentId: year.id,
      previous: previous,
      officialSourceId: sourceId,
    );
  });

  Future<void> deletePredictionPlan(AcademicRecord<PredictionPlan> previous) =>
      database.transaction(() async {
        final record = (await read()).read<PredictionPlan>(previous.id);
        if (record == null || record.revision != previous.revision) {
          throw const FormatException('方案已变更，请重新打开。');
        }
        await _tombstone(record);
      });

  Future<void> saveImportedGrades(
    Iterable<ImportedGradeSheet> sheets,
    double? gpa, {
    bool partial = false,
    DateTime? observedAt,
  }) => database.transaction(() async {
    final now = observedAt ?? DateTime.now();
    var snapshot = await read();
    for (final sheet in sheets) {
      final previous = snapshot
          .of<ImportedGradeSheet>()
          .where(
            (record) =>
                record.source == ItemSource.official &&
                record.data.termKey == sheet.termKey,
          )
          .firstOrNull;
      await _save(
        snapshot,
        sheet,
        previous: previous,
        officialSourceId: 'jwxt:grades:${sheet.termKey}',
      );
      if (previous != null && database.schemaVersion >= 9) {
        final notices = gradeNotices(
          previous.data,
          sheet,
          now,
          partial: partial,
        );
        if (notices.isNotEmpty) {
          await NoticeRepository(database).merge(notices, now);
        }
      }
      snapshot = await read();
    }
    if (gpa != null) {
      final previous = snapshot
          .of<ImportedOfficialGpa>()
          .where(
            (record) =>
                record.source == ItemSource.official &&
                record.sourceId == 'jwxt:overall-gpa',
          )
          .firstOrNull;
      if (gpa != previous?.data.value) {
        await _save(
          snapshot,
          ImportedOfficialGpa(gpa),
          previous: previous,
          officialSourceId: 'jwxt:overall-gpa',
        );
      }
    }
  });

  Future<void> refreshOfficial(
    String termId,
    Iterable<OfficialCourse> input, {
    required bool complete,
    Set<String> verifiedDeletionIds = const {},
    String? sourcePrefix,
  }) => database.transaction(() async {
    var snapshot = await read();
    if (isDemoRecord(termId) || snapshot.read<AcademicTerm>(termId) == null) {
      throw const FormatException('官方数据必须对应已有学期。');
    }
    final old = {
      for (final record in snapshot.records.values)
        if (record.termId == termId &&
            record.source == ItemSource.official &&
            (record.data is CourseDetails || record.data is CoursePattern) &&
            (sourcePrefix == null ||
                record.sourceId?.startsWith(sourcePrefix) == true))
          (record.data.kind, record.sourceId): record,
    };
    final seen = <(AcademicKind, String)>{};

    Future<AcademicRecord<T>> refresh<T extends AcademicData>(
      String sourceId,
      T data, {
      String? parentId,
    }) async {
      final key = (data.kind, sourceId);
      if (sourceId.trim().isEmpty ||
          (sourcePrefix != null && !sourceId.startsWith(sourcePrefix)) ||
          !seen.add(key)) {
        throw const FormatException('官方来源标识缺失或重复。');
      }
      final stored = old[key];
      if (stored != null &&
          (stored.deletedAt == null && stored.parentId == parentId) &&
          jsonEncode(stored.data.toJson()) == jsonEncode(data.toJson())) {
        return stored.withData(data);
      }
      final saved = await _save(
        snapshot,
        data,
        termId: termId,
        parentId: parentId,
        previous: stored?.withData(stored.data as T),
        officialSourceId: sourceId,
      );
      snapshot = AcademicSnapshot([...snapshot.records.values, saved]);
      return saved;
    }

    for (final entry in input) {
      final course = await refresh(entry.sourceId, entry.details);
      for (final slot in entry.patterns) {
        await refresh(slot.sourceId, slot.pattern, parentId: course.id);
      }
    }
    if (!complete || verifiedDeletionIds.isEmpty || sourcePrefix == null) {
      return;
    }
    final linkedCourses = (await database.select(database.localItems).get())
        .map((row) => row.courseId)
        .nonNulls
        .toSet();
    bool protectsCourse(String id) =>
        linkedCourses.contains(id) ||
        snapshot.of<CourseOverlay>(parentId: id).isNotEmpty;
    bool protected(AcademicRecord entry) =>
        (entry.data is CourseDetails && protectsCourse(entry.id)) ||
        (entry.parentId != null && protectsCourse(entry.parentId!)) ||
        snapshot.of<CourseAdjustment>(parentId: entry.id).isNotEmpty;
    final deletable = {
      for (final entry in old.entries)
        if (entry.value.deletedAt == null &&
            !seen.contains(entry.key) &&
            verifiedDeletionIds.contains(entry.value.id) &&
            !protected(entry.value))
          entry.value.id,
    };
    for (final entry in old.values.where(
      (entry) => deletable.contains(entry.id),
    )) {
      if (entry.data is CourseDetails &&
          snapshot
              .of<CoursePattern>(parentId: entry.id)
              .any((pattern) => !deletable.contains(pattern.id))) {
        continue;
      }
      await _tombstone(entry);
    }
  });

  Future<AcademicRecord<T>> _save<T extends AcademicData>(
    AcademicSnapshot snapshot,
    T data, {
    String? termId,
    String? parentId,
    AcademicRecord<T>? previous,
    String? officialSourceId,
  }) async {
    final original = snapshot.records[previous?.id];
    if (previous != null &&
        (original == null ||
            original.revision != previous.revision ||
            original.data.kind != data.kind ||
            original.termId != termId ||
            (data is! AcademicTerm &&
                officialSourceId == null &&
                original.parentId != parentId) ||
            (original.source == ItemSource.official &&
                officialSourceId == null) ||
            (original.deletedAt != null && officialSourceId == null))) {
      throw const FormatException('记录已变更或需要使用个人修正。');
    }
    if (previous == null && isDemoRecord(termId) && !isDemoRecord(parentId)) {
      throw const FormatException('请在正式学期新建自己的记录。');
    }
    _validate(snapshot, data, termId, parentId, previous?.id, officialSourceId);
    final now = snapshot.records.values.fold(
      DateTime.now().millisecondsSinceEpoch,
      (stamp, entry) => max(stamp, entry.updatedAt + 1),
    );
    final record = AcademicRecord<T>(
      id: previous?.id ?? (isDemoRecord(parentId) ? demoPrefix : '') + _newId(),
      data: data,
      termId: termId,
      parentId: parentId,
      source: officialSourceId != null
          ? ItemSource.official
          : ItemSource.manual,
      sourceId: officialSourceId,
      createdAt: original?.createdAt ?? now,
      updatedAt: now,
      revision: (original?.revision ?? 0) + 1,
    );
    final row = AcademicRow(
      id: record.id,
      termId: termId,
      parentId: parentId,
      kind: data.kind,
      source: record.source,
      sourceId: record.sourceId,
      payload: jsonEncode(data.toJson()),
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      revision: record.revision,
    );
    if (original == null) {
      await database.into(database.academicRecords).insert(row);
    } else {
      await database.update(database.academicRecords).replace(row);
    }
    return record;
  }

  Future<void> _tombstone(AcademicRecord record) async {
    final stamp = max(DateTime.now().millisecondsSinceEpoch, record.updatedAt);
    await (database.update(
      database.academicRecords,
    )..where((row) => row.id.equals(record.id))).write(
      AcademicRecordsCompanion(
        deletedAt: Value(stamp),
        updatedAt: Value(stamp),
        revision: Value(record.revision + 1),
      ),
    );
  }

  AcademicSnapshot _snapshot(List<AcademicRow> entries) => AcademicSnapshot(
    entries.map(
      (row) => AcademicRecord(
        id: row.id,
        termId: row.termId,
        parentId: row.parentId,
        source: row.source,
        sourceId: row.sourceId,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        revision: row.revision,
        deletedAt: row.deletedAt,
        data: AcademicData.fromJson(
          row.kind,
          jsonDecode(row.payload) as Map<String, dynamic>,
        ),
      ),
    ),
  );

  String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

void _validate(
  AcademicSnapshot snapshot,
  AcademicData data,
  String? termId,
  String? parentId,
  String? id,
  String? officialSourceId,
) {
  final term = snapshot.read<AcademicTerm>(termId)?.data;
  final personalMark =
      termId == null &&
      data is CalendarMark &&
      const {
        CalendarMarkKind.festival,
        CalendarMarkKind.birthday,
        CalendarMarkKind.anniversary,
      }.contains(data.type);
  if (!personalMark &&
      data is! AcademicYear &&
      data is! AcademicTerm &&
      data is! AcademicPreferences &&
      data is! ImportedGradeSheet &&
      data is! ImportedOfficialGpa &&
      data is! PredictionPlan &&
      term == null) {
    throw const FormatException('请先选择有效学期。');
  }
  bool sameTerm(AcademicRecord? record) =>
      record != null && record.termId == termId;
  switch (data) {
    case AcademicYear(:final startYear):
      if (startYear < 1900 || startYear > 2199) {
        throw const FormatException('学年起始年份有误。');
      }
    case AcademicTerm(
      :final dates,
      :final firstWeek,
      :final weekCount,
      :final season,
    ):
      if (snapshot.read<AcademicYear>(parentId) == null ||
          (officialSourceId == null
              ? !dates.contains(firstWeek)
              : firstWeek.isAfter(dates.first) ||
                    shiftDay(firstWeek, 6).isBefore(dates.first)) ||
          weekCount < 1 ||
          weekCount > 60 ||
          !dates.contains(shiftDay(firstWeek, (weekCount - 1) * 7))) {
        throw const FormatException('首教学周及周数须落在学期日期内。');
      }
      if (snapshot
          .of<AcademicTerm>(parentId: parentId)
          .any(
            (entry) =>
                entry.id != id &&
                entry.data.season == season &&
                (entry.source == ItemSource.official) ==
                    (officialSourceId != null),
          )) {
        throw const FormatException('该学年已存在同季学期。');
      }
    case ImportedGradeSheet(:final termKey):
      if (officialSourceId == null || termId != null || termKey.length > 40) {
        throw const FormatException('成绩必须来自已识别的学期来源。');
      }
    case PredictionPlan(:final name, :final courses):
      final keys = <String>{};
      if (termId != null ||
          parentId != null ||
          officialSourceId != null ||
          name.trim().isEmpty ||
          name.length > 80 ||
          courses.any(
            (c) =>
                c.name.trim().isEmpty ||
                c.name.length > 160 ||
                c.grade.length > 20 ||
                c.id.isEmpty ||
                c.id.length > 80 ||
                !keys.add(c.courseRecordId ?? c.id) ||
                (c.credits != null &&
                    (!c.credits!.isFinite || c.credits! <= 0)),
          )) {
        throw const FormatException('方案名称、课程身份或学分无效。');
      }
    case ImportedOfficialGpa(:final value):
      if (officialSourceId == null ||
          termId != null ||
          !value.isFinite ||
          value < 0 ||
          value > 5) {
        throw const FormatException('无法确认官方总绩点。');
      }
    case CalendarMark(:final name, :final dates, :final repeatsYearly):
      if (name.trim().isEmpty) throw const FormatException('请填写日期标记名称。');
      if (repeatsYearly && (!personalMark || dates.first != dates.last)) {
        throw const FormatException('每年重复仅适用于单日个人纪念日。');
      }
    case SchoolRule(:final type, :final date, :final target):
      if (!term!.dates.contains(date) ||
          (type == SchoolRuleKind.cancel) != (target == null) ||
          target == date) {
        throw const FormatException('原日期须在学期内，调课或补课需选择不同日期。');
      }
      if (snapshot
          .of<SchoolRule>(termId: termId)
          .any((rule) => rule.id != id && rule.data.date == date)) {
        throw const FormatException('该日期已有学校规则，请编辑原规则。');
      }
    case CampusBells(:final campus, :final dates, :final periods):
      if (campus.trim().isEmpty ||
          !term!.dates.overlaps(dates) ||
          periods.isEmpty) {
        throw const FormatException('请填写校区、生效日期和至少一节作息。');
      }
      LessonTime? prior;
      for (final number in periods.keys.toList()..sort()) {
        final period = periods[number]!;
        if (number <= 0 ||
            period.kind != LessonTimeKind.clock ||
            !period.isValid ||
            (prior != null && prior.last! > period.first!)) {
          throw const FormatException('节次须为正整数，各时段应顺序排列且不重叠。');
        }
        prior = period;
      }
    case CourseDetails():
      _validateDetails(data);
    case CourseOverlay(:final details, :final fields, :final baseRevision):
      final course = snapshot.read<CourseDetails>(parentId);
      if (!sameTerm(course) ||
          baseRevision != course!.revision ||
          !details.toJson().keys.toSet().containsAll(fields)) {
        throw const FormatException('课程原始资料已变更，请重新打开。');
      }
      if (snapshot
          .of<CourseOverlay>(parentId: parentId)
          .any((record) => record.id != id)) {
        throw const FormatException('已有课程修正，请重新打开。');
      }
      _validateDetails(details);
    case CoursePattern(
      :final singleDate,
      :final weekday,
      :final weeks,
      :final time,
    ):
      if (!sameTerm(snapshot.read<CourseDetails>(parentId)) || !time.isValid) {
        throw const FormatException('课程或上课时间有误。');
      }
      if (singleDate != null) {
        if (weekday != null ||
            weeks != null ||
            !term!.dates.contains(singleDate)) {
          throw const FormatException('单次课日期须在学期内。');
        }
      } else if (weekday == null ||
          weekday < 1 ||
          weekday > 7 ||
          weeks == null ||
          weeks.first < 1 ||
          weeks.last < weeks.first ||
          weeks.last > term!.weekCount ||
          weeks.include.any(
            (week) => week < weeks.first || week > weeks.last,
          ) ||
          data.dates(term).isEmpty) {
        throw const FormatException('请选择有效星期和至少一个教学周。');
      }
    case CourseAdjustment(
      :final scope,
      :final target,
      :final weekday,
      :final time,
      :final type,
    ):
      final pattern = snapshot.read<CoursePattern>(parentId);
      if (!sameTerm(pattern) ||
          data.baseRevision != pattern!.revision ||
          data.baseCourseId != pattern.parentId ||
          !(time?.isValid ?? true)) {
        throw const FormatException('原安排已变更，或修改时刻有误。');
      }
      if (weekday != null &&
              (weekday < 1 || weekday > 7 || scope.kind == ScopeKind.single) ||
          (target != null && scope.kind != ScopeKind.single) ||
          (type == AdjustmentKind.makeup &&
              (scope.kind == ScopeKind.single
                  ? target == null || (target == scope.date && time == null)
                  : weekday == null)) ||
          (scope.kind == ScopeKind.weeks &&
              (scope.weeks.isEmpty ||
                  scope.weeks.any(
                    (week) => week < 1 || week > term!.weekCount,
                  ))) ||
          ({ScopeKind.single, ScopeKind.onward}.contains(scope.kind) &&
              scope.date == null)) {
        throw const FormatException('修正作用范围或补课日期有误。');
      }
      final extras = {
        for (final rule in snapshot.of<SchoolRule>(termId: termId))
          if (rule.data.type == SchoolRuleKind.makeup) rule.data.date: rule.id,
      };
      if (!pattern.data
          .dates(term!)
          .any(
            (day) =>
                scope.matches(
                  day,
                  term.weekOf(day),
                  lessonKey(pattern.id, day),
                ) ||
                (extras.containsKey(day) &&
                    scope.matches(
                      day,
                      term.weekOf(day),
                      lessonKey(pattern.id, day, extras[day]),
                    )),
          )) {
        throw const FormatException('所选日期或周次没有匹配的原安排。');
      }
    case InputHistoryRecord():
      throw const FormatException('请使用录入历史维护记录。');
    case AcademicPreferences():
      break;
  }
}

void _validateDetails(CourseDetails details) {
  final credits = details.credits;
  if (details.name.trim().isEmpty ||
      (credits != null && (!credits.isFinite || credits < 0))) {
    throw const FormatException('请填写课程名称及有效学分。');
  }
}
