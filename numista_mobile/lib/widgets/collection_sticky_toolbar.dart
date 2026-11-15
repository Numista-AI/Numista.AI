import 'package:flutter/material.dart';

enum CollectionLimitMode { all, last50, last100 }

/// Pinned 56 px search-and-filter toolbar for My Collection's Coins tab.
class CollectionStickyToolbarDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;

  const CollectionStickyToolbarDelegate({required this.child});

  @override
  double get minExtent => 56.0;

  @override
  double get maxExtent => 56.0;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox(
      height: 56.0,
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant CollectionStickyToolbarDelegate oldDelegate) {
    return true;
  }
}

class CollectionStickyToolbar extends StatelessWidget {
  final TextEditingController searchCtrl;
  final FocusNode searchFocus;
  final String searchQuery;
  final VoidCallback onClearSearch;
  final String originFilter;
  final ValueChanged<String> onOriginFilterChanged;
  final bool isCardView;
  final ValueChanged<bool> onViewModeChanged;
  final CollectionLimitMode limitMode;
  final ValueChanged<CollectionLimitMode> onLimitModeChanged;
  final bool showOnlyPopulated;
  final ValueChanged<bool> onToggleColumnVisibility;
  final VoidCallback onPanLeft;
  final VoidCallback onPanRight;
  final bool canScrollLeft;
  final bool canScrollRight;
  final VoidCallback? onAiReferenceSearch;
  final VoidCallback? onGenerateReport;
  final Color bgColor;
  final Color surfaceColor;
  final Color borderColor;
  final Color textColor;
  final Color subtextColor;
  final Color accentColor;

  const CollectionStickyToolbar({
    super.key = const ValueKey('ff2-sticky-toolbar'),
    required this.searchCtrl,
    required this.searchFocus,
    required this.searchQuery,
    required this.onClearSearch,
    required this.originFilter,
    required this.onOriginFilterChanged,
    required this.isCardView,
    required this.onViewModeChanged,
    required this.limitMode,
    required this.onLimitModeChanged,
    required this.showOnlyPopulated,
    required this.onToggleColumnVisibility,
    required this.onPanLeft,
    required this.onPanRight,
    this.canScrollLeft = true,
    this.canScrollRight = true,
    this.onAiReferenceSearch,
    this.onGenerateReport,
    required this.bgColor,
    required this.surfaceColor,
    required this.borderColor,
    required this.textColor,
    required this.subtextColor,
    required this.accentColor,
  });

