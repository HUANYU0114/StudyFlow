part of 'ai_candidate.dart';

const aiDefaultDuration = 60;
int? _number(String word) {
  final n = int.tryParse(word);
  if (n != null) return n;
  const digits = '零一二三四五六七八九';
  int? digit(String s) =>
      s.length == 1 && digits.contains(s) ? digits.indexOf(s) : null;
  final p = word.replaceAll('两', '二').replaceAll('〇', '零').split('十');
  if (p.length == 1) return digit(p.first.replaceFirst(RegExp('^零(?=.)'), ''));
  if (p.length != 2) return null;
  final a = p.first.isEmpty ? 1 : digit(p.first);
  final b = p.last.isEmpty ? 0 : digit(p.last);
  return a == null || b == null ? null : a * 10 + b;
}

const _weekday = r'(上上|上|这|本|下下|下)?个?(?:星期|周|礼拜)([一二三四五六日天1-7])';
const _days = {
  '前天': -2,
  '昨天': -1,
  '今天': 0,
  '今日': 0,
  '今晚': 0,
  '今早': 0,
  '明天': 1,
  '明日': 1,
  '明晚': 1,
  '明早': 1,
  '大后天': 3,
  '后天': 2,
};
String? _relativeDay(String word, DateTime now) {
  final relative = RegExp(r'^([一二两三四五六七八九十0-9]{1,3})天(前|后)$').firstMatch(word);
  if (relative != null) {
    final n = _number(relative[1]!);
    if (n != null) {
      return civilKey(shiftDay(civilDay(now), relative[2] == '后' ? n : -n));
    }
  }
  final monthDay = RegExp(r'^(\d{1,2})月(\d{1,2})[日号]$').firstMatch(word);
  if (monthDay != null) {
    final month = int.parse(monthDay[1]!);
    final day = int.parse(monthDay[2]!);
    final date = DateTime.utc(now.year, month, day);
    if (date.month == month && date.day == day) return civilKey(date);
  }
  final offset = _days[word];
  if (offset != null) return civilKey(shiftDay(civilDay(now), offset));
  final m = RegExp(_weekday).firstMatch(word);
  if (m == null || m[0] != word) return null;
  final day =
      int.tryParse(m[2]!) ?? '一二三四五六日'.indexOf(m[2]!.replaceAll('天', '日')) + 1;
  final delta = day - now.weekday;
  if (m[1] == null && delta < 0) return null;
  final week = const {'上上': -2, '上': -1, '下': 1, '下下': 2}[m[1]] ?? 0;
  return civilKey(shiftDay(civilDay(now), delta + week * 7));
}

