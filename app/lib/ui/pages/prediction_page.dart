import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/learning_state.dart';
import '../../app/providers.dart';
import '../../domain/academic.dart';
import '../../domain/learning/gpa_rules.dart';
import '../../domain/learning/learning_engine.dart';
import '../../domain/learning/prediction_plan.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'learning_page.dart';

enum PredictionView { forecast, target }

class PredictionPage extends ConsumerStatefulWidget {
  const PredictionPage({
    super.key,
    this.clock = DateTime.now,
    this.view = PredictionView.forecast,
    this.initialCourses = const [],
  });

  final DateTime Function() clock;
  final PredictionView view;
  final List<PredictionCourse> initialCourses;
  @override
  ConsumerState<PredictionPage> createState() => _PredictionPageState();
}

class _PredictionPageState extends ConsumerState<PredictionPage> {
  static const engine = LearningEngine();
  late final _courses = List<PredictionCourse>.of(widget.initialCourses);
  AcademicRecord<PredictionPlan>? _previous;
  bool _dirty = false;
  bool _busy = false;
  String _target = '';

  void _updateGrade(String id, String grade) {
    final index = _courses.indexWhere((course) => course.id == id);
    if (index < 0) return;
    final course = _courses[index];
    setState(() {
      _courses[index] = PredictionCourse(
        id: course.id,
        name: course.name,
        courseRecordId: course.courseRecordId,
        credits: course.credits,
        grade: grade.trim(),
        counts: course.counts,
        locked: course.locked,
        examCompleted: course.examCompleted,
      );
      _dirty = true;
    });
  }

