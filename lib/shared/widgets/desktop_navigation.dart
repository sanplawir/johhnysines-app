import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../focus/app_focus.dart';
import 'johhnysines_wordmark.dart';

class DesktopNavigation extends StatelessWidget {
  const DesktopNavigation({
    super.key,
    required this.selectedIndex,
    required this.focusNodes,
    required this.onSelect,
  });

  static const double width = 184;
  final int selectedIndex;
  final List<FocusNode> focusNodes;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final items = [
      (Icons.home_outlined, l10n.home),
      (Icons.search_rounded, l10n.search),
      (Icons.explore_outlined, l10n.explore),
      (Icons.video_library_outlined, l10n.library),
      (Icons.settings_outlined, l10n.settings),
    ];
    assert(items.length == focusNodes.length);

    return Material(
      color: colors.surfaceContainerLow,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: colors.outlineVariant)),
        ),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 40, 14, 20),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(1, 4, 0, 24),
              child: JohhnySinesWordmark(markSize: 26, fontSize: 18),
            ),
            for (final (index, (icon, label)) in items.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: _DesktopDestination(
                  focusNode: focusNodes[index],
                  label: label,
                  icon: icon,
                  selected: index == selectedIndex,
                  onTap: () => onSelect(index),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DesktopDestination extends StatefulWidget {
  const _DesktopDestination({
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final FocusNode focusNode;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_DesktopDestination> createState() => _DesktopDestinationState();
}

class _DesktopDestinationState extends State<_DesktopDestination> {
  bool focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = widget.selected
        ? colors.primary
        : colors.onSurfaceVariant;
    final radius = BorderRadius.circular(10);
    return Semantics(
      selected: widget.selected,
      child: Ink(
        decoration: BoxDecoration(
          color: widget.selected ? colors.primary.withValues(alpha: .12) : null,
          borderRadius: radius,
          border: AppFocus.border(
            context,
            focused: showFocusIndicator(context, focused),
          ),
        ),
        child: InkWell(
          focusNode: widget.focusNode,
          onFocusChange: (value) => setState(() => focused = value),
          onTap: widget.onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 13),
            child: Row(
              children: [
                Icon(widget.icon, size: 20, color: foreground),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.label,
                    style: TextStyle(color: foreground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
