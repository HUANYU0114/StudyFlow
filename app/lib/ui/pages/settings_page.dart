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

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.now});

  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = defaultTargetPlatform == TargetPlatform.windows;
    final hasUpdate = ref.watch(
      releaseUpdatesProvider.select((state) => state.update != null),
    );
    void open(SettingsModule module) =>
        openSettingsModule(context, module, now: now);
    void push(String path, Widget page) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: '/settings/$path'),
        builder: (_) => page,
      ),
    );
    final primary = [
      (
        'appearance',
        '外观与个性化',
        '本设备的界面主题与动效',
        () => push('appearance', const AppearanceSettingsPage()),
      ),
      (
        'calendar',
        '课表与日历',
        '教学时间、校历与设备显示',
        () => open(SettingsModule.calendar),
      ),
      ('education', '教务接入', '官方会话、导入与更新', () => open(SettingsModule.education)),
      (
        'reminders',
        '通知与提醒',
        '定时提醒、业务通知与系统权限',
        () => open(SettingsModule.reminders),
      ),
      (
        'widget',
        '桌面组件',
        desktop ? 'Windows 桌面抽屉' : '启动器组件',
        () => open(SettingsModule.widget),
      ),
      ('sync', '云同步', '空间、设备、冲突与恢复密钥', () => open(SettingsModule.sync)),
    ];
    final secondary = [
      (
        'about',
        '关于学序',
        hasUpdate ? '有新版本可下载' : '产品信息与许可',
        () => push('about', const AboutPage()),
      ),

      ('ai', 'AI 服务', '本机服务连接与识别能力', () => open(SettingsModule.ai)),
      ('data', '数据管理', '本地导入、业务备份与恢复', () => push('data', const _DataPage())),
      if (desktop)
        (
          'runtime',
          '应用运行',
          'Windows 启动、后台与退出',
          () => open(SettingsModule.runtime),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (desktop && constraints.maxWidth >= 730) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _SettingsList(primary)),
              const SizedBox(width: FlowMetrics.inset),
              Expanded(flex: 2, child: _SettingsList(secondary)),
            ],
          );
        }
        return _SettingsList([...primary, ...secondary]);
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
      border: Border.all(color: context.flow.border),
      borderRadius: BorderRadius.circular(FlowMetrics.fieldRadius),
    ),
    child: Column(
      children: [
        for (final (index, (id, title, description, open))
            in entries.indexed) ...[
          if (index > 0) const Divider(height: 1),
          ListTile(
            key: ValueKey('settings-$id'),
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(description),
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
