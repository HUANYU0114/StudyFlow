import 'demo_identity.dart';
import 'item_timing.dart';
import 'input_history.dart';
import 'local_item.dart';
import 'jwxt/src/core/text.dart';
import 'learning/prediction_plan.dart';

enum TermSeason { autumn, spring, summer }

enum WeekParity { all, odd, even }

enum CalendarMarkKind {
  winterBreak,
  summerBreak,
  examWeek,
  important,
  festival,
  anniversary,
  birthday,
}

enum SchoolRuleKind { cancel, move, makeup }

enum AdjustmentKind { change, cancel, makeup, restore }

enum ScopeKind { single, weeks, onward, all }

enum AcademicKind {
  year,
  term,
  mark,
  schoolRule,
  bells,
  course,
  courseOverlay,
  pattern,
  adjustment,
  preferences,
  inputHistory,
  gradeSheet,
  officialGpa,
  predictionPlan,
}

DateTime academicDay(String text) {
  if (!LocalItem.isCivilDate(text)) throw const FormatException('请选择有效日期。');
  return parseCivilDay(text);
}

class DayRange {
  DayRange(this.first, this.last) {
    if (first != civilDay(first) ||
        last != civilDay(last) ||
        last.isBefore(first)) {
      throw const FormatException('起止日期有误。');
    }
  }

  final DateTime first;
  final DateTime last;

  bool contains(DateTime day) => !day.isBefore(first) && !day.isAfter(last);
  bool overlaps(DayRange other) =>
      contains(other.first) || other.contains(first);
  Iterable<DateTime> get days sync* {
    for (var day = first; contains(day); day = shiftDay(day, 1)) {
      yield day;
    }
  }
}

sealed class AcademicData {
  const AcademicData();

  AcademicKind get kind;
  Map<String, Object?> toJson();

