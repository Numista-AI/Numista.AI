import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/inventory_container_model.dart';
import '../utils/inventory_label_sanitizer.dart';
import 'auth_service.dart';
import 'box_qr_label_service.dart';

class InventoryUndoSnapshot {
  final String collection;
  final String docId;
  final String priorStorageLocation;
  final bool priorInventoried;
  final dynamic priorInventoriedAt;
  final int priorInventoriedQty;
  final String? priorContainerId;
  final String? priorContainerCode;
  final List<Map<String, dynamic>> priorAllocations;
  final dynamic priorSavedStorageLocation;

  const InventoryUndoSnapshot({
    required this.collection,
    required this.docId,
    required this.priorStorageLocation,
    required this.priorInventoried,
    required this.priorInventoriedAt,
    required this.priorInventoriedQty,
    required this.priorContainerId,
    required this.priorContainerCode,
    required this.priorAllocations,
    this.priorSavedStorageLocation,
  });
}

class ContainerMoveResult {
  final int updatedCount;
  final int skippedReadOnlyCount;
  final int batchCount;

  const ContainerMoveResult({
    required this.updatedCount,
    required this.skippedReadOnlyCount,
    required this.batchCount,
  });
}

class BulkAddToBoxResult {
  final int updatedCount;
  final int skippedReadOnlyCount;
  final int skippedVoidedCount;
  final int batchCount;
  final List<InventoryUndoSnapshot> undoSnapshots;

  const BulkAddToBoxResult({
    required this.updatedCount,
    required this.skippedReadOnlyCount,
    required this.skippedVoidedCount,
    required this.batchCount,
    required this.undoSnapshots,
  });
}

class NumberedLabelBatchResult {
  final List<InventoryContainer> containers;
  final List<int> createdNumbers;
  final List<int> reusedNumbers;

  const NumberedLabelBatchResult({
    required this.containers,
    required this.createdNumbers,
    required this.reusedNumbers,
  });
}

class SingleContainerLookupResult {
  final bool found;
  final InventoryContainer? container;
  final List<InventoryItemRecord> items;

  const SingleContainerLookupResult({
    required this.found,
    required this.container,
    required this.items,
  });

  const SingleContainerLookupResult.notFoundOrNotAllowed()
      : found = false,
        container = null,
        items = const [];
}

class BatchUpdateOp {
  final String collectionPath;
  final String docId;
  final Map<String, dynamic> data;

  const BatchUpdateOp({
    required this.collectionPath,
    required this.docId,
    required this.data,
  });
}

/// Abstract document write/read boundary so unit tests can deterministically
/// verify `.update()` vs `.add()` vs `.set()` and zero `.delete()` calls.
abstract class InventoryDocStore {
  Object serverTimestampSentinel();

  Future<String> addDoc(String collectionPath, Map<String, dynamic> data);

  Future<void> updateDoc(
    String collectionPath,
    String docId,
    Map<String, dynamic> data,
  );

  Future<void> commitUpdateBatches(
    List<BatchUpdateOp> ops, {
    int maxOpsPerBatch = 400,
  });

  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot({
    required String userDocPath,
    required String containerId,
  });
}

class FirestoreInventoryDocStore implements InventoryDocStore {
  final FirebaseFirestore _db;

