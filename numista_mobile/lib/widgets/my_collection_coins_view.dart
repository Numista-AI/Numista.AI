import 'package:flutter/material.dart';
import '../models/collection_row.dart';
import 'collection_sticky_toolbar.dart';

/// Safe horizontal metrics helper for ScrollControllers that may be attached
/// to a 2D TableView or detached during view toggles.
({double maxExtent, double viewport, double offset})?
    safeHorizontalMetricsFor(ScrollController controller) {
  if (!controller.hasClients) return null;
  try {
    final pos = controller.position;
    if (!pos.hasContentDimensions) return null;
    return (
      maxExtent: pos.maxScrollExtent,
      viewport: pos.viewportDimension,
      offset: controller.offset,
    );
  } catch (_) {
    return null;
  }
}

/// Compact 48 px header row shared across all My Collection tabs.
class MyCollectionCompactHeader extends StatelessWidget {
  final String currentTab;
  final ValueChanged<String> onTabChanged;
  final Widget? totalsWidget;
  final bool showBetaChip;
  final Color textColor;
  final Color surfaceColor;
  final Color borderColor;
  final Color accentColor;

  static const List<String> kTabs = [
    'All',
    'Coins',
    'Currency',
    'Non-Legal Tender',
  ];

  const MyCollectionCompactHeader({
    super.key,
    required this.currentTab,
    required this.onTabChanged,
    this.totalsWidget,
    this.showBetaChip = true,
    required this.textColor,
    required this.surfaceColor,
    required this.borderColor,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Flexible(
            child: Text(
              'My Collection',
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                height: 1.2,
                color: textColor,
              ),
            ),
          ),
          if (showBetaChip) ...[
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: accentColor,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'Beta',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  height: 1.2,
                  color: Colors.white,
                ),
              ),
            ),
          ],
          const Spacer(),
          if (totalsWidget != null) ...[
            totalsWidget!,
            const SizedBox(width: 12),
          ],
          Semantics(
            button: true,
            label: 'Showing: $currentTab',
            child: SizedBox(
              height: 48,
              child: PopupMenuButton<String>(
                tooltip: 'Switch collection view',
                color: surfaceColor,
                onSelected: onTabChanged,
                itemBuilder: (context) => kTabs
                    .map(
                      (tab) => PopupMenuItem<String>(
                        value: tab,
                        height: 48,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (currentTab == tab) ...[
                              Icon(Icons.check, size: 18, color: accentColor),
                              const SizedBox(width: 8),
                            ],
                            Text(
                              tab,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: currentTab == tab
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                height: 1.3,
                                color: textColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    border: Border.all(color: borderColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Showing: $currentTab',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                          color: textColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.arrow_drop_down, size: 22, color: textColor),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Extracted single-scroll Coins tab view with pinned sticky toolbar.
/// Owns [_searchCtrl], [_searchFocus], and [_tvHorizCtrl] as state fields so
/// search focus and horizontal table scroll state survive pinned-header rebuilds.
class MyCollectionCoinsView extends StatefulWidget {
  final List<CollectionRow> rows;
  final bool isCollectionEmpty;
  final bool filterLocally;
  final String initialSearchQuery;
  final ValueChanged<String>? onSearchChanged;
  final String originFilter;
  final ValueChanged<String>? onOriginFilterChanged;
  final bool isCardView;
  final ValueChanged<bool>? onViewModeChanged;
  final CollectionLimitMode limitMode;
  final ValueChanged<CollectionLimitMode>? onLimitModeChanged;
  final bool showOnlyPopulated;
  final ValueChanged<bool>? onShowOnlyPopulatedChanged;
  final VoidCallback? onAiReferenceSearch;
  final VoidCallback? onGenerateReport;
  final Widget Function(BuildContext context, CollectionRow row, int index)
      cardBuilder;
  final Widget Function(
    BuildContext context,
    List<CollectionRow> rows,
    ScrollController horizCtrl,
  ) tableBuilder;
  final WidgetBuilder? emptyStateBuilder;
  final SliverGridDelegate? gridDelegate;
  final ScrollController? scrollController;
  final Color bgColor;
  final Color surfaceColor;
  final Color borderColor;
  final Color textColor;
  final Color subtextColor;
  final Color accentColor;

  const MyCollectionCoinsView({
    super.key,
    required this.rows,
    this.isCollectionEmpty = false,
    this.filterLocally = false,
    this.initialSearchQuery = '',
    this.onSearchChanged,
    this.originFilter = 'All',
    this.onOriginFilterChanged,
    this.isCardView = true,
    this.onViewModeChanged,
    this.limitMode = CollectionLimitMode.all,
    this.onLimitModeChanged,
    this.showOnlyPopulated = true,
    this.onShowOnlyPopulatedChanged,
    this.onAiReferenceSearch,
    this.onGenerateReport,
    required this.cardBuilder,
    required this.tableBuilder,
    this.emptyStateBuilder,
    this.gridDelegate,
    this.scrollController,
    required this.bgColor,
    required this.surfaceColor,
    required this.borderColor,
    required this.textColor,
    required this.subtextColor,
    required this.accentColor,
  });

  @override
  State<MyCollectionCoinsView> createState() => MyCollectionCoinsViewState();
}

class MyCollectionCoinsViewState extends State<MyCollectionCoinsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _tvHorizCtrl = ScrollController();

  late String _searchQuery;
  late String _originFilter;
  late bool _isCardView;
  late CollectionLimitMode _limitMode;
  late bool _showOnlyPopulated;

  TextEditingController get searchController => _searchCtrl;
  FocusNode get searchFocusNode => _searchFocus;
  ScrollController get tableHorizontalController => _tvHorizCtrl;

  @override
  void initState() {
    super.initState();
    _searchQuery = widget.initialSearchQuery.toLowerCase();
    if (widget.initialSearchQuery.isNotEmpty) {
      _searchCtrl.text = widget.initialSearchQuery;
    }
    _originFilter = widget.originFilter;
    _isCardView = widget.isCardView;
    _limitMode = widget.limitMode;
    _showOnlyPopulated = widget.showOnlyPopulated;

    _searchCtrl.addListener(_handleSearchChanged);
  }

  @override
  void didUpdateWidget(covariant MyCollectionCoinsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.originFilter != oldWidget.originFilter) {
      _originFilter = widget.originFilter;
    }
    if (widget.isCardView != oldWidget.isCardView) {
      _isCardView = widget.isCardView;
    }
    if (widget.limitMode != oldWidget.limitMode) {
      _limitMode = widget.limitMode;
    }
    if (widget.showOnlyPopulated != oldWidget.showOnlyPopulated) {
      _showOnlyPopulated = widget.showOnlyPopulated;
    }
  }

  void _handleSearchChanged() {
    final next = _searchCtrl.text.toLowerCase();
    if (next != _searchQuery) {
      setState(() => _searchQuery = next);
      widget.onSearchChanged?.call(_searchCtrl.text);
    }
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_handleSearchChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _tvHorizCtrl.dispose();
    super.dispose();
  }

  void _panTable(bool scrollRight) {
    final metrics = safeHorizontalMetricsFor(_tvHorizCtrl);
    if (metrics == null) return;
    final panDelta = metrics.viewport * 0.6;
    final target = scrollRight
        ? (metrics.offset + panDelta).clamp(0.0, metrics.maxExtent)
        : (metrics.offset - panDelta).clamp(0.0, metrics.maxExtent);
    _tvHorizCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  void _toggleColumnVisibility(bool nextShowOnlyPopulated) {
    setState(() => _showOnlyPopulated = nextShowOnlyPopulated);
    widget.onShowOnlyPopulatedChanged?.call(nextShowOnlyPopulated);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final metrics = safeHorizontalMetricsFor(_tvHorizCtrl);
      if (metrics != null && metrics.offset > metrics.maxExtent) {
        _tvHorizCtrl.jumpTo(metrics.maxExtent);
      }
    });
  }

  List<CollectionRow> _visibleRows() {
    if (!widget.filterLocally) return widget.rows;
    return widget.rows.where((row) {
      final m = row.data;
      if (_originFilter != 'All') {
        final country = (m['Country'] ?? m['country'] ?? '')
            .toString()
            .toLowerCase()
            .trim();
        const usNames = {
          'united states',
          'us',
          'usa',
          'u.s.',
          'u.s.a.',
          'united states of america',
        };
        final isUs = m['is_foreign'] == false || usNames.contains(country);
        if (_originFilter == 'U.S.' && !isUs) return false;
        if (_originFilter == 'World' && isUs) return false;
      }
      if (_searchQuery.isNotEmpty) {
        final haystack = [
          m['Year'],
          m['year'],
          m['Mint Mark'],
          m['mint_mark'],
          m['Denomination'],
          m['denomination'],
          m['Program/Series'],
          m['program_series'],
          m['Theme/Subject'],
          m['theme_subject'],
          m['Condition'],
          m['condition'],
          m['Variety'],
          m['variety'],
          m['Country'],
          m['country'],
        ].where((v) => v != null).map((v) => v.toString().toLowerCase()).join(' ');
        if (!haystack.contains(_searchQuery)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final visibleRows = _visibleRows();

    return CustomScrollView(
      controller: widget.scrollController,
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: CollectionStickyToolbarDelegate(
            child: ListenableBuilder(
              listenable: _tvHorizCtrl,
              builder: (context, _) {
                final metrics = safeHorizontalMetricsFor(_tvHorizCtrl);
                final canLeft = metrics == null || metrics.offset > 0;
                final canRight =
                    metrics == null || metrics.offset < metrics.maxExtent;

                return CollectionStickyToolbar(
                  key: const ValueKey('ff2-sticky-toolbar'),
                  searchCtrl: _searchCtrl,
                  searchFocus: _searchFocus,
                  searchQuery: _searchQuery,
                  onClearSearch: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                    widget.onSearchChanged?.call('');
                  },
                  originFilter: _originFilter,
                  onOriginFilterChanged: (val) {
                    setState(() => _originFilter = val);
                    widget.onOriginFilterChanged?.call(val);
                  },
                  isCardView: _isCardView,
                  onViewModeChanged: (cardView) {
                    setState(() => _isCardView = cardView);
                    widget.onViewModeChanged?.call(cardView);
                  },
                  limitMode: _limitMode,
                  onLimitModeChanged: (mode) {
                    setState(() => _limitMode = mode);
                    widget.onLimitModeChanged?.call(mode);
                  },
                  showOnlyPopulated: _showOnlyPopulated,
                  onToggleColumnVisibility: _toggleColumnVisibility,
                  onPanLeft: () => _panTable(false),
                  onPanRight: () => _panTable(true),
                  canScrollLeft: canLeft,
                  canScrollRight: canRight,
                  onAiReferenceSearch: widget.onAiReferenceSearch,
                  onGenerateReport: widget.onGenerateReport,
                  bgColor: widget.bgColor,
                  surfaceColor: widget.surfaceColor,
                  borderColor: widget.borderColor,
                  textColor: widget.textColor,
                  subtextColor: widget.subtextColor,
                  accentColor: widget.accentColor,
                );
              },
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.only(top: 12, bottom: 16),
          sliver: _buildBodySliver(context, visibleRows),
        ),
      ],
    );
  }

  Widget _buildBodySliver(BuildContext context, List<CollectionRow> rows) {
    if (widget.isCollectionEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: widget.emptyStateBuilder?.call(context) ??
            Center(
              child: Text(
                'No coins in collection.',
                style: TextStyle(fontSize: 18, color: widget.subtextColor),
              ),
            ),
      );
    }

    if (rows.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Text(
            'No coins match your filter.',
            style: TextStyle(fontSize: 18, color: widget.subtextColor),
          ),
        ),
      );
    }

    if (_isCardView) {
      return SliverConstrainedCrossAxis(
        maxExtent: 1440,
        sliver: SliverGrid(
          gridDelegate: widget.gridDelegate ??
              const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
                childAspectRatio: 0.75,
              ),
          delegate: SliverChildBuilderDelegate(
            (context, index) => widget.cardBuilder(context, rows[index], index),
            childCount: rows.length,
          ),
        ),
      );
    }

    return SliverFillRemaining(
      hasScrollBody: true,
      child: Builder(
        builder: (context) {
          try {
            return widget.tableBuilder(context, rows, _tvHorizCtrl);
          } catch (e, stack) {
            debugPrint('Collection table build error: $e\n$stack');
            return Center(
              child: Text(
                'Table view unavailable.',
                style: TextStyle(fontSize: 18, color: widget.subtextColor),
              ),
            );
          }
        },
      ),
    );
  }
}
