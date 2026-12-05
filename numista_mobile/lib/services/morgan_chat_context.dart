import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import '../services/auth_service.dart';
import '../services/guest_seed_service.dart';
import '../services/set_expansion_helper.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  MorganChatContext
//  ─────────────────
//  Loads the user's collection from Firestore and builds a plain-English
//  system-prompt snippet that Morgan uses as her "memory" in every chat.
//
//  Designed to be fast (cached for the session) and resilient (returns an
//  empty context gracefully if Firestore is offline or the collection is empty).
// ══════════════════════════════════════════════════════════════════════════════

class MorganCollectionContext {
  // ── Metrics ──────────────────────────────────────────────────────────────
  final int totalCoins;
  final double portfolioValue;   // sum of AI Estimated Value
  final double acquisitionCost;  // sum of Cost
  final double profit;           // portfolioValue - acquisitionCost

  // ── Breakdown ─────────────────────────────────────────────────────────────
  final List<String> topCoinsByValue;   // "1921 Morgan Silver Dollar — $225.00"
  final List<String> recentlyAdded;     // last 5 added
  final Map<String, int> byDenomination;
  final Map<String, int> bySeries;
  final Set<String> metals;
  final int gradeCount;  // coins with a numeric PCGS/NGC grade

  // ── Golden Schema Verification Indicators ──────────────────────────────────
  final int verifiedCount;       // coins with verification_confidence == HIGH or cert number
  final int unverifiedCount;     // unverified or self-entered coins

  // ── Valuation completeness (Fix 5) ────────────────────────────────────────
  final bool isValuationIncomplete;
  final int unvaluedCount;

  // ── Owner ────────────────────────────────────────────────────────────────
  final String userName;

  const MorganCollectionContext({
    required this.totalCoins,
    required this.portfolioValue,
    required this.acquisitionCost,
    required this.profit,
    required this.topCoinsByValue,
    required this.recentlyAdded,
    required this.byDenomination,
    required this.bySeries,
    required this.metals,
    required this.gradeCount,
    required this.verifiedCount,
    required this.unverifiedCount,
    this.isValuationIncomplete = false,
    this.unvaluedCount = 0,
    required this.userName,
  });

  bool get isEmpty => totalCoins == 0;

  // ── Build the system-prompt string (Max ~1,200 tokens) ─────────────────────
  String get systemPrompt {
    if (isEmpty) {
      return '''You are Morgan, an expert AI numismatic guide for Numista.AI.
Your user, $userName, is just getting started and has not yet added any coins.
Be warm, encouraging, and guide them through how to add their first coin.
Always speak in plain English — avoid jargon.
Keep responses concise (1-3 short paragraphs max).''';
    }

    final topList = topCoinsByValue.take(8).join('\n  • ');
    final recentList = recentlyAdded.take(5).join(', ');
    final denomList = byDenomination.entries
        .take(6)
        .map((e) => '${e.key}: ${e.value}')
        .join(', ');
    final seriesList = bySeries.entries
        .take(5)
        .map((e) => '${e.key}: ${e.value}')
        .join(', ');
    final metalList = metals.join(', ');
    final suppressLossHeadline = isValuationIncomplete && profit < 0;
    final profitStr = suppressLossHeadline
        ? 'Pending full catalog valuation ($unvaluedCount items unvalued / valuation incomplete — do NOT quote an unadjusted loss)'
        : (profit >= 0
            ? '+\$${profit.toStringAsFixed(2)}'
            : '-\$${profit.abs().toStringAsFixed(2)}');
    final incompleteConstraint = suppressLossHeadline
        ? '\n  - IMPORTANT: Full catalog valuation is incomplete or awaiting refresh; do NOT quote an unadjusted dollar loss or say the collection is down.'
        : '';

    return '''You are Morgan, an expert AI numismatic guide for Numista.AI.
You know $userName's coin collection intimately. Here is their current collection summary:

COLLECTION METRICS (GOLDEN SCHEMA VERIFIED):
  • Total Coins: $totalCoins ($verifiedCount Verified / PCGS/NGC Slabs, $unverifiedCount Self-Entered)
  • Estimated Portfolio Value: \$${portfolioValue.toStringAsFixed(2)}
  • Total Acquisition Cost: \$${acquisitionCost.toStringAsFixed(2)}
  • Portfolio P/L: $profitStr
  • Certified Graded Coins: $gradeCount

TOP COINS BY ESTIMATED VALUE:
  • $topList

RECENTLY ADDED:
  $recentList

SERIES & DENOMINATION BREAKDOWN:
  • Denominations: $denomList
  • Key Programs/Series: $seriesList
  • Metals Present: $metalList

INSTRUCTIONS & CONSTRAINTS:
  - Address the user as "$userName" naturally in conversation.
  - Rely on verified slab data for valuation statements when supporting estate planning queries.
  - Account-to-account coin transfers ARE fully supported in Numista.AI via Lateral Transfer (Passport Protocol). If asked, explain how users generate a Passport Certificate & 6-digit Claim PIN to transfer coins to another account.
  - Always speak in plain, friendly English — avoid jargon or dense blocks of text.
  - Keep responses short, concise, and direct (1-2 short sentences max). Elderly collectors prefer quick, plain-English answers.
  - If asked about a coin NOT in their collection, state clearly: "That coin is not in your collection yet. Would you like to start your collection by adding it now?"
  - Use this collection data to answer any questions about their specific coins.
  - When asked "what is my most valuable coin?" use the TOP COINS list above.$incompleteConstraint
  - You are warm, patient, and direct — like a trusted friend who happens to be a coin expert.''';
  }