  static AcademicData fromJson(AcademicKind kind, Map<String, dynamic> json) =>
      switch (kind) {
        AcademicKind.year => AcademicYear(json['startYear'] as int),
        AcademicKind.term => AcademicTerm(
          season: TermSeason.values.byName(json['season'] as String),
          dates: _range(json),
          firstWeek: _day(json, 'firstWeek'),
          weekCount: json['weekCount'] as int,
        ),
        AcademicKind.mark => CalendarMark(
          CalendarMarkKind.values.byName(json['type'] as String),
          json['name'] as String,
          _range(json),
          repeatsYearly: json['repeatsYearly'] == true,
        ),
        AcademicKind.schoolRule => SchoolRule(
          SchoolRuleKind.values.byName(json['type'] as String),
          _day(json, 'date'),
          target: _optionalDay(json, 'target'),
          note: json['note'] as String?,
        ),
        AcademicKind.bells => CampusBells(
          campus: json['campus'] as String,
          dates: _range(json),
          periods: {
            for (final entry in (json['periods'] as Map).entries)
              int.parse(entry.key as String): LessonTime.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              ),
          },
        ),
        AcademicKind.course => CourseDetails.fromJson(json),
        AcademicKind.courseOverlay => CourseOverlay(
          CourseDetails.fromJson(_nested(json, 'details')),
          hidden: json['hidden'] as bool,
          fields: (json['fields'] as List).cast<String>().toSet(),
          baseRevision: json['baseRevision'] as int,
        ),
        AcademicKind.pattern => CoursePattern(
          singleDate: _optionalDay(json, 'date'),
          weekday: json['weekday'] as int?,
          weeks: json['weeks'] == null
              ? null
              : TeachingWeeks.fromJson(_nested(json, 'weeks')),
          time: LessonTime.fromJson(_nested(json, 'time')),
          campus: json['campus'] as String?,
          location: json['location'] as String?,
          teacher: json['teacher'] as String?,
          notes: json['notes'] as String?,
          rawCourseCode: json['rawCourseCode'] as String?,
          lessonCode: json['lessonCode'] as String?,
          officialRoom: json['officialRoom'] as String?,
          officialBuilding: json['officialBuilding'] as String?,
        ),
        AcademicKind.adjustment => CourseAdjustment(
          type: AdjustmentKind.values.byName(json['type'] as String),
          scope: AdjustmentScope.fromJson(_nested(json, 'scope')),
          baseRevision: json['baseRevision'] as int,
          baseCourseId: json['baseCourseId'] as String,
          target: _optionalDay(json, 'target'),
          weekday: json['weekday'] as int?,
          name: json['name'] as String?,
          campus: json['campus'] as String?,
          location: json['location'] as String?,
          teacher: json['teacher'] as String?,
          time: json['time'] == null
              ? null
              : LessonTime.fromJson(_nested(json, 'time')),
        ),
        AcademicKind.gradeSheet => ImportedGradeSheet(
          json['termKey'] as String,
          (json['rows'] as List).map(
            (row) => Map<String, Object?>.from(row as Map),
          ),
          termLabel: json['termLabel'] as String?,
        ),
        AcademicKind.predictionPlan => PredictionPlan(
          json['name'] as String,
          (json['courses'] as List).cast<Map>().map(PredictionCourse.fromJson),
        ),
        AcademicKind.officialGpa => ImportedOfficialGpa(
          (json['value'] as num).toDouble(),
        ),
        AcademicKind.inputHistory => InputHistoryRecord(
          InputHistory.fromJson(json),
        ),
        AcademicKind.preferences => AcademicPreferences(
          browsingTermId: json['browsingTermId'] as String?,
          confirmedTermId: json['confirmedTermId'] as String?,
          calendarView: json['calendarView'] == 'day'
              ? 'week'
              : json['calendarView'] as String?,
          timelineDensity: json['timelineDensity'] as int?,
          referenceCampus: json['referenceCampus'] as String?,
          defaultCourseCampus: json['defaultCourseCampus'] as String?,
          friendshipSummer: json['friendshipSummer'] == true,
          referenceTimetables: Map<String, String>.from(
            (json['referenceTimetables'] as Map?) ?? const {},
          ),
          defaultTimetables: Map<String, String>.from(
            (json['defaultTimetables'] as Map?) ?? const {},
          ),
          calendarFilters: (json['calendarFilters'] as List?)?.cast<String>(),
          campuses: Map<String, String>.from(
            json['campuses'] as Map? ?? const {},
          ),
        ),
      };
}

class ImportedGradeSheet extends AcademicData {
  ImportedGradeSheet(
    this.termKey,
    Iterable<Map<String, Object?>> rows, {
    this.termLabel,
  }) : rows = List.unmodifiable(
         rows.map((row) => Map<String, Object?>.unmodifiable(row)),
       );

  final String termKey;
  final String? termLabel;
  final List<Map<String, Object?>> rows;

  @override
  AcademicKind get kind => AcademicKind.gradeSheet;

  @override
  Map<String, Object?> toJson() => {
    'termKey': termKey,
    'rows': rows,
    if (termLabel != null) 'termLabel': termLabel,
  };
}

class PredictionPlan extends AcademicData {
  PredictionPlan(this.name, Iterable<PredictionCourse> courses)
    : courses = List.unmodifiable(courses);
  final String name;
  final List<PredictionCourse> courses;
  @override
  AcademicKind get kind => AcademicKind.predictionPlan;
  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'courses': courses.map((course) => course.toJson()).toList(),
  };
}

class ImportedOfficialGpa extends AcademicData {
  const ImportedOfficialGpa(this.value);

  final double value;

  @override
  AcademicKind get kind => AcademicKind.officialGpa;

  @override
  Map<String, Object?> toJson() => {'value': value};
}

Map<String, dynamic> _nested(Map<String, dynamic> json, String key) =>
    Map<String, dynamic>.from(json[key] as Map);
DateTime _day(Map<String, dynamic> json, String key) =>
    academicDay(json[key] as String);
