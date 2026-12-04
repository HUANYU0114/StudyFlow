import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

Future<Color?> pickThemeColor(BuildContext context, int? current) =>
    showDialog<Color>(
      context: context,
      builder: (_) =>
          _AccentPicker(initial: Color(current ?? brandPrimary.toARGB32())),
    );

class _AccentPicker extends StatefulWidget {
  const _AccentPicker({required this.initial});
  final Color initial;

  @override
  State<_AccentPicker> createState() => _AccentPickerState();
}

class _AccentPickerState extends State<_AccentPicker> {
  late HSVColor hsv = HSVColor.fromColor(widget.initial);
  late final hex = TextEditingController(text: _hex(widget.initial));
  bool valid = true;

  String _hex(Color value) => (value.toARGB32() & 0xffffff)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  void _use(HSVColor value) => setState(() {
    hsv = value;
    hex.text = _hex(value.toColor());
    valid = true;
  });

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = hsv.toColor();
    final preview = studyFlowTheme(
      Theme.of(context).brightness,
      accent: color.toARGB32(),
    );
    return AlertDialog(
      scrollable: true,
      title: const Text('主题调色盘'),
      content: SizedBox(
        width: 390,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Theme(
              data: preview,
              child: Builder(
                builder: (context) => Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.flow.selected,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(child: Text('实时预览')),
                      FilledButton(onPressed: () {}, child: const Text('示例按钮')),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              children: [
                for (final (preset, label) in const [
                  (brandPrimary, '雾蓝紫'),
                  (Color(0xff83b4ea), '晴蓝'),
                  (Color(0xff87c7b6), '薄荷'),
                  (Color(0xffd49db6), '山茶'),
                  (Color(0xffaf9ee3), '暮紫'),
                  (Color(0xffe9b781), '蜜杏'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    showCheckmark: false,
                    avatar: CircleAvatar(backgroundColor: preset),
                    selected: color.toARGB32() == preset.toARGB32(),
                    onSelected: (_) => _use(HSVColor.fromColor(preset)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('accent-hex'),
              controller: hex,
              decoration: InputDecoration(
                labelText: 'HEX',
                prefixText: '#',
                errorText: valid ? null : '请输入 6 位十六进制颜色',
              ),
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [LengthLimitingTextInputFormatter(7)],
              onChanged: (value) => setState(() {
                final raw = value.trim().replaceFirst('#', '');
                valid = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw);
                if (valid) {
                  hsv = HSVColor.fromColor(
                    Color(0xff000000 | int.parse(raw, radix: 16)),
                  );
                }
              }),
            ),
            for (final (label, value, max, change) in [
              ('色相', hsv.hue, 360.0, hsv.withHue),
              ('饱和度', hsv.saturation, 1.0, hsv.withSaturation),
              ('明度', hsv.value, 1.0, hsv.withValue),
            ])
              Row(
                children: [
                  SizedBox(width: 65, child: Text(label)),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          left: 20,
                          right: 20,
                          child: IgnorePointer(
                            child: Container(
                              height: 6,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                gradient: LinearGradient(
                                  colors: [
                                    for (var i = 0; i <= 6; i++)
                                      change(max * i / 6).toColor(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Slider(
                          label: label,
                          activeColor: Colors.transparent,
                          inactiveColor: Colors.transparent,
                          thumbColor: Theme.of(context).colorScheme.primary,
                          value: value,
                          max: max,
                          onChanged: (next) => _use(change(next)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _use(HSVColor.fromColor(brandPrimary)),
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, color) : null,
          child: const Text('确认保存'),
        ),
      ],
    );
  }
}
