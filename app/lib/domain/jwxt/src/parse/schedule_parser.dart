/// 课表 JSON 解析。
///
/// 数据来源：`GET /student/for-std/course-table/semester/{sid}/print-data/{studentId}`
/// 返回 `studentTableVm.activities[]`（调研 02 §4）。
///
/// 解析原则：
/// * **一条 activity 一条记录**，不合并、不丢弃；只有「完全一模一样」的行才去重，
///   且被合并的原始下标留在记录里，随时可以还原。
/// * 周次缺失 / 为空 → 该条标记为不可导入，交由上层决定，**绝不当全学期**。
/// * 网课不丢，只打标记（翱翔助手把网课排除出课表，那是产品选择，不是数据事实）。
library;

import 'dart:convert';

import '../core/dates.dart';
import '../core/diagnostics.dart';
import '../core/payload.dart';
import '../core/result.dart';
import '../core/text.dart';
import '../identity/stable_id.dart';
import '../model/course.dart';
import '../model/term.dart';
import '../model/weeks.dart';

/// 解析一份课表响应。
///
/// [term] 用于判断周次是否越界、以及构造稳定标识。
ParseResult<List<ParsedCourse>> parseScheduleTable(
  RawPayload payload, {
  required TermRef term,
  Set<String> catalogCodes = const {},
}) {
  final report = ParseReport();
  final status = classifyPayload(payload);
  if (status != SourceStatus.ok) {
    report.add(
      switch (status) {
        SourceStatus.emptyResponse => DiagnosticCode.emptyResponse,
        SourceStatus.authFailure => DiagnosticCode.authFailure,
        SourceStatus.httpError => DiagnosticCode.httpError,
        _ => DiagnosticCode.malformedPayload,
      },
      '课表响应不可用：${status.label}',
      path: payload.source,
      hint: status == SourceStatus.authFailure
          ? 'HTTP 412 是风控拦截而非普通未登录，停止重试并让用户手动完成认证'
          : null,
    );
    return ParseResult<List<ParsedCourse>>.failure(status, report);
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(payload.body);
  } on FormatException catch (error) {
    report.add(
      DiagnosticCode.malformedPayload,
      '课表响应不是合法 JSON：${error.message}',
      path: payload.source,
      hint: '会话失效时接口会返回登录页 HTML，需与网络错误区分',
    );
    return ParseResult<List<ParsedCourse>>.failure(
      SourceStatus.malformed,
      report,
    );
  }

  final activities = _extractActivities(decoded, report, payload.source);
  if (activities == null) {
    report.add(
      DiagnosticCode.malformedPayload,
      '找不到 activities 数组（可能校方改版）',
      path: payload.source,
    );
    return ParseResult<List<ParsedCourse>>.failure(
      SourceStatus.malformed,
      report,
    );
  }

  report.setCount('schedule.activities.total', activities.length);
  final drafts = <_ActivityDraft>[];
  for (var index = 0; index < activities.length; index++) {
    final draft = _parseActivity(
      activities[index],
      index,
      term,
      report,
      catalogCodes,
    );
    if (draft != null) drafts.add(draft);
  }
  report.setCount('schedule.activities.accepted', drafts.length);
  report.count(
    'schedule.activities.rejected',
    activities.length - drafts.length,
  );

  final courses = _buildCourses(drafts, term, report);
  report.setCount('schedule.courses', courses.length);
  report.setCount(
    'schedule.patterns',
    courses.fold<int>(0, (sum, course) => sum + course.patterns.length),
  );
  report.setCount(
    'schedule.patterns.notImportable',
    courses.fold<int>(
      0,
      (sum, course) =>
          sum + course.patterns.where((p) => !p.isImportable).length,
    ),
  );

  return ParseResult<List<ParsedCourse>>(
    status: SourceStatus.ok,
    report: report,
    value: List<ParsedCourse>.unmodifiable(courses),
  );
}

/// 中间态：一条 activity 的解析结果。
class _ActivityDraft {
  _ActivityDraft({
    required this.rawIndex,
    required this.raw,
    required this.name,
    required this.weekday,
    required this.startUnit,
    required this.endUnit,
    required this.weeks,
    required this.isOnline,
    required this.onlineMarkers,
    this.code,
    this.campus,
    this.building,
    this.room,
    this.teacherText,
    this.credits,
    this.classKey,
  });

