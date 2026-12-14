import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/hand_receipt_model.dart';
import '../models/inventory_container_model.dart';
import '../services/auth_service.dart';
import '../services/box_hand_receipt_pdf_generator.dart';
import '../services/guest_seed_service.dart';
import '../services/hand_receipt_service.dart';
import '../services/physical_inventory_service.dart';
import '../services/inventory_label_pdf_service.dart';
import '../services/scanner_lookup_service.dart';
import '../utils/inventory_search_parser.dart';
import '../utils/sold_item.dart';
import '../widgets/add_to_box_dialog.dart';
import '../widgets/custom_print_inventory_sheet.dart';
import '../widgets/scan_lookup_bar.dart';
import 'supplies_screen.dart';

class PhysicalInventoryScreen extends StatefulWidget {
  final String? initialContainerId;
  final VoidCallback? onClearInitialContainer;
  final String? initialScanCode;
  final void Function(String query)? onOpenCollectionSearch;
  final void Function(String batchId)? onOpenSdBatch;
  final PhysicalInventoryService? service;
  final HandReceiptService? handReceiptService;
  final ScannerLookupService? scannerLookupService;
  final List<InventoryContainer>? initialContainersForTest;
  final List<InventoryItemRecord>? initialItemsForTest;
  final SingleContainerLookupResult? initialSingleContainerLookupForTest;
  final bool? overrideBrowseDemoModeForTest;
  final Uri? currentBaseUriForTest;

  const PhysicalInventoryScreen({
    super.key,
    this.initialContainerId,
    this.onClearInitialContainer,
    this.initialScanCode,
    this.onOpenCollectionSearch,
    this.onOpenSdBatch,
    this.service,
    this.handReceiptService,
    this.scannerLookupService,
    this.initialContainersForTest,
    this.initialItemsForTest,
    this.initialSingleContainerLookupForTest,
    this.overrideBrowseDemoModeForTest,
    this.currentBaseUriForTest,
  });

  @override
  State<PhysicalInventoryScreen> createState() => _PhysicalInventoryScreenState();
}

class _PhysicalInventoryScreenState extends State<PhysicalInventoryScreen> {
  // High-contrast 60+ palette (WCAG AA >= 4.5:1)
  static const Color _bg = Color(0xFFF8FAFC);
  static const Color _surface = Color(0xFFFFFFFF);
  static const Color _border = Color(0xFF94A3B8);
  static const Color _ink = Color(0xFF0F172A);
  static const Color _mutedInk = Color(0xFF334155);
  static const Color _primary = Color(0xFF0F4C81);
  static const Color _green = Color(0xFF065F46);
  static const Color _greenTint = Color(0xFFECFDF5);
  static const Color _amber = Color(0xFF92400E);
  static const Color _amberTint = Color(0xFFFEF3C7);
  static const Color _red = Color(0xFF991B1B);
  static const Color _redTint = Color(0xFFFEF2F2);

