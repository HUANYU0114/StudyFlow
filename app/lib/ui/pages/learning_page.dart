import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/learning_state.dart';
import '../../app/providers.dart';
import '../../domain/learning/gpa_rules.dart';
import '../../domain/learning/grade_archive.dart';
import '../../domain/learning/learning_engine.dart';
import '../design/components.dart';
import '../design/theme.dart';

String gpaText(double? value) => value?.toStringAsFixed(3) ?? '—';
String signedGpaText(double? value) =>
    value != null && value > 0 ? '+${gpaText(value)}' : gpaText(value);
String amount(double? value) => value?.toStringAsFixed(2) ?? '—';

class GradeTermSelector extends StatelessWidget {
  const GradeTermSelector({
    super.key,
    required this.state,
    required this.term,
    required this.onChange,
  });
  final LearningState state;
  final String? term;
  final ValueChanged<String?> onChange;
  @override
  Widget build(BuildContext context) {
    final ids = state.sheets.map((sheet) => sheet.termKey).toSet();
    return DropdownButton<String>(
      isExpanded: true,
      value: ids.contains(term) ? term : '',
      items: [
        const DropdownMenuItem(value: '', child: Text('全部学期')),
        for (final id in ids)
          DropdownMenuItem(
            value: id,
            child: Text(state.label(id), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) => onChange(value == '' ? null : value),
    );
  }
}

class LearningOverview extends ConsumerStatefulWidget {
  const LearningOverview({super.key, this.detailed = false});
  final bool detailed;
  @override
  ConsumerState<LearningOverview> createState() => _LearningOverviewState();
}

class _LearningOverviewState extends ConsumerState<LearningOverview> {
  String? term;
  @override
  Widget build(BuildContext context) => ref
      .watch(academicSnapshotProvider)
      .when(
        loading: () =>
            const StatePanel(kind: StateKind.loading, title: '正在读取成绩'),
        error: (_, _) =>
            const StatePanel(kind: StateKind.error, title: '无法读取成绩'),
        data: (snapshot) {
          final state = LearningState(snapshot);
          if (state.grades.isEmpty) {
            return StatePanel(
              kind: StateKind.offline,
              title: '暂无本地学业数据',
              description: state.officialGpa == null
                  ? '可从教务导入已发布成绩。'
                  : '已导入官方整体 GPA ${gpaText(state.officialGpa)}。导入课程成绩后可计算本地指标。',
            );
          }
          if (widget.detailed) return _LearningAnalysis(state: state);
          final selected = state.sheets.any((sheet) => sheet.termKey == term)
              ? term
              : null;
          final stats = state.statistics(selected);
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GradeTermSelector(
                  state: state,
                  term: selected,
                  onChange: (value) => setState(() => term = value),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        context.flow.accent,
                        Color.lerp(context.flow.accent, context.flow.ink, .18)!,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(
                      FlowMetrics.fieldRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(FlowMetrics.inset),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 24,
                      runSpacing: 8,
                      children: [
                        _Metric(
                          selected == null ? '累计 GPA' : '学期 GPA',
                          gpaText(weightedMean(stats.gpa)),
                          primary: true,
                          onAccent: true,
                        ),
                        _Metric(
                          '加权均分',
                          amount(weightedMean(stats.numeric)),
                          onAccent: true,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 6,
                  ),
                  child: Wrap(
                    spacing: 24,
                    runSpacing: 12,
                    children: [
                      _Metric('已获学分', amount(stats.earnedCredits)),
                      _Metric('计绩学分', amount(stats.gpa.credits)),
                      _Metric('已通过课程', '${stats.passed} 门'),
                      _Metric('算术均分', amount(stats.average)),
                    ],
                  ),
                ),
                if (state.officialGpa case final official?
                    when selected == null)
                  ListTile(
                    dense: true,
                    title: const Text('已导入的官方 GPA 参考值'),
                    trailing: Text(gpaText(official)),
                  ),
              ],
            ),
          );
        },
      );
}

class _LearningAnalysis extends StatefulWidget {
  const _LearningAnalysis({required this.state, this.allImpacts = false});
  final LearningState state;
  final bool allImpacts;

  @override
  State<_LearningAnalysis> createState() => _LearningAnalysisState();
}

class _LearningAnalysisState extends State<_LearningAnalysis> {
  bool _gpa = true;
  int _terms = 2;
  String? _term;