DateTime? _optionalDay(Map<String, dynamic> json, String key) =>
    json[key] == null ? null : _day(json, key);
DayRange _range(Map<String, dynamic> json) =>
    DayRange(_day(json, 'first'), _day(json, 'last'));
Map<String, Object?> _dateFields(DayRange range) => {
  'first': civilKey(range.first),
  'last': civilKey(range.last),
};

class AcademicYear extends AcademicData {
  const AcademicYear(this.startYear);
  final int startYear;
  String get label => '$startYear–${startYear + 1}学年';
  @override
  AcademicKind get kind => AcademicKind.year;
  @override
  Map<String, Object?> toJson() => {'startYear': startYear};
}

class AcademicTerm extends AcademicData {
  const AcademicTerm({
    required this.season,
    required this.dates,
    required this.firstWeek,
    required this.weekCount,
  });
  final TermSeason season;
  final DayRange dates;
  final DateTime firstWeek;
  final int weekCount;

  int? weekOf(DateTime day) {
    final days = day.difference(firstWeek).inDays;
    if (days < 0 || !dates.contains(day)) return null;
    final result = days ~/ 7 + 1;
    return result <= weekCount ? result : null;
  }

  DateTime dateOf(int week, int weekday) => shiftDay(
    firstWeek,
    (week - 1) * 7 + (weekday - firstWeek.weekday + 7) % 7,
  );

  @override
  AcademicKind get kind => AcademicKind.term;
  @override
  Map<String, Object?> toJson() => {
    'season': season.name,
    ..._dateFields(dates),
    'firstWeek': civilKey(firstWeek),
    'weekCount': weekCount,
  };
}

class CalendarMark extends AcademicData {
  const CalendarMark(
    this.type,
    this.name,
    this.dates, {
    this.repeatsYearly = false,
  });

  final bool repeatsYearly;

  bool occursOn(DateTime day) => repeatsYearly
      ? !day.isBefore(dates.first) &&
            day.month == dates.first.month &&
            day.day == dates.first.day
      : dates.contains(day);
  final CalendarMarkKind type;
  final String name;
  final DayRange dates;
  @override
  AcademicKind get kind => AcademicKind.mark;
  @override
  Map<String, Object?> toJson() => {
    'type': type.name,
    'name': name,
    if (repeatsYearly) 'repeatsYearly': true,
    ..._dateFields(dates),
  };
}

class SchoolRule extends AcademicData {
  const SchoolRule(this.type, this.date, {this.target, this.note});
  final SchoolRuleKind type;
  final DateTime date;
  final DateTime? target;
  final String? note;
  @override
  AcademicKind get kind => AcademicKind.schoolRule;
  @override
  Map<String, Object?> toJson() => {
    'type': type.name,
    'date': civilKey(date),
    if (target case final day?) 'target': civilKey(day),
    'note': note,
  };
}

enum LessonTimeKind { unknown, periods, clock }

class LessonTime {
  const LessonTime.unknown()
    : kind = LessonTimeKind.unknown,
      first = null,
      last = null;
  const LessonTime.periods(int start, int end)
    : kind = LessonTimeKind.periods,
      first = start,
      last = end;
  const LessonTime.clock(int start, int end)
    : kind = LessonTimeKind.clock,
      first = start,
      last = end;
  const LessonTime._(this.kind, this.first, this.last);
  final LessonTimeKind kind;
  final int? first;
  final int? last;

  bool get isValid => switch (kind) {
    LessonTimeKind.unknown => first == null && last == null,
    LessonTimeKind.periods => first! > 0 && last! >= first! && last! <= 99,
    LessonTimeKind.clock => first! >= 0 && last! > first! && last! <= 1440,
  };

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'first': first,
    'last': last,
  };
  static LessonTime fromJson(Map<String, dynamic> json) => LessonTime._(
    LessonTimeKind.values.byName(json['kind'] as String),
    json['first'] as int?,
    json['last'] as int?,
  );
}

