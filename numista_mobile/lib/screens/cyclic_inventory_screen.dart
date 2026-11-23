import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/inventory_models.dart';
import '../services/auth_service.dart';
import '../services/guest_seed_service.dart';
import '../services/inventory_pdf_service.dart';
import '../services/inventory_service.dart';
import '../services/stripe_service.dart';

/// Plan B Cyclic Inventory v1.2 — "Collection Checkup" Screen (60+ collector UX).
///
/// Safety & Privacy Guarantees:
/// - Plain English labels throughout; zero military jargon on screen.
/// - Nothing is ever deleted automatically, and nothing in the collection changes
///   without the collector's explicit Accept / Edit & Accept.
/// - Demo mode (`GuestSeedService.isBrowseDemoMode`) displays a read-only in-memory
///   Sample Count Sheet & Morgan Walkthrough preview with Print, Download PDF, Save,
///   Upload Scan, and Enable Schedule strictly blocked (zero Firestore/GCS/OCR/API calls).
class CyclicInventoryScreen extends StatefulWidget {
  final InventoryCycle? initialCycleOverride;
  final InventoryConfig? initialConfigOverride;
  final bool? entitledOverride;

  const CyclicInventoryScreen({
    super.key,
    this.initialCycleOverride,
    this.initialConfigOverride,
    this.entitledOverride,
  });

  @override
  State<CyclicInventoryScreen> createState() => _CyclicInventoryScreenState();
}