const _num = r'[0-9零〇一二两三四五六七八九十]{1,3}';
final _clockPattern = RegExp(
  '((?:凌晨|早上?|上午|中午|下午|傍晚|晚上?|夜里)?) *($_num)(?:[:：]([0-9]{2})(?::00)?|[点时](半|一刻|三刻|$_num分?)?)',
);
String? _clock(String value) {
  final m = _clockPattern.firstMatch(value);
  if (m == null || m[0] != value) return null;
  var h = _number(m[2]!);
  final part = m[4]?.replaceAll('分', '');
  final minute =
      int.tryParse(m[3] ?? '') ??
      const {'半': 30, '一刻': 15, '三刻': 45}[part] ??
      _number(part ?? '0');
  if (h == null ||
      h > 24 ||
      minute == null ||
      minute > 59 ||
      h == 24 && minute != 0) {
    return null;
  }
  if (RegExp('下午|晚|夜里').hasMatch(m[1]!) && h > 0 && h < 12 ||
      m[1] == '中午' && h > 0 && h <= 4) {
    h += 12;
  }
  if (h == 12 && {'凌晨', '晚上', '晚', '夜里'}.contains(m[1])) h = 0;
  return '${h.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

final _durationPattern = RegExp(
  '半小时|一刻钟|($_num(?:[.]5)?)个?小时(半|$_num分钟?)?|($_num)分钟',
);
String _compactDuration(String s) => s
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll('个半小时', '小时半')
    .replaceAll('半个小时', '半小时');
int? _minutes(String text) {
  final v = _compactDuration(text);
  if (v == '半小时') return 30;
  if (v == '一刻钟') return 15;
  final m = _durationPattern.firstMatch(v);
  if (m == null || m[0] != v) return int.tryParse(v);
  if (m[3] != null) return _number(m[3]!);
  final h = double.tryParse(m[1]!) ?? _number(m[1]!);
  final extra = m[2] == null
      ? 0
      : m[2] == '半'
      ? 30
      : _number(m[2]!.replaceAll(RegExp('分钟?'), ''));
  return h == null || extra == null ? null : (h * 60).round() + extra;
}

// In a batch, inspect only the row's verified excerpt.
class _NoticeTimes {
  final days = <String>{};
  final clocks = <String>{};
  final durations = <int>{};
  final String text;
  _NoticeTimes(this.text, AiContext context) {
    for (final m in RegExp(
      r'\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?|\d{1,2}月\d{1,2}[日号]|[一二两三四五六七八九十0-9]{1,3}天[前后]|'
      "${_days.keys.join('|')}|$_weekday",
    ).allMatches(text)) {
      final day = context.resolve(_normalizeField('date', m[0]!));
      if (day != null) days.add(day);
    }
    final normalized = text.replaceAll('今晚', '晚上').replaceAll('明晚', '晚上');
    for (final m in _clockPattern.allMatches(normalized)) {
      if (m.end < normalized.length &&
          RegExp(r'[0-9]').hasMatch(normalized[m.end])) {
        continue;
      }
      final value = _clock(m[0]!);
      if (value != null) clocks.add(value);
    }
    final compact = _compactDuration(text);
    for (final m in _durationPattern.allMatches(compact)) {
      if (RegExp(
            r'(提前|提醒|延后|推迟|延迟|倒计时)[:：]?$',
          ).hasMatch(compact.substring(0, m.start)) ||
          RegExp(r'^(前|后)').hasMatch(compact.substring(m.end))) {
        continue;
      }
      final minutes = _minutes(m[0]!);
      if (minutes != null) durations.add(minutes);
    }
  }

  void fill(Map<String, String> f, Set<String> unsure, AiKind kind) {
    void put(String key, String? value) {
      if (value == null || value.isEmpty || value.length > 500) return;
      f[key] = value;
      unsure.remove(key);
    }

    if (!RegExp(r'第[0-9一二三四五六七八九十]+(?:教学)?周|转发|原通知|发送于').hasMatch(text)) {
      put('date', days.singleOrNull);
    }
    if (kind == AiKind.schedule && f['title'] != null) {
      final title = f['title']!
          .replaceFirst(RegExp(r'^(?:临时)?(?:召开|举行|开展)'), '')
          .replaceFirst(RegExp(r'通知$'), '')
          .trim();
      if (title.length >= 2 && text.contains(title)) put('title', title);
    }
    if (RegExp('或者|或是|二选一|待确认|时间待定').hasMatch(text) && clocks.length > 1) {
      unsure.add('start');
      return;
    }
    if (f['allDay'] != 'true' &&
        (kind == AiKind.todo || !RegExp('截止|结束时间|结束时刻').hasMatch(text))) {
      put('start', clocks.singleOrNull);
    }
    if (kind == AiKind.todo) return;
    if (clocks.length == 2 &&
        RegExp(
          r'(?:点|分|半|:\d\d|：\d\d)\s*(?:至|到|[-~—–～])\s*(?:次日|翌日)?\s*(?:下午|晚上|上午|凌晨)?[0-9一二三四五六七八九十]',
        ).hasMatch(text)) {
      put('start', clocks.first);
      var finish = clocks.last;
      if (RegExp(
            r'(?:下午|晚上|傍晚|晚).{0,8}(?:到|至|[-~—–～]) *[一二三四五六七八九十0-9]',
          ).hasMatch(text) &&
          aiMinute(clocks.first, allowDayEnd: true)! >= 12 * 60 &&
          aiMinute(finish, allowDayEnd: true)! < 12 * 60 &&
          int.parse(finish.substring(0, 2)) >
              int.parse(clocks.first.substring(0, 2)) - 12) {
        finish = aiClock(DateTime.utc(2000, 1, 1, 12, aiMinute(finish)!));
      }
      put('end', finish);
    }
    if (f['start'] != null && f['end'] == null && f['allDay'] != 'true') {
      if (durations.length > 1) unsure.add('duration');
      if (durations.singleOrNull case final minutes?) {
        put('duration', '$minutes');
        unsure.remove('end');
      }
    }
    if (f['end'] != null &&
        f['start'] != null &&
        durations.singleOrNull != null &&
        RegExp('时长|持续|历时').hasMatch(text)) {
      put('duration', durations.single.toString());
    }
    for (final entry in {
      'location': r'(?:地点|地址|场地)',
      'notes': r'(?:[^\n：:]{0,6}议题|议程|备注|会议内容|主要内容)',
    }.entries) {
      final matches = RegExp(
        r'(?:^|\n) *' + entry.value + r'[:：] *([^\n]+)',
      ).allMatches(text);
      final value = matches.singleOrNull?[1]?.trim();
      if (entry.key == 'notes' &&
          value != null &&
          f['notes'] != null &&
          f['notes']!.contains(value)) {
        continue;
      }
      put(entry.key, value);
    }
  }
}
