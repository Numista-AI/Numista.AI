// coin_detail_screen.dart
//
// Full-screen coin detail modal for Numista.AI.
// Opens as a bottom sheet (mobile) or centered dialog (desktop ≥ 800px).
//
// Design decisions:
//   - Edit flow   : inline form inside the detail view (no screen switch)
//   - AI Insights : direct Gemini 4 Neon primary (Hydrogen outage fallback) via firebase_ai
//
// Usage:
//   CoinDetailScreen.show(context, coin: coin, spotPrices: _spotPrices,
//     onNavigateToAiChat: (query) => ...,
//     onDeleted: () => ...,
//   );

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/mint_helpers.dart';
import '../services/coin_picture_picker.dart';
import '../widgets/signed_storage_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_ai/firebase_ai.dart';
import '../config/ai_config.dart';
import '../utils/numista_error_helper.dart';
import '../utils/collection_item_labels.dart';
import '../utils/collection_valuation_label.dart';
import '../utils/sell_transfer_access.dart';
import 'lateral_transfer_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../models/coin_model.dart';
import '../models/mint_product_metadata.dart';
import '../services/mint_product_lookup_service.dart';
import '../constants.dart';
import '../services/auth_service.dart';
import '../services/owner_photo_uploader.dart';
import '../services/batch_valuation_service.dart';
import '../services/coin_data_normalizer.dart';
import '../services/http_auth_client.dart';
import '../services/inspector_service.dart';
import '../services/melt_value_service.dart';
import '../services/wishlist_service.dart';
import '../services/coin_image_service.dart';
import '../services/mint_error_service.dart';
import '../widgets/grade_badge_widget.dart';
import '../widgets/morgan_owl_avatar.dart';
import '../widgets/glossary_tooltip_wrapper.dart';
import '../models/mint_error.dart';
import 'mint_error_detail_screen.dart';
import '../widgets/coin_set_viewer.dart';
import '../widgets/set_contents_panel.dart';
import '../utils/text_sanitizer.dart';

// ─── Design tokens — theme-aware via BuildContext ───────────────────────────
const _kBrand    = Color(0xFFF63366);
const _kGreen    = Color(0xFF28A745);
const _kRed      = Color(0xFFDC3545);
const _kGold     = Color(0xFFC9A227);

/// Theme-aware colors for coin detail. Call with a BuildContext to get the
/// correct light/dark variant. Inner widgets that don't have State access
/// can use these static helpers.
bool _isDarkCtx(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color _kBg(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF0B1120) : const Color(0xFFF4F4F2);
Color _kSurface(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF1E2937) : Colors.white;
Color _kDark(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF0B1120) : const Color(0xFFF4F4F2);
Color _kText(BuildContext c) => _isDarkCtx(c) ? const Color(0xFFE8EAF0) : const Color(0xFF0F172A);
Color _kSubtext(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF8B92B4) : const Color(0xFF5A5C69);
Color _kAccent(BuildContext c) => _isDarkCtx(c) ? const Color(0xFFC9A227) : const Color(0xFF8C7355);
Color _kBorder(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF2D3143) : const Color(0xFFE2E8F0);

// ─── Helpers ──────────────────────────────────────────────────────────────────

/// Formats a raw denomination string for display.
/// "5"  → "$5"   |  "25" → "$25"  |  "$5" → "$5"  |  "Half Dollar" → "Half Dollar"
String _fmtDenomination(String raw) {
  final s = TextSanitizer.fixMojibake(raw).trim();
  if (s.isEmpty) return s;
  // Already has a currency symbol or is non-numeric — pass through
  if (s.startsWith(r'$') || s.startsWith('£') || s.startsWith('€') ||
      s.startsWith('¥') || s.contains('¢') || s.contains('Cent') ||
      s.contains('Dollar') || s.contains('Eagle') || s.contains('Mill')) {
    return s;
  }
  // Pure number (int or decimal) → prepend $, strip trailing .0
  final num? parsed = num.tryParse(s);
  if (parsed != null) {
    final intVal = parsed.toInt();
    final formatted = (parsed - intVal == 0)
        ? '\$$intVal'
        : '\$$parsed';
    return formatted;
  }
  return s;
}

/// Delete confirmation copy. A blank year and denomination becomes "this item".
String collectionDeletePrompt({required String year, required String denomination}) {
  final label = '${year.trim()} ${denomination.trim()}'.replaceAll(RegExp(r'\s+'), ' ').trim();
  final safe = label.isEmpty ? 'this item' : label;
  return 'Remove "$safe" from your collection? This cannot be undone.';
}

// ─── Entry point ──────────────────────────────────────────────────────────────
class CoinDetailScreen extends StatefulWidget {
  final CoinModel coin;
  final Map<String, double> spotPrices;
  final void Function(String query)? onNavigateToAiChat;
  final VoidCallback? onDeleted;
  final VoidCallback? onEdited;
  final int relatedCount;
  final VoidCallback? onFindRelated;

  const CoinDetailScreen({
    super.key,
    required this.coin,
    this.spotPrices = const {},
    this.onNavigateToAiChat,
    this.onDeleted,
    this.onEdited,
    this.relatedCount = 0,
    this.onFindRelated,
  });

  static final RegExp _uuidOpaqueRegex = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool isInternalOpaqueId(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return lower.startsWith('sess_') ||
        lower.startsWith('rec_') ||
        _uuidOpaqueRegex.hasMatch(trimmed);
  }

  static String formatImportTypeLabel(String rawSource) {
    final trimmed = rawSource.trim();
    if (trimmed.isEmpty) return '';
    final normalized = trimmed.toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
    switch (normalized) {
      case 'bulk_import':
      case 'invoice_upload':
        return 'Bulk Invoice Upload';
      case 'csv_import':
      case 'spreadsheet_import':
        return 'Spreadsheet Import';
      case 'photo_id':
        return 'Photo Identification';
      case 'manual_sku':
        return 'US Mint SKU Lookup';
      case 'manual':
        return 'Manual Entry';
      case 'binder_scan':
        return 'Binder Scan';
      default:
        final words = trimmed.split(RegExp(r'[_\s]+')).where((w) => w.isNotEmpty);
        return words
            .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
            .join(' ');
    }
  }

  static String formatImportBatchLabel(
    String importBatch,
    String importSessionId, {
    String purchaseDate = '',
  }) {
    final batchTrimmed = importBatch.trim();
    if (batchTrimmed.isNotEmpty && !isInternalOpaqueId(batchTrimmed)) {
      return batchTrimmed;
    }
    if (importSessionId.trim().isNotEmpty) {
      final dateTrimmed = purchaseDate.trim();
      return dateTrimmed.isNotEmpty
          ? 'Invoice Import ($dateTrimmed)'
          : 'Invoice Import Batch';
    }
    return '';
  }

  static String formatPaperTrailSummary(CoinModel coin) {
    final parts = <String>[];
    final retailer = coin.retailer.trim();
    if (retailer.isNotEmpty) {
      parts.add(retailer);
    }
    final invoiceNo = coin.retailerInvoiceNo.trim();
    if (invoiceNo.isNotEmpty && !isInternalOpaqueId(invoiceNo)) {
      parts.add('Invoice $invoiceNo');
    }
    if (parts.isNotEmpty) {
      return parts.join(' • ');
    }
    return 'Saved original scan on file';
  }

  /// Convenience: opens the right modal depending on screen width.
  static Future<void> show(
    BuildContext context, {
    required CoinModel coin,
    Map<String, double> spotPrices = const {},
    void Function(String query)? onNavigateToAiChat,
    VoidCallback? onDeleted,
    VoidCallback? onEdited,
    int relatedCount = 0,
    VoidCallback? onFindRelated,
  }) {
    final width = MediaQuery.of(context).size.width;
    final widget = CoinDetailScreen(
      coin: coin,
      spotPrices: spotPrices,
      onNavigateToAiChat: onNavigateToAiChat,
      onDeleted: onDeleted,
      onEdited: onEdited,
      relatedCount: relatedCount,
      onFindRelated: onFindRelated,
    );

    if (width >= 800) {
      // Desktop: centered dialog
      return showDialog<void>(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.of(context).size.width * 0.9).clamp(860.0, 1200.0),
              maxHeight: (MediaQuery.of(context).size.height * 0.9).clamp(760.0, 950.0),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: widget,
            ),
          ),
        ),
      );
    } else {
      // Mobile: draggable bottom sheet
      return showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => DraggableScrollableSheet(
          initialChildSize: 0.92,
          minChildSize: 0.5,
          maxChildSize: 1.0,
          builder: (_, ctrl) => ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: widget,
          ),
        ),
      );
    }
  }

  /// Applies targeted Personal Notes updates only when the trimmed note changed.
  @visibleForTesting
  static void applyTargetedNotesUpdate(
    Map<String, dynamic> updates, {
    required String initialNotes,
    required String editedNotes,
  }) {
    updates.remove('Personal Notes I');
    updates.remove('Personal Notes');
    updates.remove('personalNotes');
    updates.remove('Notes');
    updates.remove('notes');
    final cleanInitial = initialNotes.trim();
    final cleanEdited = editedNotes.trim();
    if (cleanEdited == cleanInitial) return;
    updates['Personal Notes I'] = cleanEdited;
    updates['Personal Notes'] = cleanEdited;
    updates['Notes'] = cleanEdited;
  }

  @override
  State<CoinDetailScreen> createState() => _CoinDetailScreenState();
}

