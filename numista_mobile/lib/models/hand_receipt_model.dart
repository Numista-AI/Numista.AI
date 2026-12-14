import 'dart:typed_data';

class HandReceiptThumbnailPair {
  final Uint8List? obvBytes;
  final Uint8List? revBytes;

  const HandReceiptThumbnailPair({
    this.obvBytes,
    this.revBytes,
  });
}

class HandReceiptLineItem {
  final String itemKey;
  final String lotItemId;
  final int qty;
  final String year;
  final String mintDisplay;
  final String description;
  final String grader;
  final String certNumber;
  final String gradeDisplay;
  final String estValueText;
  final String lineNotes;
  final String category; // coin | currency | other
  final String obvRef;
  final String revRef;

  const HandReceiptLineItem({
    required this.itemKey,
    required this.lotItemId,
    this.qty = 1,
    this.year = '',
    this.mintDisplay = '',
    required this.description,
    this.grader = '',
    this.certNumber = '',
    this.gradeDisplay = '',
    this.estValueText = '',
    this.lineNotes = '',
    this.category = 'coin',
    this.obvRef = '',
    this.revRef = '',
  });

  String get formattedGradeAndCert {
    final g = gradeDisplay.trim();
    final gr = grader.trim();
    final cert = certNumber.trim();
    if (gr.isNotEmpty && cert.isNotEmpty) {
      return g.isNotEmpty ? '$gr $g #$cert' : '$gr #$cert';
    }
    if (cert.isNotEmpty) {
      return g.isNotEmpty ? '$g #$cert' : '#$cert';
    }
    return g.isNotEmpty ? g : 'Raw / Ungraded';
  }

  Map<String, dynamic> toMap() => {
        'item_key': itemKey,
        'lot_item_id': lotItemId,
        'qty': qty,
        'year': year,
        'mint_display': mintDisplay,
        'description': description,
        'grader': grader,
        'cert_number': certNumber,
        'grade_display': gradeDisplay,
        'est_value_text': estValueText,
        'line_notes': lineNotes,
        'category': category,
        'obv_ref': obvRef,
        'rev_ref': revRef,
      };

  factory HandReceiptLineItem.fromMap(Map<String, dynamic> m) {
    return HandReceiptLineItem(
      itemKey: (m['item_key'] ?? '').toString(),
      lotItemId: (m['lot_item_id'] ?? '').toString(),
      qty: int.tryParse((m['qty'] ?? '1').toString()) ?? 1,
      year: (m['year'] ?? '').toString(),
      mintDisplay: (m['mint_display'] ?? '').toString(),
      description: (m['description'] ?? '').toString(),
      grader: (m['grader'] ?? '').toString(),
      certNumber: (m['cert_number'] ?? '').toString(),
      gradeDisplay: (m['grade_display'] ?? '').toString(),
      estValueText: (m['est_value_text'] ?? '').toString(),
      lineNotes: (m['line_notes'] ?? '').toString(),
      category: (m['category'] ?? 'coin').toString(),
      obvRef: (m['obv_ref'] ?? '').toString(),
      revRef: (m['rev_ref'] ?? '').toString(),
    );
  }
}

class HandReceiptDeltaEntry {
  final String changeType; // ADDED | REMOVED | MODIFIED
  final String itemKey;
  final String lotItemId;
  final String summaryText;
  final String detailText;

  const HandReceiptDeltaEntry({
    required this.changeType,
    required this.itemKey,
    required this.lotItemId,
    required this.summaryText,
    this.detailText = '',
  });

  Map<String, dynamic> toMap() => {
        'change_type': changeType,
        'item_key': itemKey,
        'lot_item_id': lotItemId,
        'summary_text': summaryText,
        'detail_text': detailText,
      };

  factory HandReceiptDeltaEntry.fromMap(Map<String, dynamic> m) =>
      HandReceiptDeltaEntry(
        changeType: (m['change_type'] ?? '').toString(),
        itemKey: (m['item_key'] ?? '').toString(),
        lotItemId: (m['lot_item_id'] ?? '').toString(),
        summaryText: (m['summary_text'] ?? '').toString(),
        detailText: (m['detail_text'] ?? '').toString(),
      );
}

class HandReceiptDelta {
  final List<HandReceiptDeltaEntry> added;
  final List<HandReceiptDeltaEntry> removed;
  final List<HandReceiptDeltaEntry> modified;
  final int unchangedCount;

  const HandReceiptDelta({
    this.added = const [],
    this.removed = const [],
    this.modified = const [],
    this.unchangedCount = 0,
  });

  bool get isInspectionOnly =>
      added.isEmpty && removed.isEmpty && modified.isEmpty;

