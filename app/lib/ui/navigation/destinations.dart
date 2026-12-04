import 'package:flutter/material.dart';

enum Destination {
  today('今日', Icons.home_outlined),
  calendar('日历', Icons.calendar_month_outlined),
  todo('待办', Icons.fact_check_outlined),
  academics('学业总览', Icons.school_outlined),
  grades('成绩档案', Icons.receipt_long_outlined),
  analysis('学业分析', Icons.bar_chart_outlined),
  prediction('绩点预测', Icons.calculate_outlined),
  target('目标规划', Icons.flag_outlined),
  settings('设置', Icons.settings_outlined);

  const Destination(this.title, this.icon);

  final String title;
  final IconData icon;
  String get mobileLabel => this == academics ? '学业' : title;

  static const mobile = [today, calendar, todo, academics, settings];
  static const academicChildren = [grades, analysis, prediction, target];
}

enum QuickAction {
  ai('AI 智能录入', Icons.auto_awesome_outlined),
  todo('新建待办', Icons.check_box_outlined),
  schedule('新建日程', Icons.calendar_today_outlined),
  exam('新建考试', Icons.school_outlined),
  course('添加课程', Icons.playlist_add);

  const QuickAction(this.title, this.icon);

  final String title;
  final IconData icon;
}
