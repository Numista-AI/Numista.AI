import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../utils/collection_valuation_label.dart';
import '../utils/mint_helpers.dart';
import '../utils/text_sanitizer.dart';

DateTime? _readAddedDate(dynamic raw) {
  if (raw is Timestamp) return raw.toDate();
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw);
  return null;
}

class CoinModel {
  final String id;
  final String year;
  final String mint;
  final String mintMark;
  final String denomination;
  final String programSeries;
  final String themeSubject;
  final String variety;
  final String condition;
  final String strikeType;
  final String holderType;
  final String gradingService;
  final String certificationNumber;
  final String metalContent;
  final String quantity;
  final String purchaseCost;
  final String purchaseDate;
  final String retailer;
  final String retailerItemNo;
  final String retailerInvoiceNo;
  final String sku;
  final String mintProductId;
  final String storageLocation;
  final String personalNotes;
  final String personalRef;
  final String originalDescription;
  final String country;
  
  // Set details
  final bool isSet;
  final String? setId;
  final List<dynamic>? setContents;
  // Nested set membership (for individual coins that belong to a parent set)
  final String? parentSetId;       // doc ID of the parent SET record
  final String? memberOf;          // sub-group label, e.g. "Philadelphia Mint"
  final bool inOriginalPackaging;  // true = coins kept in original US Mint packaging
  
  /// Owner photos attached to a set (estate/provenance).
  /// Each entry: {id, url, storage_path, original_storage_path, caption, uploaded_at, uploaded_by}
  final List<Map<String, dynamic>> ownerPhotos;
  
  // Internal tracking
  final String aiEstimatedValue;
  final String meltValue;
  final String imageUrlObverse;
  final String imageUrlReverse;
  final DateTime? timestamp;

  // Greysheet Integration
  final String greysheetGsid;
  final double greysheetBid;
  final double greysheetAsk;
  final double cpgRetail;
  final double pcgsValue;
  final double ngcValue;
  final double blueBookValue;
  final DateTime? priceLastUpdated;
  final bool hasCac;

  // Image QC / Verification status
  final String imageVerificationStatus; // 'unverified', 'grok_verified', 'human_verified', 'flagged'
  final String imageVerificationReason;

  // Scan origin (Binder Scan coins only)
  final String source;        // e.g. 'Binder Scan', 'Manual Entry'
  final String sourceFile;    // scan_uuid — raw scan identifier
  final String binderDocId;   // Firestore binder_scans doc ID

  // Paper Trail (Bulk Import / PDF Invoice)
  final String receiptId;       // links to receipts/{user}/{receiptId} Firestore doc
  final String receiptGcsPath;  // GCS path of original invoice PDF
  final String importSessionId; // import session that created this coin record
  final String importBatch;     // import_batch tag (e.g. 'lincoln_missing_2026-06-20')
  final double allocatedFees;   // order/shipping fee allocated to this coin/order line
  final int allocatedFeeCents;
  final List<int> allocatedFeePerUnitCents;
  final String allocatedFeeScope;

  // Lateral Transfer & Passport Ledger fields
  final List<dynamic> provenanceLedger;
  final String transferStatus; // 'none', 'pending', 'transferred', 'claimed', 'sold'
  /// R3: status == 'sold' (the Sold marker; never changes while Sold). Read-only, never written back.
  final bool isSold;
  /// Free-tier overflow lock set by the server (locked_pending_upgrade). Read-only, never written back.
  final bool isLocked;
  final String transferId;

  // SD Card + Physical Numbered Lot Card linkage (additive, empty by default)
  final String lotNumber;
  final String lotSubItem;
  final String lotItemId;
  final String sdBatchId;
  final String lotStorageTag;
  final List<String> sourceFilenames;
  final List<String> needsPhysicalVerification;