class _CoinDetailScreenState extends State<CoinDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  late CoinModel _coin;

  bool _inEditMode = false;
  bool _isOnWishlist = false;
  bool _wishlistLoading = false;
  bool _aiLoading = false;
  bool _aiLoaded = false;
  String _aiInsight = '';
  String? _aiError;
  bool _usedFallbackModel = false;
  bool _isInspectorMode = false;

  // Edit-mode controllers
  final Map<String, TextEditingController> _editCtrl = {};
  String _initialPersonalNotes = '';

  @override
  void initState() {
    super.initState();
    _coin = widget.coin;
    _tabCtrl = TabController(length: 7, vsync: this);
    _tabCtrl.addListener(() {
      if (_tabCtrl.index == 3 && !_aiLoaded && !_aiLoading) {
        _loadAiInsight();
      }
    });
    _loadInspectorMode();

    // Wire Mint metadata initialization (MF-1, v1.7 MF-2)
    MintProductLookupService.instance.ensureInitialized().then((_) {
      if (mounted) setState(() {});
    });
  }

  void _loadInspectorMode() async {
    final enabled = await InspectorService.isEnabled();
    if (mounted) {
      setState(() {
        _isInspectorMode = enabled;
      });
    }
  }

  void _showDiscrepancyDialog(String fieldName, String currentValue) {
    final commentCtrl = TextEditingController();
    final reportedCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.bug_report, color: _kAccent(context)),
            SizedBox(width: 8),
            Text('Report Discrepancy'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Field: $fieldName',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            SizedBox(height: 6),
            Text('Current value: "$currentValue"',
                style: TextStyle(fontSize: 13, color: _kSubtext(context))),
            const SizedBox(height: 16),
            TextField(
              controller: reportedCtrl,
              decoration: const InputDecoration(
                labelText: 'Corrected Value (Optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: commentCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes / Reason for discrepancy',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _kAccent(context)),
            onPressed: () async {
              final comment = commentCtrl.text.trim();
              final corrected = reportedCtrl.text.trim();
              if (comment.isEmpty && corrected.isEmpty) return;

              // Save to Firestore
              await FirebaseFirestore.instance.collection('tester_feedback').add({
                'coin_id': _coin.id,
                'user_email': AuthService.userEmail,
                'target_field': fieldName,
                'reported_value': corrected,
                'user_comment': comment,
                'associated_image': _coin.imageUrlObverse,
                'timestamp': FieldValue.serverTimestamp(),
              });

              // Flag the coin's status in Firestore
              await FirebaseFirestore.instance
                  .doc('${AuthService.coinsPath}/${_coin.id}')
                  .update({
                'image_verification_status': 'flagged',
                'image_verification_reason': 'Tester metadata discrepancy on $fieldName: $comment',
              });

              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Thank you! Feedback logged successfully.')),
                );
              }
            },
            child: const Text('Submit Report', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    for (final c in _editCtrl.values) { c.dispose(); }
    super.dispose();
  }

  // ── AI Insight (Gemini 4 Neon primary, Hydrogen outage fallback — direct via firebase_ai) ──
  Future<void> _loadAiInsight({bool allowHydrogenFallback = true}) async {
    if (_aiLoading || _aiLoaded) return;
    setState(() {
      _aiLoading = true;
      _aiError = null;
      _aiInsight = '';
      if (allowHydrogenFallback) {
        _usedFallbackModel = false;
      } else {
        _usedFallbackModel = true;
      }
    });

    try {
      final accuracyModel = allowHydrogenFallback
          ? AiConfig.accuracyModel
          : AiConfig.flashModel;
      final model = FirebaseAI.googleAI().generativeModel(
        model: accuracyModel,
        generationConfig: AiConfig.buildFlashGenerationConfig(
          accuracyModel,
          level: ThinkingLevel.medium,
        ),
      );

      // Build multimodal parts list — attach coin photos if available for true visual appraisal
      final parts = <Part>[];

      for (final url in [_coin.imageUrlObverse, _coin.imageUrlReverse]) {
        if (url.isNotEmpty && (url.startsWith('http://') || url.startsWith('https://'))) {
          try {
            final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 4));
            if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
              final contentType = res.headers['content-type'] ?? 'image/jpeg';
              final mime = contentType.contains('png') ? 'image/png' : 'image/jpeg';
              parts.add(InlineDataPart(mime, res.bodyBytes));
            }
          } catch (_) {
            // Non-fatal: if image fetch fails/times out, proceed gracefully with remaining parts
          }
        }
      }

      parts.add(TextPart(_buildAiPrompt()));

      // Stream the response for a live typing feel
      final stream = model.generateContentStream([Content.multi(parts)]);
      final buffer = StringBuffer();
      await for (final chunk in stream) {
        final text = chunk.text ?? '';
        if (text.isNotEmpty) {
          buffer.write(text);
          if (mounted) {
            setState(() { _aiInsight = buffer.toString(); });
          }
        }
      }

      if (!mounted) return;
      setState(() { _aiLoaded = true; _aiLoading = false; });
    } catch (e) {
      if (allowHydrogenFallback) {
        if (mounted) {
          setState(() { _aiLoading = false; _aiLoaded = false; });
        } else {
          _aiLoading = false;
          _aiLoaded = false;
        }
        return _loadAiInsight(allowHydrogenFallback: false);
      }
      if (!mounted) return;
      setState(() {
        _aiInsight = _localInsightFallback();
        _aiLoaded = true;
        _aiLoading = false;
        _aiError = 'Live AI unavailable — showing local summary.';
      });
    }
  }

  String _buildAiPrompt() {
    final c = _coin;
    final denom = _fmtDenomination(c.denomination);
    final displayMint = MintHelpers.formatMintMarkForDisplay(c.mint, c.mintMark, compact: true);
    final coinId = [
      if (c.year.isNotEmpty) c.year.replaceAll(RegExp(r'\.0$'), ''),
      if (displayMint.isNotEmpty) '($displayMint)',
      if (denom.isNotEmpty) denom,
      if (c.programSeries.isNotEmpty) c.programSeries,
    ].join(' ');
    final hasImages = c.imageUrlObverse.isNotEmpty || c.imageUrlReverse.isNotEmpty;

    return '''
You are an expert numismatist and coin historian. A collector wants a comprehensive analysis of the following coin in their collection:

**Coin:** $coinId
**Condition/Grade:** ${c.condition.isNotEmpty ? c.condition : 'Unknown'}
**Metal Content:** ${c.metalContent.isNotEmpty ? c.metalContent : 'Unknown'}
**Variety:** ${c.variety.isNotEmpty ? c.variety : 'None noted'}
**Estimated Value:** ${c.aiEstimatedValue}
${hasImages ? '\nCoin images are attached. Please include observations on strike quality, luster, and surface preservation based on the photos.\n' : ''}
Provide a comprehensive numismatic analysis using these exact section headers:

## History & Background
When and why this coin was minted. Its place in US (or world) coinage history. Any notable legislation, acts of Congress, or historical events that shaped it.

## The Iconic Design
Describe the obverse and reverse designs in detail. Name the designer(s) and the artistic inspiration. Note symbolic significance.

## Specifications & Mintage
Key specs: weight, diameter, metal composition, edge. Mintage figures for **this specific year and mint mark**. Compare to other years in the series — is this a high or low mintage year?

## ${c.condition.isNotEmpty ? '${c.condition} — ' : ''}Grade & Collector Value
What this grade means for this specific coin type. Current market value range. Any notable recent auction results. Investment outlook compared to the series average.

## ${hasImages ? 'Visual Assessment\nBased on the attached photos: describe what you observe about the coin\'s strike quality, luster, and any notable surface characteristics.\n\n## ' : ''}Collector Tips
Key dates and varieties to know. Common counterfeits to watch for. Storage recommendations for this metal type. Why this coin is (or isn't) a standout in its series. What a collector should look for when grading up.

Write in an engaging, authoritative style like a respected numismatic reference. Be specific — use real mintage numbers, designer names, and current dollar values where you know them.''';
  }

  String _localInsightFallback() {
    final c = _coin;
    final denom = _fmtDenomination(c.denomination);
    final series = c.programSeries.isNotEmpty ? c.programSeries : 'US coinage';
    final parts = <String>[
      if (c.year.isNotEmpty && denom.isNotEmpty)
        'This ${c.year} $denom is part of the $series.',
      if (c.condition.isNotEmpty && c.condition != 'Ungraded')
        'Graded ${c.condition}, it represents ${_gradeDescription(c.condition)}.',
      if (c.metalContent.isNotEmpty && c.metalContent != 'Unknown')
        'Struck in ${c.metalContent}.',
      'Tap "Ask follow-up in AI Chat" for a full numismatic deepdive — history, design, mintage, and current market value.',
    ];
    return parts.join(' ');
  }

  String _gradeDescription(String grade) => gradeDescription(grade);

  // ── Edit mode ──────────────────────────────────────────────────────────────
  void _enterEditMode() {
    _editCtrl.clear();
    _initialPersonalNotes = _coin.personalNotes;
    final fields = {
      'Year': _coin.year,
      'Mint Mark': _coin.mintMark,
      'Denomination': _coin.denomination,
      'Quantity': _coin.quantity.isEmpty ? '1' : _coin.quantity,
      'Program/Series': _coin.programSeries,
      'Theme/Subject': _coin.themeSubject,
      'Variety': _coin.variety,
      'Condition': _coin.condition,
      'Strike Type': _coin.strikeType,
      'Holder Type': _coin.holderType,
      'Grading Service': _coin.gradingService,
      'Certification Number': _coin.certificationNumber,
      'Metal Content': _coin.metalContent,
      'Purchase Cost': _coin.purchaseCost,
      'Purchase Date': _coin.purchaseDate,
      'Retailer/Website': _coin.retailer,
      'Storage Location': _coin.storageLocation,
      'Personal Notes': _coin.personalNotes,
    };
    for (final e in fields.entries) {
      _editCtrl[e.key] = TextEditingController(text: e.value);
    }
    setState(() => _inEditMode = true);
  }

  Future<void> _saveEdits() async {
    final updates = <String, dynamic>{};
    _editCtrl.forEach((key, ctrl) {
      if (key == 'Personal Notes') return;
      final fsKey = _fieldToFirestore(key);
      if (fsKey != null) updates[fsKey] = ctrl.text;
    });
    CoinDetailScreen.applyTargetedNotesUpdate(
      updates,
      initialNotes: _initialPersonalNotes,
      editedNotes: _editCtrl['Personal Notes']?.text ?? _initialPersonalNotes,
    );

    // ── Sanitize Quantity (CoS M2: positive integer, fallback to 1 on blank/invalid) ──
    if (updates.containsKey('Quantity')) {
      final rawQty = (updates['Quantity'] as String? ?? '').trim();
      final parsedQty = int.tryParse(rawQty);
      final cleanQty = (parsedQty != null && parsedQty > 0) ? parsedQty : 1;
      updates['Quantity'] = cleanQty;
      _editCtrl['Quantity']?.text = cleanQty.toString();
    }

    // ── Auto-split combined Year+Mint (e.g. "2006D" typed into Year field) ────
    final ymRe = RegExp(r'^(\d{4}(?:-\d{4})?)\s*([A-WY-Z])$', caseSensitive: false);
    final rawYear = (updates['Year'] as String? ?? '').trim();
    final rawMint = (updates['Mint Mark'] as String? ?? '').trim();
    bool yearMintSplit = false;
    if (rawYear.isNotEmpty && rawMint.isEmpty) {
      final m = ymRe.firstMatch(rawYear);
      if (m != null) {
        updates['Year']      = m.group(1)!;
        updates['Mint Mark'] = m.group(2)!.toUpperCase();
        // Also update the in-memory controllers so the UI reflects the split
        _editCtrl['Year']?.text      = m.group(1)!;
        _editCtrl['Mint Mark']?.text = m.group(2)!.toUpperCase();
        yearMintSplit = true;
      }
    }

    // ── Two-field mint sync (mint + mint_mark + transitional 'Mint Mark') ─────
    final resolvedMint = MintHelpers.resolveTwoFieldMint(
      rawMintMark: (updates['Mint Mark'] as String? ?? _coin.mintMark),
      rawMint: _coin.mint,
      year: (updates['Year'] as String? ?? _coin.year),
      series: (updates['Program/Series'] as String? ?? _coin.programSeries),
      denomination: (updates['Denomination'] as String? ?? _coin.denomination),
      country: _coin.country,
      variety: (updates['Variety'] as String? ?? _coin.variety),
      strikeType: (updates['Strike Type'] as String? ?? _coin.strikeType),
      metalContent: (updates['Metal Content'] as String? ?? _coin.metalContent),
      retailerItemNo: _coin.retailerItemNo,
    );
    updates['mint'] = resolvedMint.mint;
    updates['mint_mark'] = resolvedMint.mintMark;
    updates['Mint Mark'] = resolvedMint.mintMark;

    // ── Deterministic normalization + verify_link healing on Save ─────────────
    final normalizedMerged = CoinDataNormalizer.normalizeCoinMap({
      ..._coin.toFirestore(),
      ...updates,
    });
    for (final k in const [
      'Denomination',
      'Metal Content',
      'Program/Series',
      'Condition',
      'AI Estimated Value',
      'ai_estimated_value',
      'ai_value_status',
      'verify_link',
    ]) {
      if (normalizedMerged.containsKey(k)) {
        updates[k] = normalizedMerged[k];
      }
    }
    updates['_norm_v2'] = true;
    updates['_normalized'] = true;
    if (updates['Denomination'] is String) {
      _editCtrl['Denomination']?.text = updates['Denomination'] as String;
    }
    if (updates['Metal Content'] is String) {
      _editCtrl['Metal Content']?.text = updates['Metal Content'] as String;
    }
    if (updates['Program/Series'] is String) {
      _editCtrl['Program/Series']?.text = updates['Program/Series'] as String;
    }
    if (updates['Condition'] is String) {
      _editCtrl['Condition']?.text = updates['Condition'] as String;
    }

    try {
      await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .doc(_coin.id)
          .update(updates);
      // Optimistically update local model
      final updated = CoinModel.fromMap({
        ..._coin.toFirestore(),
        ...updates,
        'timestamp': _coin.timestamp,
      }, _coin.id);
      if (CoinDataNormalizer.needsValuation(updated.toFirestore())) {
        BatchValuationService.instance.enqueueSingleCoin(
          AuthService.userEmail,
          _coin.id,
          updated.toFirestore(),
          forceRetry: true,
        );
      }
      if (!mounted) return;
      setState(() {
        _coin = updated;
        _initialPersonalNotes = updated.personalNotes;
        _inEditMode = false;
      });
      widget.onEdited?.call();
      if (mounted) {
        final msg = yearMintSplit
            ? 'Changes saved ✓ (Year & Mint Mark split automatically)'
            : 'Changes saved ✓';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: _kGreen),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Save failed. Please try again.')), backgroundColor: _kRed),
        );
      }
    }
  }


  String? _fieldToFirestore(String label) {
    const map = {
      'Year': 'Year',
      'Mint Mark': 'Mint Mark',
      'Denomination': 'Denomination',
      'Program/Series': 'Program/Series',
      'Theme/Subject': 'Theme/Subject',
      'Variety': 'Variety',
      'Condition': 'Condition',
      'Strike Type': 'Strike Type',
      'Holder Type': 'Holder Type',
      'Grading Service': 'Grading Service',
      'Certification Number': 'Certification Number',
      'Metal Content': 'Metal Content',
      'Purchase Cost': 'Purchase Cost',
      'Purchase Date': 'Purchase Date',
      'Retailer/Website': 'Retailer/Website',
      'Storage Location': 'Storage Location',
      'Quantity': 'Quantity',
      'Personal Notes': 'Personal Notes I',
    };
    return map[label];
  }

  // ── Delete ─────────────────────────────────────────────────────────────────
  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1D27),
        title: const Text('Delete Coin', style: TextStyle(color: Colors.white)),
        content: Text(
          collectionDeletePrompt(year: _coin.year, denomination: _coin.denomination),
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: Colors.white54))),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete', style: TextStyle(color: _kBrand))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await FirebaseFirestore.instance
        .collection(AuthService.coinsPath)
        .doc(_coin.id)
        .delete();
    if (mounted) {
      Navigator.of(context).pop();
      widget.onDeleted?.call();
    }
  }

  // ── Wishlist toggle ────────────────────────────────────────────────────────
  Future<void> _toggleWishlist() async {
    setState(() => _wishlistLoading = true);
    try {
      if (_isOnWishlist) {
        // Find and remove
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .doc(AuthService.userEmail)
            .collection('wishlist')
            .where('type', isEqualTo: 'individual')
            .get();
        for (final doc in snap.docs) {
          final data = doc.data();
          final c = data['coin'] as Map<String, dynamic>?;
          if (c != null &&
              c['Year'] == _coin.year &&
              c['Denomination'] == _coin.denomination &&
              c['Mint Mark'] == _coin.mintMark) {
            await doc.reference.delete();
          }
        }
        if (mounted) setState(() { _isOnWishlist = false; _wishlistLoading = false; });
      } else {
        await WishlistService.addToWishlist(_coin);
        if (mounted) setState(() { _isOnWishlist = true; _wishlistLoading = false; });
      }
    } catch (_) {
      if (mounted) setState(() => _wishlistLoading = false);
    }
  }

  // ── Manual Verification ────────────────────────────────────────────────────
  Future<void> _verifyManually() async {
    final email = AuthService.userEmail;
    if (email.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kSurface(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Verify Manually?', style: TextStyle(color: _kText(context), fontWeight: FontWeight.bold)),
        content: Text(
          'This will submit the coin to the Human AI Trainer Review Board for manual verification by a numismatic expert.\n\nContinue?',
          style: TextStyle(color: _kSubtext(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: _kSubtext(context))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Submit'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    if (!mounted) return;

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(email)
          .collection('coins')
          .doc(_coin.id)
          .update({'grade_review_status': 'pending'});


      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Coin successfully submitted for manual verification!'),
          backgroundColor: Color(0xFF16A34A),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Submission failed. Please try again.')),
          backgroundColor: Colors.red[700],
        ),
      );
    }
  }

  Future<void> _updateCac(bool value) async {
    try {
      await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .doc(_coin.id)
          .update({'hasCac': value});
      
      // Trigger a refresh call on the backend in the background
      HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/greysheet/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'user_id': AuthService.userEmail,
          'coin_id': _coin.id,
        }),
      );
      
      final updated = CoinModel.fromMap({
        ..._coin.toFirestore(),
        'hasCac': value,
        'timestamp': _coin.timestamp,
      }, _coin.id);
      if (!mounted) return;
      setState(() {
        _coin = updated;
      });
      widget.onEdited?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not update CAC sticker status. Please try again.')), backgroundColor: _kRed),
        );
      }
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg(context),
      body: _inEditMode ? _buildEditForm() : _buildDetailView(),
    );
  }

  void _openSellOrTransfer(String initialTab) {
    if (!canSellOrTransfer()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(kSellTransferDemoCta)),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LateralTransferScreen(
          userId: AuthService.userEmail,
          itemsToTransfer: [_coin],
          initialTab: initialTab,
        ),
      ),
    );
  }

  // ── Detail view ────────────────────────────────────────────────────────────
  Widget _buildDetailView() {
    final bool isTransferLocked = _coin.isSold ||
        _coin.isLocked ||
        _coin.transferStatus == 'pending' ||
        _coin.transferStatus == 'transferred' ||
        _coin.transferStatus == 'claimed';
    final bool isReadOnlyRecord = _coin.isSold || _coin.transferStatus == 'pending';

    return Column(
      children: [
        _HeroHeader(
          coin: _coin,
          isOnWishlist: _isOnWishlist,
          wishlistLoading: _wishlistLoading,
          onClose: () => Navigator.of(context).pop(),
          onWishlist: _toggleWishlist,
          onEdit: isReadOnlyRecord ? null : _enterEditMode,
          onTransfer: isTransferLocked ? null : () => _openSellOrTransfer('send'),
          onSell: isTransferLocked ? null : () => _openSellOrTransfer('sell_outside'),
          onVerifyManually: _verifyManually,
          onAiChat: () {
            Navigator.of(context).pop();
            final denom = _fmtDenomination(_coin.denomination);
            final displayMint = MintHelpers.formatMintMarkForDisplay(
              _coin.mint,
              _coin.mintMark,
              compact: true,
            );
            final coinId = [
              if (_coin.year.isNotEmpty) _coin.year.replaceAll(RegExp(r'\.0$'), ''),
              if (displayMint.isNotEmpty) '($displayMint)',
              if (denom.isNotEmpty) denom,
              if (_coin.programSeries.isNotEmpty) _coin.programSeries,
              if (_coin.condition.isNotEmpty) _coin.condition,
            ].join(' ');
            widget.onNavigateToAiChat?.call(
              'Tell me about the $coinId. '
              'Please cover: history & background, obverse and reverse design, '
              'mintage figures, current market value, and collector tips.',
            );
          },
          verifyServiceLabel: _coin.getVerificationServiceLabel(),
          onVerifyCert: _coin.getVerificationUrl() != null
              ? () => launchUrl(
                    Uri.parse(_coin.getVerificationUrl()!),
                    mode: LaunchMode.externalApplication,
                  )
              : null,
          onDelete: isReadOnlyRecord ? null : _confirmDelete,
          onRefresh: widget.onEdited,
          relatedCount: widget.relatedCount,
          onFindRelated: widget.onFindRelated,
        ),
        // Tab bar
        Container(
          color: _kSurface(context),
          child: TabBar(
            controller: _tabCtrl,
            labelColor: _kAccent(context),
            unselectedLabelColor: _kSubtext(context),
            indicatorColor: _kAccent(context),
            indicatorWeight: 2.5,
            labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            tabs: const [
              Tab(text: 'Details'),
              Tab(text: 'Financials'),
              Tab(text: 'Provenance'),
              Tab(text: 'AI Insights'),
              Tab(text: 'History'),
              Tab(text: 'Legislation'),
              Tab(text: 'Known Errors'),
            ],
          ),
        ),
        // Tab content
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _DetailsTab(
                coin: _coin,
                isInspectorMode: _isInspectorMode,
                onInspectField: _showDiscrepancyDialog,
                mintMetadata: MintProductLookupService.instance.lookupForCoin(_coin),
              ),
              _FinancialsTab(coin: _coin, spotPrices: widget.spotPrices, onCacToggled: _updateCac),
              _ProvenanceTab(coin: _coin),
              _AiInsightsTab(
                loading: _aiLoading,
                loaded: _aiLoaded,
                insight: _aiInsight,
                error: _aiError,
                fallbackNotice:
                    _usedFallbackModel ? AiConfig.modelFallbackUserNotice : null,
                onRetry: _loadAiInsight,
                onOpenChat: () {
                  Navigator.of(context).pop();
                  widget.onNavigateToAiChat?.call(
                    'Tell me more about this coin: ${_coin.year} ${MintHelpers.formatMintMarkForDisplay(_coin.mint, _coin.mintMark, compact: true)} '
                    '${_coin.denomination} — ${_coin.programSeries} ${_coin.themeSubject}',
                  );
                },
              ),
              _HistoryTab(coin: _coin),
              _LegislationTab(coin: _coin),
              _KnownErrorsTab(coin: _coin),
            ],
          ),
        ),
      ],
    );
  }

  // ── Inline Edit form ───────────────────────────────────────────────────────
  Widget _buildEditForm() {
    return Column(
      children: [
        // Edit header
        Container(
          color: _kDark(context),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            const Icon(Icons.edit, color: _kBrand, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Edit Coin', style: TextStyle(
                color: _kText(context), fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            TextButton(
              onPressed: () => setState(() => _inEditMode = false),
              child: Text('Cancel', style: TextStyle(color: _kSubtext(context))),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _saveEdits,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kGreen, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              ),
              child: const Text('Save'),
            ),
            const SizedBox(width: 8),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: _editCtrl.entries.map((e) => _EditField(
                label: e.key,
                controller: e.value,
                multiline: e.key == 'Personal Notes',
              )).toList(),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// HERO HEADER
// ─────────────────────────────────────────────────────────────────────────────
class _HeroHeader extends StatelessWidget {
  final CoinModel coin;
  final bool isOnWishlist;
  final bool wishlistLoading;
  final VoidCallback onClose;
  final VoidCallback onWishlist;
  final VoidCallback? onEdit;
  final VoidCallback? onTransfer;
  final VoidCallback? onSell;
  final VoidCallback onAiChat;
  final Future<void> Function()? onVerifyCert;
  final String? verifyServiceLabel;
  final VoidCallback? onDelete;
  final VoidCallback? onVerifyManually;
  final VoidCallback? onRefresh;
  final int relatedCount;
  final VoidCallback? onFindRelated;

  const _HeroHeader({
    required this.coin,
    required this.isOnWishlist,
    required this.wishlistLoading,
    required this.onClose,
    required this.onWishlist,
    required this.onEdit,
    this.onTransfer,
    this.onSell,
    required this.onAiChat,
    this.onVerifyCert,
    this.verifyServiceLabel,
    required this.onDelete,
    this.onVerifyManually,
    this.onRefresh,
    this.relatedCount = 0,
    this.onFindRelated,
  });

  @override
  Widget build(BuildContext context) {
    final title = _buildTitle();
    final subtitle = _buildSubtitle();

    final isSetItem = coin.isSet || (coin.setId != null && coin.setId!.isNotEmpty);

    return Container(
      color: _kDark(context),
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Close + title row
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (isSetItem)
              _OwnerPhotoHero(
                coin: coin,
                onPhotoAdded: () => onRefresh?.call(),
              )
            else
              _CoinImagePair(coin: coin),
            const SizedBox(width: 20),
            // Identity
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  // Grade badge
                  if (coin.condition.isNotEmpty && coin.condition != 'Ungraded')
                    _GradeBadge(grade: coin.condition),
                  const SizedBox(height: 6),
                  Text(title,
                    style: TextStyle(
                      color: _kText(context), fontSize: 18,
                      fontWeight: FontWeight.bold, height: 1.3),
                  ),
                  const SizedBox(height: 4),
                  Text(subtitle,
                    style: TextStyle(color: _kSubtext(context), fontSize: 12)),
                ],
              ),
            ),
            // Close button
            IconButton(
              onPressed: onClose,
              icon: Icon(Icons.close, color: _kSubtext(context), size: 20),
              tooltip: 'Close',
            ),
          ]),

          if (!isSetItem && coin.ownerPhotos.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Your Photos (${coin.ownerPhotos.length})',
              style: TextStyle(
                color: _kSubtext(context),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 68,
              child: ListView.separated(
                key: const Key('coin_detail_owner_photos_strip'),
                scrollDirection: Axis.horizontal,
                itemCount: coin.ownerPhotos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final p = coin.ownerPhotos[i];
                  final url = (p['url'] ?? '').toString();
                  final fname = (p['source_filename'] ?? p['caption'] ?? 'Photo ${i + 1}').toString();
                  return GestureDetector(
                    onTap: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (dCtx) => Dialog(
                          insetPadding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        fname,
                                        style: const TextStyle(fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.close),
                                      onPressed: () => Navigator.of(dCtx).pop(),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                height: 380,
                                width: double.infinity,
                                child: InteractiveViewer(
                                  minScale: 0.8,
                                  maxScale: 5.0,
                                  child: SignedStorageImage(
                                    url: url,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SignedStorageImage(
                        url: url,
                        width: 68,
                        height: 68,
                        fit: BoxFit.cover,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Quick-action buttons
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              if (onFindRelated != null) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: OutlinedButton.icon(
                    key: const Key('coin_detail_find_related_btn'),
                    onPressed: onFindRelated,
                    icon: const Icon(Icons.hub_outlined, size: 18),
                    label: Text(
                      relatedCount > 0
                          ? 'Find Related ($relatedCount)'
                          : 'Find Related',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _isDarkCtx(context)
                          ? const Color(0xFF93C5FD)
                          : const Color(0xFF1D4F91),
                      side: BorderSide(
                        color: _isDarkCtx(context)
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFF1D4F91),
                        width: 1.5,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              _ActionBtn(
                icon: isOnWishlist ? Icons.favorite : Icons.favorite_outline,
                label: isOnWishlist ? 'Wishlisted' : 'Wishlist',
                color: isOnWishlist ? _kBrand : const Color(0xFFC9A227),
                onTap: wishlistLoading ? null : onWishlist,
                loading: wishlistLoading,
              ),
              const SizedBox(width: 8),
              _ActionBtn(
                key: const Key('coin_detail_edit_btn'),
                icon: Icons.edit_outlined,
                label: 'Edit',
                color: const Color(0xFFC9A227),
                onTap: onEdit,
              ),
              const SizedBox(width: 8),
              _ActionBtn(
                key: const Key('coin_detail_transfer_btn'),
                icon: Icons.send_outlined,
                label: 'Transfer',
                color: const Color(0xFF0284C7),
                onTap: onTransfer,
              ),
              const SizedBox(width: 8),
              _ActionBtn(
                key: const Key('coin_detail_sell_btn'),
                icon: Icons.point_of_sale_outlined,
                label: 'Sell',
                color: const Color(0xFF059669),
                onTap: onSell,
              ),
              const SizedBox(width: 8),
              _ActionBtn(
                leading: const MorganOwlAvatar(size: 16),
                label: 'AI Chat',
                color: const Color(0xFFC9A227),
                onTap: onAiChat,
              ),
              if (onVerifyCert != null && verifyServiceLabel != null) ...[
                const SizedBox(width: 8),
                _ActionBtn(
                  icon: Icons.open_in_new,
                  label: verifyServiceLabel!,
                  color: const Color(0xFFC9A227),
                  onTap: onVerifyCert,
                ),
              ],
              if (onVerifyManually != null) ...[
                const SizedBox(width: 8),
                _ActionBtn(
                  icon: Icons.assignment_turned_in_outlined,
                  label: 'Verify Manually',
                  color: const Color(0xFFC9A227),
                  onTap: onVerifyManually,
                ),
              ],
              const SizedBox(width: 8),
              _ActionBtn(
                key: const Key('coin_detail_delete_btn'),
                icon: Icons.delete_outline,
                label: 'Delete',
                color: const Color(0xFFDC3545),
                onTap: onDelete,
              ),
            ]),
          ),
        ],
      ),
    );
  }

  String _buildTitle() {
    final denom = _fmtDenomination(coin.denomination);
    final displayMint = MintHelpers.formatMintMarkForDisplay(
      coin.mint,
      coin.mintMark,
      compact: true,
    );
    final parts = <String>[
      if (coin.year.isNotEmpty) coin.year.replaceAll(RegExp(r'\.0$'), ''),
      if (displayMint.isNotEmpty)
        (displayMint.startsWith('NMM') ? displayMint : '($displayMint)'),
      if (denom.isNotEmpty) denom,
    ];
    final base = parts.join(' ');
    // Always show themeSubject if present
    final theme = TextSanitizer.fixMojibake(coin.themeSubject.trim());
    if (theme.isNotEmpty) {
      if (coin.programSeries.isNotEmpty && !theme.toLowerCase().contains(coin.programSeries.toLowerCase())) {
        return TextSanitizer.fixMojibake('$base — $theme');
      }
      return TextSanitizer.fixMojibake('$base — $theme');
    }
    if (coin.programSeries.isNotEmpty) return TextSanitizer.fixMojibake('$base — ${coin.programSeries}');
    return TextSanitizer.fixMojibake(base.isEmpty ? 'Coin' : base);
  }

  String _buildSubtitle() {
    final parts = <String>[
      if (coin.programSeries.isNotEmpty) TextSanitizer.fixMojibake(coin.programSeries),
      if (coin.metalContent.isNotEmpty && coin.metalContent != 'Unknown')
        TextSanitizer.fixMojibake(coin.metalContent),
      if (coin.country.isNotEmpty && coin.country != 'USA') TextSanitizer.fixMojibake(coin.country),
      if (coin.strikeType.isNotEmpty) coin.strikeType,
    ];
    return parts.join(' · ');
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// COIN IMAGE PAIR
// ─────────────────────────────────────────────────────────────────────────────
// Tries personal photo first (image_url_obverse / image_url_reverse stored on
// the Firestore coin doc). If empty, falls back to CoinImageService which
// looks up a reference image from the coin_image_index collection.
class _CoinImagePair extends StatefulWidget {
  final CoinModel coin;
  const _CoinImagePair({required this.coin});

  @override
  State<_CoinImagePair> createState() => _CoinImagePairState();
}

class _CoinImagePairState extends State<_CoinImagePair> {
  String _obvUrl = '';
  String _revUrl = '';
  String _refObvUrl = '';
  String _refRevUrl = '';
  bool _hasUserObv = false;
  bool _hasUserRev = false;
  bool _userObvFailed = false;
  bool _userRevFailed = false;
  String? _attribution;
  bool _loadingRef = false;

  @override
  void initState() {
    super.initState();
    final coinMap = <String, dynamic>{
      ...widget.coin.toFirestore(),
      'source': widget.coin.source,
      'Personal Notes': widget.coin.personalNotes,
    };
    final sel = CoinPicturePicker.select(coinMap);
    _obvUrl = sel.primaryObverseUrl ?? '';
    _revUrl = sel.primaryReverseUrl ?? '';
    _hasUserObv = sel.hasUserObverse;
    _hasUserRev = sel.hasUserReverse;
    _attribution = sel.attribution;
    // Fetch reference images for any missing side OR as fallback for user photos
    if (_obvUrl.isEmpty || _revUrl.isEmpty || _hasUserObv || _hasUserRev) {
      _fetchReferenceImages();
    }
  }

  Future<void> _fetchReferenceImages() async {
    if (_loadingRef) return;
    setState(() => _loadingRef = true);
    try {
      final result = await CoinImageService.fetchReferenceImages(
        year:         widget.coin.year,
        mint:         widget.coin.mintMark.isEmpty ? null : widget.coin.mintMark,
        denomination: widget.coin.denomination.isEmpty ? null : widget.coin.denomination,
        series:       widget.coin.programSeries.isEmpty ? null : widget.coin.programSeries,
        subject:      widget.coin.themeSubject.isEmpty ? null : widget.coin.themeSubject,
      );
      if (mounted && result.hasAny) {
        setState(() {
          _refObvUrl = result.obverseUrl ?? '';
          _refRevUrl = result.reverseUrl ?? '';
          // Fill in sides that don't have a personal photo (or already failed)
          if (_obvUrl.isEmpty || _userObvFailed) _obvUrl = _refObvUrl;
          if (_revUrl.isEmpty || _userRevFailed) _revUrl = _refRevUrl;
          _attribution ??= result.attribution;
        });
      }
    } catch (_) {
      // Silent fail — image is non-critical
    } finally {
      if (mounted) setState(() => _loadingRef = false);
    }
  }

  void _reportImageError(BuildContext context, String side) {
    final commentCtrl = TextEditingController();
    final denom = widget.coin.denomination.toLowerCase();
    final series = widget.coin.programSeries.toLowerCase();
    final isCurrency = denom.contains('note') || denom.contains('bill') || denom.contains('certificate') || series.contains('note') || series.contains('currency');
    final isMedal = denom.contains('medal') || series.contains('medal');

    final String assetType = isCurrency ? 'Currency' : isMedal ? 'Medal' : 'Coin';

    final List<(String, String)> options = isCurrency
        ? [
            ('wrong_catalog_no', 'Wrong Friedberg/Catalog Number'),
            ('mismatched_denom_year', 'Mismatched Denomination/Series Year'),
            ('signature_discrepancy', 'Signature discrepancy'),
            ('swapped_sides', 'Swapped Obverse/Reverse'),
            ('other', 'Other'),
          ]
        : isMedal
            ? [
                ('mismatched_medal_design', 'Mismatched Medal design'),
                ('wrong_metal_composition', 'Wrong metal composition indicator'),
                ('other', 'Other'),
              ]
            : [
                ('mismatched_design', 'Mismatched Design'),
                ('wrong_mint_mark', 'Wrong Mint Mark position'),
                ('swapped_sides', 'Swapped Obverse/Reverse'),
                ('render_artifact', 'AI Render Artifact (garbled text, etc.)'),
                ('other', 'Other'),
              ];

    String selectedType = options.first.$1;

    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Row(
            children: const [
              Icon(Icons.warning_amber_rounded, color: _kRed),
              SizedBox(width: 8),
              Text('Report Image Error'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Reporting error on $side image for this $assetType.',
                  style: TextStyle(fontSize: 13, color: _kSubtext(context))),
              const SizedBox(height: 16),
              const Text('What is wrong with this image?',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selectedType,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                items: options
                    .map((opt) => DropdownMenuItem(
                          value: opt.$1,
                          child: Text(opt.$2, style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setDialogState(() {
                      selectedType = val;
                    });
                  }
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: commentCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Optional comments / details',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _kRed),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      setDialogState(() {
                        isSubmitting = true;
                      });
                      try {
                        final comment = commentCtrl.text.trim();
                        final issueLabel = options.firstWhere((o) => o.$1 == selectedType).$2;
                        final batch = FirebaseFirestore.instance.batch();

                        final reportRef = FirebaseFirestore.instance.collection('tester_image_reports').doc();
                        batch.set(reportRef, {
                          'report_id': reportRef.id,
                          'coin_id': widget.coin.id,
                          'user_email': AuthService.userEmail,
                          'image_side': side,
                          'issue_type': selectedType,
                          'user_comment': comment.isEmpty ? issueLabel : '$issueLabel: $comment',
                          'timestamp': FieldValue.serverTimestamp(),
                        });

                        final coinRef = FirebaseFirestore.instance.doc('${AuthService.coinsPath}/${widget.coin.id}');
                        batch.set(coinRef, {
                          'image_verification_status': 'flagged',
                          'image_verification_reason': 'Tester reported $side image: $issueLabel. $comment',
                        }, SetOptions(merge: true));

                        await batch.commit();

                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Thank you! Image discrepancy logged successfully.'),
                              backgroundColor: _kRed,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          isSubmitting = false;
                        });
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not submit flag. Please try again.')),
                              backgroundColor: Colors.orange,
                            ),
                          );
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Submit Flag', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }  @override
  Widget build(BuildContext context) {
    final showFlag = AuthService.isBetaTester;
    final isSet = widget.coin.isSet;
    final referenceVisible = showsReferenceImageLabel(
          hasUserPhoto: _hasUserObv && !_userObvFailed,
          visibleUrl: _obvUrl,
          referenceUrl: _refObvUrl,
        ) ||
        showsReferenceImageLabel(
          hasUserPhoto: _hasUserRev && !_userRevFailed,
          visibleUrl: _revUrl,
          referenceUrl: _refRevUrl,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CoinImageTile(
          url: _obvUrl,
          label: isSet ? 'SET PHOTO' : 'OBV',
          heroTag: 'coin_obv_${widget.coin.id}',
          isLoading: _loadingRef,
          attribution: _attribution,
          isSet: isSet,
          onFlag: showFlag ? () => _reportImageError(context, 'obverse') : null,
          onImageError: (_hasUserObv && !_userObvFailed)
              ? () {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _userObvFailed) return;
                    setState(() {
                      _userObvFailed = true;
                      if (_refObvUrl.isNotEmpty) _obvUrl = _refObvUrl;
                    });
                  });
                }
              : null,
        ),
        if (!isSet) ...[
          const SizedBox(width: 8),
          _CoinImageTile(
            url: _revUrl,
            label: 'REV',
            heroTag: 'coin_rev_${widget.coin.id}',
            isLoading: _loadingRef,
            attribution: _attribution,
            isSet: false,
            onFlag: showFlag ? () => _reportImageError(context, 'reverse') : null,
            onImageError: (_hasUserRev && !_userRevFailed)
                ? () {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted || _userRevFailed) return;
                      setState(() {
                        _userRevFailed = true;
                        if (_refRevUrl.isNotEmpty) _revUrl = _refRevUrl;
                      });
                    });
                  }
                : null,
          ),
        ],
      ],
        ),
        if (referenceVisible)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(referenceImageLabel, style: TextStyle(fontSize: 11, color: Color(0xFF475569))),
          ),
      ],
    );
  }
}

