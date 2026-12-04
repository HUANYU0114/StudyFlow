import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

String _twoDigits(int value) => value.toString().padLeft(2, '0');

String clockLabel(int minutes) =>
    '${_twoDigits(minutes ~/ 60)}:${_twoDigits(minutes % 60)}';

Future<int?> pickClock(BuildContext context, int? initial, String title) {
  final minute = (initial ?? 480).clamp(0, 1439);
  final mobile = Theme.of(context).platform == TargetPlatform.android;
  Widget picker(BuildContext context) =>
      _ClockPicker(minute: minute, title: title, mobile: mobile);

  return mobile
      ? showModalBottomSheet<int>(
          context: context,
          useSafeArea: true,
          builder: picker,
        )
      : showDialog<int>(context: context, builder: picker);
}

class _ClockPicker extends StatefulWidget {
  const _ClockPicker({
    required this.minute,
    required this.title,
    required this.mobile,
  });

  final int minute;
  final String title;
  final bool mobile;

  @override
  State<_ClockPicker> createState() => _ClockPickerState();
}

class _ClockPickerState extends State<_ClockPicker> {
  late int _hour = widget.minute ~/ 60;
  late int _minute = widget.minute % 60;
  late final _hours = FixedExtentScrollController(initialItem: _hour);
  late final _minutes = FixedExtentScrollController(initialItem: _minute);

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  void _pick(bool hour, int value) => setState(() {
    if (hour) {
      _hour = value;
    } else {
      _minute = value;
    }
  });

  Future<void> _edit(bool hour) async {
    final value = await showDialog<int>(
      context: context,
      builder: (context) => _ClockNumberDialog(
        label: hour ? '小时' : '分钟',
        limit: hour ? 23 : 59,
        initial: hour ? _hour : _minute,
      ),
    );
    if (!mounted || value == null) return;
    _pick(hour, value);
    if (widget.mobile) (hour ? _hours : _minutes).jumpToItem(value);
  }

  Widget _column(bool hour) {
    final key = ValueKey(hour ? 'clock-hour' : 'clock-minute');
    final label = hour ? '时' : '分';
    final value = hour ? _hour : _minute;
    final count = hour ? 24 : 60;
    if (widget.mobile) {
      return GestureDetector(
        key: key,
        onDoubleTap: () => _edit(hour),
        child: CupertinoPicker(
          scrollController: hour ? _hours : _minutes,
          itemExtent: 36,
          looping: true,
          onSelectedItemChanged: (value) => _pick(hour, value),
          children: [
            for (var index = 0; index < count; index++)
              Center(child: Text('${_twoDigits(index)} $label')),
          ],
        ),
      );
    }
    return Builder(
      builder: (context) => InkWell(
        key: key,
        onTap: () async {
          final box = context.findRenderObject()! as RenderBox;
          final overlay =
              Navigator.of(context).overlay!.context.findRenderObject()!
                  as RenderBox;
          final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
          final picked = await showMenu<int>(
            context: context,
            position: RelativeRect.fromSize(origin & box.size, overlay.size),
            initialValue: value,
            items: [
              for (var index = 0; index < count; index++)
                PopupMenuItem(
                  value: index,
                  child: Text('${_twoDigits(index)} $label'),
                ),
            ],
          );
          if (mounted && picked != null) _pick(hour, picked);
        },
        onDoubleTap: () => _edit(hour),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${_twoDigits(value)} $label'),
              const Icon(Icons.arrow_drop_down),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    void cancel() => Navigator.pop(context);
    void confirm() => Navigator.pop(context, _hour * 60 + _minute);
    if (!widget.mobile) {
      return AlertDialog(
        title: Text(widget.title),
        content: Wrap(
          spacing: FlowMetrics.field,
          runSpacing: FlowMetrics.gap,
          children: [_column(true), _column(false)],
        ),
        actions: [
          TextButton(onPressed: cancel, child: const Text('取消')),
          FilledButton(onPressed: confirm, child: const Text('确定')),
        ],
      );
    }
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 280,
        child: Column(
          children: [
            ListTile(
              title: Text(widget.title),
              leading: TextButton(onPressed: cancel, child: const Text('取消')),
              trailing: TextButton(onPressed: confirm, child: const Text('确定')),
            ),
            Expanded(
              child: CupertinoTheme(
                data: CupertinoTheme.of(context).copyWith(
                  brightness: Theme.of(context).brightness,
                  textTheme: CupertinoTextThemeData(
                    pickerTextStyle: Theme.of(context).textTheme.titleLarge!
                        .copyWith(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(child: _column(true)),
                    Expanded(child: _column(false)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClockNumberDialog extends StatefulWidget {
  const _ClockNumberDialog({
    required this.label,
    required this.limit,
    required this.initial,
  });

  final String label;
  final int limit;
  final int initial;

  @override
  State<_ClockNumberDialog> createState() => _ClockNumberDialogState();
}

class _ClockNumberDialogState extends State<_ClockNumberDialog> {
  final _form = GlobalKey<FormState>();
  late final _input = TextEditingController.fromValue(
    TextEditingValue(
      text: _twoDigits(widget.initial),
      selection: const TextSelection(baseOffset: 0, extentOffset: 2),
    ),
  );

  void _confirm() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, int.parse(_input.text));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('输入${widget.label}'),
    content: CallbackShortcuts(
      bindings: {
        if (Theme.of(context).platform == TargetPlatform.windows) ...{
          const SingleActivator(LogicalKeyboardKey.enter): _confirm,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _confirm,
        },
      },
      child: Form(
        key: _form,
        child: TextFormField(
          key: const ValueKey('clock-number-input'),
          controller: _input,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _confirm(),
          validator: (value) {
            if (!RegExp(r'^[0-9]{1,2}$').hasMatch(value ?? '') ||
                int.parse(value!) > widget.limit) {
              return '请输入 00–${widget.limit}';
            }
            return null;
          },
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _confirm, child: const Text('确定')),
    ],
  );
}
