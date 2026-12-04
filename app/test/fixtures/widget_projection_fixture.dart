// 固定夹具：一份可复核的"那一天的课表 + 事项表"。
//
// 时间基准 2026-12-01（周二）09:35。选这个时刻是为了同时覆盖：
//   - 一条**进行中**日程（09:00–09:50）
//   - 一条**四小时内**日程（11:00）
//   - 一条**四小时外**日程（16:00）
//   - 一门**四小时内**的真实课程（10:00，来自 AcademicSnapshot，不是手工造的日程）
//   - 下午的考试（14:30）：用来验证考试的锚点是"最近未来考试"而非现在
//   - 逾期 / 今天 / 三天后 / 无截止 四类待办

import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/local_item.dart';

final baseNow = DateTime(2026, 12, 1, 9, 35);

int _ms(DateTime local) => local.millisecondsSinceEpoch;

String _day(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-'
    '${local.month.toString().padLeft(2, '0')}-'
    '${local.day.toString().padLeft(2, '0')}';

DateTime _at(int month, int day, int hour, int minute) =>
    DateTime(2026, month, day, hour, minute);

LocalItem schedule({
  required String id,
  required String title,
  DateTime? start,
  DateTime? end,
  bool allDay = false,
  String? civilDate,
  String? location,
  int? color,
}) => LocalItem(
  id: id,
  kind: ItemKind.schedule,
  title: title,
  source: ItemSource.manual,
  precision: start == null ? TimePrecision.date : TimePrecision.minute,
  completeness: DataCompleteness.complete,
  updatedAtUtcMs: 1764550000000,
  civilDate: civilDate ?? _day(start ?? _at(12, 1, 0, 0)),
  startsAtUtcMs: start == null ? null : _ms(start),
  endsAtUtcMs: end == null ? null : _ms(end),
  allDay: allDay,
  location: location,
  color: color,
);

LocalItem exam({
  required String id,
  required String title,
  required DateTime day,
  DateTime? start,
  DateTime? end,
  String? location,
}) => LocalItem(
  id: id,
  kind: ItemKind.exam,
  title: title,
  source: ItemSource.manual,
  precision: start == null ? TimePrecision.date : TimePrecision.minute,
  completeness: DataCompleteness.complete,
  updatedAtUtcMs: 1764550000000,
  civilDate: _day(day),
  startsAtUtcMs: start == null ? null : _ms(start),
  endsAtUtcMs: end == null ? null : _ms(end),
  location: location,
);

LocalItem todo({
  required String id,
  required String title,
  DateTime? due,
  bool completed = false,
  int? color,
}) => LocalItem(
  id: id,
  kind: ItemKind.todo,
  title: title,
  source: ItemSource.manual,
  precision: due == null ? TimePrecision.unknown : TimePrecision.minute,
  completeness: DataCompleteness.complete,
  updatedAtUtcMs: 1764550000000,
  civilDate: due == null ? null : _day(due),
  startsAtUtcMs: due == null ? null : _ms(due),
  color: color,
  completions: completed ? {'': 1764550000000} : const {},
);

/// 默认事项表：4 类实况一次全覆盖。
List<LocalItem> defaultItems() => [
  // 已结束：必须被剔除
  schedule(
    id: 's-ended',
    title: '晨读',
    start: _at(12, 1, 8, 0),
    end: _at(12, 1, 8, 45),
  ),
  // 进行中
  schedule(
    id: 's-running',
    title: '小组讨论',
    start: _at(12, 1, 9, 0),
    end: _at(12, 1, 9, 50),
    location: '教西A101',
    color: 0xFF6C7BFF,
  ),
  // 四小时内
  schedule(
    id: 's-soon',
    title: '实验课补做',
    start: _at(12, 1, 11, 0),
    end: _at(12, 1, 12, 0),
    location: '实验楼B204',
  ),
  // 四小时外
  schedule(
    id: 's-late',
    title: '社团活动',
    start: _at(12, 1, 16, 0),
    end: _at(12, 1, 17, 0),
  ),
  // 全天：不给时刻，验证 allDay 形态
  schedule(
    id: 's-allday',
    title: '校运会报名截止',
    allDay: true,
    civilDate: '2026-12-01',
  ),
  // 考试：今天下午（锚点）
  exam(
    id: 'e-calc',
    title: '高等数学期末',
    day: _at(12, 1, 0, 0),
    start: _at(12, 1, 14, 30),
    end: _at(12, 1, 16, 30),
    location: '教西B301',
  ),
  // 考试：明天（14:30+4h=18:30，明天 09:00 在窗外）
  exam(
    id: 'e-circuit',
    title: '电路基础期末',
    day: _at(12, 2, 0, 0),
    start: _at(12, 2, 9, 0),
    end: _at(12, 2, 11, 0),
  ),
  // 考试：四天后
  exam(id: 'e-english', title: '大学英语期末', day: _at(12, 5, 0, 0)),
  // 待办：逾期
  todo(id: 't-overdue', title: '交实验报告', due: _at(11, 30, 20, 0)),
  // 待办：今天四小时内
  todo(id: 't-soon', title: '打印复习资料', due: _at(12, 1, 12, 0)),
  // 待办：三天后
  todo(id: 't-soon7', title: '预约图书馆研讨间', due: _at(12, 3, 18, 0)),
  // 待办：无截止
  todo(id: 't-undated', title: '整理错题本'),
  // 待办：已完成（必须被剔除）
  todo(id: 't-done', title: '交作业', due: _at(12, 1, 10, 0), completed: true),
];

// ---------------------------------------------------------------- 学业投影

final termRecord = AcademicRecord<AcademicTerm>(
  id: 'term-2026a',
  data: AcademicTerm(
    season: TermSeason.autumn,
    dates: DayRange(DateTime.utc(2026, 9, 7), DateTime.utc(2027, 1, 17)),
    firstWeek: DateTime.utc(2026, 9, 7),
    weekCount: 18,
  ),
  createdAt: 1764550000000,
  updatedAt: 1764550000000,
  revision: 1,
);

final courseRecords = <AcademicRecord>[
  AcademicRecord<CourseDetails>(
    id: 'c-algebra',
    termId: 'term-2026a',
    data: const CourseDetails(
      name: '高等数学',
      code: 'MATH101',
      teacher: '王老师',
      credits: 4,
      campus: '长安校区',
      location: '教西A305',
      color: 0xFF4C6FFF,
    ),
    createdAt: 1764550000000,
    updatedAt: 1764550000000,
    revision: 1,
  ),
  // 周二 10:00–11:40，落在四小时窗口内
  AcademicRecord<CoursePattern>(
    id: 'p-algebra',
    termId: 'term-2026a',
    parentId: 'c-algebra',
    data: CoursePattern(
      weekday: DateTime.tuesday,
      weeks: TeachingWeeks(1, 18),
      time: const LessonTime.clock(600, 700),
      campus: '长安校区',
      location: '教西A305',
    ),
    createdAt: 1764550000000,
    updatedAt: 1764550000000,
    revision: 1,
  ),
  AcademicRecord<CourseDetails>(
    id: 'c-circuit',
    termId: 'term-2026a',
    data: const CourseDetails(name: '电路基础', code: 'EE201', credits: 3),
    createdAt: 1764550000000,
    updatedAt: 1764550000000,
    revision: 1,
  ),
  // 周二 14:00–15:40，落在四小时窗口外
  AcademicRecord<CoursePattern>(
    id: 'p-circuit',
    termId: 'term-2026a',
    parentId: 'c-circuit',
    data: CoursePattern(
      weekday: DateTime.tuesday,
      weeks: TeachingWeeks(1, 18),
      time: const LessonTime.clock(840, 940),
      location: '教西B105',
    ),
    createdAt: 1764550000000,
    updatedAt: 1764550000000,
    revision: 1,
  ),
];

AcademicSnapshot defaultAcademic() =>
    AcademicSnapshot([termRecord, ...courseRecords]);

/// 后台同步模拟：另一端新增一条待办 + 一条日程，更新指纹与候选集。
List<LocalItem> afterBackgroundSync() => [
  ...defaultItems(),
  LocalItem(
    id: 't-synced',
    kind: ItemKind.todo,
    title: '小组作业分工（同步新增）',
    source: ItemSource.manual,
    precision: TimePrecision.minute,
    completeness: DataCompleteness.complete,
    updatedAtUtcMs: 1764580000000,
    civilDate: '2026-12-01',
    startsAtUtcMs: _ms(_at(12, 1, 13, 0)),
  ),
  LocalItem(
    id: 's-synced',
    kind: ItemKind.schedule,
    title: '助教答疑（同步新增）',
    source: ItemSource.manual,
    precision: TimePrecision.minute,
    completeness: DataCompleteness.complete,
    updatedAtUtcMs: 1764580000000,
    civilDate: '2026-12-01',
    startsAtUtcMs: _ms(_at(12, 1, 12, 30)),
    endsAtUtcMs: _ms(_at(12, 1, 13, 0)),
    location: '教西A101',
  ),
];