  final int rawIndex;
  final Map<String, Object?> raw;
  final String name;
  final String? code;
  final int weekday;
  final int startUnit;
  final int endUnit;
  final TeachingWeeksDraft weeks;
  final String? campus;
  final String? building;
  final String? room;
  final String? teacherText;
  final double? credits;
  final String? classKey;
  final bool isOnline;
  final List<String> onlineMarkers;

  String? get location => joinLocation(building, room);
}

_ActivityDraft? _parseActivity(
  Object? value,
  int index,
  TermRef term,
  ParseReport report,
  Set<String> catalogCodes,
) {
  final path = 'activities[$index]';
  if (value is! Map) {
    report.add(
      DiagnosticCode.activityNotObject,
      '课表条目不是对象（实际是 ${value.runtimeType}）',
      path: path,
    );
    return null;
  }
  final raw = Map<String, Object?>.from(value);

  final name = _asText(raw['courseName']);
  if (name == null) {
    report.add(
      DiagnosticCode.courseNameMissing,
      '缺少课程名，无法建立课程记录',
      path: '$path.courseName',
    );
    return null;
  }

  final weekday = parseFlexibleInt(raw['weekday']);
  if (weekday == null || weekday < 1 || weekday > 7) {
    report.add(
      DiagnosticCode.weekdayInvalid,
      '星期取值非法（${raw['weekday']}），应为 1-7',
      path: '$path.weekday',
      hint: '教务 1=周一，与 Dart DateTime.weekday 同口径，不需要 +1/-1',
    );
    return null;
  }

  final startUnit = parseFlexibleInt(raw['startUnit']);
  final endUnit = parseFlexibleInt(raw['endUnit']);
  if (startUnit == null ||
      endUnit == null ||
      startUnit < 1 ||
      endUnit < startUnit ||
      endUnit > 99) {
    report.add(
      DiagnosticCode.unitInvalid,
      '节次区间非法（${raw['startUnit']}~${raw['endUnit']}）',
      path: '$path.startUnit',
    );
    return null;
  }

  final weeks = _parseWeeks(raw, index, term, report);

  final campus = _scheduleCampus(raw);
  final building = _asText(raw['building']);
  final room = _asText(raw['room']);
  final teachers = _parseTeachers(raw['teachers'], index, report);
  final credits = _parseCredits(raw['credits'], index, report);
  final rawCode = _asText(raw['courseCode'])?.toUpperCase();
  final code = rawCode == null ? null : officialCourseCode(rawCode);
  final codeIsSequence =
      rawCode != null &&
      code != rawCode &&
      (raw['scheduleSource'] == 'dom' ||
          catalogCodes.contains(code) && !catalogCodes.contains(rawCode));
  final classKey = _parseClassKey(raw) ?? (codeIsSequence ? rawCode : null);
  final markers = detectOnlineMarkers(
    <String?>[name, campus, building, room].whereType<String>(),
  );
  if (markers.isNotEmpty) {
    report.add(
      DiagnosticCode.onlineCourseRetained,
      '识别为网课（命中「${markers.join('、')}」），已保留并打标记',
      path: path,
      severity: DiagnosticSeverity.info,
    );
  }

  return _ActivityDraft(
    rawIndex: index,
    raw: raw,
    name: name,
    code: codeIsSequence ? code : rawCode,
    weekday: weekday,
    startUnit: startUnit,
    endUnit: endUnit,
    weeks: weeks,
    campus: campus,
    building: building,
    room: room,
    teacherText: teachers,
    credits: credits,
    classKey: classKey,
    isOnline: markers.isNotEmpty,
    onlineMarkers: markers,
  );
}

String? _scheduleCampus(Map<String, Object?> raw) {
  final labels = <String>{};
  for (final value in [
    raw['campus'],
    raw['campusName'],
    raw['campusNameZh'],
    for (final place in [raw['room'], raw['building']])
      if (place is Map) place['campus'],
  ]) {
    final label = value is Map
        ? value['nameZh'] ?? value['name'] ?? value['campusName']
        : value;
    if (label is! String) continue;
    final text = label.trim();
    final match = RegExp(r'^(?:campus:)?(长安|友谊|太仓)(?:校区)?$').firstMatch(text);
    if (match != null) labels.add(match[1]!);
  }
  return labels.length == 1 ? '${labels.single}校区' : null;
}