  FirestoreInventoryDocStore({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  @override
  Object serverTimestampSentinel() => FieldValue.serverTimestamp();

  @override
  Future<String> addDoc(String collectionPath, Map<String, dynamic> data) async {
    final ref = await _db.collection(collectionPath).add(data);
    return ref.id;
  }

  @override
  Future<void> updateDoc(
    String collectionPath,
    String docId,
    Map<String, dynamic> data,
  ) {
    return _db.collection(collectionPath).doc(docId).update(data);
  }

  @override
  Future<void> commitUpdateBatches(
    List<BatchUpdateOp> ops, {
    int maxOpsPerBatch = 400,
  }) async {
    if (ops.isEmpty) return;
    final limit = maxOpsPerBatch > 400 ? 400 : maxOpsPerBatch;
    for (var i = 0; i < ops.length; i += limit) {
      final slice = ops.sublist(
        i,
        (i + limit) > ops.length ? ops.length : i + limit,
      );
      final batch = _db.batch();
      for (final op in slice) {
        batch.update(_db.collection(op.collectionPath).doc(op.docId), op.data);
      }
      await batch.commit();
    }
  }

  @override
  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot({
    required String userDocPath,
    required String containerId,
  }) async {
    final cleanId = containerId.trim();
    if (cleanId.isEmpty || userDocPath.contains('unknown')) {
      return const SingleContainerLookupResult.notFoundOrNotAllowed();
    }
    try {
      var containerSnap = await _db
          .collection('$userDocPath/inventory_containers')
          .doc(cleanId)
          .get();
      if (!containerSnap.exists || containerSnap.data() == null) {
        final codeQuery = await _db
            .collection('$userDocPath/inventory_containers')
            .where('code', isEqualTo: cleanId.toUpperCase())
            .limit(1)
            .get();
        if (codeQuery.docs.isEmpty) {
          return const SingleContainerLookupResult.notFoundOrNotAllowed();
        }
        containerSnap = codeQuery.docs.first;
      }
      final container = InventoryContainer.fromMap(
        containerSnap.id,
        containerSnap.data()!,
      );
      final resolvedContainerId = container.id;
      final items = <InventoryItemRecord>[];
      for (final sub in const ['coins', 'currency', 'world_items']) {
        final qSnap = await _db
            .collection('$userDocPath/$sub')
            .where('container_id', isEqualTo: resolvedContainerId)
            .get();
        for (final doc in qSnap.docs) {
          final rec = InventoryItemRecord.fromMap(
            collection: sub,
            id: doc.id,
            data: doc.data(),
          );
          if (!rec.isVoided) {
            items.add(rec);
          }
        }
      }
      items.sort((a, b) => a.title.compareTo(b.title));
      return SingleContainerLookupResult(
        found: true,
        container: container,
        items: items,
      );
    } catch (_) {
      return const SingleContainerLookupResult.notFoundOrNotAllowed();
    }
  }
}

class PhysicalInventoryService {
  static const int maxBatchOps = 400;

  final InventoryDocStore _store;
  final String Function() _userDocPathProvider;
  final String? Function() _displayNameProvider;

  PhysicalInventoryService({
    InventoryDocStore? store,
    String Function()? userDocPathProvider,
    String? Function()? displayNameProvider,
  })  : _store = store ?? FirestoreInventoryDocStore(),
        _userDocPathProvider =
            userDocPathProvider ?? (() => AuthService.userDocPath),
        _displayNameProvider = displayNameProvider ??
            (() => FirebaseAuth.instance.currentUser?.displayName);

  String get _userDocPath => _userDocPathProvider();

  String _collectionPath(String sub) => '$_userDocPath/$sub';

  static String suggestNextSealSerial(Iterable<InventoryContainer> containers) {
    var maxNumber = 0;
    var bestPrefix = 'SEAL-';
    var bestWidth = 6;
    final regex = RegExp(r'^([A-Za-z-]+?)(\d+)$');

    for (final c in containers) {
      final candidates = <String?>[
        c.sealSerial,
        ...c.sealHistory.map((h) => h.sealSerial),
        ...c.sealHistory.map((h) => h.priorSealSerial),
      ];
      for (final raw in candidates) {
        final s = (raw ?? '').trim();
        if (s.isEmpty) continue;
        final m = regex.firstMatch(s);
        if (m != null) {
          final prefix = m.group(1)!;
          final digits = m.group(2)!;
          final val = int.tryParse(digits) ?? 0;
          if (val >= maxNumber) {
            maxNumber = val;
            bestPrefix = prefix;
            bestWidth = digits.length < 4 ? 6 : digits.length;
          }
        }
      }
    }

    final nextVal = (maxNumber + 1).toString().padLeft(bestWidth, '0');
    return '$bestPrefix$nextVal';
  }

  Future<InventoryContainer> createContainer({
    required String code,
    required String name,
    required String type,
    required String storageLocation,
    String notes = '',
    int? boxNumber,
    String scanCode = '',
    String parentContainerId = '',
  }) async {
    final cleanCode = sanitizePdfAscii(code.trim());
    final cleanName = sanitizePdfAscii(name.trim());
    final cleanType = sanitizePdfAscii(type.trim());
    final cleanLoc = sanitizePdfAscii(storageLocation.trim());
    final cleanScanCode = scanCode.trim().toUpperCase();
    final cleanParentId = parentContainerId.trim();
    final cleanNotes = sanitizePdfAscii(notes.trim());
    if (cleanCode.isEmpty || cleanName.isEmpty || cleanType.isEmpty) {
      throw ArgumentError('Container code, name, and type are required.');
    }
    final ts = _store.serverTimestampSentinel();
    final payload = <String, dynamic>{
      'code': cleanCode,
      'name': cleanName,
      'type': cleanType,
      'storage_location': cleanLoc,
      'status': 'open',
      'seal_serial': null,
      'sealed_at': null,
      'sealed_by': null,
      'seal_history': <Map<String, dynamic>>[],
      'notes': cleanNotes,
      if (boxNumber != null && boxNumber > 0) 'box_number': boxNumber,
      if (cleanScanCode.isNotEmpty) 'scan_code': cleanScanCode,
      if (cleanParentId.isNotEmpty) 'parent_container_id': cleanParentId,
      'created_at': ts,
      'updated_at': ts,
    };
    final id = await _store.addDoc(_collectionPath('inventory_containers'), payload);
    return InventoryContainer(
      id: id,
      code: cleanCode,
      name: cleanName,
      type: cleanType,
      storageLocation: cleanLoc,
      status: 'open',
      sealHistory: const [],
      notes: cleanNotes,
      boxNumber: (boxNumber != null && boxNumber > 0) ? boxNumber : null,
      scanCode: cleanScanCode,
      parentContainerId: cleanParentId,
    );
  }

  /// Creates missing numbered containers in [startNumber..endNumber] (defaulting
  /// each to its own unique 12-char `scan_code`), and reuses existing records +
  /// their existing `scan_code` so reprints always preserve QR links.
  Future<NumberedLabelBatchResult> createOrFetchNumberedLabels({
    required int startNumber,
    required int endNumber,
    required List<InventoryContainer> existingContainers,
    String storageLocation = '',
    String parentContainerId = '',
  }) async {
    if (startNumber < 1 || endNumber < startNumber || endNumber > 99999) {
      throw ArgumentError('Label range must be between 1 and 99999.');
    }
    if ((endNumber - startNumber + 1) > 500) {
      throw ArgumentError('Maximum 500 labels per batch.');
    }

    final usedScanCodes = existingContainers
        .map((c) => c.scanCode.trim().toUpperCase())
        .where((s) => s.isNotEmpty)
        .toSet();

    final resultContainers = <InventoryContainer>[];
    final createdNumbers = <int>[];
    final reusedNumbers = <int>[];

    for (var n = startNumber; n <= endNumber; n++) {
      InventoryContainer? match;
      for (final c in existingContainers) {
        if (c.boxNumber == n) {
          match = c;
          break;
        }
      }
      if (match == null) {
        final canonical = BoxQrLabelService.defaultCodeForNumber(n).toUpperCase();
        final shortCode = 'BOX-$n';
        for (final c in existingContainers) {
          final u = c.code.trim().toUpperCase();
          if (u == canonical || u == shortCode) {
            match = c;
            break;
          }
        }
      }

      if (match != null) {
        reusedNumbers.add(n);
        if (match.scanCode.trim().isEmpty || match.boxNumber == null) {
          final assignedCode = match.scanCode.trim().isNotEmpty
              ? match.scanCode.trim().toUpperCase()
              : BoxQrLabelService.generateScanCode(existing: usedScanCodes);
          usedScanCodes.add(assignedCode);
          final ts = _store.serverTimestampSentinel();
          await _store.updateDoc(
            _collectionPath('inventory_containers'),
            match.id,
            {
              'box_number': n,
              'scan_code': assignedCode,
              'updated_at': ts,
            },
          );
          match = match.copyWith(boxNumber: n, scanCode: assignedCode);
        }
        resultContainers.add(match);
        continue;
      }

      final newScanCode =
          BoxQrLabelService.generateScanCode(existing: usedScanCodes);
      usedScanCodes.add(newScanCode);
      final created = await createContainer(
        code: BoxQrLabelService.defaultCodeForNumber(n),
        name: 'Label $n',
        type: 'Box',
        storageLocation: storageLocation,
        boxNumber: n,
        scanCode: newScanCode,
        parentContainerId: parentContainerId,
      );
      createdNumbers.add(n);
      resultContainers.add(created);
    }

    return NumberedLabelBatchResult(
      containers: resultContainers,
      createdNumbers: createdNumbers,
      reusedNumbers: reusedNumbers,
    );
  }

  /// Updates container metadata (label number, name, notes, location, parent).
  /// Always preserves `scan_code` so printed physical stickers remain valid.
  Future<InventoryContainer> updateContainerDetails(
    InventoryContainer container, {
    int? boxNumber,
    String? name,
    String? notes,
    String? storageLocation,
    String? parentContainerId,
  }) async {
    final cleanName = sanitizePdfAscii((name ?? container.name).trim());
    final cleanNotes = sanitizePdfAscii((notes ?? container.notes).trim());
    final cleanLoc =
        sanitizePdfAscii((storageLocation ?? container.storageLocation).trim());
    final cleanParent = (parentContainerId ?? container.parentContainerId).trim();
    final effectiveNum =
        (boxNumber != null && boxNumber > 0) ? boxNumber : container.boxNumber;
    final effectiveScan = container.scanCode.trim().isNotEmpty
        ? container.scanCode.trim().toUpperCase()
        : BoxQrLabelService.generateScanCode();

    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'name': cleanName.isEmpty ? container.code : cleanName,
        'notes': cleanNotes,
        'storage_location': cleanLoc,
        'parent_container_id': cleanParent,
        'scan_code': effectiveScan,
        if (effectiveNum != null) 'box_number': effectiveNum,
        'updated_at': ts,
      },
    );

    return container.copyWith(
      name: cleanName.isEmpty ? container.code : cleanName,
      notes: cleanNotes,
      storageLocation: cleanLoc,
      parentContainerId: cleanParent,
      scanCode: effectiveScan,
      boxNumber: effectiveNum,
    );
  }