class _CoinImageTile extends StatelessWidget {
  final String url;
  final String label;
  final String heroTag;
  final bool isLoading;
  final String? attribution;
  final bool isSet;
  final VoidCallback? onFlag;
  final VoidCallback? onImageError;
  const _CoinImageTile({
    required this.url,
    required this.label,
    required this.heroTag,
    this.isLoading = false,
    this.attribution,
    this.isSet = false,
    this.onFlag,
    this.onImageError,
  });

  @override
  Widget build(BuildContext context) {
    final width = isSet ? 180.0 : 120.0;
    const height = 120.0;
    return Stack(
      children: [
        GestureDetector(
          onTap: url.isNotEmpty ? () => _openZoom(context) : null,
          child: Hero(
            tag: heroTag,
            child: Container(
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: _kDark(context), // Background canvas
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: url.isNotEmpty ? const Color(0xFFC9A227).withAlpha(80) : Colors.white.withAlpha(30),
                  width: url.isNotEmpty ? 1.5 : 1.0,
                ),
                boxShadow: url.isNotEmpty
                    ? [
                        BoxShadow(
                          color: const Color(0xFFC9A227).withAlpha(50),
                          blurRadius: 14,
                          spreadRadius: 1,
                        )
                      ]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: isLoading && url.isEmpty
                    ? _skeleton()
                    : url.isNotEmpty
                        ? _buildImage(url, fit: BoxFit.contain)
                        : _placeholder(),
              ),
            ),
          ),
        ),
        if (onFlag != null && url.isNotEmpty)
          Positioned(
            bottom: 4,
            right: 4,
            child: GestureDetector(
              onTap: onFlag,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.flag,
                  color: Color(0xFFDC3545),
                  size: 14,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildImage(String url, {BoxFit fit = BoxFit.contain}) {
    if (url.startsWith('data:image')) {
      try {
        final comma = url.indexOf(',');
        final b64 = comma != -1 ? url.substring(comma + 1) : url;
        return Image.memory(
          base64Decode(b64),
          fit: fit,
          errorBuilder: (ctx, err, st) => _placeholder(),
        );
      } catch (_) {
        return _placeholder();
      }
    }
    return SignedStorageImage(
      url: url,
      fit: fit,
      placeholderBuilder: (_) => _skeleton(),
      errorBuilder: (_) {
        onImageError?.call();
        return _placeholder();
      },
    );
  }

  Widget _placeholder() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.monetization_on_outlined, size: 36, color: _kBrand.withAlpha(150)),
      const SizedBox(height: 4),
      Text(label, style: const TextStyle(color: Colors.white38, fontSize: 10)),
    ]),
  );

  Widget _skeleton() => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [Colors.white.withAlpha(8), Colors.white.withAlpha(20), Colors.white.withAlpha(8)],
        stops: [0.0, 0.5, 1.0],
      ),
    ),
  );

  void _openZoom(BuildContext context) {
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black87,
      barrierDismissible: true,
      pageBuilder: (ctx, anim, secondAnim) => GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Hero(
              tag: heroTag,
              child: InteractiveViewer(
                panEnabled: true,
                minScale: 0.5,
                maxScale: 5.0,
                child: _buildImage(url, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
      ),
    ));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GRADE BADGE
// ─────────────────────────────────────────────────────────────────────────────
class _GradeBadge extends StatelessWidget {
  final String grade;
  const _GradeBadge({required this.grade});

  @override
  Widget build(BuildContext context) {
    return GradeBadgeWidget(gradeCode: grade);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ACTION BUTTON
// ─────────────────────────────────────────────────────────────────────────────
class _ActionBtn extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final String label;
  final Color color;
  final dynamic onTap; // VoidCallback or Future Function()
  final bool loading;

  const _ActionBtn({
    super.key,
    this.icon,
    this.leading,
    required this.label,
    required this.color,
    required this.onTap,
    this.loading = false,
  }) : assert(icon != null || leading != null);

  @override
  Widget build(BuildContext context) {
    final bool isDisabled = onTap == null && !loading;
    return Opacity(
      opacity: isDisabled ? 0.4 : 1.0,
      child: InkWell(
        onTap: onTap == null ? null : () {
          final result = onTap();
          // Handle both sync and async taps
          if (result is Future) result.catchError((_) {});
        },
        borderRadius: BorderRadius.circular(8),
        hoverColor: color.withAlpha(25),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: color.withAlpha(15),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withAlpha(60), width: 1.0),
          ),
          child: loading
              ? SizedBox(width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: color))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  leading ?? Icon(icon!, size: 14, color: color),
                  const SizedBox(width: 5),
                  Text(label, style: TextStyle(color: color, fontSize: 12,
                      fontWeight: FontWeight.w600)),
                ]),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DETAILS TAB
// ─────────────────────────────────────────────────────────────────────────────
@visibleForTesting
class DetailsTab extends StatelessWidget {
  final CoinModel coin;
  final bool isInspectorMode;
  final Function(String fieldName, String currentValue) onInspectField;
  final MintProductMetadata? mintMetadata;

  const DetailsTab({
    super.key,
    required this.coin,
    this.isInspectorMode = false,
    required this.onInspectField,
    this.mintMetadata,
  });

  @override
  Widget build(BuildContext context) {
    final fields = <(String, String, bool)>[
      ('Year', coin.year.replaceAll(RegExp(r'\.0$'), ''), false),
      if (coin.mint.isNotEmpty) ('Mint Facility', coin.mint, false),
      ('Mint Mark', MintHelpers.formatMintMarkForDisplay(coin.mint, coin.mintMark), false),
      ('Denomination', _fmtDenomination(coin.denomination), false),
      ('Program / Series', coin.programSeries.isEmpty ? (coin.country.isNotEmpty && coin.country != 'United States' ? 'Standard Circulation' : '') : coin.programSeries, false),
      ('Theme / Subject', coin.themeSubject, false),
      ('Variety / Error', coin.variety, false),
      ('Condition', coin.condition, false),
      ('Strike Type', coin.strikeType, false),
      ('Holder Type', coin.holderType, false),
      ('Grading Service', coin.gradingService, false),
      ('Metal Content', coin.metalContent, false),
      ('Country', coin.country, false),
      ('Storage Location', coin.storageLocation, false),
      ('Quantity', coin.quantity.isNotEmpty ? coin.quantity : '1', false),
      if (mintMetadata != null) ...[
        if (mintMetadata!.productPriceUsd != null && mintMetadata!.productPriceUsd! > 0)
          ('Original U.S. Mint Issue Price', '\$${mintMetadata!.productPriceUsd!.toStringAsFixed(2)}', true),
        if (mintMetadata!.displayStatus.isNotEmpty)
          ('Mint Schedule Status', mintMetadata!.displayStatus, true),
        if (mintMetadata!.productAvailability?.isNotEmpty == true)
          ('Product Availability', mintMetadata!.productAvailability!, true),
        if (mintMetadata!.displayReleaseDate.isNotEmpty)
          ('Original Release Date', mintMetadata!.displayReleaseDate, true),
      ],
      ('Notes', coin.personalNotes, false),
    ].where((f) => f.$2.trim().isNotEmpty &&
        f.$2 != 'null' && f.$2 != 'N/A' && f.$2 != 'Ungraded').toList();

    if (fields.isEmpty) {
      return _emptyState(context, 'No details recorded yet.\nTap Edit to add information.');
    }

    final isSetItem = coin.isSet || (coin.setId != null && coin.setId!.isNotEmpty);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: fields.map((f) {
              final isAuditable = const ['Year', 'Mint Mark', 'Variety / Error', 'Denomination'].contains(f.$1);
              return _DetailTile(
                label: f.$1,
                value: f.$2,
                isMuted: f.$3,
                onInspect: (isInspectorMode && isAuditable)
                    ? () => onInspectField(f.$1, f.$2)
                    : null,
              );
            }).toList(),
          ),
          if (isSetItem) ...[
            const SizedBox(height: 24),
            const Divider(color: Colors.white12),
            const SizedBox(height: 16),
            if (coin.setContents != null && coin.setContents!.isNotEmpty)
              SetContentsPanel(data: coin.toFirestore())
            else if (coin.setId != null && coin.setId!.isNotEmpty)
              CoinSetViewer(setId: coin.setId!),
          ],
        ],
      ),
    );
  }
}
typedef _DetailsTab = DetailsTab;