  void _openImpacts() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/academics/analysis/impact'),
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('全部课程影响')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.all(FlowMetrics.field),
              children: [
                _LearningAnalysis(state: widget.state, allImpacts: true),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _toggle(
    bool selected,
    String first,
    String second,
    ValueChanged<bool> onChange,
  ) => SegmentedButton<bool>(
    segments: [
      ButtonSegment(value: true, label: Text(first)),
      ButtonSegment(value: false, label: Text(second)),
    ],
    selected: {selected},
    onSelectionChanged: (values) => onChange(values.single),
    showSelectedIcon: false,
  );

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final stats = state.statistics(_term);
    final impacts =
        stats.counted
            .map((grade) => (grade: grade, delta: stats.impact(grade)))
            .where((entry) => entry.delta != null)
            .toList()
          ..sort((a, b) => b.delta!.abs().compareTo(a.delta!.abs()));
    final trend = _AnalysisSection(
      title: '学期趋势',
      controlsAbove: true,
      control: Wrap(
        spacing: FlowMetrics.gap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _toggle(_gpa, 'GPA', '加权均分', (value) => setState(() => _gpa = value)),
          DropdownButton<int>(
            value: _terms,
            items: [
              for (final count in [1, 2, 4, 8])
                DropdownMenuItem(value: count, child: Text('$count 学期')),
            ],
            onChanged: (value) => setState(() => _terms = value ?? 2),
          ),
        ],
      ),
      child: _TrendChart(state: state, gpa: _gpa, termCount: _terms),
    );
    final impact = _AnalysisSection(
      title: widget.allImpacts ? '课程影响' : '影响最大的课程',
      controlsAbove: widget.allImpacts,
      control: widget.allImpacts
          ? SizedBox(
              width: 180,
              child: GradeTermSelector(
                state: state,
                term: _term,
                onChange: (value) => setState(() => _term = value),
              ),
            )
          : null,
      child: _ImpactChart(
        impact: impacts,
        onViewAll: widget.allImpacts ? null : _openImpacts,
      ),
    );
    if (widget.allImpacts) return impact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        trend,
        const SizedBox(height: FlowMetrics.gap),
        for (final (title, bands) in [
          ('成绩分布', stats.scoreDistribution),
          ('绩点分布', stats.pointDistribution),
        ]) ...[
          _AnalysisSection(
            title: title,
            child: _Bars(
              values: bands.map((label, band) => MapEntry(label, band.count)),
            ),
          ),
          const SizedBox(height: FlowMetrics.gap),
        ],
        impact,
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(
    this.label,
    this.value, {
    this.primary = false,
    this.onAccent = false,
  });
  final String label;
  final String value;
  final bool primary;
  final bool onAccent;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: onAccent
              ? Theme.of(context).colorScheme.onPrimary
              : context.flow.muted,
        ),
      ),
      Text(
        value,
        style:
            (primary
                    ? Theme.of(context).textTheme.displaySmall
                    : Theme.of(context).textTheme.titleLarge)
                ?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: onAccent
                      ? Theme.of(context).colorScheme.onPrimary
                      : null,
                ),
      ),
    ],
  );
}

class _AnalysisSection extends StatelessWidget {
  const _AnalysisSection({
    required this.title,
    required this.child,
    this.control,
    this.controlsAbove = false,
  });
  final String title;
  final Widget child;
  final Widget? control;
  final bool controlsAbove;

