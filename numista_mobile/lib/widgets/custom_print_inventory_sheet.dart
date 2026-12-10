import 'package:flutter/material.dart';
import '../models/custom_print_config.dart';
import '../services/custom_inventory_pdf_service.dart';

class CustomPrintInventorySheet extends StatefulWidget {
  final List<Map<String, dynamic>> rawItems;
  final String? collectorDisplayName;
  final CustomPrintConfig? initialConfig;
  final bool? overrideBrowseDemoModeForTest;
  final Future<void> Function(String message)? onDoneMessage;

  const CustomPrintInventorySheet({
    super.key,
    required this.rawItems,
    this.collectorDisplayName,
    this.initialConfig,
    this.overrideBrowseDemoModeForTest,
    this.onDoneMessage,
  });

  static Future<void> show({
    required BuildContext context,
    required List<Map<String, dynamic>> rawItems,
    String? collectorDisplayName,
    bool? overrideBrowseDemoModeForTest,
  }) async {
    final loaded = await CustomPrintConfig.loadFromPrefs();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => CustomPrintInventorySheet(
        rawItems: rawItems,
        collectorDisplayName: collectorDisplayName,
        initialConfig: loaded,
        overrideBrowseDemoModeForTest: overrideBrowseDemoModeForTest,
      ),
    );
  }

  @override
  State<CustomPrintInventorySheet> createState() =>
      _CustomPrintInventorySheetState();
}

class _CustomPrintInventorySheetState extends State<CustomPrintInventorySheet> {
  static const Color _ink = Color(0xFF0F172A);
  static const Color _primary = Color(0xFF1B365D);
  static const Color _green = Color(0xFF15803D);
  static const Color _amberBg = Color(0xFFFEF3C7);
  static const Color _amberBorder = Color(0xFFD97706);