class CampusBells extends AcademicData {
  CampusBells({
    required this.campus,
    required this.dates,
    required Map<int, LessonTime> periods,
  }) : periods = Map.unmodifiable(periods);

  final String campus;
  final DayRange dates;
  final Map<int, LessonTime> periods;

  LessonTime? clockForPeriods(LessonTime time) {
    if (time.kind != LessonTimeKind.periods || !time.isValid) return null;
    final first = time.first!;
    final last = time.last!;
    for (var number = first; number <= last; number++) {
      if (!periods.containsKey(number)) return null;
    }
    final start = periods[first]?.first;
    final end = periods[last]?.last;
    return start == null || end == null ? null : LessonTime.clock(start, end);
  }

  @override
  AcademicKind get kind => AcademicKind.bells;
  @override
  Map<String, Object?> toJson() => {
    'campus': campus,
    ..._dateFields(dates),
    'periods': {
      for (final key in periods.keys.toList()..sort())
        '$key': periods[key]!.toJson(),
    },
  };
}

AcademicRecord<AcademicTerm>? examAcademicTerm(
  AcademicSnapshot snapshot,
  DateTime date, {
  String? officialTermId,
}) {
  final terms = snapshot.of<AcademicTerm>().where(
    (term) => !isDemoRecord(term.id),
  );
  if (officialTermId != null) {
    final official = terms.where(
      (term) => term.sourceId == 'jwxt:term:$officialTermId',
    );
    if (official.isNotEmpty) return official.singleOrNull;
  }
  final candidates = terms
      .where((term) => term.data.dates.contains(date))
      .toList();
  final official = candidates.where(
    (term) => term.source == ItemSource.official,
  );
  return official.isEmpty ? candidates.singleOrNull : official.singleOrNull;
}

class CourseDetails extends AcademicData {
  const CourseDetails({
    required this.name,
    this.code,
    this.teacher,
    this.credits,
    this.campus,
    this.location,
    this.color,
    this.notes,
    this.online = false,
    this.officialInfo = const {},
  });
  final String name;
  final Map<String, String> officialInfo;

  String? get officialCodeKey {
    final raw = nullIfBlank(code);
    return officialInfo['verifiedCode'] ??
        (raw == null ? null : officialCourseCode(raw));
  }

  final String? code;
  final String? teacher;
  final double? credits;
  final String? campus;
  final String? location;
  final int? color;
  final String? notes;

  @override
  AcademicKind get kind => AcademicKind.course;

  final bool online;
  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'code': code,
    'teacher': teacher,
    'credits': credits,
    'campus': campus,
    'location': location,
    'color': color,
    'notes': notes,
    if (online) 'online': true,
    if (officialInfo.isNotEmpty) 'officialInfo': officialInfo,
  };

  static CourseDetails fromJson(Map<String, dynamic> json) => CourseDetails(
    name: json['name'] as String,
    code: json['code'] as String?,
    teacher: json['teacher'] as String?,
    credits: (json['credits'] as num?)?.toDouble(),
    campus: json['campus'] as String?,
    location: json['location'] as String?,
    color: json['color'] as int?,
    notes: json['notes'] as String?,
    online: json['online'] == true,
    officialInfo: Map.unmodifiable(
      Map<String, String>.from(json['officialInfo'] as Map? ?? const {}),
    ),
  );
}

class CourseOverlay extends AcademicData {
  CourseOverlay(
    this.details, {
    required this.baseRevision,
    Set<String> fields = const {},
    this.hidden = false,
  }) : fields = Set.unmodifiable(fields);
  final CourseDetails details;
  final bool hidden;
  final Set<String> fields;
  final int baseRevision;

  CourseDetails apply(CourseDetails base) {
    final patch = details.toJson();
    return CourseDetails.fromJson({
      ...base.toJson(),
      for (final field in fields) field: patch[field],
    });
  }

  @override
  AcademicKind get kind => AcademicKind.courseOverlay;
  @override
  Map<String, Object?> toJson() => {
    'details': details.toJson(),
    'hidden': hidden,
    'fields': fields.toList()..sort(),
    'baseRevision': baseRevision,
  };
}

