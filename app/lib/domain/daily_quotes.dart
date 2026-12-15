enum TodayQuoteKind { agenda, agendaWithTasks, finished, todo }

List<(String, String)> statementsForDay(TodayQuoteKind kind) => switch (kind) {
  TodayQuoteKind.agenda => const [
    ('此间无事，光阴由己。', 'The rest of the day is yours.'),
    ('日程留白，且听窗外。', 'An open calendar, a moment by the window.'),
    ('今天的日历，空着一页。', 'There is a blank page in today’s calendar.'),
  ],
  TodayQuoteKind.agendaWithTasks => const [
    ('今天的日历，空着一页。', 'There is a blank page in today’s calendar.'),
    ('日程暂空，清单还在。', 'The calendar is clear. The list is still here.'),
    ('今日没有约定的时间。', 'There are no appointments today.'),
  ],
  TodayQuoteKind.finished => const [
    ('日程告一段落，歇一刻也好。', 'The schedule is done. Take a moment.'),
    ('末项日程已过，且慢些走。', 'The last appointment has passed. No need to rush.'),
    ('日程已收尾，天色还早。', 'The calendar is closed for today. There is still time.'),
  ],
  TodayQuoteKind.todo => const [
    ('清单已合，笔可暂搁。', 'The list is done. Put down the pen for a while.'),
    ('今日待办，到此为止。', 'That is all for today’s list.'),
    ('清单里的事，已逐一做完。', 'Everything on this list has been checked off.'),
  ],
};

int _rotation(DateTime day, int count) {
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(2020)).inDays;
  return days % count;
}

(String, String) todayStatement(DateTime day, TodayQuoteKind kind) {
  final options = statementsForDay(kind);
  return options[_rotation(day, options.length)];
}

// Only use empty-agenda messages when the full feed is actually empty.
// A widget may hide modules, show a future exam or have items off screen.
List<String> widgetStatements(DateTime day, {required bool empty}) {
  final options = empty
      ? [for (final pair in statementsForDay(TodayQuoteKind.agenda)) pair.$1]
      : const ['积跬步，至千里。', '读书不觉已春深。', '欲穷千里目，更上一层楼。', '纸上得来终觉浅，绝知此事要躬行。'];
  final offset = _rotation(day, options.length);
  return [...options.skip(offset), ...options.take(offset)];
}
