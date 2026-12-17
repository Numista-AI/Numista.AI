import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/sold_item.dart';

class ContainerTypeSpec {
  final String type;
  final String prefix;

  const ContainerTypeSpec(this.type, this.prefix);
}

class SealHistoryEntry {
  final String action;
  final String? sealSerial;
  final String? priorSealSerial;
  final String storageLocation;
  final String at;
  final String note;

  const SealHistoryEntry({
    required this.action,
    required this.sealSerial,
    required this.priorSealSerial,
    required this.storageLocation,
    required this.at,
    this.note = '',
  });

  factory SealHistoryEntry.fromMap(Map<String, dynamic> map) {
    return SealHistoryEntry(
      action: (map['action'] ?? '').toString(),
      sealSerial: map['seal_serial']?.toString(),
      priorSealSerial: map['prior_seal_serial']?.toString(),
      storageLocation: (map['storage_location'] ?? '').toString(),
      at: (map['at'] ?? '').toString(),
      note: (map['note'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toMap() => {
        'action': action,
        'seal_serial': sealSerial,
        'prior_seal_serial': priorSealSerial,
        'storage_location': storageLocation,
        'at': at,
        'note': note,
      };
}

class ContainerAllocation {
  final String containerId;
  final String containerCode;
  final int qty;
  final String storageLocation;
  final String at;

  const ContainerAllocation({
    required this.containerId,
    required this.containerCode,
    required this.qty,
    required this.storageLocation,
    required this.at,
  });

  factory ContainerAllocation.fromMap(Map<String, dynamic> map) {
    return ContainerAllocation(
      containerId: (map['container_id'] ?? '').toString(),
      containerCode: (map['container_code'] ?? '').toString(),
      qty: int.tryParse((map['qty'] ?? 1).toString()) ?? 1,
      storageLocation: (map['storage_location'] ?? '').toString(),
      at: (map['at'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toMap() => {
        'container_id': containerId,
        'container_code': containerCode,
        'qty': qty,
        'storage_location': storageLocation,
        'at': at,
      };
}

class InventoryContainer {
  static const List<ContainerTypeSpec> supportedTypes = [
    ContainerTypeSpec('Box', 'BOX'),
    ContainerTypeSpec('Wooden Case', 'CASE'),
    ContainerTypeSpec('Jar', 'JAR'),
    ContainerTypeSpec('Roll', 'ROLL'),
    ContainerTypeSpec('Album', 'ALB'),
    ContainerTypeSpec('Safe', 'SAFE'),
    ContainerTypeSpec('Tote', 'TOTE'),
    ContainerTypeSpec('Other', 'CNT'),
  ];

  static String prefixForType(String type) {
    for (final spec in supportedTypes) {
      if (spec.type.toLowerCase() == type.toLowerCase().trim()) {
        return spec.prefix;
      }
    }
    return 'CNT';
  }

  static String nextContainerCode(String type, Iterable<String> existingCodes) {
    final prefix = prefixForType(type);
    var maxNum = 0;
    final regex = RegExp('^${RegExp.escape(prefix)}-(\\d+)\$', caseSensitive: false);
    for (final code in existingCodes) {
      final m = regex.firstMatch(code.trim());
      if (m != null) {
        final n = int.tryParse(m.group(1) ?? '') ?? 0;
        if (n > maxNum) maxNum = n;
      }
    }
    final next = (maxNum + 1).toString().padLeft(3, '0');
    return '$prefix-$next';
  }

  final String id;
  final String code;
  final String name;
  final String type;
  final String storageLocation;
  final String status; // 'open' | 'sealed' | 'archived'
  final String? sealSerial;
  final String? sealedAt;
  final String? sealedBy;
  final List<SealHistoryEntry> sealHistory;
  final String notes;
  final int? boxNumber;
  final String scanCode;
  final String parentContainerId;
  final String labelPrintedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const InventoryContainer({
    required this.id,
    required this.code,
    required this.name,
    required this.type,
    required this.storageLocation,
    required this.status,
    this.sealSerial,
    this.sealedAt,
    this.sealedBy,
    this.sealHistory = const [],
    this.notes = '',
    this.boxNumber,
    this.scanCode = '',
    this.parentContainerId = '',
    this.labelPrintedAt = '',
    this.createdAt,
    this.updatedAt,
  });

  bool get isSealed => status.toLowerCase().trim() == 'sealed';
  bool get isArchived => status.toLowerCase().trim() == 'archived';
  bool get isOpen => !isSealed && !isArchived;

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.tryParse(v.toString());
  }

  factory InventoryContainer.fromMap(String id, Map<String, dynamic> data) {
    final rawHistory = data['seal_history'];
    final history = <SealHistoryEntry>[];
    if (rawHistory is List) {
      for (final entry in rawHistory) {
        if (entry is Map) {
          history.add(SealHistoryEntry.fromMap(Map<String, dynamic>.from(entry)));
        }
      }
    }
    final sealedAtRaw = data['sealed_at'];
    String? sealedAtStr;
    if (sealedAtRaw is Timestamp) {
      sealedAtStr = sealedAtRaw.toDate().toUtc().toIso8601String();
    } else if (sealedAtRaw != null) {
      sealedAtStr = sealedAtRaw.toString();
    }

    final rawStatus = (data['status'] ?? 'open').toString().toLowerCase().trim();
    final normalizedStatus = rawStatus == 'sealed'
        ? 'sealed'
        : (rawStatus == 'archived' ? 'archived' : 'open');

    final rawBoxNum = data['box_number'];
    int? parsedBoxNum;
    if (rawBoxNum is num && rawBoxNum.toInt() > 0) {
      parsedBoxNum = rawBoxNum.toInt();
    } else if (rawBoxNum != null) {
      final p = int.tryParse(rawBoxNum.toString().trim());
      if (p != null && p > 0) parsedBoxNum = p;
    }

    return InventoryContainer(
      id: id,
      code: (data['code'] ?? id).toString(),
      name: (data['name'] ?? '').toString(),
      type: (data['type'] ?? 'Box').toString(),
      storageLocation: (data['storage_location'] ?? '').toString(),
      status: normalizedStatus,
      sealSerial: data['seal_serial']?.toString(),
      sealedAt: sealedAtStr,
      sealedBy: data['sealed_by']?.toString(),
      sealHistory: history,
      notes: (data['notes'] ?? '').toString(),
      boxNumber: parsedBoxNum,
      scanCode: (data['scan_code'] ?? '').toString().trim(),
      parentContainerId: (data['parent_container_id'] ?? '').toString().trim(),
      labelPrintedAt: (data['label_printed_at'] ?? '').toString().trim(),
      createdAt: _parseDate(data['created_at']),
      updatedAt: _parseDate(data['updated_at']),
    );
  }

  Map<String, dynamic> toCreateMap() => {
        'code': code,
        'name': name,
        'type': type,
        'storage_location': storageLocation,
        'status': status,
        'seal_serial': sealSerial,
        'sealed_at': sealedAt,
        'sealed_by': sealedBy,
        'seal_history': sealHistory.map((e) => e.toMap()).toList(),
        'notes': notes,
        if (boxNumber != null) 'box_number': boxNumber,
        if (scanCode.isNotEmpty) 'scan_code': scanCode,
        if (parentContainerId.isNotEmpty) 'parent_container_id': parentContainerId,
        if (labelPrintedAt.isNotEmpty) 'label_printed_at': labelPrintedAt,
      };

  InventoryContainer copyWith({
    String? id,
    String? code,
    String? name,
    String? type,
    String? storageLocation,
    String? status,
    String? sealSerial,
    String? sealedAt,
    String? sealedBy,
    List<SealHistoryEntry>? sealHistory,
    String? notes,
    int? boxNumber,
    String? scanCode,
    String? parentContainerId,
    String? labelPrintedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return InventoryContainer(
      id: id ?? this.id,
      code: code ?? this.code,
      name: name ?? this.name,
      type: type ?? this.type,
      storageLocation: storageLocation ?? this.storageLocation,
      status: status ?? this.status,
      sealSerial: sealSerial ?? this.sealSerial,
      sealedAt: sealedAt ?? this.sealedAt,
      sealedBy: sealedBy ?? this.sealedBy,
      sealHistory: sealHistory ?? this.sealHistory,
      notes: notes ?? this.notes,
      boxNumber: boxNumber ?? this.boxNumber,
      scanCode: scanCode ?? this.scanCode,
      parentContainerId: parentContainerId ?? this.parentContainerId,
      labelPrintedAt: labelPrintedAt ?? this.labelPrintedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class InventoryItemRecord {
  final String collection; // 'coins' | 'currency' | 'world_items'
  final String id;
  final Map<String, dynamic> data;
  final String title;
  final String subtitle;
  final String haystack;
  final String normHaystack;
  final int quantity;
  final bool inventoried;
  final int inventoriedQty;
  final String? containerId;
  final String? containerCode;
  final String storageLocation;
  final bool isReadOnly;
  final bool isVoided;
  final bool needsValuation;
  final bool needsPhoto;
  final bool addedViaInventory;
  final String? labelId;
  final int? boxNumber;
  final String? labelPrintedAt;
  final List<ContainerAllocation> allocations;

  const InventoryItemRecord({
    required this.collection,
    required this.id,
    required this.data,
    required this.title,
    required this.subtitle,
    required this.haystack,
    this.normHaystack = '',
    required this.quantity,
    required this.inventoried,
    required this.inventoriedQty,
    required this.containerId,
    required this.containerCode,
    required this.storageLocation,
    required this.isReadOnly,
    required this.isVoided,
    required this.needsValuation,
    required this.needsPhoto,
    required this.addedViaInventory,
    this.labelId,
    this.boxNumber,
    this.labelPrintedAt,
    required this.allocations,
  });

  String get retailerItemNo => extractRetailerItemNo(data);

  static String extractRetailerItemNo(Map<String, dynamic> d) {
    for (final key in const [
      'Retailer Item No.',
      'retailer_item_num',
      'item_number',
      'retailerItemNo',
      'retailer_item_no',
      'sku',
    ]) {
      final raw = d[key];
      if (raw != null) {
        final clean = raw.toString().trim();
        if (clean.isNotEmpty) return clean;
      }
    }
    return '';
  }

  static final RegExp _searchStripRe = RegExp(r'[#\s\-_]+');

  static String normalizeSearchToken(String raw) =>
      raw.toLowerCase().replaceAll(_searchStripRe, '').trim();

  static int parseQuantity(dynamic raw) {
    if (raw is int) return raw > 0 ? raw : 1;
    if (raw is num) {
      final v = raw.toInt();
      return v > 0 ? v : 1;
    }
    final cleaned = (raw ?? '').toString().replaceAll(RegExp(r'[^\d]'), '');
    final parsed = int.tryParse(cleaned) ?? 1;
    return parsed > 0 ? parsed : 1;
  }

  static String extractLabelId(Map<String, dynamic> d) {
    for (final key in const ['label_id', 'Label ID', 'labelId']) {
      final raw = d[key];
      if (raw != null) {
        final clean = raw.toString().trim();
        if (clean.isNotEmpty) return clean.toUpperCase();
      }
    }
    return '';
  }

  static int? extractBoxNumber(Map<String, dynamic> d) {
    final raw = d['box_number'] ?? d['Box Number'] ?? d['boxNumber'];
    if (raw is num && raw.toInt() > 0) return raw.toInt();
    if (raw != null) {
      final p = int.tryParse(raw.toString().trim());
      if (p != null && p > 0) return p;
    }
    return null;
  }

  static String extractLabelPrintedAt(Map<String, dynamic> d) {
    for (final key in const ['label_printed_at', 'Label Printed At', 'printed_at']) {
      final raw = d[key];
      if (raw != null) {
        final clean = raw.toString().trim();
        if (clean.isNotEmpty) return clean;
      }
    }
    return '';
  }

  static String buildHaystack(Map<String, dynamic> d) {
    final itemNo = extractRetailerItemNo(d);
    final normItemNo = normalizeSearchToken(itemNo);
    final lblId = extractLabelId(d);
    final boxNum = extractBoxNumber(d);
    final parts = [
      d['Year'],
      d['Mint Mark'],
      d['Denomination'],
      d['Program/Series'],
      d['Description'],
      d['Condition'],
      d['Cost'],
      d['Cert #'],
      d['Certification #'],
      d['Personal Notes'],
      d['Storage Location'],
      d['container_code'],
      if (lblId.isNotEmpty) lblId,
      if (boxNum != null) 'box $boxNum',
      d['Country'],
      d['Title'],
      if (itemNo.isNotEmpty) itemNo,
      if (normItemNo.isNotEmpty && normItemNo != itemNo.toLowerCase()) normItemNo,
      d['Retailer Invoice #'],
      d['retailer_invoice_num'],
      d['Retailer/Website'],
      d['retailer_website'],
    ];
    return parts
        .where((e) => e != null && e.toString().trim().isNotEmpty)
        .map((e) => e.toString().toLowerCase().trim())
        .join(' ');
  }

  static String _buildTitle(String collection, Map<String, dynamic> d) {
    if (collection == 'currency') {
      final yr = (d['Year'] ?? '').toString().trim();
      final denom = (d['Denomination'] ?? '').toString().trim();
      final desc = (d['Description'] ?? '').toString().trim();
      final pieces = [
        if (yr.isNotEmpty) yr,
        if (desc.isNotEmpty) desc else if (denom.isNotEmpty) denom,
      ];
      if (pieces.isNotEmpty) return pieces.join(' ');
    }
    if (collection == 'world_items') {
      final country = (d['Country'] ?? '').toString().trim();
      final yr = (d['Year'] ?? '').toString().trim();
      final desc = (d['Description'] ?? d['Title'] ?? d['Denomination'] ?? '').toString().trim();
      final pieces = [if (yr.isNotEmpty) yr, if (country.isNotEmpty) country, if (desc.isNotEmpty) desc];
      if (pieces.isNotEmpty) return pieces.join(' ');
    }
    final yr = (d['Year'] ?? '').toString().trim();
    final mint = (d['Mint Mark'] ?? '').toString().trim();
    final series = (d['Program/Series'] ?? '').toString().trim();
    final denom = (d['Denomination'] ?? '').toString().trim();
    final desc = (d['Description'] ?? '').toString().trim();
    final ym = (yr.isNotEmpty && mint.isNotEmpty) ? '$yr-$mint' : yr;
    final core = series.isNotEmpty
        ? series
        : (desc.isNotEmpty ? desc : denom);
    final list = [
      if (ym.isNotEmpty) ym,
      if (core.isNotEmpty) core,
      if (series.isNotEmpty && denom.isNotEmpty && !series.toLowerCase().contains(denom.toLowerCase())) denom,
    ];
    return list.isEmpty ? 'Untitled Item' : list.join(' ');
  }

  factory InventoryItemRecord.fromMap({
    required String collection,
    required String id,
    required Map<String, dynamic> data,
  }) {
    final qty = parseQuantity(data['Quantity'] ?? data['quantity']);
    final transferPending =
        (data['transferStatus'] ?? '').toString().toLowerCase().trim() == 'pending';
    final readOnly = isSoldItem(data) || transferPending;
    final voided = isVoidedItem(data);
    final inv = data['inventoried'] == true;
    final invQty = int.tryParse((data['inventoried_qty'] ?? 0).toString()) ?? (inv ? qty : 0);
    final rawAllocs = data['container_allocations'];
    final allocs = <ContainerAllocation>[];
    if (rawAllocs is List) {
      for (final a in rawAllocs) {
        if (a is Map) {
          allocs.add(ContainerAllocation.fromMap(Map<String, dynamic>.from(a)));
        }
      }
    }

    final cond = (data['Condition'] ?? '').toString().trim();
    final itemNo = extractRetailerItemNo(data);
    final cert = (data['Cert #'] ?? data['Certification #'] ?? '').toString().trim();
    final loc = (data['Storage Location'] ?? '').toString().trim();
    final lblId = extractLabelId(data);
    final boxNum = extractBoxNumber(data);
    final lblPrinted = extractLabelPrintedAt(data);
    final subParts = [
      collection == 'currency'
          ? 'Currency'
          : (collection == 'world_items' ? 'World' : 'Coin'),
      if (lblId.isNotEmpty) 'Label $lblId',
      if (itemNo.isNotEmpty) 'Item #$itemNo',
      if (cond.isNotEmpty) cond,
      if (cert.isNotEmpty) 'Cert #$cert',
      if (qty > 1) 'Qty $qty',
      if (loc.isNotEmpty) loc,
    ];

    final builtHaystack = buildHaystack(data);

    return InventoryItemRecord(
      collection: collection,
      id: id,
      data: data,
      title: _buildTitle(collection, data),
      subtitle: subParts.join(' · '),
      haystack: builtHaystack,
      normHaystack: normalizeSearchToken(builtHaystack),
      quantity: qty,
      inventoried: inv,
      inventoriedQty: invQty,
      containerId: data['container_id']?.toString(),
      containerCode: data['container_code']?.toString(),
      storageLocation: loc,
      isReadOnly: readOnly,
      isVoided: voided,
      needsValuation: data['needs_valuation'] == true,
      needsPhoto: data['needs_photo'] == true,
      addedViaInventory: data['added_via_inventory'] == true,
      labelId: lblId.isEmpty ? null : lblId,
      boxNumber: boxNum,
      labelPrintedAt: lblPrinted.isEmpty ? null : lblPrinted,
      allocations: allocs,
    );
  }
}
