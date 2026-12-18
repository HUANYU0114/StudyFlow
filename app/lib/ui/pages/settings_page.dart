import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/release_updates.dart';
import '../design/theme.dart';
import 'about_page.dart';
import 'academic_page.dart';
import 'education_import_page.dart';
import 'package:flutter/services.dart';
import 'appearance_settings_page.dart';
import 'business_backup_page.dart';
import 'grades_page.dart';
import 'settings_routes.dart';
import 'reminder_settings_page.dart';
import 'education_settings_page.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.now});

  final DateTime? now;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<SettingsPage> {
  final search = TextEditingController();
  final focus = FocusNode();
  final directoryFocus = FocusNode(skipTraversal: true);
  void openEntry(VoidCallback action) {
    directoryFocus.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    action();
  }

  void clearSearch() {
    setState(search.clear);
    focus.unfocus();
  }

  @override
  void dispose() {
    directoryFocus.dispose();
    focus.dispose();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = defaultTargetPlatform == TargetPlatform.windows;
    final hasUpdate = ref.watch(
      releaseUpdatesProvider.select((state) => state.update != null),
    );
    void open(SettingsModule module) =>
        openSettingsModule(context, module, now: widget.now);
    void push(String path, Widget page) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: '/settings/$path'),
        builder: (_) => page,
      ),
    );
    final groups = <String, List<_SettingEntry>>{
      '学习与提醒': [
        ('calendar', '课表与日历', '学期、作息与校历', () => open(SettingsModule.calendar)),
        (
          'reminders',
          '通知与提醒',
          '提醒时间、通知权限与变更消息',
          () => open(SettingsModule.reminders),
        ),
        (
          'education',
          '教务接入',
          '翱翔门户、导入与自动更新',
          () => open(SettingsModule.education),
        ),
        ('ai', 'AI 服务', '模型连接与智能录入', () => open(SettingsModule.ai)),
      ],
      '外观与设备': [
        (
          'appearance',
          '外观与个性化',
          '主题、配色与动效',
          () => push('appearance', const AppearanceSettingsPage()),
        ),
        (
          'widget',
          '桌面组件',
          desktop ? 'Windows 桌面抽屉' : '桌面小组件的内容与样式',
          () => open(SettingsModule.widget),
        ),
        if (desktop)
          ('runtime', '应用运行', '开机启动、后台与退出', () => open(SettingsModule.runtime)),
      ],
      '数据与应用': [
        ('sync', '云同步', 'WebDAV、设备与恢复密钥', () => open(SettingsModule.sync)),
        (
          'backup',
          '本地备份与恢复',
          '导出到文件，或从备份恢复',
          () => push('data/backup', const BusinessBackupPage()),
        ),
        (
          'local-grades',
          '本地成绩导入',
          '从文件预览并导入成绩',
          () => openLocalGradeImport(context),
        ),
        (
          'about',
          '关于学序',
          hasUpdate ? '有新版本可下载' : '版本更新与开源许可',
          () => push('about', const AboutPage()),
        ),
      ],
    };
    final shortcuts = <_SettingEntry>[
      (
        'permission',
        '系统通知权限',
        desktop ? '通知与提醒 · 系统通知' : '通知与提醒 · 自启动、后台耗电与精确闹钟',
        () => push(
          'reminders/permission',
          const ReminderSettingsPage.permissions(),
        ),
      ),
      (
        'timing',
        '定时提醒',
        '通知与提醒 · 提前时间、课程、考试、待办与日程',
        () => push('reminders/timing', const ReminderSettingsPage.timing()),
      ),
      (
        'business',
        '业务变化通知',
        '通知与提醒 · 成绩与调课',
        () => push('reminders/business', const ReminderSettingsPage.business()),
      ),
      (
        'remote',
        '跨设备变更通知',
        '通知与提醒 · 同步消息',
        () => push('reminders/sync', const ReminderSettingsPage.remote()),
      ),
      (
        'test',
        '发送测试提醒',
        '通知与提醒 · 检查投递',
        () => push('reminders/test', const ReminderSettingsPage.test()),
      ),
      (
        'login',
        '官方登录',
        '教务接入 · 翱翔门户与认证',
        () => push('education/login', const EducationSettingsPage.login()),
      ),
      (
        'automatic',
        '教务自动更新',
        '教务接入 · 更新周期与状态',
        () => push(
          'education/automatic',
          const EducationSettingsPage.automatic(),
        ),
      ),
      (
        'import',
        '手动导入教务数据',
        '课表、考试与成绩',
        () => push('education/import', const EducationImportPage()),
      ),
      for (final (mode, title, keywords) in [
        (CalendarManagement.terms, '学期管理', '开学日期、教学周'),
        (CalendarManagement.courses, '课程管理', '排课与课程信息'),
        (CalendarManagement.bells, '校区与作息', '上课时间、下课时间与节次'),
        (CalendarManagement.school, '校历与特殊日期', '放假、调休与补课'),
      ])
        (
          'planner-${mode.name}',
          title,
          keywords,
          () => push(
            'calendar/${mode.name}',
            AcademicPlannerPage(section: mode, title: title),
          ),
        ),
      ('gpa', '绩点计算规则', '学业 · GPA 与成绩', () => open(SettingsModule.gradeRules)),
    ];
    final query = search.text.trim().toLowerCase();
    const aliases = <String, String>{
      'appearance': '深色 浅色 暗色 夜间模式 跟随系统 界面动画 玻璃效果 主题色',
      'calendar': '课表显示 背景 纪念日 生日 节日 事项筛选',
      'ai': '智能识别 API Key 密钥 图片 服务地址',
      'sync': '同步冲突 坚果云 密钥 配对',
      'widget': '小组件 桌面挂件 字号 倒计时 寄语',
      'timing': '提醒时间 课程提醒 考试提醒 待办提醒 日程提醒 提前提醒',
      'automatic': '自动同步教务 教务更新 后台更新',
      'backup': '数据管理 备份文件 数据导出',
      'about': '检查更新 版本号 下载 更新公告',
    };
    final matches = [...shortcuts, ...groups.values.expand((g) => g)].where((
      e,
    ) {
      final index = [e.$2, e.$3, aliases[e.$1] ?? ''].join(' ').toLowerCase();
      return query.split(RegExp(r'\s+')).every(index.contains);
    }).toList();
    int rank(_SettingEntry e) => e.$2.toLowerCase() == query
        ? 0
        : e.$2.toLowerCase().contains(query)
        ? 1
        : 2;
    matches.sort((a, b) => rank(a).compareTo(rank(b)));
    void submit() {
      if (query.isEmpty || matches.isEmpty) return;
      if (matches.length == 1 || rank(matches.first) == 0) {
        openEntry(matches.first.$4);
      }
    }

    Widget section(String label, List<_SettingEntry> entries) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: context.flow.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        _SettingsList(entries, openEntry),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) {
        final wide =
            c.maxWidth >= 740 &&
            MediaQuery.textScalerOf(context).scale(16) <= 22;
        final sections = [
          for (final group in groups.entries) section(group.key, group.value),
        ];
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
              focus.requestFocus();
              search.selection = TextSelection(
                baseOffset: 0,
                extentOffset: search.text.length,
              );
            },
            if (search.text.isNotEmpty)
              const SingleActivator(LogicalKeyboardKey.escape): clearSearch,
          },
          child: Focus(
            focusNode: directoryFocus,
            autofocus: desktop,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  focusNode: focus,
                  key: const ValueKey('settings-search'),
                  controller: search,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: wide && desktop
                        ? '搜索设置，如提醒、备份    Ctrl + F'
                        : '搜索设置，如提醒、备份',
                    isDense: true,
                    filled: true,
                    fillColor: context.flow.panel,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜索',
                            onPressed: clearSearch,
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
                if (query.isNotEmpty)
                  if (matches.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(28),
                      child: Text(
                        '未找到对应设置，试试更短的关键词。',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    section('搜索结果', matches)
                else if (wide && c.maxWidth >= 1024)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, group) in sections.indexed) ...[
                        if (i > 0) const SizedBox(width: 16),
                        Expanded(child: group),
                      ],
                    ],
                  )
                else if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(children: [sections.first, sections[1]]),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: sections.last),
                    ],
                  )
                else
                  ...sections,
              ],
            ),
          ),
        );
      },
    );
  }
}