  static Map<String, dynamic> _priorStorageLocationField(
    InventoryItemRecord item,
  ) {
    final hasSaved = item.data.containsKey('prior_storage_location') &&
        item.data['prior_storage_location'] != null;
    final alreadyInContainer =
        item.containerId != null && item.containerId!.trim().isNotEmpty;
    if (!hasSaved && !alreadyInContainer) {
      return {'prior_storage_location': item.storageLocation};
    }
    return const <String, dynamic>{};
  }

  Future<InventoryUndoSnapshot> markItemInventoried({
    required InventoryItemRecord item,
    required InventoryContainer container,
    int? foundQty,
  }) async {
    if (item.isReadOnly) {
      throw StateError(
        'Item ${item.id} is sold or pending transfer and is read-only.',
      );
    }
    final qty = (foundQty ?? item.quantity).clamp(1, item.quantity);
    final priorAllocs = item.allocations.map((e) => e.toMap()).toList();
    final snapshot = InventoryUndoSnapshot(
      collection: item.collection,
      docId: item.id,
      priorStorageLocation: item.storageLocation,
      priorInventoried: item.inventoried,
      priorInventoriedAt: item.data['inventoried_at'],
      priorInventoriedQty: item.inventoriedQty,
      priorContainerId: item.containerId,
      priorContainerCode: item.containerCode,
      priorAllocations: priorAllocs,
      priorSavedStorageLocation: item.data['prior_storage_location'],
    );

    final updatedAllocs = List<Map<String, dynamic>>.from(
      priorAllocs.where((a) => a['container_id'] != container.id),
    )..add(
        ContainerAllocation(
          containerId: container.id,
          containerCode: container.code,
          qty: qty,
          storageLocation: container.storageLocation,
          at: DateTime.now().toUtc().toIso8601String(),
        ).toMap(),
      );

    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(_collectionPath(item.collection), item.id, {
      'Storage Location': container.storageLocation,
      ..._priorStorageLocationField(item),
      'inventoried': true,
      'inventoried_at': ts,
      'inventoried_qty': qty,
      'container_id': container.id,
      'container_code': container.code,
      'container_allocations': updatedAllocs,
      'updated_at': ts,
    });

    return snapshot;
  }