  Map<String, dynamic> toMap() => {
        'added': added.map((e) => e.toMap()).toList(),
        'removed': removed.map((e) => e.toMap()).toList(),
        'modified': modified.map((e) => e.toMap()).toList(),
        'unchanged_count': unchangedCount,
      };

  factory HandReceiptDelta.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const HandReceiptDelta();
    List<HandReceiptDeltaEntry> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => HandReceiptDeltaEntry.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    }

    return HandReceiptDelta(
      added: parseList(m['added']),
      removed: parseList(m['removed']),
      modified: parseList(m['modified']),
      unchangedCount: int.tryParse((m['unchanged_count'] ?? '0').toString()) ?? 0,
    );
  }
}

class HandReceiptRecord {
  final String receiptId;
  final String receiptNumber;
  final int revision;
  final String receiptType; // initial | reverification
  final String containerId;
  final String containerCode;
  final String sdBatchId;
  final String lotHeader;
  final String sealSerial;
  final String priorSealSerial;
  final String priorReceiptId;
  final String storageLocation;
  final String mmYy;
  final String preparedBy;
  final String verifiedBy;
  final bool includeValues;
  final List<HandReceiptLineItem> itemsSnapshot;
  final HandReceiptDelta? deltaSummary;
  final String createdAtIso;

  const HandReceiptRecord({
    required this.receiptId,
    required this.receiptNumber,
    required this.revision,
    required this.receiptType,
    this.containerId = '',
    this.containerCode = '',
    this.sdBatchId = '',
    this.lotHeader = '',
    this.sealSerial = '',
    this.priorSealSerial = '',
    this.priorReceiptId = '',
    this.storageLocation = '',
    this.mmYy = '',
    this.preparedBy = '',
    this.verifiedBy = '',
    this.includeValues = false,
    required this.itemsSnapshot,
    this.deltaSummary,
    required this.createdAtIso,
  });

  String get qrPayload {
    final code = containerCode.trim();
    if (code.isNotEmpty) return 'AJBOX:$code';
    final cid = containerId.trim();
    if (cid.isNotEmpty) return 'AJBOX:$cid';
    final bid = sdBatchId.trim();
    return 'AJBATCH:${bid.isEmpty ? "pending" : bid}';
  }

  Map<String, dynamic> toMap() => {
        'receipt_id': receiptId,
        'receipt_number': receiptNumber,
        'revision': revision,
        'receipt_type': receiptType,
        'container_id': containerId,
        'container_code': containerCode,
        'sd_batch_id': sdBatchId,
        'lot_header': lotHeader,
        'seal_serial': sealSerial,
        'prior_seal_serial': priorSealSerial,
        'prior_receipt_id': priorReceiptId,
        'storage_location': storageLocation,
        'mm_yy': mmYy,
        'prepared_by': preparedBy,
        'verified_by': verifiedBy,
        'include_values': includeValues,
        'items_snapshot': itemsSnapshot.map((e) => e.toMap()).toList(),
        'delta_summary': deltaSummary?.toMap(),
        'created_at_iso': createdAtIso,
      };

  factory HandReceiptRecord.fromMap(Map<String, dynamic> m, {String? id}) {
    final rawItems = m['items_snapshot'];
    final parsedItems = <HandReceiptLineItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          parsedItems.add(HandReceiptLineItem.fromMap(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return HandReceiptRecord(
      receiptId: (m['receipt_id'] ?? id ?? '').toString(),
      receiptNumber: (m['receipt_number'] ?? '').toString(),
      revision: int.tryParse((m['revision'] ?? '1').toString()) ?? 1,
      receiptType: (m['receipt_type'] ?? 'initial').toString(),
      containerId: (m['container_id'] ?? '').toString(),
      containerCode: (m['container_code'] ?? '').toString(),
      sdBatchId: (m['sd_batch_id'] ?? '').toString(),
      lotHeader: (m['lot_header'] ?? '').toString(),
      sealSerial: (m['seal_serial'] ?? '').toString(),
      priorSealSerial: (m['prior_seal_serial'] ?? '').toString(),
      priorReceiptId: (m['prior_receipt_id'] ?? '').toString(),
      storageLocation: (m['storage_location'] ?? '').toString(),
      mmYy: (m['mm_yy'] ?? '').toString(),
      preparedBy: (m['prepared_by'] ?? '').toString(),
      verifiedBy: (m['verified_by'] ?? '').toString(),
      includeValues: m['include_values'] == true,
      itemsSnapshot: parsedItems,
      deltaSummary: m['delta_summary'] is Map
          ? HandReceiptDelta.fromMap(Map<String, dynamic>.from(m['delta_summary'] as Map))
          : null,
      createdAtIso: (m['created_at_iso'] ?? '').toString(),
    );
  }
}