// ─────────────────────────────────────────────────────────────────────────────
// FINANCIALS TAB
// ─────────────────────────────────────────────────────────────────────────────
class FinancialsTab extends StatelessWidget {
  final CoinModel coin;
  final Map<String, double> spotPrices;
  final Function(bool) onCacToggled;
  const FinancialsTab({
    super.key,
    required this.coin,
    required this.spotPrices,
    required this.onCacToggled,
  });

  @override
  Widget build(BuildContext context) {
    // ── Melt value: live-compute from spot prices when available ─────────────
    final liveMelt = spotPrices.isNotEmpty
        ? MeltValueService.compute(
            metalContent: coin.metalContent,
            denomination: coin.denomination,
            spotPrices: spotPrices,
            programSeries: coin.programSeries,
            themeSubject: coin.themeSubject,
            qty: int.tryParse(coin.quantity) ?? 1,
            coinData: coin.toFirestore(),
          )
        : null;
    final meltVal = liveMelt != null
        ? '\$${liveMelt.toStringAsFixed(2)}'
        : (spotPrices.isNotEmpty
            ? 'N/A'           // spot prices loaded but no precious metal
            : coin.meltValue); // no spot prices yet — show stored value
    final meltDisplay = meltVal.isEmpty ? 'Pending' : meltVal;

    // ── Melt formula breakdown ──────────────────────────────────────────────
    // Build human-readable formula: "1 oz coin, 99.9% silver × $60.30/oz = $60.30"
    String meltFormula = '';
    if (liveMelt != null && spotPrices.isNotEmpty) {
      final mc    = coin.metalContent.trim().toLowerCase();
      final denom = coin.denomination.trim().toLowerCase();
      final ag    = spotPrices['Silver'] ?? 0;
      final au    = spotPrices['Gold']   ?? 0;

      if (mc.contains('silver (99') || mc.contains('silver (999') ||
          (mc.contains('silver') && RegExp(r'9[0-9]\.\d+%').hasMatch(mc))) {
        meltFormula = ag > 0
            ? '1 troy oz coin, 99.9% silver × (silver spot \$${ag.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}'
            : '';
      } else if (mc.startsWith('90% silver')) {
        final ozMap = {'dime': 0.07234, 'quarter': 0.18084, 'half': 0.36169, 'half dollar': 0.36169, 'dollar': 0.77344};
        double? oz;
        for (final e in ozMap.entries) { if (denom.contains(e.key)) { oz = e.value; break; } }
        if (oz != null && ag > 0) {
          meltFormula = '${oz.toStringAsFixed(5)} troy oz Ag (90% silver) × (silver spot \$${ag.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}';
        }
      } else if (mc.startsWith('40% silver')) {
        const oz = 0.14792;
        if (ag > 0) meltFormula = '${oz.toStringAsFixed(5)} troy oz Ag (40% silver) × (silver spot \$${ag.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}';
      } else if (mc.startsWith('35% silver')) {
        const oz = 0.05626;
        if (ag > 0) meltFormula = '${oz.toStringAsFixed(5)} troy oz Ag (35% silver) × (silver spot \$${ag.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}';
      } else if (mc.contains('silver')) {
        final yr = int.tryParse(coin.year.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
        if (yr > 0 && yr <= 1964) {
          final ozMap = {'dime': 0.07234, 'quarter': 0.18084, 'half': 0.36169, 'half dollar': 0.36169, 'dollar': 0.77344};
          double? oz;
          for (final e in ozMap.entries) { if (denom.contains(e.key)) { oz = e.value; break; } }
          if (oz != null && ag > 0) {
            meltFormula = '${oz.toStringAsFixed(5)} troy oz Ag (90% silver) × (silver spot \$${ag.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}';
          }
        }
      } else if (mc.contains('gold')) {
        meltFormula = au > 0
            ? 'Gold content × (gold spot \$${au.toStringAsFixed(2)}/oz) = \$${liveMelt.toStringAsFixed(2)}'
            : '';
      }
    }

    // ── Spot prices: only show metals relevant to this coin ─────────────────
    // Silver coins → Silver only.  Gold coins → Gold only.  Others → all.
    final mc = coin.metalContent.trim().toLowerCase();
    final bool hasSilver = mc.contains('silver');
    final bool hasGold   = mc.contains('gold');
    final filteredSpot = Map<String, double>.fromEntries(
      spotPrices.entries.where((e) {
        final k = e.key.toLowerCase();
        if (hasSilver && !hasGold) return k == 'silver';
        if (hasGold && !hasSilver) return k == 'gold';
        return k == 'silver' || k == 'gold'; // mixed or unknown: silver + gold only
      }),
    );


    // ── EST. VALUE: the same label as cards, the table, and Recent. ─────
    final estLabel = CollectionValuationLabel.fromMap({
      'cpgRetail': coin.cpgRetail,
      'AI Estimated Value': coin.aiEstimatedValue,
    });
    final gCpg = coin.cpgRetail;
    final greysheetVal = gCpg > 0 ? gCpg : 0.0;
    final aiDisplay = estLabel.amountText;

    // Use the best numeric value for P&L calculation (fee-inclusive per-unit cost)
    final formattedBaseCost = CoinModel.formatDollarString(coin.purchaseCost);
    final bool isUkn = formattedBaseCost == 'UKN';
    final bool hasFee = !isUkn && coin.allocatedFees > 0;
    final purchaseAmt = isUkn
        ? 0.0
        : (hasFee ? coin.feeInclusiveUnitCost : coin.unitCostNumeric);
    final estAmt      = greysheetVal > 0 ? greysheetVal : _parseAiValue(coin.aiEstimatedValue);
    final profit      = estAmt - purchaseAmt;
    final profitPct   = purchaseAmt > 0 ? (profit / purchaseAmt * 100) : null;

    // Q3-Option-B + Q5-Option-1: empty/zero = face value ($0.00); UKN = above-face-unknown
    final costDisplay = isUkn
        ? 'UKN'
        : (hasFee
            ? '\$${coin.feeInclusiveUnitCost.toStringAsFixed(2)}'
            : formattedBaseCost);
    final String? costSubtext = hasFee
        ? '$formattedBaseCost + ${coin.formattedOrderFeeDetail}'
        : null;

    // Q5-Option-1: face value ($0.00) calculates P&L; UKN suppresses it
    final canCalcPL = !isUkn && estAmt > 0;

    final plDolStr = canCalcPL
        ? '${profit >= 0 ? '+' : '-'}\$${profit.abs().toStringAsFixed(2)}' : '—';
    final plPctStr = (canCalcPL && profitPct != null)
        ? '${profitPct >= 0 ? '+' : ''}${profitPct.toStringAsFixed(1)}%' : '—';
    final plColor  = canCalcPL ? (profit >= 0 ? _kGreen : _kRed) : _kSubtext(context);

    Widget metricBox(
      String label,
      String value,
      Color valueColor, {
      String? subtext,
      Key? subtextKey,
    }) =>
        Expanded(
      child: Semantics(
        label: '$label: $value',
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: _kSurface(context),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _kBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(
                  fontSize: 12, color: _kSubtext(context), letterSpacing: 0.5)),
              const SizedBox(height: 4),
              Text(value, style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600, color: valueColor),
                maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtext != null && subtext.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtext,
                  key: subtextKey,
                  style: TextStyle(fontSize: 11, color: _kSubtext(context)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Always-visible 4-metric summary ─────────────────────────────
          Text('Financial Summary',
              style: TextStyle(
                  fontSize: 12,
                  color: _kSubtext(context),
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600)),
          SizedBox(height: 8),
          Row(children: [
            metricBox(
              'ACQUISITION COST',
              costDisplay,
              _kText(context),
              subtext: costSubtext,
              subtextKey: const Key('acquisition_cost_fee_breakdown'),
            ),
            SizedBox(width: 8),
            metricBox(
              'EST. VALUE',
              aiDisplay,
              aiDisplay == '—' ? _kSubtext(context) : _kAccent(context),
              subtext: estLabel.isAiEstimate ? 'AI estimate' : null,
            ),
          ]),
          const SizedBox(height: 6),
          // ── Greysheet CPG attribution (per §4.4 & §4.5 of API license) ──
          GestureDetector(
            onTap: () async {
              final uri = Uri.parse('https://www.greysheet.com');
              if (await canLaunchUrl(uri)) launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            child: RichText(
              text: TextSpan(
                style: TextStyle(fontSize: 10, color: _kSubtext(context)),
                children: [
                  TextSpan(text: 'Coin, note & medal value estimate based on CPG data from '),
                  const TextSpan(
                    text: 'Greysheet',
                    style: TextStyle(
                      color: Color(0xFF60A5FA),
                      decoration: TextDecoration.underline,
                      decorationColor: Color(0xFF60A5FA),
                    ),
                  ),
                  if (coin.priceLastUpdated != null)
                    TextSpan(
                      text: ' (${_fmtPriceMonth(coin.priceLastUpdated!)})',
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            metricBox('PROFIT / LOSS', plDolStr, plColor),
            const SizedBox(width: 8),
            metricBox('PROFIT / LOSS %', plPctStr, plColor),
          ]),
          const SizedBox(height: 16),

          // ── Detail tiles ─────────────────────────────────────────────────
          Wrap(spacing: 12, runSpacing: 12, children: [
            if (coin.purchaseDate.isNotEmpty)
              _DetailTile(label: 'Purchase Date',  value: coin.purchaseDate),
            if (coin.retailer.isNotEmpty)
              _DetailTile(label: 'Retailer',        value: coin.retailer),
            if (coin.retailerItemNo.isNotEmpty)
              _DetailTile(label: 'Item No.',        value: coin.retailerItemNo),
          if (visibleInvoiceNumber(
                invoice: coin.retailerInvoiceNo,
                sku: coin.sku,
                mintProductId: coin.mintProductId,
              ) != null)
              _DetailTile(label: 'Invoice No.',     value: coin.retailerInvoiceNo),
          ]),

          // ── Melt Value card with formula ─────────────────────────────────
          SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: _kSurface(context),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kBorder(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Melt Value',
                  style: TextStyle(fontSize: 11, color: _kSubtext(context), letterSpacing: 0.4),
                ),
                SizedBox(height: 4),
                Text(
                  meltDisplay,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: _kText(context),
                    letterSpacing: -0.5,
                  ),
                ),
                if (meltFormula.isNotEmpty) ...[
                  SizedBox(height: 5),
                  Text(
                    '($meltFormula)',
                    style: TextStyle(
                      fontSize: 11,
                      color: _kSubtext(context),
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (filteredSpot.isNotEmpty) ...[
            const SizedBox(height: 16),
            _SpotPriceRow(spotPrices: filteredSpot),
          ],
          
          if (coin.gradingService.isNotEmpty) ...[
            SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder(context)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CAC Verification Check',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Does this physical NGC/PCGS holder have a green or gold CAC sticker? (Adds a 20%-50%+ premium to market Retail values).',
                          style: TextStyle(
                            fontSize: 12,
                            color: _kSubtext(context),
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Switch.adaptive(
                    value: coin.hasCac,
                    activeTrackColor: const Color(0xFF10B981).withValues(alpha: 0.5),
                    activeThumbColor: const Color(0xFF10B981),
                    onChanged: onCacToggled,
                  ),
                ],
              ),
            ),
          ],
          
          if (coin.greysheetGsid.isNotEmpty)
            _GreysheetPricingTable(
              gsid: coin.greysheetGsid,
              currentGrade: coin.condition,
              priceLastUpdated: coin.priceLastUpdated,
            ),
        ],
      ),
    );
  }

  double _parseAiValue(String raw) {
    if (raw.isEmpty || raw == 'Pending') return 0;
    // Normalise all dash variants and strip commas
    final norm = raw
        .replaceAll(',', '')
        .replaceAll('\u2013', '-')   // en-dash
        .replaceAll('\u2014', '-')   // em-dash
        .replaceAll('\u2012', '-');  // figure dash
    // Match any range: "$15-$25", "$15 - $25", "15-25", etc. allowing optional leading $ or non-digits on second part
    final rangeMatch = RegExp(r'(\d+\.?\d*)\s*-\s*[^0-9]*(\d+\.?\d*)').firstMatch(norm);
    if (rangeMatch != null) {
      final a = double.tryParse(rangeMatch.group(1)!) ?? 0.0;
      final b = double.tryParse(rangeMatch.group(2)!) ?? 0.0;
      final mid = (a + b) / 2;
      return mid > 100000 ? 0.0 : mid;   // sanity cap
    }
    final v = double.tryParse(norm.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;
    return v > 100000 ? 0.0 : v;          // sanity cap
  }
}


/// Formats a DateTime as "MMM yyyy" (e.g. "Jul 2026") for the Greysheet
/// CPG attribution line without requiring the intl package.
String _fmtPriceMonth(DateTime dt) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[dt.month - 1]} ${dt.year}';
}

class _GreysheetPricingTable extends StatefulWidget {
  final String gsid;
  final String currentGrade;
  final DateTime? priceLastUpdated;

  const _GreysheetPricingTable({
    required this.gsid,
    required this.currentGrade,
    this.priceLastUpdated,
  });

  @override
  State<_GreysheetPricingTable> createState() => _GreysheetPricingTableState();
}

class _GreysheetPricingTableState extends State<_GreysheetPricingTable> {
  bool _loading = true;
  List<dynamic> _pricing = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchPricing();
  }

  Future<void> _fetchPricing() async {
    try {
      final response = await HttpAuthClient.get(Uri.parse('$kApiBaseUrl/api/greysheet/pricing/${widget.gsid}'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (mounted) {
          setState(() {
            _pricing = data['pricing'] ?? [];
            _loading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _error = 'Failed to load pricing table';
            _loading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not load coin details. Please try again.');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_error != null || _pricing.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: Text(
          'No Greysheet pricing table available.',
          style: TextStyle(fontSize: 12, color: _kSubtext(context), fontStyle: FontStyle.italic),
        ),
      );
    }

    // Parse numeric grade for comparison (e.g. "MS65" -> 65)
    final gradeReg = RegExp(r'\d+');
    final match = gradeReg.firstMatch(widget.currentGrade);
    final targetGradeNo = match != null ? int.tryParse(match.group(0)!) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Greysheet Pricing Guide',
              style: TextStyle(
                fontSize: 12,
                color: _kSubtext(context),
                letterSpacing: 0.8,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              'GSID: #${widget.gsid}',
              style: TextStyle(
                fontSize: 11,
                color: _kSubtext(context),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        SizedBox(height: 8),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: _kSurface(context),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _kBorder(context)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 24,
              horizontalMargin: 12,
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 36,
              columns: [
                DataColumn(label: Text('Grade', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: _kText(context)))),
                DataColumn(label: Text('Red Book (CPG® Retail)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: _kText(context)))),
                DataColumn(label: Text('PCGS® Guide', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: _kText(context)))),
                DataColumn(label: Text('NGC® Guide', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: _kText(context)))),
                DataColumn(label: Text('Blue Book', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: _kText(context)))),
              ],
              rows: _pricing.map<DataRow>((p) {
                final gradeLabel = p['GradeLabel'] ?? '—';
                final cpgVal = p['CpgVal'] ?? p['cpg_retail'] ?? '—';
                final pcgsVal = p['PcgsVal'] ?? p['pcgs_value'] ?? '—';
                final ngcVal = p['NgcVal'] ?? p['ngc_value'] ?? '—';
                final blueBookVal = p['BlueBookVal'] ?? p['blue_book_value'] ?? '—';
                final isCac = p['IsCac'] ?? p['cac_premium_flag'] ?? false;
                final gradeNo = p['Grade'] as int?;

                final isCurrent = gradeNo != null && gradeNo == targetGradeNo && !isCac;

                return DataRow(
                  selected: isCurrent,
                  color: WidgetStateProperty.resolveWith<Color?>((states) {
                    if (isCurrent) return _kAccent(context).withAlpha(20);
                    return null;
                  }),
                  cells: [
                    DataCell(Text(
                      '$gradeLabel${isCac ? " (CAC)" : ""}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                        color: isCurrent ? _kAccent(context) : _kText(context),
                      ),
                    )),
                    DataCell(Text(
                      cpgVal.toString().isEmpty || cpgVal.toString() == '0' ? '—' : '\$$cpgVal',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                        color: isCurrent ? _kAccent(context) : _kText(context),
                      ),
                    )),
                    DataCell(Text(
                      pcgsVal.toString().isEmpty || pcgsVal.toString() == '0' ? '—' : '\$$pcgsVal',
                      style: TextStyle(
                        fontSize: 12,
                        color: _kText(context),
                      ),
                    )),
                    DataCell(Text(
                      ngcVal.toString().isEmpty || ngcVal.toString() == '0' ? '—' : '\$$ngcVal',
                      style: TextStyle(
                        fontSize: 12,
                        color: _kText(context),
                      ),
                    )),
                    DataCell(Text(
                      blueBookVal.toString().isEmpty || blueBookVal.toString() == '0' ? '—' : '\$$blueBookVal',
                      style: TextStyle(
                        fontSize: 12,
                        color: _kText(context),
                      ),
                    )),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // ── Compliant Attribution Footnote (§4.4 / §4.5 of CDN API license) ──────
        GestureDetector(
          onTap: () async {
            final uri = Uri.parse('https://www.greysheet.com');
            if (await canLaunchUrl(uri)) launchUrl(uri, mode: LaunchMode.externalApplication);
          },
          child: RichText(
            text: TextSpan(
              style: TextStyle(fontSize: 10, color: _kSubtext(context), fontStyle: FontStyle.italic),
              children: [
                const TextSpan(text: 'Coin, note & medal value estimates based on Red Book / CPG® Retail data from '),
                const TextSpan(
                  text: 'Greysheet.com',
                  style: TextStyle(
                    color: Color(0xFF60A5FA),
                    decoration: TextDecoration.underline,
                    decorationColor: Color(0xFF60A5FA),
                  ),
                ),
                if (widget.priceLastUpdated != null)
                  TextSpan(
                    text: ' (Refreshed ${_fmtPriceMonth(widget.priceLastUpdated!)})',
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


class _SpotPriceRow extends StatelessWidget {
  final Map<String, double> spotPrices;
  const _SpotPriceRow({required this.spotPrices});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kSurface(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Live Spot Prices', style: TextStyle(
            fontSize: 11, color: _kSubtext(context), fontWeight: FontWeight.w600)),
          SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 6,
            children: spotPrices.entries.map((e) => Text(
              '${e.key}: \$${e.value.toStringAsFixed(2)}/oz',
              style: TextStyle(fontSize: 12, color: _kText(context)),
            )).toList(),
          ),
        ],
      ),
    );
  }
}

typedef _FinancialsTab = FinancialsTab;

// ─────────────────────────────────────────────────────────────────────────────
// PROVENANCE TAB
// ─────────────────────────────────────────────────────────────────────────────
class ProvenanceTab extends StatefulWidget {
  final CoinModel coin;
  final bool skipFirestoreRefresh;
  const ProvenanceTab({
    super.key,
    required this.coin,
    this.skipFirestoreRefresh = false,
  });
  @override
  State<ProvenanceTab> createState() => _ProvenanceTabState();
}

typedef _ProvenanceTab = ProvenanceTab;

class _ProvenanceTabState extends State<ProvenanceTab> {
  CoinModel? _freshCoin;

  @override
  void initState() {
    super.initState();
    if (!widget.skipFirestoreRefresh) {
      _fetchFresh();
    }
  }

  Future<void> _fetchFresh() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .doc(widget.coin.id)
          .get(const GetOptions(source: Source.server)); // always from server
      if (mounted && doc.exists) {
        setState(() => _freshCoin = CoinModel.fromFirestore(doc));
      }
    } catch (_) {
      // fall through — use widget.coin as fallback
    }
  }

  @override
  Widget build(BuildContext context) {
    final coin = _freshCoin ?? widget.coin;
    final formattedBaseCost = CoinModel.formatDollarString(coin.purchaseCost);
    final hasNonZeroCost = coin.purchaseCost.isNotEmpty &&
        formattedBaseCost != r'$0.00' &&
        formattedBaseCost.isNotEmpty;
    final hasAcquisition = coin.retailer.isNotEmpty ||
        coin.retailerInvoiceNo.isNotEmpty ||
        coin.retailerItemNo.isNotEmpty ||
        coin.purchaseDate.isNotEmpty ||
        hasNonZeroCost ||
        coin.allocatedFees > 0;
    final hasCert = coin.certificationNumber.isNotEmpty ||
        coin.gradingService.isNotEmpty;
    final hasStorage = coin.storageLocation.isNotEmpty;
    final hasNotes = coin.personalNotes.isNotEmpty;
    final hasRef = coin.personalRef.isNotEmpty;
    final hasDesc = coin.originalDescription.isNotEmpty;
    // Show Record Source whenever source_file or import metadata is non-empty (not just Binder Scan)
    final hasScanOrigin  = coin.source == 'Binder Scan' && coin.sourceFile.isNotEmpty;
    final batchLabel = CoinDetailScreen.formatImportBatchLabel(
      coin.importBatch,
      coin.importSessionId,
      purchaseDate: coin.purchaseDate,
    );
    final hasImportSource = !hasScanOrigin &&
        (coin.sourceFile.isNotEmpty || batchLabel.isNotEmpty);
    final hasPaperTrail  = coin.receiptId.isNotEmpty;
    final hasLotCard     = coin.lotNumber.isNotEmpty || coin.sourceFilenames.isNotEmpty;
    final addedSentence = provenanceAddedSentence(
      added: coin.timestamp,
      purchaseDate: coin.purchaseDate,
      source: coin.source,
      sourceFile: coin.sourceFile,
      importBatch: coin.importBatch,
    );
    final hasAny = addedSentence != null || hasAcquisition || hasCert || hasStorage || hasNotes ||
        hasRef || hasDesc || hasScanOrigin || hasImportSource || hasPaperTrail || hasLotCard;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (addedSentence != null)
            _ProvenanceRow(
              icon: Icons.event_available_outlined,
              label: 'Added',
              value: addedSentence,
            ),

          if (hasLotCard) ...[
            const SizedBox(height: 8),
            _ProvenanceRow(
              icon: Icons.style_outlined,
              label: 'Physical Lot Card',
              value: coin.lotItemId.isNotEmpty && coin.lotItemId != coin.lotNumber
                  ? 'Lot #${coin.lotNumber} (${coin.lotItemId})'
                  : (coin.lotNumber.isNotEmpty ? 'Lot #${coin.lotNumber}' : 'Linked SD Photos'),
            ),
            if (coin.sourceFilenames.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final fn in coin.sourceFilenames)
                    Chip(
                      label: Text(fn, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
          ],

          // ── Acquisition / Purchase Record ───────────────────────────────
          if (hasAcquisition) ...[
            _SectionHeader('Acquisition'),
            SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kBorder(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (coin.retailer.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.storefront_outlined,
                      label: 'Retailer',
                      value: coin.retailer,
                    ),
                  if (coin.purchaseDate.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.calendar_today_outlined,
                      label: 'Purchase Date',
                      value: coin.purchaseDate,
                    ),
                  if (hasNonZeroCost)
                    _ProvenanceRow(
                      icon: Icons.attach_money_outlined,
                      label: 'Purchase Cost',
                      value: (coin.effectiveQuantity > 1 && coin.unitCostNumeric > 0)
                          ? '$formattedBaseCost ($formattedBaseCost x ${coin.effectiveQuantity} = \$${(coin.unitCostNumeric * coin.effectiveQuantity).toStringAsFixed(2)})'
                          : formattedBaseCost,
                    ),
                  if (coin.allocatedFees > 0) ...[
                    _ProvenanceRow(
                      icon: Icons.local_shipping_outlined,
                      label: 'Shipping / Order Fee',
                      value: coin.formattedOrderFeeDetail,
                    ),
                    _ProvenanceRow(
                      icon: Icons.payments_outlined,
                      label: 'Total Landed Cost',
                      value: coin.effectiveQuantity > 1
                          ? '\$${coin.totalLandedOrderCost.toStringAsFixed(2)} (\$${coin.feeInclusiveUnitCost.toStringAsFixed(2)}/ea)'
                          : '\$${coin.totalLandedOrderCost.toStringAsFixed(2)}',
                    ),
                  ],
                  if (visibleInvoiceNumber(
                        invoice: coin.retailerInvoiceNo,
                        sku: coin.sku,
                        mintProductId: coin.mintProductId,
                      ) != null)
                    _ProvenanceRow(
                      icon: Icons.receipt_outlined,
                      label: 'Invoice No.',
                      value: coin.retailerInvoiceNo,
                    ),
                  if (coin.retailerItemNo.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.tag_outlined,
                      label: 'Item No.',
                      value: coin.retailerItemNo,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // ── Certification ───────────────────────────────────────
          if (hasCert) ...[
            _SectionHeader('Certification'),
            const SizedBox(height: 8),
            _CertCard(coin: coin),
            const SizedBox(height: 16),
          ],

          // ── Storage ────────────────────────────────────────────
          if (hasStorage) ...[
            _SectionHeader('Storage'),
            SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kBorder(context)),
              ),
              child: _ProvenanceRow(
                icon: Icons.lock_outline,
                label: 'Location',
                value: coin.storageLocation,
              ),
            ),
            const SizedBox(height: 16),
          ],

          // ── Personal Notes ───────────────────────────────────
          if (hasNotes) ...[
            _SectionHeader('Personal Notes'),
            SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kAccent(context).withAlpha(15),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccent(context).withAlpha(50)),
              ),
              child: GlossaryTooltipWrapper(
                text: coin.personalNotes,
                style: TextStyle(fontSize: 13, color: _kText(context),
                    fontStyle: FontStyle.italic, height: 1.5),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // ── Personal Reference ──────────────────────────────
          if (hasRef)
            Wrap(spacing: 12, runSpacing: 12, children: [
              _DetailTile(label: 'Personal Ref.', value: coin.personalRef),
            ]),

          // ── Original Seller Description ──────────────────────
          if (hasDesc) ...[
            const SizedBox(height: 16),
            _SectionHeader('Original Seller Description'),
            SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kBorder(context)),
              ),
              child: GlossaryTooltipWrapper(
                text: coin.originalDescription,
                style: TextStyle(fontSize: 12, color: _kSubtext(context), height: 1.5),
              ),
            ),
          ],

          // ── Scan Origin (Binder Scan coins only) ─────────────────────────────
          if (hasScanOrigin) ...[
            const SizedBox(height: 16),
            _SectionHeader('Scan Origin'),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withAlpha(12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: const Color(0xFF6366F1).withAlpha(50)),
              ),
              child: Column(children: [
                _ProvenanceRow(
                  icon: Icons.document_scanner_outlined,
                  label: 'Source',
                  value: coin.source,
                ),
                _ProvenanceRow(
                  icon: Icons.qr_code_outlined,
                  label: 'Scan ID',
                  value: coin.sourceFile.length > 16
                      ? '${coin.sourceFile.substring(0, 8)}…${coin.sourceFile.substring(coin.sourceFile.length - 4)}'
                      : coin.sourceFile,
                ),
                if (coin.binderDocId.isNotEmpty)
                  _ProvenanceRow(
                    icon: Icons.folder_outlined,
                    label: 'Binder Doc',
                    value: coin.binderDocId.length > 16
                        ? '${coin.binderDocId.substring(0, 8)}…${coin.binderDocId.substring(coin.binderDocId.length - 4)}'
                        : coin.binderDocId,
                  ),
              ]),
            ),
          ],

          // ── Import Source (PDF Invoice / Spreadsheet / Crosscheck) ───────────
          if (hasImportSource) ...[
            const SizedBox(height: 16),
            _SectionHeader('Record Source'),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withAlpha(12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF6366F1).withAlpha(50)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  if (coin.sourceFile.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.insert_drive_file_outlined,
                      label: 'Source File',
                      // Show only the human-readable filename:
                      // 1. Strip GCS path prefix (everything up to last '/')
                      // 2. Strip UUID prefix if present (e.g. "uuid_Scan_..." → "Scan_...")
                      value: () {
                        final raw = coin.sourceFile;
                        final slash = raw.lastIndexOf('/');
                        String name = slash >= 0 ? raw.substring(slash + 1) : raw;
                        // Strip leading UUID pattern: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx_
                        final uuidRe = RegExp(
                            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}_',
                            caseSensitive: false);
                        name = name.replaceFirst(uuidRe, '');
                        return name;
                      }(),
                    ),

                  if (coin.source.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.input_outlined,
                      label: 'Import Type',
                      value: CoinDetailScreen.formatImportTypeLabel(coin.source),
                    ),
                  if (batchLabel.isNotEmpty)
                    _ProvenanceRow(
                      icon: Icons.tag_outlined,
                      label: 'Import Batch',
                      value: batchLabel,
                    ),
                ],
              ),
            ),
          ],

