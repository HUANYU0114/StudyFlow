import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/learning_state.dart';
import '../../data/grade_import.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'learning_page.dart';
import '../../domain/learning/gpa_rules.dart';
import '../../domain/learning/grade_archive.dart';
import '../../domain/learning/learning_engine.dart';

Future<void> openLocalGradeImport(BuildContext context) => showDialog<void>(
  context: context,
  routeSettings: const RouteSettings(name: '/settings/data/grades/import'),
  builder: (_) => Consumer(
    builder: (_, ref, _) => _GradeImportDialog(
      service: GradeImportService(ref.read(academicRepositoryProvider)),
    ),
  ),
);

class GradesPage extends ConsumerStatefulWidget {
  const GradesPage({super.key});

  @override
  ConsumerState<GradesPage> createState() => _GradesPageState();
}

class _GradesPageState extends ConsumerState<GradesPage> {
  String? _termKey;
  String _query = '';
  _GradeSort _sort = _GradeSort.term;

  @override
  Widget build(BuildContext context) => ref
      .watch(academicSnapshotProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) =>
            const StatePanel(kind: StateKind.error, title: '读取成绩失败'),
        data: (snapshot) {
          final state = LearningState(snapshot);
          final term = state.sheets.any((sheet) => sheet.termKey == _termKey)
              ? _termKey
              : null;
          const rules = NwpuGpaRules();
          int compareScore(String? a, String? b) {
            final aPercent = rules.percentage(a);
            final bPercent = rules.percentage(b);
            if (aPercent != null && bPercent != null) {
              return bPercent.compareTo(aPercent);
            }
            if (aPercent != null) return -1;
            if (bPercent != null) return 1;
            return (rules.points(b) ?? -1).compareTo(rules.points(a) ?? -1);
          }

          final matching =
              state.grades
                  .where(
                    (grade) =>
                        (term == null || grade.term == term) &&
                        grade.displayName.toLowerCase().contains(
                          _query.trim().toLowerCase(),
                        ),
                  )
                  .toList()
                ..sort(
                  (a, b) => switch (_sort) {
                    _GradeSort.term => state.compareTerms(a.term, b.term),
                    _GradeSort.grade => compareScore(a.score, b.score),
                    _GradeSort.points => (b.points ?? -1).compareTo(
                      a.points ?? -1,
                    ),
                    _GradeSort.credits => (b.credits ?? -1).compareTo(
                      a.credits ?? -1,
                    ),
                  },
                );
          final grouped = <String, List<ArchiveGrade>>{};
          for (final grade in matching) {
            (grouped[grade.term] ??= []).add(grade);
          }
          final groups = grouped.keys.toList()..sort(state.compareTerms);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: FlowMetrics.gap,
                runSpacing: FlowMetrics.gap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (state.grades.isNotEmpty) ...[
                    SizedBox(
                      width: 190,
                      child: TextField(
                        onChanged: (value) => setState(() => _query = value),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          labelText: '搜索课程名称',
                          isDense: true,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 142,
                      child: GradeTermSelector(
                        state: state,
                        term: term,
                        onChange: (value) => setState(() => _termKey = value),
                      ),
                    ),
                    DropdownButton<_GradeSort>(
                      value: _sort,
                      items: [
                        for (final sort in _GradeSort.values)
                          DropdownMenuItem(
                            value: sort,
                            child: Text(sort.label),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => _sort = value ?? _sort),
                    ),
                  ],
                  FilledButton.tonal(
                    onPressed: () => openLocalGradeImport(context),
                    child: const Text('导入本地成绩'),
                  ),
                ],
              ),
              if (state.officialGpa case final gpa?)
                ListTile(
                  title: const Text('已导入的官方 GPA 参考值'),
                  subtitle: Text(gpaText(gpa)),
                ),
              if (state.grades.isEmpty)
                const StatePanel(
                  kind: StateKind.empty,
                  title: '暂无本地学业数据',
                  description: '可导入本地成绩文件，或从学业总览进入教务接入。',
                )
              else ...[
                const SizedBox(height: FlowMetrics.field),
                if (matching.isEmpty) const ListTile(title: Text('没有匹配的成绩')),
                for (final (index, key) in groups.indexed)
                  Card(
                    margin: const EdgeInsets.only(bottom: FlowMetrics.gap),
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      key: PageStorageKey((
                        'grades',
                        key,
                        term,
                        _query.trim().isNotEmpty,
                      )),
                      initiallyExpanded:
                          index == 0 ||
                          term != null ||
                          _query.trim().isNotEmpty,
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: FlowMetrics.field,
                      ),
                      dense: true,
                      title: Text(
                        state.label(key),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      subtitle: Text(
                        'GPA ${gpaText(weightedMean(state.statistics(key).gpa))}'
                        ' · ${grouped[key]!.length} 门'
                        ' · ${amount(grouped[key]!.fold<double>(0, (total, grade) => total + (grade.credits ?? 0)))} 学分',
                      ),
                      children: [
                        ColoredBox(
                          color: context.flow.selected,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: FlowMetrics.field,
                              vertical: FlowMetrics.compact,
                            ),
                            child: _GradeColumns(
                              name: '课程',
                              score: '成绩',
                              credits: '学分',
                              points: '绩点',
                            ),
                          ),
                        ),
                        for (final grade in grouped[key]!)
                          Column(
                            children: [
                              const Divider(height: 1),
                              ListTile(
                                dense: true,
                                minTileHeight: 34,
                                minVerticalPadding: FlowMetrics.compact,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: FlowMetrics.field,
                                ),
                                title: _GradeColumns(
                                  name: grade.displayName,
                                  score: grade.score ?? '—',
                                  credits:
                                      grade.credits?.toStringAsFixed(1) ?? '—',
                                  points: gpaText(grade.points),
                                ),
                                onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    settings: const RouteSettings(
                                      name: '/academics/grades/detail',
                                    ),
                                    builder: (_) => _GradeDetail(
                                      grade: grade,
                                      term: state.label(grade.term),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          );
        },
      );
}

class _GradeDetail extends StatelessWidget {
  const _GradeDetail({required this.grade, required this.term});
  final ArchiveGrade grade;
  final String term;

  @override
  Widget build(BuildContext context) {
    final overview = Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(title: Text(grade.displayName), subtitle: Text('学期 $term')),
          ListTile(dense: true, title: Text('课程编号 ${grade.code ?? '—'}')),
          ListTile(dense: true, title: Text('原始成绩 ${grade.score ?? '—'}')),
          ListTile(dense: true, title: Text('课程学分 ${amount(grade.credits)}')),
          ListTile(dense: true, title: Text('单科绩点 ${gpaText(grade.points)}')),
        ],
      ),
    );
    final eligibility = Card(
      child: Column(
        children: [
          ListTile(
            title: const Text('数据来源'),
            subtitle: Text(grade.sourceLabel),
          ),
          ListTile(
            title: const Text('查看绩点规则'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const GpaRulesPage()),
            ),
          ),
          const Divider(height: 1),
          const ListTile(title: Text('成绩构成')),
          if (grade.detail case final detail?)
            ListTile(title: Text(detail))
          else if (grade.components.isEmpty)
            const ListTile(title: Text('暂无构成明细')),
          for (final entry in grade.components)
            ListTile(
              dense: true,
              title: Text('${entry['label']} ${entry['value']}'),
              trailing: entry['percent'] == null
                  ? null
                  : Text('${entry['percent']}%'),
            ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('成绩详情'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: LayoutBuilder(
            builder: (_, bounds) => ListView(
              padding: const EdgeInsets.all(FlowMetrics.field),
              children: bounds.maxWidth >= 760
                  ? [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 3, child: overview),
                          const SizedBox(width: FlowMetrics.field),
                          Expanded(flex: 2, child: eligibility),
                        ],
                      ),
                    ]
                  : [overview, eligibility],
            ),
          ),
        ),
      ),
    );
  }
}