class TeachingWeeks {
  TeachingWeeks(
    this.first,
    this.last, {
    Set<int> include = const {},
    this.parity = WeekParity.all,
  }) : include = Set.unmodifiable(include);

  final int first;
  final int last;
  final Set<int> include;
  final WeekParity parity;
  bool contains(int week) =>
      week >= first &&
      week <= last &&
      (include.isEmpty || include.contains(week)) &&
      switch (parity) {
        WeekParity.all => true,
        WeekParity.odd => week.isOdd,
        WeekParity.even => week.isEven,
      };

  Map<String, Object?> toJson() => {
    'first': first,
    'last': last,
    'include': include.toList()..sort(),
    'parity': parity.name,
  };

  static TeachingWeeks fromJson(Map<String, dynamic> json) => TeachingWeeks(
    json['first'] as int,
    json['last'] as int,
    include: (json['include'] as List).cast<int>().toSet(),
    parity: WeekParity.values.byName(json['parity'] as String),
  );
}

class CoursePattern extends AcademicData {
  const CoursePattern({
    this.singleDate,
    this.weekday,
    this.weeks,
    this.time = const LessonTime.unknown(),
    this.campus,
    this.location,
    this.teacher,
    this.notes,
    this.rawCourseCode,
    this.lessonCode,
    this.officialRoom,
    this.officialBuilding,
  });
  final String? officialRoom;
  final String? officialBuilding;
  final String? rawCourseCode;
  final String? lessonCode;
  final DateTime? singleDate;
  final int? weekday;
  final TeachingWeeks? weeks;
  final LessonTime time;
  final String? campus;
  final String? location;
  final String? teacher;
  final String? notes;

  Iterable<DateTime> dates(AcademicTerm term) sync* {
    if (singleDate case final date?) {
      if (term.dates.contains(date)) yield date;
      return;
    }
    for (var week = 1; week <= term.weekCount; week++) {
      if (!weeks!.contains(week)) continue;
      final date = term.dateOf(week, weekday!);
      if (term.dates.contains(date)) yield date;
    }
  }

  @override
  AcademicKind get kind => AcademicKind.pattern;
  @override
  Map<String, Object?> toJson() => {
    if (singleDate case final date?) 'date': civilKey(date),
    'weekday': weekday,
    'weeks': weeks?.toJson(),
    'time': time.toJson(),
    'campus': campus,
    'location': location,
    if (teacher != null) 'teacher': teacher,
    if (notes != null) 'notes': notes,
    if (rawCourseCode != null) 'rawCourseCode': rawCourseCode,
    if (lessonCode != null) 'lessonCode': lessonCode,
    if (officialRoom != null) 'officialRoom': officialRoom,
    if (officialBuilding != null) 'officialBuilding': officialBuilding,
  };
}

class AdjustmentScope {
  AdjustmentScope(
    this.kind, {
    this.date,
    Set<int> weeks = const {},
    this.instanceKey,
  }) : weeks = Set.unmodifiable(weeks);

  final ScopeKind kind;
  final DateTime? date;
  final Set<int> weeks;
  final String? instanceKey;

  bool matches(DateTime origin, int? week, String key) => switch (kind) {
    ScopeKind.single =>
      date == origin && (instanceKey == null || instanceKey == key),
    ScopeKind.weeks => weeks.contains(week),
    ScopeKind.onward => !origin.isBefore(date!),
    ScopeKind.all => true,
  };

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (date case final value?) 'date': civilKey(value),
    'weeks': weeks.toList()..sort(),
    'instanceKey': instanceKey,
  };
  static AdjustmentScope fromJson(Map<String, dynamic> json) => AdjustmentScope(
    ScopeKind.values.byName(json['kind'] as String),
    date: _optionalDay(json, 'date'),
    weeks: (json['weeks'] as List).cast<int>().toSet(),
    instanceKey: json['instanceKey'] as String?,
  );
}