          // ── Paper Trail (Bulk Import / PDF Invoice) ──────────────────────────
          if (hasPaperTrail) ...[
            const SizedBox(height: 16),
            _SectionHeader('Paper Trail'),
            const SizedBox(height: 8),
            _PaperTrailCard(coin: coin),
          ],

          if (!hasAny)
            _emptyState(context, 
              'No provenance information recorded yet.\n\n'
              'Add acquisition details via Edit — retailer, invoice number, '
              'purchase date and cost, storage location, and personal notes.'
            ),
        ],
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// PROVENANCE ROW HELPER
// ─────────────────────────────────────────────────────────────────────────────
class _ProvenanceRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _ProvenanceRow({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 15, color: _kAccent(context)),
        SizedBox(width: 8),
        SizedBox(
          width: 110,
          child: Text('$label:', style: TextStyle(
            fontSize: 12, color: _kSubtext(context), fontWeight: FontWeight.w500)),
        ),
        Expanded(
          child: Text(value, style: TextStyle(
            fontSize: 13, color: _kText(context), fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CERT CARD
// ─────────────────────────────────────────────────────────────────────────────
class _CertCard extends StatelessWidget {
  final CoinModel coin;
  const _CertCard({required this.coin});

  @override
  Widget build(BuildContext context) {
    final verifyUrl = coin.getVerificationUrl();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSurface(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kBorder(context)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (coin.gradingService.isNotEmpty)
          Row(children: [
            Icon(Icons.verified_outlined, size: 16, color: _kAccent(context)),
            SizedBox(width: 6),
            Text(coin.gradingService,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: _kText(context))),
          ]),
        if (coin.certificationNumber.isNotEmpty) ...[
          SizedBox(height: 6),
          Row(children: [
            Text('Cert #: ', style: TextStyle(fontSize: 12, color: _kSubtext(context))),
            Text(coin.certificationNumber,
              style: TextStyle(fontSize: 12, color: _kText(context), fontWeight: FontWeight.w600)),
            const Spacer(),
            if (verifyUrl != null)
              GestureDetector(
                onTap: () => launchUrl(Uri.parse(verifyUrl),
                    mode: LaunchMode.externalApplication),
                child: Row(children: [
                  Text('Verify →', style: TextStyle(
                    fontSize: 11, color: _kAccent(context), fontWeight: FontWeight.w600)),
                  SizedBox(width: 2),
                  Icon(Icons.open_in_new, size: 12, color: _kAccent(context)),
                ]),
              ),
          ]),
        ],
      ]),
    );
  }
}


// ─────────────────────────────────────────────────────────────────────────────
// PAPER TRAIL CARD
// ─────────────────────────────────────────────────────────────────────────────
class _PaperTrailCard extends StatefulWidget {
  final CoinModel coin;
  const _PaperTrailCard({required this.coin});
  @override
  State<_PaperTrailCard> createState() => _PaperTrailCardState();
}

class _PaperTrailCardState extends State<_PaperTrailCard> {
  bool _loading = false;
  String? _error;

  static const _kAmber = Color(0xFFF59E0B);
  static const _kAmberBg = Color(0xFFFFFBEB);
  static const _kAmberBorder = Color(0xFFFDE68A);

  Future<void> _viewOriginal() async {
    if (_loading) return;
    setState(() { _loading = true; _error = null; });

    try {
      final userEmail = AuthService.userEmail;
      final receiptId = widget.coin.receiptId;
      final apiBase = kApiBaseUrl;
      final url = Uri.parse(
        '$apiBase/api/receipts/${Uri.encodeComponent(userEmail)}/$receiptId/view_url',
      );

      final resp = await HttpAuthClient.get(url);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final signedUrl = data['signed_url'] as String?;
        if (signedUrl != null && signedUrl.isNotEmpty) {
          final targetUrl = signedUrl.startsWith('http')
              ? signedUrl
              : '$apiBase$signedUrl';
          await launchUrl(Uri.parse(targetUrl),
              mode: LaunchMode.externalApplication);
        } else {
          setState(() => _error = 'No URL returned from server.');
        }
      } else {
        setState(() => _error = 'Server error ${resp.statusCode}.');
      }
    } catch (e) {
      setState(() => _error = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not open receipt. Please try again.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final paperTrailSummary = CoinDetailScreen.formatPaperTrailSummary(widget.coin);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kAmberBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kAmberBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.receipt_long_outlined, size: 16, color: _kAmber),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Original Invoice on File',
              style: const TextStyle(
                fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF92400E))),
          ),
        ]),
        const SizedBox(height: 6),
        Text(paperTrailSummary,
          style: const TextStyle(fontSize: 12, color: Color(0xFF78350F))),
        const SizedBox(height: 10),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_error!, style: const TextStyle(fontSize: 11, color: _kRed)),
          ),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _loading ? null : _viewOriginal,
            icon: _loading
                ? const SizedBox(
                    width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: _kAmber))
                : const Icon(Icons.open_in_new, size: 14, color: _kAmber),
            label: Text(_loading ? 'Opening…' : 'View Original Receipt',
              style: const TextStyle(fontSize: 12, color: _kAmber,
                  fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: _kAmber),
              padding: const EdgeInsets.symmetric(vertical: 8),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
            ),
          ),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AI INSIGHTS TAB