class _GradeColumns extends StatelessWidget {
  const _GradeColumns({
    required this.name,
    required this.score,
    required this.credits,
    required this.points,
  });

  final String name, score, credits, points;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, bounds) {
      final narrow = bounds.maxWidth < 450;
      Widget column(String value, double width) => SizedBox(
        width: width,
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
      );
      return Row(
        children: [
          Expanded(
            child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          column(score, narrow ? 44 : 72),
          column(credits, narrow ? 38 : 68),
          column(points, narrow ? 50 : 76),
        ],
      );
    },
  );
}

enum _GradeSort {
  term('按学期'),
  grade('按成绩'),
  points('按绩点'),
  credits('按学分');

  const _GradeSort(this.label);
  final String label;
}

class _GradeImportDialog extends StatefulWidget {
  const _GradeImportDialog({required this.service});
  final GradeImportService service;

  @override
  State<_GradeImportDialog> createState() => _GradeImportDialogState();
}

class _GradeImportDialogState extends State<_GradeImportDialog> {
  final _grades = TextEditingController();
  final _gpa = TextEditingController();
  GradeImportPreview? _plan;
  String? _error;
  bool _busy = false;

  Future<void> _selectFile({required bool gpa}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: gpa ? '选择官方 GPA 文件' : '选择成绩文件',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (result == null || !mounted) return;
      final selected = result.files.single.path;
      if (selected == null) throw const FormatException('无法读取选中的文件。');
      final file = File(selected);
      final limit = gpa ? 200000 : 4000000;
      final size = await file.length();
      if (size > limit) {
        throw const FormatException('资料过大，请按学期分批导入。');
      }
      final text = await utf8.decoder.bind(file.openRead(0, size)).join();
      if (mounted) (gpa ? _gpa : _grades).text = text;
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取该文件。可重新选择 JSON 文件。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _grades.dispose();
    _gpa.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final plan = _plan;
      if (plan != null) {
        await widget.service.apply(plan);
        if (mounted) Navigator.of(context).pop();
      } else {
        if (_grades.text.length > 4000000 || _gpa.text.length > 200000) {
          throw const FormatException('资料过大，请按学期分批导入。');
        }
        final preview = await widget.service.preview(
          source: 'local',
          grades: _grades.text.trim().isEmpty ? null : _grades.text,
          gpa: _gpa.text.trim().isEmpty ? null : _gpa.text,
        );
        if (!mounted) return;
        _grades.clear();
        _gpa.clear();
        setState(() => _plan = preview);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '导入未完成，已有成绩已保留。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return AlertDialog(
      title: Text(plan == null ? '导入本地成绩' : '成绩导入预览'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (plan == null) ...[
                const Text('请使用获准保存的本人成绩或官方总 GPA 数据。'),
                const SizedBox(height: FlowMetrics.gap),
                Wrap(
                  spacing: FlowMetrics.gap,
                  runSpacing: FlowMetrics.gap,
                  children: [
                    OutlinedButton(
                      onPressed: _busy ? null : () => _selectFile(gpa: false),
                      child: const Text('选择成绩文件'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _selectFile(gpa: true),
                      child: const Text('选择 GPA 文件'),
                    ),
                  ],
                ),
                TextField(
                  controller: _grades,
                  enabled: !_busy,
                  maxLines: 3,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '成绩 JSON'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _gpa,
                  enabled: !_busy,
                  maxLines: 2,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '官方总 GPA JSON'),
                ),
              ] else ...[
                Text('${plan.changes.length} 个学期有更新'),
                Text(
                  '新增 ${plan.added} · 更新 ${plan.updated} · 已存在 ${plan.unchanged}',
                ),
                if (plan.gpa case final value?) Text('已导入的官方 GPA 参考值 $value'),
                if (plan.held > 0) Text('${plan.held} 组多次考核存在歧义，保留原记录。'),
                if (plan.skipped > 0) Text('已跳过 ${plan.skipped} 个无效条目。'),
                if (!plan.canImport) const Text('没有新记录需要写入。'),
              ],
              if (_error case final error?) Text(error),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('返回'),
        ),
        FilledButton(
          onPressed: _busy || (plan != null && !plan.canImport)
              ? null
              : _submit,
          child: Text(plan == null ? '预览成绩' : '确认写入'),
        ),
      ],
    );
  }
}