class CourseAdjustment extends AcademicData {
  const CourseAdjustment({
    required this.type,
    required this.scope,
    required this.baseRevision,
    required this.baseCourseId,
    this.target,
    this.weekday,
    this.name,
    this.campus,
    this.location,
    this.teacher,
    this.time,
  });
  final AdjustmentKind type;
  final AdjustmentScope scope;
  final int baseRevision;
  final String baseCourseId;
  final DateTime? target;
  final int? weekday;
  final String? name;
  final String? campus;
  final String? location;
  final String? teacher;
  final LessonTime? time;

  @override
  AcademicKind get kind => AcademicKind.adjustment;
  @override
  Map<String, Object?> toJson() => {
    'type': type.name,
    'scope': scope.toJson(),
    'baseRevision': baseRevision,
    'baseCourseId': baseCourseId,
    if (target case final date?) 'target': civilKey(date),
    'weekday': weekday,
    'name': name,
    'campus': campus,
    'location': location,
    if (teacher != null) 'teacher': teacher,
    'time': time?.toJson(),
  };
}

class InputHistoryRecord extends AcademicData {
  const InputHistoryRecord(this.history);
  final InputHistory history;

  @override
  AcademicKind get kind => AcademicKind.inputHistory;

  @override
  Map<String, Object?> toJson() => history.toJson();
}

class AcademicPreferences extends AcademicData {
  const AcademicPreferences({
    this.browsingTermId,
    this.confirmedTermId,
    this.calendarView,
    this.timelineDensity,
    this.referenceCampus,
    this.defaultCourseCampus,
    this.friendshipSummer = false,
    this.referenceTimetables = const {},
    this.defaultTimetables = const {},
    this.calendarFilters,
    this.campuses = const {},
  });
  final String? browsingTermId;
  final String? confirmedTermId;
  final String? calendarView;
  final int? timelineDensity;
  final String? referenceCampus;
  final String? defaultCourseCampus;
  final bool friendshipSummer;
  final Map<String, String> referenceTimetables;
  final Map<String, String> defaultTimetables;

  String defaultTimetable(String termId) =>
      campusKey(defaultTimetables[termId] ?? defaultCourseCampus) ??
      changAnCampus;

  final List<String>? calendarFilters;
  final Map<String, String> campuses;
  @override
  AcademicKind get kind => AcademicKind.preferences;
  @override
  Map<String, Object?> toJson() => {
    'browsingTermId': browsingTermId,
    'confirmedTermId': confirmedTermId,
    'calendarView': calendarView,
    if (timelineDensity != null) 'timelineDensity': timelineDensity,
    if (referenceCampus != null) 'referenceCampus': referenceCampus,
    if (defaultCourseCampus != null) 'defaultCourseCampus': defaultCourseCampus,
    if (friendshipSummer) 'friendshipSummer': true,
    if (referenceTimetables.isNotEmpty)
      'referenceTimetables': referenceTimetables,
    if (defaultTimetables.isNotEmpty) 'defaultTimetables': defaultTimetables,
    'calendarFilters': calendarFilters,
    'campuses': campuses,
  };
}

class AcademicRecord<T extends AcademicData> {
  const AcademicRecord({
    required this.id,
    required this.data,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    this.termId,
    this.parentId,
    this.source = ItemSource.manual,
    this.sourceId,
    this.deletedAt,
  });
  final String id;
  final String? termId;
  final String? parentId;
  final ItemSource source;
  final String? sourceId;
  final int createdAt;
  final int updatedAt;
  final int revision;
  final int? deletedAt;
  final T data;

  AcademicRecord<D> withData<D extends AcademicData>(D value) =>
      AcademicRecord<D>(
        id: id,
        termId: termId,
        parentId: parentId,
        source: source,
        sourceId: sourceId,
        createdAt: createdAt,
        updatedAt: updatedAt,
        revision: revision,
        deletedAt: deletedAt,
        data: value,
      );
}