  CoinModel({
    required this.id,
    this.year = '',
    this.mint = '',
    this.mintMark = '',
    this.denomination = '',
    this.programSeries = '',
    this.themeSubject = '',
    this.variety = '',
    this.condition = 'Ungraded',
    this.strikeType = '',
    this.holderType = '',
    this.gradingService = '',
    this.certificationNumber = '',
    this.metalContent = '',
    this.quantity = '1',
    this.purchaseCost = '\$0.00',
    this.purchaseDate = '',
    this.retailer = '',
    this.retailerItemNo = '',
    this.retailerInvoiceNo = '',
    this.sku = '',
    this.mintProductId = '',
    this.storageLocation = '',
    this.personalNotes = '',
    this.personalRef = '',
    this.originalDescription = '',
    this.aiEstimatedValue = 'Pending',
    this.meltValue = 'N/A',
    this.imageUrlObverse = '',
    this.imageUrlReverse = '',
    this.country = 'USA',
    this.timestamp,
    this.isSet = false,
    this.setId,
    this.setContents,
    this.parentSetId,
    this.memberOf,
    this.inOriginalPackaging = false,
    this.ownerPhotos = const [],
    this.source = '',
    this.sourceFile = '',
    this.binderDocId = '',
    this.receiptId = '',
    this.receiptGcsPath = '',
    this.importSessionId = '',
    this.importBatch = '',
    this.allocatedFees = 0.0,
    this.allocatedFeeCents = 0,
    this.allocatedFeePerUnitCents = const [],
    this.allocatedFeeScope = '',
    this.imageVerificationStatus = 'unverified',
    this.imageVerificationReason = '',
    this.greysheetGsid = '',
    this.greysheetBid = 0.0,
    this.greysheetAsk = 0.0,
    this.cpgRetail = 0.0,
    this.pcgsValue = 0.0,
    this.ngcValue = 0.0,
    this.blueBookValue = 0.0,
    this.priceLastUpdated,
    this.hasCac = false,
    this.provenanceLedger = const [],
    this.transferStatus = 'none',
    this.isSold = false,
    this.isLocked = false,
    this.transferId = '',
    this.lotNumber = '',
    this.lotSubItem = '',
    this.lotItemId = '',
    this.sdBatchId = '',
    this.lotStorageTag = '',
    this.sourceFilenames = const [],
    this.needsPhysicalVerification = const [],
  });

  factory CoinModel.fromFirestore(DocumentSnapshot doc) {
    return CoinModel.fromMap(doc.data() as Map<String, dynamic>, doc.id);
  }

  /// Splits a combined Year+MintMark string.
  /// e.g. "2006D" → (year: '2006', mint: 'D')
  /// e.g. "1776-1976S" → (year: '1776-1976', mint: 'S')
  /// Returns original values unchanged if already separated or no suffix.
  static (String year, String mint) _splitYearMint(String rawYear, String rawMint) {
    if (rawMint.isNotEmpty) return (rawYear, rawMint); // already split
    final trimmed = rawYear.trim();
    // Matches 4-digit year (with optional bicentennial suffix) + single uppercase letter
    final re = RegExp(r'^(\d{4}(?:-\d{4})?)\s*([A-WY-Z])$', caseSensitive: false);
    final m = re.firstMatch(trimmed);
    if (m != null) return (m.group(1)!, m.group(2)!.toUpperCase());
    return (trimmed, rawMint);
  }

  static double _parseDouble(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    if (val is String) {
      final s = val.replaceAll(RegExp(r'[^\d.]'), '');
      return double.tryParse(s) ?? 0.0;
    }
    return 0.0;
  }

  static int _parseInt(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.round();
    if (val is String) {
      return int.tryParse(val.trim()) ?? double.tryParse(val.trim())?.round() ?? 0;
    }
    return 0;
  }

  static List<int> _parseIntList(dynamic val) {
    if (val is! List) return const [];
    final out = <int>[];
    for (final item in val) {
      if (item is int) {
        out.add(item);
      } else if (item is num) {
        out.add(item.round());
      } else if (item != null) {
        final parsed = int.tryParse(item.toString().trim());
        if (parsed != null) out.add(parsed);
      }
    }
    return List.unmodifiable(out);
  }

