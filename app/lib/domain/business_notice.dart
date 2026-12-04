import 'dart:convert';

import 'package:crypto/crypto.dart';

enum NoticeKind {
  grades('成绩'),
  course('课程'),
  exam('考试'),
  todo('待办'),
  schedule('日程'),
  education('教务'),
  sync('同步');

  const NoticeKind(this.label);
  final String label;
}

class BusinessNotice {
  const BusinessNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.observedAt,
    this.day,
    this.item,
    this.read = false,
  });

  factory BusinessNotice.event({
    required NoticeKind kind,
    required String type,
    required Object identity,
    required Object? change,
    required String title,
    required DateTime now,
    String? day,
    String? item,
  }) => BusinessNotice(
    id: sha256
        .convert(utf8.encode(jsonEncode([kind.name, type, identity, change])))
        .toString(),
    kind: kind,
    title: title,
    observedAt: now.millisecondsSinceEpoch,
    day: day,
    item: item,
  );

  final String id;
  final NoticeKind kind;
  final String title;
  final int observedAt;
  final String? day;
  final String? item;
  final bool read;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'at': observedAt,
    if (day != null) 'day': day,
    if (item != null) 'item': item,
    'read': read,
  };

  factory BusinessNotice.fromJson(Map<String, Object?> value) {
    final id = value['id'];
    final kind = NoticeKind.values
        .where((kind) => kind.name == value['kind'])
        .firstOrNull;
    final title = value['title'];
    final at = value['at'];
    final day = value['day'];
    final item = value['item'];
    final read = value['read'];
    if (id is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
        kind == null ||
        title is! String ||
        title.isEmpty ||
        title.length > 160 ||
        at is! int ||
        at < 0 ||
        at > 8640000000000000 ||
        day != null &&
            (day is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) ||
        item != null && (item is! String || item.length > 200) ||
        read is! bool) {
      throw const FormatException('Invalid notification record.');
    }
    return BusinessNotice(
      id: id,
      kind: kind,
      title: title,
      observedAt: at,
      day: day as String?,
      item: item as String?,
      read: read,
    );
  }

  BusinessNotice merge(BusinessNotice other) {
    if (id != other.id) throw ArgumentError('Different notifications.');
    final visible =
        observedAt < other.observedAt ||
            observedAt == other.observedAt &&
                jsonEncode(toJson()).compareTo(jsonEncode(other.toJson())) <= 0
        ? this
        : other;
    return BusinessNotice(
      id: id,
      kind: visible.kind,
      title: visible.title,
      observedAt: visible.observedAt,
      day: visible.day,
      item: visible.item,
      read: read || other.read,
    );
  }
}

/// Use the same bounded policy on device and cloud so merges are repeatable.
List<BusinessNotice> retainedNotices(
  Iterable<BusinessNotice> input,
  DateTime now,
) {
  final oldest = now.subtract(const Duration(days: 90)).millisecondsSinceEpoch;
  final latest = now.add(const Duration(days: 1)).millisecondsSinceEpoch;
  final merged = <String, BusinessNotice>{};
  for (final notice in input) {
    if (notice.observedAt < oldest || notice.observedAt > latest) continue;
    merged.update(
      notice.id,
      (old) => old.merge(notice),
      ifAbsent: () => notice,
    );
  }
  final sorted = merged.values.toList()
    ..sort((a, b) {
      final time = b.observedAt.compareTo(a.observedAt);
      return time == 0 ? a.id.compareTo(b.id) : time;
    });
  return sorted.take(2048).toList();
}