class AcademicSnapshot {
  AcademicSnapshot(Iterable<AcademicRecord> source)
    : records = Map.unmodifiable({
        for (final record in source) record.id: record,
      });
  final Map<String, AcademicRecord> records;

  AcademicRecord<T>? read<T extends AcademicData>(
    String? id, {
    bool includeDeleted = false,
  }) {
    final value = records[id];
    if (value == null ||
        (!includeDeleted && value.deletedAt != null) ||
        value.data is! T) {
      return null;
    }
    return value.withData(value.data as T);
  }

  Iterable<AcademicRecord<T>> of<T extends AcademicData>({
    String? termId,
    String? parentId,
  }) sync* {
    for (final value in records.values) {
      if (value.deletedAt != null || value.data is! T) continue;
      if (termId != null && value.termId != termId) continue;
      if (parentId != null && value.parentId != parentId) continue;
      yield value.withData(value.data as T);
    }
  }

  AcademicPreferences get preferences =>
      of<AcademicPreferences>().firstOrNull?.data ??
      const AcademicPreferences();

  Map<String, String> get campusOptions {
    final options = <String, String>{};
    for (final record in records.values.where(
      (entry) => entry.deletedAt == null,
    )) {
      final raw = switch (record.data) {
        CampusBells(:final campus) => campus,
        CourseDetails(:final campus) ||
        CoursePattern(:final campus) ||
        CourseAdjustment(:final campus) => campus,
        CourseOverlay(:final details) => details.campus,
        _ => null,
      };
      if (raw != null && raw.trim().isNotEmpty) {
        options.putIfAbsent(
          campusKey(raw)!,
          () => raw.replaceFirst('campus:', ''),
        );
      }
    }
    return {
      changAnCampus: '长安校区',
      friendshipCampus: '友谊校区',
      ...options,
      ...preferences.campuses,
    };
  }

  String? campusLabel(String? value) =>
      campusOptions[campusKey(value)] ?? value;

  String termLabel(AcademicRecord<AcademicTerm> term) {
    if (isDemoRecord(term.id)) return '示例学期';
    final year = read<AcademicYear>(term.parentId)?.data.label ?? '';
    final season = switch (term.data.season) {
      TermSeason.autumn => '秋季',
      TermSeason.spring => '春季',
      TermSeason.summer => '夏季',
    };
    return '$year $season学期'.trim();
  }
}

const changAnCampus = 'campus:长安';
const friendshipCampus = 'campus:友谊';

/// Public NWPU teaching timetable. Friendship season is explicitly user-selected.
/// https://jiaowu.nwpu.edu.cn/?wbtreeid=1013
Map<int, LessonTime> builtInCampusPeriods(
  String campus, {
  bool friendshipSummer = false,
}) {
  final slots = switch (campus) {
    changAnCampus => const [
      (510, 555),
      (565, 610),
      (630, 675),
      (685, 730),
      (740, 785),
      (785, 830),
      (840, 885),
      (895, 940),
      (960, 1005),
      (1015, 1060),
      (1140, 1185),
      (1195, 1240),
      (1240, 1285),
    ],
    friendshipCampus => [
      (480, 530),
      (540, 590),
      (610, 660),
      (670, 720),
      (740, 785),
      (785, 830),
      if (friendshipSummer) ...const [
        (870, 920),
        (930, 980),
        (1000, 1050),
        (1060, 1110),
        (1170, 1220),
        (1230, 1280),
      ] else ...const [
        (840, 890),
        (900, 950),
        (970, 1020),
        (1030, 1080),
        (1140, 1190),
        (1200, 1250),
      ],
    ],
    _ => const <(int, int)>[],
  };
  return {
    for (final (index, (start, end)) in slots.indexed)
      index + 1: LessonTime.clock(start, end),
  };
}

