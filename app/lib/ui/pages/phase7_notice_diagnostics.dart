import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/windows_reminder_runtime.dart';
import '../../data/local_database.dart';
import '../../data/notice_repository.dart';
import '../../domain/academic.dart';
import '../../domain/business_notice.dart';
import '../../domain/course_notices.dart';
import '../../domain/item_timing.dart';
import '../../domain/local_item.dart';
import '../../domain/notice_changes.dart';
import 'notice_center_page.dart';

Future<void> scheduleTestNotification() async {
  if (Platform.isAndroid) {
    await const MethodChannel(
      'app.studyflow.mobile/reminders',
    ).invokeMethod<void>('testInOneMinute');
  } else if (Platform.isWindows) {
    await Future<void>.delayed(const Duration(minutes: 1));
    await WindowsReminderRuntime.postTestNotification('学序 · 一分钟测试提醒');
  }
}

Future<void> showNoticeScenarios(BuildContext context) async {
  final kind = await showDialog<NoticeKind>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('教务通知测试'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 10),
          child: Text('选择模拟变化。系统通知和演练记录使用测试数据。'),
        ),
        for (final (kind, label) in [
          (NoticeKind.grades, '模拟发布新成绩'),
          (NoticeKind.exam, '模拟考试地点变更'),
          (NoticeKind.course, '模拟课程调整'),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, kind),
            child: Text(label),
          ),
      ],
    ),
  );
  if (kind == null || !context.mounted) return;
  final database = StudyFlowDatabase(NativeDatabase.memory());
  try {
    final repository = NoticeRepository(database);
    final now = DateTime.now();
    final notices = preNoticeScenarios(
      now,
    ).where((notice) => notice.kind == kind).toList();
    await repository.merge(notices, now);
    if (!context.mounted) return;
    var delivery = '请点击测试记录打开详情。';
    if (notices.isNotEmpty) {
      try {
        if (Platform.isAndroid) {
          await const MethodChannel(
            'app.studyflow.mobile/reminders',
          ).invokeMethod<void>('educationTest', kind.name);
        } else if (Platform.isWindows) {
          await WindowsReminderRuntime.postTestNotification(
            '学序测试 · ${notices.first.title}',
          );
        }
        delivery = '已请求系统显示测试通知，可点击通知检查回执。';
      } catch (_) {
        delivery = '系统通知未能投递，请核对通知权限。下方仍可查看演练记录。';
      }
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (dialog) => NoticeCenterPage(
          exerciseMessage: delivery,
          repository: repository,
          onOpen: (notice) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('已打开测试记录 · ${notice.title}')),
            );
          },
        ),
      ),
    );
  } finally {
    await database.close();
  }
}

List<BusinessNotice> preNoticeScenarios(DateTime now) {
  final day = shiftDay(civilDay(now), 1);
  final monday = shiftDay(day, 1 - day.weekday);
  final stamp = now.millisecondsSinceEpoch;
  AcademicRecord<T> record<T extends AcademicData>(
    String id,
    T value, {
    String? parent,
    String? term = 'pre-term',
  }) => AcademicRecord<T>(
    id: id,
    data: value,
    termId: term,
    parentId: parent,
    createdAt: stamp,
    updatedAt: stamp,
    revision: 1,
  );
  final base = [
    record(
      'pre-term',
      AcademicTerm(
        season: TermSeason.autumn,
        dates: DayRange(monday, shiftDay(monday, 13)),
        firstWeek: monday,
        weekCount: 2,
      ),
      term: null,
    ),
    record('pre-course', CourseDetails(name: '合成课程'), parent: null),
    record(
      'pre-pattern',
      CoursePattern(
        weekday: day.weekday,
        weeks: TeachingWeeks(1, 1),
        time: const LessonTime.clock(600, 660),
      ),
      parent: 'pre-course',
    ),
  ];
  final before = AcademicSnapshot(base);
  List<BusinessNotice> course(AdjustmentKind kind) => courseChanges(
    before: before,
    after: AcademicSnapshot([
      ...base,
      record(
        'pre-adjustment',
        CourseAdjustment(
          type: kind,
          scope: AdjustmentScope(ScopeKind.single, date: day),
          baseRevision: 1,
          baseCourseId: 'pre-course',
          target: kind == AdjustmentKind.change ? shiftDay(day, 1) : null,
        ),
        parent: 'pre-pattern',
      ),
    ]),
    termId: 'pre-term',
    now: now,
    explicitCancellation: kind == AdjustmentKind.cancel,
  );

  LocalItem exam(String room) => LocalItem(
    id: 'pre-exam',
    kind: ItemKind.exam,
    title: '合成考试',
    source: ItemSource.official,
    sourceRecordId: 'pre-exam-official',
    precision: TimePrecision.minute,
    completeness: DataCompleteness.complete,
    civilDate: civilKey(day),
    startsAtUtcMs: day.add(const Duration(hours: 9)).millisecondsSinceEpoch,
    endsAtUtcMs: day.add(const Duration(hours: 11)).millisecondsSinceEpoch,
    location: room,
    updatedAtUtcMs: stamp,
  );
  return [
    ...gradeNotices(
      ImportedGradeSheet('pre-term', []),
      ImportedGradeSheet('pre-term', [
        {'key': 'pre-grade', 'name': '合成成绩课程', 'numeric': 91},
      ]),
      now,
      partial: false,
    ),
    ...course(AdjustmentKind.change),
    ...course(AdjustmentKind.cancel),
    ?officialExamNotice(
      exam('测试 A101'),
      exam('测试 B202'),
      now,
      hadBaseline: true,
    ),
  ];
}
