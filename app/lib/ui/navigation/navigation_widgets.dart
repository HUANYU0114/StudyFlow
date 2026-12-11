import 'package:flutter/material.dart';

import '../design/components.dart';
import '../design/theme.dart';
import 'destinations.dart';

class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.glass,
    this.hasReleaseUpdate = false,
  });

  final Destination selected;
  final ValueChanged<Destination> onSelect;
  final bool glass;
  final bool hasReleaseUpdate;

  @override
  Widget build(BuildContext context) => GlassSurface(
    glass: glass,
    blur: true,
    radius: 0,
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
    child: Material(
      color: Colors.transparent,
      child: Row(
        children: [
          for (final destination in Destination.mobile)
            Expanded(
              child: _DestinationButton(
                destination: destination,
                selected:
                    selected == destination ||
                    (destination == Destination.academics &&
                        Destination.academicChildren.contains(selected)),
                onSelect: onSelect,
                mobile: true,
                hasUpdate:
                    hasReleaseUpdate && destination == Destination.settings,
              ),
            ),
        ],
      ),
    ),
  );
}

class DesktopNavigation extends StatelessWidget {
  const DesktopNavigation({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onToggle,
    required this.expanded,
    required this.glass,
    this.hasReleaseUpdate = false,
  });

  final Destination selected;
  final ValueChanged<Destination> onSelect;
  final VoidCallback onToggle;
  final bool expanded;
  final bool glass;
  final bool hasReleaseUpdate;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: expanded ? 214 : 64,
      child: GlassSurface(
        glass: glass,
        radius: 0,
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
        child: Material(
          color: Colors.transparent,
          child: ListView(
            children: [
              Row(
                children: [
                  if (expanded) const Expanded(child: FlowBrand()),
                  IconButton(
                    tooltip: expanded ? '收起导航' : '展开导航',
                    onPressed: onToggle,
                    icon: Icon(expanded ? Icons.menu_open : Icons.menu),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 44,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              for (final destination in Destination.mobile)
                _DestinationButton(
                  destination: destination,
                  selected:
                      selected == destination ||
                      (destination == Destination.academics &&
                          Destination.academicChildren.contains(selected)),
                  onSelect: onSelect,
                  expanded: expanded,
                  hasUpdate:
                      hasReleaseUpdate && destination == Destination.settings,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DestinationButton extends StatelessWidget {
  const _DestinationButton({
    required this.destination,
    required this.selected,
    required this.onSelect,
    this.mobile = false,
    this.expanded = true,
    this.hasUpdate = false,
  });

  final Destination destination;
  final bool selected;
  final ValueChanged<Destination> onSelect;
  final bool mobile;
  final bool expanded;
  final bool hasUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = context.flow;
    final foreground = selected ? colors.accent : colors.muted;
    final title = destination.mobileLabel;
    final destinationIcon = Icon(
      destination.icon,
      color: foreground,
      size: mobile ? 21 : 20,
    );
    final icon = hasUpdate ? Badge(child: destinationIcon) : destinationIcon;
    final label = Text(
      title,
      maxLines: mobile ? 1 : null,
      overflow: mobile ? TextOverflow.ellipsis : null,
      style: TextStyle(
        color: foreground,
        fontSize: mobile ? 11 : 13,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
    );
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: selected,
      label: hasUpdate ? '$title，有新版本' : title,
      excludeSemantics: true,
      onTap: () => onSelect(destination),
      child: Tooltip(
        message: title,
        excludeFromSemantics: true,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: selected ? colors.selected : Colors.transparent,
          ),
          child: InkWell(
            key: ValueKey('nav-${destination.name}'),
            onTap: () => onSelect(destination),
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: expanded && !mobile ? 10 : 3,
                  vertical: 4,
                ),
                child: mobile
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [icon, const SizedBox(height: 2), label],
                      )
                    : expanded
                    ? Row(
                        children: [
                          icon,
                          const SizedBox(width: 10),
                          Flexible(child: label),
                        ],
                      )
                    : Center(child: icon),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class QuickAddMenu extends StatefulWidget {
  const QuickAddMenu({
    super.key,
    required this.onSelect,
    this.includeCourse = false,
    this.toolbar = false,
    this.compact = false,
    this.asListTile = false,
  });

  final ValueChanged<QuickAction> onSelect;
  final bool includeCourse;
  final bool toolbar;
  final bool compact;
  final bool asListTile;

  @override
  State<QuickAddMenu> createState() => _QuickAddMenuState();
}

class _QuickAddMenuState extends State<QuickAddMenu> {
  final _anchor = GlobalKey();

  Future<void> _showActions() async {
    final button = _anchor.currentContext!.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final origin = button.localToGlobal(Offset.zero, ancestor: overlay);
    final items = [
      for (final action in QuickAction.values)
        if (action != QuickAction.course || widget.includeCourse)
          PopupMenuItem(
            value: action,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(action.icon, color: context.flow.accent),
              title: Text(action.title),
            ),
          ),
    ];
    final selected = await showMenu<QuickAction>(
      context: context,
      semanticLabel: '快速新增',
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      position: RelativeRect.fromLTRB(
        origin.dx,
        widget.toolbar
            ? origin.dy + button.size.height
            : origin.dy - items.length * 48 - 16,
        overlay.size.width - origin.dx - button.size.width,
        overlay.size.height - origin.dy,
      ),
      items: items,
    );
    if (selected != null && mounted) widget.onSelect(selected);
  }

  @override
  Widget build(BuildContext context) => widget.asListTile
      ? ListTile(
          key: _anchor,
          title: const Text('新建事项'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _showActions,
        )
      : widget.compact
      ? SizedBox(
          key: _anchor,
          height: 44,
          width: 44,
          child: IconButton.filled(
            key: const ValueKey('quick-add'),
            tooltip: '快速新增',
            onPressed: _showActions,
            icon: const Icon(Icons.add),
          ),
        )
      : widget.toolbar
      ? Tooltip(
          key: _anchor,
          message: '快速新增',
          child: FilledButton.tonalIcon(
            key: const ValueKey('quick-add'),
            onPressed: _showActions,
            icon: const Icon(Icons.add),
            label: const Text('新建'),
          ),
        )
      : SizedBox(
          key: _anchor,
          width: 48,
          height: 48,
          child: FloatingActionButton(
            key: const ValueKey('quick-add'),
            tooltip: '快速新增',
            elevation: 2,
            shape: const CircleBorder(),
            backgroundColor: context.flow.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            onPressed: _showActions,
            child: const Icon(Icons.add_rounded, size: 29),
          ),
        );
}