class _CyclicInventoryScreenState extends State<CyclicInventoryScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  bool _loading = true;
  String? _error;
  bool _entitled = false;
  int _monthlyScanLimit = 0;
  int _skippedOverdueCount = 0;

  InventoryConfig _config = const InventoryConfig();
  InventoryCycle? _currentCycle;
  List<InventoryScanProposal> _proposals = [];
  List<int> _missingPages = [];

  final TextEditingController _thresholdCtrl = TextEditingController(text: '500');

  bool get _isDemo => GuestSeedService.isBrowseDemoMode;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadInitialState();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _thresholdCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialState() async {
    if (widget.initialCycleOverride != null || widget.initialConfigOverride != null) {
      final cfg = widget.initialConfigOverride ?? const InventoryConfig();
      setState(() {
        _config = cfg;
        _thresholdCtrl.text = cfg.highValueThresholdUsd.toStringAsFixed(0);
        _currentCycle = widget.initialCycleOverride;
        _entitled = widget.entitledOverride ?? !_isDemo;
        _skippedOverdueCount = cfg.skippedItemIds.length;
        _loading = false;
      });
      return;
    }

    // Demo Mode (§5.2): STRICTLY in-memory from cachedDemoSnapshot — zero API/Firestore calls!
    if (_isDemo) {
      final sampleCycle = InventoryService.buildDemoSampleCycle();
      final sampleProposals = InventoryService.buildDemoSampleMorganProposals(sampleCycle);
      setState(() {
        _entitled = false;
        _currentCycle = sampleCycle;
        _proposals = sampleProposals;
        _skippedOverdueCount = 0;
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await InventoryService.fetchConfig();
      final cfg = InventoryConfig.fromJson(
        (data['config'] as Map<String, dynamic>?) ?? const {},
      );
      final entitled = data['entitled'] == true;
      final limit = (data['monthly_scan_page_limit'] as num?)?.toInt() ?? 0;
      final skippedCount = (data['skipped_overdue_count'] as num?)?.toInt() ?? cfg.skippedItemIds.length;

      InventoryCycle? cycle;
      if (entitled && cfg.enabled) {
        try {
          cycle = await InventoryService.generateCycle();
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _config = cfg;
        _thresholdCtrl.text = cfg.highValueThresholdUsd.toStringAsFixed(0);
        _entitled = entitled;
        _monthlyScanLimit = limit;
        _skippedOverdueCount = skippedCount;
        _currentCycle = cycle;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load Collection Checkup right now. Please try again.';
        _loading = false;
      });
    }
  }

  void _showDemoBlockedPrompt() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Create a free account to start your own Collection Checkup schedule.',
          style: TextStyle(fontSize: 16),
        ),
        duration: Duration(seconds: 4),
      ),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 15)),
        backgroundColor: isError ? Colors.red.shade700 : null,
      ),
    );
  }

  String _collectorHeaderLabel() {
    // N2: NEVER pass an email address to the printed count-sheet header!
    try {
      return InventoryPdfService.sanitizeCollectorHeaderLabel(AuthService.displayName);
    } catch (_) {
      return 'My Collection';
    }
  }

  Future<void> _handlePrintCountSheet() async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    if (!_entitled || _currentCycle == null) {
      _showSnack('Enable Collection Checkup on a Pro, Estate, or Founding Beta plan to print Count Sheets.');
      return;
    }
    try {
      await InventoryPdfService.printCountSheet(
        cycle: _currentCycle!,
        collectorLabel: _collectorHeaderLabel(),
      );
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (e) {
      _showSnack('Could not open print preview right now.', isError: true);
    }
  }

  Future<void> _handleDownloadCountSheet() async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    if (!_entitled || _currentCycle == null) {
      _showSnack('Enable Collection Checkup on a Pro, Estate, or Founding Beta plan to download Count Sheets.');
      return;
    }
    try {
      await InventoryPdfService.downloadCountSheet(
        cycle: _currentCycle!,
        collectorLabel: _collectorHeaderLabel(),
      );
      _showSnack('Large-print Count Sheet PDF ready!');
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (e) {
      _showSnack('Could not generate Count Sheet PDF.', isError: true);
    }
  }

  Future<void> _handleUploadScan() async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    if (!_entitled || _currentCycle == null) {
      _showSnack('Start a checkup first to upload a filled Count Sheet scan.');
      return;
    }
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final f = picked.files.first;
      final bytes = f.bytes;
      if (bytes == null || bytes.isEmpty) {
        _showSnack('Could not read the selected file.', isError: true);
        return;
      }
      final ext = (f.extension ?? 'jpg').toLowerCase();
      final mime = ext == 'pdf'
          ? 'application/pdf'
          : (ext == 'png' ? 'image/png' : 'image/jpeg');

      _showSnack('Reading your Count Sheet privately...');
      final res = await InventoryService.uploadScan(
        cycleId: _currentCycle!.cycleId,
        bytes: bytes,
        filename: f.name,
        mimeType: mime,
      );

      final extracted = (res['extracted_values'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final itemsById = {for (final it in _currentCycle!.items) it.coinId: it};
      final newProps = extracted.map((row) {
        final cid = (row['coin_id'] ?? '').toString();
        final item = itemsById[cid];
        return InventoryScanProposal(
          proposalId: (row['proposal_id'] ?? '').toString(),
          coinId: cid,
          titleSnapshot: item?.titleSnapshot ?? cid,
          statusRead: (row['status'] ?? 'found').toString(),
          conditionChanged: row['condition_changed'] == true,
          handwrittenNote: (row['handwritten_note'] ?? '').toString(),
          confidence: (row['confidence'] as num?)?.toDouble() ?? 0.0,
          confidenceLabel: (row['confidence_label'] ?? 'Low').toString(),
          needsConfirmation: row['needs_confirmation'] == true,
          proposedActionType: (row['proposed_action_type'] ?? 'verify_found').toString(),
        );
      }).toList();

      final missing = (res['missing_pages'] as List<dynamic>? ?? const [])
          .map((e) => (e as num).toInt())
          .toList();

      if (!mounted) return;
      setState(() {
        _proposals = [...newProps, ..._proposals];
        _missingPages = missing;
      });
      _tabController.animateTo(1); // Switch to Morgan Review tab
      _showSnack(
        'Scan read complete! Nothing changed yet — review each item with Morgan below.',
      );
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (e) {
      _showSnack('Scan upload failed. Please try a clear JPEG, PNG, or PDF.', isError: true);
    }
  }

  Future<void> _handleSaveSettings({
    bool? enabled,
    String? scheduleType,
    bool? emailReminders,
  }) async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    if (!_entitled) {
      _showSnack('Upgrade to Pro or Estate to enable scheduled checkups.');
      return;
    }
    final parsedThreshold = double.tryParse(_thresholdCtrl.text.trim()) ?? _config.highValueThresholdUsd;
    final nextCfg = InventoryConfig(
      enabled: enabled ?? _config.enabled,
      scheduleType: scheduleType ?? _config.scheduleType,
      highValueEnabled: _config.highValueEnabled,
      highValueThresholdUsd: parsedThreshold < 0 ? 500.0 : parsedThreshold,
      emailRemindersEnabled: emailReminders ?? _config.emailRemindersEnabled,
      countedItemIds: _config.countedItemIds,
      skippedItemIds: _config.skippedItemIds,
      highValueCountedThisPeriod: _config.highValueCountedThisPeriod,
    );
    try {
      await InventoryService.updateConfig(nextCfg);
      InventoryCycle? cycle = _currentCycle;
      if (nextCfg.enabled && cycle == null) {
        cycle = await InventoryService.generateCycle();
      }
      if (!mounted) return;
      setState(() {
        _config = nextCfg;
        _currentCycle = cycle;
      });
      _showSnack('Collection Checkup settings saved.');
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (_) {
      _showSnack('Could not save settings right now.', isError: true);
    }
  }

  Future<void> _handleSkip(String scope, {String? targetId, String? label}) async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    if (!_entitled || _currentCycle == null) return;

    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Skip ${label ?? scope}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Skipped items stay safe in your collection and will simply be offered first in your next checkup.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(
                labelText: 'Optional note (e.g. "Safe deposit box at bank")',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Skip for Now')),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final res = await InventoryService.skipCycle(
        cycleId: _currentCycle!.cycleId,
        scope: scope,
        targetId: targetId,
        reason: reasonCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _skippedOverdueCount = (res['skipped_overdue_count'] as num?)?.toInt() ?? _skippedOverdueCount;
        if (res['cycle'] is Map<String, dynamic>) {
          _currentCycle = InventoryCycle.fromJson(res['cycle'] as Map<String, dynamic>);
        }
      });
      _showSnack('Skipped for now — we will offer those items first next checkup.');
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (_) {
      _showSnack('Could not skip right now.', isError: true);
    }
  }

  Future<void> _handleConfirmProposal(
    InventoryScanProposal prop, {
    Map<String, dynamic>? overrideChanges,
  }) async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    try {
      await InventoryService.confirmMorganProposal(
        proposalId: prop.proposalId,
        overrideChanges: overrideChanges,
      );
      if (!mounted) return;
      setState(() {
        _proposals = _proposals
            .map((p) => p.proposalId == prop.proposalId ? p.copyWith(resolution: 'accepted') : p)
            .toList();
      });
      _showSnack('Saved "${prop.titleSnapshot}" and recorded in inventory history.');
    } on DemoModeBlockedException {
      _showDemoBlockedPrompt();
    } catch (_) {
      _showSnack('Could not confirm this change.', isError: true);
    }
  }

  Future<void> _handleEditAndAcceptProposal(InventoryScanProposal prop) async {
    if (_isDemo) {
      _showDemoBlockedPrompt();
      return;
    }
    final noteCtrl = TextEditingController(text: prop.handwrittenNote);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Note — ${prop.titleSnapshot}'),
        content: TextField(
          controller: noteCtrl,
          maxLines: 3,
          style: const TextStyle(fontSize: 16),
          decoration: const InputDecoration(
            labelText: 'Personal Notes',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save & Accept')),
        ],
      ),
    );
    if (saved == true) {
      await _handleConfirmProposal(
        prop,
        overrideChanges: {'Personal Notes I': noteCtrl.text.trim()},
      );
    }
  }

  Future<void> _handleViewScan(AttachedScan scan) async {
    if (_isDemo || _currentCycle == null) {
      _showDemoBlockedPrompt();
      return;
    }
    try {
      final url = await InventoryService.getScanSignedUrl(
        cycleId: _currentCycle!.cycleId,
        scanId: scan.scanId,
      );
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      _showSnack('Could not open private scan link.', isError: true);
    }
  }

  Future<void> _handleDeleteScan(AttachedScan scan) async {
    if (_isDemo || _currentCycle == null) {
      _showDemoBlockedPrompt();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Attached Scan?'),
        content: const Text(
          'This removes the uploaded scan image from private storage and detaches it from this checkup. Your before/after change history will remain intact.',
          style: TextStyle(fontSize: 16),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep Scan')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Scan'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await InventoryService.deleteScan(
        cycleId: _currentCycle!.cycleId,
        scanId: scan.scanId,
      );
      if (!mounted) return;
      setState(() {
        final remaining = _currentCycle!.attachedScans
            .where((s) => s.scanId != scan.scanId)
            .toList();
        _currentCycle = InventoryCycle(
          cycleId: _currentCycle!.cycleId,
          cycleYear: _currentCycle!.cycleYear,
          scheduleType: _currentCycle!.scheduleType,
          status: _currentCycle!.status,
          yearComplete: _currentCycle!.yearComplete,
          completionMessage: _currentCycle!.completionMessage,
          createdAt: _currentCycle!.createdAt,
          totalCollectionSizeAtStart: _currentCycle!.totalCollectionSizeAtStart,
          selectedCount: _currentCycle!.selectedCount,
          checkedCount: _currentCycle!.checkedCount,
          foundCount: _currentCycle!.foundCount,
          discrepancyCount: _currentCycle!.discrepancyCount,
          skippedCount: _currentCycle!.skippedCount,
          groups: _currentCycle!.groups,
          pages: _currentCycle!.pages,
          attachedScans: remaining,
          items: _currentCycle!.items,
        );
      });
      _showSnack('Scan deleted privately. Your audit history was preserved.');
    } catch (_) {
      _showSnack('Could not delete scan.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Collection Checkup',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        actions: [
          if (_skippedOverdueCount > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ActionChip(
                avatar: const Icon(Icons.schedule, size: 18),
                label: Text(
                  'Skipped / Overdue: $_skippedOverdueCount',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                onPressed: () => _tabController.animateTo(0),
              ),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: [
            const Tab(text: 'Count Sheet'),
            Tab(text: 'Morgan Review (${_proposals.where((p) => p.resolution == 'pending').length})'),
            const Tab(text: 'Items to Recheck'),
            const Tab(text: 'Schedule & History'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: const TextStyle(fontSize: 16)),
                      const SizedBox(height: 12),
                      ElevatedButton(onPressed: _loadInitialState, child: const Text('Try Again')),
                    ],
                  ),
                )
              : Column(
                  children: [
                    if (_isDemo) _buildDemoBanner(),
                    if (!_isDemo && !_entitled) _buildFreeUserBanner(),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _buildCountSheetTab(),
                          _buildMorganReviewTab(),
                          _buildDiscrepanciesTab(),
                          _buildScheduleAndHistoryTab(),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildDemoBanner() {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF8E1),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: const Text(
        'Sample Preview (Demo Mode) — Explore how Collection Checkup groups coins and how Morgan reviews notes. Printing, downloading, saving, and scanning require a free account.',
        style: TextStyle(fontSize: 15, color: Color(0xFF0B1A2E), fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildFreeUserBanner() {
    return Container(
      width: double.infinity,
      color: const Color(0xFFEFF6FF),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Read-Only Preview — Upgrade to Pro (\$4.99/mo) or Estate (\$29/yr) for scheduled checkups, printable QR Count Sheets, and Morgan scan-back.',
              style: TextStyle(fontSize: 15, color: Color(0xFF0B1A2E)),
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            onPressed: () {
              StripeService.launchCheckoutSession(
                userEmail: AuthService.userEmail,
                tier: 'pro',
              );
            },
            child: const Text('Upgrade'),
          ),
        ],
      ),
    );
  }

  Widget _buildCountSheetTab() {
    final cycle = _currentCycle;
    if (cycle == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.fact_check_outlined, size: 48, color: Color(0xFF1D4F91)),
                  const SizedBox(height: 12),
                  const Text(
                    'Stay Confident in Your Collection',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Check a small, organized group of coins each month or quarter so your entire collection is verified every year without ever feeling overwhelmed.',
                    style: TextStyle(fontSize: 16, height: 1.4),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Inspired by the U.S. Army cyclic inventory method — check a small part of your collection each month so everything is verified every year.',
                    style: TextStyle(fontSize: 14, color: Colors.black54, fontStyle: FontStyle.italic),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Enable & Start Checkup', style: TextStyle(fontSize: 17)),
                    onPressed: () => _handleSaveSettings(enabled: true),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (cycle.yearComplete) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.verified, size: 56, color: Colors.green),
              const SizedBox(height: 12),
              Text(
                cycle.completionMessage ?? 'All coins verified for this cycle year!',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Top Action Bar (Large Print / Senior-Friendly Buttons)
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            ElevatedButton.icon(
              key: const Key('btn_print_count_sheet'),
              icon: const Icon(Icons.print),
              label: const Text('Print Count Sheet', style: TextStyle(fontSize: 16)),
              onPressed: _handlePrintCountSheet,
            ),
            OutlinedButton.icon(
              key: const Key('btn_download_count_sheet'),
              icon: const Icon(Icons.picture_as_pdf),
              label: const Text('Download PDF', style: TextStyle(fontSize: 16)),
              onPressed: _handleDownloadCountSheet,
            ),
            OutlinedButton.icon(
              key: const Key('btn_upload_filled_scan'),
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('Upload Filled Scan', style: TextStyle(fontSize: 16)),
              onPressed: _handleUploadScan,
            ),
            TextButton.icon(
              key: const Key('btn_skip_whole_cycle'),
              icon: const Icon(Icons.skip_next),
              label: const Text('Skip This Cycle', style: TextStyle(fontSize: 16)),
              onPressed: () => _handleSkip('cycle', label: 'this whole checkup'),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Grouped Sections with Plain-English Pick Reason (B-A1)
        ...cycle.groups.map((group) {
          final groupItems = cycle.items
              .where((it) => it.groupKey == group.groupKey)
              .toList();
          return Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          group.pickReason.isNotEmpty ? group.pickReason : group.groupLabel,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _handleSkip('group', targetId: group.groupKey, label: group.groupLabel),
                        child: const Text('Skip Group'),
                      ),
                    ],
                  ),
                  const Divider(),
                  ...groupItems.map((item) => _buildCountSheetRow(item)),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildCountSheetRow(InventoryCycleItem item) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.titleSnapshot,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Location: ${item.storageLocation.isNotEmpty ? item.storageLocation : 'Not listed'}  •  Grade: ${item.condition}',
                      style: const TextStyle(fontSize: 15, color: Colors.black87),
                    ),
                  ],
                ),
              ),
              if (item.isHighValue)
                const Chip(label: Text('High-Value')),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Found', style: TextStyle(fontSize: 15)),
                selected: item.status == 'found',
                onSelected: (_) {
                  if (_isDemo) {
                    _showDemoBlockedPrompt();
                    return;
                  }
                  _updateLocalItemStatus(item.coinId, 'found');
                },
              ),
              ChoiceChip(
                label: const Text('Not found', style: TextStyle(fontSize: 15)),
                selected: item.status == 'not_found',
                onSelected: (_) {
                  if (_isDemo) {
                    _showDemoBlockedPrompt();
                    return;
                  }
                  _updateLocalItemStatus(item.coinId, 'not_found');
                },
              ),
              ChoiceChip(
                label: const Text('Moved', style: TextStyle(fontSize: 15)),
                selected: item.status == 'moved',
                onSelected: (_) {
                  if (_isDemo) {
                    _showDemoBlockedPrompt();
                    return;
                  }
                  _updateLocalItemStatus(item.coinId, 'moved');
                },
              ),
              TextButton(
                onPressed: () => _handleSkip('item', targetId: item.coinId, label: item.titleSnapshot),
                child: const Text('Skip Item'),
              ),
            ],
          ),
          const Divider(height: 20),
        ],
      ),
    );
  }

  void _updateLocalItemStatus(String coinId, String newStatus) {
    final cyc = _currentCycle;
    if (cyc == null) return;
    setState(() {
      _currentCycle = InventoryCycle(
        cycleId: cyc.cycleId,
        cycleYear: cyc.cycleYear,
        scheduleType: cyc.scheduleType,
        status: cyc.status,
        yearComplete: cyc.yearComplete,
        completionMessage: cyc.completionMessage,
        createdAt: cyc.createdAt,
        totalCollectionSizeAtStart: cyc.totalCollectionSizeAtStart,
        selectedCount: cyc.selectedCount,
        checkedCount: cyc.checkedCount,
        foundCount: cyc.foundCount,
        discrepancyCount: cyc.discrepancyCount,
        skippedCount: cyc.skippedCount,
        groups: cyc.groups,
        pages: cyc.pages,
        attachedScans: cyc.attachedScans,
        items: cyc.items
            .map((it) => it.coinId == coinId ? it.copyWith(status: newStatus) : it)
            .toList(),
      );
    });
  }

  Widget _buildMorganReviewTab() {
    if (_proposals.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'When you upload a filled Count Sheet scan, Morgan will walk through every read here — item by item. Nothing in your collection ever changes without your OK.',
            style: TextStyle(fontSize: 16),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_missingPages.isNotEmpty)
          Card(
            color: Colors.amber.shade50,
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Heads up: Page(s) ${_missingPages.join(', ')} of this Count Sheet have not been uploaded yet. Your uploaded pages are saved below.',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ..._proposals.map((prop) {
          final isFlagged = prop.needsConfirmation;
          return Card(
            color: isFlagged ? Colors.amber.shade50 : null,
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome, color: Color(0xFF1D4F91)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          prop.titleSnapshot,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                      Chip(
                        backgroundColor: isFlagged ? Colors.amber.shade200 : Colors.green.shade100,
                        label: Text(
                          isFlagged
                              ? 'Please confirm (${(prop.confidence * 100).round()}%)'
                              : '${prop.confidenceLabel} (${(prop.confidence * 100).round()}%)',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(prop.morganPrompt, style: const TextStyle(fontSize: 16, height: 1.4)),
                  const SizedBox(height: 12),
                  if (prop.resolution == 'pending')
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          icon: const Icon(Icons.check),
                          label: const Text('Accept'),
                          onPressed: () => _handleConfirmProposal(prop),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.edit),
                          label: const Text('Edit & Accept'),
                          onPressed: () => _handleEditAndAcceptProposal(prop),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.close),
                          label: const Text('Reject'),
                          onPressed: () {
                            if (_isDemo) {
                              _showDemoBlockedPrompt();
                              return;
                            }
                            setState(() {
                              _proposals = _proposals
                                  .map((p) => p.proposalId == prop.proposalId
                                      ? p.copyWith(resolution: 'rejected')
                                      : p)
                                  .toList();
                            });
                          },
                        ),
                      ],
                    )
                  else
                    Text(
                      prop.resolution == 'accepted' ? 'Accepted & logged' : 'Rejected (collection unchanged)',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: prop.resolution == 'accepted' ? Colors.green.shade800 : Colors.black54,
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildDiscrepanciesTab() {
    final flagged = (_currentCycle?.items ?? const [])
        .where((it) => it.status == 'not_found' || it.status == 'moved' || it.conditionChanged)
        .toList();
    if (flagged.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No items need rechecking right now. Anything marked Not found, Moved, or Condition changed will appear here — nothing is ever deleted automatically.',
            style: TextStyle(fontSize: 16),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: flagged.length,
      itemBuilder: (ctx, idx) {
        final it = flagged[idx];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            title: Text(it.titleSnapshot, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            subtitle: Text('Flagged as: ${it.status.replaceAll('_', ' ')}'),
            trailing: ElevatedButton(
              onPressed: () {
                if (_isDemo) {
                  _showDemoBlockedPrompt();
                  return;
                }
                _updateLocalItemStatus(it.coinId, 'found');
              },
              child: const Text('Recount / Resolve'),
            ),
          ),
        );
      },
    );
  }

  Widget _buildScheduleAndHistoryTab() {
    final scans = _currentCycle?.attachedScans ?? const <AttachedScan>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Checkup Schedule',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Off by default. Turn on anytime to get calm reminders for a small portion of your collection.',
                  style: TextStyle(fontSize: 15),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const Key('switch_enable_checkup'),
                  title: const Text('Enable Collection Checkup Schedule', style: TextStyle(fontSize: 16)),
                  value: _config.enabled,
                  onChanged: (val) => _handleSaveSettings(enabled: val),
                ),
                const Divider(),
                const Text('Cadence', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                RadioGroup<String>(
                  groupValue: _config.scheduleType,
                  onChanged: (v) => _handleSaveSettings(scheduleType: v),
                  child: const Column(
                    children: [
                      RadioListTile<String>(
                        title: Text('10% Monthly (covers 100% in 10 months)'),
                        value: 'monthly_10',
                      ),
                      RadioListTile<String>(
                        title: Text('25% Quarterly (4 easy checkups per year)'),
                        value: 'quarterly_25',
                      ),
                      RadioListTile<String>(
                        title: Text('Both (High-Value Monthly + Rest Quarterly)'),
                        value: 'both_hv_monthly_rest_quarterly',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _thresholdCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'High-Value Threshold (USD)',
                    prefixText: '\$ ',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Opt-in Email Reminders', style: TextStyle(fontSize: 16)),
                  subtitle: const Text('Off unless you turn it on.'),
                  value: _config.emailRemindersEnabled,
                  onChanged: (val) => _handleSaveSettings(emailReminders: val),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  children: [
                    ElevatedButton(
                      key: const Key('btn_save_checkup_settings'),
                      onPressed: () => _handleSaveSettings(),
                      child: const Text('Save Preferences'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        if (_isDemo) {
                          _showDemoBlockedPrompt();
                          return;
                        }
                        try {
                          await InventoryService.sendTestReminder(scheduleLabel: _config.scheduleLabel);
                          _showSnack('Test reminder sent to your email.');
                        } catch (_) {
                          _showSnack('Email reminders are not enabled on this server yet.', isError: true);
                        }
                      },
                      child: const Text('Send Test Email'),
                    ),
                  ],
                ),
                if (_monthlyScanLimit > 0) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Included scan-back allowance: $_monthlyScanLimit pages/month. Scans stay private and you can delete them anytime.',
                    style: const TextStyle(fontSize: 14, color: Colors.black54),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Attached Private Count Sheet Scans',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (scans.isEmpty)
                  const Text('No scans attached to this checkup yet.')
                else
                  ...scans.map(
                    (scan) => ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: Text('Page ${scan.pageNumber} (${scan.ocrStatus})'),
                      subtitle: Text('Uploaded: ${scan.uploadedAt}'),
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () => _handleViewScan(scan),
                            child: const Text('View (15-min link)'),
                          ),
                          TextButton(
                            onPressed: () => _handleDeleteScan(scan),
                            style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
                            child: const Text('Delete Scan'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
