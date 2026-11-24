import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/custom_report_models.dart';
import '../services/auth_service.dart';
import '../services/custom_report_engine.dart';
import '../services/custom_report_entitlement.dart';
import '../services/custom_report_exporter.dart';
import '../services/custom_report_service.dart';
import '../services/guest_seed_service.dart';
import '../services/valuation_resolver.dart';
import '../widgets/auth_gate.dart';

/// Plan A: Custom Reports (Print / Save as PDF & CSV) — v1.1
///
/// Senior-friendly (60+) 3-step plain-English report builder:
///   1. What to include
///   2. What to show & how to order it
///   3. Preview, Print, or Save
///
/// Typography & tap targets aligned to 60+ accessibility standard:
///   - 18px on-screen body copy
///   - 56px tall primary action buttons (Print, Download PDF, Download CSV, Save Report)
///   - High-contrast black-on-white print preview surface
class CustomReportsScreen extends StatefulWidget {
  /// Optional test-only overrides so widget tests can verify Demo isolation,
  /// Free vs Founding Beta Lifetime gating, and stale CPG manual refresh
  /// deterministically without live Firebase/network calls.
  final List<ReportSourceItem>? initialItems;
  final SpotPricesMeta? initialSpotMeta;
  final CustomReportEntitlement? initialEntitlement;
  final List<CustomReportDefinition>? initialSavedReports;
  final Future<int> Function(List<String> coinIds)? onRefreshCpgOverride;
  final Future<void> Function(EvaluatedReportResult result)? onPrintOverride;
  final Future<void> Function(EvaluatedReportResult result)? onDownloadPdfOverride;
  final Future<void> Function(EvaluatedReportResult result)? onDownloadCsvOverride;
  final Future<CustomReportDefinition> Function(CustomReportDefinition def)?
      onSaveReportOverride;
  final VoidCallback? onSignUpOverride;

  const CustomReportsScreen({
    super.key,
    this.initialItems,
    this.initialSpotMeta,
    this.initialEntitlement,
    this.initialSavedReports,
    this.onRefreshCpgOverride,
    this.onPrintOverride,
    this.onDownloadPdfOverride,
    this.onDownloadCsvOverride,
    this.onSaveReportOverride,
    this.onSignUpOverride,
  });

  @override
  State<CustomReportsScreen> createState() => _CustomReportsScreenState();
}

class _CustomReportsScreenState extends State<CustomReportsScreen> {
  static const _kNavy = Color(0xFF0B1A2E);
  static const _kBlue = Color(0xFF1D4F91);
  static const _kBorder = Color(0xFFCBD5E1);
  static const _kSurface = Colors.white;
  static const _kPageBg = Color(0xFFF8FAFC);

  static const List<(String, String)> _kMetalOptions = [
    ('silver', 'Silver'),
    ('gold', 'Gold'),
    ('platinum', 'Platinum'),
    ('base', 'Copper / Nickel / Clad'),
    ('other', 'Other'),
  ];

  static const List<String> _kMintOptions = [
    'P',
    'D',
    'S',
    'W',
    'CC',
    'O',
    'No Mint Mark',
  ];

  static const List<String> _kGradeOptions = [
    'Certified MS',
    'Certified PF',
    'Circulated',
    'Raw / Ungraded',
  ];

  static const List<(String, String)> _kCategoryOptions = [
    ('coin', 'Coins'),
    ('currency', 'Banknotes / Currency'),
    ('set', 'Sets'),
    ('world', 'Medals / World Items'),
  ];

  bool _loading = true;
  bool _refreshingCpg = false;
  bool _exporting = false;
  String? _statusMessage;

  CustomReportEntitlement _entitlement =
      CustomReportEntitlement.resolve(isDemoMode: true);
  List<ReportSourceItem> _allItems = const [];
  SpotPricesMeta _spotMeta = SpotPricesMeta.demoDefault;
  List<CustomReportDefinition> _savedReports = const [];
  Map<String, List<String>> _distinctOptions = const {
    'denominations': [],
    'series': [],
    'countries': ['USA'],
    'storageLocations': [],
  };