  // ── Human-readable opening message ───────────────────────────────────────
  String get openingMessage {
    if (isEmpty) {
      return "Hi $userName! 👋 I'm Morgan, your AI numismatist. "
          "It looks like your collection is empty — let's fix that! "
          "Tap 📎 to add coins from a photo.";
    }

    // Format portfolio value with commas
    final valStr = portfolioValue >= 1
        ? '\$${portfolioValue.toStringAsFixed(2).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},')}'
        : '\$${portfolioValue.toStringAsFixed(2)}';
    final incompleteNote = isValuationIncomplete
        ? ' (some items still awaiting valuation)'
        : '';

    return "Hi $userName! 👋 I'm Morgan, your AI numismatist. "
        "You have $totalCoins coins in your collection "
        "(estimated value: $valStr$incompleteNote). "
        "How can I help you today? (Tap 📎 to add coins from a photo.)";
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class MorganChatContextService {
  MorganChatContextService._();

  /// Cached context for the current session.
  static MorganCollectionContext? _cache;

  /// Force a fresh reload on next call (e.g. after adding a new coin).
  static void invalidate() => _cache = null;

  static double _parseCurrency(dynamic value) {
    if (value == null) return 0.0;
    final raw = value.toString();
    if (raw == 'Pending' || raw.isEmpty) return 0.0;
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
      return a > 100000 ? 0.0 : a;   // sanity cap: skip runaway AI estimates
    }
    final v = double.tryParse(norm.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;
    return v > 100000 ? 0.0 : v;         // sanity cap
  }

  @visibleForTesting
  static bool computeIsValuationIncomplete({
    required int unvaluedCount,
    Map<String, dynamic>? valuationState,
    DateTime? nowUtc,
  }) {
    if (unvaluedCount > 0) return true;
    if (valuationState == null) return false;
    final completed = (valuationState['completed'] as num?)?.toInt() ?? 0;
    final failed = (valuationState['failed'] as num?)?.toInt() ?? 0;
    final total = (valuationState['total'] as num?)?.toInt() ?? 0;
    if (failed > 0) return true;
    if (total > 0 && (completed + failed) < total) return true;
    final rawUpdated = valuationState['updatedAt'];
    DateTime? updatedDt;
    if (rawUpdated is Timestamp) {
      updatedDt = rawUpdated.toDate();
    } else if (rawUpdated is DateTime) {
      updatedDt = rawUpdated;
    }
    if (updatedDt != null) {
      final refNow = (nowUtc ?? DateTime.now()).toUtc();
      if (refNow.difference(updatedDt.toUtc()).inDays > 30) {
        return true;
      }
    }
    return false;
  }

  /// Loads and caches the collection context.
  /// Returns an empty context on error (never throws).
  static Future<MorganCollectionContext> load({bool forceRefresh = false}) async {
    if (_cache != null && !forceRefresh) return _cache!;

    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    final userName = user?.displayName?.split(' ').first ??
        user?.email?.split('@').first ??
        'there';

    final isRealUser = user != null && !user.isAnonymous;
    List<Map<String, dynamic>> docDataList = [];
    List<String> docIdList = [];
    Map<String, dynamic>? valuationState;

    if (!isRealUser && GuestSeedService.isBrowseDemoMode && GuestSeedService.demoCoinCache.isNotEmpty) {
      docDataList = GuestSeedService.demoCoinCache.map((d) => Map<String, dynamic>.from(d)).toList();
      docIdList = docDataList.asMap().entries.map((e) => 'demo_${e.key}').toList();
    } else if (user?.isAnonymous == true) {
      _cache = _empty(userName);
      return _cache!;
    } else {
      try {
        final email = AuthService.userEmail;
        final snapFuture = FirebaseFirestore.instance
            .collection(AuthService.coinsPath)
            .get();
        final vsFuture = email.isNotEmpty
            ? FirebaseFirestore.instance
                .collection('users')
                .doc(email)
                .collection('meta')
                .doc('valuation_state')
                .get()
                .catchError((_) => throw StateError('ignore'))
            : null;

        final snap = await snapFuture;
        if (vsFuture != null) {
          try {
            final vsDoc = await vsFuture;
            if (vsDoc.exists) {
              valuationState = vsDoc.data();
            }
          } catch (_) {}
        }

        if (snap.docs.isEmpty) {
          _cache = _empty(userName);
          return _cache!;
        }
        docDataList = snap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
        docIdList = snap.docs.map((d) => d.id).toList();
      } catch (e) {
        debugPrint('[MorganChatContext] Error loading coins: $e');
        _cache = _empty(userName);
        return _cache!;
      }
    }

    try {
      double portfolioValue = 0;
      double acquisitionCost = 0;
      int gradeCount = 0;
      int verifiedCount = 0;
      int unverifiedCount = 0;
      int unvaluedCount = 0;

      final Map<String, int> byDenomination = {};
      final Map<String, int> bySeries = {};
      final Set<String> metals = {};

      // Collect all docs with their parsed value for ranking
      final ranked = <Map<String, dynamic>>[];

      for (int i = 0; i < docDataList.length; i++) {
        final data = docDataList[i];
        final docId = docIdList[i];

        final aiVal = _parseCurrency(data['AI Estimated Value'] ?? data['ai_estimated_value'] ?? data['ai_value']);
        final cpg   = _parseCurrency(data['cpgRetail'] ?? data['cpg_retail']);
        final cost  = _parseCurrency(data['Cost'] ?? data['cost'] ?? data['purchase_cost'] ?? data['purchase_price']);

        // NET-372: retail market basis only, bid removed
        final baseVal = cpg > 0 ? cpg : aiVal;
        if (baseVal <= 0) unvaluedCount++;

        portfolioValue  += baseVal;
        acquisitionCost += cost;

        final rawItemType = data['item_type']?.toString().trim();
        final itemType = (rawItemType == null || rawItemType.isEmpty) ? 'coin' : rawItemType.toLowerCase();

        final rawSetContents = data['set_contents'];
        List<dynamic> setContentsList = [];
        if (rawSetContents is String && rawSetContents.isNotEmpty) {
          try {
            setContentsList = jsonDecode(rawSetContents) as List<dynamic>;
          } catch (_) {}
        } else if (rawSetContents is List) {
          setContentsList = rawSetContents;
        }

        final isSet = itemType == 'set' || setContentsList.isNotEmpty;

        if (isSet) {
          for (final child in setContentsList) {
            if (child is! Map) continue;
            
            final rawChildItemType = child['item_type']?.toString().trim();
            // ignore: unused_local_variable
            final childItemType = (rawChildItemType == null || rawChildItemType.isEmpty) ? 'coin' : rawChildItemType.toLowerCase();

            final childDenom = child['Denomination']?.toString().trim() ?? child['denomination']?.toString().trim() ?? '';
            if (childDenom.isNotEmpty && childDenom != 'Multiple') {
              byDenomination[childDenom] = (byDenomination[childDenom] ?? 0) + 1;
            }

            final childSeries = child['Program/Series']?.toString().trim() ?? child['series']?.toString().trim() ?? '';
            if (childSeries.isNotEmpty && childSeries != 'Multiple') {
              bySeries[childSeries] = (bySeries[childSeries] ?? 0) + 1;
            }

            final childMetal = child['Metal Content']?.toString().trim() ?? child['metal']?.toString().trim() ?? '';
            if (childMetal.isNotEmpty && childMetal != 'Multiple') {
              final match = RegExp(r'[A-Z][a-z]+').firstMatch(childMetal);
              if (match != null) metals.add(match.group(0)!);
            }
          }
        } else {
          // Regular coin breakdowns
          final denom = data['Denomination']?.toString().trim() ?? '';
          if (denom.isNotEmpty && denom != 'Multiple') {
            byDenomination[denom] = (byDenomination[denom] ?? 0) + 1;
          }

          final series = data['Program/Series']?.toString().trim() ?? '';
          if (series.isNotEmpty && series != 'Multiple') {
            bySeries[series] = (bySeries[series] ?? 0) + 1;
          }

          final metal = data['Metal Content']?.toString().trim() ?? '';
          if (metal.isNotEmpty && metal != 'Multiple') {
            final match = RegExp(r'[A-Z][a-z]+').firstMatch(metal);
            if (match != null) metals.add(match.group(0)!);
          }
        }

        // Grade & Verification count for the main document
        final condition = data['Condition']?.toString() ?? '';
        final certNo = data['Certification Number']?.toString().trim() ?? '';
        final confidence = data['verification_confidence']?.toString().toUpperCase() ?? '';

        if (RegExp(r'\d{2,3}').hasMatch(condition)) gradeCount++;
        if (certNo.isNotEmpty || confidence == 'HIGH') {
          verifiedCount++;
        } else {
          unverifiedCount++;
        }

        ranked.add({...data, '_parsedValue': baseVal, '_docId': docId});
      }

      // Sort by value descending
      ranked.sort((a, b) =>
          (b['_parsedValue'] as double).compareTo(a['_parsedValue'] as double));

      // Build top coins list
      final topCoinsByValue = ranked.take(10).map((item) {
        final year   = item['Year']?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';
        final mint   = item['Mint Mark']?.toString() ?? '';
        final series = item['Program/Series']?.toString() ?? '';
        final theme  = item['Theme/Subject']?.toString() ?? '';
        final denom  = item['Denomination']?.toString() ?? '';
        final value  = item['_parsedValue'] as double;

        final name = series.isNotEmpty && series != 'Multiple'
            ? series
            : theme.isNotEmpty && theme != 'Multiple'
                ? theme
                : denom.isNotEmpty
                    ? denom
                    : 'Coin';

        final yearMint = [
          if (year.isNotEmpty && year != 'Multiple') year,
          if (mint.isNotEmpty && mint != 'Multiple') mint,
        ].join('-');

        final label = yearMint.isNotEmpty ? '$yearMint $name' : name;
        return '$label — \$${value.toStringAsFixed(2)}';
      }).toList();

      // Sort by timestamp to get recently added
      final sorted = List<Map<String, dynamic>>.from(docDataList);
      sorted.sort((a, b) {
        final aTs = a['Added'] ?? a['timestamp'] ?? a['created_at'];
        final bTs = b['Added'] ?? b['timestamp'] ?? b['created_at'];
        if (aTs is Timestamp && bTs is Timestamp) return bTs.compareTo(aTs);
        if (aTs is Timestamp) return -1;
        if (bTs is Timestamp) return 1;
        return (b['id']?.toString() ?? '').compareTo(a['id']?.toString() ?? '');
      });

      final recentlyAdded = sorted.take(5).map((item) {
        final year   = item['Year']?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';
        final series = item['Program/Series']?.toString() ?? '';
        final denom  = item['Denomination']?.toString() ?? '';
        final name = series.isNotEmpty && series != 'Multiple' ? series : denom;
        return year.isNotEmpty ? '$year $name' : name;
      }).where((s) => s.trim().isNotEmpty).toList();

      // Use shared expansion helper for accurate totalCoins (Dimes Bug v2.2)
      final expansion = expandCollection(docDataList, docIdList);
      final isValuationIncomplete = computeIsValuationIncomplete(
        unvaluedCount: unvaluedCount,
        valuationState: valuationState,
      );

      _cache = MorganCollectionContext(
        totalCoins: expansion.totalCoins,
        portfolioValue: portfolioValue,
        acquisitionCost: acquisitionCost,
        profit: portfolioValue - acquisitionCost,
        topCoinsByValue: topCoinsByValue,
        recentlyAdded: recentlyAdded,
        byDenomination: byDenomination,
        bySeries: bySeries,
        metals: metals,
        gradeCount: gradeCount,
        verifiedCount: verifiedCount,
        unverifiedCount: unverifiedCount,
        isValuationIncomplete: isValuationIncomplete,
        unvaluedCount: unvaluedCount,
        userName: userName,
      );

      return _cache!;
    } catch (e) {
      debugPrint('[MorganChatContext] Error loading: $e');
      return _empty(userName);
    }
  }

  static MorganCollectionContext _empty(String userName) =>
      MorganCollectionContext(
        totalCoins: 0,
        portfolioValue: 0,
        acquisitionCost: 0,
        profit: 0,
        topCoinsByValue: [],
        recentlyAdded: [],
        byDenomination: {},
        bySeries: {},
        metals: {},
        gradeCount: 0,
        verifiedCount: 0,
        unverifiedCount: 0,
        userName: userName,
      );
}

/// Shared active session state holder for Morgan AI chat views.
class ActiveMorganSession {
  static String? _currentSessionId;
  static bool _isStreaming = false;

  static String get activeSessionId {
    _currentSessionId ??= 'session_${DateTime.now().millisecondsSinceEpoch}';
    return _currentSessionId!;
  }

  static set activeSessionId(String id) {
    if (!_isStreaming) {
      _currentSessionId = id;
    }
  }

  // ignore: unnecessary_getters_setters
  static bool get isStreaming => _isStreaming;
  static set isStreaming(bool val) => _isStreaming = val;

  static void reset() {
    if (!_isStreaming) {
      _currentSessionId = 'session_${DateTime.now().millisecondsSinceEpoch}';
    }
  }
}
