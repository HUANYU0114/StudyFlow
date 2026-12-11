import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/developer_mode.dart';
import '../../app/release_updates.dart';

class AboutPage extends ConsumerStatefulWidget {
  const AboutPage({super.key});

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  int _versionTaps = 0;

  @override
  Widget build(BuildContext context) {
    final developerMode = ref.watch(developerModeProvider);
    final updates = ref.watch(releaseUpdatesProvider);
    final latest = updates.latest;
    final update = updates.update;
    final checkedAt = updates.checkedAt;
    final version = currentRelease.split('+');
    final localizations = MaterialLocalizations.of(context);
    Future<void> open(Uri link) async {
      if (!await openReleaseLink(link) && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开系统浏览器')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('关于学序')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('学序 StudyFlow'),
            subtitle: Text(
              '当前版本 ${version.first} · 构建号 ${version.length > 1 ? version.last : "未知"}',
            ),
            onTap: () {
              if (developerMode || ++_versionTaps < 7) return;
              _versionTaps = 0;
              ref.read(developerModeProvider.notifier).state = true;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('开发者模式已开启')));
            },
          ),
          const ListTile(
            title: Text('构建标识'),
            subtitle: Text(
              String.fromEnvironment(
                'STUDYFLOW_BUILD_COMMIT',
                defaultValue: '本地开发',
              ),
            ),
          ),
          ListTile(
            title: const Text('最新正式版本'),
            subtitle: Text(switch ((latest, update, updates.error)) {
              (_, _, ReleaseCheckError.rateLimited) => 'GitHub 请求受限，请稍后重试。',
              (_, _, ReleaseCheckError.unavailable) => '本次检查失败，请稍后重试。',
              (null, _, _) => '暂无版本信息',
              (_, null, _) => '当前版本无需更新',
              _ => '有新版本可用',
            }),
            trailing: latest == null ? null : Text('${latest.version}'),
          ),
          ListTile(
            title: const Text('最近检查时间'),
            subtitle: Text(
              checkedAt == null
                  ? '尚未检查'
                  : '${localizations.formatCompactDate(checkedAt)} '
                        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(checkedAt), alwaysUse24HourFormat: true)}',
            ),
            trailing: OutlinedButton(
              onPressed: updates.checking
                  ? null
                  : () => ref
                        .read(releaseUpdatesProvider.notifier)
                        .check(manual: true),
              child: Text(updates.checking ? '检查中…' : '检查更新'),
            ),
          ),
          if (update != null && update.notes.trim().isNotEmpty)
            ListTile(
              title: const Text('更新说明'),
              subtitle: SelectableText(update.notes),
            ),
          ListTile(
            title: const Text('GitHub Release'),
            onTap: () => open(latest?.page ?? releasesPage),
            trailing: latest == null
                ? const Icon(Icons.open_in_new, size: 18)
                : FilledButton(
                    onPressed: () => open(latest.download ?? latest.page),
                    child: const Text('前往下载'),
                  ),
          ),
          if (developerMode)
            SwitchListTile(
              title: const Text('开发者模式'),
              value: true,
              onChanged: (value) {
                ref.read(developerModeProvider.notifier).state = value;
              },
            ),
        ],
      ),
    );
  }
}