  Future<void> unmarkItem({required InventoryItemRecord item}) async {
    if (item.isReadOnly) {
      throw StateError(
        'Item ${item.id} is sold or pending transfer and is read-only.',
      );
    }
    final restoredLocation = item.data['prior_storage_location'] is String
        ? item.data['prior_storage_location'] as String
        : '';
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(_collectionPath(item.collection), item.id, {
      'Storage Location': restoredLocation,
      'prior_storage_location': null,
      'inventoried': false,
      'inventoried_at': null,
      'inventoried_qty': 0,
      'container_id': null,
      'container_code': null,
      'container_allocations': <Map<String, dynamic>>[],
      'updated_at': ts,
    });
  }

  Future<void> undoItemCheckOff(InventoryUndoSnapshot snapshot) async {
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(_collectionPath(snapshot.collection), snapshot.docId, {
      'Storage Location': snapshot.priorStorageLocation,
      'prior_storage_location': snapshot.priorSavedStorageLocation,
      'inventoried': snapshot.priorInventoried,
      'inventoried_at': snapshot.priorInventoriedAt,
      'inventoried_qty': snapshot.priorInventoriedQty,
      'container_id': snapshot.priorContainerId,
      'container_code': snapshot.priorContainerCode,
      'container_allocations': snapshot.priorAllocations,
      'updated_at': ts,
    });
  }

