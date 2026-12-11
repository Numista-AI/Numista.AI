import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import '../services/auth_service.dart';
import '../services/collection_stats_service.dart';
import '../services/guest_seed_service.dart';
import '../utils/sold_item.dart';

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
  final int totalOwnedItems;
  final int ownedCoinLots;
  final int currencyCount;
  final int otherItemsCount;
  final int expandedCoins;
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

  // ── Owner ────────────────────────────────────────────────────────────────
  final String userName;
  final DateTime? staleSessionsBefore;
  final String? valuationStateNote;

  const MorganCollectionContext({
    required this.totalCoins,
    this.totalOwnedItems = 0,
    this.ownedCoinLots = 0,
    this.currencyCount = 0,
    this.otherItemsCount = 0,
    this.expandedCoins = 0,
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
    required this.userName,
    this.staleSessionsBefore,
    this.valuationStateNote,
  });

  bool get isEmpty => totalOwnedItems == 0 && totalCoins == 0;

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
    final profitStr = profit >= 0
        ? '+\$${profit.toStringAsFixed(2)}'
        : '-\$${profit.abs().toStringAsFixed(2)}';

    final effectiveTotal = totalOwnedItems > 0 ? totalOwnedItems : totalCoins;
    final effectiveCoinLots = ownedCoinLots > 0 ? ownedCoinLots : totalCoins;

    return '''You are Morgan, an expert AI numismatic guide for Numista.AI.
You know $userName's coin collection intimately. Here is their current collection summary:

COLLECTION METRICS (GOLDEN SCHEMA VERIFIED):
  • Total Collection Items: $effectiveTotal ($effectiveCoinLots coins, $currencyCount notes, $otherItemsCount other)
  • Total Coins: $effectiveCoinLots ($verifiedCount Verified / PCGS/NGC Slabs, $unverifiedCount Self-Entered)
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
  - When asked "what is my most valuable coin?" use the TOP COINS list above.
  - You are warm, patient, and direct — like a trusted friend who happens to be a coin expert.${(valuationStateNote != null && valuationStateNote!.isNotEmpty) ? '\n\nVALUATION STATE:\n  $valuationStateNote' : ''}''';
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

    final effectiveTotal = totalOwnedItems > 0 ? totalOwnedItems : totalCoins;
    final effectiveCoinLots = ownedCoinLots > 0 ? ownedCoinLots : totalCoins;
    final countSummary = (currencyCount > 0 || otherItemsCount > 0)
        ? '$effectiveTotal items ($effectiveCoinLots coins, $currencyCount notes, $otherItemsCount other)'
        : '$effectiveTotal coins';

    return "Hi $userName! 👋 I'm Morgan, your AI numismatist. "
        "You have $countSummary in your collection "
        "(estimated value: $valStr). "
        "How can I help you today? (Tap 📎 to add coins from a photo.)";
  }
}