  /// Formats numeric or raw cost strings consistently as "$X.XX", preserving "UKN".
  static String formatDollarString(String raw) {
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'ukn' || lower == 'unknown') return 'UKN';
    if (trimmed.isEmpty) return r'$0.00';
    final cleaned = trimmed.replaceAll(RegExp(r'[\$,\s]'), '');
    final parsed = double.tryParse(cleaned);
    if (parsed != null) {
      if (parsed <= 0) return r'$0.00';
      return '\$${parsed.toStringAsFixed(2)}';
    }
    return trimmed;
  }

  int get effectiveQuantity {
    final q = int.tryParse(quantity.trim()) ?? 1;
    return q < 1 ? 1 : q;
  }

  double get unitCostNumeric {
    final trimmed = purchaseCost.trim();
    final lower = trimmed.toLowerCase();
    if (trimmed.isEmpty || lower == 'ukn' || lower == 'unknown') return 0.0;
    return _parseDouble(trimmed);
  }

  double get effectivePerUnitFee {
    if (allocatedFeePerUnitCents.isNotEmpty) {
      return allocatedFeePerUnitCents.first / 100.0;
    }
    if (allocatedFees > 0) {
      return ((allocatedFees * 100.0 / effectiveQuantity).round()) / 100.0;
    }
    return 0.0;
  }

  double get feeInclusiveUnitCost => unitCostNumeric + effectivePerUnitFee;

  double get totalLandedOrderCost => (unitCostNumeric * effectiveQuantity) + allocatedFees;

  String get formattedOrderFeeDetail {
    if (allocatedFees <= 0) return '';
    if (effectiveQuantity > 1) {
      return '\$${allocatedFees.toStringAsFixed(2)} order fee (\$${effectivePerUnitFee.toStringAsFixed(2)}/ea)';
    }
    return '\$${allocatedFees.toStringAsFixed(2)} order fee';
  }

  factory CoinModel.fromMap(Map<String, dynamic> data, String id) {
    // Split combined Year+Mint before assigning (e.g. "2006D" → year='2006' mintMark='D')
    final (year, mintMark) = _splitYearMint(
      data['Year']?.toString().trim() ?? data['year']?.toString().trim() ?? '',
      MintHelpers.readMintMark(data),
    );
    final mint = MintHelpers.readMintFacility(data);
    final parsedAllocatedFees = _parseDouble(
      data['allocated_fees'] ?? data['shipping_fee'] ?? data['Allocated Fees'],
    );
    final parsedAllocatedFeeCents = data['allocated_fee_cents'] != null
        ? _parseInt(data['allocated_fee_cents'])
        : (parsedAllocatedFees * 100.0).round();
    final parsedAllocatedFeePerUnitCents =
        _parseIntList(data['allocated_fee_per_unit_cents']);
    return CoinModel(
      id: id,
      year: year,
      mint: mint,
      mintMark: mintMark,
      denomination: TextSanitizer.fixMojibake(data['Denomination']?.toString() ?? data['denomination']?.toString() ?? ''),
      programSeries: TextSanitizer.fixMojibake(data['Program/Series']?.toString() ?? data['programSeries']?.toString() ?? data['ProgramSeries']?.toString() ?? ''),
      themeSubject: TextSanitizer.fixMojibake(data['Theme/Subject']?.toString() ?? data['themeSubject']?.toString() ?? ''),
      variety: TextSanitizer.fixMojibake(data['Variety']?.toString() ?? data['variety']?.toString() ?? ''),
      condition: data['Condition']?.toString() ?? data['condition']?.toString() ?? 'Ungraded',
      strikeType: data['Strike Type']?.toString() ?? data['strikeType']?.toString() ?? '',
      holderType: data['Holder Type']?.toString() ?? data['holderType']?.toString() ?? '',
      gradingService: data['Grading Service']?.toString() ??
          data['gradingService']?.toString() ??
          data['grading_service']?.toString() ??
          data['grader']?.toString() ??
          '',
      certificationNumber: data['Certification Number']?.toString() ??
          data['certificationNumber']?.toString() ??
          data['cert_number']?.toString() ??
          data['Cert #']?.toString() ??
          data['certNo']?.toString() ??
          '',
      metalContent: data['Metal Content']?.toString() ?? data['metalContent']?.toString() ?? '',
      quantity: data['Quantity']?.toString() ?? data['quantity']?.toString() ?? '1',
      purchaseCost: data['Cost']?.toString() ?? data['Purchase Cost']?.toString() ?? data['purchaseCost']?.toString() ?? '\$0.00',
      purchaseDate: data['Purchase Date']?.toString() ?? data['purchaseDate']?.toString() ?? '',
      retailer: data['Retailer/Website']?.toString() ?? data['retailer_website']?.toString() ?? data['retailer']?.toString() ?? '',
      retailerItemNo: data['Retailer Item No.']?.toString() ?? data['retailer_item_num']?.toString() ?? data['item_number']?.toString() ?? data['retailerItemNo']?.toString() ?? '',
      retailerInvoiceNo: data['Retailer Invoice #']?.toString() ?? data['retailer_invoice_num']?.toString() ?? data['invoice_number']?.toString() ?? data['retailerInvoiceNo']?.toString() ?? '',
      sku: data['sku']?.toString() ?? '',
      mintProductId: data['mint_product_id']?.toString() ?? '',
      storageLocation: data['Storage Location']?.toString() ?? data['storageLocation']?.toString() ?? '',
      personalNotes: resolvePersonalNotes(data),
      personalRef: data['Personal Reference #']?.toString() ?? data['personalRef']?.toString() ?? '',
      originalDescription: TextSanitizer.fixMojibake(data['Original Description from source']?.toString() ?? data['originalDescription']?.toString() ?? ''),
      aiEstimatedValue: CollectionValuationLabel.firstValidAiRaw(data) ?? '',
      meltValue: data['Melt Value']?.toString() ?? data['meltValue']?.toString() ?? 'N/A',
      // TODO(remove after 2026-09-15 camelCase migration)
      imageUrlObverse: (data['image_url_obverse'] ?? data['imageUrlObverse'] ?? data['imageUrl'] ?? '').toString(),
      imageUrlReverse: (data['image_url_reverse'] ?? data['imageUrlReverse'] ?? '').toString(),
      country: data['Country']?.toString() ?? 'USA',
      timestamp: _readAddedDate(data['timestamp'] ?? data['Added'] ?? data['created_at']),
      source: data['source']?.toString() ?? '',
      sourceFile: data['source_file']?.toString() ?? data['scan_uuid']?.toString() ?? '',
      binderDocId: data['binder_doc_id']?.toString() ?? '',
      receiptId: data['receipt_id']?.toString() ?? '',
      receiptGcsPath: (data['paper_trail'] as Map<String, dynamic>?)?['gcs_path']?.toString() ?? '',
      importSessionId: data['import_session_id']?.toString() ?? '',
      importBatch: data['import_batch']?.toString() ?? '',
      allocatedFees: parsedAllocatedFees,
      allocatedFeeCents: parsedAllocatedFeeCents,
      allocatedFeePerUnitCents: parsedAllocatedFeePerUnitCents,
      allocatedFeeScope: data['allocated_fee_scope']?.toString() ?? '',
      imageVerificationStatus: data['image_verification_status']?.toString() ?? 'unverified',
      imageVerificationReason: data['image_verification_reason']?.toString() ?? '',
      greysheetGsid: data['greysheetGsid']?.toString() ?? data['greysheet_gsid']?.toString() ?? '',
      greysheetBid: _parseDouble(data['greysheet_bid'] ?? data['greysheetBid']),
      greysheetAsk: _parseDouble(data['greysheet_ask'] ?? data['greysheetAsk']),
      cpgRetail: _parseDouble(data['cpg_retail'] ?? data['cpgRetail']),
      pcgsValue: _parseDouble(data['pcgs_value'] ?? data['pcgsVal']),
      ngcValue: _parseDouble(data['ngc_value'] ?? data['ngcVal']),
      blueBookValue: _parseDouble(data['blue_book_value'] ?? data['blueBookVal']),
      priceLastUpdated: data['priceLastUpdated'] is Timestamp 
          ? (data['priceLastUpdated'] as Timestamp).toDate() 
          : null,
      hasCac: (data['cac_premium_flag'] as bool?) ?? (data['hasCac'] as bool?) ?? false,
      isSet: (data['is_set'] == true) || (data['item_type'] == 'set') || (data['Denomination'] == 'Set'),
      setId: data['set_id']?.toString(),
      setContents: data['set_contents'] as List<dynamic>?,
      parentSetId: data['parent_set_id']?.toString(),
      memberOf: data['member_of']?.toString(),
      inOriginalPackaging: data['in_original_packaging'] as bool? ?? false,
      ownerPhotos: (data['owner_photos'] as List<dynamic>?)
          ?.map((e) => Map<String, dynamic>.from(e as Map))
          .toList() ?? [],
      provenanceLedger: data['provenanceLedger'] as List<dynamic>? ?? [],
      transferStatus: data['transferStatus']?.toString() ?? data['transfer_status']?.toString() ?? 'none',
      isSold: data['status']?.toString() == 'sold',
      isLocked: data['locked_pending_upgrade'] == true,
      transferId: data['transferId']?.toString() ?? data['transfer_id']?.toString() ?? '',
      lotNumber: data['lot_number']?.toString() ?? '',
      lotSubItem: data['lot_sub_item']?.toString() ?? '',
      lotItemId: data['lot_item_id']?.toString() ?? '',
      sdBatchId: data['sd_batch_id']?.toString() ?? '',
      lotStorageTag: data['lot_storage_tag']?.toString() ?? '',
      sourceFilenames: (data['source_filenames'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList() ??
          const [],
      needsPhysicalVerification:
          (data['needs_physical_verification'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .where((s) => s.isNotEmpty)
                  .toList() ??
              const [],
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'Year': year,
      'mint': mint,
      'mint_mark': mintMark,
      'Mint Mark': mintMark, // transitional dual-write; removed in Phase 7
      'Denomination': denomination,
      'Program/Series': programSeries,
      'Theme/Subject': themeSubject,
      'Variety': variety,
      'Condition': condition,
      'Strike Type': strikeType,
      'Holder Type': holderType,
      'Grading Service': gradingService,
      'Certification Number': certificationNumber,
      'Metal Content': metalContent,
      'Quantity': quantity,
      'Purchase Cost': purchaseCost,
      'allocated_fees': allocatedFees,
      'allocated_fee_cents': allocatedFeeCents,
      'allocated_fee_per_unit_cents': allocatedFeePerUnitCents,
      'allocated_fee_scope': allocatedFeeScope,
      'Purchase Date': purchaseDate,
      'Retailer/Website': retailer,
      'Retailer Item No.': retailerItemNo,
      'Retailer Invoice #': retailerInvoiceNo,
      'Storage Location': storageLocation,
      'Personal Notes I': personalNotes,
      'Personal Reference #': personalRef,
      'Original Description from source': originalDescription,
      'AI Estimated Value': aiEstimatedValue,
      'Melt Value': meltValue,
      'image_url_obverse': imageUrlObverse,
      'image_url_reverse': imageUrlReverse,
      'image_verification_status': imageVerificationStatus,
      'image_verification_reason': imageVerificationReason,
      'greysheetGsid': greysheetGsid,
      'greysheetBid': greysheetBid,
      'greysheetAsk': greysheetAsk,
      'cpgRetail': cpgRetail,
      'priceLastUpdated': priceLastUpdated != null ? Timestamp.fromDate(priceLastUpdated!) : null,
      'hasCac': hasCac,
      'is_set': isSet,
      'set_id': setId,
      'set_contents': setContents,
      'parent_set_id': parentSetId,
      'member_of': memberOf,
      'in_original_packaging': inOriginalPackaging,
      'owner_photos': ownerPhotos,
      'provenanceLedger': provenanceLedger,
      'transferStatus': transferStatus,
      'transferId': transferId,
      'Country': country,
      'timestamp': timestamp ?? FieldValue.serverTimestamp(),
      if (lotNumber.isNotEmpty) 'lot_number': lotNumber,
      if (lotSubItem.isNotEmpty) 'lot_sub_item': lotSubItem,
      if (lotItemId.isNotEmpty) 'lot_item_id': lotItemId,
      if (sdBatchId.isNotEmpty) 'sd_batch_id': sdBatchId,
      if (lotStorageTag.isNotEmpty) 'lot_storage_tag': lotStorageTag,
      if (sourceFilenames.isNotEmpty) 'source_filenames': sourceFilenames,
      if (needsPhysicalVerification.isNotEmpty)
        'needs_physical_verification': needsPhysicalVerification,
    };
  }

  /// Resolves the first non-empty trimmed personal note across legacy and current field names.
  @visibleForTesting
  static String resolvePersonalNotes(Map<String, dynamic> data) {
    const keys = [
      'Personal Notes I',
      'Personal Notes',
      'personalNotes',
      'Notes',
      'notes',
    ];
    for (final key in keys) {
      final raw = data[key];
      if (raw == null) continue;
      final cleaned = TextSanitizer.fixMojibake(raw.toString()).trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return '';
  }

  /// Returns canonical short grader label ('NGC', 'PCGS', 'ANACS', 'CACG', 'CAC'),
  /// or null if uncertified / no certification number.
  static String? resolveVerificationServiceLabel({
    required String certificationNumber,
    String gradingService = '',
    String holderType = '',
    bool hasCac = false,
  }) {
    final rawCert = certificationNumber.trim();
    if (rawCert.isEmpty) return null;

    final svc =
        (gradingService.isNotEmpty ? gradingService : holderType).trim().toUpperCase();
    final holder = holderType.trim().toUpperCase();

    if (svc.contains('NGC') || holder.contains('NGC')) return 'NGC';
    if (svc.contains('PCGS') || holder.contains('PCGS')) return 'PCGS';
    if (svc.contains('ANACS') || holder.contains('ANACS')) return 'ANACS';
    if (svc.contains('CACG') || holder.contains('CACG')) return 'CACG';
    if (svc.contains('CAC') || holder.contains('CAC') || hasCac) return 'CAC';

    // Auto-detect NGC hyphenated cert format (e.g. 8321797-003) if service omitted
    if (RegExp(r'^\d{6,8}-\d{2,3}$').hasMatch(rawCert)) return 'NGC';
    if (RegExp(r'^\d{7,9}$').hasMatch(rawCert)) return 'PCGS';
    return null;
  }

  /// Builds the direct official verification URL for slabbed coins,
  /// preserving NGC hyphens and appending the numeric grade when available.
  static String? buildVerificationUrl({
    required String certificationNumber,
    String gradingService = '',
    String holderType = '',
    String condition = '',
    bool hasCac = false,
  }) {
    final label = resolveVerificationServiceLabel(
      certificationNumber: certificationNumber,
      gradingService: gradingService,
      holderType: holderType,
      hasCac: hasCac,
    );
    if (label == null) return null;

    final rawCert = certificationNumber.trim();
    switch (label) {
      case 'NGC':
        // Preserve NGC submission-line hyphen (e.g. '8321797-003')
        final ngcCert = rawCert
            .replaceAll(RegExp(r'[^0-9\-]'), '')
            .replaceAll(RegExp(r'^-+|-+$'), '');
        if (ngcCert.isEmpty) return null;
        // Extract numeric Sheldon grade (1-70) from e.g. 'PF 67', 'MS65', 'PF 70 ULTRA CAMEO'
        final gradeMatch =
            RegExp(r'(?:^|\D)([1-9]|[1-6][0-9]|70)(?:\D|$)').firstMatch(condition);
        if (gradeMatch != null) {
          return 'https://www.ngccoin.com/certlookup/$ngcCert/${gradeMatch.group(1)}/';
        }
        return 'https://www.ngccoin.com/certlookup/$ngcCert/';
      case 'PCGS':
        // Handle barcode slash format '986403.70/53652580' -> '53652580'
        final afterSlash =
            rawCert.contains('/') ? rawCert.split('/').last : rawCert;
        final pcgsCert = afterSlash.replaceAll(RegExp(r'\D'), '');
        return pcgsCert.isNotEmpty ? 'https://www.pcgs.com/cert/$pcgsCert' : null;
      case 'ANACS':
        final anacsCert = rawCert.replaceAll(RegExp(r'\D'), '');
        return anacsCert.isNotEmpty
            ? 'https://www.anacs.com/Verify/CertVerification.aspx?Cert=$anacsCert'
            : null;
      case 'CACG':
        final afterSlash =
            rawCert.contains('/') ? rawCert.split('/').last : rawCert;
        final cacgCert = afterSlash.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
        return cacgCert.isNotEmpty
            ? 'https://www.cacgrading.com/cert-verify/$cacgCert'
            : null;
      case 'CAC':
        return 'https://www.caccoin.com/cert-lookup/';
      default:
        return null;
    }
  }

  String? getVerificationServiceLabel() => resolveVerificationServiceLabel(
        certificationNumber: certificationNumber,
        gradingService: gradingService,
        holderType: holderType,
        hasCac: hasCac,
      );

  /// Returns the direct official verification URL for slabbed coins,
  /// or null if uncertified, raw, or missing cert number.
  /// Supports PCGS, NGC, ANACS, CAC (Sticker), and CACG (Slab).
  String? getVerificationUrl() => buildVerificationUrl(
        certificationNumber: certificationNumber,
        gradingService: gradingService,
        holderType: holderType,
        condition: condition,
        hasCac: hasCac,
      );
}