  Future<String> quickAddCoin({
    required InventoryContainer container,
    required String year,
    required String mintMark,
    required String denomination,
    required String programSeries,
    String condition = 'Circulated',
    int quantity = 1,
    String cost = '',
    String personalNotes = '',
  }) async {
    final qty = quantity < 1 ? 1 : quantity;
    final ts = _store.serverTimestampSentinel();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final payload = <String, dynamic>{
      'is_demo': false,
      'is_demo_cleared': false,
      'status': 'active',
      'transferStatus': 'none',
      'cpg_retail': 0.0,
      'estimated_value': 0.0,
      'AI Estimated Value': 'Pending',
      'valuation_source': 'inventory_quick_add_pending',
      'added_via_inventory': true,
      'needs_valuation': true,
      'needs_photo': true,
      'inventoried': true,
      'inventoried_at': ts,
      'inventoried_qty': qty,
      'container_id': container.id,
      'container_code': container.code,
      'container_allocations': [
        ContainerAllocation(
          containerId: container.id,
          containerCode: container.code,
          qty: qty,
          storageLocation: container.storageLocation,
          at: nowIso,
        ).toMap(),
      ],
      'Year': year.trim(),
      'Mint Mark': mintMark.trim().toUpperCase(),
      'Denomination': denomination.trim(),
      'Program/Series': programSeries.trim(),
      'Condition': condition.trim().isEmpty ? 'Circulated' : condition.trim(),
      'Quantity': qty,
      'Cost': cost.trim(),
      'Personal Notes': personalNotes.trim(),
      'Storage Location': container.storageLocation,
      'created_at': ts,
      'updated_at': ts,
    };
    return _store.addDoc(_collectionPath('coins'), payload);
  }