  static const _kLabelStyle = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      child: Container(
        height: 56,
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: bgColor,
          border: Border(
            bottom: BorderSide(color: borderColor, width: 1),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = constraints.maxWidth;
            final showWideOrigin = contentWidth >= 1000;
            final showSearchLabel = contentWidth >= 560;

            return Row(
              children: [
                // 1. Search (highest priority, fills remaining width)
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 120),
                    child: SizedBox(
                      height: 48,
                      child: TextField(
                        controller: searchCtrl,
                        focusNode: searchFocus,
                        style: _kLabelStyle.copyWith(color: textColor),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: surfaceColor,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: borderColor, width: 1.5),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: borderColor, width: 1.5),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: accentColor, width: 2.0),
                          ),
                          hintText: showWideOrigin
                              ? 'Year, series, grade...'
                              : null,
                          hintStyle: _kLabelStyle.copyWith(color: subtextColor),
                          prefixIcon: showSearchLabel
                              ? Padding(
                                  padding: const EdgeInsets.only(left: 10, right: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.search, size: 20, color: subtextColor),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Search',
                                        style: _kLabelStyle.copyWith(color: subtextColor),
                                      ),
                                    ],
                                  ),
                                )
                              : Semantics(
                                  label: 'Search',
                                  child: Tooltip(
                                    message: 'Search',
                                    child: Icon(Icons.search, size: 20, color: subtextColor),
                                  ),
                                ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          suffixIcon: searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: Icon(Icons.clear, size: 20, color: subtextColor),
                                  tooltip: 'Clear search',
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  onPressed: onClearSearch,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // 2. Origin filter: segments >= 1000 px, dropdown < 1000 px
                if (showWideOrigin)
                  _buildOriginSegments()
                else
                  _buildOriginDropdown(),
                const SizedBox(width: 8),

                // 3. Table | Cards view toggle
                _buildViewToggle(),
                const SizedBox(width: 8),

                // 4. More menu (Show limit, AI Reference Search, Report, Table controls)
                _buildMoreMenu(),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildOriginSegments() {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segmentButton(
            label: 'All coins',
            active: originFilter == 'All',
            onTap: () => onOriginFilterChanged('All'),
            isLeft: true,
          ),
          _segmentButton(
            label: 'U.S.',
            active: originFilter == 'U.S.',
            onTap: () => onOriginFilterChanged('U.S.'),
          ),
          _segmentButton(
            label: 'World',
            active: originFilter == 'World',
            onTap: () => onOriginFilterChanged('World'),
            isRight: true,
          ),
        ],
      ),
    );
  }

  Widget _buildOriginDropdown() {
    return SizedBox(
      height: 48,
      child: PopupMenuButton<String>(
        tooltip: 'Origin filter',
        color: surfaceColor,
        onSelected: onOriginFilterChanged,
        itemBuilder: (context) => [
          _originMenuItem('All', 'All coins'),
          _originMenuItem('U.S.', 'U.S.'),
          _originMenuItem('World', 'World'),
        ],
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: surfaceColor,
            border: Border.all(color: borderColor),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Origin: $originFilter',
                style: _kLabelStyle.copyWith(color: textColor),
              ),
              const SizedBox(width: 2),
              Icon(Icons.arrow_drop_down, size: 22, color: textColor),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _originMenuItem(String value, String label) {
    return PopupMenuItem<String>(
      value: value,
      height: 48,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (originFilter == value) ...[
            Icon(Icons.check, size: 18, color: accentColor),
            const SizedBox(width: 8),
          ],
          Text(label, style: _kLabelStyle.copyWith(color: textColor)),
        ],
      ),
    );
  }

  Widget _buildViewToggle() {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segmentButton(
            label: 'Table',
            icon: Icons.table_chart_outlined,
            active: !isCardView,
            onTap: () => onViewModeChanged(false),
            isLeft: true,
          ),
          _segmentButton(
            label: 'Cards',
            icon: Icons.grid_view_outlined,
            active: isCardView,
            onTap: () => onViewModeChanged(true),
            isRight: true,
          ),
        ],
      ),
    );
  }

  Widget _segmentButton({
    required String label,
    IconData? icon,
    required bool active,
    required VoidCallback onTap,
    bool isLeft = false,
    bool isRight = false,
  }) {
    final radius = BorderRadius.only(
      topLeft: isLeft ? const Radius.circular(5) : Radius.zero,
      bottomLeft: isLeft ? const Radius.circular(5) : Radius.zero,
      topRight: isRight ? const Radius.circular(5) : Radius.zero,
      bottomRight: isRight ? const Radius.circular(5) : Radius.zero,
    );
    return InkWell(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        height: 48,
        constraints: const BoxConstraints(minWidth: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? accentColor : Colors.transparent,
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 18,
                color: active ? Colors.white : textColor,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: _kLabelStyle.copyWith(
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? Colors.white : textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMoreMenu() {
    return SizedBox(
      height: 48,
      child: PopupMenuButton<String>(
        tooltip: 'More options',
        color: surfaceColor,
        onSelected: (action) {
          switch (action) {
            case 'limit_all':
              onLimitModeChanged(CollectionLimitMode.all);
              break;
            case 'limit_100':
              onLimitModeChanged(CollectionLimitMode.last100);
              break;
            case 'limit_50':
              onLimitModeChanged(CollectionLimitMode.last50);
              break;
            case 'ai_search':
              onAiReferenceSearch?.call();
              break;
            case 'generate_report':
              onGenerateReport?.call();
              break;
            case 'columns':
              onToggleColumnVisibility(!showOnlyPopulated);
              break;
            case 'scroll_left':
              onPanLeft();
              break;
            case 'scroll_right':
              onPanRight();
              break;
          }
        },
        itemBuilder: (context) => [
          _moreItem(
            value: 'limit_all',
            label: 'Show: All',
            checked: limitMode == CollectionLimitMode.all,
          ),
          _moreItem(
            value: 'limit_100',
            label: 'Show: Last 100',
            checked: limitMode == CollectionLimitMode.last100,
          ),
          _moreItem(
            value: 'limit_50',
            label: 'Show: Last 50',
            checked: limitMode == CollectionLimitMode.last50,
          ),
          if (onAiReferenceSearch != null) ...[
            const PopupMenuDivider(),
            _moreItem(
              value: 'ai_search',
              label: 'AI Reference Search',
              icon: Icons.manage_search,
            ),
          ],
          if (onGenerateReport != null)
            _moreItem(
              value: 'generate_report',
              label: 'Generate AI Report Now',
              icon: Icons.auto_awesome,
            ),
          if (!isCardView) ...[
            const PopupMenuDivider(),
            _moreItem(
              value: 'columns',
              label: showOnlyPopulated
                  ? 'Columns… (Only with data)'
                  : 'Columns… (All columns)',
              icon: Icons.view_column_outlined,
            ),
            _moreItem(
              value: 'scroll_left',
              label: 'Scroll left',
              icon: Icons.chevron_left_rounded,
              enabled: canScrollLeft,
            ),
            _moreItem(
              value: 'scroll_right',
              label: 'Scroll right',
              icon: Icons.chevron_right_rounded,
              enabled: canScrollRight,
            ),
          ],
        ],
        child: Container(
          height: 48,
          constraints: const BoxConstraints(minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: surfaceColor,
            border: Border.all(color: borderColor),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'More',
                style: _kLabelStyle.copyWith(color: textColor),
              ),
              const SizedBox(width: 2),
              Icon(Icons.arrow_drop_down, size: 22, color: textColor),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _moreItem({
    required String value,
    required String label,
    bool checked = false,
    IconData? icon,
    bool enabled = true,
  }) {
    final color = enabled ? textColor : subtextColor;
    return PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      height: 48,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (checked) ...[
            Icon(Icons.check, size: 18, color: accentColor),
            const SizedBox(width: 8),
          ] else if (icon != null) ...[
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            style: _kLabelStyle.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
