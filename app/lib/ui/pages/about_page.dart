import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/developer_mode.dart';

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
    return Scaffold(
      appBar: AppBar(title: const Text('关于学序')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('学序 StudyFlow'),
            subtitle: const Text(
              String.fromEnvironment(
                'STUDYFLOW_RELEASE_VERSION',
                defaultValue: '开发构建',
              ),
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
