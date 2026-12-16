import 'package:flutter/material.dart';
import '../../domain/free_classroom.dart';

/// Group only names returned by the selected campus. No remote building query.
String roomArea(String name) {
  final cleaned = name.replaceFirst(RegExp(r'^(?:友谊|长安)校区[\s·-]*'), '').trim();
  return RegExp(
        r'^(教[东西南北]|[\u4e00-\u9fff]{1,8}(?:楼|馆|区|院|中心))',
      ).firstMatch(cleaned)?.group(1) ??
      '其他';
}

class ClassroomFilter {
  const ClassroomFilter({this.first = 1, this.last = 13, this.minimum = 1});
  final int first, last, minimum;
}

class ClassroomFilterPage extends StatefulWidget {
  const ClassroomFilterPage({
    super.key,
    required this.initial,
    required this.areas,
    required this.selected,
    required this.campus,
    required this.snapshot,
  });
  final ClassroomFilter initial;
  final Set<String> areas, selected;
  final String campus;
  final RoomSnapshot? snapshot;
  @override
  State<ClassroomFilterPage> createState() => _FilterState();
}

class _FilterState extends State<ClassroomFilterPage> {
  late int first = widget.initial.first,
      last = widget.initial.last,
      minimum = widget.initial.minimum;
  late final selected = {...widget.selected};
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = widget.snapshot
        ?.filter(first, last, minimum)
        .where(
          (r) =>
              r.campus == widget.campus &&
              (selected.isEmpty || selected.contains(roomArea(r.name))),
        )
        .length;
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(title, style: theme.textTheme.titleMedium),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('筛选教室'),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              first = 1;
              last = 13;
              minimum = 1;
              selected.clear();
            }),
            child: const Text('重置'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: [
                      heading(
                        widget.campus.isEmpty
                            ? '教室区域'
                            : '${widget.campus} · 教室区域',
                      ),
                      if (widget.areas.isEmpty)
                        const Text('查询后可按教室名称筛选区域。')
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ChoiceChip(
                              label: const Text('全部区域'),
                              selected: selected.isEmpty,
                              onSelected: (_) => setState(selected.clear),
                            ),
                            for (final area in widget.areas.toList()..sort())
                              FilterChip(
                                label: Text(area),
                                selected: selected.contains(area),
                                onSelected: (on) => setState(() {
                                  if (on) {
                                    selected.add(area);
                                  } else {
                                    selected.remove(area);
                                  }
                                }),
                              ),
                          ],
                        ),
                      heading(
                        first == last ? '第 $first 节' : '第 $first 至 $last 节',
                      ),
                      RangeSlider(
                        min: 1,
                        max: 13,
                        divisions: 12,
                        values: RangeValues(first.toDouble(), last.toDouble()),
                        labels: RangeLabels('$first 节', '$last 节'),
                        onChanged: (r) => setState(() {
                          first = r.start.round();
                          last = r.end.round();
                          minimum = minimum.clamp(1, last - first + 1);
                        }),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '至少连续空闲',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          IconButton.filledTonal(
                            tooltip: '减少一节',
                            onPressed: minimum == 1
                                ? null
                                : () => setState(() => minimum--),
                            icon: const Icon(Icons.remove),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              '$minimum 节',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          IconButton.filledTonal(
                            tooltip: '增加一节',
                            onPressed: minimum == last - first + 1
                                ? null
                                : () => setState(() => minimum++),
                            icon: const Icon(Icons.add),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '只筛选已获取的总览，各校区分别记住区域选择。',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, (
                        ClassroomFilter(
                          first: first,
                          last: last,
                          minimum: minimum,
                        ),
                        selected,
                      )),
                      child: Text(
                        count == null || widget.areas.isEmpty
                            ? '应用筛选'
                            : '查看 $count 间教室',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