  Future<void> _persist(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('方案操作失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _name(String initial, String title) async {
    var name = initial;
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          maxLength: 80,
          autofocus: true,
          onChanged: (value) => name = value,
          decoration: const InputDecoration(labelText: '方案名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (name.trim().isNotEmpty) Navigator.pop(dialog, name.trim());
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  Future<void> _save({bool rename = false}) => _persist(() async {
    if (!rename &&
        _courses.any(
          (course) =>
              course.grade.isNotEmpty &&
              const NwpuGpaRules().points(course.grade) == null,
        )) {
      throw const FormatException('请修正无效的预期成绩后再保存。');
    }
    final previous = _previous;
    final name = previous == null || rename
        ? await _name(previous?.data.name ?? '', rename ? '重命名方案' : '保存预测方案')
        : previous.data.name;
    if (name == null || !mounted) return;
    final courses = rename && previous != null
        ? previous.data.courses
        : _courses;
    final saved = await ref
        .read(academicRepositoryProvider)
        .save(PredictionPlan(name, courses), previous: previous);
    if (mounted) {
      setState(() {
        _previous = saved;
        if (!rename) _dirty = false;
      });
    }
  });

  Future<bool> _confirm(String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ==
      true;

  PredictionCourse _suggestion(CourseCandidate row) => PredictionCourse(
    id: row.id,
    name: row.name,
    courseRecordId: row.id,
    credits: row.credits,
    counts: null,
  );

  List<CourseCandidate> _remaining(
    LearningState state, {
    bool current = false,
  }) {
    final used = _courses.map((course) {
      final record = state.snapshot.read<CourseDetails>(course.courseRecordId);
      return (record?.termId, record?.data.officialCodeKey);
    }).toSet();
    final usedIds = _courses.map((course) => course.courseRecordId).toSet();
    return (current
            ? state.currentCandidates(widget.clock())
            : state.candidates)
        .where(
          (row) =>
              !usedIds.contains(row.id) &&
              !used.any(
                (entry) =>
                    row.code != null &&
                    entry.$1 == row.termId &&
                    entry.$2 != null &&
                    entry.$2 == row.code,
              ),
        )
        .toList();
  }

  Future<void> _open(AcademicRecord<PredictionPlan>? plan) async {
    if (_dirty && !await _confirm('放弃本次未保存的修改？')) return;
    if (!mounted) return;
    setState(() {
      _previous = plan;
      _courses
        ..clear()
        ..addAll(plan?.data.courses ?? const []);
      _dirty = false;
    });
  }

  Future<void> _delete() => _persist(() async {
    final plan = _previous;
    if (plan == null ||
        !await _confirm('删除「${plan.data.name}」预测方案？') ||
        !mounted) {
      return;
    }
    await ref.read(academicRepositoryProvider).deletePredictionPlan(plan);
    if (mounted) {
      setState(() {
        _previous = null;
        _courses.clear();
        _dirty = false;
      });
    }
  });

  Future<void> _edit({PredictionCourse? current}) async {
    final id = current?.id ?? 'manual-${DateTime.now().microsecondsSinceEpoch}';
    final course = await showDialog<PredictionCourse>(
      context: context,
      builder: (_) => _CourseEditor(
        course: current ?? PredictionCourse(id: id, name: ''),
      ),
    );
    if (course == null || !mounted) return;
    setState(() {
      final index = _courses.indexWhere((entry) => entry.id == id);
      if (index < 0) {
        _courses.add(course);
      } else {
        _courses[index] = course;
      }
      _dirty = true;
    });
  }

  Future<void> _pick(LearningState state) async {
    final candidates = _remaining(state);
    final selected = <String>{};
    final add = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/academics/prediction/courses'),
        builder: (_) => StatefulBuilder(
          builder: (context, refresh) => Scaffold(
            appBar: AppBar(title: const Text('选择预测课程')),
            body: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: FlowMetrics.editorWidth,
                ),
                child: ListView(
                  padding: const EdgeInsets.all(FlowMetrics.field),
                  children: [
                    if (candidates.isEmpty) const Text('暂无可加入的未出成绩课程'),
                    for (final row in candidates)
                      CheckboxListTile(
                        title: Text(row.name),
                        subtitle: Text(
                          '${row.term} · ${row.credits == null ? '学分待补充' : '${amount(row.credits)} 学分'}',
                        ),
                        value: selected.contains(row.id),
                        onChanged: (value) => refresh(() {
                          if (value == true) {
                            selected.add(row.id);
                          } else {
                            selected.remove(row.id);
                          }
                        }),
                      ),
                    FilledButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => Navigator.pop(context, true),
                      child: Text('加入 ${selected.length} 门'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (add == true && mounted) {
      setState(() {
        _courses.addAll(
          candidates.where((row) => selected.contains(row.id)).map(_suggestion),
        );
        _dirty = true;
      });
    }
  }

  Future<void> _savedPlans() async {
    final plan = await Navigator.of(context)
        .push<AcademicRecord<PredictionPlan>>(
          MaterialPageRoute(
            settings: const RouteSettings(name: '/academics/prediction/plans'),
            builder: (_) => Consumer(
              builder: (context, ref, _) {
                final snapshot = ref
                    .watch(academicSnapshotProvider)
                    .valueOrNull;
                final plans = snapshot?.of<PredictionPlan>().toList()
                  ?..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
                return Scaffold(
                  appBar: AppBar(title: const Text('预测方案')),
                  body: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: FlowMetrics.editorWidth,
                      ),
                      child: ListView(
                        padding: const EdgeInsets.all(FlowMetrics.field),
                        children: [
                          if (plans == null || plans.isEmpty)
                            const StatePanel(
                              kind: StateKind.empty,
                              title: '暂无已保存方案',
                            )
                          else
                            for (final plan in plans)
                              ListTile(
                                title: Text(plan.data.name),
                                subtitle: Text(
                                  '${plan.data.courses.length} 门课程',
                                ),
                                trailing: TextButton(
                                  onPressed: () => Navigator.pop(context, plan),
                                  child: const Text('恢复'),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
    if (plan != null && mounted) await _open(plan);
  }

  void _openView(PredictionView view, String title) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: '/academics/prediction/${view.name}'),
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListView(
            padding: const EdgeInsets.all(FlowMetrics.field),
            children: [
              PredictionPage(
                clock: widget.clock,
                view: view,
                initialCourses: List.of(_courses),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ref
      .watch(academicSnapshotProvider)
      .when(
        loading: () =>
            const StatePanel(kind: StateKind.loading, title: '正在读取学业数据'),
        error: (_, _) =>
            const StatePanel(kind: StateKind.error, title: '无法读取预测方案'),
        data: (snapshot) {
          final state = LearningState(snapshot);
          final remainingCurrent = _remaining(state, current: true);
          final statistics = state.statistics(null);
          final eligible = state.eligiblePredictions(_courses);
          final activeIds = eligible.map((course) => course.id).toSet();
          final prediction = engine.predict(statistics.gpa, eligible);
          final actual = weightedMean(statistics.gpa);
          final estimated = weightedMean(prediction.total);
          final desired = double.tryParse(_target);
          final planning = desired == null
              ? null
              : engine.target(statistics.gpa, eligible, desired);
          if (widget.view == PredictionView.target) {
            final scope = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('目标与适用范围', style: Theme.of(context).textTheme.titleMedium),
                TextField(
                  onChanged: (value) => setState(() => _target = value.trim()),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: '目标 GPA（0–4.1）'),
                ),
                ListTile(
                  title: const Text('选择适用课程'),
                  subtitle: Text(
                    '当前以 ${amount(statistics.gpa.credits)} 计绩学分和 ${eligible.length} 门选课为基础',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _pick(state),
                ),
                for (final course in _courses)
                  _PredictionRow(
                    key: ValueKey(course.id),
                    course: course,
                    busy: _busy,
                    eligible: activeIds.contains(course.id),
                    onEdit: () => _edit(current: course),
                    onGradeChanged: (grade) => _updateGrade(course.id, grade),
                    onRemove: () => setState(
                      () => _courses.removeWhere((row) => row.id == course.id),
                    ),
                  ),
              ],
            );
            final result = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('可行性', style: Theme.of(context).textTheme.titleMedium),
                if (planning == null || !planning.ready)
                  const ListTile(title: Text('请检查目标、计绩学分和已锁定的预测成绩。'))
                else ...[
                  ListTile(
                    title: Text(planning.feasible ? '数学上可实现' : '按当前方案不可实现'),
                    subtitle: Text(
                      '最高可达 GPA ${gpaText(planning.maximum)} · 未锁定课程所需加权 GPA ${gpaText(planning.required)}',
                    ),
                  ),
                  if (planning.feasible && planning.example.isNotEmpty)
                    ExpansionTile(
                      title: Text(
                        '一组可行成绩 · GPA ${gpaText(planning.exampleGpa)}',
                      ),
                      children: [
                        for (final course in eligible)
                          if (planning.example[course.id] case final score?)
                            ListTile(
                              title: Text(course.name),
                              trailing: Text(score),
                            ),
                      ],
                    ),
                ],
              ],
            );
            return LayoutBuilder(
              builder: (_, bounds) => bounds.maxWidth >= 760
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: scope),
                        const SizedBox(width: FlowMetrics.inset),
                        Expanded(flex: 2, child: result),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [scope, const Divider(), result],
                    ),
            );
          }
          final foreground = Theme.of(context).colorScheme.onPrimary;
          return Padding(
            padding: const EdgeInsets.all(FlowMetrics.gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.flow.accent,
                    borderRadius: BorderRadius.circular(
                      FlowMetrics.fieldRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(FlowMetrics.inset),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: foreground),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: FlowMetrics.field,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('预测 GPA'),
                              Text(
                                gpaText(estimated),
                                style: Theme.of(context).textTheme.displaySmall
                                    ?.copyWith(color: foreground),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('当前 ${gpaText(actual)}'),
                              Text(
                                signedGpaText(
                                  estimated == null || actual == null
                                      ? null
                                      : estimated - actual,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_previous != null)
                  ListTile(
                    title: Text(_previous!.data.name),
                    trailing: TextButton(
                      onPressed: _busy ? null : _delete,
                      child: const Text('删除方案'),
                    ),
                  ),
                if (prediction.missing > 0)
                  ListTile(
                    dense: true,
                    title: Text(
                      '${prediction.missing} 门计绩预测课缺少有效学分或成绩，暂未纳入预测。',
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    OutlinedButton(
                      onPressed: _busy ? null : () => _pick(state),
                      child: const Text('选择课程'),
                    ),
                    OutlinedButton(
                      onPressed: _busy || remainingCurrent.isEmpty
                          ? null
                          : () {
                              setState(() {
                                _courses.addAll(
                                  remainingCurrent.map(_suggestion),
                                );
                                _dirty = true;
                              });
                            },
                      child: const Text('加入本学期未出成绩课程'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _edit(),
                      child: const Text('添加未来课程'),
                    ),
                  ],
                ),
                if (_courses.isEmpty)
                  const ListTile(dense: true, title: Text('添加课程后可填写预期最终成绩。')),
                for (final course in _courses)
                  _PredictionRow(
                    key: ValueKey(course.id),
                    course: course,
                    busy: _busy,
                    eligible: activeIds.contains(course.id),
                    onEdit: () async {
                      await _edit(current: course);
                    },
                    onGradeChanged: (grade) => _updateGrade(course.id, grade),
                    onRemove: () => setState(() {
                      _courses.removeWhere((row) => row.id == course.id);
                      _dirty = true;
                    }),
                  ),
                ListTile(
                  title: const Text('预测方案'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _busy ? null : _savedPlans,
                ),
                ListTile(
                  title: const Text('目标规划'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openView(PredictionView.target, '目标规划'),
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: FlowMetrics.gap,
                  children: [
                    if (_previous != null)
                      TextButton(
                        onPressed: _busy ? null : () => _save(rename: true),
                        child: const Text('重命名'),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : () => _save(),
                      child: Text(_dirty ? '保存方案（有修改）' : '保存方案'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
}

class _PredictionRow extends StatefulWidget {
  const _PredictionRow({
    super.key,
    required this.course,
    required this.busy,
    required this.eligible,
    required this.onEdit,
    required this.onGradeChanged,
    required this.onRemove,
  });

  final PredictionCourse course;
  final bool busy;
  final bool eligible;
  final VoidCallback onEdit;
  final ValueChanged<String> onGradeChanged;
  final VoidCallback onRemove;

  @override
  State<_PredictionRow> createState() => _PredictionRowState();
}

class _PredictionRowState extends State<_PredictionRow> {
  late final _grade = TextEditingController(text: widget.course.grade);

  @override
  void didUpdateWidget(covariant _PredictionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.course.grade != widget.course.grade &&
        _grade.text.trim() != widget.course.grade) {
      _grade.text = widget.course.grade;
    }
  }

  @override
  void dispose() {
    _grade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final course = widget.course;
    final invalid =
        course.grade.isNotEmpty &&
        const NwpuGpaRules().points(course.grade) == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(course.name),
          subtitle: Text(
            [
              course.credits == null ? '学分待补充' : '${amount(course.credits)} 学分',
              if (course.counts == null) '计绩资格待确认',
              if (course.counts == false) '不计绩',
              if (course.locked) '锁定',
              if (course.examCompleted) '已考完',
              if (!widget.eligible) '已出分、身份待核或课表记录不在，已暂停预测',
            ].join(' · '),
          ),
          onTap: widget.busy ? null : widget.onEdit,
          trailing: Wrap(
            children: [
              IconButton(
                tooltip: '编辑预测课程',
                icon: const Icon(Icons.edit_outlined),
                onPressed: widget.busy ? null : widget.onEdit,
              ),
              IconButton(
                tooltip: '移除预测课程',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: widget.busy ? null : widget.onRemove,
              ),
            ],
          ),
        ),
        TextField(
          controller: _grade,
          enabled: !widget.busy && !course.locked && widget.eligible,
          onChanged: widget.onGradeChanged,
          decoration: InputDecoration(
            labelText: '预期最终成绩',
            hintText: '例如 90 或 良好',
            errorText: invalid ? '请输入百分制或五级制成绩。' : null,
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _CourseEditor extends StatefulWidget {
  const _CourseEditor({required this.course});
  final PredictionCourse course;
  @override
  State<_CourseEditor> createState() => _CourseEditorState();
}

class _CourseEditorState extends State<_CourseEditor> {
  static const rules = NwpuGpaRules();
  late String name = widget.course.name;
  late String credits = widget.course.credits?.toString() ?? '';
  late String grade = widget.course.grade;
  late bool? counts = widget.course.counts;
  late bool locked = widget.course.locked;
  String? error;

  void save() {
    final credit = double.tryParse(credits);
    if (name.trim().isEmpty ||
        credits.trim().isNotEmpty && !validCredits(credit) ||
        (grade.trim().isNotEmpty || locked && counts == true) &&
            rules.points(grade) == null) {
      setState(() => error = '请填写课程名、正数学分及有效的百分制或五级制成绩。学分或成绩可暂留空。');
      return;
    }
    Navigator.pop(
      context,
      PredictionCourse(
        id: widget.course.id,
        name: name.trim(),
        courseRecordId: widget.course.courseRecordId,
        credits: credit,
        grade: grade.trim(),
        counts: counts,
        locked: locked,
        examCompleted: widget.course.examCompleted,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('预测课程'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: name,
            maxLength: 160,
            enabled: widget.course.courseRecordId == null,
            onChanged: (value) => name = value,
            decoration: const InputDecoration(labelText: '课程名称'),
          ),
          TextFormField(
            initialValue: credits,
            onChanged: (value) => credits = value,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '学分'),
          ),
          TextFormField(
            initialValue: grade,
            enabled: !locked,
            onChanged: (value) => grade = value,
            decoration: const InputDecoration(
              labelText: '预期成绩',
              hintText: '例如 90 或 良好',
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('参与预测计绩'),
            value: counts,
            tristate: true,
            subtitle: counts == null ? const Text('计绩资格待确认') : null,
            onChanged: (value) => setState(() => counts = value),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('锁定预期成绩'),
            value: locked,
            onChanged: (value) => setState(() => locked = value ?? false),
          ),
          if (error case final message?) Text(message),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('确认课程')),
    ],
  );
}
