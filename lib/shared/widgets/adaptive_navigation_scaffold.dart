import 'package:flutter/material.dart';

typedef NavigationItem = ({IconData icon, String label});

/// Bottom bar on phones, side rail from 600 dp on.
class AdaptiveNavigationScaffold extends StatelessWidget {
  const AdaptiveNavigationScaffold({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.body,
    this.appBar,
  });

  static const double railBreakpoint = 600;

  final List<NavigationItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget body;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final useRail = MediaQuery.sizeOf(context).width >= railBreakpoint;
    final isLtr = Directionality.of(context) == TextDirection.ltr;

    return Scaffold(
      appBar: appBar,
      body: Row(
        children: [
          if (useRail)
            NavigationRail(
              scrollable: true,
              labelType: NavigationRailLabelType.all,
              selectedIndex: selectedIndex,
              onDestinationSelected: onSelected,
              destinations: [
                for (final item in items)
                  NavigationRailDestination(
                    icon: Icon(item.icon),
                    label: Text(item.label),
                  ),
              ],
            ),
          // The key keeps the pages alive when rotating toggles the rail.
          Expanded(
            key: const ValueKey('navigation-body'),
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: useRail && isLtr,
              removeRight: useRail && !isLtr,
              child: body,
            ),
          ),
        ],
      ),
      bottomNavigationBar:
          useRail
              ? null
              : NavigationBar(
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                selectedIndex: selectedIndex,
                onDestinationSelected: onSelected,
                destinations: [
                  for (final item in items)
                    NavigationDestination(
                      icon: Icon(item.icon),
                      label: item.label,
                    ),
                ],
              ),
    );
  }
}