/// 周次解析。**这里是「不静默解释为全学期」的落点。**
TeachingWeeksDraft _parseWeeks(
  Map<String, Object?> raw,
  int index,
  TermRef term,
  ParseReport report,
) {
  final path = 'activities[$index].weekIndexes';
  if (!raw.containsKey('weekIndexes') || raw['weekIndexes'] == null) {
    report.add(
      DiagnosticCode.weeksMissing,
      '缺少 weekIndexes 字段，无法确定上课周次',
      path: path,
      hint: '不要按 1-17 补齐；该条排课应进入「待确认」而不是直接导入',
    );
    return TeachingWeeksDraft(
      weeks: const <int>{},
      fidelity: WeeksFidelity.missing,
    );
  }

  final value = raw['weekIndexes'];
  if (value is String) {
    // 少数导出格式会把周次写成 `1-16,18`；能解析就用，解析不了算缺失。
    final decoded = decodeWeeks(value);
    if (decoded == null) {
      report.add(
        DiagnosticCode.weeksInvalidValue,
        '周次文本无法解析：$value',
        path: path,
      );
      return TeachingWeeksDraft(
        weeks: const <int>{},
        fidelity: WeeksFidelity.missing,
        sourceText: value,
      );
    }
    return TeachingWeeksDraft(
      weeks: decoded,
      fidelity: WeeksFidelity.explicit,
      sourceText: value,
    );
  }
  if (value is! List) {
    report.add(
      DiagnosticCode.weeksInvalidValue,
      '周次字段类型异常（${value.runtimeType}），按缺失处理',
      path: path,
    );
    return TeachingWeeksDraft(
      weeks: const <int>{},
      fidelity: WeeksFidelity.missing,
    );
  }

  if (value.isEmpty) {
    report.add(
      DiagnosticCode.weeksEmpty,
      'weekIndexes 是空数组——门户明确说了「没有周次」，这与「字段缺失」是两件事',
      path: path,
    );
    return TeachingWeeksDraft(
      weeks: const <int>{},
      fidelity: WeeksFidelity.empty,
    );
  }

  final weeks = <int>{};
  final dropped = <Object?>[];
  for (final element in value) {
    final week = parseFlexibleInt(element);
    if (week == null || week < 1) {
      dropped.add(element);
      report.add(
        DiagnosticCode.weeksInvalidValue,
        '周次取值非法：$element',
        path: path,
      );
      continue;
    }
    if (week > 30) {
      report.add(
        DiagnosticCode.weeksOutOfRange,
        '周次 $week 超出常见范围（>30），已保留但请核对',
        path: path,
      );
    }
    weeks.add(week);
  }

  if (weeks.isEmpty) {
    return TeachingWeeksDraft(
      weeks: weeks,
      fidelity: WeeksFidelity.empty,
      dropped: dropped,
    );
  }

  final maxWeek = term.weekCount;
  final overTerm = weeks.where((week) => week > maxWeek).toList()..sort();
  if (overTerm.isNotEmpty) {
    report.add(
      DiagnosticCode.weeksOutOfRange,
      '周次 ${overTerm.join(',')} 超出学期周数 $maxWeek，已保留',
      path: path,
      hint: '学期周数由 endDate 推算，若 endDate 不含考试周会偏小',
    );
  }

  return TeachingWeeksDraft(
    weeks: weeks,
    fidelity: dropped.isEmpty ? WeeksFidelity.explicit : WeeksFidelity.partial,
    dropped: dropped,
  );
}

String? _parseTeachers(Object? value, int index, ParseReport report) {
  final path = 'activities[$index].teachers';
  if (value == null) return null;
  final names = <String>[];
  if (value is String) {
    for (final part in value.split(RegExp(r'[,，、/]'))) {
      final name = nullIfBlank(part);
      if (name != null) names.add(name);
    }
  } else if (value is List) {
    for (final element in value) {
      final name = _teacherName(element);
      if (name != null) names.add(name);
    }
  } else if (value is Map) {
    final name = _teacherName(value);
    if (name != null) names.add(name);
  } else {
    report.add(
      DiagnosticCode.teachersUnparsable,
      '教师字段类型异常（${value.runtimeType}）',
      path: path,
    );
    return null;
  }
  if (names.isEmpty) return null;
  return names.toSet().join('、');
}

