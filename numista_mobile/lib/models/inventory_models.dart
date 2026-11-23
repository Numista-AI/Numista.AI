/// Plan B Cyclic Inventory v1.2 — Frontend data models & Standing Rule D1 helper.
///
/// Plain-English 60+ terminology only (no military jargon on screen).
library;

/// Standing Rule D1: Founding Beta Lifetime & Estate access are automatically included.
/// Gates via bigger-wins helpers (`founding_beta`, `family_estate`, `is_lifetime_family_estate`,
/// `is_ai_qc_account`, `beta_tester`, `isBetaByDate`), NEVER `stripe_tier` alone.
bool hasCyclicInventoryAccess(
  Map<String, dynamic> userData, {
  bool isBetaByDate = false,
}) {
  if (isBetaByDate) return true;
  if (userData['is_lifetime_family_estate'] == true ||
      userData['is_ai_qc_account'] == true ||
      userData['beta_tester'] == true) {
    return true;
  }
  const allowed = {
    'pro',
    'numismatist',
    'dealer',
    'estate',
    'family_estate',
    'founding_beta',
    'sovereign',
    'power_user',
  };
  final candidates = <String>[
    (userData['stripe_tier'] ?? '').toString().trim().toLowerCase(),
    (userData['tier'] ?? '').toString().trim().toLowerCase(),
  ];
  return candidates.any(allowed.contains);
}

class DemoModeBlockedException implements Exception {
  final String message;
  const DemoModeBlockedException([
    this.message = 'Create a free account to start your own Collection Checkup schedule.',
  ]);
  @override
  String toString() => message;
}

class InventoryConfig {
  final bool enabled;
  final String scheduleType; // monthly_10 | quarterly_25 | both_hv_monthly_rest_quarterly
  final bool highValueEnabled;
  final double highValueThresholdUsd;
  final bool emailRemindersEnabled;
  final List<String> countedItemIds;
  final List<String> skippedItemIds;
  final List<String> highValueCountedThisPeriod;
  final DateTime? nextDueAt;
  final DateTime? snoozedUntil;

  const InventoryConfig({
    this.enabled = false,
    this.scheduleType = 'quarterly_25',
    this.highValueEnabled = true,
    this.highValueThresholdUsd = 500.0,
    this.emailRemindersEnabled = false,
    this.countedItemIds = const [],
    this.skippedItemIds = const [],
    this.highValueCountedThisPeriod = const [],
    this.nextDueAt,
    this.snoozedUntil,
  });

  String get scheduleLabel {
    switch (scheduleType) {
      case 'monthly_10':
        return 'Monthly Check (10%)';
      case 'both_hv_monthly_rest_quarterly':
        return 'High-Value Monthly + Rest Quarterly';
      case 'quarterly_25':
      default:
        return 'Quarterly Check (25%)';
    }
  }

  factory InventoryConfig.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(dynamic v) {
      if (v == null) return null;
      return DateTime.tryParse(v.toString());
    }

    return InventoryConfig(
      enabled: json['enabled'] == true,
      scheduleType: (json['schedule_type'] ?? 'quarterly_25').toString(),
      highValueEnabled: json['high_value_enabled'] != false,
      highValueThresholdUsd:
          (json['high_value_threshold_usd'] as num?)?.toDouble() ?? 500.0,
      emailRemindersEnabled: json['email_reminders_enabled'] == true,
      countedItemIds: List<String>.from(
        (json['counted_item_ids'] as List<dynamic>? ?? const []).map((e) => e.toString()),
      ),
      skippedItemIds: List<String>.from(
        (json['skipped_item_ids'] as List<dynamic>? ?? const []).map((e) => e.toString()),
      ),
      highValueCountedThisPeriod: List<String>.from(
        (json['high_value_counted_this_period'] as List<dynamic>? ?? const []).map((e) => e.toString()),
      ),
      nextDueAt: parseDt(json['next_due_at']),
      snoozedUntil: parseDt(json['snoozed_until']),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'schedule_type': scheduleType,
        'high_value_enabled': highValueEnabled,
        'high_value_threshold_usd': highValueThresholdUsd,
        'email_reminders_enabled': emailRemindersEnabled,
      };
}

class InventoryCycleGroup {
  final String groupKey;
  final String groupLabel;
  final String pickReason;
  final bool skipped;
  final String? skipReason;
  final bool isHighValueGroup;
  final bool carriedOver;
  final List<String> coinIds;

  const InventoryCycleGroup({
    required this.groupKey,
    required this.groupLabel,
    required this.pickReason,
    this.skipped = false,
    this.skipReason,
    this.isHighValueGroup = false,
    this.carriedOver = false,
    this.coinIds = const [],
  });

  factory InventoryCycleGroup.fromJson(Map<String, dynamic> json) {
    return InventoryCycleGroup(
      groupKey: (json['group_key'] ?? '').toString(),
      groupLabel: (json['group_label'] ?? '').toString(),
      pickReason: (json['pick_reason'] ?? '').toString(),
      skipped: json['skipped'] == true,
      skipReason: json['skip_reason']?.toString(),
      isHighValueGroup: json['is_high_value_group'] == true,
      carriedOver: json['carried_over'] == true,
      coinIds: List<String>.from(
        (json['coin_ids'] as List<dynamic>? ?? const []).map((e) => e.toString()),
      ),
    );
  }
}