// ─────────────────────────────────────────────────────────────────────────────
class _AiInsightsTab extends StatelessWidget {
  final bool loading;
  final bool loaded;
  final String insight;
  final String? error;
  final String? fallbackNotice;
  final VoidCallback onRetry;
  final VoidCallback onOpenChat;

  const _AiInsightsTab({
    required this.loading,
    required this.loaded,
    required this.insight,
    this.error,
    this.fallbackNotice,
    required this.onRetry,
    required this.onOpenChat,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [

          if (!loaded && !loading) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [_kAccent(context).withAlpha(25), _kBrand.withAlpha(15)],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kAccent(context).withAlpha(60)),
              ),
              child: Column(children: [
                const MorganOwlAvatar(
                  size: 44,
                  borderWidth: 1.5,
                  borderColor: Color(0xFFC9A227),
                ),
                SizedBox(height: 10),
                Text('AI Insights', style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold, color: _kText(context))),
                SizedBox(height: 6),
                Text(
                  'Get a Gemini-powered collector\'s analysis of this coin — '
                  'historical context, rarity, and what makes it special.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: _kSubtext(context), height: 1.5),
                ),
                SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: onRetry,
                  icon: Icon(Icons.auto_awesome, size: 16),
                  label: Text('Generate Insight'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kAccent(context),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  ),
                ),
              ]),
            ),
          ],

          if (loading) ...[
            SizedBox(height: 40),
            Center(child: Column(children: [
              CircularProgressIndicator(color: _kAccent(context)),
              SizedBox(height: 16),
              Text('Analysing this coin...', style: TextStyle(color: _kSubtext(context))),
            ])),
          ],

          if (loaded && insight.isNotEmpty) ...[
            if (fallbackNotice != null && fallbackNotice!.isNotEmpty)
              Container(
                key: const Key('ai_insight_fallback_notice'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFD97706)),
                ),
                child: Text(
                  fallbackNotice!,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF78350F)),
                ),
              ),
            if (error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _kRed.withAlpha(20),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(error!, style: TextStyle(fontSize: 11, color: _kRed)),
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder(context)),
                boxShadow: [BoxShadow(
                  color: Colors.black.withAlpha(15), blurRadius: 8, offset: Offset(0, 2)
                )],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.auto_awesome, size: 14, color: _kAccent(context)),
                  SizedBox(width: 6),
                  Text('AI Numismatic Deepdive',
                    style: TextStyle(fontSize: 11, color: _kAccent(context), fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: 12),
                // Render as markdown — gives bold headers, bullets, numbered lists
                MarkdownBody(
                  data: insight,
                  styleSheet: MarkdownStyleSheet(
                    p: TextStyle(fontSize: 14, color: _kText(context), height: 1.7),
                    h1: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: _kText(context), height: 2.0),
                    h2: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: _kText(context), height: 2.0),
                    h3: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: _kText(context), height: 1.8),
                    strong: TextStyle(fontWeight: FontWeight.bold, color: _kText(context)),
                    listBullet: TextStyle(fontSize: 14, color: _kText(context), height: 1.7),
                    blockquoteDecoration: BoxDecoration(
                      color: _kAccent(context).withAlpha(20),
                      borderRadius: BorderRadius.circular(4),
                      border: Border(left: BorderSide(color: _kAccent(context), width: 3)),
                    ),
                    code: TextStyle(fontSize: 13, backgroundColor: _kBg(context), color: _kText(context)),
                  ),
                  onTapLink: (text, href, title) {
                    if (href != null) {
                      launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
                    }
                  },
                ),
              ]),
            ),
            SizedBox(height: 16),
            Row(children: [
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: Icon(Icons.refresh, size: 14),
                label: Text('Regenerate'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kSubtext(context),
                  side: BorderSide(color: _kBorder(context)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: onOpenChat,
                icon: const MorganOwlAvatar(size: 16),
                label: const Text('Ask follow-up in AI Chat'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kBrand,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// HISTORY TAB — Historical Background & Mintage Significance
// ─────────────────────────────────────────────────────────────────────────────
class _HistoryTab extends StatelessWidget {
  final CoinModel coin;
  const _HistoryTab({required this.coin});

  @override
  Widget build(BuildContext context) {
    final title = coin.programSeries.isNotEmpty
        ? coin.programSeries
        : (coin.themeSubject.isNotEmpty ? coin.themeSubject : coin.denomination);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _kSurface(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBorder(context)),
            ),
            child: Row(
              children: [
                Icon(Icons.history_edu_outlined, color: _kAccent(context), size: 28),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Historical & Numismatic Background',
                        style: TextStyle(
                          color: _kText(context),
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Contextual history, mintage era, and design origin for $title.',
                        style: TextStyle(color: _kSubtext(context), fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: _kSurface(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBorder(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${coin.year} ${MintHelpers.formatMintMarkForDisplay(coin.mint, coin.mintMark, compact: true)} ${coin.denomination}',
                  style: TextStyle(
                    color: _kAccent(context),
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 12),
                Text(
                  'This issue represents an important piece of ${coin.country.isNotEmpty ? coin.country : 'numismatic'} coinage history. '
                  'Minted in ${coin.year.isNotEmpty ? coin.year : 'its era'}${coin.mint.isNotEmpty ? ' at the ${coin.mint} Mint facility' : (coin.mintMark.isNotEmpty ? ' with mint mark ${coin.mintMark}' : '')}, '
                  'it was struck in ${coin.metalContent.isNotEmpty ? coin.metalContent : 'standard coinage metal'}. '
                  '${coin.programSeries.isNotEmpty ? 'Part of the canonical ${coin.programSeries} series.' : ''}',
                  style: TextStyle(
                    color: _kText(context),
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LEGISLATION TAB — Founding Acts & Congressional Legislation via Congress.gov
// ─────────────────────────────────────────────────────────────────────────────
class _LegislationTab extends StatefulWidget {
  final CoinModel coin;
  const _LegislationTab({required this.coin});

  @override
  State<_LegislationTab> createState() => _LegislationTabState();
}

class _LegislationTabState extends State<_LegislationTab> {
  Map<String, dynamic>? _laws;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('metadata')
          .doc('coin_legislation')
          .get();
      if (mounted) {
        setState(() {
          _laws = snap.data()?['laws'] as Map<String, dynamic>?;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const Map<String, Map<String, dynamic>> _kDefaultLaws = {
    '110-456': {
      'title': 'America’s Beautiful National Parks Quarter Dollar Coin Act of 2008',
      'name': 'America’s Beautiful National Parks Quarter Dollar Coin Act of 2008',
      'public_law': '110-456',
      'bill_number': 'H.R. 6184',
      'statute_citation': '122 Stat. 5038 (31 U.S.C. § 5112(t))',
      'enacted': 'December 23, 2008',
      'congress': '110th Congress (2007–2008)',
      'chamber': 'House / Senate',
      'actions_count': 8,
      'congress_url': 'https://www.congress.gov/bill/110th-congress/house-bill/6184',
      'description': 'Authorized the United States Mint to issue 56 quarter dollar coins honoring national parks and sites across all 50 states, DC, and 5 US territories from 2010 through 2021.',
    },
    '105-124': {
      'title': '50 States Commemorative Coin Program Act',
      'name': '50 States Commemorative Coin Program Act',
      'public_law': '105-124',
      'bill_number': 'H.R. 2414',
      'statute_citation': '111 Stat. 2534 (31 U.S.C. § 5112(k))',
      'enacted': 'December 1, 1997',
      'congress': '105th Congress (1997–1998)',
      'chamber': 'House / Senate',
      'actions_count': 12,
      'congress_url': 'https://www.congress.gov/bill/105th-congress/house-bill/2414',
      'description': 'Authorized a 10-year circulating commemorative coin program honoring each of the 50 United States (1999–2008).',
    },
    '110-161': {
      'title': 'District of Columbia and United States Territories Circulating Quarter Dollar Program Act',
      'name': 'Consolidated Appropriations Act, 2008 (Div. D, Title VI, § 622 — DC & Territories Quarters)',
      'public_law': '110-161',
      'bill_number': 'H.R. 2764',
      'statute_citation': '121 Stat. 2014 (31 U.S.C. § 5112(r))',
      'enacted': 'December 26, 2007',
      'congress': '110th Congress (2007–2008)',
      'chamber': 'House / Senate',
      'actions_count': 15,
      'congress_url': 'https://www.congress.gov/bill/110th-congress/house-bill/2764',
      'description': 'Authorized 6 quarter dollars issued in 2009 honoring the District of Columbia, Puerto Rico, Guam, American Samoa, the U.S. Virgin Islands, and the Northern Mariana Islands.',
    },
    '116-330': {
      'title': 'Circulating Collectible Coin Redesign Act of 2020',
      'name': 'Circulating Collectible Coin Redesign Act of 2020 (Semiquincentennial & AWQ)',
      'public_law': '116-330',
      'bill_number': 'H.R. 1923',
      'statute_citation': '134 Stat. 5101 (31 U.S.C. § 5112)',
      'enacted': 'January 13, 2021',
      'congress': '116th Congress (2019–2020)',
      'chamber': 'House / Senate',
      'actions_count': 9,
      'congress_url': 'https://www.congress.gov/bill/116th-congress/house-bill/1923',
      'description': 'Authorized redesign of circulating coins including 2022-2025 American Women Quarters, 2026 Semiquincentennial (250th Anniversary) coins, and youth sports commemoratives.',
    },
    '115-197': {
      'title': 'American Innovation \$1 Coin Act',
      'name': 'American Innovation \$1 Coin Act',
      'public_law': '115-197',
      'bill_number': 'H.R. 770',
      'statute_citation': '132 Stat. 1515 (31 U.S.C. § 5112(w))',
      'enacted': 'July 20, 2018',
      'congress': '115th Congress (2017–2018)',
      'chamber': 'House / Senate',
      'actions_count': 7,
      'congress_url': 'https://www.congress.gov/bill/115th-congress/house-bill/770',
      'description': 'Authorized a four-coin-per-year \$1 series from 2019 through 2032 celebrating American innovation and innovators from each State and territory.',
    },
    '101-585': {
      'title': 'Silver Coin Proof Sets Act',
      'name': 'Silver Coin Proof Sets Act',
      'public_law': '101-585',
      'bill_number': 'H.R. 5050',
      'statute_citation': '104 Stat. 2874 (31 U.S.C. § 5132(a))',
      'enacted': 'November 15, 1990',
      'congress': '101st Congress (1989–1990)',
      'chamber': 'House / Senate',
      'actions_count': 6,
      'congress_url': 'https://www.congress.gov/bill/101st-congress/house-bill/5050',
      'description': 'Authorized the Director of the Mint to prepare and mint proof sets containing 90 percent silver dimes, quarters, and half dollars.',
    },
  };

  /// Maps a coin's programSeries + denomination to a founding law key.
  /// Returns the key string (e.g. '105-124') or null if not matched.
  String? _matchLawKey() {
    final series = widget.coin.programSeries.toLowerCase();
    final denom  = widget.coin.denomination.toLowerCase();
    final theme  = widget.coin.themeSubject.toLowerCase();

    if (series.contains('state quarter') || series.contains('50 state') ||
        series.contains('statehood quarter')) {
      return '105-124';
    }
    if ((series.contains('america') && series.contains('beautiful')) || series.contains('atb') || series.contains('national park')) {
      return '110-456';
    }
    if (series.contains('territor') || series.contains('district of columbia') || series.contains('dc &') || series.contains('dc and')) {
      return '110-161';
    }
    if (series.contains('women quarter') || series.contains('american women') ||
        series.contains('semiquincentennial') || series.contains('250th') ||
        theme.contains('semiquincentennial') || theme.contains('250th')) {
      return '116-330';
    }
    if (series.contains('innovation') || theme.contains('innovation')) {
      return '115-197';
    }
    if (series.contains('silver proof set') || theme.contains('silver proof set') ||
        (series.contains('proof set') && series.contains('silver'))) {
      return '101-585';
    }
    if (series.contains('presidential dollar') || series.contains('president dollar')) {
      return '109-145';
    }
    if (series.contains('silver eagle') || series.contains('american silver eagle') ||
        series.contains('gold eagle')) {
      return '99-61';
    }
    if (series.contains('susan b') || series.contains('anthony'))      return '95-447';
    if (series.contains('eisenhower'))                                 return '91-607';
    if (series.contains('march of dimes') || theme.contains('march of dimes')) {
      return '112-209';
    }
    if (series.contains('sacagawea') || series.contains('native american dollar')) {
      return '106-445';
    }
    // Coinage Act 1965: affected all silver coins — halves, quarters, dimes
    if (denom.contains('half dollar') || denom.contains('quarter') ||
        denom.contains('dime')) {
      return '89-81';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(color: _kAccent(context)),
        ),
      );
    }

    final lawKey = _matchLawKey();
    Map<String, dynamic>? law;
    if (lawKey != null) {
      if (_laws != null && _laws![lawKey] != null) {
        law = _laws![lawKey] as Map<String, dynamic>?;
      }
      law ??= _kDefaultLaws[lawKey];
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Section header ──────────────────────────────────────────────
          Row(children: [
            Icon(Icons.account_balance, size: 16, color: _kAccent(context)),
            SizedBox(width: 8),
            Text('Founding Legislation',
                style: TextStyle(fontSize: 13, color: _kSubtext(context),
                    letterSpacing: 0.8, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),

          if (law != null) ...[
            // ── Law card ──────────────────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder(context)),
                boxShadow: [BoxShadow(
                  color: Colors.black.withAlpha(15),
                  blurRadius: 8, offset: const Offset(0, 2),
                )],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Public Law badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _kAccent(context).withAlpha(22),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _kAccent(context).withAlpha(60)),
                  ),
                  child: Text('Public Law ${law['public_law'] ?? lawKey}',
                      style: TextStyle(fontSize: 11, color: _kAccent(context),
                          fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                ),
                const SizedBox(height: 12),

                // Law title
                Text(law['name'] ?? '',
                    style: TextStyle(fontSize: 16,
                        fontWeight: FontWeight.bold, color: _kText(context), height: 1.4)),
                const SizedBox(height: 12),

                // Metadata rows
                _HistoryRow(Icons.calendar_today_outlined, 'Enacted',
                    law['enacted'] ?? ''),
                _HistoryRow(Icons.forum_outlined, 'Congress',
                    law['congress'] ?? ''),
                _HistoryRow(Icons.gavel_outlined, 'Chamber',
                    law['chamber'] ?? 'Congress'),
                if ((law['actions_count'] ?? 0) > 0)
                  _HistoryRow(Icons.rule_outlined, 'Legislative Actions',
                      '${law['actions_count']} recorded actions'),

                if ((law['congress_url'] ?? '').toString().isNotEmpty) ...[
                  SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse(law!['congress_url'].toString()),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: Icon(Icons.open_in_new, size: 14),
                    label: Text('View on Congress.gov'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kAccent(context),
                      side: BorderSide(color: _kAccent(context)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: 16),

            // ── Context blurb ─────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kAccent(context).withAlpha(10),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccent(context).withAlpha(30)),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Icon(Icons.info_outline, size: 16, color: _kAccent(context)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(law['description'] ?? '',
                      style: TextStyle(fontSize: 13, color: _kSubtext(context),
                          height: 1.5)),
                ),
              ]),
            ),
          ] else ...[
            // ── No legislation found ──────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: _kSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kBorder(context)),
              ),
              child: Column(children: [
                Icon(Icons.history_edu_outlined, size: 40,
                    color: _kSubtext(context).withAlpha(100)),
                SizedBox(height: 12),
                Text('No Legislation Matched',
                    style: TextStyle(fontSize: 15,
                        fontWeight: FontWeight.bold, color: _kText(context))),
                SizedBox(height: 6),
                Text(
                  'Legislation data for "${widget.coin.programSeries.isEmpty ? widget.coin.denomination : widget.coin.programSeries}" '
                  'is not yet in our database.\n\n'
                  'The AI Insights tab can provide historical context about this coin.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: _kSubtext(context),
                      height: 1.5),
                ),
              ]),
            ),
          ],

          // ── Source credit ──────────────────────────────────────────────
          SizedBox(height: 20),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.verified_outlined, size: 11, color: _kSubtext(context)),
            SizedBox(width: 4),
            Text('Legislation data via Congress.gov API',
                style: TextStyle(fontSize: 10, color: _kSubtext(context))),
          ]),
        ],
      ),
    );
  }
}

/// Single row in the History tab law card.
class _HistoryRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _HistoryRow(this.icon, this.label, this.value);

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 14, color: _kSubtext(context)),
        SizedBox(width: 8),
        Text('$label: ', style: TextStyle(
            fontSize: 13, color: _kSubtext(context), fontWeight: FontWeight.w500)),
        Expanded(
          child: Text(value,
              style: TextStyle(fontSize: 13, color: _kText(context))),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHARED SUB-WIDGETS
// ─────────────────────────────────────────────────────────────────────────────

class _DetailTile extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onInspect;
  final bool isMuted;
  const _DetailTile({
    required this.label,
    required this.value,
    this.onInspect,
    this.isMuted = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 180,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: _kSurface(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kBorder(context)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: _kSubtext(context),
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              if (onInspect != null) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: onInspect,
                  child: Icon(Icons.comment_outlined, size: 12, color: _kAccent(context)),
                ),
              ],
            ],
          ),
          SizedBox(height: 4),
          GestureDetector(
            onLongPress: () => Clipboard.setData(ClipboardData(text: value)),
            child: Text(value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: isMuted ? FontWeight.normal : FontWeight.bold,
                color: isMuted ? _kSubtext(context) : _kText(context),
              )),
          ),
        ]),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) => Text(text,
    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold,
        color: _kSubtext(context), letterSpacing: 0.3));
}

