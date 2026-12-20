import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/developer_mode.dart';
import '../design/components.dart';
import '../design/theme.dart';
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
    final developerMode = kDebugMode && ref.watch(developerModeProvider);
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
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FlowMetrics.editorWidth,
            ),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SettingsSection(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      leading: Image.asset(
                        'assets/brand/mark.png',
                        width: 46,
                        height: 46,
                      ),
                      title: Text(
                        '学序 StudyFlow',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        '当前版本 ${version.first} · 构建号 ${version.length > 1 ? version.last : "未知"}',
                      ),
                      onTap: !kDebugMode
                          ? null
                          : () {
                              if (developerMode || ++_versionTaps < 7) return;
                              _versionTaps = 0;
                              ref.read(developerModeProvider.notifier).state =
                                  true;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('开发者模式已开启')),
                              );
                            },
                    ),
                    ExpansionTile(
                      title: const Text('版本详情'),
                      children: const [
                        ListTile(
                          title: Text('构建标识'),
                          subtitle: SelectableText(
                            String.fromEnvironment(
                              'STUDYFLOW_BUILD_COMMIT',
                              defaultValue: '本地开发',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                SettingsSection(
                  title: '版本更新',
                  children: [
                    ListTile(
                      title: Text(
                        updates.checking
                            ? '正在检查更新…'
                            : switch ((latest, update, updates.error)) {
                                (_, _, ReleaseCheckError.rateLimited) =>
                                  '检查次数过多，请稍后再试',
                                (_, _, ReleaseCheckError.unavailable) =>
                                  '检查失败，请稍后重试',
                                (null, _, _) => '尚未获取版本信息',
                                (_, null, _) => '当前版本无需更新',
                                _ => '发现新版本 ${update!.version}',
                              },
                      ),
                      subtitle: checkedAt == null && latest == null
                          ? null
                          : Text(
                              [
                                if (latest != null && update == null)
                                  '最新正式版本 ${latest.version}',
                                if (checkedAt != null)
                                  '上次检查  ${localizations.formatCompactDate(checkedAt)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(checkedAt), alwaysUse24HourFormat: true)}',
                              ].join('\n'),
                            ),
                    ),
                    if (updates.checking) const LinearProgressIndicator(),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: updates.checking
                                ? null
                                : () => ref
                                      .read(releaseUpdatesProvider.notifier)
                                      .check(manual: true),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('检查更新'),
                          ),
                          if (latest != null)
                            FilledButton.icon(
                              onPressed: () =>
                                  open(latest.download ?? latest.page),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 18,
                              ),
                              label: Text(update == null ? '下载正式版' : '前往下载'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (latest != null && latest.notes.trim().isNotEmpty)
                  SettingsSection(
                    title: '${latest.version} 更新说明',
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        child: SelectableText(
                          latest.notes,
                          style: Theme.of(
                            context,
                          ).textTheme.bodyMedium?.copyWith(height: 1.6),
                        ),
                      ),
                    ],
                  ),
                SettingsSection(
                  children: [
                    ListTile(
                      title: const Text('查看历史版本'),
                      subtitle: const Text('GitHub Releases'),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: () => open(releasesPage),
                    ),
                    if (latest != null)
                      ListTile(
                        title: const Text('查看本次发布详情'),
                        trailing: const Icon(
                          Icons.open_in_new_rounded,
                          size: 18,
                        ),
                        onTap: () => open(latest.page),
                      ),
                    ListTile(
                      title: const Text('开源许可'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: '学序',
                        applicationVersion: version.first,
                      ),
                    ),
                    if (developerMode)
                      SwitchListTile(
                        title: const Text('开发者模式'),
                        value: true,
                        onChanged: (value) {
                          ref.read(developerModeProvider.notifier).state =
                              value;
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