class InventoryCyclePage {
  final int pageNumber;
  final int totalPages;
  final String qrToken;
  final List<String> coinIds;

  const InventoryCyclePage({
    required this.pageNumber,
    required this.totalPages,
    required this.qrToken,
    this.coinIds = const [],
  });

  factory InventoryCyclePage.fromJson(Map<String, dynamic> json) {
    return InventoryCyclePage(
      pageNumber: (json['page_number'] as num?)?.toInt() ?? 1,
      totalPages: (json['total_pages'] as num?)?.toInt() ?? 1,
      qrToken: (json['qr_token'] ?? '').toString(),
      coinIds: List<String>.from(
        (json['coin_ids'] as List<dynamic>? ?? const []).map((e) => e.toString()),
      ),
    );
  }
}

class InventoryCycleItem {
  final String coinId;
  final String groupKey;
  final String titleSnapshot;
  final String year;
  final String mintMark;
  final String denomination;
  final String programSeries;
  final String variety;
  final String condition;
  final String storageLocation;
  final String certNumber;
  final String imageUrlObverse;
  final bool isHighValue;
  final bool carriedOver;
  final String status; // pending | found | not_found | moved | skipped
  final bool conditionChanged;
  final String note;
  final double? scanConfidence;
  final bool needsConfirmation;
  final String? skipReason;

  const InventoryCycleItem({
    required this.coinId,
    required this.groupKey,
    required this.titleSnapshot,
    this.year = '',
    this.mintMark = '',
    this.denomination = '',
    this.programSeries = '',
    this.variety = '',
    this.condition = 'Ungraded',
    this.storageLocation = '',
    this.certNumber = '',
    this.imageUrlObverse = '',
    this.isHighValue = false,
    this.carriedOver = false,
    this.status = 'pending',
    this.conditionChanged = false,
    this.note = '',
    this.scanConfidence,
    this.needsConfirmation = false,
    this.skipReason,
  });

  factory InventoryCycleItem.fromJson(Map<String, dynamic> json) {
    return InventoryCycleItem(
      coinId: (json['coin_id'] ?? '').toString(),
      groupKey: (json['group_key'] ?? '').toString(),
      titleSnapshot: (json['title_snapshot'] ?? '').toString(),
      year: (json['year'] ?? '').toString(),
      mintMark: (json['mint_mark'] ?? '').toString(),
      denomination: (json['denomination'] ?? '').toString(),
      programSeries: (json['program_series'] ?? '').toString(),
      variety: (json['variety'] ?? '').toString(),
      condition: (json['condition'] ?? 'Ungraded').toString(),
      storageLocation: (json['storage_location'] ?? '').toString(),
      certNumber: (json['cert_number'] ?? '').toString(),
      imageUrlObverse: (json['image_url_obverse'] ?? '').toString(),
      isHighValue: json['is_high_value'] == true,
      carriedOver: json['carried_over'] == true,
      status: (json['status'] ?? 'pending').toString(),
      conditionChanged: json['condition_changed'] == true,
      note: (json['note'] ?? '').toString(),
      scanConfidence: (json['scan_confidence'] as num?)?.toDouble(),
      needsConfirmation: json['needs_confirmation'] == true,
      skipReason: json['skip_reason']?.toString(),
    );
  }

  InventoryCycleItem copyWith({
    String? status,
    bool? conditionChanged,
    String? note,
    String? skipReason,
  }) {
    return InventoryCycleItem(
      coinId: coinId,
      groupKey: groupKey,
      titleSnapshot: titleSnapshot,
      year: year,
      mintMark: mintMark,
      denomination: denomination,
      programSeries: programSeries,
      variety: variety,
      condition: condition,
      storageLocation: storageLocation,
      certNumber: certNumber,
      imageUrlObverse: imageUrlObverse,
      isHighValue: isHighValue,
      carriedOver: carriedOver,
      status: status ?? this.status,
      conditionChanged: conditionChanged ?? this.conditionChanged,
      note: note ?? this.note,
      scanConfidence: scanConfidence,
      needsConfirmation: needsConfirmation,
      skipReason: skipReason ?? this.skipReason,
    );
  }
}

class AttachedScan {
  final String scanId;
  final int pageNumber;
  final String gcsPath;
  final String uploadedAt;
  final String ocrStatus;

  const AttachedScan({
    required this.scanId,
    required this.pageNumber,
    required this.gcsPath,
    required this.uploadedAt,
    this.ocrStatus = 'completed',
  });

  factory AttachedScan.fromJson(Map<String, dynamic> json) {
    return AttachedScan(
      scanId: (json['scan_id'] ?? '').toString(),
      pageNumber: (json['page_number'] as num?)?.toInt() ?? 1,
      gcsPath: (json['gcs_path'] ?? '').toString(),
      uploadedAt: (json['uploaded_at'] ?? '').toString(),
      ocrStatus: (json['ocr_status'] ?? 'completed').toString(),
    );
  }
}