class _EditField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool multiline;
  const _EditField({required this.label, required this.controller, this.multiline = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: multiline ? double.infinity : 220,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(fontSize: 11, color: _kSubtext(context),
            fontWeight: FontWeight.w600)),
        SizedBox(height: 4),
        TextField(
          controller: controller,
          maxLines: multiline ? 4 : 1,
          style: TextStyle(fontSize: 14, color: _kText(context)),
          decoration: InputDecoration(
            filled: true,
            fillColor: _kSurface(context),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: _kBorder(context)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: _kBorder(context)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: _kAccent(context), width: 2),
            ),
          ),
        ),
      ]),
    );
  }
}

Widget _emptyState(BuildContext context, String message) => Center(
  child: Padding(
    padding: const EdgeInsets.all(40),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.info_outline, size: 36, color: _kSubtext(context).withAlpha(120)),
      SizedBox(height: 12),
      Text(message,
        textAlign: TextAlign.center,
        style: TextStyle(color: _kSubtext(context), fontSize: 14, height: 1.5)),
    ]),
  ),
);

// ─── Known Errors Tab ─────────────────────────────────────────────────────────
// Lazy-loads related mint errors from MintErrorService when the tab is first
// opened. Shows a scrollable list of matching errors with a link to the full
// Error Library detail screen.

// ─── Known Errors tab data models ─────────────────────────────────────────────

/// A single row returned by GET /api/greysheet/known-errors (no price).
class _GsEntry {
  final int gsid;
  final String name;
  final String classificationSource; // "allowlist" | "keyword_candidate"
  final bool isConfirmed;
  final String? categoryHint;
  const _GsEntry({
    required this.gsid,
    required this.name,
    required this.classificationSource,
    required this.isConfirmed,
    this.categoryHint,
  });
  factory _GsEntry.fromJson(Map<String, dynamic> j) => _GsEntry(
        gsid: (j['gsid'] as num).toInt(),
        name: j['name'] as String? ?? '',
        classificationSource: j['classification_source'] as String? ?? 'keyword_candidate',
        isConfirmed: j['is_confirmed'] as bool? ?? false,
        categoryHint: j['category_hint'] as String?,
      );
}

/// Result of the merge algorithm.
sealed class _ErrorRow {}

class _AugmentedRow extends _ErrorRow {
  final MintError library;
  final _GsEntry gs;
  _AugmentedRow(this.library, this.gs);
}

class _GreysheetOnlyRow extends _ErrorRow {
  final _GsEntry gs;
  _GreysheetOnlyRow(this.gs);
}

class _LibraryOnlyRow extends _ErrorRow {
  final MintError library;
  _LibraryOnlyRow(this.library);
}

// ─── Known Errors tab widget ───────────────────────────────────────────────────

class _KnownErrorsTab extends StatefulWidget {
  final CoinModel coin;
  const _KnownErrorsTab({required this.coin});

  @override
  State<_KnownErrorsTab> createState() => _KnownErrorsTabState();
}

class _KnownErrorsTabState extends State<_KnownErrorsTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  bool _loaded = false;
  bool _loading = false;

  /// Merged result list (library-only, greysheet-only, augmented).
  List<_ErrorRow> _rows = [];

  /// Admin flag: true when Firebase custom claim 'admin' == true.
  bool _isAdmin = false;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  // ---------------------------------------------------------------------------
  // Admin claim check
  // ---------------------------------------------------------------------------
  Future<bool> _checkAdminClaim() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return false;
      final result = await user.getIdTokenResult();
      return result.claims?['admin'] == true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Parallel fetch
  // ---------------------------------------------------------------------------
  Future<void> _loadAll() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loaded = false;
    });

    // Fire admin check + both data fetches in parallel.
    final denom = widget.coin.denomination.toLowerCase();
    final year  = int.tryParse(widget.coin.year) ?? 0;

    final results = await Future.wait([
      _checkAdminClaim(),
      _fetchLibraryErrors(denom, year),
      _fetchGreysheetErrors(denom, year),
    ]);

    final isAdmin   = results[0] as bool;
    final libErrors = results[1] as List<MintError>;
    final gsEntries = results[2] as List<_GsEntry>;

    if (!mounted) return;
    setState(() {
      _isAdmin = isAdmin;
      _rows    = _merge(libErrors, gsEntries);
      _loaded  = true;
      _loading = false;
    });
  }

  Future<List<MintError>> _fetchLibraryErrors(String denom, int year) async {
    try {
      return await MintErrorService.getErrorsForCoin(
        denomination: denom,
        year: year,
      ).timeout(const Duration(seconds: 8), onTimeout: () => []);
    } catch (_) {
      return [];
    }
  }

  Future<List<_GsEntry>> _fetchGreysheetErrors(String denom, int year) async {
    try {
      final response = await HttpAuthClient.get(
        Uri.parse(
          '$kApiBaseUrl/api/greysheet/known-errors'
          '?denomination_norm=${Uri.encodeComponent(denom)}&year=$year',
        ),
        timeout: const Duration(seconds: 8),
      );
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>? ?? [];
        return list
            .whereType<Map<String, dynamic>>()
            .map(_GsEntry.fromJson)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  // ---------------------------------------------------------------------------
  // Merge algorithm (§4 of Implementation Plan v3)
  // ---------------------------------------------------------------------------
  List<_ErrorRow> _merge(List<MintError> library, List<_GsEntry> gsEntries) {
    // Build GSID → library lookup (only docs where greysheetGsid is set).
    // MintError model currently has no greysheetGsid field — library-only rows
    // are displayed unchanged; augmentation requires admin to set the field first.
    // When the field is added to MintError, this lookup will populate automatically.
    final libByGsid = <int, MintError>{};
    for (final err in library) {
      // ignore: deprecated_member_use — greysheetGsid optional field, may not exist yet
      final gsid = _mintErrorGsid(err);
      if (gsid != null) libByGsid[gsid] = err;
    }

    final gsByGsid = <int, _GsEntry>{
      for (final e in gsEntries) e.gsid: e,
    };

    final rows = <_ErrorRow>[];
    final usedGsids = <int>{};

    // Step 2: augmented + greysheet-only rows
    for (final gs in gsEntries) {
      if (libByGsid.containsKey(gs.gsid)) {
        rows.add(_AugmentedRow(libByGsid[gs.gsid]!, gs));
      } else {
        rows.add(_GreysheetOnlyRow(gs));
      }
      usedGsids.add(gs.gsid);
    }

    // Step 3: library-only rows (no GSID or GSID not in Greysheet results)
    for (final err in library) {
      final gsid = _mintErrorGsid(err);
      if (gsid == null || !gsByGsid.containsKey(gsid)) {
        rows.add(_LibraryOnlyRow(err));
      }
    }

    // Step 4: sort — confirmed first, then by est value desc, then name asc
    rows.sort((a, b) {
      final aConf  = _rowIsConfirmed(a);
      final bConf  = _rowIsConfirmed(b);
      if (aConf != bConf) return bConf ? 1 : -1;
      final aVal   = _rowEstValue(a);
      final bVal   = _rowEstValue(b);
      if (aVal != bVal) return bVal.compareTo(aVal);
      return _rowName(a).compareTo(_rowName(b));
    });

    return rows;
  }

  // Helper: extract greysheet_gsid from MintError (field not yet in model —
  // safe fallback returns null until model is extended).
  int? _mintErrorGsid(MintError err) {
    try {
      // ignore: undefined_getter — graceful fallback when field not yet added
      final dynamic gsid = (err as dynamic).greysheetGsid;
      if (gsid is int) return gsid;
    } catch (_) {}
    return null;
  }

  bool _rowIsConfirmed(_ErrorRow row) => switch (row) {
        _AugmentedRow(:final gs)     => gs.isConfirmed,
        _GreysheetOnlyRow(:final gs) => gs.isConfirmed,
        _LibraryOnlyRow()            => true,
      };

  double _rowEstValue(_ErrorRow row) => switch (row) {
        _AugmentedRow(:final library)  => library.estValueHigh.toDouble(),
        _GreysheetOnlyRow()            => 0.0,
        _LibraryOnlyRow(:final library) => library.estValueHigh.toDouble(),
      };

  String _rowName(_ErrorRow row) => switch (row) {
        _AugmentedRow(:final library)    => library.name,
        _GreysheetOnlyRow(:final gs)     => gs.name,
        _LibraryOnlyRow(:final library)  => library.name,
      };

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_loaded && _rows.isEmpty) {
      return _emptyState(context, 
        'No known errors on record for this coin.\n\n'
        'Check the Error Library for general error types\n'
        'or search by denomination.',
      );
    }

    final libCount = _rows.whereType<_LibraryOnlyRow>().length
        + _rows.whereType<_AugmentedRow>().length;
    final gsCount  = _rows.whereType<_GreysheetOnlyRow>().length
        + _rows.whereType<_AugmentedRow>().length;
    final candidateCount = _isAdmin
        ? _rows
              .whereType<_GreysheetOnlyRow>()
              .where((r) => !r.gs.isConfirmed)
              .length
        : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header strip
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              const Icon(Icons.error_outline, size: 16, color: _kBrand),
              SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_rows.length} error${_rows.length == 1 ? '' : 's'} for '
                      '${widget.coin.year} ${widget.coin.denomination}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _kText(context),
                      ),
                    ),
                    if (gsCount > 0 || libCount > 0)
                      Text(
                        [
                          if (gsCount > 0) '$gsCount from Greysheet',
                          if (libCount > 0) '$libCount from library',
                        ].join(' · '),
                        style: TextStyle(fontSize: 11, color: _kSubtext(context)),
                      ),
                    if (_isAdmin && candidateCount > 0)
                      Text(
                        '$candidateCount unconfirmed candidate${candidateCount == 1 ? '' : 's'}',
                        style: TextStyle(fontSize: 11, color: _kAccent(context)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: _kBorder(context)),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: _rows.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _buildRow(context, _rows[i]),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(BuildContext context, _ErrorRow row) {
    switch (row) {
      case _LibraryOnlyRow(:final library):
        return _buildLibraryCard(context, library,
            sourceTags: ['Library']);

      case _AugmentedRow(:final library, :final gs):
        return _buildLibraryCard(context, library,
            sourceTags: ['Library', 'Greysheet'],
            gs: gs);

      case _GreysheetOnlyRow(:final gs):
        return _GreysheetErrorCard(
          gs: gs,
          isAdmin: _isAdmin,
          coin: widget.coin,
        );
    }
  }

  /// Library card — navigates to MintErrorDetailScreen on tap (unchanged behaviour).
  Widget _buildLibraryCard(
    BuildContext context,
    MintError err, {
    required List<String> sourceTags,
    _GsEntry? gs,
  }) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MintErrorDetailScreen(error: err),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _kSurface(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kBorder(context)),
        ),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 48,
              decoration: BoxDecoration(
                color: _errorCategoryColor(err.category),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    err.name,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _kText(context),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: 3),
                  Row(
                    children: [
                      _ErrorBadge(err.category, _errorCategoryColor(err.category)),
                      const SizedBox(width: 6),
                      _ErrorBadge(err.rarity, _errorRarityColor(err.rarity)),
                      const SizedBox(width: 6),
                      for (final tag in sourceTags) ...[
                        _ErrorBadge(tag, _kSubtext(context)),
                        const SizedBox(width: 4),
                      ],
                      const Spacer(),
                      Text(
                        err.valueRange,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _kGold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 18, color: _kSubtext(context)),
          ],
        ),
      ),
    );
  }
}