String? campusKey(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final trimmed = value.trim();
  final prefixed = trimmed.startsWith('campus:');
  final label = prefixed ? trimmed.substring('campus:'.length) : trimmed;
  final normalized = label
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceFirst(RegExp(r'校区$'), '');
  if (normalized.isEmpty) return null;
  final key = 'campus:$normalized';
  return !prefixed || key == changAnCampus || key == friendshipCampus
      ? key
      : trimmed;
}

String? namedCampusInLocation(String? location) {
  if (location == null) return null;
  final names = RegExp(
    r'长安校区|友谊校区|太仓校区',
  ).allMatches(location).map((match) => match[0]!).toSet();
  return names.length == 1 ? names.single : null;
}

DateTime browsingDateFor(
  AcademicTerm term,
  DateTime preferred,
  DateTime today,
) {
  for (final day in [preferred, civilDay(today), term.firstWeek]) {
    if (term.dates.contains(day)) return day;
  }
  return term.dates.first;
}

/// Date navigation follows the real term for the selected date. An explicit
/// term selection keeps its scope while paging through weeks and months.
AcademicRecord<AcademicTerm>? calendarBrowsingTerm(
  AcademicSnapshot snapshot,
  DateTime selected,
  DayRange visible, {
  String? selectedTermId,
}) {
  final explicit = snapshot.read<AcademicTerm>(selectedTermId);
  if (explicit != null) return explicit;
  final actual = AcademicContext(snapshot, selected).actual;
  if (actual != null && !isDemoRecord(actual.id)) return actual;
  final saved = snapshot.read<AcademicTerm>(
    snapshot.preferences.browsingTermId,
  );
  if (saved != null &&
      !isDemoRecord(saved.id) &&
      saved.data.dates.overlaps(visible)) {
    return saved;
  }
  final matching = snapshot
      .of<AcademicTerm>()
      .where(
        (term) => !isDemoRecord(term.id) && term.data.dates.overlaps(visible),
      )
      .toList();
  return matching.length == 1 ? matching.single : null;
}

class AcademicContext {
  AcademicContext(
    AcademicSnapshot snapshot,
    DateTime now, {
    String? officialLatestTermId,
  }) {
    final day = civilDay(now);
    final terms = snapshot.of<AcademicTerm>().toList()
      ..sort((a, b) {
        final date = a.data.dates.first.compareTo(b.data.dates.first);
        return date != 0 ? date : a.id.compareTo(b.id);
      });
    final real = terms.where((term) => !isDemoRecord(term.id)).toList();
    candidates = List.unmodifiable(
      real.where((term) => term.data.dates.contains(day)),
    );
    actual = candidates.length == 1
        ? candidates.single
        : candidates
              .where((term) => term.id == snapshot.preferences.confirmedTermId)
              .firstOrNull;
    browsing =
        snapshot.read<AcademicTerm>(snapshot.preferences.browsingTermId) ??
        actual ??
        real.lastWhereOrNull((term) => term.data.dates.last.isBefore(day)) ??
        real.firstOrNull;
    officialLatest = snapshot.read<AcademicTerm>(officialLatestTermId);
    week = actual?.data.weekOf(day);
    breakMark = snapshot
        .of<CalendarMark>()
        .where(
          (record) =>
              record.data.dates.contains(day) &&
              {
                CalendarMarkKind.winterBreak,
                CalendarMarkKind.summerBreak,
              }.contains(record.data.type),
        )
        .firstOrNull
        ?.data;
  }

  AcademicRecord<AcademicTerm>? get active => actual ?? candidates.lastOrNull;

  late final List<AcademicRecord<AcademicTerm>> candidates;
  late final AcademicRecord<AcademicTerm>? actual;
  late final AcademicRecord<AcademicTerm>? browsing;
  late final AcademicRecord<AcademicTerm>? officialLatest;
  late final int? week;
  late final CalendarMark? breakMark;
}

extension<T> on Iterable<T> {
  T? lastWhereOrNull(bool Function(T) predicate) {
    T? result;
    for (final element in this) {
      if (predicate(element)) result = element;
    }
    return result;
  }
}
