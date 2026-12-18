import 'package:flutter/material.dart';

final _campusPrefix = RegExp(r'^(?:友谊|长安)校区[\s·-]*');
final _wing = RegExp(
  r'^教(?:学)?([东西])楼?[\s·\-—]*(?:第)?([A-Da-dＡ-Ｄａ-ｄ])(?=[座区楼栋\d\s\-—·]|$)',
);

final _otherArea = RegExp(r'^(教[南北]|[\u4e00-\u9fff]{1,8}(?:楼|馆|区|院|中心))');

/// Map both official names and short room codes to the same building.
/// Keep the original room name and free periods on the result card.
String roomArea(String name) {
  final cleaned = name.trim().replaceFirst(_campusPrefix, '');
  final match = _wing.firstMatch(cleaned);
  if (match != null) {
    final code = match[2]!.toUpperCase().codeUnitAt(0);
    final letter = String.fromCharCode(code >= 0xff21 ? code - 0xfee0 : code);
    return '教学${match[1]}楼$letter座';
  }
  if (cleaned.startsWith('教学东楼') || cleaned.startsWith('教东')) {
    return '教学东楼（未标座）';
  }
  if (cleaned.startsWith('教学西楼') || cleaned.startsWith('教西')) {
    return '教学西楼（未标座）';
  }
  return _otherArea.firstMatch(cleaned)?.group(1) ?? '其他';
}

class ClassroomFilter {
  const ClassroomFilter({this.first = 1, this.last = 13, this.minimum = 1});
  final int first, last, minimum;

  String get summary =>
      first == last ? '第$first节' : '第$first–$last节 · 连续至少 $minimum 节';
}

class ClassroomFilters extends StatefulWidget {
  const ClassroomFilters({
    super.key,
    required this.filter,
    required this.areas,
    required this.selected,
    required this.onAreas,
    required this.onFilter,
    required this.date,
    required this.onDate,
    required this.enabled,
  });
  final ClassroomFilter filter;
  final List<String> areas;
  final Set<String> selected;
  final ValueChanged<Set<String>> onAreas;
  final ValueChanged<ClassroomFilter> onFilter;
  final String date;
  final VoidCallback onDate;
  final bool enabled;

  @override
  State<ClassroomFilters> createState() => _ClassroomFiltersState();
}

class _ClassroomFiltersState extends State<ClassroomFilters> {
  bool editingAreas = false;
  bool editingPeriods = false;
  static const multi = '多选教学楼';

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final first = filter.first, last = filter.last, minimum = filter.minimum;
    final selected = widget.selected;
    final label = selected.isEmpty ? '全部教学楼' : selected.join('、');
    final dateButton = OutlinedButton.icon(
      onPressed: widget.enabled ? widget.onDate : null,
      icon: const Icon(Icons.calendar_today_outlined, size: 18),
      label: Text(widget.date),
    );
    final building = PopupMenuButton<String>(
      tooltip: '选择教学楼',
      enabled: widget.enabled && widget.areas.isNotEmpty,
      position: PopupMenuPosition.under,
      onSelected: (value) {
        setState(() => editingAreas = value == multi);
        if (value != multi) widget.onAreas({if (value.isNotEmpty) value});
      },
      itemBuilder: (_) => [
        for (final area in ['', ...widget.areas])
          CheckedPopupMenuItem(
            value: area,
            checked: area.isEmpty ? selected.isEmpty : selected.contains(area),
            child: Text(area.isEmpty ? '全部教学楼' : area),
          ),
        if (widget.areas.length > 1) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: multi, child: Text(multi)),
        ],
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.outline),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.expand_more_rounded, size: 20),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            if (widget.areas.isEmpty) return dateButton;
            if (box.maxWidth < 320 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [dateButton, const SizedBox(height: 8), building],
              );
            }
            return Row(
              children: [
                Expanded(child: dateButton),
                const SizedBox(width: 8),
                Expanded(child: building),
              ],
            );
          },
        ),
        if (editingAreas) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final area in widget.areas)
                FilterChip(
                  label: Text(area),
                  selected: selected.contains(area),
                  onSelected: (on) {
                    final next = {...selected};
                    if (on) {
                      next.add(area);
                    } else {
                      next.remove(area);
                    }
                    widget.onAreas(next);
                  },
                ),
              TextButton(
                onPressed: () => setState(() => editingAreas = false),
                child: const Text('完成'),
              ),
            ],
          ),
        ],
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () =>
                    setState(() => editingPeriods = !editingPeriods),
                child: Row(
                  children: [
                    Expanded(child: Text(filter.summary)),
                    Icon(
                      editingPeriods ? Icons.expand_less : Icons.expand_more,
                    ),
                  ],
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                widget.onAreas({});
                widget.onFilter(const ClassroomFilter());
                setState(() {
                  editingPeriods = false;
                  editingAreas = false;
                });
              },
              child: const Text('重置'),
            ),
          ],
        ),
        if (editingPeriods) ...[
          RangeSlider(
            min: 1,
            max: 13,
            divisions: 12,
            values: RangeValues(first.toDouble(), last.toDouble()),
            labels: RangeLabels('$first 节', '$last 节'),
            onChanged: (r) {
              final a = r.start.round(), b = r.end.round();
              widget.onFilter(
                ClassroomFilter(
                  first: a,
                  last: b,
                  minimum: minimum.clamp(1, b - a + 1),
                ),
              );
            },
          ),
          Row(
            children: [
              const Expanded(child: Text('至少连续空闲')),
              IconButton.filledTonal(
                tooltip: '减少一节',
                icon: const Icon(Icons.remove),
                onPressed: minimum == 1
                    ? null
                    : () => widget.onFilter(
                        ClassroomFilter(
                          first: first,
                          last: last,
                          minimum: minimum - 1,
                        ),
                      ),
              ),
              Text(' $minimum 节 '),
              IconButton.filledTonal(
                tooltip: '增加一节',
                icon: const Icon(Icons.add),
                onPressed: minimum == last - first + 1
                    ? null
                    : () => widget.onFilter(
                        ClassroomFilter(
                          first: first,
                          last: last,
                          minimum: minimum + 1,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
