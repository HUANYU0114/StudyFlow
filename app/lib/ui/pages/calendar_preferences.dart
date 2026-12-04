import 'package:flutter/material.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';

const calendarDisplayTypes = {
  CalendarBusinessKind.course: '课程',
  CalendarBusinessKind.schedule: '日程',
  CalendarBusinessKind.exam: '考试',
  CalendarBusinessKind.todo: '待办',
};

Set<String> calendarFilters(AcademicPreferences preferences) =>
    preferences.calendarFilters?.toSet() ??
    {...calendarDisplayTypes.keys.map((kind) => kind.name), 'monthCourses'};

Future<Set<String>?> pickCalendarFilters(
  BuildContext dialogContext,
  Set<String> current,
) async {
  final draft = {...current};
  final saved = await showDialog<Set<String>>(
    context: dialogContext,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('事项筛选'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (key, label) in [
                for (final entry in calendarDisplayTypes.entries)
                  (entry.key.name, entry.value),
                ('monthCourses', '月历显示课程圆点'),
              ])
                CheckboxListTile(
                  value: draft.contains(key),
                  title: Text(label),
                  onChanged: (on) =>
                      update(() => on! ? draft.add(key) : draft.remove(key)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  return saved;
}