class InventoryCycle {
  final String cycleId;
  final int cycleYear;
  final String scheduleType;
  final String status;
  final bool yearComplete;
  final String? completionMessage;
  final String createdAt;
  final int totalCollectionSizeAtStart;
  final int selectedCount;
  final int checkedCount;
  final int foundCount;
  final int discrepancyCount;
  final int skippedCount;
  final List<InventoryCycleGroup> groups;
  final List<InventoryCyclePage> pages;
  final List<AttachedScan> attachedScans;
  final List<InventoryCycleItem> items;

  const InventoryCycle({
    required this.cycleId,
    required this.cycleYear,
    required this.scheduleType,
    this.status = 'open',
    this.yearComplete = false,
    this.completionMessage,
    this.createdAt = '',
    this.totalCollectionSizeAtStart = 0,
    this.selectedCount = 0,
    this.checkedCount = 0,
    this.foundCount = 0,
    this.discrepancyCount = 0,
    this.skippedCount = 0,
    this.groups = const [],
    this.pages = const [],
    this.attachedScans = const [],
    this.items = const [],
  });

  String get displayLabel {
    switch (scheduleType) {
      case 'monthly_10':
        return 'Monthly Check';
      case 'both_hv_monthly_rest_quarterly':
        return 'High-Value & Quarterly Check';
      case 'quarterly_25':
      default:
        return 'Quarterly Check';
    }
  }

  factory InventoryCycle.fromJson(Map<String, dynamic> json) {
    return InventoryCycle(
      cycleId: (json['cycle_id'] ?? '').toString(),
      cycleYear: (json['cycle_year'] as num?)?.toInt() ?? DateTime.now().year,
      scheduleType: (json['schedule_type'] ?? 'quarterly_25').toString(),
      status: (json['status'] ?? 'open').toString(),
      yearComplete: json['year_complete'] == true,
      completionMessage: json['completion_message']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      totalCollectionSizeAtStart:
          (json['total_collection_size_at_start'] as num?)?.toInt() ?? 0,
      selectedCount: (json['selected_count'] as num?)?.toInt() ?? 0,
      checkedCount: (json['checked_count'] as num?)?.toInt() ?? 0,
      foundCount: (json['found_count'] as num?)?.toInt() ?? 0,
      discrepancyCount: (json['discrepancy_count'] as num?)?.toInt() ?? 0,
      skippedCount: (json['skipped_count'] as num?)?.toInt() ?? 0,
      groups: (json['groups'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(InventoryCycleGroup.fromJson)
          .toList(),
      pages: (json['pages'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(InventoryCyclePage.fromJson)
          .toList(),
      attachedScans: (json['attached_scans'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AttachedScan.fromJson)
          .toList(),
      items: (json['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(InventoryCycleItem.fromJson)
          .toList(),
    );
  }
}

class InventoryScanProposal {
  final String proposalId;
  final String coinId;
  final String titleSnapshot;
  final String statusRead;
  final bool conditionChanged;
  final String handwrittenNote;
  final double confidence;
  final String confidenceLabel;
  final bool needsConfirmation;
  final String proposedActionType;
  final String resolution; // pending | accepted | rejected

  const InventoryScanProposal({
    required this.proposalId,
    required this.coinId,
    required this.titleSnapshot,
    required this.statusRead,
    required this.conditionChanged,
    required this.handwrittenNote,
    required this.confidence,
    required this.confidenceLabel,
    required this.needsConfirmation,
    required this.proposedActionType,
    this.resolution = 'pending',
  });

  InventoryScanProposal copyWith({String? resolution, String? handwrittenNote}) {
    return InventoryScanProposal(
      proposalId: proposalId,
      coinId: coinId,
      titleSnapshot: titleSnapshot,
      statusRead: statusRead,
      conditionChanged: conditionChanged,
      handwrittenNote: handwrittenNote ?? this.handwrittenNote,
      confidence: confidence,
      confidenceLabel: confidenceLabel,
      needsConfirmation: needsConfirmation,
      proposedActionType: proposedActionType,
      resolution: resolution ?? this.resolution,
    );
  }

  String get morganPrompt {
    if (statusRead == 'not_found') {
      return 'You marked "$titleSnapshot" as Not found. Would you like me to add it to Items to Recheck? (Nothing will be deleted.)';
    }
    if (statusRead == 'moved') {
      final dest = handwrittenNote.isNotEmpty ? '"$handwrittenNote"' : 'a new storage location';
      return 'You marked "$titleSnapshot" as Moved to $dest. Would you like me to update its Storage Location?';
    }
    if (conditionChanged) {
      return 'You noted a condition change on "$titleSnapshot"${handwrittenNote.isNotEmpty ? ' ("$handwrittenNote")' : ''}. Would you like me to save this note and flag it for a fresh photo?';
    }
    if (handwrittenNote.isNotEmpty) {
      return 'You wrote "$handwrittenNote" for $titleSnapshot. Would you like me to add that to its Personal Notes?';
    }
    return 'I read "$titleSnapshot" as Found (${(confidence * 100).round()}% confidence). Please tap Accept to mark it verified.';
  }
}
