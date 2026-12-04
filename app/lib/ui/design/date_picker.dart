import 'package:flutter/material.dart';

import '../../domain/item_timing.dart';
import 'theme.dart';

Future<DateTime?> pickCivilDate(
  BuildContext context,
  DateTime initial, {
  required String label,
}) => showDialog<DateTime>(
  context: context,
  builder: (_) => _CivilDateDialog(initial: initial, label: label),
);

class _CivilDateDialog extends StatefulWidget {
  const _CivilDateDialog({required this.initial, required this.label});
  final DateTime initial;
  final String label;

  @override
  State<_CivilDateDialog> createState() => _CivilDateDialogState();
}

class _CivilDateDialogState extends State<_CivilDateDialog> {
  late final first = DateTime(
    widget.initial.year < 1900 ? widget.initial.year : 1900,
  );
  late final last = DateTime(
    widget.initial.year > 2200 ? widget.initial.year : 2200,
    12,
    31,
  );
  late DateTime selected = DateTime(
    widget.initial.year,
    widget.initial.month,
    widget.initial.day,
  );
  late DateTime display = selected;
  int mode = 0;

  void _jump(int year, int month) {
    final target = DateTime(year, month);
    if (target.isBefore(first) || target.isAfter(last)) return;
    final limit = DateUtils.getDaysInMonth(target.year, target.month);
    setState(() {
      selected = DateTime(
        target.year,
        target.month,
        selected.day.clamp(1, limit),
      );
      display = target;
      mode = 0;
    });
  }

  Widget _day(int index) {
    final number = index + 2 - DateTime(display.year, display.month).weekday;
    if (number < 1 ||
        number > DateUtils.getDaysInMonth(display.year, display.month)) {
      return const SizedBox(height: 40);
    }
    final date = DateTime(display.year, display.month, number);
    final colors = Theme.of(context).colorScheme;
    final active = DateUtils.isSameDay(date, selected);
    return Semantics(
      label: civilKey(date),
      selected: active,
      button: true,
      child: InkWell(
        key: ValueKey('pick-${civilKey(date)}'),
        customBorder: const CircleBorder(),
        onTap: () => setState(() => selected = date),
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? colors.primary : null,
            border: DateUtils.isSameDay(date, DateTime.now()) && !active
                ? Border.all(color: colors.primary)
                : null,
          ),
          child: Text(
            '$number',
            style: TextStyle(color: active ? colors.onPrimary : null),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    title: Text(widget.label),
    content: SizedBox(
      width: 330,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '上个月',
                onPressed: display.year == first.year && display.month == 1
                    ? null
                    : () => _jump(display.year, display.month - 1),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: TextButton(
                  style: mode == 1
                      ? TextButton.styleFrom(
                          backgroundColor: context.flow.selected,
                        )
                      : null,
                  onPressed: () => setState(() => mode = mode == 1 ? 0 : 1),
                  child: Text('${display.year} 年'),
                ),
              ),
              Flexible(
                child: TextButton(
                  style: mode == 2
                      ? TextButton.styleFrom(
                          backgroundColor: context.flow.selected,
                        )
                      : null,
                  onPressed: () => setState(() => mode = mode == 2 ? 0 : 2),
                  child: Text('${display.month} 月'),
                ),
              ),
              IconButton(
                tooltip: '下个月',
                onPressed: display.year == last.year && display.month == 12
                    ? null
                    : () => _jump(display.year, display.month + 1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (mode == 1)
            SizedBox(
              height: 280,
              child: YearPicker(
                firstDate: first,
                lastDate: last,
                selectedDate: display,
                onChanged: (year) => _jump(year.year, display.month),
              ),
            )
          else if (mode == 2)
            Wrap(
              spacing: 4,
              children: [
                for (var month = 1; month <= 12; month++)
                  TextButton(
                    onPressed: () => _jump(display.year, month),
                    style: month == display.month
                        ? TextButton.styleFrom(
                            backgroundColor: context.flow.selected,
                          )
                        : null,
                    child: Text('$month 月'),
                  ),
              ],
            )
          else ...[
            const SizedBox(height: 6),
            Row(
              children: [
                for (final label in const ['一', '二', '三', '四', '五', '六', '日'])
                  Expanded(child: Center(child: Text(label))),
              ],
            ),
            const SizedBox(height: 4),
            for (var row = 0; row < 6; row++)
              Row(
                children: [
                  for (var column = 0; column < 7; column++)
                    Expanded(child: _day(row * 7 + column)),
                ],
              ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, civilDay(selected)),
        child: const Text('确定'),
      ),
    ],
  );
}
