import 'dart:convert';

import 'academic.dart';
import 'business_notice.dart';
import 'item_timing.dart';
import 'local_item.dart';

List<BusinessNotice> gradeNotices(
  ImportedGradeSheet before,
  ImportedGradeSheet after,
  DateTime now, {
  required bool partial,
}) {
  Map<String, List<Map<String, Object?>>> indexed(ImportedGradeSheet sheet) {
    final byId = <String, List<Map<String, Object?>>>{};
    for (final row in sheet.rows) {
      final key = row['key'];
      if (key is! String || key.isEmpty) continue;
      final id = jsonEncode([key, row['attemptId']]);
      byId.putIfAbsent(id, () => []).add(row);
    }
    return byId;
  }

  final old = indexed(before);
  final current = indexed(after);
  return [
    for (final entry in current.entries)
      if (entry.value.length == 1 &&
          (old[entry.key]?.length ?? 0) <= 1 &&
          (old[entry.key] != null ||
              !old.values.any(
                (rows) => rows.any(
                  (row) =>
                      row['key'] == entry.value.single['key'] &&
                      row['attemptId'] == null,
                ),
              )))
        ?_gradeNotice(
          before.termKey,
          entry.key,
          old[entry.key]?.single,
          entry.value.single,
          now,
          partial: partial,
        ),
  ];
}

BusinessNotice? _gradeNotice(
  String term,
  String id,
  Map<String, Object?>? before,
  Map<String, Object?> after,
  DateTime now, {
  required bool partial,
}) {
  List<Object?> score(Map<String, Object?> row) => [
    row['numeric'] ?? row['score'],
    row['points'],
  ];
  final value = score(after);
  if (value.every((part) => part == null || part == '')) return null;
  if (before != null) {
    final prior = score(before);
    if (partial ||
        jsonEncode(prior) == jsonEncode(value) ||
        List.generate(
          value.length,
          (index) => index,
        ).any((index) => prior[index] != null && value[index] == null)) {
      return null;
    }
  }
  final label = (after['name'] as String?)?.trim();
  return BusinessNotice.event(
    kind: NoticeKind.grades,
    type: 'result',
    identity: [term, id],
    change: value,
    title: label == null || label.isEmpty || label.length > 120
        ? '有成绩待查收'
        : '「$label」的成绩待查收',
    now: now,
    item: jsonEncode([term, id]).length <= 200 ? jsonEncode([term, id]) : null,
  );
}

BusinessNotice withdrawalNotice(LocalItem item, DateTime now) {
  final title = '考试安排已撤回 · ${item.title}';
  return BusinessNotice.event(
    kind: NoticeKind.exam,
    type: 'withdrawn',
    identity: item.id,
    change: [item.civilDate, item.startsAtUtcMs, item.sourceRecordId],
    title: title.length <= 160 ? title : '考试安排已撤回',
    now: now,
  );
}

BusinessNotice? officialExamNotice(
  LocalItem? before,
  LocalItem after,
  DateTime now, {
  required bool hadBaseline,
}) {
  final day = after.civilDate;
  if (after.sourceRecordId == null ||
      day == null ||
      day.compareTo(civilKey(now)) < 0 ||
      before == null && !hadBaseline) {
    return null;
  }
  final time = after.startsAtUtcMs;
  final location = after.location;
  final restored = before?.deletedAtUtcMs != null;
  final moved =
      before != null &&
      time != null &&
      (before.startsAtUtcMs != time || before.endsAtUtcMs != after.endsAtUtcMs);
  final venue =
      before != null &&
      location?.trim().isNotEmpty == true &&
      before.location != location;
  if (before != null && !moved && !venue && !restored) return null;
  final label = restored
      ? '考试安排已重新发布'
      : before == null
      ? '新增考试安排'
      : moved
      ? '考试时间更新'
      : '考试地点更新';
  final title = '$label · ${after.title}';
  return BusinessNotice.event(
    kind: NoticeKind.exam,
    type: label,
    identity: after.sourceRecordId!,
    change: [
      day,
      if (moved || before == null || restored) time,
      if (moved) after.endsAtUtcMs,
      if (venue || before == null) location,
    ],
    title: title.length <= 160 ? title : label,
    day: day,
    item: after.id,
    now: now,
  );
}

BusinessNotice? receivedItemNotice(
  LocalItem? before,
  LocalItem after,
  String syncKey,
  DateTime now,
) {
  if ((before?.deletedAtUtcMs != null &&
          !(after.kind == ItemKind.exam &&
              after.source == ItemSource.official)) ||
      after.repeat == null &&
          after.civilDate != null &&
          after.civilDate!.compareTo(civilKey(now)) < 0) {
    return null;
  }
  if (after.kind == ItemKind.exam && after.source == ItemSource.official) {
    return officialExamNotice(before, after, now, hadBaseline: true);
  }
  List<Object?> details(LocalItem item) => [
    item.title,
    item.civilDate,
    item.startsAtUtcMs,
    item.endsAtUtcMs,
    item.endCivilDate,
    item.allDay,
    item.repeat?.name,
    item.repeatAnchorDate,
    item.repeatUntil,
    item.repeatStartMinute,
    item.repeatEndMinute,
    item.repeatEndDayOffset,
    item.displayLocation,
  ];
  final fields = details(after);
  if (before != null && jsonEncode(details(before)) == jsonEncode(fields)) {
    return null;
  }
  final kind = NoticeKind.values.byName(after.kind.name);
  final label = '${before == null ? '新增' : '更新'}${kind.label}';
  final title = '$label · ${after.title}';
  return BusinessNotice.event(
    kind: kind,
    type: 'received-item',
    identity: syncKey,
    change: fields,
    title: title.length <= 160 ? title : label,
    day: after.civilDate,
    item: after.id,
    now: now,
  );
}