// ─── Greysheet-only expandable card ───────────────────────────────────────────

class _GreysheetErrorCard extends StatefulWidget {
  final _GsEntry gs;
  final bool isAdmin;
  final CoinModel coin;
  const _GreysheetErrorCard({
    required this.gs,
    required this.isAdmin,
    required this.coin,
  });

  @override
  State<_GreysheetErrorCard> createState() => _GreysheetErrorCardState();
}

class _GreysheetErrorCardState extends State<_GreysheetErrorCard> {
  bool _expanded = false;
  bool _pricingLoading = false;
  bool _pricingLoaded = false;
  double? _bidLow;
  double? _askHigh;
  int _gradeCount = 0;
  bool _budgetExhausted = false;

  static const String _attribution = 'CPG® Data';

  Future<void> _loadPrice() async {
    if (_pricingLoading || _pricingLoaded) return;
    setState(() => _pricingLoading = true);
    try {
      final response = await HttpAuthClient.get(
        Uri.parse('$kApiBaseUrl/api/greysheet/known-errors/${widget.gs.gsid}/price'),
        timeout: const Duration(seconds: 10),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final available = data['available'] as bool? ?? false;
        setState(() {
          _pricingLoaded = true;
          _pricingLoading = false;
          _budgetExhausted = !available;
          _bidLow     = available ? (data['bid_low']  as num?)?.toDouble() : null;
          _askHigh    = available ? (data['ask_high'] as num?)?.toDouble() : null;
          _gradeCount = available ? (data['grade_count'] as num? ?? 0).toInt() : 0;
        });
      } else {
        setState(() { _pricingLoaded = true; _pricingLoading = false; });
      }
    } catch (_) {
      if (mounted) setState(() { _pricingLoaded = true; _pricingLoading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCandidate = !widget.gs.isConfirmed;

    return GestureDetector(
      onTap: () {
        setState(() => _expanded = !_expanded);
        if (_expanded && !_pricingLoaded) _loadPrice();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _kSurface(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isCandidate ? _kAccent(context).withAlpha(80) : _kBorder(context),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Row header ───────────────────────────────────────────────────
            Row(
              children: [
                Container(
                  width: 4,
                  height: 48,
                  decoration: BoxDecoration(
                    color: _kSubtext(context),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.gs.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _kText(context),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: 3),
                      Row(
                        children: [
                          _ErrorBadge('Greysheet', _kSubtext(context)),
                          const SizedBox(width: 6),
                          if (widget.gs.categoryHint != null) ...[
                            _ErrorBadge(
                              widget.gs.categoryHint!,
                              _errorCategoryColor(widget.gs.categoryHint!),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (widget.isAdmin && isCandidate)
                            _ErrorBadge('Candidate', _kAccent(context)),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(
                  _expanded ? Icons.expand_less : Icons.chevron_right,
                  size: 18,
                  color: _kSubtext(context),
                ),
              ],
            ),

            // ── Expanded panel ───────────────────────────────────────────────
            if (_expanded) ...[
              SizedBox(height: 12),
              Divider(height: 1, color: _kBorder(context)),
              const SizedBox(height: 10),
              if (_pricingLoading)
                const Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (_budgetExhausted)
                Tooltip(
                  message: 'Price data unavailable (monthly limit reached).',
                  child: Row(
                    children: [
                      Text('—', style: TextStyle(color: _kSubtext(context), fontSize: 13)),
                      SizedBox(width: 6),
                      Text(_attribution,
                          style: TextStyle(fontSize: 10, color: _kSubtext(context))),
                    ],
                  ),
                )
              else if (_pricingLoaded && (_bidLow != null || _askHigh != null))
                Row(
                  children: [
                    Text(
                      _formatPriceRange(_bidLow, _askHigh, _gradeCount),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _kGold,
                      ),
                    ),
                    SizedBox(width: 8),
                    Text(
                      _attribution,
                      style: TextStyle(fontSize: 10, color: _kSubtext(context)),
                    ),
                  ],
                )
              else if (_pricingLoaded)
                Row(
                  children: [
                    Text('—', style: TextStyle(color: _kSubtext(context), fontSize: 13)),
                    SizedBox(width: 6),
                    Text(_attribution, style: TextStyle(fontSize: 10, color: _kSubtext(context))),
                  ],
                ),

              // Admin: Confirm Error button
              if (widget.isAdmin && isCandidate) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: _ConfirmErrorButton(gs: widget.gs),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  String _formatPriceRange(double? bid, double? ask, int grades) {
    final lo = bid != null ? '\$${bid.toStringAsFixed(0)}' : '?';
    final hi = ask != null ? '\$${ask.toStringAsFixed(0)}' : '?';
    final suffix = grades > 1 ? '  (all grades)' : '';
    return '$lo–$hi$suffix';
  }
}

// ─── Admin confirm error button ────────────────────────────────────────────────

class _ConfirmErrorButton extends StatefulWidget {
  final _GsEntry gs;
  const _ConfirmErrorButton({required this.gs});

  @override
  State<_ConfirmErrorButton> createState() => _ConfirmErrorButtonState();
}

class _ConfirmErrorButtonState extends State<_ConfirmErrorButton> {
  bool _confirming = false;
  bool _done = false;

  Future<void> _confirm() async {
    if (_confirming || _done) return;
    setState(() => _confirming = true);
    try {
      final response = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/greysheet/admin/allowlist/promote'),
        body: jsonEncode({
          'gsid': widget.gs.gsid,
          'error_type_code': widget.gs.categoryHint ?? 'unknown',
          'category': widget.gs.categoryHint ?? 'Unknown',
        }),
        timeout: const Duration(seconds: 10),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        setState(() { _done = true; _confirming = false; });
      } else {
        setState(() => _confirming = false);
      }
    } catch (_) {
      if (mounted) setState(() => _confirming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_done) {
      return Text('✓ Confirmed',
          style: TextStyle(fontSize: 11, color: _kGreen));
    }
    return TextButton(
      onPressed: _confirming ? null : _confirm,
      style: TextButton.styleFrom(
        foregroundColor: _kAccent(context),
        textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),
      child: _confirming
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: _kAccent(context)),
            )
          : const Text('Confirm Error'),
    );
  }
}


// ─── Mini badge for Known Errors tab ─────────────────────────────────────────
class _ErrorBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _ErrorBadge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

Color _errorCategoryColor(String category) {
  switch (category) {
    case 'Doubled Die': return const Color(0xFFF63366);
    case 'Off-Metal':   return const Color(0xFFFF9500);
    case 'Planchet':    return const Color(0xFF34C759);
    case 'Striking':    return const Color(0xFF4C8CDA);
    case 'Die Variety': return const Color(0xFF9B59B6);
    case 'Overdate':    return const Color(0xFFFF6B35);
    case 'Missing Mintmark': return const Color(0xFFE74C3C);
    case 'Currency':    return const Color(0xFF2ECC71);
    default:            return const Color(0xFF5A5C69);
  }
}

Color _errorRarityColor(String rarity) {
  switch (rarity) {
    case 'Legendary': return const Color(0xFFFFD700);
    case 'Rare':      return const Color(0xFFF63366);
    case 'Uncommon':  return const Color(0xFF4C8CDA);
    default:          return const Color(0xFF5A5C69);
  }
}

/// Owner photo hero area for set detail view.
/// Shows owner photos if available, or folder icon with camera badge if not.
class _OwnerPhotoHero extends StatelessWidget {
  final CoinModel coin;
  final VoidCallback? onPhotoAdded;

  const _OwnerPhotoHero({required this.coin, this.onPhotoAdded});

  @override
  Widget build(BuildContext context) {
    final hasPhotos = coin.ownerPhotos.isNotEmpty;
    final primaryPhoto = hasPhotos ? coin.ownerPhotos.first : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Hero image or folder icon
        GestureDetector(
          onTap: hasPhotos
              ? () => _showPhotoGallery(context)
              : () => _addOwnerPhoto(context),
          onLongPress: hasPhotos ? () => _showPhotoOptions(context, primaryPhoto!) : null,
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A2E),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFFC9A227).withAlpha(80),
              ),
            ),
            child: hasPhotos
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SignedStorageImage(
                      url: primaryPhoto!['url'] as String?,
                      fit: BoxFit.cover,
                      width: 120,
                      height: 120,
                      errorBuilder: (_) => const Icon(
                        Icons.broken_image,
                        color: Color(0xFFC9A227),
                        size: 48,
                      ),
                    ),
                  )
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.folder_open, color: Color(0xFFC9A227), size: 48),
                      Positioned(
                        bottom: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC9A227),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.add_a_photo, color: Colors.black, size: 16),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        // Photo count indicator
        if (coin.ownerPhotos.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(
                coin.ownerPhotos.length,
                (i) => Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == 0
                        ? const Color(0xFFC9A227)
                        : const Color(0xFFC9A227).withAlpha(80),
                  ),
                ),
              ),
            ),
          ),
        // Caption
        if (primaryPhoto != null && (primaryPhoto['caption'] as String?)?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              primaryPhoto['caption'] as String,
              style: TextStyle(
                color: Colors.white.withAlpha(180),
                fontSize: 11,
                fontStyle: FontStyle.italic,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        // Storage Location or nudge
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: coin.storageLocation.isNotEmpty
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.pin_drop, color: Color(0xFFC9A227), size: 14),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        coin.storageLocation,
                        style: TextStyle(
                          color: _kText(context).withAlpha(200),
                          fontSize: 12,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                )
              : Text(
                  'Add where this is stored',
                  style: TextStyle(
                    color: const Color(0xFFC9A227).withAlpha(150),
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
        ),
        const SizedBox(height: 4),
        // Label
        Text(
          hasPhotos ? 'Your Photo' : '',
          style: TextStyle(
            color: _kSubtext(context),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }

  void _showPhotoGallery(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            PageView.builder(
              itemCount: coin.ownerPhotos.length,
              itemBuilder: (_, i) {
                final photo = coin.ownerPhotos[i];
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      child: InteractiveViewer(
                        child: SignedStorageImage(
                          url: photo['url'] as String?,
                          fit: BoxFit.contain,
                          errorBuilder: (_) => const Center(
                            child: Icon(Icons.broken_image, color: Colors.white54, size: 64),
                          ),
                        ),
                      ),
                    ),
                    if ((photo['caption'] as String?)?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          photo['caption'] as String,
                          style: const TextStyle(color: Colors.white70, fontSize: 14),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                );
              },
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addOwnerPhoto(BuildContext context) async {
    final bool isMobile = !identical(0, 0.0)
        ? false
        : (Theme.of(context).platform == TargetPlatform.android ||
            Theme.of(context).platform == TargetPlatform.iOS);
    Uint8List? bytes;
    String ext = 'jpg';

    if (isMobile) {
      final source = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (_) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take Photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from Gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ]),
        ),
      );
      if (source == null) return;
      final picked = await ImagePicker().pickImage(source: source, imageQuality: 90, maxWidth: 2000);
      if (picked == null) return;
      bytes = await picked.readAsBytes();
      ext = picked.path.split('.').last.toLowerCase();
    } else {
      final result = await FilePicker.pickFiles(type: FileType.image, withData: true, allowMultiple: false);
      if (result == null || result.files.isEmpty) return;
      bytes = result.files.first.bytes;
      ext = result.files.first.extension?.toLowerCase() ?? 'jpg';
    }

    if (bytes == null) return;

    final userEmail = AuthService.userEmail;

    try {
      final uploaded = await OwnerPhotoUploader.instance.upload(
        userEmail: userEmail,
        coinId: coin.id,
        bytes: bytes,
        fileExtension: ext,
      );
      final photoMap = uploaded.toMap();

      await FirebaseFirestore.instance.runTransaction((tx) async {
        final docRef = FirebaseFirestore.instance.collection(AuthService.coinsPath).doc(coin.id);
        final snapshot = await tx.get(docRef);
        if (!snapshot.exists) return;
        List<dynamic> photos = snapshot.data()?['owner_photos'] ?? [];
        photos.add(photoMap);
        tx.update(docRef, {'owner_photos': photos});
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Photo uploaded successfully!'), backgroundColor: Colors.green),
        );
      }
      onPhotoAdded?.call();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Photo upload failed. Please try again.')), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showPhotoOptions(BuildContext context, Map<String, dynamic> photo) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library, color: Color(0xFFC9A227)),
              title: const Text('View All Photos', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(ctx).pop();
                _showPhotoGallery(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit, color: Color(0xFFC9A227)),
              title: const Text('Edit Caption', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(ctx).pop();
                _editCaption(context, photo);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete Photo', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.of(ctx).pop();
                _deletePhoto(context, photo);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editCaption(BuildContext context, Map<String, dynamic> photo) async {
    final controller = TextEditingController(text: photo['caption'] as String? ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Edit Caption', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white),
          maxLength: 500,
          decoration: const InputDecoration(
            hintText: 'e.g. Front of holder',
            hintStyle: TextStyle(color: Colors.white38),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Color(0xFFC9A227)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Save', style: TextStyle(color: Color(0xFFC9A227))),
          ),
        ],
      ),
    );
    if (result == null) return;
    await _updateCaptionInFirestore(photo['id'] as String, result);
    onPhotoAdded?.call();
  }

  Future<void> _updateCaptionInFirestore(String photoId, String newCaption) async {
    try {
      final userEmail = AuthService.userEmail;
      final docRef = FirebaseFirestore.instance
          .collection('users').doc(userEmail).collection('coins').doc(coin.id);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        if (!snap.exists) return;
        final photos = List<Map<String, dynamic>>.from(
          (snap.data()!['owner_photos'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)),
        );
        final idx = photos.indexWhere((p) => p['id'] == photoId);
        if (idx == -1) return;
        photos[idx]['caption'] = newCaption;
        tx.update(docRef, {'owner_photos': photos});
      });
    } catch (e) {
      debugPrint('[_OwnerPhotoHero] Caption update error: $e');
    }
  }

  Future<void> _deletePhoto(BuildContext context, Map<String, dynamic> photo) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Delete Photo?', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will permanently delete this owner photo.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final userEmail = AuthService.userEmail;
      // Delete Storage files
      final storagePath = photo['storage_path'] as String?;
      if (storagePath != null && storagePath.isNotEmpty) {
        try { await FirebaseStorage.instance.ref(storagePath).delete(); } catch (_) {}
      }
      final originalPath = photo['original_storage_path'] as String?;
      if (originalPath != null && originalPath.isNotEmpty) {
        try { await FirebaseStorage.instance.ref(originalPath).delete(); } catch (_) {}
      }
      // Remove from Firestore via transaction
      final docRef = FirebaseFirestore.instance
          .collection('users').doc(userEmail).collection('coins').doc(coin.id);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        if (!snap.exists) return;
        final photos = List<Map<String, dynamic>>.from(
          (snap.data()!['owner_photos'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)),
        );
        photos.removeWhere((p) => p['id'] == photo['id']);
        tx.update(docRef, {'owner_photos': photos});
      });
      onPhotoAdded?.call();
    } catch (e) {
      debugPrint('[_OwnerPhotoHero] Delete error: $e');
    }
  }
}