  @override
  Widget build(BuildContext context) {
    final controls = control;
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    final card = Card(
      color: context.flow.panel,
      surfaceTintColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: titleStyle),
                if (!controlsAbove && controls != null) controls,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
    return controlsAbove && controls != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: controls),
              const SizedBox(height: FlowMetrics.gap),
              card,
            ],
          )
        : card;
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({
    required this.state,
    required this.gpa,
    required this.termCount,
  });
  final LearningState state;
  final bool gpa;
  final int termCount;

  @override
  Widget build(BuildContext context) {
    final series = [
      for (final sheet
          in state.sheets
              .where((sheet) => sheet.termKey != 'unclassified')
              .take(termCount)
              .toList()
              .reversed)
        (
          label: state.label(sheet.termKey),
          value: weightedMean(
            gpa
                ? state.statistics(sheet.termKey).gpa
                : state.statistics(sheet.termKey).numeric,
          ),
        ),
    ];
    final valid = series.where((point) => point.value != null).toList();
    if (valid.isEmpty) return const Text('暂无可绘制的学期数据');

    final values = valid.map((item) => item.value!);
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final step = gpa ? .25 : 5.0;
    final pad = math.max(step, (high - low) * .12);
    final ceiling = math.max(gpa ? NwpuGpaRules.maximum : 100.0, high);
    final minimum = math.max(0.0, ((low - pad) / step).floor() * step);
    final maximum = math.min(ceiling, ((high + pad) / step).ceil() * step);
    final latest = valid.last;
    final delta = valid.length >= 2
        ? latest.value! - valid[valid.length - 2].value!
        : null;
    String value(double? value) => gpa ? gpaText(value) : amount(value);
    final unit = gpa ? 'GPA' : '分';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: FlowMetrics.gap,
          children: [
            _Metric('${latest.label} · $unit', value(latest.value)),
            if (delta != null)
              Text('较上学期 ${delta > 0 ? '+' : ''}${value(delta)}'),
          ],
        ),
        const SizedBox(height: FlowMetrics.gap),
        Row(
          children: [
            SizedBox(
              height: 124,
              width: gpa ? 54 : 65,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(value(maximum)),
                  Text(value((minimum + maximum) / 2)),
                  Text(value(minimum)),
                ],
              ),
            ),
            Expanded(
              child: Semantics(
                image: true,
                label: '学期 $unit 折线图',
                child: CustomPaint(
                  size: const Size(double.infinity, 112),
                  painter: _TrendPainter(
                    values: series.map((item) => item.value).toList(),
                    minimum: minimum,
                    maximum: maximum,
                    line: context.flow.accent,
                    grid: Theme.of(context).dividerColor,
                  ),
                ),
              ),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, bounds) {
            final labels = [
              for (final item in series)
                Text(
                  '${item.label} ${value(item.value)}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ];
            return bounds.maxWidth >= 560
                ? Padding(
                    padding: EdgeInsets.only(left: gpa ? 54 : 65),
                    child: Row(
                      children: [
                        for (final label in labels) Expanded(child: label),
                      ],
                    ),
                  )
                : Wrap(
                    spacing: FlowMetrics.gap,
                    runSpacing: FlowMetrics.compact,
                    children: labels,
                  );
          },
        ),
        ExpansionTile(
          title: const Text('各期变化量'),
          children: [
            for (final (index, item) in series.indexed)
              ListTile(
                dense: true,
                title: Text(item.label),
                trailing: Text(
                  index == 0 ||
                          item.value == null ||
                          series[index - 1].value == null
                      ? '—'
                      : value(item.value! - series[index - 1].value!),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.values,
    required this.minimum,
    required this.maximum,
    required this.line,
    required this.grid,
  });
  final List<double?> values;
  final double minimum;
  final double maximum;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final axis = Paint()..color = grid;
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 2;
    for (final fraction in const [0.0, .5, 1.0]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), axis);
    }
    Offset? previous;
    for (final (index, value) in values.indexed) {
      if (value == null) {
        previous = null;
        continue;
      }
      final x = size.width * (index + .5) / values.length;
      final point = Offset(
        x,
        size.height * (1 - (value - minimum) / (maximum - minimum)),
      );
      if (previous != null) canvas.drawLine(previous, point, stroke);
      canvas.drawCircle(point, 3, stroke);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.minimum != minimum ||
      oldDelegate.maximum != maximum ||
      oldDelegate.line != line ||
      oldDelegate.grid != grid;
}

class _Bars extends StatelessWidget {
  const _Bars({required this.values});
  final Map<String, int> values;

  @override
  Widget build(BuildContext context) {
    final peak = values.values.fold<int>(0, math.max);
    final ceiling = math.max(4, ((peak + 3) ~/ 4) * 4);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.flow.border)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 32,
                height: 110,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final value in [ceiling, ceiling ~/ 2, 0])
                      Text('$value', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
              for (final entry in values.entries)
                Expanded(
                  child: Semantics(
                    label: '${entry.key}，${entry.value} 门',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          entry.value.toString(),
                          style: theme.textTheme.labelSmall,
                        ),
                        FractionallySizedBox(
                          widthFactor: .56,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: context.flow.accent,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                            child: SizedBox(
                              height: 104 * entry.value / ceiling,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(width: 32),
            for (final label in values.keys)
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

typedef _GradeImpact = ({ArchiveGrade grade, double? delta});

enum _ImpactFilter { all, positive, negative }

class _ImpactChart extends StatefulWidget {
  const _ImpactChart({required this.impact, this.onViewAll});
  final List<_GradeImpact> impact;
  final VoidCallback? onViewAll;

  @override
  State<_ImpactChart> createState() => _ImpactChartState();
}

class _ImpactChartState extends State<_ImpactChart> {
  _ImpactFilter _filter = _ImpactFilter.all;
  bool _byName = false;

  @override
  Widget build(BuildContext context) {
    final impact = widget.impact;
    final summary = widget.onViewAll != null;
    final peak = impact.fold<double>(
      0,
      (max, item) => math.max(max, item.delta!.abs()),
    );
    final rows = summary
        ? [
            ...impact.where((item) => item.delta! > 0).take(5),
            ...impact.where((item) => item.delta! < 0).take(5),
          ]
        : impact
              .where(
                (item) => switch (_filter) {
                  _ImpactFilter.all => true,
                  _ImpactFilter.positive => item.delta! > 0,
                  _ImpactFilter.negative => item.delta! < 0,
                },
              )
              .toList();
    if (_byName && !summary) {
      rows.sort((a, b) => a.grade.displayName.compareTo(b.grade.displayName));
    }
    final colors = context.flow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!summary)
          Wrap(
            spacing: FlowMetrics.field,
            children: [
              DropdownButton<_ImpactFilter>(
                value: _filter,
                items: const [
                  DropdownMenuItem(value: _ImpactFilter.all, child: Text('全部')),
                  DropdownMenuItem(
                    value: _ImpactFilter.positive,
                    child: Text('正向影响'),
                  ),
                  DropdownMenuItem(
                    value: _ImpactFilter.negative,
                    child: Text('负向影响'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _filter = value ?? _filter),
              ),
              DropdownButton<bool>(
                value: _byName,
                items: const [
                  DropdownMenuItem(value: false, child: Text('按影响幅度')),
                  DropdownMenuItem(value: true, child: Text('按课程名称')),
                ],
                onChanged: (value) =>
                    setState(() => _byName = value ?? _byName),
              ),
            ],
          ),
        const Text('当前 GPA − 移除该课程后的 GPA'),
        if (rows.isEmpty) const Text('当前范围没有可绘制的影响'),
        for (final item in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    item.grade.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: FlowMetrics.compact),
                Expanded(
                  flex: 4,
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FractionallySizedBox(
                            widthFactor: item.delta! < 0 && peak > 0
                                ? -item.delta! / peak
                                : 0,
                            child: ColoredBox(
                              color: colors.urgent,
                              child: const SizedBox(height: 6),
                            ),
                          ),
                        ),
                      ),
                      Container(width: 1, height: 28, color: colors.border),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: item.delta! > 0 && peak > 0
                                ? item.delta! / peak
                                : 0,
                            child: ColoredBox(
                              color: colors.positive,
                              child: const SizedBox(height: 6),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 58,
                  child: Text(
                    signedGpaText(item.delta),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color: item.delta! < 0 ? colors.urgent : colors.positive,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (widget.onViewAll != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: widget.onViewAll,
              child: const Text('查看全部'),
            ),
          ),
      ],
    );
  }
}

class GpaRulesPage extends StatelessWidget {
  const GpaRulesPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('绩点计算规则')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('西北工业大学 · 满绩 4.1', style: Theme.of(context).textTheme.titleLarge),
        const ListTile(
          title: Text('加权 GPA'),
          subtitle: Text('Σ（课程学分 × 课程绩点）÷ Σ（参与计绩课程学分）'),
        ),
        const ListTile(
          dense: true,
          title: Text(
            '正式 GPA 使用每门课程的有效数值绩点，0 绩点照常计入。没有有效绩点的课程不进入 GPA 分母。以下等级和百分制换算用于预测。',
          ),
        ),
        const ListTile(title: Text('百分制')),
        for (final band in NwpuGpaRules.bands)
          ListTile(
            dense: true,
            title: Text(band.label),
            trailing: Text(band.points.toStringAsFixed(1)),
          ),
        const ListTile(title: Text('五级制')),
        for (final entry in NwpuGpaRules.levels.entries)
          ListTile(
            dense: true,
            title: Text(entry.key),
            trailing: Text(entry.value.toStringAsFixed(1)),
          ),
      ],
    ),
  );
}
