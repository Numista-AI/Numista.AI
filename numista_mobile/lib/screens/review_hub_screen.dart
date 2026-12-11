import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:convert';
import 'package:url_launcher/url_launcher.dart';
import '../constants.dart';
import '../services/http_auth_client.dart';
import '../services/canonical_mint_asset_service.dart';
import '../utils/mint_helpers.dart';
import '../utils/numista_error_helper.dart';
import '../utils/review_field_keys.dart';
import '../services/morgan_screen_state_registry.dart';
import '../widgets/grade_badge_widget.dart';
import '../widgets/morgan_owl_avatar.dart';

/// Top-level convenience alias for ReviewHubScreen.formatCurrency
String formatCurrency(num amount) => ReviewHubScreen.formatCurrency(amount);

class ReviewHubScreen extends StatefulWidget {
  @visibleForTesting
  final List<Map<String, dynamic>>? testReviewDocs;

  const ReviewHubScreen({super.key, this.testReviewDocs});

  /// Format user-facing snackbar message after committing review items
  static String formatCommitSnackbar({
    required int committed,
    int skipped = 0,
    int flagged = 0,
  }) {
    final List<String> parts = [];
    if (committed > 0) {
      parts.add('Added $committed coin${committed != 1 ? 's' : ''}.');
    }
    if (skipped > 0) {
      if (skipped == 1) {
        parts.add('1 was already in your collection from the same invoice, so we didn\'t add it twice.');
      } else {
        parts.add('$skipped were already in your collection from the same invoice, so we didn\'t add them twice.');
      }
    }
    if (flagged > 0) {
      final subject = flagged == 1 ? '1 might be a coin' : '$flagged might be coins';
      parts.add('$subject you already have; look for the yellow \'Possible duplicate\' tag.');
    }
    if (parts.isEmpty) {
      return 'No coins were added.';
    }
    return parts.join(' ');
  }

