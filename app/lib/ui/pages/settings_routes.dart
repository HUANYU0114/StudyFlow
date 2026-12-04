import 'package:flutter/material.dart';

import '../../domain/item_timing.dart';
import 'widget_settings_page.dart';
import 'reminder_settings_page.dart';
import 'academic_page.dart';
import 'ai_settings_page.dart';
import 'cloud_sync_page.dart';
import 'education_settings_page.dart';
import 'learning_page.dart';

enum SettingsModule {
  runtime('应用运行', Icons.power_settings_new_rounded),
  widget('桌面组件', Icons.widgets_outlined),
  reminders('通知与提醒', Icons.notifications_outlined),
  calendar('课表、学期与作息', Icons.calendar_view_week_outlined),
  education('教务接入', Icons.school_outlined),
  gradeRules('绩点计算规则', Icons.calculate_outlined),
  sync('云同步', Icons.cloud_outlined),
  ai('AI 服务', Icons.auto_awesome_outlined);

  const SettingsModule(this.title, this.icon);
  final String title;
  final IconData icon;
}

Future<void> openSettingsModule(
  BuildContext context,
  SettingsModule module, {
  DateTime? now,
  DateTime? date,
  String? termId,
}) {
  final time = now ?? DateTime.now();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: RouteSettings(name: '/settings/${module.name}'),
      builder: (_) => switch (module) {
        SettingsModule.calendar => CalendarSettingsPage(
          date: date ?? civilDay(time),
          now: time,
          termId: termId,
        ),
        SettingsModule.education => const EducationSettingsPage(),
        SettingsModule.gradeRules => const GpaRulesPage(),
        SettingsModule.sync => const CloudSyncPage(),
        SettingsModule.ai => const AiSettingsPage(),
        SettingsModule.runtime => const WidgetSettingsPage(runtimeOnly: true),
        SettingsModule.widget => const WidgetSettingsPage(),
        SettingsModule.reminders => const ReminderSettingsPage(),
      },
    ),
  );
}
