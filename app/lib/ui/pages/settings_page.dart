import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/release_updates.dart';
import '../design/theme.dart';
import 'about_page.dart';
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
  @override
  void dispose() {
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
        ('data', '数据管理', '本地备份、恢复与成绩导入', () => push('data', const _DataPage())),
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
        'backup',
        '本地备份与恢复',
        '数据管理 · 导出或恢复',
        () => push('data/backup', const BusinessBackupPage()),
      ),
      (
        'local-grades',
        '本地成绩导入',
        '数据管理 · 导入成绩',
        () => openLocalGradeImport(context),
      ),
      ('gpa', '绩点计算规则', '学业 · GPA 与成绩', () => open(SettingsModule.gradeRules)),
    ];
    final query = search.text.trim().toLowerCase();
    final matches = [...shortcuts, ...groups.values.expand((g) => g)]
        .where(
          (e) => query
              .split(RegExp(r'\s+'))
              .every((word) => (e.$2 + e.$3).toLowerCase().contains(word)),
        )
        .toList();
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
        _SettingsList(entries),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 740;
        final sections = [
          for (final group in groups.entries) section(group.key, group.value),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('settings-search'),
              controller: search,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (matches.length == 1) matches.single.$4();
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: '搜索设置，如提醒、备份',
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
                        onPressed: () => setState(search.clear),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            if (query.isNotEmpty)
              if (matches.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: Text('未找到对应设置，试试更短的关键词。', textAlign: TextAlign.center),
                )
              else
                section('搜索结果', matches)
            else if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: sections.first),
                  const SizedBox(width: 16),
                  Expanded(child: Column(children: sections.skip(1).toList())),
                ],
              )
            else
              ...sections,
          ],
        );
      },
    );
  }
}

typedef _SettingEntry = (String, String, String, VoidCallback);

class _SettingsList extends StatelessWidget {
  const _SettingsList(this.entries);
  final List<_SettingEntry> entries;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.flow.panel,

      borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
    ),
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
            key: ValueKey('settings-$id'),
            leading: Icon(
              switch (id) {
                'appearance' => Icons.palette_outlined,
                'about' => Icons.info_outline_rounded,
                'data' || 'backup' => Icons.folder_outlined,
                'local-grades' || 'gpa' => Icons.assessment_outlined,
                'login' || 'automatic' => Icons.school_outlined,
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
            onTap: open,
          ),
        ],
      ],
    ),
  );
}

class _DataPage extends StatelessWidget {
  const _DataPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('数据管理')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FlowMetrics.editorWidth),
        child: ListView(
          padding: const EdgeInsets.all(FlowMetrics.inset),
          children: [
            _SettingsList([
              (
                'backup',
                '本地备份与恢复',
                '导出业务资料或预览后恢复',
                () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    settings: const RouteSettings(
                      name: '/settings/data/backup',
                    ),
                    builder: (_) => const BusinessBackupPage(),
                  ),
                ),
              ),
              (
                'local-grades',
                '本地成绩导入',
                '预览并归并本地成绩',
                () => openLocalGradeImport(context),
              ),
            ]),
          ],
        ),
      ),
    ),
  );
}