typedef _SettingEntry = (String, String, String, VoidCallback);

class _SettingsList extends StatelessWidget {
  const _SettingsList(this.entries, this.openEntry);
  final void Function(VoidCallback) openEntry;
  final List<_SettingEntry> entries;

  @override
  Widget build(BuildContext context) => Material(
    clipBehavior: Clip.antiAlias,
    color: context.flow.panel,

    borderRadius: BorderRadius.circular(FlowMetrics.panelRadius),
    child: Column(
      children: [
        for (final (index, (id, title, description, open))
            in entries.indexed) ...[
          if (index > 0)
            Divider(
              height: 1,
              indent: 55,
              endIndent: 16,
              color: context.flow.border.withValues(alpha: .55),
            ),
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            key: ValueKey('settings-$id'),
            leading: Icon(
              switch (id) {
                'appearance' => Icons.palette_outlined,
                'about' => Icons.info_outline_rounded,
                'data' || 'backup' => Icons.folder_outlined,
                'local-grades' || 'gpa' => Icons.assessment_outlined,
                'login' || 'automatic' || 'import' => Icons.school_outlined,
                _ when id.startsWith('planner-') =>
                  Icons.calendar_month_outlined,
                _ =>
                  SettingsModule.values
                          .where((e) => e.name == id)
                          .firstOrNull
                          ?.icon ??
                      Icons.notifications_outlined,
              },
              color: context.flow.accent,
              size: 22,
            ),
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              description,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: context.flow.muted),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: () => openEntry(open),
          ),
        ],
      ],
    ),
  );
}