  Future<String> quickAddCurrency({
    required InventoryContainer container,
    required String year,
    required String denomination,
    required String description,
    String condition = 'Circulated',
    int quantity = 1,
    String cost = '',
    String personalNotes = '',
  }) async {
    final qty = quantity < 1 ? 1 : quantity;
    final ts = _store.serverTimestampSentinel();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final payload = <String, dynamic>{
      'status': 'active',
      'transferStatus': 'none',
      'cpg_retail': 0.0,
      'estimated_value': 0.0,
      'AI Estimated Value': 'Pending',
      'valuation_source': 'inventory_quick_add_pending',
      'added_via_inventory': true,
      'needs_valuation': true,
      'needs_photo': true,
      'inventoried': true,
      'inventoried_at': ts,
      'inventoried_qty': qty,
      'container_id': container.id,
      'container_code': container.code,
      'container_allocations': [
        ContainerAllocation(
          containerId: container.id,
          containerCode: container.code,
          qty: qty,
          storageLocation: container.storageLocation,
          at: nowIso,
        ).toMap(),
      ],
      'Year': year.trim(),
      'Denomination': denomination.trim(),
      'Description': description.trim(),
      'Condition': condition.trim().isEmpty ? 'Circulated' : condition.trim(),
      'Quantity': qty,
      'Cost': cost.trim(),
      'Personal Notes': personalNotes.trim(),
      'Storage Location': container.storageLocation,
      'created_at': ts,
      'updated_at': ts,
    };
    return _store.addDoc(_collectionPath('currency'), payload);
  }

  /// Soft-void Undo for a mistyped Quick-Add item (never calls `.delete()`).
  Future<void> voidQuickAddedItem({
    required String collection,
    required String docId,
  }) async {
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(_collectionPath(collection), docId, {
      'status': 'voided',
      'inventoried': false,
      'inventoried_qty': 0,
      'container_id': null,
      'container_code': null,
      'container_allocations': <Map<String, dynamic>>[],
      'updated_at': ts,
    });
  }