  /// Parse backend commit response JSON and return user-facing snackbar message.
  static String snackbarFromCommitResponse(String responseBody, int fallbackCommitted) {
    int committed = fallbackCommitted;
    int skipped = 0;
    int flagged = 0;

    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is Map) {
        if (decoded.containsKey('committed') && decoded['committed'] != null) {
          committed = (decoded['committed'] as num).toInt();
        }
        if (decoded.containsKey('skipped') && decoded['skipped'] != null) {
          skipped = (decoded['skipped'] as num).toInt();
        }
        if (decoded.containsKey('flagged') && decoded['flagged'] != null) {
          flagged = (decoded['flagged'] as num).toInt();
        }
      }
    } catch (_) {
      // Gracefully fall back to fallbackCommitted, 0, 0
    }

    return formatCommitSnackbar(
      committed: committed,
      skipped: skipped,
      flagged: flagged,
    );
  }

  /// Formats currency with string-based commercial half-up rounding (ROUND_HALF_UP).
  /// Eliminates binary IEEE-754 underflow errors and handles negative amounts.
  static String formatCurrency(num amount) {
    final isNeg = amount.isNegative;
    final absVal = amount.abs();
    final s = absVal.toStringAsFixed(4);
    final parts = s.split('.');
    final whole = int.parse(parts[0]);
    final frac = parts.length > 1 ? parts[1] : '0000';
    int cents = whole * 100 + int.parse(frac.substring(0, 2));
    if (frac.length > 2 && int.parse(frac.substring(2, 3)) >= 5) {
      cents += 1;
    }
    final formatted = (cents / 100.0).toStringAsFixed(2);
    return isNeg ? '-$formatted' : formatted;
  }

  static int? _parseIntField(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    return int.tryParse(raw.toString().trim());
  }

  static int? _parseCentsField(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return (raw.toDouble() * 100.0).round();
    final cleaned = raw.toString().replaceAll(RegExp(r'[^\d.-]'), '').trim();
    if (cleaned.isEmpty) return null;
    final parsed = double.tryParse(cleaned);
    return parsed != null ? (parsed * 100.0).round() : null;
  }

  /// Arithmetic sanity check: fails closed if backend flagged math_check_passed==false
  /// or if unit_cost * qty disagrees with line_total by more than 1 cent.
  static bool passesMathSanityCheck(Map<String, dynamic> data) {
    if (data['math_check_passed'] == false) return false;
    final unitCents = _parseIntField(data['unit_cost_cents'] ?? data['unit_price_cents']);
    final lineTotalCents = _parseIntField(data['line_total_cents']) ?? _parseCentsField(data['line_total']);
    if (unitCents != null && unitCents > 0 && lineTotalCents != null && lineTotalCents > 0) {
      final qtyRaw = _parseIntField(data['Quantity'] ?? data['quantity'] ?? data['qty']) ?? 1;
      final cleanQty = qtyRaw > 0 ? qtyRaw : 1;
      if ((unitCents * cleanQty - lineTotalCents).abs() > 1) {
        return false;
      }
    }
    return true;
  }

  /// Combined 26 Nov + R2 data-quality gate (D11):
  /// Fails closed if Mint Mark is missing on a US issue without verified NMM exemption,
  /// if Program/Series and Theme/Subject are near-duplicates, or if Condition copies Strike Type.
  static bool passesDataQualityGate(Map<String, dynamic> data) {
    final hasIdentity = data.containsKey('Year') ||
        data.containsKey('year') ||
        data.containsKey('Denomination') ||
        data.containsKey('denomination') ||
        data.containsKey('Mint Mark') ||
        data.containsKey('mint_mark') ||
        data.containsKey('mint');

    final denomLower = (data['Denomination'] ?? data['denomination'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final strikeLower = (data['Strike Type'] ?? data['strike_type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final seriesRaw = (data['Program/Series'] ?? data['program_series'] ?? '')
        .toString()
        .trim();
    final themeRaw = (data['Theme/Subject'] ?? data['theme_subject'] ?? '')
        .toString()
        .trim();
    final condLower = (data['Condition'] ?? data['condition'] ?? '')
        .toString()
        .trim()
        .toLowerCase();

    if (hasIdentity) {
      final countryLower = (data['Country'] ?? data['country'] ?? 'United States')
          .toString()
          .trim()
          .toLowerCase();
      final isUs = countryLower.isEmpty ||
          countryLower == 'usa' ||
          countryLower == 'us' ||
          countryLower == 'united states';
      final mm = MintHelpers.readMintMark(data);
      final verifiedNone = data['mint_mark_verified_none'] == true;
      if (isUs && mm.isEmpty && !verifiedNone) {
        final yrMatch = RegExp(r'\b(1\d{3}|20\d{2})\b')
            .firstMatch((data['Year'] ?? data['year'] ?? '').toString());
        final yrInt = yrMatch != null ? int.tryParse(yrMatch.group(1)!) : null;
        final isProofSet1968Plus = denomLower == 'set' &&
            (strikeLower.contains('proof') ||
                seriesRaw.toLowerCase().contains('proof') ||
                themeRaw.toLowerCase().contains('proof')) &&
            (yrInt == null || yrInt >= 1968);
        final isModernUs = yrInt != null && yrInt >= 1980;
        final facilityLower = MintHelpers.readMintFacility(data).toLowerCase();
        final isExemptNmm = MintHelpers.isWestPointNmm(
              year: (data['Year'] ?? data['year'] ?? '').toString(),
              series: seriesRaw,
              denomination: denomLower,
              variety: (data['Variety'] ?? '').toString(),
              strikeType: strikeLower,
              retailerItemNo: (data['retailer_item_num'] ??
                      data['item_number'] ??
                      data['Retailer Item No.'] ??
                      '')
                  .toString(),
              country: countryLower,
            ) ||
            (facilityLower.contains('philadelphia') &&
                (strikeLower.contains('reverse proof') ||
                    strikeLower.contains('enhanced')));
        if (isProofSet1968Plus || (isModernUs && !isExemptNmm)) {
          return false;
        }
      }
    }

    if (seriesRaw.isNotEmpty && themeRaw.isNotEmpty) {
      final sNorm = seriesRaw.replaceAll(RegExp(r'\s+\d+$'), '').trim().toLowerCase();
      final tNorm = themeRaw.replaceAll(RegExp(r'\s+\d+$'), '').trim().toLowerCase();
      if (sNorm == tNorm || seriesRaw.toLowerCase() == themeRaw.toLowerCase()) {
        return false;
      }
    }

    if (condLower.isNotEmpty &&
        strikeLower.isNotEmpty &&
        condLower == strikeLower &&
        (condLower == 'proof' ||
            condLower == 'pr' ||
            condLower == 'pf' ||
            denomLower == 'set')) {
      return false;
    }

    return true;
  }

  @visibleForTesting
  static Widget buildConfidenceOrNeedsReviewBadge(
    Map<String, dynamic> data, {
    double confidence = 1.0,
  }) {
    final hasExplicitConfidence =
        data['confidence_score'] != null || data['composite_confidence'] != null;
    final needsReview = !passesMathSanityCheck(data) ||
        !passesDataQualityGate(data) ||
        data['review_needed'] == true ||
        data['status'] == 'quarantined' ||
        (!hasExplicitConfidence && confidence < 0.999);
    final Color color = needsReview
        ? Colors.amber.shade800
        : (confidence < 0.85 ? Colors.orange : Colors.green);
    final String label = needsReview
        ? 'Needs review'
        : 'Conf: ${(confidence * 100).toInt()}%';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withAlpha(120)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }

  /// Formats the Paper Trail drawer row subtitle using unit count, grammar, invoice #, and total.
  static String formatPaperTrailSubtitle(Map<String, dynamic> receipt, String date) {
    final linked = ((receipt['linked_units_count'] ??
                receipt['linked_coins_count'] ??
                (receipt['linked_coin_ids'] as List?)?.length ??
                0) as num)
        .toInt();
    final noun = linked == 1 ? 'coin' : 'coins';
    final invoiceNum = (receipt['invoice_number'] ?? '').toString().trim();
    final total = (receipt['total_amount'] as num?)?.toDouble();

    final parts = <String>['Ingested: $date'];
    if (invoiceNum.isNotEmpty) {
      parts.add(invoiceNum);
    }
    if (total != null && total > 0) {
      parts.add('Total: \$${total.toStringAsFixed(2)}');
    }
    parts.add('Linked: $linked $noun');
    return parts.join(' • ');
  }

  /// Formats the combined Paper Trail drawer summary header.
  static String formatPaperTrailHeaderSummary(List<dynamic> receipts) {
    double sumTotals = 0.0;
    for (final raw in receipts) {
      if (raw is Map) {
        final total = (raw['total_amount'] as num?)?.toDouble();
        if (total != null && total > 0) {
          sumTotals += total;
        }
      }
    }
    final docNoun = receipts.length == 1 ? 'document' : 'documents';
    return '${receipts.length} $docNoun • Combined Total: \$${sumTotals.toStringAsFixed(2)}';
  }

  /// Predicate for 100% AI Confidence items eligible for auto-commit.
  static bool isHighConfidenceItem(Map<String, dynamic> data) {
    final status = (data['status'] ?? 'staged').toString().toLowerCase();
    final reviewNeeded = data['review_needed'] == true;
    // AI-5: Never auto-commit items flagged as possible duplicates
    final isPossibleDuplicate = data['possible_duplicate'] == true;
    if (status == 'quarantined' ||
        status == 'aborted' ||
        status == 'superseded' ||
        status == 'committed' ||
        reviewNeeded ||
        isPossibleDuplicate ||
        !passesMathSanityCheck(data) ||
        !passesDataQualityGate(data)) {
      return false;
    }
    final raw = data['confidence_score'] ?? data['composite_confidence'];
    if (raw == null) return false;
    try {
      final conf = (raw as num).toDouble();
      return conf >= 0.999;
    } catch (_) {
      return false;
    }
  }

  @override
  State<ReviewHubScreen> createState() => _ReviewHubScreenState();
}

class _ReviewHubScreenState extends State<ReviewHubScreen> {
  final Set<String> _selectedIds = {};
  bool _isProcessing = false;

  // Backend API URL
  final String _apiUrl = kApiBaseUrl;

  @override
  void initState() {
    super.initState();
    MorganScreenStateRegistry.instance.markScreenHydrated(
      route: 'Review Hub',
      hydrated: true,
      contextPatch: {
        'selectedCount': _selectedIds.length,
      },
    );
  }

  // ─── item_type badge config ────────────────────────────────────────────────
  static const Map<String, _ItemTypeMeta> _typeMetaMap = {
    'paper_currency': _ItemTypeMeta(label: '📜 Currency', color: Color(0xFF0D9488)),
    'medal':          _ItemTypeMeta(label: '🎖️ Medal',    color: Color(0xFF7C3AED)),
    'stamp':          _ItemTypeMeta(label: '📬 Stamp',    color: Color(0xFFEA580C)),
    'set':            _ItemTypeMeta(label: '🗂️ Set',      color: Color(0xFF2563EB)),
    'other':          _ItemTypeMeta(label: '❓ Other',    color: Color(0xFF94A3B8)),
    'supply':         _ItemTypeMeta(label: '📦 Supply',   color: Color(0xFF64748B)),
  };

  // ─── Commit selected ──────────────────────────────────────────────────────
  Future<void> _commitSelected() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _isProcessing = true);
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      final response = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/commit"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_email": user.email,
          "review_ids": _selectedIds.toList(),
        }),
      );

      if (response.statusCode == 200) {
        if (!mounted) return;
        final snackText = ReviewHubScreen.snackbarFromCommitResponse(
          response.body,
          _selectedIds.length,
        );

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(snackText)),
        );
        setState(() => _selectedIds.clear());
      } else {
        throw Exception("Failed to commit items: ${response.body}");
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Couldn\'t commit items — please check your connection and try again.'),
          backgroundColor: Colors.red[700],
        ),
      );
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  // ─── Commit 100% AI Confidence items ──────────────────────────────────────
  Future<void> _commitHighConfidence(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) async {
    final highConfIds = docs
        .where((d) => ReviewHubScreen.isHighConfidenceItem(d.data()))
        .map((d) => d.id)
        .toList();

    if (highConfIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No verified items with 100% AI Confidence found in queue.')),
      );
      return;
    }

    setState(() => _isProcessing = true);
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      final response = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/commit"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_email": user.email,
          "review_ids": highConfIds,
        }),
      );

      if (response.statusCode == 200) {
        if (!mounted) return;
        final snackText = ReviewHubScreen.snackbarFromCommitResponse(
          response.body,
          highConfIds.length,
        );

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(snackText),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
        setState(() => _selectedIds.removeWhere((id) => highConfIds.contains(id)));
      } else {
        throw Exception("Failed to commit items: ${response.body}");
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Error committing items. Please try again.')),
          backgroundColor: Colors.red[700],
        ),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ─── Delete Selected Review Items ─────────────────────────────────────────
  Future<void> _deleteSelectedItems() async {
    if (_selectedIds.isEmpty || _isProcessing) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final count = _selectedIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Delete Selected Items?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Are you sure you want to remove $count item(s) from the review queue? This will be recorded in the legal audit log.',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: const Text('Delete', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isProcessing = true);
    try {
      final response = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/delete_items"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_email": user.email,
          "review_ids": _selectedIds.toList(),
          "reason": "user_deleted_bulk_from_review_hub",
        }),
      );

      if (response.statusCode == 200) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🗑️ Removed $count item(s) from Review Hub'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
        setState(() => _selectedIds.clear());
      } else {
        throw Exception("Failed to delete items: ${response.body}");
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Error deleting items. Please try again.')),
          backgroundColor: Colors.red[700],
        ),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ─── Delete Single Review Item ───────────────────────────────────────────
  Future<void> _confirmDeleteSingleItem(String id, Map<String, dynamic> data) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final theme = (data['theme_subject'] ?? data['Theme/Subject'] ?? data['title'] ?? 'this item').toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Delete Item?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove "$theme" from the review queue?',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: const Text('Delete', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final response = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/delete_items"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_email": user.email,
          "review_ids": [id],
          "reason": "user_deleted_single_from_review_hub",
        }),
      );

      if (response.statusCode == 200) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🗑️ Removed "$theme" from review queue'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
        setState(() => _selectedIds.remove(id));
      } else {
        throw Exception("Failed to delete item: ${response.body}");
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Error deleting item. Please try again.')),
          backgroundColor: Colors.red[700],
        ),
      );
    }
  }

  // ─── View Paper Trail Dialog ─────────────────────────────────────────────
  Future<void> _showPaperTrailDialog() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.email == null) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1D27),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.receipt_long_outlined, color: Color(0xFFFFD700), size: 22),
            SizedBox(width: 10),
            Text('Paper Trail — Ingested Documents', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18)),
          ],
        ),
        content: SizedBox(
          width: 650,
          child: PaperTrailReceiptsDialogContent(
            userEmail: user.email!,
            apiUrl: _apiUrl,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  // ─── Bulk update ──────────────────────────────────────────────────────────
  Future<void> _bulkUpdateItems(Map<String, dynamic> updates) async {
    if (_selectedIds.isEmpty) return;
    setState(() => _isProcessing = true);
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.email == null) {
      setState(() => _isProcessing = false);
      return;
    }

    final count = _selectedIds.length;
    try {
      final response = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/bulk_update"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "user_email": user.email!.trim().toLowerCase(),
          "review_ids": _selectedIds.toList(),
          "updates": updates,
        }),
      );

      if (response.statusCode == 200) {
        if (!mounted) return;
        setState(() => _selectedIds.clear());
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated $count selected item${count == 1 ? '' : 's'}.'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      } else {
        String detail = 'HTTP ${response.statusCode}';
        try {
          final parsed = jsonDecode(response.body);
          if (parsed is Map && parsed['detail'] != null) {
            detail = parsed['detail'].toString();
          }
        } catch (_) {}
        throw Exception('Bulk update failed: $detail');
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().startsWith('Exception: Bulk update failed:')
          ? e.toString().replaceFirst('Exception: ', '')
          : NumistaErrorHelper.toUserFriendly(
              e,
              fallback: 'Update failed — please check your connection and try again.',
            );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.red[700],
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  // ─── Keep Set as-is ───────────────────────────────────────────────────────
  Future<void> _keepSetAsIs(String docId, String setName) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1D27),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Keep as Set?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Commit "$setName" to your collection as a single set item.\n\nYou can still view its contents later.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Keep as Set'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    if (!mounted) return;

    setState(() => _isProcessing = true);
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/keep_set_as_is"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"user_email": user.email, "set_doc_id": docId}),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('🗂️ Set committed to your collection!')),
        );
      } else {
        throw Exception(resp.body);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Failed to commit set. Please try again.')), backgroundColor: Colors.red[700]),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ─── Break Up Set ─────────────────────────────────────────────────────────
  Future<void> _breakUpSet(String docId, String setName, int setSize) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1D27),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Break Up Set?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'This will expand "$setName" into $setSize individual coin records in the Review Hub.\n\nYou can then review and commit each coin separately.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF63366),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Break Up Set'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    if (!mounted) return;

    setState(() => _isProcessing = true);
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse("$_apiUrl/api/review/break_up_set"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"user_email": user.email, "set_doc_id": docId}),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final created = data['created'] ?? setSize;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('✅ Set expanded into $created individual coin records!')),
        );
      } else {
        throw Exception(resp.body);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Failed to expand set. Please try again.')), backgroundColor: Colors.red[700]),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ─── Per-card edit dialog ─────────────────────────────────────────────────
  void _showCoinEditDialog(
    String docId,
    Map<String, dynamic> data, {
    DocumentReference<Map<String, dynamic>>? docRef,
  }) {
    final user = widget.testReviewDocs != null ? null : FirebaseAuth.instance.currentUser;
    if (widget.testReviewDocs == null && (user == null || user.email == null)) return;

    final initialValues = ReviewFieldKeys.extractInitialReviewValues(data);
    final controllers = <String, TextEditingController>{
      for (final entry in initialValues.entries)
        entry.key: TextEditingController(text: entry.value),
    };

    final rawFeeVal = data['allocated_fees'] ?? data['Allocated Fees'] ?? data['shipping_fee'] ?? data['Fee'] ?? data['fee'] ?? 0.0;
    final feeNum = (rawFeeVal is num) ? rawFeeVal.toDouble() : (double.tryParse(rawFeeVal.toString().replaceAll('\$', '').trim()) ?? 0.0);
    final qtyRaw = data['Quantity'] ?? data['quantity'] ?? data['qty'] ?? 1;
    final cleanQty = int.tryParse(qtyRaw.toString()) ?? 1;
    final setCostLabel = (data['set_cost_label'] ?? '').toString().trim();
    final DocumentReference<Map<String, dynamic>>? targetRef = docRef ??
        (user?.email != null
            ? FirebaseFirestore.instance
                .collection('users')
                .doc(user!.email!.trim().toLowerCase())
                .collection('review_queue')
                .doc(docId)
            : null);

    bool isSaving = false;
    bool programFieldInitialized = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;

          Widget field(String key, String label, IconData icon,
              {TextInputType keyboardType = TextInputType.text,
              TextCapitalization capitalization = TextCapitalization.none}) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextField(
                controller: controllers[key],
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 14,
                ),
                keyboardType: keyboardType,
                textCapitalization: capitalization,
                decoration: InputDecoration(
                  prefixIcon: Icon(
                    icon,
                    color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                    size: 18,
                  ),
                  labelText: label,
                  labelStyle: TextStyle(
                    color: isDark ? Colors.white38 : const Color(0xFF64748B),
                    fontSize: 13,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: const BorderSide(color: Color(0xFFF63366)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  filled: true,
                  fillColor: isDark ? Colors.white.withAlpha(8) : const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                ),
              ),
            );
          }

          Widget sectionHeader(String title) => Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 10),
            child: Text(
              title,
              style: const TextStyle(
                color: Color(0xFFF63366),
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.4,
              ),
            ),
          );

          return Dialog(
            backgroundColor: (Theme.of(context).brightness == Brightness.dark) ? const Color(0xFF1A1D27) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: MediaQuery.of(dialogContext).size.height * 0.88,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ── Header ────────────────────────────────────────────
                  Container(
                    padding: const EdgeInsets.fromLTRB(24, 20, 12, 16),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white10 : const Color(0xFFE2E8F0))),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.edit_note, color: Color(0xFFF63366), size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Edit Coin',
                                style: TextStyle(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white : const Color(0xFF0F172A), fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                '${data['Year'] ?? ''} ${data['Denomination'] ?? 'Review Item'}',
                                style: TextStyle(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white54 : const Color(0xFF64748B), fontSize: 13),
                              ),
                              if (setCostLabel.isNotEmpty || feeNum >= 0.0)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    [
                                      if (setCostLabel.isNotEmpty) 'Package/Roll: $setCostLabel',
                                      (cleanQty > 1 && feeNum > 0)
                                          ? 'Order Fee: \$${formatCurrency(feeNum)} (\$${formatCurrency(feeNum / cleanQty)}/ea)'
                                          : 'Fee: \$${formatCurrency(feeNum)}',
                                    ].join('  •  '),
                                    style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white38 : const Color(0xFF64748B)),
                          onPressed: () => Navigator.pop(dialogContext),
                        ),
                      ],
                    ),
                  ),

                  // ── Scrollable form body ───────────────────────────────
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          sectionHeader('IDENTITY'),
                          Row(children: [
                            Expanded(child: field('Year', 'Year', Icons.calendar_today,
                                keyboardType: TextInputType.number)),
                            const SizedBox(width: 12),
                            Expanded(child: field('Mint Mark', 'Mint Mark', Icons.location_pin,
                                capitalization: TextCapitalization.characters)),
                          ]),
                          field('Denomination', 'Denomination', Icons.monetization_on_outlined),
                          field('Country', 'Country', Icons.flag_outlined),
                          // ── Program/Series picker ───────────────────────
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Autocomplete<_ProgramOption>(
                              initialValue: TextEditingValue(
                                text: controllers['Program/Series']!.text,
                              ),
                              optionsBuilder: (TextEditingValue tv) {
                                final q = tv.text.trim();
                                if (q.isEmpty) {
                                  // Show first 8 options on focus/empty
                                  return _kProgramOptions.take(8);
                                }
                                return _kProgramOptions.where((o) => o.matches(q));
                              },
                              displayStringForOption: (opt) => opt.label,
                              onSelected: (_ProgramOption selected) {
                                controllers['Program/Series']!.text = selected.value;
                              },
                              fieldViewBuilder: (ctx, fieldCtrl, focusNode, onSubmitted) {
                                if (!programFieldInitialized) {
                                  fieldCtrl.text = controllers['Program/Series']!.text;
                                  programFieldInitialized = true;
                                }
                                return TextField(
                                  controller: fieldCtrl,
                                  focusNode: focusNode,
                                  onChanged: (val) {
                                    controllers['Program/Series']!.text = val;
                                  },
                                  style: TextStyle(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white : const Color(0xFF0F172A), fontSize: 14),
                                  decoration: InputDecoration(
                                    prefixIcon: Icon(
                                      Icons.collections_bookmark_outlined,
                                      color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white38 : const Color(0xFF94A3B8),
                                      size: 18,
                                    ),
                                    labelText: 'Program / Series',
                                    labelStyle: TextStyle(
                                      color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white38 : const Color(0xFF94A3B8),
                                      fontSize: 13,
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderSide: BorderSide(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white12 : const Color(0xFFE2E8F0)),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderSide: const BorderSide(color: Color(0xFFF63366)),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    filled: true,
                                    fillColor: (Theme.of(context).brightness == Brightness.dark) ? Colors.white.withAlpha(8) : const Color(0xFFF8FAFC),
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 12,
                                    ),
                                  ),
                                  onSubmitted: (_) => onSubmitted(),
                                );
                              },
                              optionsViewBuilder: (ctx, onSelected, options) {
                                return Align(
                                  alignment: Alignment.topLeft,
                                  child: Material(
                                    color: (Theme.of(context).brightness == Brightness.dark) ? const Color(0xFF252836) : Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    elevation: 4,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxHeight: 240, maxWidth: 540),
                                      child: ListView.builder(
                                        padding: EdgeInsets.zero,
                                        shrinkWrap: true,
                                        itemCount: options.length,
                                        itemBuilder: (_, i) {
                                          final opt = options.elementAt(i);
                                          return InkWell(
                                            onTap: () => onSelected(opt),
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 10,
                                              ),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    opt.label,
                                                    style: TextStyle(
                                                      color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white : const Color(0xFF0F172A),
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                  if (opt.value != opt.label)
                                                    Text(
                                                      opt.value,
                                                      style: TextStyle(
                                                        color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white38 : const Color(0xFF64748B),
                                                        fontSize: 11,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          field('Theme/Subject', 'Theme / Subject', Icons.image_outlined),
                          field('Variety', 'Variety / Error', Icons.warning_amber_outlined),

                          sectionHeader('CONDITION'),
                          Row(children: [
                            Expanded(child: field('Condition', 'Grade / Condition', Icons.grade_outlined)),
                            const SizedBox(width: 12),
                            Expanded(child: field('Strike Type', 'Strike Type', Icons.auto_fix_high_outlined)),
                          ]),
                          field('Metal Content', 'Metal Content', Icons.diamond_outlined),

                          sectionHeader('PURCHASE'),
                          Row(children: [
                            Expanded(child: field('Purchase Cost', 'Purchase Cost', Icons.attach_money,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true))),
                            const SizedBox(width: 12),
                            Expanded(child: field('Quantity', 'Quantity (QTY)', Icons.numbers,
                                keyboardType: TextInputType.number)),
                          ]),
                          Row(children: [
                            Expanded(child: field('Purchase Date', 'Purchase Date', Icons.calendar_month_outlined)),
                            const SizedBox(width: 12),
                            Expanded(child: field('Storage Location', 'Storage Location', Icons.inventory_2_outlined)),
                          ]),
                          field('Fee', 'Fee / Shipping & Handling', Icons.local_shipping_outlined,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true)),
                          field('Retailer/Website', 'Retailer / Website', Icons.storefront_outlined),
                          Row(children: [
                            Expanded(child: field('Retailer Invoice #', 'Invoice #', Icons.receipt_outlined)),
                            const SizedBox(width: 12),
                            Expanded(child: field('Retailer Item No.', 'Item #', Icons.tag)),
                          ]),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),

                  // ── Footer buttons ─────────────────────────────────────
                  Container(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white10 : const Color(0xFFE2E8F0))),
                    ),
                    child: Row(
                      children: [
                        // Save only
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: (Theme.of(context).brightness == Brightness.dark) ? Colors.white : const Color(0xFF0F172A),
                              side: BorderSide(color: (Theme.of(context).brightness == Brightness.dark) ? Colors.white24 : const Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: isSaving ? null : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final dialogMessenger = ScaffoldMessenger.of(dialogContext);
                              final nav = Navigator.of(dialogContext);
                              final currentValues = <String, String>{
                                for (final e in controllers.entries) e.key: e.value.text,
                              };
                              final validationError = ReviewFieldKeys.validateDirtyReviewInputs(
                                initialValues: initialValues,
                                currentValues: currentValues,
                              );
                              if (validationError != null) {
                                dialogMessenger.showSnackBar(
                                  SnackBar(content: Text(validationError), backgroundColor: Colors.red[700]),
                                );
                                return;
                              }
                              final updates = ReviewFieldKeys.buildDirtyReviewQueueUpdates(
                                initialValues: initialValues,
                                currentValues: currentValues,
                              );
                              if (updates.isEmpty) {
                                nav.pop();
                                messenger.showSnackBar(
                                  const SnackBar(content: Text('No changes to save.')),
                                );
                                return;
                              }
                              setDialogState(() => isSaving = true);
                              try {
                                final updates = <String, dynamic>{};
                                controllers.forEach((key, ctrl) {
                                  updates[key] = ctrl.text.trim();
                                });
                                // Quantity sanitization (CoS M2: positive int, fallback 1 on blank/invalid)
                                final rawQty = controllers['Quantity']?.text.trim() ?? '';
                                final parsedQty = int.tryParse(rawQty);
                                final cleanQty = (parsedQty != null && parsedQty > 0) ? parsedQty : 1;
                                updates['Quantity'] = cleanQty;
                                controllers['Quantity']?.text = cleanQty.toString();

                                // Auto-split combined Year+Mint (e.g. "2006D" → Year="2006" Mint="D")
                                final ymRe = RegExp(r'^(\d{4}(?:-\d{4})?)\s*([A-WY-Z])$', caseSensitive: false);
                                final ry = (updates['Year'] as String? ?? '').trim();
                                final rm = (updates['Mint Mark'] as String? ?? '').trim();
                                if (ry.isNotEmpty && rm.isEmpty) {
                                  final ym = ymRe.firstMatch(ry);
                                  if (ym != null) {
                                    updates['Year'] = ym.group(1)!;
                                    updates['Mint Mark'] = ym.group(2)!.toUpperCase();
                                    controllers['Year']?.text = ym.group(1)!;
                                    controllers['Mint Mark']?.text = ym.group(2)!.toUpperCase();
                                  }
                                }
                                final resolvedMint = MintHelpers.resolveTwoFieldMint(
                                  rawMintMark: (updates['Mint Mark'] as String? ?? '').trim(),
                                  year: (updates['Year'] as String? ?? '').trim(),
                                  series: (updates['Program/Series'] as String? ?? '').trim(),
                                  denomination: (updates['Denomination'] as String? ?? '').trim(),
                                  variety: (updates['Variety'] as String? ?? '').trim(),
                                );
                                updates['mint'] = resolvedMint.mint;
                                updates['mint_mark'] = resolvedMint.mintMark;
                                updates['Mint Mark'] = resolvedMint.mintMark;
                                if (targetRef == null || user?.email == null) {
                                  nav.pop();
                                  return;
                                }
                                await targetRef.update(updates);
                                final bulkUpdates = <String, dynamic>{};
                                final loc = (updates['Storage Location'] ?? updates['storage_location'])?.toString().trim();
                                if (loc != null && loc.isNotEmpty) {
                                  bulkUpdates['storage_location'] = loc;
                                }
                                final cond = updates['Condition']?.toString().trim();
                                if (cond != null && cond.isNotEmpty) {
                                  bulkUpdates['condition'] = cond;
                                }
                                final notes = updates['Notes']?.toString().trim();
                                if (notes != null && notes.isNotEmpty) {
                                  bulkUpdates['notes'] = notes;
                                }
                                if (bulkUpdates.isNotEmpty) {
                                  final res = await HttpAuthClient.post(
                                    Uri.parse("$_apiUrl/api/review/bulk_update"),
                                    headers: {"Content-Type": "application/json"},
                                    body: jsonEncode({
                                      "user_email": user!.email,
                                      "review_ids": [docId],
                                      "updates": bulkUpdates,
                                    }),
                                  );
                                  if (res.statusCode != 200) {
                                    throw Exception('Failed to save update: ${res.body}');
                                  }
                                }
                                if (!mounted) return;
                                nav.pop();
                                messenger.showSnackBar(
                                  const SnackBar(content: Text('Changes saved to Review Queue.')),
                                );
                              } catch (e) {
                                setDialogState(() => isSaving = false);
                                dialogMessenger.showSnackBar(
                                  SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Save failed. Please try again.')), backgroundColor: Colors.red[700]),
                                );
                              }
                            },
                            child: const Text('Save (Keep in Review)'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // Save + Commit
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFF63366),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: isSaving ? null : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final dialogMessenger = ScaffoldMessenger.of(dialogContext);
                              final nav = Navigator.of(dialogContext);
                              final currentValues = <String, String>{
                                for (final e in controllers.entries) e.key: e.value.text,
                              };
                              final validationError = ReviewFieldKeys.validateDirtyReviewInputs(
                                initialValues: initialValues,
                                currentValues: currentValues,
                              );
                              if (validationError != null) {
                                dialogMessenger.showSnackBar(
                                  SnackBar(content: Text(validationError), backgroundColor: Colors.red[700]),
                                );
                                return;
                              }
                              final updates = ReviewFieldKeys.buildDirtyReviewQueueUpdates(
                                initialValues: initialValues,
                                currentValues: currentValues,
                              );
                              setDialogState(() => isSaving = true);
                              try {
                                if (targetRef == null || user?.email == null) {
                                  nav.pop();
                                  return;
                                }
                                // Save dirty edits first (skip no-op update)
                                if (updates.isNotEmpty) {
                                  await targetRef.update(updates);
                                }
                                // Save edits first via canonical bulk_update
                                final bulkUpdates2 = <String, dynamic>{};
                                final loc2 = (updates['Storage Location'] ?? updates['storage_location'])?.toString().trim();
                                if (loc2 != null && loc2.isNotEmpty) {
                                  bulkUpdates2['storage_location'] = loc2;
                                }
                                final cond2 = updates['Condition']?.toString().trim();
                                if (cond2 != null && cond2.isNotEmpty) {
                                  bulkUpdates2['condition'] = cond2;
                                }
                                final notes2 = updates['Notes']?.toString().trim();
                                if (notes2 != null && notes2.isNotEmpty) {
                                  bulkUpdates2['notes'] = notes2;
                                }
                                if (bulkUpdates2.isNotEmpty) {
                                  final res = await HttpAuthClient.post(
                                    Uri.parse("$_apiUrl/api/review/bulk_update"),
                                    headers: {"Content-Type": "application/json"},
                                    body: jsonEncode({
                                      "user_email": user!.email,
                                      "review_ids": [docId],
                                      "updates": bulkUpdates2,
                                    }),
                                  );
                                  if (res.statusCode != 200) {
                                    throw Exception('Failed to save update: ${res.body}');
                                  }
                                }

                                // Then commit to main collection
                                final response = await HttpAuthClient.post(
                                  Uri.parse("$_apiUrl/api/review/commit"),
                                  headers: {"Content-Type": "application/json"},
                                  body: jsonEncode({
                                    "user_email": user!.email!.trim().toLowerCase(),
                                    "review_ids": [docId],
                                  }),
                                );
                                if (!mounted) return;
                                nav.pop();
                                if (response.statusCode == 200) {
                                  final snackText = ReviewHubScreen.snackbarFromCommitResponse(
                                    response.body,
                                    1,
                                  );
                                  messenger.showSnackBar(
                                    SnackBar(content: Text(snackText)),
                                  );
                                } else {
                                  messenger.showSnackBar(
                                    const SnackBar(content: Text('Saved, but commit failed — try committing from the hub.')),
                                  );
                                }
                              } catch (e) {
                                setDialogState(() => isSaving = false);
                                dialogMessenger.showSnackBar(
                                  SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'An error occurred while saving. Please try again.')), backgroundColor: Colors.red[700]),
                                );
                              }
                            },
                            icon: isSaving
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.check_circle_outline, size: 18),
                            label: const Text('Save & Commit', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).then((_) {
      // Dispose controllers when dialog closes
      for (final c in controllers.values) {
        c.dispose();
      }
    });
  }

  // ─── Bulk edit bottom sheet ───────────────────────────────────────────────
  void _showBulkEditDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: (Theme.of(context).brightness == Brightness.dark) ? const Color(0xFF1A1D27) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _BulkEditBottomSheet(
        itemCount: _selectedIds.length,
        onApply: _bulkUpdateItems,
      ),
    );
  }

  // ─── Quick Storage Location Dialog (NET-585) ──────────────────────────────
  void _showQuickStorageDialog(String docId, Map<String, dynamic> data, String currentLoc) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.email == null) return;

    final controller = TextEditingController(text: currentLoc);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const presets = ['Safe', 'Box 1', 'Box 2', 'Slab Box', 'Binder', 'Desk'];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.inventory_2_outlined, color: Color(0xFF2563EB), size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Set Storage Location',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${data['Year'] ?? ''} ${data['Denomination'] ?? 'Item'}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFC9A227),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      hintText: 'e.g. Safe Shelf 2, Box A',
                      hintStyle: TextStyle(color: isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.place_outlined, size: 20),
                      filled: true,
                      fillColor: isDark ? Colors.white.withAlpha(10) : const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onSubmitted: (val) async {
                      final newLoc = val.trim();
                      Navigator.of(ctx).pop();
                      await _saveQuickStorage(user.email!, docId, newLoc);
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Quick suggestions:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: presets.map((p) {
                      return ActionChip(
                        label: Text(p, style: const TextStyle(fontSize: 12)),
                        onPressed: () {
                          controller.text = p;
                          controller.selection = TextSelection.fromPosition(TextPosition(offset: p.length));
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () async {
                  final newLoc = controller.text.trim();
                  Navigator.of(ctx).pop();
                  await _saveQuickStorage(user.email!, docId, newLoc);
                },
                child: const Text('Save Location'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _saveQuickStorage(String userEmail, String docId, String newLoc) async {
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userEmail)
          .collection('review_queue')
          .doc(docId)
          .update({
        'storage_location': newLoc,
        'Storage Location': newLoc,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(newLoc.isEmpty ? 'Storage location cleared' : '📍 Storage location updated: $newLoc'),
          backgroundColor: const Color(0xFF10B981),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Failed to update storage location.')),
          backgroundColor: Colors.red[700],
        ),
      );
    }
  }

  // ─── Build ────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final testDocs = widget.testReviewDocs;
    final user = testDocs != null ? null : FirebaseAuth.instance.currentUser;
    if (testDocs == null && user == null) return const Center(child: Text("Please sign in."));

    Widget buildBodyFromEntries(List<({String id, Map<String, dynamic> data, DocumentReference<Map<String, dynamic>>? docRef})> docs) {
      if (docs.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 80, height: 80,
                  decoration: BoxDecoration(
                    color: const Color(0xFF22C55E).withAlpha(20),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check_circle_outline_rounded,
                      size: 48, color: Color(0xFF22C55E)),
                ),
                const SizedBox(height: 20),
                const Text('All Caught Up!',
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B))),
                const SizedBox(height: 8),
                const Text(
                  'No items waiting for review.\nScan an invoice or photograph a coin to add coins here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Color(0xFF64748B),
                      height: 1.5,
                      fontSize: 14),
                ),
              ],
            ),
          ),
        );
      }

      return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: docs.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _buildMorganGuideBanner();
          }
          try {
            final entry = docs[index - 1];
            final data = entry.data;
            final id = entry.id;
            final isSelected = _selectedIds.contains(id);
            final itemType = (data['item_type'] ?? 'coin').toString().toLowerCase();
            final isSet = itemType == 'set';

            // Safe confidence parsing — never default missing confidence to 100%
            double confidence = 0.0;
            try {
              final raw = data['confidence_score'] ?? data['composite_confidence'];
              if (raw != null) confidence = (raw as num).toDouble();
            } catch (_) {}

            if (isSet) {
              return _buildSetCard(id, data, isSelected);
            }

            return _buildCoinCard(
              id,
              data,
              isSelected,
              confidence,
              itemType,
              docRef: entry.docRef,
            );
          } catch (e) {
            return Card(
              color: Colors.red.shade50,
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                leading: const Icon(Icons.error_outline, color: Colors.red),
                title: const Text('Item Rendering Warning', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
                subtitle: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Unable to render this item.'), style: const TextStyle(fontSize: 12)),
              ),
            );
          }
        },
      );
    }

    final List<({String id, Map<String, dynamic> data, DocumentReference<Map<String, dynamic>>? docRef})>? staticPending =
        testDocs == null
            ? null
            : [
                for (int i = 0; i < testDocs.length; i++)
                  if ((testDocs[i]['status'] ?? 'pending').toString().toLowerCase() == 'pending')
                    (
                      id: (testDocs[i]['id'] ?? 'test_$i').toString(),
                      data: testDocs[i],
                      docRef: null,
                    ),
              ];

    return Scaffold(
      backgroundColor: const Color(0xFFF0F2F6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: [
            const Text('Review Hub', style: TextStyle(color: Color(0xFF31333F), fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
            const Spacer(),
            if (staticPending != null)
              Builder(builder: (context) {
                if (staticPending.isEmpty) return const SizedBox.shrink();
                final allSelected = _selectedIds.length == staticPending.length;
                return Row(
                  children: [
                    const Text('Select All', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Checkbox(
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        value: allSelected,
                        activeColor: const Color(0xFFF63366),
                        onChanged: (val) {
                          setState(() {
                            if (val == true) {
                              _selectedIds.addAll(staticPending.map((d) => d.id));
                            } else {
                              _selectedIds.clear();
                            }
                          });
                        },
                      ),
                    ),
                  ],
                );
              })
            else
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('users')
                    .doc(user!.email!)
                    .collection('review_queue')
                    .snapshots(),
                builder: (context, snapshot) {
                  final rawDocs = snapshot.data?.docs ?? [];
                  final docs = rawDocs.where((d) {
                    final status = (d.data()['status'] ?? 'pending').toString().toLowerCase();
                    return status == 'pending';
                  }).toList();
                  if (docs.isEmpty) return const SizedBox.shrink();

                  final allSelected = _selectedIds.length == docs.length && docs.isNotEmpty;
                  return Row(
                    children: [
                      const Text('Select All', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: Checkbox(
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          value: allSelected,
                          activeColor: const Color(0xFFF63366),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedIds.addAll(docs.map((d) => d.id));
                              } else {
                                _selectedIds.clear();
                              }
                            });
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'View Paper Trail (Scans & Invoices)',
            icon: const Icon(Icons.receipt_long_outlined, color: Color(0xFF475569)),
            onPressed: _showPaperTrailDialog,
          ),
          if (staticPending != null)
            Builder(builder: (context) {
              final highConfCount = staticPending.where((d) => ReviewHubScreen.isHighConfidenceItem(d.data)).length;
              if (highConfCount == 0) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: const Color(0xFFFFD700),
                    side: const BorderSide(color: Color(0xFFC9A227)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: const Icon(Icons.auto_awesome, size: 16, color: Color(0xFFFFD700)),
                  label: Text('Add All with 100% AI Confidence ($highConfCount)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  onPressed: () {},
                ),
              );
            })
          else
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user!.email!)
                  .collection('review_queue')
                  .snapshots(),
              builder: (context, snapshot) {
                final rawDocs = snapshot.data?.docs ?? [];
                final docs = rawDocs.where((d) {
                  final status = (d.data()['status'] ?? 'pending').toString().toLowerCase();
                  return status == 'pending';
                }).toList();
                final highConfCount = docs.where((d) => ReviewHubScreen.isHighConfidenceItem(d.data())).length;

                if (highConfCount == 0) return const SizedBox.shrink();

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: const Color(0xFFFFD700),
                      side: const BorderSide(color: Color(0xFFC9A227)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: const Icon(Icons.auto_awesome, size: 16, color: Color(0xFFFFD700)),
                    label: Text('Add All with 100% AI Confidence ($highConfCount)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    onPressed: () => _commitHighConfidence(docs),
                  ),
                );
              },
            ),
          if (_selectedIds.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: const Icon(Icons.check_circle_outline, size: 16),
                label: Text('Add Selected (${_selectedIds.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                onPressed: _isProcessing ? null : _commitSelected,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: const Icon(Icons.delete_outline, size: 16),
                label: Text('Delete Selected (${_selectedIds.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                onPressed: _deleteSelectedItems,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 16, left: 8),
              child: Center(
                child: Text('${_selectedIds.length} Selected', style: const TextStyle(color: Color(0xFFF63366), fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ],
      ),
      body: Stack(
        children: [
          if (staticPending != null)
            buildBodyFromEntries(staticPending)
          else
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user!.email!)
                  .collection('review_queue')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: const [
                      Icon(Icons.cloud_off_rounded, size: 40, color: Colors.red),
                      SizedBox(height: 12),
                      Text('Couldn\'t load review queue.',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: Color(0xFF1E293B))),
                      SizedBox(height: 4),
                      Text('Check your connection and try again.',
                          style: TextStyle(color: Color(0xFF64748B))),
                    ]),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFFD4A843)));
                }

                final rawDocs = (snapshot.data?.docs.toList() ?? []);
                final docs = rawDocs.where((d) {
                  final status = (d.data()['status'] ?? 'pending').toString().toLowerCase();
                  return status == 'pending';
                }).toList();
                docs.sort((a, b) {
                  final aData = a.data();
                  final bData = b.data();
                  final aTime = aData['created_at'];
                  final bTime = bData['created_at'];
                  if (aTime == null && bTime == null) return 0;
                  if (aTime == null) return 1;
                  if (bTime == null) return -1;
                  if (aTime is Timestamp && bTime is Timestamp) {
                    return bTime.compareTo(aTime);
                  }
                  return 0;
                });

                return buildBodyFromEntries([
                  for (final doc in docs)
                    (id: doc.id, data: doc.data(), docRef: doc.reference),
                ]);
              },
            ),

          // ── Floating action bar (shown when items are selected) ───────────
          if (_selectedIds.isNotEmpty)
            Positioned(
              bottom: 24,
              left: 24,
              right: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E1E),
                  borderRadius: BorderRadius.circular(100),
                  boxShadow: [BoxShadow(color: Colors.black.withAlpha(40), blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, color: Colors.white),
                      onPressed: _showBulkEditDialog,
                      tooltip: 'Bulk Edit',
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.white54),
                      onPressed: _isProcessing || _selectedIds.isEmpty ? null : _deleteSelectedItems,
                      tooltip: 'Discard',
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
                      ),
                      onPressed: _isProcessing ? null : _commitSelected,
                      icon: _isProcessing
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_circle_outline),
                      label: Text(_isProcessing ? 'Processing...' : 'Add Selected (${_selectedIds.length})'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ─── Set Card ─────────────────────────────────────────────────────────────
  Widget _buildSetCard(String id, Map<String, dynamic> data, bool isSelected) {
    final setName = data['Original Description from source']
        ?? data['Theme/Subject']
        ?? data['Denomination']
        ?? 'Coin Set';
    final setSize    = (data['set_size'] as num?)?.toInt() ?? 0;
    final costLabel  = data['set_cost_label'] ?? data['Purchase Cost'] ?? 'N/A';
    final retailer   = (data['retailer_website'] ?? data['retailer'] ?? data['Retailer/Website']) ?? 'Unknown';
    final srcFile    = data['source_file']?.toString() ?? '';

    // Expand set_contents for the preview list
    final rawContents = data['set_contents'];
    final List<dynamic> contents = (rawContents is List) ? rawContents : [];

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: isSelected ? 4 : 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected ? const Color(0xFFF63366) : const Color(0xFF2563EB).withAlpha(120),
          width: isSelected ? 2 : 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Title row ──────────────────────────────────────────────
            Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: Checkbox(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    value: isSelected,
                    activeColor: const Color(0xFFF63366),
                    onChanged: (val) {
                      setState(() {
                        if (val == true) { _selectedIds.add(id); }
                        else { _selectedIds.remove(id); }
                      });
                    },
                  ),
                ),
                const SizedBox(width: 4),
                _buildBadge('🗂️ SET', const Color(0xFF2563EB)),
                _buildMemoryAssistedBadge(data),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    setName.toString(),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: Color(0xFF1E293B),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: Text(
                '$costLabel  •  $retailer',
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            ),

            if (data['possible_duplicate'] == true) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 48),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.amber.withAlpha(30),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.withAlpha(140)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 14, color: Colors.amber),
                      const SizedBox(width: 5),
                      Text(
                        'Possible Duplicate: ${data['duplicate_reason'] ?? 'Matches existing collection item'}',
                        style: const TextStyle(color: Colors.amber, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            // ── Contents preview ───────────────────────────────────────
            if (contents.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                margin: const EdgeInsets.only(left: 16),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withAlpha(12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2563EB).withAlpha(40)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Contains $setSize coins:',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF2563EB),
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: contents.take(12).map((c) {
                        final coin = c as Map<String, dynamic>? ?? {};
                        final yr = coin['Year']?.toString() ?? '';
                        final mm = MintHelpers.readMintMark(coin);
                        final dn = coin['Denomination']?.toString() ?? '';
                        final label = [yr + (mm.isNotEmpty ? '-$mm' : ''), dn]
                            .where((s) => s.isNotEmpty).join(' ');
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                        );
                      }).toList()
                        ..addAll(contents.length > 12 ? [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB).withAlpha(20),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text('+${contents.length - 12} more',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF2563EB), fontWeight: FontWeight.bold)),
                          )
                        ] : []),
                    ),
                  ],
                ),
              ),
            ],

            // ── Source file ────────────────────────────────────────────
            if (srcFile.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 16),
                child: Row(children: [
                  const Icon(Icons.insert_drive_file_outlined, size: 11, color: Color(0xFFF63366)),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(srcFile,
                      style: const TextStyle(color: Color(0xFFF63366), fontSize: 11, fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),

            const Divider(height: 20),

            // ── Action buttons ─────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2563EB),
                      side: const BorderSide(color: Color(0xFF2563EB)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _isProcessing ? null : () {
                      final name = data['Original Description from source']
                          ?? data['Theme/Subject']
                          ?? data['Denomination']
                          ?? 'This Set';
                      _keepSetAsIs(id, name.toString());
                    },
                    icon: const Icon(Icons.collections_bookmark_outlined, size: 16),
                    label: const Text('Keep as Set', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF63366),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _isProcessing ? null : () {
                      final name = data['Original Description from source']
                          ?? data['Theme/Subject']
                          ?? data['Denomination']
                          ?? 'This Set';
                      _breakUpSet(id, name.toString(), setSize);
                    },
                    icon: const Icon(Icons.call_split_rounded, size: 16),
                    label: const Text('Break Up Set →', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMorganGuideBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC9A227).withAlpha(140)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MorganOwlAvatar(
            size: 40,
            borderWidth: 1.5,
            borderColor: Color(0xFFC9A227),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Morgan Ingestion Assistant',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFFD700),
                    fontSize: 14,
                    letterSpacing: 0.5,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Hoo! I\'ve scanned your checklist or invoice. Verify the extracted subjects below, set your collection condition, and commit them directly to your vault!',
                  style: TextStyle(
                    color: Color(0xFFCBD5E1),
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Coin Card (standard + paper_currency / medal / stamp / other) ────────
  Widget _buildCoinCard(
    String id,
    Map<String, dynamic> data,
    bool isSelected,
    double confidence,
    String itemType, {
    DocumentReference<Map<String, dynamic>>? docRef,
  }) {
    final isFromSet = data['from_set'] == true;
    final typeMeta  = _typeMetaMap[itemType];
    final condStr = (data['Condition'] ?? '').toString().trim();
    final hasCondition = condStr.isNotEmpty && condStr != 'Unspecified / Raw';
    final storageLoc = (data['Storage Location'] ?? data['storage_location'] ?? '').toString().trim();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: isSelected ? 4 : 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected ? const Color(0xFFF63366) : const Color(0xFFE2E6E9),
          width: isSelected ? 2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: Checkbox(
                materialTapTargetSize: MaterialTapTargetSize.padded,
                value: isSelected,
                activeColor: const Color(0xFFF63366),
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedIds.add(id);
                    } else {
                      _selectedIds.remove(id);
                    }
                  });
                },
              ),
            ),
            const SizedBox(width: 8),
            _buildCoinThumbnail(data),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Builder(builder: (_) {
                        final dispMm = MintHelpers.formatMintMarkForDisplay(
                          MintHelpers.readMintFacility(data),
                          MintHelpers.readMintMark(data),
                          knownNoMintMark: data['mint_mark_verified_none'] == true,
                        );
                        return Text(
                          '${data['Year'] ?? 'Unknown'} ${data['Denomination'] ?? 'Item'}${dispMm.isNotEmpty ? ' ($dispMm)' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFFC9A227)),
                        );
                      }),
                      const SizedBox(width: 8),
                      if (hasCondition)
                        GradeBadgeWidget(gradeCode: condStr)
                      else
                        InkWell(
                          onTap: () => _showCoinEditDialog(id, data, docRef: docRef),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.orange.withAlpha(25),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: Colors.orange.withAlpha(160)),
                            ),
                            child: const Text('Set Condition', style: TextStyle(color: Colors.orange, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      _buildMemoryAssistedBadge(data),
                      const Spacer(),
                      // item_type badge (only shown for non-coin types)
                      if (typeMeta != null) ...[
                        _buildBadge(typeMeta.label, typeMeta.color),
                        const SizedBox(width: 6),
                      ],
                      ReviewHubScreen.buildConfidenceOrNeedsReviewBadge(
                        data,
                        confidence: confidence,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  () {
                    final yr       = (data['Year'] ?? '').toString().trim();
                    final mm       = MintHelpers.readMintMark(data);
                    final den      = (data['Denomination'] ?? '').toString().trim();
                    final ser      = (data['Program/Series'] ?? '').toString().trim();
                    final offTitle = (data['official_us_mint_title'] ?? data['Official US Mint Title'] ?? '').toString().trim();
                    final theme    = (data['theme_subject'] ?? data['Theme/Subject'] ?? '').toString().trim();
                    final mmPart   = mm.isNotEmpty ? '-$mm' : '';
                    String displayTitle;
                    if (offTitle.isNotEmpty) {
                      displayTitle = offTitle;
                    } else if (theme.isNotEmpty) {
                      displayTitle = theme;
                    } else if (ser.isNotEmpty && yr.isNotEmpty) {
                      displayTitle = '$yr$mmPart $ser';
                    } else if (ser.isNotEmpty) {
                      displayTitle = ser;
                    } else if (yr.isNotEmpty || den.isNotEmpty) {
                      displayTitle = '$yr$mmPart${den.isNotEmpty ? ' $den' : ''}'.trim();
                    } else {
                      displayTitle = 'Numismatic Item';
                    }
                    final needsReview = !ReviewHubScreen.passesMathSanityCheck(data) ||
                        !ReviewHubScreen.passesDataQualityGate(data) ||
                        data['status'] == 'quarantined' ||
                        data['review_needed'] == true;
                    final reasonText = (data['needs_review_reason'] ?? '').toString().trim();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayTitle,
                          style: TextStyle(
                            color: needsReview ? Colors.amber[800] : const Color(0xFF475569),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (needsReview)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(
                              children: [
                                const Icon(Icons.warning_amber_rounded, size: 13, color: Colors.amber),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    reasonText.isNotEmpty
                                        ? reasonText
                                        : 'Quarantined: Subject Verification Needed',
                                    style: const TextStyle(color: Colors.amber, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  }(),

                  // "From Set" amber chip
                  if (data['possible_duplicate'] == true) ...[
                    const SizedBox(height: 6),
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.amber.withAlpha(30),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.amber.withAlpha(140)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.warning_amber_rounded, size: 13, color: Colors.amber),
                            const SizedBox(width: 4),
                            Text(
                              'Possible Duplicate: ${data['duplicate_reason'] ?? 'Matches existing coin'}',
                              style: const TextStyle(color: Colors.amber, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ],
                  if (isFromSet) ...[
                    const SizedBox(height: 6),
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.amber.withAlpha(30),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.amber.withAlpha(120)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.collections_bookmark_outlined, size: 12, color: Colors.amber),
                            const SizedBox(width: 4),
                            Text(
                              'From Set: ${data['set_name'] ?? 'Unknown Set'}',
                              style: const TextStyle(color: Colors.amber, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ]),
                    if ((data['set_cost_label'] ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          'Cost: ${data['set_cost_label']}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        ),
                      ),
                  ],

                  if ((data['Variety'] ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFFF63366).withAlpha(10), borderRadius: BorderRadius.circular(4)),
                        child: Text(
                          'Variety: ${data['Variety']}',
                          style: const TextStyle(color: Color(0xFFF63366), fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                      ),
                    ),
                  const Divider(height: 24),
                  () {
                    final rawCost = data['Purchase Cost'] ?? data['Cost'];
                    final qtyVal = data['Quantity'] ?? data['qty'];
                    final cleanQty = qtyVal != null ? int.tryParse(qtyVal.toString()) ?? 1 : 1;

                    String costStr;
                    if (cleanQty > 1) {
                      if (data['unit_cost_cents'] != null) {
                        costStr = '\$${((data['unit_cost_cents'] as num) / 100.0).toStringAsFixed(2)} each';
                      } else if (data['unit_cost'] != null && data['unit_cost'] is num) {
                        costStr = '\$${formatCurrency(data['unit_cost'] as num)} each';
                      } else if (data['line_total'] != null && data['line_total'] is num) {
                        costStr = '\$${formatCurrency((data['line_total'] as num) / cleanQty)} each';
                      } else if (rawCost != null && rawCost is num) {
                        costStr = '\$${formatCurrency(rawCost)} each';
                      } else if (rawCost != null && num.tryParse(rawCost.toString()) != null) {
                        costStr = '\$${formatCurrency(num.parse(rawCost.toString()))} each';
                      } else {
                        costStr = rawCost != null ? '$rawCost each' : 'N/A';
                      }
                    } else {
                      if (data['unit_cost_cents'] != null) {
                        costStr = '\$${((data['unit_cost_cents'] as num) / 100.0).toStringAsFixed(2)}';
                      } else if (data['unit_cost'] != null && data['unit_cost'] is num) {
                        costStr = '\$${formatCurrency(data['unit_cost'] as num)}';
                      } else if (data['line_total'] != null && data['line_total'] is num) {
                        costStr = '\$${formatCurrency(data['line_total'] as num)}';
                      } else if (rawCost != null && rawCost is num) {
                        costStr = '\$${formatCurrency(rawCost)}';
                      } else if (rawCost != null && num.tryParse(rawCost.toString()) != null) {
                        costStr = '\$${formatCurrency(num.parse(rawCost.toString()))}';
                      } else {
                        costStr = rawCost?.toString() ?? 'N/A';
                      }
                    }

                    final rawFee = data['allocated_fees'] ?? data['Allocated Fees'] ?? data['shipping_fee'] ?? data['Fee'] ?? data['fee'];
                    final feeNum = rawFee == null
                        ? 0.0
                        : (rawFee is num
                            ? rawFee.toDouble()
                            : (double.tryParse(rawFee.toString().replaceAll('\$', '').trim()) ?? 0.0));
                    final feeLabel = (cleanQty > 1 && feeNum > 0) ? 'Order Fee' : 'Fee';
                    final feeStr = (cleanQty > 1 && feeNum > 0)
                        ? '\$${formatCurrency(feeNum)} (\$${formatCurrency(feeNum / cleanQty)}/ea)'
                        : '\$${formatCurrency(feeNum)}';

                    final isChecklist = data['source_type'] == 'checklist_scan';
                    final sourceLabel = isChecklist ? 'Ingestion Source' : 'Retailer';
                    final sourceVal = isChecklist ? 'Checklist Scan' : ((data['retailer_website'] ?? data['retailer'] ?? data['Retailer/Website']) ?? 'N/A').toString();

                    return Wrap(
                      spacing: 24,
                      runSpacing: 12,
                      children: [
                        _buildMetaItem(sourceLabel, sourceVal, isChecklist ? Icons.checklist_rtl : Icons.storefront),
                        _buildMetaItem('Invoice #', ((data['retailer_invoice_num'] ?? data['invoice_number'] ?? data['Retailer Invoice #']) ?? 'N/A').toString(), Icons.receipt),
                        _buildMetaItem('Cost', costStr, Icons.attach_money),
                        _buildMetaItem(feeLabel, feeStr, Icons.local_shipping_outlined, width: (cleanQty > 1 && feeNum > 0) ? 175 : 140),
                        _buildMetaItem('Item #', ((data['retailer_item_num'] ?? data['item_number'] ?? data['Retailer Item No.']) ?? 'N/A').toString(), Icons.tag),
                        _buildMetaItem('QTY', cleanQty.toString(), Icons.numbers),
                        _buildMetaItem('Date', (data['purchase_date'] ?? data['Purchase Date'] ?? 'N/A').toString(), Icons.calendar_today),
                        InkWell(
                          key: const Key('review_card_storage_control'),
                          onTap: () => _showQuickStorageDialog(id, data, storageLoc),
                          borderRadius: BorderRadius.circular(4),
                          child: _buildMetaItem(
                            'Storage',
                            storageLoc.isNotEmpty
                                ? '$storageLoc (click to edit)'
                                : 'Click here to enter storage location',
                            Icons.inventory_2_outlined,
                            onTap: () => _showQuickStorageDialog(id, data, storageLoc),
                            width: 220,
                            maxLines: 2,
                          ),
                        ),
                      ],
                    );
                  }(),
                  () {
                    final origDesc = (data['Original Description from source'] ?? '').toString().trim();
                    final srcLbl = (data['source_label'] ?? '').toString().trim();
                    final retName = (data['retailer_website'] ?? data['retailer'] ?? data['Retailer/Website'] ?? '').toString().trim();
                    final retLower = retName.toLowerCase();
                    final effectiveSrcLabel = srcLbl.isNotEmpty
                        ? srcLbl
                        : (retLower.contains('united states mint') || retLower.contains('us mint') || retLower.contains('usmint')
                            ? 'US Mint Invoice'
                            : (retName.isNotEmpty && retName.toUpperCase() != 'N/A' ? '$retName Invoice' : ''));
                    final hasValidDesc = origDesc.isNotEmpty && origDesc.toUpperCase() != 'N/A';
                    if (!hasValidDesc && effectiveSrcLabel.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    final displayText = hasValidDesc && effectiveSrcLabel.isNotEmpty
                        ? '$effectiveSrcLabel — "$origDesc"'
                        : (hasValidDesc ? 'Source Desc: "$origDesc"' : 'Source: $effectiveSrcLabel');
                    return Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        displayText,
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, fontStyle: FontStyle.italic),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }(),
                  if ((data['source_file'] ?? '').toString().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.insert_drive_file_outlined, size: 13, color: Color(0xFF64748B)),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              'Scan File: ${data['source_file']}',
                              style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            // ── Card Action Buttons ──────────
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  key: const Key('review_card_edit_btn'),
                  onPressed: () => _showCoinEditDialog(id, data, docRef: docRef),
                  icon: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFF334155)),
                  label: const Text(
                    'Edit',
                    style: TextStyle(color: Color(0xFF334155), fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: const Size(0, 36),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(height: 4),
                Tooltip(
                  message: 'Delete from review queue',
                  child: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Color(0xFFEF4444)),
                    onPressed: () => _confirmDeleteSingleItem(id, data),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetaItem(
    String label,
    String value,
    IconData icon, {
    VoidCallback? onTap,
    double width = 140,
    int maxLines = 1,
  }) {
    final content = SizedBox(
      width: width,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: const Color(0xFF94A3B8)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.bold)),
                Text(
                  value,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: onTap != null && (value.startsWith('+') || value.startsWith('Click here'))
                        ? const Color(0xFF2563EB)
                        : const Color(0xFF475569),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (onTap != null) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: content,
      );
    }
    return content;
  }

  Widget _buildCoinThumbnail(Map<String, dynamic> data) {
    final canon = CanonicalMintAssetService.resolveFromMap(data);
    final rawUrl = canon?.obverseUrl ??
        (data['image_url_obverse'] ??
            data['image_url'] ??
            data['obverse_url'] ??
            data['reference_image_url'] ??
            data['image'] ??
            '')
        .toString()
        .trim();

    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: rawUrl.isNotEmpty
          ? Image.network(
              rawUrl,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Icon(Icons.monetization_on_outlined, size: 28, color: Color(0xFFC9A227)),
              ),
            )
          : const Center(
              child: Icon(Icons.monetization_on_outlined, size: 28, color: Color(0xFFC9A227)),
            ),
    );
  }

  Widget _buildBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withAlpha(60)),
      ),
      child: Text(
        text,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildMemoryAssistedBadge(Map<String, dynamic> data) {
    final isMemoryAssisted = data['few_shot_enhanced'] == true ||
        data['ai_memory_applied'] == true ||
        data['exemplar_id'] != null;
    if (!isMemoryAssisted) return const SizedBox.shrink();

    final memoryNote = (data['exemplar_note'] ??
            data['few_shot_context'] ??
            'Extracted using verified Human-in-the-Loop AI memory rule.')
        .toString();

    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: memoryNote,
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1B4B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF8B5CF6)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(80),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        textStyle: const TextStyle(color: Color(0xFFE0E7FF), fontSize: 12, height: 1.3),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF7C3AED).withAlpha(35),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFF8B5CF6).withAlpha(180)),
          ),
          child: const Text(
            '🧠 AI Memory Assisted',
            style: TextStyle(
              color: Color(0xFFA78BFA),
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Program/Series picker data ───────────────────────────────────────────────
// label  = displayed in the dropdown list
// value  = canonical string written to Firestore Program/Series field
// Circulating 2026 redesigns share the "United States Semiquincentennial" value.
// Privy bullion (ASE, Morgan, Peace, Buffalo, Gold Eagle) keep parent series.

class _ProgramOption {
  final String label;
  final String value;
  const _ProgramOption(this.label, this.value);

  /// Checks if this option matches a search query (case-insensitive substring).
  bool matches(String query) {
    final q = query.toLowerCase();
    return label.toLowerCase().contains(q) || value.toLowerCase().contains(q);
  }
}

// Ordered program list — appears on focus when the text field is empty (first 8 shown).
// On typing, all matching entries are shown.
const List<_ProgramOption> _kProgramOptions = [
  // ── 2026 America250 ───────────────────────────────────────────────────────
  _ProgramOption('2026 Semiquincentennial (Circulating Redesigns)', 'United States Semiquincentennial'),
  _ProgramOption('American Silver Eagle (2026 with 250 Privy)', 'American Silver Eagle'),
  _ProgramOption('Morgan Silver Dollar (2026 with 250 Privy)', 'Morgan Dollar'),
  _ProgramOption('Peace Silver Dollar (2026 with 250 Privy)', 'Peace Dollar'),
  _ProgramOption('American Buffalo Gold (2026 with 250 Privy)', 'American Buffalo'),
  _ProgramOption('American Gold Eagle (2026 with 250 Privy)', 'American Gold Eagle'),
  _ProgramOption('American Innovation \$1 (2026 with 250 Privy)', 'American Innovation Dollar'),
  _ProgramOption('Native American \$1 / Sacagawea Dollar', 'Native American \$1'),
  // ── Other major programs ──────────────────────────────────────────────────
  _ProgramOption('American Women Quarters', 'American Women Quarters'),
  _ProgramOption('50 State Quarters', '50 State Quarters'),
  _ProgramOption('America the Beautiful Quarters', 'America the Beautiful Quarters'),
  _ProgramOption('National Park Quarters', 'National Park Quarters'),
  _ProgramOption('Washington Crossing the Delaware Quarter', 'Washington Crossing the Delaware Quarter'),
  _ProgramOption('Morgan Dollar', 'Morgan Dollar'),
  _ProgramOption('Peace Dollar', 'Peace Dollar'),
  _ProgramOption('American Silver Eagle', 'American Silver Eagle'),
  _ProgramOption('American Gold Eagle', 'American Gold Eagle'),
  _ProgramOption('American Buffalo', 'American Buffalo'),
  _ProgramOption('Lincoln Cent / Memorial Cent', 'Lincoln Cent'),
  _ProgramOption('Jefferson Nickel', 'Jefferson Nickel'),
  _ProgramOption('Roosevelt Dime', 'Roosevelt Dime'),
  _ProgramOption('Kennedy Half Dollar', 'Kennedy Half Dollar'),
  _ProgramOption('Eisenhower Dollar', 'Eisenhower Dollar'),
  _ProgramOption('Susan B. Anthony Dollar', 'Susan B. Anthony Dollar'),
  _ProgramOption('Presidential Dollar', 'Presidential Dollar'),
  _ProgramOption('American Innovation Dollar', 'American Innovation Dollar'),
  _ProgramOption('Bicentennial (1976)', 'Bicentennial Program'),
  _ProgramOption('Commemorative Dollar', 'Commemorative Dollar'),
  _ProgramOption('American Palladium Eagle', 'American Palladium Eagle'),
  _ProgramOption('American Platinum Eagle', 'American Platinum Eagle'),
];

// ─── Helper data class ────────────────────────────────────────────────────────

class _ItemTypeMeta {
  final String label;
  final Color  color;
  const _ItemTypeMeta({required this.label, required this.color});
}

class _BulkEditBottomSheet extends StatefulWidget {
  final int itemCount;
  final Future<void> Function(Map<String, dynamic> updates) onApply;

  const _BulkEditBottomSheet({
    required this.itemCount,
    required this.onApply,
  });

  @override
  State<_BulkEditBottomSheet> createState() => _BulkEditBottomSheetState();
}

class _BulkEditBottomSheetState extends State<_BulkEditBottomSheet> {
  final TextEditingController _locationController = TextEditingController();
  final TextEditingController _costController = TextEditingController();
  final TextEditingController _dateController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _locationController.dispose();
    _costController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Widget _buildField(String label, TextEditingController controller, IconData icon) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A)),
        decoration: InputDecoration(
          prefixIcon: Icon(icon, color: isDark ? Colors.white38 : const Color(0xFF94A3B8), size: 20),
          labelText: label,
          labelStyle: TextStyle(color: isDark ? Colors.white38 : const Color(0xFF94A3B8)),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
            borderRadius: BorderRadius.circular(12),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: Color(0xFFF63366)),
            borderRadius: BorderRadius.circular(12),
          ),
          filled: true,
          fillColor: isDark ? Colors.white.withAlpha(10) : const Color(0xFFF8FAFC),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    final locText = _locationController.text.trim();
    final costText = _costController.text.trim();
    final dateText = _dateController.text.trim();

    final updates = <String, dynamic>{};
    if (locText.isNotEmpty) {
      updates['storage_location'] = locText;
    }
    if (costText.isNotEmpty) {
      final cleaned = costText.replaceAll(RegExp(r'[\$,\s]'), '');
      final parsedCost = double.tryParse(cleaned);
      if (parsedCost == null || parsedCost.isNaN || parsedCost.isInfinite || parsedCost < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Invalid Cost. Enter a non-negative number (e.g. 12.50).'),
            backgroundColor: Colors.red[700],
          ),
        );
        return;
      }
      updates['cost'] = parsedCost;
    }
    if (dateText.isNotEmpty) {
      updates['purchase_date'] = dateText;
    }
    if (updates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter at least one field to update.')),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      await widget.onApply(updates);
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 24,
        right: 24,
        top: 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Bulk Edit Metadata',
            style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Applying to ${widget.itemCount} selected items.',
            style: TextStyle(color: isDark ? Colors.white54 : const Color(0xFF64748B)),
          ),
          const SizedBox(height: 24),
          _buildField('Storage Location', _locationController, Icons.inventory_2_outlined),
          _buildField('Cost per Item', _costController, Icons.attach_money),
          _buildField('Purchase Date', _dateController, Icons.calendar_today),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF63366),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _submitting ? null : _submit,
              child: const Text('Apply Changes', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

@visibleForTesting
class PaperTrailReceiptsDialogContent extends StatefulWidget {
  final String userEmail;
  final String apiUrl;

  const PaperTrailReceiptsDialogContent({
    super.key,
    required this.userEmail,
    required this.apiUrl,
  });

  @override
  State<PaperTrailReceiptsDialogContent> createState() =>
      _PaperTrailReceiptsDialogContentState();
}

class _PaperTrailReceiptsDialogContentState
    extends State<PaperTrailReceiptsDialogContent> {
  bool _loading = true;
  List<dynamic> _receipts = [];

  @override
  void initState() {
    super.initState();
    _loadReceipts();
  }

  Future<void> _loadReceipts() async {
    List<dynamic> receipts = [];
    try {
      final res = await HttpAuthClient.get(
        Uri.parse(
            "${widget.apiUrl}/api/receipts/${Uri.encodeComponent(widget.userEmail)}"),
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        receipts = List<dynamic>.from(body['receipts'] ?? []);
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _receipts = receipts;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(color: Color(0xFFFFD700)),
        ),
      );
    }

    if (_receipts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.inventory_2_outlined, color: Colors.white38, size: 40),
            SizedBox(height: 12),
            Text(
              'No uploaded scans or receipts found for this session.',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withAlpha(15),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white12),
          ),
          child: Text(
            ReviewHubScreen.formatPaperTrailHeaderSummary(_receipts),
            key: const Key('paper_trail_summary_header'),
            style: const TextStyle(
              color: Color(0xFFFFD700),
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _receipts.length,
            separatorBuilder: (context, index) =>
                const Divider(color: Colors.white10),
            itemBuilder: (context, idx) {
              final r = _receipts[idx] as Map<String, dynamic>;
              final receiptId = (r['receipt_id'] ?? '').toString();
              final name = (r['original_filename'] ??
                      r['receipt_id'] ??
                      'Document ${idx + 1}')
                  .toString();
              final rawDate = r['uploaded_at'] ?? r['invoice_date'];
              String date = 'Recent';
              if (rawDate != null && rawDate.toString().isNotEmpty) {
                try {
                  final dt = DateTime.parse(rawDate.toString()).toLocal();
                  date =
                      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
                } catch (_) {
                  date = rawDate.toString().split('T').first;
                }
              }
              final isPdf = name.toLowerCase().endsWith('.pdf');
              final isImg = name.toLowerCase().endsWith('.jpg') ||
                  name.toLowerCase().endsWith('.jpeg') ||
                  name.toLowerCase().endsWith('.png') ||
                  name.toLowerCase().endsWith('.webp');
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  isPdf
                      ? Icons.picture_as_pdf
                      : (isImg
                          ? Icons.image_outlined
                          : Icons.description_outlined),
                  color: isPdf
                      ? const Color(0xFF60A5FA)
                      : (isImg
                          ? const Color(0xFF34D399)
                          : const Color(0xFFA78BFA)),
                  size: 28,
                ),
                title: Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                subtitle: Text(
                  ReviewHubScreen.formatPaperTrailSubtitle(r, date),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          final res = await HttpAuthClient.get(
                            Uri.parse(
                                "${widget.apiUrl}/api/receipts/${Uri.encodeComponent(widget.userEmail)}/${Uri.encodeComponent(receiptId)}/view_url"),
                          );
                          if (res.statusCode == 200) {
                            final data = jsonDecode(res.body);
                            final url = data['signed_url'] ?? data['url'];
                            if (url != null && url.toString().isNotEmpty) {
                              final uri = Uri.parse(url.toString());
                              final launched = await launchUrl(uri,
                                  mode: LaunchMode.externalApplication);
                              if (!launched) {
                                await launchUrl(uri,
                                    mode: LaunchMode.platformDefault);
                              }
                            } else {
                              messenger.showSnackBar(const SnackBar(
                                  content: Text('Document URL not available')));
                            }
                          } else {
                            final msg =
                                res.body.isNotEmpty ? ': ${res.body}' : '';
                            messenger.showSnackBar(SnackBar(
                                content: Text(
                                    'Could not open document (HTTP ${res.statusCode})$msg')));
                          }
                        } catch (e) {
                          messenger.showSnackBar(SnackBar(
                              content: Text(NumistaErrorHelper.toUserFriendly(
                                  e,
                                  fallback:
                                      'Error opening file. Please try again.'))));
                        }
                      },
                      icon: const Icon(Icons.open_in_new,
                          size: 14, color: Color(0xFFFFD700)),
                      label: const Text('View Scan',
                          style: TextStyle(
                              color: Color(0xFFFFD700), fontSize: 12)),
                    ),
                    TextButton.icon(
                      key: Key('paper_trail_delete_btn_$receiptId'),
                      icon: const Icon(Icons.delete_outline,
                          size: 16, color: Colors.redAccent),
                      label: const Text(
                        'Delete',
                        style: TextStyle(color: Colors.redAccent, fontSize: 12),
                      ),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (delCtx) => AlertDialog(
                            backgroundColor: const Color(0xFF1E293B),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                            title: const Text(
                              'Delete Document from Paper Trail?',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16),
                            ),
                            content: Text(
                              'This will remove "$name" from your Paper Trail and permanently delete its stored scan file (unless another invoice shares it). Linked coins in your vault will remain intact.',
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 13),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(delCtx),
                                child: const Text('Cancel',
                                    style: TextStyle(color: Colors.white60)),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.redAccent),
                                onPressed: () async {
                                  Navigator.pop(delCtx);
                                  try {
                                    final res = await HttpAuthClient.delete(
                                      Uri.parse(
                                          "${widget.apiUrl}/api/receipts/${Uri.encodeComponent(widget.userEmail)}/${Uri.encodeComponent(receiptId)}?purge_blob=true"),
                                    );
                                    if (res.statusCode == 200) {
                                      bool gcsDeleted = false;
                                      try {
                                        final parsed = jsonDecode(res.body);
                                        if (parsed is Map) {
                                          gcsDeleted =
                                              parsed['gcs_blob_deleted'] ==
                                                  true;
                                        }
                                      } catch (_) {}
                                      if (mounted) {
                                        setState(() {
                                          _receipts.removeAt(idx);
                                        });
                                      }
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(gcsDeleted
                                                ? 'Document and stored scan deleted from Paper Trail'
                                                : 'Document deleted from Paper Trail'),
                                          ),
                                        );
                                      }
                                    } else {
                                      throw Exception(
                                          'Server returned ${res.statusCode}');
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                              NumistaErrorHelper.toUserFriendly(
                                                  e,
                                                  fallback:
                                                      'Failed to delete document. Please try again.')),
                                        ),
                                      );
                                    }
                                  }
                                },
                                child: const Text('Delete',
                                    style: TextStyle(color: Colors.white)),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