String? _teacherName(Object? value) {
  if (value == null) return null;
  if (value is String) return nullIfBlank(value);
  if (value is Map) {
    for (final key in const <String>[
      'nameZh',
      'name',
      'teacherName',
      'teacherNameZh',
    ]) {
      final name = nullIfBlank(value[key] as String?);
      if (name != null) return name;
    }
  }
  return null;
}

double? _parseCredits(Object? value, int index, ParseReport report) {
  if (value == null) return null;
  if (value is String && value.trim().isEmpty) return null;
  final credits = parseFlexibleDouble(value);
  if (credits == null) {
    report.add(
      DiagnosticCode.creditsUnparsable,
      '学分无法解析：$value',
      path: 'activities[$index].credits',
      hint: '保持 null，不要用 0 兜底——0 学分与未知学分语义不同',
    );
  }
  return credits;
}

String? _parseClassKey(Map<String, Object?> raw) {
  for (final key in const <String>[
    'classId',
    'teachingClassId',
    'classCode',
    'teachingClassCode',
    'adminClassCode',
  ]) {
    final value = _asText(raw[key]);
    if (value != null) return value;
  }
  final storedCode = _asText(raw['courseCode']);
  final lessonCode =
      _asText(raw['lessonCode']) ??
      (raw['scheduleSource'] == 'dom' ? storedCode : null);
  if (storedCode != null &&
      lessonCode != null &&
      officialCourseCode(lessonCode) == officialCourseCode(storedCode) &&
      officialCourseCode(lessonCode) != lessonCode.toUpperCase()) {
    return lessonCode.toUpperCase();
  }
  return null;
}

String? _asText(Object? value) {
  if (value == null) return null;
  if (value is String) return nullIfBlank(value);
  if (value is num) return nullIfBlank(value.toString());
  return null;
}

/// `building` 与 `room` 拼成展示地点，避免「教西D 教西D-106」这种重复。
String? joinLocation(String? building, String? room) {
  building = nullIfBlank(building);
  room = nullIfBlank(room);
  final parts = <String>[];
  if (building != null && building.isNotEmpty) parts.add(building);
  if (room != null && room.isNotEmpty) {
    if (parts.isNotEmpty &&
        (room.startsWith(building!) ||
            officialRoomKey(room) == officialRoomKey(building))) {
      return room;
    }
    parts.add(room);
  }
  if (parts.isEmpty) return null;
  return parts.join(' ');
}

const List<String> _onlineMarkers = <String>[
  '网课',
  '线上',
  '在线',
  '慕课',
  'mooc',
  '网络课程',
  '超星',
  '学习通',
  '雨课堂',
  '腾讯会议',
  '钉钉',
  '直播',
  '录播',
];

/// 返回命中的网课关键词（小写比较），空列表表示不是网课。
List<String> detectOnlineMarkers(Iterable<String> haystack) {
  final joined = haystack.join(' ').toLowerCase();
  final hits = <String>[];
  for (final marker in _onlineMarkers) {
    if (joined.contains(marker.toLowerCase())) hits.add(marker);
  }
  return hits;
}

/// 把 activity 草稿聚成课程 + 排课。
List<ParsedCourse> _buildCourses(
  List<_ActivityDraft> drafts,
  TermRef term,
  ParseReport report,
) {
  final buckets = <String, List<_ActivityDraft>>{};
  for (final draft in drafts) {
    final key = courseSourceId(
      termId: term.termId,
      name: draft.name,
      code: draft.code,
      teacher: draft.teacherText,
      campus: draft.campus,
    );
    buckets.putIfAbsent(key, () => <_ActivityDraft>[]).add(draft);
  }

  final courses = <ParsedCourse>[];
  for (final entry in _combineCourseAliases(buckets).entries) {
    final group = entry.value..sort((a, b) => a.rawIndex.compareTo(b.rawIndex));

    final names = group.map((d) => d.name).toSet();
    if (names.map(officialCourseNameKey).toSet().length > 1) {
      report.add(
        DiagnosticCode.courseKeyCollision,
        '同一课程代码下出现多个课程名（${names.join(' / ')}），按首个名称归并',
        path: 'activities[${group.first.rawIndex}]',
        hint: '课程可能被教务处改名；如需分开请用课程代码区分',
      );
    }

    final patterns = _buildPatterns(entry.key, group, report);
    courses.add(
      ParsedCourse(
        sourceId: entry.key,
        name: group.first.name,
        code: _firstNonNull(group.map((d) => d.code)),
        teacherText: _joinTeachers(group),
        credits: _firstNonNull(group.map((d) => d.credits)),
        campus: _firstNonNull(group.map((d) => d.campus)),
        location: _firstNonNull(group.map((d) => d.location)),
        isOnline: group.any((d) => d.isOnline),
        onlineMarkers: group
            .expand((d) => d.onlineMarkers)
            .toSet()
            .toList(growable: false),
        patterns: patterns,
        rawActivities: <Map<String, Object?>>[
          for (final draft in group) draft.raw,
        ],
      ),
    );
  }

  courses.sort((a, b) {
    final byName = a.name.compareTo(b.name);
    return byName != 0 ? byName : a.sourceId.compareTo(b.sourceId);
  });
  return courses;
}