  CustomReportDefinition _activeDef = CustomReportDefinition.builtInStarters.first;
  EvaluatedReportResult? _evaluated;

  final TextEditingController _fromYearCtrl = TextEditingController();
  final TextEditingController _toYearCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _fromYearCtrl.dispose();
    _toYearCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);

    final isDemo = GuestSeedService.isBrowseDemoMode;

    final CustomReportEntitlement ent;
    if (widget.initialEntitlement != null) {
      ent = widget.initialEntitlement!;
    } else if (isDemo) {
      ent = CustomReportEntitlement.resolve(isDemoMode: true);
    } else {
      ent = await CustomReportService.loadEntitlement();
    }

    final List<ReportSourceItem> items;
    if (widget.initialItems != null) {
      items = widget.initialItems!;
    } else {
      items = await CustomReportService.loadReportItems();
    }

    final SpotPricesMeta spot;
    if (widget.initialSpotMeta != null) {
      spot = widget.initialSpotMeta!;
    } else {
      spot = await CustomReportService.fetchSpotPricesWithMeta();
    }

    final List<CustomReportDefinition> saved;
    if (widget.initialSavedReports != null) {
      saved = List<CustomReportDefinition>.from(widget.initialSavedReports!);
    } else if (isDemo) {
      saved = const [];
    } else {
      saved = await CustomReportService.loadSavedReports();
    }

    if (!mounted) return;

    final distinct = CustomReportEngine.extractDistinctFilterOptions(items);
    final def = CustomReportDefinition.builtInStarters.first;
    _syncYearControllers(def.filters);

    setState(() {
      _entitlement = ent;
      _allItems = items;
      _spotMeta = spot;
      _savedReports = saved;
      _distinctOptions = distinct;
      _activeDef = def;
      _evaluated = CustomReportEngine.evaluate(
        definition: def,
        items: items,
        spotMeta: spot,
      );
      _loading = false;
    });
  }

  void _syncYearControllers(ReportFilter f) {
    _fromYearCtrl.text = f.yearMin?.toString() ?? '';
    _toYearCtrl.text = f.yearMax?.toString() ?? '';
  }

  void _updateDefinition(CustomReportDefinition next) {
    setState(() {
      _activeDef = next;
      _evaluated = CustomReportEngine.evaluate(
        definition: next,
        items: _allItems,
        spotMeta: _spotMeta,
      );
    });
  }

  void _selectDefinition(CustomReportDefinition def) {
    _syncYearControllers(def.filters);
    _updateDefinition(def);
  }

  void _showDemoBlockedDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Sign Up to Generate Reports',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          CustomReportEntitlement.demoBlockedCta,
          style: TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Keep Browsing', style: TextStyle(fontSize: 16)),
          ),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                if (widget.onSignUpOverride != null) {
                  widget.onSignUpOverride!();
                } else {
                  GuestSeedService.deactivateBrowseDemo();
                  AuthGate.navigateTo(context, initialAuthTab: 1);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _kBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Sign Up', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
  }

  void _showUpgradeDialog(String featureName) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Upgrade to Unlock $featureName',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Free accounts can preview and print all 4 ready-made starter reports. '
          'Upgrade to Pro (\$4.99/mo) or Estate (\$29/yr) for custom report filters, '
          'unlimited saved reports, PDF downloads, and CSV downloads.',
          style: TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePrint() async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    final result = _evaluated;
    if (result == null) return;
    setState(() => _exporting = true);
    try {
      if (widget.onPrintOverride != null) {
        await widget.onPrintOverride!(result);
      } else {
        await CustomReportExporter.printReport(result);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleDownloadPdf() async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    if (!_entitlement.canDownloadPdf) {
      _showUpgradeDialog('PDF Download');
      return;
    }
    final result = _evaluated;
    if (result == null) return;
    setState(() => _exporting = true);
    try {
      if (widget.onDownloadPdfOverride != null) {
        await widget.onDownloadPdfOverride!(result);
      } else {
        await CustomReportExporter.downloadPdf(result);
      }
      if (mounted) {
        setState(() => _statusMessage = 'PDF ready for download.');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleDownloadCsv() async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    if (!_entitlement.canDownloadCsv) {
      _showUpgradeDialog('CSV Download');
      return;
    }
    final result = _evaluated;
    if (result == null) return;
    setState(() => _exporting = true);
    try {
      if (widget.onDownloadCsvOverride != null) {
        await widget.onDownloadCsvOverride!(result);
      } else {
        await CustomReportExporter.downloadCsv(result);
      }
      if (mounted) {
        setState(() => _statusMessage = 'CSV downloaded.');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleSaveOrEdit({bool saveAsCopy = false}) async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    if (!_entitlement.canSaveOrEdit) {
      _showUpgradeDialog('Saved Custom Reports');
      return;
    }

    final initialName = saveAsCopy || _activeDef.isStarter
        ? '${_activeDef.name} (Copy)'
        : _activeDef.name;
    final ctrl = TextEditingController(text: initialName);

    final confirmedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          saveAsCopy || _activeDef.isStarter
              ? 'Save Custom Report'
              : 'Edit Saved Report Name',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        content: TextField(
          controller: ctrl,
          maxLength: 100,
          style: const TextStyle(fontSize: 18),
          decoration: const InputDecoration(
            labelText: 'Report Name',
            hintText: 'e.g., All Silver Coins (Safe #1)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(fontSize: 16)),
          ),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: () {
                final text = ctrl.text.trim();
                if (text.isNotEmpty) Navigator.of(ctx).pop(text);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _kBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Save', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (confirmedName == null || confirmedName.isEmpty) return;

    final toSave = _activeDef.copyWith(
      id: (saveAsCopy || _activeDef.isStarter) ? '' : _activeDef.id,
      name: confirmedName,
      isStarter: saveAsCopy ? true : _activeDef.isStarter,
    );

    final saved = widget.onSaveReportOverride != null
        ? await widget.onSaveReportOverride!(toSave)
        : await CustomReportService.saveReport(toSave);

    if (!mounted) return;
    final updated = [
      saved,
      ..._savedReports.where((r) => r.id != saved.id),
    ];
    setState(() {
      _savedReports = updated;
      _statusMessage = 'Saved "${saved.name}".';
    });
    _selectDefinition(saved);
  }

  Future<void> _handleDeleteReport(CustomReportDefinition report) async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Delete Saved Report?',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Remove "${report.name}" from your saved reports? Your coins are not affected.',
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel', style: TextStyle(fontSize: 16)),
          ),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              child: const Text('Delete', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;

    await CustomReportService.deleteReport(report.id);
    if (!mounted) return;
    setState(() {
      _savedReports = _savedReports.where((r) => r.id != report.id).toList();
      if (_activeDef.id == report.id) {
        _selectDefinition(CustomReportDefinition.builtInStarters.first);
      }
      _statusMessage = 'Deleted "${report.name}".';
    });
  }

  /// Manual-only CPG refresh triggered exclusively by the user clicking the
  /// banner button (Plan A v1.1 Q2 Option A — zero silent auto-refresh).
  Future<void> _handleManualRefreshCpg() async {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    final staleIds = _evaluated?.staleCpgCoinIds ?? const <String>[];
    if (staleIds.isEmpty) return;

    setState(() => _refreshingCpg = true);
    try {
      final count = widget.onRefreshCpgOverride != null
          ? await widget.onRefreshCpgOverride!(staleIds)
          : await CustomReportService.refreshStaleCpgPrices(
              userId: AuthService.userIdentifier,
              coinIds: staleIds,
            );
      if (widget.initialItems == null) {
        final reloaded = await CustomReportService.loadReportItems();
        if (mounted) {
          _allItems = reloaded;
        }
      }
      if (!mounted) return;
      setState(() {
        _evaluated = CustomReportEngine.evaluate(
          definition: _activeDef,
          items: _allItems,
          spotMeta: _spotMeta,
        );
        _statusMessage = count > 0
            ? 'Refreshed CPG retail prices for $count coin${count == 1 ? '' : 's'}.'
            : 'No CPG prices were updated at this time; Melt/AI values remain shown.';
      });
    } finally {
      if (mounted) setState(() => _refreshingCpg = false);
    }
  }

  void _toggleFilterChip(
    List<String> current,
    String value,
    ReportFilter Function(List<String> next) apply,
  ) {
    if (GuestSeedService.isBrowseDemoMode || _entitlement.isDemo) {
      _showDemoBlockedDialog();
      return;
    }
    if (!_entitlement.canUseCustomBuilder) {
      _showUpgradeDialog('Custom Report Filters');
      return;
    }
    final next = List<String>.from(current);
    if (next.contains(value)) {
      next.remove(value);
    } else {
      next.add(value);
    }
    _updateDefinition(_activeDef.copyWith(filters: apply(next)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final result = _evaluated ??
        CustomReportEngine.evaluate(
          definition: _activeDef,
          items: _allItems,
          spotMeta: _spotMeta,
        );
    final isDemo = GuestSeedService.isBrowseDemoMode || _entitlement.isDemo;

    return Container(
      color: _kPageBg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(isDemo),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              _buildStatusBanner(_statusMessage!),
            ],
            if (isDemo) ...[
              const SizedBox(height: 16),
              _buildDemoNoticeBanner(),
            ],
            const SizedBox(height: 20),
            _buildStartersAndSavedSection(isDemo),
            const SizedBox(height: 20),
            _buildStep1Filters(isDemo),
            const SizedBox(height: 20),
            _buildStep2ColumnsAndOrder(isDemo),
            const SizedBox(height: 20),
            _buildStep3PreviewAndActions(result, isDemo),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDemo) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Custom Reports',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: _kNavy,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'Build a plain-English report of your collection to print or save as PDF or CSV.',
                style: TextStyle(fontSize: 18, color: Color(0xFF334155)),
              ),
            ],
          ),
        ),
        if (!isDemo && _entitlement.hasEstateAccess)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFD97706)),
            ),
            child: const Text(
              'Full Access Included',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFF92400E),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildStatusBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        border: Border.all(color: const Color(0xFF10B981)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_outline, color: Color(0xFF047857)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 18, color: Color(0xFF065F46)),
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _statusMessage = null),
            icon: const Icon(Icons.close, color: Color(0xFF065F46)),
            tooltip: 'Dismiss',
          ),
        ],
      ),
    );
  }

  Widget _buildDemoNoticeBanner() {
    return Container(
      key: const Key('custom_reports_demo_banner'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        border: Border.all(color: _kBlue, width: 1.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          const Text(
            'Read-only sample preview — ${CustomReportEntitlement.demoBlockedCta}',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _kNavy,
            ),
          ),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: () {
                if (widget.onSignUpOverride != null) {
                  widget.onSignUpOverride!();
                } else {
                  GuestSeedService.deactivateBrowseDemo();
                  AuthGate.navigateTo(context, initialAuthTab: 1);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _kBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Sign Up Free', style: TextStyle(fontSize: 18)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartersAndSavedSection(bool isDemo) {
    return _sectionCard(
      title: 'Ready-Made Starters & Saved Reports',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'One-click starter reports:',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: CustomReportDefinition.builtInStarters.map((starter) {
              final selected = _activeDef.id == starter.id;
              return ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: OutlinedButton(
                  onPressed: () {
                    if (isDemo && starter.id != 'starter_silver_coins') {
                      _showDemoBlockedDialog();
                      return;
                    }
                    _selectDefinition(starter);
                  },
                  style: OutlinedButton.styleFrom(
                    backgroundColor: selected ? _kBlue : Colors.white,
                    foregroundColor: selected ? Colors.white : _kNavy,
                    side: BorderSide(
                      color: selected ? _kBlue : _kBorder,
                      width: selected ? 2 : 1,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                  ),
                  child: Text(
                    starter.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (_savedReports.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text(
              'My Saved Reports:',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: _kNavy,
              ),
            ),
            const SizedBox(height: 10),
            ..._savedReports.map((saved) {
              final selected = _activeDef.id == saved.id;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: selected ? const Color(0xFFEFF6FF) : Colors.white,
                  border: Border.all(
                    color: selected ? _kBlue : _kBorder,
                    width: selected ? 1.5 : 1,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      saved.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: _kNavy,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => _selectDefinition(saved),
                          child: const Text('Run', style: TextStyle(fontSize: 18)),
                        ),
                        TextButton(
                          onPressed: () {
                            _selectDefinition(saved);
                            _handleSaveOrEdit(saveAsCopy: false);
                          },
                          child: const Text('Edit', style: TextStyle(fontSize: 18)),
                        ),
                        TextButton(
                          onPressed: () => _handleDeleteReport(saved),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red.shade700,
                          ),
                          child:
                              const Text('Delete', style: TextStyle(fontSize: 18)),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildStep1Filters(bool isDemo) {
    final f = _activeDef.filters;
    final denoms = _distinctOptions['denominations'] ?? const <String>[];
    final series = _distinctOptions['series'] ?? const <String>[];
    final countries = _distinctOptions['countries'] ?? const <String>['USA'];
    final locations = _distinctOptions['storageLocations'] ?? const <String>[];

    return _sectionCard(
      title: 'Step 1: What to include',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 10. Owned vs. Wishlist
          const Text(
            'Collection or Wishlist',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              ('owned', 'My Collection (Owned)'),
              ('wishlist', 'My Wishlist'),
              ('both', 'Both'),
            ].map((opt) {
              return ChoiceChip(
                label: Text(opt.$2, style: const TextStyle(fontSize: 18)),
                selected: f.ownership == opt.$1,
                onSelected: (_) {
                  if (isDemo) {
                    _showDemoBlockedDialog();
                    return;
                  }
                  if (!_entitlement.canUseCustomBuilder) {
                    _showUpgradeDialog('Custom Report Filters');
                    return;
                  }
                  _updateDefinition(
                    _activeDef.copyWith(
                      filters: f.copyWith(ownership: opt.$1),
                    ),
                  );
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 16),

          // 1. Metal / Composition
          _filterChipGroup(
            label: 'Metal / Composition',
            options: _kMetalOptions,
            selected: f.metals,
            onToggle: (v) => _toggleFilterChip(
              f.metals,
              v,
              (next) => f.copyWith(metals: next),
            ),
          ),
          const SizedBox(height: 16),

          // 8. Category
          _filterChipGroup(
            label: 'Category',
            options: _kCategoryOptions,
            selected: f.categories,
            onToggle: (v) => _toggleFilterChip(
              f.categories,
              v,
              (next) => f.copyWith(categories: next),
            ),
          ),
          const SizedBox(height: 16),

          // 4. Year Range
          const Text(
            'Year Range',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 170,
                child: TextField(
                  controller: _fromYearCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'From Year',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    if (isDemo || !_entitlement.canUseCustomBuilder) return;
                    final parsed = int.tryParse(val.trim());
                    _updateDefinition(
                      _activeDef.copyWith(
                        filters: parsed == null
                            ? f.copyWith(clearYearMin: true)
                            : f.copyWith(yearMin: parsed),
                      ),
                    );
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: TextField(
                  controller: _toYearCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'To Year',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    if (isDemo || !_entitlement.canUseCustomBuilder) return;
                    final parsed = int.tryParse(val.trim());
                    _updateDefinition(
                      _activeDef.copyWith(
                        filters: parsed == null
                            ? f.copyWith(clearYearMax: true)
                            : f.copyWith(yearMax: parsed),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 2. Denomination
          if (denoms.isNotEmpty) ...[
            _filterChipGroup(
              label: 'Denomination',
              options: denoms.map((d) => (d, d)).toList(),
              selected: f.denominations,
              onToggle: (v) => _toggleFilterChip(
                f.denominations,
                v,
                (next) => f.copyWith(denominations: next),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 5. Mint / Mint Mark
          _filterChipGroup(
            label: 'Mint / Mint Mark',
            options: _kMintOptions.map((m) => (m, m)).toList(),
            selected: f.mints,
            onToggle: (v) => _toggleFilterChip(
              f.mints,
              v,
              (next) => f.copyWith(mints: next),
            ),
          ),
          const SizedBox(height: 16),

          // 6. Grade / Condition
          _filterChipGroup(
            label: 'Grade / Condition',
            options: _kGradeOptions.map((g) => (g, g)).toList(),
            selected: f.grades,
            onToggle: (v) => _toggleFilterChip(
              f.grades,
              v,
              (next) => f.copyWith(grades: next),
            ),
          ),
          const SizedBox(height: 16),

          // 3. Series / Program
          if (series.isNotEmpty) ...[
            _filterChipGroup(
              label: 'Series / Program',
              options: series.take(24).map((s) => (s, s)).toList(),
              selected: f.series,
              onToggle: (v) => _toggleFilterChip(
                f.series,
                v,
                (next) => f.copyWith(series: next),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 7. Country
          if (countries.isNotEmpty) ...[
            _filterChipGroup(
              label: 'Country',
              options: countries.take(20).map((c) => (c, c)).toList(),
              selected: f.countries,
              onToggle: (v) => _toggleFilterChip(
                f.countries,
                v,
                (next) => f.copyWith(countries: next),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 9. Storage Location
          if (locations.isNotEmpty)
            _filterChipGroup(
              label: 'Storage Location',
              options: locations.map((l) => (l, l)).toList(),
              selected: f.storageLocations,
              onToggle: (v) => _toggleFilterChip(
                f.storageLocations,
                v,
                (next) => f.copyWith(storageLocations: next),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterChipGroup({
    required String label,
    required List<(String, String)> options,
    required List<String> selected,
    required void Function(String value) onToggle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: _kNavy,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: options.map((opt) {
            final isSelected = selected.contains(opt.$1);
            return FilterChip(
              label: Text(opt.$2, style: const TextStyle(fontSize: 18)),
              selected: isSelected,
              onSelected: (_) => onToggle(opt.$1),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildStep2ColumnsAndOrder(bool isDemo) {
    return _sectionCard(
      title: 'Step 2: What to show & how to order it',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Columns to include (check at least one):',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: ReportColumn.values.map((col) {
              final checked = _activeDef.columns.contains(col);
              return FilterChip(
                label: Text(col.label, style: const TextStyle(fontSize: 18)),
                selected: checked,
                onSelected: (_) {
                  if (isDemo) {
                    _showDemoBlockedDialog();
                    return;
                  }
                  if (!_entitlement.canUseCustomBuilder) {
                    _showUpgradeDialog('Custom Columns');
                    return;
                  }
                  final next = List<ReportColumn>.from(_activeDef.columns);
                  if (checked && next.length > 1) {
                    next.remove(col);
                  } else if (!checked) {
                    next.add(col);
                  }
                  _updateDefinition(_activeDef.copyWith(columns: next));
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 20,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 340,
                child: DropdownButtonFormField<ReportSortBy>(
                  initialValue: _activeDef.sortBy,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Sort by',
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 18, color: _kNavy),
                  items: ReportSortBy.values
                      .map((s) => DropdownMenuItem(
                            value: s,
                            child: Text(
                              s.label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 18),
                            ),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    if (isDemo) {
                      _showDemoBlockedDialog();
                      return;
                    }
                    if (!_entitlement.canUseCustomBuilder) {
                      _showUpgradeDialog('Custom Sorting');
                      return;
                    }
                    _updateDefinition(_activeDef.copyWith(sortBy: val));
                  },
                ),
              ),
              SizedBox(
                width: 320,
                child: DropdownButtonFormField<ReportGroupBy>(
                  initialValue: _activeDef.groupBy,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Group by',
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 18, color: _kNavy),
                  items: ReportGroupBy.values
                      .map((g) => DropdownMenuItem(
                            value: g,
                            child: Text(
                              g.label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 18),
                            ),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    if (isDemo) {
                      _showDemoBlockedDialog();
                      return;
                    }
                    if (!_entitlement.canUseCustomBuilder) {
                      _showUpgradeDialog('Custom Grouping');
                      return;
                    }
                    _updateDefinition(_activeDef.copyWith(groupBy: val));
                  },
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: _activeDef.includeTotals,
                    onChanged: (val) {
                      if (isDemo) {
                        _showDemoBlockedDialog();
                        return;
                      }
                      if (!_entitlement.canUseCustomBuilder) {
                        _showUpgradeDialog('Custom Report Options');
                        return;
                      }
                      _updateDefinition(
                        _activeDef.copyWith(includeTotals: val),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Show totals',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: _kNavy,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStep3PreviewAndActions(
    EvaluatedReportResult result,
    bool isDemo,
  ) {
    final cols = result.definition.columns;
    return _sectionCard(
      title: 'Step 3: Preview, Print, or Save',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Action Bar — 56px tall senior-friendly buttons (Gemini Advisory 3)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _primaryActionButton(
                key: const Key('custom_reports_print_btn'),
                icon: Icons.print_outlined,
                label: 'Print',
                onPressed: _exporting ? null : _handlePrint,
                isPrimary: true,
              ),
              _primaryActionButton(
                key: const Key('custom_reports_pdf_btn'),
                icon: Icons.picture_as_pdf_outlined,
                label: 'Download PDF',
                onPressed: _exporting ? null : _handleDownloadPdf,
              ),
              _primaryActionButton(
                key: const Key('custom_reports_csv_btn'),
                icon: Icons.table_view_outlined,
                label: 'Download CSV',
                onPressed: _exporting ? null : _handleDownloadCsv,
              ),
              _primaryActionButton(
                key: const Key('custom_reports_save_btn'),
                icon: Icons.bookmark_add_outlined,
                label: 'Save Report',
                onPressed: _exporting
                    ? null
                    : () => _handleSaveOrEdit(saveAsCopy: _activeDef.isStarter),
              ),
              _primaryActionButton(
                key: const Key('custom_reports_edit_btn'),
                icon: Icons.edit_outlined,
                label: 'Edit',
                onPressed: _exporting
                    ? null
                    : () => _handleSaveOrEdit(saveAsCopy: false),
              ),
            ],
          ),

          // Q2 Option A: Manual-only stale CPG refresh banner (ZERO silent auto-refresh)
          if (!isDemo && result.staleCpgCount > 0) ...[
            const SizedBox(height: 16),
            Container(
              key: const Key('stale_cpg_refresh_banner'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                border: Border.all(color: const Color(0xFFD97706), width: 1.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    '${CustomReportEngine.formatInt(result.staleCpgCount)} '
                    'coin${result.staleCpgCount == 1 ? '' : 's'} have prices older than 24 hours — '
                    'click Refresh CPG Prices or continue with Melt/AI values',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF92400E),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
                      key: const Key('refresh_cpg_prices_btn'),
                      onPressed:
                          _refreshingCpg ? null : _handleManualRefreshCpg,
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        _refreshingCpg
                            ? 'Refreshing...'
                            : 'Refresh CPG Prices',
                        style: const TextStyle(fontSize: 18),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFB45309),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 20),

          // High-contrast print-style white preview sheet
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: _kNavy, width: 1.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Mandatory Report Header
                Text(
                  result.definition.name,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Generated: ${CustomReportExporter.formatRunTimestamp(result.generatedAt)}',
                  style: const TextStyle(fontSize: 18, color: Color(0xFF1E293B)),
                ),
                const SizedBox(height: 4),
                Text(
                  CustomReportExporter.formatSpotPricesLine(result.spotMeta),
                  style: const TextStyle(fontSize: 18, color: Color(0xFF1E293B)),
                ),
                if (result.hasFreshCpgPrices) ...[
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () async {
                      final uri = Uri.parse(ValuationResolver.cpgAttributionUrl);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    child: Text(
                      CustomReportExporter.formatCpgAttributionLine(
                        result.latestCpgUpdatedAt,
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        color: Color(0xFF1D4ED8),
                        decoration: TextDecoration.underline,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ],
                const Divider(height: 24, thickness: 1, color: Colors.black54),

                // Top Grand Totals Summary Card
                if (result.definition.includeTotals) ...[
                  _buildTotalsSummaryBlock(result.grandTotals),
                  const SizedBox(height: 20),
                ],

                // Rows / Groups
                if (result.rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        'No items match these filters yet. Adjust Step 1 above to broaden your report.',
                        style: TextStyle(fontSize: 18, color: Color(0xFF475569)),
                      ),
                    ),
                  )
                else
                  ...result.groups.map(
                    (group) => _buildPreviewGroupTable(group, cols, result.definition.includeTotals),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTotalsSummaryBlock(ReportTotals t) {
    final items = <(String, String)>[
      (
        'Total Coins / Items',
        '${CustomReportEngine.formatInt(t.totalQuantity)} (${CustomReportEngine.formatInt(t.uniqueItemCount)} unique)',
      ),
      if (t.totalSilverOz > 0)
        ('Pure Silver Weight', '${CustomReportEngine.formatOz(t.totalSilverOz)} troy oz'),
      if (t.totalGoldOz > 0)
        ('Pure Gold Weight', '${CustomReportEngine.formatOz(t.totalGoldOz)} troy oz'),
      if (t.totalPlatinumOz > 0)
        ('Pure Platinum Weight', '${CustomReportEngine.formatOz(t.totalPlatinumOz)} troy oz'),
      ('Total Melt Value', CustomReportEngine.formatCurrency(t.totalMeltUsd)),
      ('Total Estimated Value', CustomReportEngine.formatCurrency(t.totalEstimatedUsd)),
      ('Total Purchase Cost', CustomReportEngine.formatCurrency(t.totalCostUsd)),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        border: Border.all(color: _kBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        spacing: 24,
        runSpacing: 12,
        children: items
            .map(
              (entry) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.$1,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                  Text(
                    entry.$2,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ],
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildPreviewGroupTable(
    EvaluatedReportGroup group,
    List<ReportColumn> cols,
    bool includeTotals,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (group.label.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Text(
              group.label,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.black,
              ),
            ),
          ),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
            dataRowMinHeight: 52,
            dataRowMaxHeight: 72,
            columns: cols
                .map(
                  (c) => DataColumn(
                    label: Text(
                      c.label,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.black,
                      ),
                    ),
                  ),
                )
                .toList(),
            rows: [
              ...group.rows.map(
                (r) => DataRow(
                  cells: cols
                      .map(
                        (c) => DataCell(
                          Text(
                            r.cellValue(c, CustomReportEngine.formatInt),
                            style: const TextStyle(
                              fontSize: 18,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              if (includeTotals && group.label.isNotEmpty)
                DataRow(
                  color: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                  cells: List.generate(cols.length, (i) {
                    final col = cols[i];
                    String text = '';
                    if (i == 0) {
                      text = 'Subtotal — ${group.label}';
                    } else if (col == ReportColumn.quantity) {
                      text = CustomReportEngine.formatInt(
                        group.subtotals.totalQuantity,
                      );
                    } else if (col == ReportColumn.meltValue) {
                      text = CustomReportEngine.formatCurrency(
                        group.subtotals.totalMeltUsd,
                      );
                    } else if (col == ReportColumn.estimatedValue) {
                      text = CustomReportEngine.formatCurrency(
                        group.subtotals.totalEstimatedUsd,
                      );
                    } else if (col == ReportColumn.userCost) {
                      text = CustomReportEngine.formatCurrency(
                        group.subtotals.totalCostUsd,
                      );
                    }
                    return DataCell(
                      Text(
                        text,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                    );
                  }),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _primaryActionButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool isPrimary = false,
  }) {
    return SizedBox(
      height: 56,
      child: isPrimary
          ? ElevatedButton.icon(
              key: key,
              onPressed: onPressed,
              icon: Icon(icon, size: 22),
              label: Text(
                label,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20),
              ),
            )
          : OutlinedButton.icon(
              key: key,
              onPressed: onPressed,
              icon: Icon(icon, size: 22),
              label: Text(
                label,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _kNavy,
                side: const BorderSide(color: _kNavy, width: 1.4),
                padding: const EdgeInsets.symmetric(horizontal: 20),
              ),
            ),
    );
  }

  Widget _sectionCard({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _kSurface,
        border: Border.all(color: _kBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}