  Future<ContainerMoveResult> moveContainer({
    required InventoryContainer container,
    required String newStorageLocation,
    required List<InventoryItemRecord> containerItems,
  }) async {
    final cleanLoc = newStorageLocation.trim();
    if (cleanLoc.isEmpty) {
      throw ArgumentError('New storage location is required.');
    }
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'storage_location': cleanLoc,
        'updated_at': ts,
      },
    );

    final ops = <BatchUpdateOp>[];
    var skipped = 0;
    for (final item in containerItems) {
      if (item.isVoided) continue;
      if (item.isReadOnly) {
        skipped++;
        continue;
      }
      ops.add(
        BatchUpdateOp(
          collectionPath: _collectionPath(item.collection),
          docId: item.id,
          data: {
            'Storage Location': cleanLoc,
            'updated_at': ts,
          },
        ),
      );
    }

    await _store.commitUpdateBatches(ops, maxOpsPerBatch: maxBatchOps);
    final batchCount = ops.isEmpty ? 0 : ((ops.length - 1) ~/ maxBatchOps) + 1;
    return ContainerMoveResult(
      updatedCount: ops.length,
      skippedReadOnlyCount: skipped,
      batchCount: batchCount,
    );
  }

  Future<InventoryContainer> sealContainer({
    required InventoryContainer container,
    required String sealSerial,
    String? newStorageLocation,
    String? sealedByRaw,
    String note = '',
  }) async {
    final cleanSerial = sealSerial.trim();
    if (cleanSerial.isEmpty) {
      throw ArgumentError('Tamper-evident seal serial is required.');
    }
    final loc = (newStorageLocation ?? container.storageLocation).trim();
    final safeSealedBy =
        sanitizeCollectorHeaderLabel(sealedByRaw ?? _displayNameProvider());
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final newEntry = SealHistoryEntry(
      action: 'sealed',
      sealSerial: cleanSerial,
      priorSealSerial: container.sealSerial,
      storageLocation: loc,
      at: nowIso,
      note: note.trim(),
    );
    final updatedHistory = [...container.sealHistory, newEntry];
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'status': 'sealed',
        'seal_serial': cleanSerial,
        'sealed_at': ts,
        'sealed_by': safeSealedBy,
        'storage_location': loc,
        'seal_history': updatedHistory.map((e) => e.toMap()).toList(),
        'updated_at': ts,
      },
    );
    return container.copyWith(
      status: 'sealed',
      sealSerial: cleanSerial,
      sealedAt: nowIso,
      sealedBy: safeSealedBy,
      storageLocation: loc,
      sealHistory: updatedHistory,
    );
  }

  Future<InventoryContainer> reopenContainer({
    required InventoryContainer container,
    String note = 'Seal broken to reopen',
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final newEntry = SealHistoryEntry(
      action: 'seal_broken_reopened',
      sealSerial: null,
      priorSealSerial: container.sealSerial,
      storageLocation: container.storageLocation,
      at: nowIso,
      note: note.trim(),
    );
    final updatedHistory = [...container.sealHistory, newEntry];
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'status': 'open',
        'seal_serial': null,
        'seal_history': updatedHistory.map((e) => e.toMap()).toList(),
        'updated_at': ts,
      },
    );
    return InventoryContainer(
      id: container.id,
      code: container.code,
      name: container.name,
      type: container.type,
      storageLocation: container.storageLocation,
      status: 'open',
      sealSerial: null,
      sealedAt: container.sealedAt,
      sealedBy: container.sealedBy,
      sealHistory: updatedHistory,
      notes: container.notes,
      boxNumber: container.boxNumber,
      scanCode: container.scanCode,
      parentContainerId: container.parentContainerId,
      createdAt: container.createdAt,
      updatedAt: container.updatedAt,
    );
  }

  Future<InventoryContainer> archiveContainer({
    required InventoryContainer container,
    required int itemCount,
  }) async {
    if (container.isSealed) {
      throw StateError('Reopen sealed container before archiving.');
    }
    if (itemCount > 0) {
      throw StateError('Remove or unmark all items before archiving.');
    }
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'status': 'archived',
        'archived_at': ts,
        'updated_at': ts,
      },
    );
    return container.copyWith(status: 'archived');
  }

  Future<InventoryContainer> restoreContainer({
    required InventoryContainer container,
  }) async {
    final ts = _store.serverTimestampSentinel();
    await _store.updateDoc(
      _collectionPath('inventory_containers'),
      container.id,
      {
        'status': 'open',
        'archived_at': null,
        'updated_at': ts,
      },
    );
    return container.copyWith(status: 'open');
  }

  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot(
    String containerId,
  ) {
    return _store.fetchSingleContainerSnapshot(
      userDocPath: _userDocPath,
      containerId: containerId,
    );
  }

  /// Bulk-assigns multiple items into an OPEN container using strictly chunked
  /// `.update()` operations (`<= 400` writes per batch; zero `.set()` / `.delete()`).
  Future<BulkAddToBoxResult> bulkAddItemsToContainer({
    required List<InventoryItemRecord> items,
    required InventoryContainer container,
  }) async {
    if (!container.isOpen) {
      throw StateError(
        'Container ${container.code} must be OPEN to add items.',
      );
    }

    final seenKeys = <String>{};
    final ops = <BatchUpdateOp>[];
    final snapshots = <InventoryUndoSnapshot>[];
    var skippedReadOnly = 0;
    var skippedVoided = 0;

    final ts = _store.serverTimestampSentinel();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    for (final item in items) {
      final dedupKey = '${item.collection}/${item.id}';
      if (!seenKeys.add(dedupKey)) continue;
      if (item.isVoided) {
        skippedVoided++;
        continue;
      }
      if (item.isReadOnly) {
        skippedReadOnly++;
        continue;
      }

      final qty = item.quantity < 1 ? 1 : item.quantity;
      final priorAllocs = item.allocations.map((e) => e.toMap()).toList();
      snapshots.add(
        InventoryUndoSnapshot(
          collection: item.collection,
          docId: item.id,
          priorStorageLocation: item.storageLocation,
          priorInventoried: item.inventoried,
          priorInventoriedAt: item.data['inventoried_at'],
          priorInventoriedQty: item.inventoriedQty,
          priorContainerId: item.containerId,
          priorContainerCode: item.containerCode,
          priorAllocations: priorAllocs,
          priorSavedStorageLocation: item.data['prior_storage_location'],
        ),
      );

      final updatedAllocs = List<Map<String, dynamic>>.from(
        priorAllocs.where((a) => a['container_id'] != container.id),
      )..add(
          ContainerAllocation(
            containerId: container.id,
            containerCode: container.code,
            qty: qty,
            storageLocation: container.storageLocation,
            at: nowIso,
          ).toMap(),
        );

      ops.add(
        BatchUpdateOp(
          collectionPath: _collectionPath(item.collection),
          docId: item.id,
          data: {
            'Storage Location': container.storageLocation,
            ..._priorStorageLocationField(item),
            'inventoried': true,
            'inventoried_at': ts,
            'inventoried_qty': qty,
            'container_id': container.id,
            'container_code': container.code,
            'container_allocations': updatedAllocs,
            'updated_at': ts,
          },
        ),
      );
    }

    await _store.commitUpdateBatches(ops, maxOpsPerBatch: maxBatchOps);
    final batchCount = ops.isEmpty ? 0 : ((ops.length - 1) ~/ maxBatchOps) + 1;
    return BulkAddToBoxResult(
      updatedCount: ops.length,
      skippedReadOnlyCount: skippedReadOnly,
      skippedVoidedCount: skippedVoided,
      batchCount: batchCount,
      undoSnapshots: snapshots,
    );
  }

  /// Restores items modified by `bulkAddItemsToContainer` using chunked `.update()` batches.
  Future<void> undoBulkAddToContainer(
    List<InventoryUndoSnapshot> snapshots,
  ) async {
    if (snapshots.isEmpty) return;
    final ts = _store.serverTimestampSentinel();
    final ops = [
      for (final s in snapshots)
        BatchUpdateOp(
          collectionPath: _collectionPath(s.collection),
          docId: s.docId,
          data: {
            'Storage Location': s.priorStorageLocation,
            'prior_storage_location': s.priorSavedStorageLocation,
            'inventoried': s.priorInventoried,
            'inventoried_at': s.priorInventoriedAt,
            'inventoried_qty': s.priorInventoriedQty,
            'container_id': s.priorContainerId,
            'container_code': s.priorContainerCode,
            'container_allocations': s.priorAllocations,
            'updated_at': ts,
          },
        ),
    ];
    await _store.commitUpdateBatches(ops, maxOpsPerBatch: maxBatchOps);
  }

  static String _csvCell(String raw) {
    final escaped = raw.replaceAll('"', '""');
    if (escaped.contains(',') ||
        escaped.contains('"') ||
        escaped.contains('\n') ||
        escaped.contains('\r')) {
      return '"$escaped"';
    }
    return escaped;
  }

  static String buildContainerManifestCsv(
    InventoryContainer container,
    List<InventoryItemRecord> items,
  ) {
    final sb = StringBuffer();
    sb.writeln(
      'Code,Name,Storage Location,Seal Serial,Collection,Year,Mint,Denomination,Series/Description,Condition,Qty,Inventoried Qty,Notes',
    );
    for (final item in items) {
      if (item.isVoided) continue;
      final d = item.data;
      final yr = (d['Year'] ?? '').toString();
      final mint = (d['Mint Mark'] ?? '').toString();
      final denom = (d['Denomination'] ?? '').toString();
      final seriesOrDesc =
          (d['Program/Series'] ?? d['Description'] ?? d['Title'] ?? '').toString();
      final cond = (d['Condition'] ?? '').toString();
      final notes = (d['Personal Notes'] ?? '').toString();
      final row = [
        container.code,
        container.name,
        container.storageLocation,
        container.sealSerial ?? '',
        item.collection,
        yr,
        mint,
        denom,
        seriesOrDesc,
        cond,
        item.quantity.toString(),
        item.inventoriedQty.toString(),
        notes,
      ].map(_csvCell).join(',');
      sb.writeln(row);
    }
    return sb.toString();
  }
}