Map<String, List<_ActivityDraft>> _combineCourseAliases(
  Map<String, List<_ActivityDraft>> buckets,
) {
  final groups = buckets.entries.toList();
  final candidates = <String, List<String>>{};
  for (var i = 0; i < groups.length; i++) {
    final left = groups[i];
    for (final right in groups.skip(i + 1)) {
      if (left.value.first.code != null && right.value.first.code != null) {
        continue;
      }
      if (officialCourseNameKey(left.value.first.name) !=
          officialCourseNameKey(right.value.first.name)) {
        continue;
      }
      final a = left.value.map(_aliasSlot).toSet();
      final b = right.value.map(_aliasSlot).toSet();
      if (a.contains(null) || a.length != b.length || !a.containsAll(b)) {
        continue;
      }
      (candidates[left.key] ??= []).add(right.key);
      (candidates[right.key] ??= []).add(left.key);
    }
  }
  final result = Map<String, List<_ActivityDraft>>.of(buckets);
  for (final entry in groups) {
    final matches = candidates[entry.key];
    if (!result.containsKey(entry.key) || matches?.length != 1) continue;
    final alias = matches!.single;
    if (candidates[alias]?.length != 1 || !result.containsKey(alias)) continue;
    final keep =
        entry.value.first.code != null ||
            (buckets[alias]!.first.code == null &&
                entry.key.compareTo(alias) < 0)
        ? entry.key
        : alias;
    final remove = keep == entry.key ? alias : entry.key;
    result[keep] = [...result[keep]!, ...result.remove(remove)!];
  }
  return result;
}

(String, int, int, int, String, String?, String?, String?)? _aliasSlot(
  _ActivityDraft value,
) {
  final room = officialRoomKey(value.location);
  if (room == null || !value.weeks.isResolved) return null;
  return (
    room,
    value.weekday,
    value.startUnit,
    value.endUnit,
    value.weeks.signature,
    studyFlowCampusKey(value.campus),
    value.teacherText,
    value.classKey,
  );
}

