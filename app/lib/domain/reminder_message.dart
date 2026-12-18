import 'business_notice.dart';
import 'reminders.dart';

// Bound by the notice-center title limit (160 UTF-16 units). Keep the time
// readable even if an imported title or room contains paragraphs or emoji.
String _clean(String text, int limit) {
  final value = text
      .replaceAll(RegExp(r'[\x00-\x20\x7f\u2028\u2029]+'), ' ')
      .trim();
  if (value.length <= limit) return value;
  final last = value.codeUnitAt(limit - 2);
  return '${value.substring(0, limit - (last >= 0xd800 && last <= 0xdbff ? 2 : 1))}…';
}

/// Mirrors Android's ReminderText. The active notification uses delivery time.
/// History uses absolute times so that yesterday's "in 5 minutes" never lingers.
class ReminderMessage {
  ReminderMessage(this.entry, this.delivered, {bool recovery = false})
    : late = recovery || delivered.difference(entry.at).inMinutes >= 1;

  final ReminderEntry entry;
  final DateTime delivered;
  final bool late;

  String get _milestone => entry.milestone?.split(' · ').first ?? '';
  // 10001 stored course completion at the real time **plus** a grace period.
  DateTime get _event => _milestone == '结课' ? entry.at : entry.event;
  String get _action => switch (_milestone) {
    '结课' || '首次上课' || '恢复上课' => _milestone,
    _ => switch (entry.kind) {
      ReminderKind.todo => '截止',
      ReminderKind.exam => '开考',
      ReminderKind.schedule when entry.ends => '结束',
      _ => '开始',
    },
  };
  String get _name {
    final title = entry.title;
    final prefix = '$_milestone · ';
    final name = _clean(
      _milestone.isNotEmpty && title.startsWith(prefix)
          ? title.substring(prefix.length)
          : title,
      76,
    );
    return name.isEmpty ? entry.kind.label : name;
  }

  String get _room {
    final room = _clean(
      entry.location ?? entry.milestone?.split(' · ').skip(1).join(' · ') ?? '',
      36,
    );
    return room.isEmpty ? '' : ' · $room';
  }

  String get _time {
    final event = _event;
    final sameDay =
        delivered.year == event.year &&
        delivered.month == event.month &&
        delivered.day == event.day;
    final date = '${event.month}月${event.day}日';
    if (entry.dateOnly) return date;
    final clock =
        '${event.hour.toString().padLeft(2, '0')}:${event.minute.toString().padLeft(2, '0')}';
    return sameDay ? clock : '$date $clock';
  }

  String get _history {
    final prefix = late ? '补发 · ' : '';
    if (entry.dateOnly) return '$prefix$_time$_action';
    final delta = _event.millisecondsSinceEpoch - delivered.millisecondsSinceEpoch;
    if (delta <= -60000 || (late && delta < 0)) {
      return '$prefix已于 $_time $_action';
    }
    return '$prefix$_time $_action';
  }

  String get _lead {
    final verb = entry.kind == ReminderKind.course && _action == '开始'
        ? '上课'
        : _action;
    if (entry.dateOnly) return verb;
    final delta = _event.millisecondsSinceEpoch - delivered.millisecondsSinceEpoch;
    if (delta <= -60000 || (late && delta < 0)) return '已$verb';
    if (delta <= 0) return '现在$verb';
    if (delta < 60000) return '不到 1 分钟后$verb';
    final minutes = (delta + 59999) ~/ 60000;
    if (minutes < 60) return '$minutes 分钟后$verb';
    if (minutes % 1440 == 0) return '${minutes ~/ 1440} 天后$verb';
    if (minutes % 60 == 0) return '${minutes ~/ 60} 小时后$verb';
    return '${minutes ~/ 60} 小时 ${minutes % 60} 分钟后$verb';
  }

  String get live => '$_lead · $_name · $_time$_room${late ? ' · 补发' : ''}';

  BusinessNotice get receipt => BusinessNotice.event(
    kind: NoticeKind.values.byName(entry.kind.name),
    // Preserve 10001's id for synchronized todos and course milestones.
    type: entry.ends ? 'scheduled-end' :
        entry.kind == ReminderKind.course && entry.milestone == null
          ? 'scheduled-lesson' : 'scheduled',
    identity: entry.item,
    change: [entry.day, entry.at.millisecondsSinceEpoch],
    // Never add a location to an existing cloud-visible notice.
    title: '$_name · $_history',
    now: delivered,
    day: entry.day,
    item: entry.item,
  );

  static ReminderMessage? fromReceipt(Map value) {
    final kind = ReminderKind.values
        .where((e) => e.name == value['kind'])
        .firstOrNull;
    DateTime? instant(Object? value) =>
        value is int && value > 0 && value <= 8640000000000000
        ? DateTime.fromMillisecondsSinceEpoch(value)
        : null;
    final delivered = instant(value['deliveredAt']);
    final at = instant(value['at']);
    final event = instant(value['event']);
    final title = value['title'];
    final day = value['day'];
    final item = value['itemId'];
    if (kind == null ||
        at == null ||
        event == null ||
        delivered == null ||
        title is! String ||
        item is! String ||
        day is! String ||
        value['milestone'] != null && value['milestone'] is! String) {
      return null;
    }
    return ReminderMessage(
      ReminderEntry(
        id: value['id']?.toString() ?? '',
        kind: kind,
        at: at,
        event: event,
        title: title,
        item: item,
        day: day,
        milestone: value['milestone'] as String?,
        dateOnly: value['dateOnly'] == true,
        ends: value['ends'] == true,
      ),
      delivered,
      recovery: value['recovery'] == true,
    );
  }
}
