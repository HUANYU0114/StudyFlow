import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/demo_identity.dart';
import 'package:studyflow/domain/item_timing.dart';
import 'package:studyflow/domain/local_item.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';

enum DemoScenario {
  basic('常规事项'),
  busy('大量事项与状态变化'),
  empty('空状态'),
  completed('全部完成与历史恢复');

  const DemoScenario(this.label);
  final String label;
}

class DemoData {
  const DemoData(this.database);

  final StudyFlowDatabase database;

  Future<bool> load(
    DateTime now, {
    DemoScenario scenario = DemoScenario.basic,
    bool reload = false,
  }) => database.transaction(() async {
    const termId = demoTermId;
    const yearId = '${demoPrefix}year';
    final existing = await (database.select(
      database.academicRecords,
    )..where((row) => row.id.equals(termId))).getSingleOrNull();
    if (existing != null && !reload) return false;
    final repository = AcademicRepository(database);
    final wasBrowsing =
        (await repository.read()).preferences.browsingTermId == termId;
    if (reload) await clear();
    final today = civilDay(now);
    final monday = shiftDay(today, 1 - today.weekday);
    final first = shiftDay(monday, -14);
    final stamp = now.millisecondsSinceEpoch;

    Future<void> academic(
      String id,
      AcademicData data, {
      String? parent,
      String? term,
    }) => database
        .into(database.academicRecords)
        .insert(
          AcademicRow(
            id: id,
            termId: term,
            parentId: parent,
            kind: data.kind,
            source: ItemSource.manual,
            payload: jsonEncode(data.toJson()),
            createdAt: stamp,
            updatedAt: stamp,
            revision: 1,
          ),
        );

    await academic(yearId, AcademicYear(first.year));
    await academic(
      termId,
      AcademicTerm(
        season: TermSeason.autumn,
        dates: DayRange(first, shiftDay(first, 55)),
        firstWeek: first,
        weekCount: 8,
      ),
      parent: yearId,
    );
    if (wasBrowsing) await repository.setBrowsing(termId);
    if (scenario == DemoScenario.empty) return true;
    const names = [
      '大学物理',
      '工程制图',
      '程序设计',
      '高等数学',
      '英语阅读',
      '电路基础',
      '材料导论',
      '信息检索',
    ];
    for (
      var course = 0;
      scenario != DemoScenario.completed && course < names.length;
      course++
    ) {
      final courseId = '${demoPrefix}course-$course';
      await academic(
        courseId,
        CourseDetails(
          name: names[course],
          campus: changAnCampus,
          teacher: '示例教师 ${course + 1}',
          location: '教学楼 ${101 + course}',
        ),
        parent: null,
        term: termId,
      );
      for (
        var group = 0;
        group <
            (course < 4
                ? 4
                : course == 7
                ? 2
                : 3);
        group++
      ) {
        final ordinal = course * 4 + group;
        final parity = group < 3
            ? WeekParity.all
            : course.isEven
            ? WeekParity.odd
            : WeekParity.even;
        final weekday = ordinal % 7 + 1;
        final period = (ordinal ~/ 7) * 2 + 1;
        await academic(
          '${demoPrefix}pattern-$course-$group',
          CoursePattern(
            weekday: weekday,
            weeks: TeachingWeeks(1, 8, parity: parity),
            time: course == 3 && group == 0
                ? const LessonTime.clock(540, 680)
                : course == 1 && group == 0
                ? const LessonTime.clock(465, 505)
                : LessonTime.periods(period, period + 1),
            location: group == 1 ? '实验楼 ${201 + course}' : null,
          ),
          parent: courseId,
          term: termId,
        );
      }
    }

    Future<void> item(
      int id,
      ItemKind kind,
      String title,
      int offset, {
      int? start,
      int? end,
      bool allDay = false,
      String? course,
      DateTime? startsAt,
      DateTime? endsAt,
      bool done = false,
      bool repeating = false,
    }) async {
      final day = startsAt == null
          ? shiftDay(today, offset)
          : civilDay(startsAt);
      int? timestamp(int? minute) => minute == null
          ? null
          : DateTime(
              day.year,
              day.month,
              day.day,
              minute ~/ 60,
              minute % 60,
            ).millisecondsSinceEpoch;
      await database
          .into(database.localItems)
          .insert(
            LocalItemsCompanion.insert(
              id: '$demoPrefix$id',
              kind: kind,
              title: '示例 · $title',
              source: ItemSource.manual,
              precision: start == null && startsAt == null && endsAt == null
                  ? TimePrecision.date
                  : TimePrecision.minute,
              civilDate: Value(civilKey(day)),
              startsAtUtcMs: Value(
                startsAt?.millisecondsSinceEpoch ?? timestamp(start),
              ),
              endsAtUtcMs: Value(
                endsAt?.millisecondsSinceEpoch ?? timestamp(end),
              ),
              allDay: Value(allDay),
              courseId: Value(course),
              completeness: DataCompleteness.complete,
              updatedAtUtcMs: stamp,
              createdAtUtcMs: Value(stamp),
              location: Value(kind == ItemKind.todo ? null : '综合楼 203'),
              repeat: Value(repeating ? RepeatFrequency.daily : null),
              repeatStartMinute: Value(
                repeating && startsAt != null
                    ? startsAt.hour * 60 + startsAt.minute
                    : null,
              ),
              completions: Value(
                done
                    ? jsonEncode({repeating ? civilKey(day) : '': stamp})
                    : '{}',
              ),
            ),
          );
    }

    final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    DateTime relative(int offset) => minute.add(Duration(minutes: offset));
    if (scenario == DemoScenario.completed) {
      await item(1, ItemKind.exam, '已结束考试', 0, endsAt: minute);
      for (var i = 0; i < 5; i++) {
        await item(10 + i, ItemKind.todo, '已完成待办 ${i + 1}', 0, done: true);
      }
      return true;
    }

    await item(
      1,
      ItemKind.exam,
      '物理随堂测验',
      0,
      startsAt: relative(35),
      endsAt: relative(80),
    );
    await item(2, ItemKind.exam, '数学阶段考试', 2, start: 570, end: 690);
    await item(
      3,
      ItemKind.todo,
      '提交预习笔记',
      0,
      start: 1320,
      course: '${demoPrefix}course-0',
    );
    await item(4, ItemKind.todo, '领取借阅书籍', 0);
    await item(5, ItemKind.todo, '独立练习', 3);
    await item(
      6,
      ItemKind.schedule,
      '小组讨论',
      0,
      startsAt: relative(-5),
      endsAt: relative(12),
    );
    await item(7, ItemKind.schedule, '资料整理日', 0, allDay: true);
    await item(8, ItemKind.schedule, '实验室预约待定', 0);
    await item(9, ItemKind.schedule, '项目答疑', 1, start: 910, end: 970);
    final courseStart = relative(8);
    await academic(
      '${demoPrefix}pattern-relative',
      CoursePattern(
        singleDate: civilDay(courseStart),
        time: LessonTime.clock(
          courseStart.hour * 60 + courseStart.minute,
          (courseStart.hour * 60 + courseStart.minute + 40).clamp(1, 1440),
        ),
      ),
      parent: '${demoPrefix}course-0',
      term: termId,
    );
    await item(10, ItemKind.todo, '逾期提交实验报告', -1, startsAt: relative(-60));
    await item(
      11,
      ItemKind.todo,
      '每日复习',
      -1,
      startsAt: relative(-1440),
      repeating: true,
    );
    await item(12, ItemKind.todo, '已核对课程安排', 0, done: true);
    if (scenario == DemoScenario.busy) {
      await item(
        13,
        ItemKind.schedule,
        '即将结束的重叠事项',
        0,
        startsAt: relative(-8),
        endsAt: relative(1),
      );
      await item(
        14,
        ItemKind.schedule,
        '一分钟后开始',
        0,
        startsAt: relative(1),
        endsAt: relative(30),
      );
      for (var i = 0; i < 12; i++) {
        await item(
          30 + i,
          ItemKind.schedule,
          '长标题日程 ${i + 1} · 项目复盘、实验数据核对与下一阶段课堂汇报准备',
          0,
          startsAt: relative(i + 2),
          endsAt: relative(i + 45),
        );
        await item(
          50 + i,
          ItemKind.todo,
          '验收待办 ${i + 1} · 核查长标题和滚动边界',
          0,
          startsAt: relative(i * 4),
        );
        if (i < 5) {
          await item(
            70 + i,
            ItemKind.exam,
            '批量验收考试 ${i + 1}',
            0,
            startsAt: relative(25 + i * 10),
            endsAt: relative(60 + i * 10),
          );
        }
      }
    }
    return true;
  });

  Future<void> clear() => database.transaction(() async {
    final repository = AcademicRepository(database);
    if (isDemoRecord((await repository.read()).preferences.browsingTermId)) {
      await repository.setBrowsing(null);
    }
    await (database.delete(database.localItems)..where(
          (row) => row.id.substr(1, demoPrefix.length).equals(demoPrefix),
        ))
        .go();
    await (database.delete(database.academicRecords)..where(
          (row) => row.id.substr(1, demoPrefix.length).equals(demoPrefix),
        ))
        .go();
  });
}