List<ParsedPattern> _buildPatterns(
  String courseId,
  List<_ActivityDraft> group,
  ParseReport report,
) {
  final byId = <String, List<_ActivityDraft>>{};
  for (final draft in group) {
    final id = patternSourceId(
      courseSourceId: courseId,
      weekday: draft.weekday,
      startUnit: draft.startUnit,
      endUnit: draft.endUnit,
      weeksSignature: draft.weeks.signature,
      classKey: draft.classKey,
      campus: draft.campus,
    );
    byId.putIfAbsent(id, () => <_ActivityDraft>[]).add(draft);
  }

  final patterns = <ParsedPattern>[];
  for (final entry in byId.entries) {
    final members = entry.value
      ..sort((a, b) => a.rawIndex.compareTo(b.rawIndex));

    // 同键的条目按内容指纹分组：指纹相同 = 完全重复，指纹不同 = 真冲突。
    final byContent = <String, List<_ActivityDraft>>{};
    for (final member in members) {
      final fingerprint = shortHash(
        <String>[
          studyFlowCampusKey(member.campus) ?? '',
          officialRoomKey(member.location) ?? '',
          identityNorm(member.teacherText ?? ''),
        ].join('|'),
      );
      byContent.putIfAbsent(fingerprint, () => <_ActivityDraft>[]).add(member);
    }

    final fingerprints = byContent.keys.toList()..sort();
    for (var order = 0; order < fingerprints.length; order++) {
      final bucket = byContent[fingerprints[order]]!;
      final head = bucket.first;
      final sourceId = withOrdinal(entry.key, order + 1);

      if (bucket.length > 1) {
        report.add(
          DiagnosticCode.duplicateActivityMerged,
          'activity 完全重复，已合并 ${bucket.length - 1} 条',
          path: 'activities[${head.rawIndex}]',
          severity: DiagnosticSeverity.info,
          hint: '被合并的下标保留在 duplicateRawIndexes 里',
        );
      }
      if (order > 0) {
        report.add(
          DiagnosticCode.patternKeyCollision,
          '同一课程在同一星期、同一节次、同一周次下出现不同地点/教师的排课，已加序号区分',
          path: 'activities[${head.rawIndex}]',
          hint: '正常情况下不应出现；若频繁出现说明 pattern 键需要纳入更多字段',
        );
      }

      patterns.add(
        ParsedPattern(
          rawIndex: head.rawIndex,
          sourceId: sourceId,
          weekday: head.weekday,
          startUnit: head.startUnit,
          endUnit: head.endUnit,
          weeks: head.weeks,
          campus: head.campus,
          building: head.building,
          room: head.room,
          location: head.location,
          teacher: head.teacherText,
          classKey: head.classKey,
          rawCourseCode: _asText(head.raw['courseCode']),
          lessonCode:
              _asText(head.raw['lessonCode']) ??
              (_asText(head.raw['scheduleSource']) == 'dom'
                  ? _asText(head.raw['courseCode'])
                  : null),
          duplicateRawIndexes: <int>[
            for (final extra in bucket.skip(1)) extra.rawIndex,
          ],
        ),
      );
    }
  }

  patterns.sort((a, b) {
    final byDay = a.weekday.compareTo(b.weekday);
    if (byDay != 0) return byDay;
    final byUnit = a.startUnit.compareTo(b.startUnit);
    return byUnit != 0 ? byUnit : a.sourceId.compareTo(b.sourceId);
  });
  return patterns;
}

String? _joinTeachers(List<_ActivityDraft> group) {
  final names = <String>{};
  for (final draft in group) {
    final text = draft.teacherText;
    if (text == null) continue;
    for (final part in text.split('、')) {
      final name = nullIfBlank(part);
      if (name != null) names.add(name);
    }
  }
  if (names.isEmpty) return null;
  return names.join('、');
}

T? _firstNonNull<T extends Object>(Iterable<T?> values) {
  for (final value in values) {
    if (value != null) return value;
  }
  return null;
}

/// 从任意信封里取出 activities 数组。
List<Object?>? _extractActivities(
  Object? decoded,
  ParseReport report,
  String path,
) {
  Object? current = decoded;
  for (var depth = 0; depth < 4; depth++) {
    if (current is List) return current;
    if (current is! Map) return null;
    final map = Map<String, Object?>.from(current);

    final table = map['studentTableVm'];
    if (table is Map) {
      final activities = table['activities'];
      if (activities is List) return activities;
      return null;
    }
    if (map['activities'] is List) return map['activities'] as List;
    final data = map['data'];
    if (data == null) return null;
    report.add(
      DiagnosticCode.unexpectedEnvelope,
      '课表数据包裹在 data 字段里，已解包（层深 ${depth + 1}）',
      path: path,
    );
    current = data;
  }
  return null;
}

/// 供调用方按学期判断课表里的最大周号（用于放宽学期周数）。
int? maxWeekInCourses(Iterable<ParsedCourse> courses) {
  int? maxWeek;
  for (final course in courses) {
    for (final pattern in course.patterns) {
      if (!pattern.isImportable) continue;
      final last = pattern.weeks.last;
      if (last > 0 && (maxWeek == null || last > maxWeek)) maxWeek = last;
    }
  }
  return maxWeek;
}

/// 便捷：把课程列表转成 StudyFlow 形状的课程 + 排课 JSON。
List<Map<String, Object?>> courseToStudyFlowJson(
  Iterable<ParsedCourse> courses,
) {
  final result = <Map<String, Object?>>[];
  for (final course in courses) {
    result.add(<String, Object?>{
      'sourceId': course.sourceId,
      'details': course.toStudyFlowJson(),
      'patterns': <Object?>[
        for (final pattern in course.importablePatterns)
          <String, Object?>{
            'sourceId': pattern.sourceId,
            ...pattern.toStudyFlowJson(),
          },
      ],
    });
  }
  return result;
}

/// 日期 → 周次的便捷封装（避免调用方重复算）。
int? weekOfTerm(TermRef term, DateTime day) => term.weekOf(civilDay(day));