  late CustomPrintConfig _config;
  bool _generating = false;
  double _progress = 0.0;
  String _progressLabel = '';
  String? _errorText;
  PrintCancelToken? _cancelToken;
  List<CustomPrintGroup> _cachedGroups = const [];
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig ?? const CustomPrintConfig();
    _recomputeGroups();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CustomPrintInventorySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.rawItems, widget.rawItems)) {
      _recomputeGroups();
    }
  }

  void _recomputeGroups() {
    _cachedGroups = CustomInventoryPdfService.buildGroupedRows(
      rawItems: widget.rawItems,
      config: _config,
    );
  }

  void _updateConfig(CustomPrintConfig next) {
    setState(() {
      _config = next;
      _errorText = null;
      _recomputeGroups();
    });
    CustomPrintConfig.saveToPrefs(next).catchError((_) {});
  }

  void _applyPreset(CustomPrintPreset preset) {
    _updateConfig(
      _config.copyWith(
        preset: preset,
        selectedColumns: CustomPrintConfig.columnsForPreset(preset),
      ),
    );
  }

  void _toggleColumn(PrintColumnId col) {
    final current = List<PrintColumnId>.from(_config.selectedColumns);
    if (current.contains(col)) {
      if (current.length <= 1) return;
      current.remove(col);
    } else {
      // Keep canonical display order based on PrintColumnId.values
      current.add(col);
      current.sort((a, b) => a.index.compareTo(b.index));
    }
    _updateConfig(
      _config.copyWith(
        preset: CustomPrintPreset.custom,
        selectedColumns: current,
      ),
    );
  }

  Future<void> _handlePrintPdf() async {
    final token = PrintCancelToken();
    setState(() {
      _generating = true;
      _progress = 0.05;
      _progressLabel = 'Preparing printable pages...';
      _errorText = null;
      _cancelToken = token;
    });
    try {
      final bytes = await CustomInventoryPdfService.generatePdfBytes(
        rawItems: widget.rawItems,
        config: _config,
        cancelToken: token,
        overrideBrowseDemoMode: widget.overrideBrowseDemoModeForTest,
        onProgress: (p, msg) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _progressLabel = msg;
          });
        },
      );
      if (!mounted) return;
      await CustomInventoryPdfService.printOrSharePdf(
        bytes,
        'Numista_Custom_Inventory',
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on PrintCancelledException {
      if (mounted) {
        setState(() {
          _generating = false;
          _progressLabel = 'Cancelled';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _errorText = e.toString();
        });
      }
    }
  }

  Future<void> _handleExportCsv() async {
    try {
      final csv = CustomInventoryPdfService.generateCsvString(
        rawItems: widget.rawItems,
        config: _config,
        overrideBrowseDemoMode: widget.overrideBrowseDemoModeForTest,
      );
      CustomInventoryPdfService.downloadCsv(csvContent: csv);
      if (widget.onDoneMessage != null) {
        await widget.onDoneMessage!('Exported custom inventory CSV.');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Custom inventory CSV download started.',
              style: TextStyle(fontSize: 18),
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorText = e.toString());
      }
    }
  }

  ButtonStyle _btnStyle({
    required bool primary,
    bool green = false,
    bool compact = false,
  }) =>
      ElevatedButton.styleFrom(
        minimumSize: const Size(0, 56),
        backgroundColor:
            green ? _green : (primary ? _primary : Colors.white),
        foregroundColor: (primary || green) ? Colors.white : _ink,
        side: (primary || green)
            ? null
            : const BorderSide(color: Color(0xFF94A3B8), width: 1.5),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 18,
          vertical: 14,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final isCompactScreen = media.width < 520;
    final rowCount = _cachedGroups.fold<int>(0, (s, g) => s + g.rows.length);
    final estPages = CustomInventoryPdfService.estimatePageCountForGroups(
      _cachedGroups,
      _config,
    );

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: AlertDialog(
        insetPadding: isCompactScreen
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 14)
            : const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        titlePadding: isCompactScreen
            ? const EdgeInsets.fromLTRB(14, 14, 14, 6)
            : const EdgeInsets.fromLTRB(24, 20, 24, 8),
        contentPadding: isCompactScreen
            ? const EdgeInsets.fromLTRB(14, 8, 14, 10)
            : const EdgeInsets.fromLTRB(24, 14, 24, 14),
        actionsPadding: isCompactScreen
            ? const EdgeInsets.fromLTRB(14, 6, 14, 12)
            : const EdgeInsets.fromLTRB(24, 8, 24, 18),
        title: const Text(
          'Print Custom Collection Inventory',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 680,
            maxHeight:
                (media.height * (isCompactScreen ? 0.54 : 0.68)).clamp(220.0, 620.0),
          ),
          child: Scrollbar(
            controller: _scrollController,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: EdgeInsets.only(right: isCompactScreen ? 20 : 16),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Selected: $rowCount items (~$estPages pages) | Choose exact columns and layout:',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '1. Quick Presets',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: isCompactScreen ? 6 : 8,
                      runSpacing: 8,
                      children: [
                        _presetButton(
                          CustomPrintPreset.physicalCountChecklist,
                          'Physical Count Checklist',
                          compact: isCompactScreen,
                        ),
                        _presetButton(
                          CustomPrintPreset.cleanReferenceCopy,
                          'Clean Reference',
                          compact: isCompactScreen,
                        ),
                        _presetButton(
                          CustomPrintPreset.storageContainerIndex,
                          'Storage Box Index',
                          compact: isCompactScreen,
                        ),
                        _presetButton(
                          CustomPrintPreset.costValueSummary,
                          'Cost & Value',
                          compact: isCompactScreen,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      '2. Scope, Grouping & Page Size',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: isCompactScreen ? 6 : 8,
                      runSpacing: 8,
                      children: [
                        _scopeButton(
                          PrintCollectionScope.both,
                          'Coins + Currency',
                          compact: isCompactScreen,
                        ),
                        _scopeButton(
                          PrintCollectionScope.coins,
                          'Coins Only',
                          compact: isCompactScreen,
                        ),
                        _scopeButton(
                          PrintCollectionScope.currency,
                          'Currency Only',
                          compact: isCompactScreen,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Page Orientation',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: isCompactScreen ? 6 : 8,
                      runSpacing: 8,
                      children: [
                        _orientationButton(
                          PrintOrientation.landscape,
                          'Landscape',
                          compact: isCompactScreen,
                        ),
                        _orientationButton(
                          PrintOrientation.portrait,
                          'Portrait',
                          compact: isCompactScreen,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Text Size',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: isCompactScreen ? 6 : 8,
                      runSpacing: 8,
                      children: [
                        _densityButton(
                          PrintDensity.largePrint60Plus11pt,
                          '60+ Large Print (11pt)',
                          compact: isCompactScreen,
                        ),
                        _densityButton(
                          PrintDensity.compact9pt,
                          'Compact (9pt)',
                          compact: isCompactScreen,
                        ),
                      ],
                    ),
                const SizedBox(height: 10),
                DropdownButtonFormField<PrintGroupingMode>(
                  isExpanded: true,
                  initialValue: _config.grouping,
                  decoration: const InputDecoration(
                    labelText: 'Sort & Group By',
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 18, color: _ink),
                  items: const [
                    DropdownMenuItem(
                      value: PrintGroupingMode.denomination,
                      child: Text(
                        'Denomination -> Year -> Mint Mark',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                    DropdownMenuItem(
                      value: PrintGroupingMode.year,
                      child: Text(
                        'Year (Oldest to Newest)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                    DropdownMenuItem(
                      value: PrintGroupingMode.programSeries,
                      child: Text(
                        'Program / Series',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                    DropdownMenuItem(
                      value: PrintGroupingMode.boxLocation,
                      child: Text(
                        'Storage Box / Location',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                    DropdownMenuItem(
                      value: PrintGroupingMode.alphabetical,
                      child: Text(
                        'Alphabetical by Description',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                  ],
                  onChanged: _generating
                      ? null
                      : (v) {
                          if (v != null) {
                            _updateConfig(_config.copyWith(grouping: v));
                          }
                        },
                ),
                if (_config.exceedsPortraitLargePrintBudget) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _amberBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _amberBorder),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Selected columns are wide for Portrait 11pt.',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                ElevatedButton(
                  style: _btnStyle(primary: true, compact: isCompactScreen),
                  onPressed: () => _updateConfig(
                    _config.copyWith(
                      orientation: PrintOrientation.landscape,
                    ),
                  ),
                  child: const Text('Switch to Landscape'),
                ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  '3. Data Categories (Columns)',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 8),
                for (final id in PrintColumnId.values)
                  InkWell(
                    onTap: _generating ? null : () => _toggleColumn(id),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: Row(
                        children: [
                          Checkbox(
                            value: _config.selectedColumns.contains(id),
                            onChanged:
                                _generating ? null : (_) => _toggleColumn(id),
                          ),
                          Expanded(
                            child: Text(
                              kPrintColumnSpecs[id]!.label,
                              softWrap: true,
                              style: const TextStyle(fontSize: 18, color: _ink),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: _generating
                      ? null
                      : () => _updateConfig(
                            _config.copyWith(
                              includeCoverToc: !_config.includeCoverToc,
                            ),
                          ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _config.includeCoverToc,
                          onChanged: _generating
                              ? null
                              : (v) => _updateConfig(
                                    _config.copyWith(
                                      includeCoverToc: v ?? true,
                                    ),
                                  ),
                        ),
                        const Expanded(
                          child: Text(
                            'Include Cover & Exact Table of Contents',
                            style: TextStyle(fontSize: 18, color: _ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                InkWell(
                  onTap: _generating
                      ? null
                      : () => _updateConfig(
                            _config.copyWith(
                              includeSoldItems: !_config.includeSoldItems,
                            ),
                          ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _config.includeSoldItems,
                          onChanged: _generating
                              ? null
                              : (v) => _updateConfig(
                                    _config.copyWith(
                                      includeSoldItems: v ?? false,
                                    ),
                                  ),
                        ),
                        const Expanded(
                          child: Text(
                            'Include Sold Items',
                            style: TextStyle(fontSize: 18, color: _ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_generating) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: _progress, minHeight: 8),
                  const SizedBox(height: 6),
                  Text(
                    _progressLabel,
                    style: const TextStyle(fontSize: 18, color: _ink),
                  ),
                ],
                if (_errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      fontSize: 18,
                      color: Color(0xFFB91C1C),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
                  ],
                ),
              ),
            ),
          ),
        ),
        actions: [
          Wrap(
            spacing: isCompactScreen ? 6 : 10,
            runSpacing: 8,
            children: [
              ElevatedButton(
                style: _btnStyle(primary: false, compact: isCompactScreen),
                onPressed: () {
                  if (_generating) {
                    _cancelToken?.cancel();
                  } else {
                    Navigator.of(context).pop();
                  }
                },
                child: Text(_generating ? 'Cancel Build' : 'Close'),
              ),
              ElevatedButton.icon(
                style: _btnStyle(primary: false, compact: isCompactScreen),
                onPressed: _generating ? null : _handleExportCsv,
                icon: const Icon(Icons.table_view_outlined),
                label: const Text('Export CSV'),
              ),
              ElevatedButton.icon(
                style: _btnStyle(
                  primary: true,
                  green: true,
                  compact: isCompactScreen,
                ),
                onPressed: _generating ? null : _handlePrintPdf,
                icon: const Icon(Icons.print_outlined),
                label: const Text('Print / Save PDF'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetButton(
    CustomPrintPreset preset,
    String label, {
    bool compact = false,
  }) {
    final selected = _config.preset == preset;
    return ElevatedButton(
      style: _btnStyle(primary: selected, compact: compact),
      onPressed: _generating ? null : () => _applyPreset(preset),
      child: Text(label),
    );
  }

  Widget _scopeButton(
    PrintCollectionScope scope,
    String label, {
    bool compact = false,
  }) {
    final selected = _config.scope == scope;
    return ElevatedButton(
      style: _btnStyle(primary: selected, compact: compact),
      onPressed:
          _generating ? null : () => _updateConfig(_config.copyWith(scope: scope)),
      child: Text(label),
    );
  }

  Widget _orientationButton(
    PrintOrientation o,
    String label, {
    bool compact = false,
  }) {
    final selected = _config.orientation == o;
    return ElevatedButton(
      style: _btnStyle(primary: selected, compact: compact),
      onPressed:
          _generating ? null : () => _updateConfig(_config.copyWith(orientation: o)),
      child: Text(label),
    );
  }

  Widget _densityButton(
    PrintDensity d,
    String label, {
    bool compact = false,
  }) {
    final selected = _config.density == d;
    return ElevatedButton(
      style: _btnStyle(primary: selected, compact: compact),
      onPressed:
          _generating ? null : () => _updateConfig(_config.copyWith(density: d)),
      child: Text(label),
    );
  }
}