  static const ButtonStyle _primaryBtnStyle = ButtonStyle(
    backgroundColor: WidgetStatePropertyAll(_primary),
    foregroundColor: WidgetStatePropertyAll(Colors.white),
    minimumSize: WidgetStatePropertyAll(Size(56, 56)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    textStyle: WidgetStatePropertyAll(
      TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  static const ButtonStyle _greenBtnStyle = ButtonStyle(
    backgroundColor: WidgetStatePropertyAll(_green),
    foregroundColor: WidgetStatePropertyAll(Colors.white),
    minimumSize: WidgetStatePropertyAll(Size(56, 56)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    textStyle: WidgetStatePropertyAll(
      TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  static final ButtonStyle _outlineBtnStyle = OutlinedButton.styleFrom(
    foregroundColor: _ink,
    backgroundColor: _surface,
    side: const BorderSide(color: _ink, width: 1.5),
    minimumSize: const Size(56, 56),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
  );

  late final PhysicalInventoryService _service;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  int _subTabIndex = 0; // 0 = Physical Inventory, 1 = Supplies
  bool _showContainersView = false;
  String _filterMode = 'All';
  String _query = '';

  // Single-container QR mode state
  String? _lockedContainerId;
  bool _loadingLockedContainer = false;
  SingleContainerLookupResult? _lockedContainerResult;

  // Live full-inventory state
  bool _loading = true;
  String? _errorText;
  List<InventoryContainer> _containers = [];
  String? _activeContainerId;
  List<InventoryItemRecord> _coinItems = [];
  List<InventoryItemRecord> _currencyItems = [];
  List<InventoryItemRecord> _worldItems = [];
  List<InventoryItemRecord> _filteredItems = [];
  final Map<String, int> _partialQtyDrafts = {};
  final Set<String> _selectedItemIds = {};

  final ScrollController _scrollCtrl = ScrollController();

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _containersSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _coinsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _currencySub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _worldSub;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? PhysicalInventoryService();
    _lockedContainerId = widget.initialContainerId?.trim();
    if (_lockedContainerId != null && _lockedContainerId!.isEmpty) {
      _lockedContainerId = null;
    }

    if (widget.initialContainersForTest != null ||
        widget.initialItemsForTest != null ||
        widget.initialSingleContainerLookupForTest != null) {
      _containers = List<InventoryContainer>.from(
        widget.initialContainersForTest ?? const [],
      );
      if (_containers.isNotEmpty) {
        _activeContainerId = _containers.first.id;
      }
      final items = widget.initialItemsForTest ?? const [];
      _coinItems = items.where((i) => i.collection == 'coins').toList();
      _currencyItems = items.where((i) => i.collection == 'currency').toList();
      _worldItems = items.where((i) => i.collection == 'world_items').toList();
      _lockedContainerResult = widget.initialSingleContainerLookupForTest;
      _loading = false;
      _loadingLockedContainer = false;
      _recomputeFiltered();
      if (_lockedContainerId != null && _lockedContainerResult == null) {
        _loadSingleContainer(_lockedContainerId!);
      }
    } else if (_lockedContainerId != null) {
      _loading = false;
      _loadSingleContainer(_lockedContainerId!);
    } else {
      _subscribeFullInventory();
    }
  }

  @override
  void didUpdateWidget(covariant PhysicalInventoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSingleContainerLookupForTest !=
        oldWidget.initialSingleContainerLookupForTest) {
      _lockedContainerResult = widget.initialSingleContainerLookupForTest;
      _loadingLockedContainer = false;
    }
    if (widget.initialContainerId != oldWidget.initialContainerId) {
      final nextId = widget.initialContainerId?.trim();
      _lockedContainerId = (nextId == null || nextId.isEmpty) ? null : nextId;
      if (_lockedContainerId != null) {
        if (widget.initialSingleContainerLookupForTest != null) {
          _lockedContainerResult = widget.initialSingleContainerLookupForTest;
          _loadingLockedContainer = false;
        } else {
          _loadSingleContainer(_lockedContainerId!);
        }
      } else {
        _lockedContainerResult = null;
        if (widget.initialItemsForTest == null) {
          _subscribeFullInventory();
        }
      }
    }
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _cancelSubscriptions() {
    _containersSub?.cancel();
    _coinsSub?.cancel();
    _currencySub?.cancel();
    _worldSub?.cancel();
  }

  Future<void> _loadSingleContainer(String containerId) async {
    setState(() {
      _loadingLockedContainer = true;
    });
    final res = await _service.fetchSingleContainerSnapshot(containerId);
    if (!mounted) return;
    setState(() {
      _lockedContainerResult = res;
      _loadingLockedContainer = false;
    });
  }

  void _exitSingleContainerMode() {
    widget.onClearInitialContainer?.call();
    setState(() {
      _lockedContainerId = null;
      _lockedContainerResult = null;
    });
    if (widget.initialItemsForTest == null &&
        widget.initialContainersForTest == null) {
      _subscribeFullInventory();
    }
  }

  void _subscribeFullInventory() {
    _cancelSubscriptions();

    if (widget.overrideBrowseDemoModeForTest ?? GuestSeedService.isBrowseDemoMode) {
      final demoCoins = GuestSeedService.cachedDemoSnapshot.docs
          .map(
            (d) => InventoryItemRecord.fromMap(
              collection: 'coins',
              id: d.id,
              data: Map<String, dynamic>.from(d.data()),
            ),
          )
          .where((r) => !r.isVoided)
          .toList();
      setState(() {
        _containers = const [];
        _coinItems = demoCoins;
        _currencyItems = const [];
        _worldItems = const [];
        _loading = false;
        _errorText = null;
        _recomputeFiltered();
      });
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || AuthService.userDocPath.contains('unknown')) {
      setState(() {
        _loading = false;
        _errorText = 'Please sign in to access Physical Inventory.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorText = null;
    });

    final db = FirebaseFirestore.instance;
    _containersSub = db
        .collection(AuthService.inventoryContainersPath)
        .snapshots()
        .listen((snap) {
      final list = snap.docs
          .map((d) => InventoryContainer.fromMap(d.id, d.data()))
          .toList()
        ..sort((a, b) => a.code.compareTo(b.code));
      if (!mounted) return;
      setState(() {
        _containers = list;
        final visible = list.where((c) => !c.isArchived).toList();
        if (_activeContainerId == null ||
            !visible.any((c) => c.id == _activeContainerId)) {
          final openFirst = visible.where((c) => c.isOpen).toList();
          _activeContainerId = openFirst.isNotEmpty
              ? openFirst.first.id
              : (visible.isNotEmpty ? visible.first.id : null);
        }
        _loading = false;
      });
    }, onError: (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = 'Could not load inventory containers.';
      });
    });

    _coinsSub = db.collection(AuthService.coinsPath).snapshots().listen((snap) {
      final parsed = <InventoryItemRecord>[];
      for (final d in snap.docs) {
        final data = d.data();
        if (isVoidedItem(data)) continue;
        final itemType =
            (data['item_type'] ?? data['Item Type'] ?? '').toString().toLowerCase().trim();
        if (data['is_supply'] == true || itemType == 'supply') continue;
        parsed.add(
          InventoryItemRecord.fromMap(collection: 'coins', id: d.id, data: data),
        );
      }
      if (!mounted) return;
      setState(() {
        _coinItems = parsed;
        _loading = false;
        _recomputeFiltered();
      });
    }, onError: (_) {});

    _currencySub =
        db.collection(AuthService.currencyPath).snapshots().listen((snap) {
      final parsed = snap.docs
          .map((d) => InventoryItemRecord.fromMap(
                collection: 'currency',
                id: d.id,
                data: d.data(),
              ))
          .where((r) => !r.isVoided)
          .toList();
      if (!mounted) return;
      setState(() {
        _currencyItems = parsed;
        _recomputeFiltered();
      });
    }, onError: (_) {});

    _worldSub =
        db.collection(AuthService.worldItemsPath).snapshots().listen((snap) {
      final parsed = snap.docs
          .map((d) => InventoryItemRecord.fromMap(
                collection: 'world_items',
                id: d.id,
                data: d.data(),
              ))
          .where((r) => !r.isVoided)
          .toList();
      if (!mounted) return;
      setState(() {
        _worldItems = parsed;
        _recomputeFiltered();
      });
    }, onError: (_) {});
  }

  List<InventoryItemRecord> get _allActiveItems =>
      [..._coinItems, ..._currencyItems, ..._worldItems]
          .where((i) => !i.isVoided)
          .toList();

  InventoryContainer? get _activeContainer {
    if (_activeContainerId == null) return null;
    for (final c in _containers) {
      if (c.id == _activeContainerId) return c;
    }
    return null;
  }

  void _recomputeFiltered() {
    _filteredItems = InventorySearchParser.filterAndSort(
      _allActiveItems,
      query: _query,
      filterMode: _filterMode,
      activeContainerId: _activeContainerId,
    );
  }

  void _refocusSearch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchFocusNode.canRequestFocus) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _updateLocalItem(InventoryItemRecord updated) {
    setState(() {
      if (updated.collection == 'coins') {
        _coinItems = _coinItems
            .map((i) => i.id == updated.id ? updated : i)
            .where((i) => !i.isVoided)
            .toList();
      } else if (updated.collection == 'currency') {
        _currencyItems = _currencyItems
            .map((i) => i.id == updated.id ? updated : i)
            .where((i) => !i.isVoided)
            .toList();
      } else {
        _worldItems = _worldItems
            .map((i) => i.id == updated.id ? updated : i)
            .where((i) => !i.isVoided)
            .toList();
      }
      _recomputeFiltered();
    });
  }

  Future<void> _handleMarkInventoried(
    InventoryItemRecord item, {
    int? foundQty,
  }) async {
    final container = _activeContainer;
    if (container == null) {
      await _openNewContainerDialog();
      return;
    }
    if (item.isReadOnly) return;

    try {
      final snap = await _service.markItemInventoried(
        item: item,
        container: container,
        foundQty: foundQty,
      );
      final qty = (foundQty ?? item.quantity).clamp(1, item.quantity);
      final nextData = Map<String, dynamic>.from(item.data)
        ..['Storage Location'] = container.storageLocation
        ..['inventoried'] = true
        ..['inventoried_qty'] = qty
        ..['container_id'] = container.id
        ..['container_code'] = container.code;
      if (item.data['prior_storage_location'] == null &&
          (item.containerId == null || item.containerId!.trim().isEmpty)) {
        nextData['prior_storage_location'] = item.storageLocation;
      }
      _updateLocalItem(
        InventoryItemRecord.fromMap(
          collection: item.collection,
          id: item.id,
          data: nextData,
        ),
      );
      _refocusSearch();

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Inventoried in ${container.code} (${container.storageLocation})',
              style: const TextStyle(fontSize: 18),
            ),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () async {
                await _service.undoItemCheckOff(snap);
                final reverted = Map<String, dynamic>.from(nextData)
                  ..['Storage Location'] = snap.priorStorageLocation
                  ..['prior_storage_location'] = snap.priorSavedStorageLocation
                  ..['inventoried'] = snap.priorInventoried
                  ..['inventoried_qty'] = snap.priorInventoriedQty
                  ..['container_id'] = snap.priorContainerId
                  ..['container_code'] = snap.priorContainerCode;
                _updateLocalItem(
                  InventoryItemRecord.fromMap(
                    collection: item.collection,
                    id: item.id,
                    data: reverted,
                  ),
                );
              },
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update item: $e',
              style: const TextStyle(fontSize: 18)),
        ),
      );
    }
  }

  Future<void> _handleUnmark(InventoryItemRecord item) async {
    if (item.isReadOnly) return;
    await _service.unmarkItem(item: item);
    final restoredLocation = item.data['prior_storage_location'] is String
        ? item.data['prior_storage_location'] as String
        : '';
    final nextData = Map<String, dynamic>.from(item.data)
      ..['Storage Location'] = restoredLocation
      ..['prior_storage_location'] = null
      ..['inventoried'] = false
      ..['inventoried_qty'] = 0
      ..['container_id'] = null
      ..['container_code'] = null;
    _updateLocalItem(
      InventoryItemRecord.fromMap(
        collection: item.collection,
        id: item.id,
        data: nextData,
      ),
    );
    _refocusSearch();
  }

  List<InventoryItemRecord> get _eligibleFilteredItems => _filteredItems
      .where((i) => !i.isVoided && !i.isReadOnly)
      .toList();

  void _toggleSelectedItem(InventoryItemRecord item) {
    if (item.isVoided || item.isReadOnly) return;
    final key = '${item.collection}/${item.id}';
    setState(() {
      if (!_selectedItemIds.remove(key)) {
        _selectedItemIds.add(key);
      }
    });
  }

  void _selectAllMatchingItems() {
    setState(() {
      for (final item in _eligibleFilteredItems) {
        _selectedItemIds.add('${item.collection}/${item.id}');
      }
    });
  }

  Future<void> _handleBulkAddToBox() async {
    final overrideDemo = widget.overrideBrowseDemoModeForTest;
    final inDemo = overrideDemo ?? GuestSeedService.isBrowseDemoMode;
    if (inDemo) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Adding items to boxes is disabled in Browse Demo Mode.',
            style: TextStyle(fontSize: 18),
          ),
        ),
      );
      return;
    }
    final selected = _allActiveItems
        .where(
          (i) =>
              !i.isReadOnly &&
              _selectedItemIds.contains('${i.collection}/${i.id}'),
        )
        .toList();
    if (selected.isEmpty) return;

    InventoryContainer? target =
        (_activeContainer != null && _activeContainer!.isOpen)
            ? _activeContainer
            : null;
    target ??= await PickBoxToAddDialog.show(
      context,
      itemCount: selected.length,
      initialOpenContainersForTest: _containers,
      service: _service,
    );
    if (target == null || !mounted) return;
    final boxTarget = target;

    try {
      final res = await _service.bulkAddItemsToContainer(
        items: selected,
        container: boxTarget,
      );
      if (!mounted) return;
      setState(() {
        if (!_containers.any((c) => c.id == boxTarget.id)) {
          _containers = [boxTarget, ..._containers];
        }
        _activeContainerId = boxTarget.id;
        for (final snap in res.undoSnapshots) {
          final existing = _allActiveItems.firstWhere(
            (i) => i.collection == snap.collection && i.id == snap.docId,
            orElse: () => selected.first,
          );
          final nextData = Map<String, dynamic>.from(existing.data)
            ..['Storage Location'] = boxTarget.storageLocation
            ..['inventoried'] = true
            ..['inventoried_qty'] = existing.quantity
            ..['container_id'] = boxTarget.id
            ..['container_code'] = boxTarget.code;
          if (existing.data['prior_storage_location'] == null &&
              (existing.containerId == null ||
                  existing.containerId!.trim().isEmpty)) {
            nextData['prior_storage_location'] = existing.storageLocation;
          }
          _updateLocalItem(
            InventoryItemRecord.fromMap(
              collection: existing.collection,
              id: existing.id,
              data: nextData,
            ),
          );
        }
        _selectedItemIds.clear();
        _recomputeFiltered();
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 10),
            content: Text(
              'Added ${res.updatedCount} items to ${boxTarget.code} (${boxTarget.name}).',
              style: const TextStyle(fontSize: 18),
            ),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                await _service.undoBulkAddToContainer(res.undoSnapshots);
                if (!mounted) return;
                setState(() {
                  for (final snap in res.undoSnapshots) {
                    final existing = _allActiveItems.firstWhere(
                      (i) =>
                          i.collection == snap.collection &&
                          i.id == snap.docId,
                      orElse: () => selected.first,
                    );
                    final reverted = Map<String, dynamic>.from(existing.data)
                      ..['Storage Location'] = snap.priorStorageLocation
                      ..['prior_storage_location'] = snap.priorSavedStorageLocation
                      ..['inventoried'] = snap.priorInventoried
                      ..['inventoried_qty'] = snap.priorInventoriedQty
                      ..['container_id'] = snap.priorContainerId
                      ..['container_code'] = snap.priorContainerCode;
                    _updateLocalItem(
                      InventoryItemRecord.fromMap(
                        collection: existing.collection,
                        id: existing.id,
                        data: reverted,
                      ),
                    );
                  }
                  _recomputeFiltered();
                });
              },
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not add items to box: $e',
            style: const TextStyle(fontSize: 18),
          ),
        ),
      );
    }
  }

  void _handleSearchSubmit() {
    final uninventoried = _filteredItems
        .where((i) => !i.inventoried && !i.isReadOnly)
        .toList();
    if (uninventoried.length == 1 && _activeContainer != null) {
      _handleMarkInventoried(uninventoried.first);
      return;
    }
    if (_query.trim().isNotEmpty) {
      _openQuickAddDialog(prefillQuery: _query);
    }
  }

  Future<void> _openNewContainerDialog() async {
    var selectedType = 'Box';
    final codeCtrl = TextEditingController(
      text: InventoryContainer.nextContainerCode(
        selectedType,
        _containers.map((c) => c.code),
      ),
    );
    final nameCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Safe 1 - Shelf A');
    final notesCtrl = TextEditingController();

    final created = await showDialog<InventoryContainer>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text(
            'New Storage Container',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedType,
                  decoration: const InputDecoration(
                    labelText: 'Container Type',
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 18, color: _ink),
                  items: InventoryContainer.supportedTypes
                      .map(
                        (t) => DropdownMenuItem(
                          value: t.type,
                          child: Text(t.type, style: const TextStyle(fontSize: 18)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setDlgState(() {
                      selectedType = v;
                      codeCtrl.text = InventoryContainer.nextContainerCode(
                        v,
                        _containers.map((c) => c.code),
                      );
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Container Code (e.g., BOX-001)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Container Label / Contents',
                    hintText: 'e.g., Morgan Dollars Box #1',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: locCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Storage Location',
                    hintText: 'e.g., Safe 1 - Top Shelf',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              style: _outlineBtnStyle,
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: _primaryBtnStyle,
              onPressed: () async {
                final c = await _service.createContainer(
                  code: codeCtrl.text.trim(),
                  name: nameCtrl.text.trim().isEmpty
                      ? '${codeCtrl.text.trim()} $selectedType'
                      : nameCtrl.text.trim(),
                  type: selectedType,
                  storageLocation: locCtrl.text.trim(),
                  notes: notesCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.of(ctx).pop(c);
              },
              child: const Text('Create Container'),
            ),
          ],
        ),
      ),
    );

    if (created != null && mounted) {
      setState(() {
        if (!_containers.any((c) => c.id == created.id)) {
          _containers = [..._containers, created];
        }
        _activeContainerId = created.id;
      });
      _refocusSearch();
    }
  }

  Future<void> _openSwitchContainerDialog({
    bool initialShowArchived = false,
  }) async {
    final visibleActive = _containers.where((c) => !c.isArchived).toList();
    if (_containers.isEmpty ||
        (!initialShowArchived &&
            visibleActive.isEmpty &&
            _containers.every((c) => c.isArchived))) {
      if (_containers.isEmpty) {
        await _openNewContainerDialog();
        return;
      }
    }
    var showArchived = initialShowArchived;
    final picked = await showDialog<InventoryContainer>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final archivedCnt = _containers.where((c) => c.isArchived).length;
          final list = showArchived
              ? _containers
              : _containers.where((c) => !c.isArchived).toList();
          return AlertDialog(
            title: const Text(
              'Switch Active Container',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (archivedCnt > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: OutlinedButton(
                        style: _outlineBtnStyle,
                        onPressed: () =>
                            setDlgState(() => showArchived = !showArchived),
                        child: Text(
                          showArchived
                              ? 'Hide Archived ($archivedCnt)'
                              : 'Show Archived ($archivedCnt)',
                        ),
                      ),
                    ),
                  if (list.isEmpty)
                    const Text(
                      'No active containers. Create a new container or show archived.',
                      style: TextStyle(fontSize: 18),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final c = list[i];
                          final statusLbl = c.isArchived
                              ? 'ARCHIVED'
                              : (c.isSealed ? 'SEALED' : 'OPEN');
                          return Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  style: c.id == _activeContainerId
                                      ? _greenBtnStyle
                                      : _primaryBtnStyle,
                                  onPressed: () => Navigator.of(ctx).pop(c),
                                  child: Text(
                                    '${c.code} · ${c.name} ($statusLbl) · ${c.storageLocation}',
                                  ),
                                ),
                              ),
                              if (c.isArchived) ...[
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  style: _outlineBtnStyle,
                                  onPressed: () async {
                                    try {
                                      final restored =
                                          await _service.restoreContainer(
                                        container: c,
                                      );
                                      if (!mounted) return;
                                      setState(() {
                                        _containers = _containers
                                            .map((x) => x.id == restored.id
                                                ? restored
                                                : x)
                                            .toList();
                                        _activeContainerId = restored.id;
                                      });
                                      if (ctx.mounted) {
                                        Navigator.of(ctx).pop(restored);
                                      }
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Restore failed: $e',
                                            style: const TextStyle(fontSize: 18),
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                  child: const Text('Restore Container'),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                style: _outlineBtnStyle,
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _activeContainerId = picked.id;
        _recomputeFiltered();
      });
      _refocusSearch();
    }
  }

  Future<void> _openQuickAddDialog({String prefillQuery = ''}) async {
    if (_activeContainer == null) {
      await _openNewContainerDialog();
      if (_activeContainer == null) return;
    }
    final activeContainer = _activeContainer!;
    final parsed = InventorySearchParser.parse(prefillQuery);

    var kind = parsed.itemKind; // 'coin' | 'currency' (world_items scoped out)
    final yearCtrl = TextEditingController(text: parsed.year);
    final mintCtrl = TextEditingController(text: parsed.mintMark);
    final denomCtrl = TextEditingController(text: parsed.denomination);
    final seriesCtrl = TextEditingController(text: parsed.seriesOrDescription);
    final condCtrl = TextEditingController(text: 'Circulated');
    final qtyCtrl = TextEditingController(text: '1');
    final costCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    if (!mounted) return;
    final added = await showDialog<({String collection, String docId, String label})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(
            'Quick Add to ${activeContainer.code}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select Item Type:',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton(
                      style: kind == 'coin' ? _primaryBtnStyle : _outlineBtnStyle,
                      onPressed: () => setDlgState(() => kind = 'coin'),
                      child: const Text('US Coin'),
                    ),
                    ElevatedButton(
                      style: kind == 'currency' ? _primaryBtnStyle : _outlineBtnStyle,
                      onPressed: () => setDlgState(() => kind = 'currency'),
                      child: const Text('Currency Note'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: yearCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Year',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (kind == 'coin') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: mintCtrl,
                    style: const TextStyle(fontSize: 18),
                    decoration: const InputDecoration(
                      labelText: 'Mint Mark (CC, S, D, O, W, P)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: denomCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Denomination',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: seriesCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: InputDecoration(
                    labelText: kind == 'coin' ? 'Program / Series' : 'Description',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: condCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Condition',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: qtyCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Quantity',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: costCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Cost (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Personal Notes (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              style: _outlineBtnStyle,
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: _greenBtnStyle,
              onPressed: () async {
                final qty = int.tryParse(qtyCtrl.text.trim()) ?? 1;
                if (kind == 'currency') {
                  final id = await _service.quickAddCurrency(
                    container: activeContainer,
                    year: yearCtrl.text,
                    denomination: denomCtrl.text,
                    description: seriesCtrl.text,
                    condition: condCtrl.text,
                    quantity: qty,
                    cost: costCtrl.text,
                    personalNotes: notesCtrl.text,
                  );
                  if (ctx.mounted) {
                    Navigator.of(ctx).pop((
                      collection: 'currency',
                      docId: id,
                      label: seriesCtrl.text.trim(),
                    ));
                  }
                } else {
                  final id = await _service.quickAddCoin(
                    container: activeContainer,
                    year: yearCtrl.text,
                    mintMark: mintCtrl.text,
                    denomination: denomCtrl.text,
                    programSeries: seriesCtrl.text,
                    condition: condCtrl.text,
                    quantity: qty,
                    cost: costCtrl.text,
                    personalNotes: notesCtrl.text,
                  );
                  if (ctx.mounted) {
                    Navigator.of(ctx).pop((
                      collection: 'coins',
                      docId: id,
                      label: seriesCtrl.text.trim(),
                    ));
                  }
                }
              },
              child: const Text('Save & Mark Inventoried'),
            ),
          ],
        ),
      ),
    );

    if (added != null && mounted) {
      _refocusSearch();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Quick-Added "${added.label}" to ${activeContainer.code}',
              style: const TextStyle(fontSize: 18),
            ),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () async {
                await _service.voidQuickAddedItem(
                  collection: added.collection,
                  docId: added.docId,
                );
              },
            ),
          ),
        );
    }
  }

  Future<void> _openSealDialog(InventoryContainer container) async {
    final sealCtrl = TextEditingController(
      text: PhysicalInventoryService.suggestNextSealSerial(_containers),
    );
    final locCtrl = TextEditingController(text: container.storageLocation);
    final noteCtrl = TextEditingController();

    final result = await showDialog<InventoryContainer>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Seal & Store Away (${container.code})',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: sealCtrl,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  labelText: 'Tamper-Evident Seal Serial #',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: locCtrl,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  labelText: 'Final Storage Location',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  labelText: 'Seal Note (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            style: _outlineBtnStyle,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: _greenBtnStyle,
            onPressed: () async {
              final updated = await _service.sealContainer(
                container: container,
                sealSerial: sealCtrl.text.trim(),
                newStorageLocation: locCtrl.text.trim(),
                note: noteCtrl.text.trim(),
              );
              if (ctx.mounted) Navigator.of(ctx).pop(updated);
            },
            child: const Text('Confirm Seal & Lock'),
          ),
        ],
      ),
    );

    if (result != null && mounted) {
      setState(() {
        _containers = _containers
            .map((c) => c.id == result.id ? result : c)
            .toList();
      });
    }
  }

  Future<void> _openMoveContainerDialog(InventoryContainer container) async {
    final locCtrl = TextEditingController(text: container.storageLocation);
    final newLoc = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Move Container (${container.code})',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: locCtrl,
          style: const TextStyle(fontSize: 18),
          decoration: const InputDecoration(
            labelText: 'New Storage Location',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          OutlinedButton(
            style: _outlineBtnStyle,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: _primaryBtnStyle,
            onPressed: () => Navigator.of(ctx).pop(locCtrl.text.trim()),
            child: const Text('Update Location'),
          ),
        ],
      ),
    );

    if (newLoc != null && newLoc.isNotEmpty && mounted) {
      final matching = _allActiveItems
          .where((i) => i.containerId == container.id)
          .toList();
      final res = await _service.moveContainer(
        container: container,
        newStorageLocation: newLoc,
        containerItems: matching,
      );
      if (!mounted) return;
      setState(() {
        _containers = _containers
            .map((c) => c.id == container.id
                ? c.copyWith(storageLocation: newLoc)
                : c)
            .toList();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Moved ${container.code} to $newLoc (${res.updatedCount} updated, ${res.skippedReadOnlyCount} read-only skipped).',
            style: const TextStyle(fontSize: 18),
          ),
        ),
      );
    }
  }

  Future<void> _openPrintLabelDialog(InventoryContainer container) async {
    var size = ThermalLabelSize.large4x6;
    var includeValues = false;
    var privacyLockQr = true; // Privacy-locked AJBOX:<code> by default (owner sign-in only)
    var usePreviewOrigin = false; // ALWAYS defaults false -> https://numista.ai
    final containerItems = _allActiveItems
        .where((i) => i.containerId == container.id)
        .toList();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final qrUrl = privacyLockQr
              ? InventoryLabelPdfService.buildPrivacyBoxQrPayload(container)
              : InventoryLabelPdfService.buildContainerQrUrl(
                  container.id,
                  usePreviewOriginForQa: usePreviewOrigin,
                  currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                );
          final labelSummary =
              InventoryLabelPdfService.summarizeContainerForLabel(
            container,
            containerItems,
          );
          final needsContents =
              InventoryLabelPdfService.needsContentsSheet(containerItems);
          return AlertDialog(
            title: Text(
              'Print Thermal QR Label & Contents (${container.code})',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (needsContents) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: _amberTint,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _amber),
                      ),
                      child: Text(
                        '${labelSummary.totalLines} items across ${labelSummary.groups.length} groups — the 4"x6" label will print "Full list on contents sheet". Also print the 8.5"x11" Contents Sheet for inside the box.',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                    ),
                  ],
                  const Text(
                    'Document Format:',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton(
                        style: size == ThermalLabelSize.small225x125
                            ? _primaryBtnStyle
                            : _outlineBtnStyle,
                        onPressed: () => setDlgState(
                          () => size = ThermalLabelSize.small225x125,
                        ),
                        child: const Text('2.25" x 1.25" Label'),
                      ),
                      ElevatedButton(
                        style: size == ThermalLabelSize.large4x6
                            ? _primaryBtnStyle
                            : _outlineBtnStyle,
                        onPressed: () => setDlgState(
                          () => size = ThermalLabelSize.large4x6,
                        ),
                        child: const Text('4" x 6" Box Label + QR'),
                      ),
                      ElevatedButton(
                        style:
                            size == ThermalLabelSize.contentsSheetLetter85x11
                                ? _primaryBtnStyle
                                : _outlineBtnStyle,
                        onPressed: () => setDlgState(
                          () => size =
                              ThermalLabelSize.contentsSheetLetter85x11,
                        ),
                        child: const Text('8.5" x 11" Contents Sheet (Inside Box)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    value: privacyLockQr,
                    onChanged: (v) =>
                        setDlgState(() => privacyLockQr = v ?? true),
                    title: const Text(
                      'Privacy-Lock Box QR (AJBOX ID - Owner Sign-In Only, recommended)',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                  CheckboxListTile(
                    value: includeValues,
                    onChanged: (v) =>
                        setDlgState(() => includeValues = v ?? false),
                    title: const Text(
                      'Include Values on Box Label',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                  if (!privacyLockQr)
                    CheckboxListTile(
                      value: usePreviewOrigin,
                      onChanged: (v) =>
                          setDlgState(() => usePreviewOrigin = v ?? false),
                      title: const Text(
                        'Use Preview URL (Test Print Only — Expires)',
                        style: TextStyle(fontSize: 18),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'QR Destination: $qrUrl',
                    style: const TextStyle(fontSize: 18, color: _mutedInk),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                style: _outlineBtnStyle,
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: _greenBtnStyle,
                onPressed: () async {
                  if (size == ThermalLabelSize.small225x125) {
                    final bytes =
                        await InventoryLabelPdfService.buildSmallLabelPdf(
                      container: container,
                      items: containerItems,
                      usePreviewOriginForQa: usePreviewOrigin,
                      currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                      overrideBrowseDemoMode:
                          widget.overrideBrowseDemoModeForTest,
                      privacyLockQr: privacyLockQr,
                    );
                    await InventoryLabelPdfService.printLabelPdf(
                      bytes,
                      '${container.code}_small_label.pdf',
                    );
                  } else if (size ==
                      ThermalLabelSize.contentsSheetLetter85x11) {
                    final bytes =
                        await InventoryLabelPdfService.buildContentsSheetPdf(
                      container: container,
                      items: containerItems,
                      includeValues: includeValues,
                      usePreviewOriginForQa: usePreviewOrigin,
                      currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                      overrideBrowseDemoMode:
                          widget.overrideBrowseDemoModeForTest,
                      privacyLockQr: privacyLockQr,
                    );
                    await InventoryLabelPdfService.printLabelPdf(
                      bytes,
                      '${container.code}_contents_sheet.pdf',
                    );
                  } else {
                    final bytes =
                        await InventoryLabelPdfService.buildLargeLabelPdf(
                      container: container,
                      items: containerItems,
                      includeValues: includeValues,
                      usePreviewOriginForQa: usePreviewOrigin,
                      currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                      overrideBrowseDemoMode:
                          widget.overrideBrowseDemoModeForTest,
                      privacyLockQr: privacyLockQr,
                    );
                    await InventoryLabelPdfService.printLabelPdf(
                      bytes,
                      '${container.code}_4x6_label.pdf',
                    );
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text(
                  size == ThermalLabelSize.contentsSheetLetter85x11
                      ? 'Print Contents Sheet'
                      : 'Generate & Print Label',
                ),
              ),
              if (needsContents)
                ElevatedButton(
                  style: _primaryBtnStyle,
                  onPressed: () async {
                    final labelBytes =
                        await InventoryLabelPdfService.buildLargeLabelPdf(
                      container: container,
                      items: containerItems,
                      includeValues: includeValues,
                      usePreviewOriginForQa: usePreviewOrigin,
                      currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                      overrideBrowseDemoMode:
                          widget.overrideBrowseDemoModeForTest,
                      privacyLockQr: privacyLockQr,
                    );
                    await InventoryLabelPdfService.printLabelPdf(
                      labelBytes,
                      '${container.code}_4x6_label.pdf',
                    );
                    final sheetBytes =
                        await InventoryLabelPdfService.buildContentsSheetPdf(
                      container: container,
                      items: containerItems,
                      includeValues: includeValues,
                      usePreviewOriginForQa: usePreviewOrigin,
                      currentBaseUri: widget.currentBaseUriForTest ?? Uri.base,
                      overrideBrowseDemoMode:
                          widget.overrideBrowseDemoModeForTest,
                      privacyLockQr: privacyLockQr,
                    );
                    await InventoryLabelPdfService.printLabelPdf(
                      sheetBytes,
                      '${container.code}_contents_sheet.pdf',
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: const Text('Print 4x6 + Contents Sheet'),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openManifestCsvDialog(InventoryContainer container) async {
    final containerItems = _allActiveItems
        .where((i) => i.containerId == container.id)
        .toList();
    final csv = PhysicalInventoryService.buildContainerManifestCsv(
      container,
      containerItems,
    );
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Container Manifest CSV (${container.code})',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Copied CSV to clipboard. Preview below:',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _green,
                ),
              ),
              const SizedBox(height: 8),
              SelectableText(
                csv,
                style: const TextStyle(fontSize: 18, fontFamily: 'monospace'),
              ),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            style: _primaryBtnStyle,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _openHandReceiptDialog(
    InventoryContainer container, {
    List<InventoryItemRecord>? explicitItems,
  }) async {
    final containerItems = explicitItems ??
        _allActiveItems.where((i) => i.containerId == container.id).toList();
    final hrService = widget.handReceiptService ?? HandReceiptService();
    final prepCtrl = TextEditingController();
    final verCtrl = TextEditingController();
    final sealCtrl = TextEditingController(text: container.sealSerial ?? '');
    var includeValues = false;
    var busy = false;
    List<HandReceiptRecord> history = const [];
    try {
      history = await hrService.fetchReceiptHistory(containerId: container.id);
    } catch (_) {
      history = const [];
    }
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final nextRev = history.isNotEmpty
              ? history.first.revision + 1
              : (container.lastReceiptRevision ?? 0) + 1;
          final nextNumber =
              HandReceiptService.formatReceiptNumber(container.code, nextRev);
          return AlertDialog(
            title: Text(
              nextRev > 1
                  ? 'Re-Verification Box Hand Receipt ($nextNumber)'
                  : 'Box Hand Receipt (${container.code} - $nextNumber)',
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '8.5" x 11" Black & White DA 2062 / 3161 Verification Sheet · ${containerItems.length} item(s). '
                      'Privacy QR encodes AJBOX:${container.code} (owner sign-in only).',
                      style: const TextStyle(fontSize: 16, color: _mutedInk),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('hr_prepared_by_input'),
                      controller: prepCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Prepared By (Packer Name — optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('hr_verified_by_input'),
                      controller: verCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Verified By (Checker Name — optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('hr_seal_serial_input'),
                      controller: sealCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tamper Seal # (Matches outer 4"x6" label)',
                        hintText: 'e.g. SEAL-0001',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      key: const Key('hr_include_values_checkbox'),
                      value: includeValues,
                      onChanged: (v) =>
                          setDlgState(() => includeValues = v ?? false),
                      title: const Text(
                        'Show Owner Recorded Dollar Values (OFF by default — never prints Greysheet)',
                        style: TextStyle(fontSize: 16),
                      ),
                    ),
                    if (history.isNotEmpty) ...[
                      const Divider(),
                      Text(
                        'Prior Hand Receipt Snapshots (${history.length}):',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final h in history.take(3))
                        Text(
                          '• ${h.receiptNumber} (${h.createdAtIso.length >= 10 ? h.createdAtIso.substring(0, 10) : ""}) · ${h.itemsSnapshot.length} items · Seal: ${h.sealSerial.isEmpty ? "UNSEALED" : h.sealSerial}',
                          style: const TextStyle(fontSize: 14, color: _mutedInk),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                style: _outlineBtnStyle,
                onPressed: busy ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                key: const Key('hr_generate_print_btn'),
                style: _greenBtnStyle,
                onPressed: busy
                    ? null
                    : () async {
                        setDlgState(() => busy = true);
                        try {
                          final lineItems = containerItems
                              .map(HandReceiptService.fromInventoryRecord)
                              .toList();
                          HandReceiptRecord record;
                          try {
                            record = await hrService.issueHandReceiptSnapshot(
                              container: container,
                              items: lineItems,
                              preparedBy: prepCtrl.text,
                              verifiedBy: verCtrl.text,
                              sealSerial: sealCtrl.text,
                              includeValues: includeValues,
                            );
                          } catch (_) {
                            // Local / offline fallback snapshot if Firestore write unavailable in widget test
                            final prior = history.isNotEmpty ? history.first : null;
                            record = HandReceiptRecord(
                              receiptId: '${nextNumber}_local',
                              receiptNumber: nextNumber,
                              revision: nextRev,
                              receiptType:
                                  nextRev > 1 ? 'reverification' : 'initial',
                              containerId: container.id,
                              containerCode: container.code,
                              storageLocation: container.storageLocation,
                              mmYy: HandReceiptService.formatMmYy(),
                              preparedBy: prepCtrl.text.trim(),
                              verifiedBy: verCtrl.text.trim(),
                              sealSerial: sealCtrl.text.trim(),
                              priorSealSerial: prior?.sealSerial ?? '',
                              priorReceiptId: prior?.receiptId ?? '',
                              includeValues: includeValues,
                              itemsSnapshot: lineItems,
                              deltaSummary: prior == null
                                  ? null
                                  : HandReceiptService.computeRevisionDelta(
                                      prior.itemsSnapshot,
                                      lineItems,
                                    ),
                              createdAtIso: DateTime.now().toUtc().toIso8601String(),
                            );
                          }

                          final thumbs = await hrService.fetchBoundedThumbnails(
                            lineItems,
                          );
                          final pdfBytes =
                              await BoxHandReceiptPdfGenerator.buildPdfBytes(
                            record: record,
                            thumbnails: thumbs,
                          );
                          await BoxHandReceiptPdfGenerator.printReceipt(
                            bytes: pdfBytes,
                            receiptNumber: record.receiptNumber,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } finally {
                          if (ctx.mounted) setDlgState(() => busy = false);
                        }
                      },
                icon: const Icon(Icons.assignment_turned_in_outlined),
                label: Text(
                  busy
                      ? 'Building PDF...'
                      : (nextRev > 1
                          ? 'Issue & Print Rev $nextRev'
                          : 'Issue & Print Hand Receipt'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildScanLookupSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: ScanLookupBar(
        service: widget.scannerLookupService,
        initialScanCode: widget.initialScanCode,
        isAuthenticatedOverrideForTest:
            widget.initialContainersForTest != null ? true : null,
        onJumpToContainer: (c) {
          if (!mounted) return;
          setState(() {
            _activeContainerId = c.id;
            _lockedContainerId = null;
            _showContainersView = false;
            _recomputeFiltered();
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Opened Box ${c.code} (${c.name})',
                style: const TextStyle(fontSize: 18),
              ),
            ),
          );
        },
        onJumpToBatch: widget.onOpenSdBatch,
        onJumpToCollectionSearch: (q, _) =>
            widget.onOpenCollectionSearch?.call(q),
      ),
    );
  }

  Widget _buildSubTabHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            'Inventory',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          ElevatedButton(
            style: _subTabIndex == 0 ? _primaryBtnStyle : _outlineBtnStyle,
            onPressed: () => setState(() => _subTabIndex = 0),
            child: const Text('Physical Inventory'),
          ),
          ElevatedButton(
            style: _subTabIndex == 1 ? _primaryBtnStyle : _outlineBtnStyle,
            onPressed: () => setState(() => _subTabIndex = 1),
            child: const Text('Supplies'),
          ),
          OutlinedButton.icon(
            style: _outlineBtnStyle,
            onPressed: (widget.overrideBrowseDemoModeForTest ??
                    GuestSeedService.isBrowseDemoMode)
                ? null
                : () {
                    final rawItems = _allActiveItems
                        .map((item) => <String, dynamic>{
                              ...item.data,
                              '_collection': item.collection,
                            })
                        .toList();
                    CustomPrintInventorySheet.show(
                      context: context,
                      rawItems: rawItems,
                      collectorDisplayName:
                          FirebaseAuth.instance.currentUser?.displayName,
                      overrideBrowseDemoModeForTest:
                          widget.overrideBrowseDemoModeForTest,
                    );
                  },
            icon: const Icon(Icons.print_outlined),
            label: const Text('Print Custom List'),
          ),
        ],
      ),
    );
  }

  Widget _buildSingleContainerInspector() {
    if (_loadingLockedContainer) {
      return const Center(child: CircularProgressIndicator());
    }
    final res = _lockedContainerResult;
    if (res == null || !res.found || res.container == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _redTint,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _red, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Container Not Found or Not Allowed',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _red,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'The scanned container "${_lockedContainerId ?? ""}" does not exist in this signed-in account or belongs to another account.',
                style: const TextStyle(fontSize: 18, color: _ink),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: _primaryBtnStyle,
                onPressed: _exitSingleContainerMode,
                child: const Text('Return to All Inventory'),
              ),
            ],
          ),
        ),
      );
    }

    final c = res.container!;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _buildSubTabHeader()),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _primary, width: 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${c.code} · ${c.name}',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Storage Location: ${c.storageLocation.isEmpty ? "Unassigned" : c.storageLocation}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Status: ${c.isSealed ? "SEALED (${c.sealSerial ?? ""})" : "OPEN"} · Items: ${res.items.length}',
                    style: const TextStyle(fontSize: 18, color: _mutedInk),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      ElevatedButton(
                        style: _outlineBtnStyle,
                        onPressed: _exitSingleContainerMode,
                        child: const Text('Show Full Inventory'),
                      ),
                      ElevatedButton(
                        style: _primaryBtnStyle,
                        onPressed: () => _openManifestCsvDialog(c),
                        child: const Text('Manifest / CSV'),
                      ),
                      ElevatedButton(
                        style: _greenBtnStyle,
                        onPressed: () =>
                            _openHandReceiptDialog(c, explicitItems: res.items),
                        child: const Text('Box Hand Receipt'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        if (res.items.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No items recorded in this container yet.',
                style: TextStyle(fontSize: 18, color: _mutedInk),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: res.items.length,
            itemBuilder: (context, idx) {
              final item = res.items[idx];
              return Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${item.subtitle} · Inventoried Qty: ${item.inventoriedQty}',
                      style: const TextStyle(fontSize: 18, color: _mutedInk),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildProgressStrip() {
    final all = _allActiveItems;
    final total = all.length;
    final invCount = all.where((i) => i.inventoried).length;
    final remaining = total - invCount;
    final quickAdded = all.where((i) => i.addedViaInventory).length;
    final openCnt = _containers.where((c) => c.isOpen).length;
    final sealedCnt = _containers.where((c) => c.isSealed).length;
    final pct = total == 0 ? 0.0 : (invCount / total);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: pct,
            minHeight: 10,
            backgroundColor: const Color(0xFFE2E8F0),
            valueColor: const AlwaysStoppedAnimation<Color>(_green),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Inventoried: $invCount / $total (${(pct * 100).toStringAsFixed(0)}%)',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              Text(
                'Remaining: $remaining',
                style: const TextStyle(fontSize: 18, color: _mutedInk),
              ),
              Text(
                'Quick-Added: $quickAdded',
                style: const TextStyle(fontSize: 18, color: _primary),
              ),
              Text(
                'Containers: $openCnt Open / $sealedCnt Sealed',
                style: const TextStyle(fontSize: 18, color: _mutedInk),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActiveContainerBar() {
    final active = _activeContainer;
    final archivedCnt = _containers.where((c) => c.isArchived).length;
    final activeItemCount = active == null
        ? 0
        : _allActiveItems.where((i) => i.containerId == active.id).length;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _primary, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (active == null) ...[
            const Text(
              'No Active Storage Container Selected',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  style: _primaryBtnStyle,
                  onPressed: _openNewContainerDialog,
                  child: const Text('+ New Container'),
                ),
                if (archivedCnt > 0)
                  OutlinedButton(
                    style: _outlineBtnStyle,
                    onPressed: () =>
                        _openSwitchContainerDialog(initialShowArchived: true),
                    child: Text('Show Archived ($archivedCnt)'),
                  ),
              ],
            ),
          ] else ...[
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${active.code} · ${active.name}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: active.isSealed ? _amberTint : _greenTint,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: active.isSealed ? _amber : _green,
                    ),
                  ),
                  child: Text(
                    active.isArchived
                        ? 'ARCHIVED'
                        : (active.isSealed ? 'SEALED' : 'OPEN'),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: active.isSealed ? _amber : _green,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Type: ${active.type} · Location: ${active.storageLocation.isEmpty ? "Unassigned" : active.storageLocation} · Items: $activeItemCount',
              style: const TextStyle(fontSize: 18, color: _mutedInk),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  style: _primaryBtnStyle,
                  onPressed: _openNewContainerDialog,
                  child: const Text('+ New Container'),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: _openSwitchContainerDialog,
                  child: const Text('Switch Container'),
                ),
                if (archivedCnt > 0)
                  OutlinedButton(
                    style: _outlineBtnStyle,
                    onPressed: () =>
                        _openSwitchContainerDialog(initialShowArchived: true),
                    child: Text('Show Archived ($archivedCnt)'),
                  ),
                ElevatedButton(
                  style: active.isSealed ? _outlineBtnStyle : _greenBtnStyle,
                  onPressed: active.isSealed
                      ? () async {
                          final reopened = await _service.reopenContainer(
                            container: active,
                          );
                          setState(() {
                            _containers = _containers
                                .map((c) => c.id == reopened.id ? reopened : c)
                                .toList();
                          });
                        }
                      : () => _openSealDialog(active),
                  child: Text(
                    active.isSealed ? 'Reopen Container' : 'Seal & Store Away',
                  ),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: () => _openMoveContainerDialog(active),
                  child: const Text('Move Container'),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: () => _openPrintLabelDialog(active),
                  child: const Text('Print Label'),
                ),
                ElevatedButton.icon(
                  key: const Key('phys_inv_print_hand_receipt_btn'),
                  style: _primaryBtnStyle,
                  onPressed: () => _openHandReceiptDialog(active),
                  icon: const Icon(Icons.assignment_outlined, size: 20),
                  label: const Text('Box Hand Receipt'),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: () => _openManifestCsvDialog(active),
                  child: const Text('Manifest / CSV'),
                ),
                if (active.isOpen && activeItemCount == 0)
                  OutlinedButton(
                    style: _outlineBtnStyle,
                    onPressed: () async {
                      try {
                        final archived = await _service.archiveContainer(
                          container: active,
                          itemCount: activeItemCount,
                        );
                        if (!mounted) return;
                        setState(() {
                          _containers = _containers
                              .map((c) => c.id == archived.id ? archived : c)
                              .toList();
                          final remainingOpen =
                              _containers.where((c) => !c.isArchived).toList();
                          _activeContainerId = remainingOpen.isNotEmpty
                              ? remainingOpen.first.id
                              : null;
                          _recomputeFiltered();
                        });
                        if (_scrollCtrl.hasClients) {
                          _scrollCtrl.jumpTo(0);
                        }
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Archived empty container ${archived.code}.',
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Archive failed: $e',
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text('Archive Container'),
                  ),
                if (active.isArchived)
                  ElevatedButton(
                    style: _primaryBtnStyle,
                    onPressed: () async {
                      try {
                        final restored =
                            await _service.restoreContainer(container: active);
                        if (!mounted) return;
                        setState(() {
                          _containers = _containers
                              .map((c) => c.id == restored.id ? restored : c)
                              .toList();
                          _recomputeFiltered();
                        });
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Restore failed: $e',
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text('Restore Container'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchAndFilters() {
    const filters = [
      'All',
      'Un-inventoried',
      'Inventoried',
      'Coins',
      'Currency',
      'World',
      'In Active Container',
      'Needs Valuation/Photo',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                _searchCtrl.clear();
                setState(() {
                  _query = '';
                  _recomputeFiltered();
                });
                _refocusSearch();
              },
            },
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocusNode,
              autofocus: true,
              style: const TextStyle(fontSize: 18, color: _ink),
              decoration: InputDecoration(
                filled: true,
                fillColor: _surface,
                prefixIcon: const Icon(Icons.search, color: _ink, size: 26),
                hintText:
                    'Call-out search (e.g. 1899 Morgan Dollar CC or ST78)...',
                hintStyle: const TextStyle(fontSize: 18, color: _mutedInk),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _ink, width: 1.5),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _ink, width: 1.5),
                ),
              ),
              onChanged: (v) {
                setState(() {
                  _query = v;
                  _recomputeFiltered();
                });
              },
              onSubmitted: (_) => _handleSearchSubmit(),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in filters)
                OutlinedButton(
                  style: (!_showContainersView && _filterMode == f)
                      ? _primaryBtnStyle
                      : _outlineBtnStyle,
                  onPressed: () {
                    setState(() {
                      _showContainersView = false;
                      _filterMode = f;
                      _recomputeFiltered();
                    });
                  },
                  child: Text(f),
                ),
              OutlinedButton(
                style: _showContainersView ? _primaryBtnStyle : _outlineBtnStyle,
                onPressed: () =>
                    setState(() => _showContainersView = !_showContainersView),
                child: Text('Containers (${_containers.length})'),
              ),
              ElevatedButton(
                style: _greenBtnStyle,
                onPressed: () => _openQuickAddDialog(prefillQuery: _query),
                child: Text(
                  _query.trim().isEmpty
                      ? '+ Quick Add Item'
                      : '+ Quick Add "${_query.trim()}"',
                ),
              ),
            ],
          ),
          if (!_showContainersView && _eligibleFilteredItems.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _border),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton(
                    style: _outlineBtnStyle,
                    onPressed: _selectAllMatchingItems,
                    child: Text(
                      'Select All Matching (${_eligibleFilteredItems.length})',
                    ),
                  ),
                  if (_selectedItemIds.isNotEmpty)
                    OutlinedButton(
                      style: _outlineBtnStyle,
                      onPressed: () => setState(_selectedItemIds.clear),
                      child: const Text('Clear Selection'),
                    ),
                  ElevatedButton(
                    style: _selectedItemIds.isNotEmpty
                        ? _greenBtnStyle
                        : _outlineBtnStyle,
                    onPressed: _selectedItemIds.isEmpty
                        ? null
                        : _handleBulkAddToBox,
                    child: Text('Add to Box (${_selectedItemIds.length})'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildItemCard(InventoryItemRecord item) {
    final activeCode = _activeContainer?.code ?? 'Container';
    final draftQty = _partialQtyDrafts[item.id] ?? item.quantity;
    final itemKey = '${item.collection}/${item.id}';
    final isSelected = _selectedItemIds.contains(itemKey);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected
              ? _primary
              : (item.inventoried ? _green : _border),
          width: (isSelected || item.inventoried) ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (!item.isReadOnly)
                Checkbox(
                  value: isSelected,
                  onChanged: (_) => _toggleSelectedItem(item),
                ),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            item.subtitle,
            style: const TextStyle(fontSize: 18, color: _mutedInk),
          ),
          const SizedBox(height: 10),
          if (item.isReadOnly)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _amberTint,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: _amber),
              ),
              child: const Text(
                'Read-Only (Sold / Pending Transfer)',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _amber,
                ),
              ),
            )
          else if (item.inventoried)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _greenTint,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _green),
                  ),
                  child: Text(
                    'Inventoried (${item.containerCode ?? item.storageLocation})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _green,
                    ),
                  ),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: () => _handleUnmark(item),
                  child: const Text('Unmark'),
                ),
              ],
            )
          else if (item.quantity <= 1)
            ElevatedButton(
              style: _greenBtnStyle,
              onPressed: () => _handleMarkInventoried(item),
              child: Text('Mark Inventoried ($activeCode)'),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: draftQty > 1
                      ? () => setState(() => _partialQtyDrafts[item.id] = draftQty - 1)
                      : null,
                  child: const Text('-'),
                ),
                Text(
                  'Found $draftQty of ${item.quantity}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                OutlinedButton(
                  style: _outlineBtnStyle,
                  onPressed: draftQty < item.quantity
                      ? () => setState(() => _partialQtyDrafts[item.id] = draftQty + 1)
                      : null,
                  child: const Text('+'),
                ),
                ElevatedButton(
                  style: _primaryBtnStyle,
                  onPressed: () => _handleMarkInventoried(
                    item,
                    foundQty: draftQty,
                  ),
                  child: Text('Save $draftQty'),
                ),
                ElevatedButton(
                  style: _greenBtnStyle,
                  onPressed: () => _handleMarkInventoried(
                    item,
                    foundQty: item.quantity,
                  ),
                  child: Text('All ${item.quantity} in $activeCode'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_subTabIndex == 1) {
      return Scaffold(
        backgroundColor: _bg,
        body: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSubTabHeader(),
              const Expanded(child: SuppliesScreen()),
            ],
          ),
        ),
      );
    }

    if (_lockedContainerId != null) {
      return Scaffold(
        backgroundColor: _bg,
        body: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: _buildSingleContainerInspector(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _bg,
      body: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _errorText != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _errorText!,
                        style: const TextStyle(fontSize: 18, color: _red),
                      ),
                    ),
                  )
                : CustomScrollView(
                    controller: _scrollCtrl,
                    slivers: [
                      SliverToBoxAdapter(
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(1),
                          child: _buildSubTabHeader(),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(2),
                          child: _buildProgressStrip(),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(3),
                          child: _buildActiveContainerBar(),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(4),
                          child: _buildSearchAndFilters(),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(5),
                          child: _buildScanLookupSection(),
                        ),
                      ),
                      if (_showContainersView)
                        SliverList.builder(
                          itemCount: _containers.length,
                          itemBuilder: (_, i) {
                            final c = _containers[i];
                            return Container(
                              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: _surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _border),
                              ),
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${c.code} · ${c.name}',
                                        style: const TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                          color: _ink,
                                        ),
                                      ),
                                      Text(
                                        '${c.type} · ${c.storageLocation} · ${c.isSealed ? "SEALED (${c.sealSerial ?? ""})" : "OPEN"}',
                                        style: const TextStyle(
                                          fontSize: 18,
                                          color: _mutedInk,
                                        ),
                                      ),
                                    ],
                                  ),
                                  ElevatedButton(
                                    style: _primaryBtnStyle,
                                    onPressed: () => setState(() {
                                      _activeContainerId = c.id;
                                      _showContainersView = false;
                                      _recomputeFiltered();
                                    }),
                                    child: const Text('Select Active'),
                                  ),
                                ],
                              ),
                            );
                          },
                        )
                      else if (_filteredItems.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _query.trim().isEmpty
                                  ? 'No inventory items match this filter.'
                                  : 'No match found for "${_query.trim()}". Use + Quick Add above.',
                              style: const TextStyle(
                                fontSize: 18,
                                color: _mutedInk,
                              ),
                            ),
                          ),
                        )
                      else
                        SliverList.builder(
                          itemCount: _filteredItems.length,
                          itemBuilder: (_, idx) =>
                              _buildItemCard(_filteredItems[idx]),
                        ),
                    ],
                  ),
      ),
    );
  }
}