/// True for Morgan's locally generated hello, including an older hello that
/// listed items but left the dollar total off. A saved hello is replaced with
/// the current one so the greeting uses the shared portfolio total.
bool isReplaceableMorganOpener(String content) {
  if (content.contains("I'm Morgan")) return true;
  return content.contains('in your collection') && content.contains('How can I help');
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

  /// Parses `meta/valuation_state` fields (`stale_sessions_before`, `valuation_date`, `last_reconciled_at`, `status`).
  static ({DateTime? staleSessionsBefore, String? note}) parseValuationState(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) {
      return (staleSessionsBefore: null, note: null);
    }
    DateTime? parseTs(dynamic raw) {
      if (raw is Timestamp) return raw.toDate().toUtc();
      if (raw is DateTime) return raw.toUtc();
      if (raw is String && raw.trim().isNotEmpty) return DateTime.tryParse(raw.trim())?.toUtc();
      return null;
    }

    final staleBefore = parseTs(data['stale_sessions_before']);
    final parts = <String>[];
    final valDate = data['valuation_date']?.toString().trim();
    if (valDate != null && valDate.isNotEmpty) parts.add('valuation_date=$valDate');
    final status = data['status']?.toString().trim();
    if (status != null && status.isNotEmpty) parts.add('status=$status');
    final reconciledAt = data['last_reconciled_at'] ?? data['updated_at'];
    if (reconciledAt != null) {
      final dt = parseTs(reconciledAt);
      parts.add('updated=${dt?.toIso8601String() ?? reconciledAt.toString()}');
    }
    return (
      staleSessionsBefore: staleBefore,
      note: parts.isEmpty ? null : parts.join(', '),
    );
  }

  /// Loads and caches the collection context.
  /// Returns an empty context on error (never throws).
  static Future<MorganCollectionContext> load({
    bool forceRefresh = false,
    FirebaseFirestore? firestore,
    String? overrideCoinsPath,
    String? overrideCurrencyPath,
    String? overrideWorldItemsPath,
    String? overrideValuationStatePath,
    String? overrideUserName,
    @visibleForTesting Future<List<Map<String, dynamic>>> Function(String path)? collectionFetcher,
    @visibleForTesting Future<Map<String, dynamic>?> Function()? valuationStateFetcher,
  }) async {
    if (_cache != null && !forceRefresh && firestore == null && collectionFetcher == null && valuationStateFetcher == null) {
      return _cache!;
    }

    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    final userName = overrideUserName ??
        user?.displayName?.split(' ').first ??
        user?.email?.split('@').first ??
        'there';

    final isRealUser = user != null && !user.isAnonymous;
    List<Map<String, dynamic>> docDataList = [];
    List<String> docIdList = [];
    List<Map<String, dynamic>> currencyDataList = [];
    List<Map<String, dynamic>> worldDataList = [];
    int worldDocsCount = 0;
    Map<String, dynamic>? valuationStateData;

    if (firestore == null && collectionFetcher == null && !isRealUser && GuestSeedService.isBrowseDemoMode && GuestSeedService.demoCoinCache.isNotEmpty) {
      docDataList = GuestSeedService.demoCoinCache.map((d) => Map<String, dynamic>.from(d)).toList();
      docIdList = docDataList.asMap().entries.map((e) => 'demo_${e.key}').toList();
    } else if (firestore == null && collectionFetcher == null && user?.isAnonymous == true) {
      _cache = _empty(userName);
      return _cache!;
    } else if (collectionFetcher != null) {
      try {
        final coinsCol = overrideCoinsPath ?? 'users/test/coins';
        final currencyCol = overrideCurrencyPath ?? 'users/test/currency';
        final worldCol = overrideWorldItemsPath ?? 'users/test/world_items';
        Future<Map<String, dynamic>?> safeValStateFetch() async {
          if (valuationStateFetcher == null) return null;
          try {
            return await valuationStateFetcher();
          } catch (_) {
            return null;
          }
        }
        final (coinsRes, curRes, worldRes, valStateRes) = await (
          collectionFetcher(coinsCol),
          collectionFetcher(currencyCol),
          collectionFetcher(worldCol),
          safeValStateFetch(),
        ).wait;
        valuationStateData = valStateRes;
        final liveDocs = coinsRes.where((d) => !isInactiveCollectionItem(d)).toList();
        currencyDataList = curRes.where((d) => !isInactiveCollectionItem(d)).toList();
        worldDataList = worldRes.where((d) => !isInactiveCollectionItem(d)).toList();
        worldDocsCount = worldDataList.length;
        if (liveDocs.isEmpty && currencyDataList.isEmpty && worldDocsCount == 0) {
          final parsed = parseValuationState(valuationStateData);
          return _empty(
            userName,
            staleSessionsBefore: parsed.staleSessionsBefore,
            valuationStateNote: parsed.note,
          );
        }
        docDataList = liveDocs;
        docIdList = liveDocs.asMap().entries.map((e) => (e.value['id'] ?? 'doc_${e.key}').toString()).toList();
      } catch (e) {
        debugPrint('[MorganChatContext] Error loading via test fetcher: $e');
        return _empty(userName);
      }
    } else {
      try {
        final db = firestore ?? FirebaseFirestore.instance;
        final coinsCol = overrideCoinsPath ?? AuthService.coinsPath;
        final currencyCol = overrideCurrencyPath ?? AuthService.currencyPath;
        final worldCol = overrideWorldItemsPath ?? AuthService.worldItemsPath;
        final valStateDocPath = overrideValuationStatePath ??
            (coinsCol.endsWith('/coins')
                ? '${coinsCol.substring(0, coinsCol.length - 6)}/meta/valuation_state'
                : null);

        Future<QuerySnapshot<Map<String, dynamic>>?> safeGet(String path) async {
          try {
            return await db.collection(path).get();
          } catch (_) {
            return null;
          }
        }

        Future<DocumentSnapshot<Map<String, dynamic>>?> safeGetDoc(String docPath) async {
          try {
            return await db.doc(docPath).get();
          } catch (_) {
            return null;
          }
        }

        final (coinsSnap, currencySnap, worldSnap, valStateSnap) = await (
          db.collection(coinsCol).get(),
          safeGet(currencyCol),
          safeGet(worldCol),
          valStateDocPath != null
              ? safeGetDoc(valStateDocPath)
              : Future<DocumentSnapshot<Map<String, dynamic>>?>.value(null),
        ).wait;

        valuationStateData = valStateSnap?.exists == true ? valStateSnap?.data() : null;

        final liveDocs = coinsSnap.docs.where((d) => !isInactiveCollectionItem(d.data())).toList();
        currencyDataList = (currencySnap?.docs ?? [])
            .map((d) => d.data())
            .where((d) => !isInactiveCollectionItem(d))
            .toList();
        final worldDocs = (worldSnap?.docs ?? [])
            .where((d) => !isInactiveCollectionItem(d.data()))
            .toList();
        worldDataList = worldDocs.map((d) => d.data()).toList();
        worldDocsCount = worldDataList.length;

        if (liveDocs.isEmpty && currencyDataList.isEmpty && worldDocsCount == 0) {
          final parsed = parseValuationState(valuationStateData);
          _cache = _empty(
            userName,
            staleSessionsBefore: parsed.staleSessionsBefore,
            valuationStateNote: parsed.note,
          );
          return _cache!;
        }
        docDataList = liveDocs.map((d) => {'id': d.id, ...d.data()}).toList();
        docIdList = liveDocs.map((d) => d.id).toList();
      } catch (e) {
        debugPrint('[MorganChatContext] Error loading coins: $e');
        _cache = _empty(userName);
        return _cache!;
      }
    }

    final unified = CollectionStatsService.computeUnifiedCounts(
      coinsDocs: docDataList,
      currencyDocs: currencyDataList,
      worldDocsCount: worldDocsCount,
    );

    try {
      double portfolioValue = 0;
      double acquisitionCost = 0;
      int gradeCount = 0;
      int verifiedCount = 0;
      int unverifiedCount = 0;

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

      // Sort by timestamp to get recently added (exclude soft-voided/sold)
      final sorted = docDataList
          .where((c) => !isVoidedItem(c) && !isSoldItem(c))
          .toList();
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

      final portfolioTotals = CollectionStatsService.computeTotals(
        coinsDocs: docDataList,
        currencyDocs: currencyDataList,
        worldItems: worldDataList,
      );
      portfolioValue = portfolioTotals.portfolioValue;

      final parsedValState = parseValuationState(valuationStateData);

      // Single unified count contract shared with MyCollectionScreen & HomeDashboard (DEC-018 R8)
      final ctxResult = MorganCollectionContext(
        totalCoins: portfolioTotals.itemCount,
        totalOwnedItems: portfolioTotals.itemCount,
        ownedCoinLots: portfolioTotals.coins.itemCount,
        currencyCount: portfolioTotals.currency.itemCount,
        otherItemsCount: portfolioTotals.other.itemCount,
        expandedCoins: unified.expandedCoins,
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
        userName: userName,
        staleSessionsBefore: parsedValState.staleSessionsBefore,
        valuationStateNote: parsedValState.note,
      );
      if (firestore == null && collectionFetcher == null && valuationStateFetcher == null) {
        _cache = ctxResult;
      }
      return ctxResult;
    } catch (e) {
      debugPrint('[MorganChatContext] Error loading: $e');
      return _empty(userName);
    }
  }

  static MorganCollectionContext _empty(
    String userName, {
    DateTime? staleSessionsBefore,
    String? valuationStateNote,
  }) =>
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
        staleSessionsBefore: staleSessionsBefore,
        valuationStateNote: valuationStateNote,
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
