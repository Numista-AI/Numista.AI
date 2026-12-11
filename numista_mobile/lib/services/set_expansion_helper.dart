import 'dart:convert';
import '../utils/text_sanitizer.dart';

/// Shared set-expansion and counting helpers for the Dart client.
///
/// Mirrors `scan_service/collection_inventory.py` exactly.
/// Used by home_dashboard, collection_stats_service, morgan_chat_context.

// ---------------------------------------------------------------------------
// Blocklists
// ---------------------------------------------------------------------------
const Set<String> inheritBlocklistYear = {'', 'multiple', 'various', 'n/a'};
const Set<String> inheritBlocklistDenom = {
  '',
  'set',
  'multiple',
  'various',
  'n/a'
};

// ---------------------------------------------------------------------------
// Expansion Result
// ---------------------------------------------------------------------------
class ExpansionResult {
  final List<Map<String, dynamic>> allItems; // parents + children
  final List<Map<String, dynamic>> parentOnly; // parent docs only (for LPT)
  final int totalCoins; // physical coins
  final int totalLots; // parent docs
  final int setCount; // set parents

  const ExpansionResult({
    required this.allItems,
    required this.parentOnly,
    required this.totalCoins,
    required this.totalLots,
    required this.setCount,
  });
}

// ---------------------------------------------------------------------------
// Set-Expansion
// ---------------------------------------------------------------------------

/// Expand Firestore coin document snapshots into a flat inventory list.
///
/// Each [doc] is a `QueryDocumentSnapshot` with `.id` and `.data()`.
/// Returns [ExpansionResult] with counts and two projections.
ExpansionResult expandCollection(
    List<Map<String, dynamic>> docs, List<String> docIds) {
  final List<Map<String, dynamic>> allItems = [];
  int setCount = 0;

  for (int i = 0; i < docs.length; i++) {
    final d = docs[i];
    final docId = docIds[i];

    final rawItemType =
        (d['item_type']?.toString().trim() ?? '').toLowerCase();

    // Detect set: explicit item_type OR presence of set_contents
    List<dynamic> setContentsList = [];
    final rawContents = d['set_contents'];
    if (rawContents is String && rawContents.isNotEmpty) {
      try {
        setContentsList = jsonDecode(rawContents) as List<dynamic>;
      } catch (_) {}
    } else if (rawContents is List) {
      setContentsList = rawContents;
    }

    final isSet = rawItemType == 'set' || setContentsList.isNotEmpty;

    if (isSet) {
      setCount++;
      final setName = _getField(d, ['Theme/Subject', 'theme_subject'],
          defaultVal: 'Unknown Set');

      // Parent row
      allItems.add({
        // Re-type Firestore-web Map<String,Object?> → Map<String,dynamic> explicitly.
        ...Map<String, dynamic>.from(d),
        // Explicitly bind critical matcher fields — do not rely on spread alone
        // (Firestore-web JS interop may not surface Object? keys as String lookups).
        'program_id':  d['program_id']?.toString()  ?? '',
        'Strike Type': d['Strike Type']?.toString() ?? d['strike_type']?.toString() ?? '',
        'Variety':     d['Variety']?.toString()     ?? d['variety']?.toString()     ?? '',
        'variety_id':  d['variety_id']?.toString()  ?? '',
        'Retailer Item No.':    d['Retailer Item No.']?.toString()    ?? '',
        'retailer_item_num':    d['retailer_item_num']?.toString()    ?? '',
        'sku':                  d['sku']?.toString()                  ?? '',
        'mint_product_id':      d['mint_product_id']?.toString()      ?? '',
        'Retailer Invoice #':   d['Retailer Invoice #']?.toString()   ?? '',
        'Retailer/Website':     d['Retailer/Website']?.toString()     ?? d['retailer']?.toString() ?? '',
        'Purchase Date':        d['Purchase Date']?.toString()        ?? d['purchaseDate']?.toString() ?? '',
        'Certification Number': d['Certification Number']?.toString() ?? '',
        'cert_number':          d['cert_number']?.toString()          ?? '',
        'Cert #':               d['Cert #']?.toString()               ?? '',
        'certNo':               d['certNo']?.toString()               ?? '',
        'Grading Service':      d['Grading Service']?.toString()      ?? '',
        'Description':          d['Description']?.toString()          ?? '',
        'Original Description from source': d['Original Description from source']?.toString() ?? '',
        'CoinName':             d['CoinName']?.toString()             ?? '',
        'Title':                d['Title']?.toString()                ?? '',
        'name':                 d['name']?.toString()                 ?? '',
        'coin_id': docId,
        'year': _getField(d, ['Year', 'year']),
        'denomination': _getField(d, ['Denomination', 'denomination']),
        'mint_mark': _getField(d, ['Mint Mark', 'mint_mark']),
        'condition': _getField(d, ['Condition', 'condition']),
        'theme_subject': _getField(d, ['Theme/Subject', 'theme_subject']),
        'program_series': _getField(d, ['Program/Series', 'program_series']),
        'ai_estimated_value': _getField(
            d, ['AI Estimated Value', 'ai_estimated_value'],
            defaultVal: '\$0.00'),
        'cost': _getField(d, ['Cost', 'cost', 'purchase_cost'],
            defaultVal: '\$0.00'),
        'item_type': 'set',
        'from_set': null,
        'from_set_name': null,
        'is_set_parent': true,
      });

      final parentYear = _getField(d, ['Year', 'year']);
      final parentCond = _getField(d, ['Condition', 'condition']);

      for (int idx = 0; idx < setContentsList.length; idx++) {
        final child = setContentsList[idx];
        if (child is! Map) continue;

        var childYear = _getField(child, ['Year', 'year']);
        var childDenom = _getField(child, ['Denomination', 'denomination']);

        // Inherit parent year only if child blank and parent not blocked
        if (childYear.isEmpty &&
            !inheritBlocklistYear.contains(parentYear.toLowerCase())) {
          childYear = parentYear;
        }
        // Never inherit blocked denominations
        if (inheritBlocklistDenom.contains(childDenom.toLowerCase())) {
          childDenom = '';
        }

        // Child item_type (paper/medal/supply preserved)
        var childItemType =
            _getField(child, ['item_type'], defaultVal: 'coin').toLowerCase();
        if ({'set', 'multiple', 'n/a', ''}.contains(childItemType)) {
          childItemType = 'coin';
        }

        allItems.add({
          ...Map<String, dynamic>.from(child), // Full parity: program_id, Strike Type, Variety, variety_id, Metal Content etc.
          'coin_id': '${docId}__set_coin_$idx',
          'year': childYear,
          'denomination': TextSanitizer.fixMojibake(childDenom),
          'mint_mark': _getField(child, ['Mint Mark', 'mint_mark']),
          'condition':
              _getField(child, ['Condition', 'condition']).isNotEmpty
                  ? _getField(child, ['Condition', 'condition'])
                  : parentCond,
          'theme_subject':
              TextSanitizer.fixMojibake(_getField(child, ['Theme/Subject', 'theme_subject'])),
          'program_series':
              TextSanitizer.fixMojibake(_getField(child, ['Program/Series', 'program_series'])),
          'ai_estimated_value': _getField(
              child, ['AI Estimated Value', 'ai_estimated_value'],
              defaultVal: '\$0.00'),
          'cost': _getField(child, ['Cost', 'cost', 'purchase_cost'],
              defaultVal: '\$0.00'),
          'item_type': childItemType,
          'Quantity': child['Quantity'] ?? child['quantity'] ?? 1,
          'quantity': child['quantity'] ?? child['Quantity'] ?? 1,
          'from_set': docId, // parent doc.id — system number
          'from_set_name': setName, // display label
          'is_set_parent': false,
        });
      }
    } else {
      // Regular coin / paper_currency / medal / other
      allItems.add({
        // Re-type Firestore-web Map<String,Object?> → Map<String,dynamic> explicitly.
        ...Map<String, dynamic>.from(d),
        // Explicitly bind critical matcher fields — do not rely on spread alone
        // (Firestore-web JS interop may not surface Object? keys as String lookups).
        'program_id':  d['program_id']?.toString()  ?? '',
        'Strike Type': d['Strike Type']?.toString() ?? d['strike_type']?.toString() ?? '',
        'Variety':     d['Variety']?.toString()     ?? d['variety']?.toString()     ?? '',
        'variety_id':  d['variety_id']?.toString()  ?? '',
        'Retailer Item No.':    d['Retailer Item No.']?.toString()    ?? '',
        'retailer_item_num':    d['retailer_item_num']?.toString()    ?? '',
        'sku':                  d['sku']?.toString()                  ?? '',
        'mint_product_id':      d['mint_product_id']?.toString()      ?? '',
        'Retailer Invoice #':   d['Retailer Invoice #']?.toString()   ?? '',
        'Retailer/Website':     d['Retailer/Website']?.toString()     ?? d['retailer']?.toString() ?? '',
        'Purchase Date':        d['Purchase Date']?.toString()        ?? d['purchaseDate']?.toString() ?? '',
        'Certification Number': d['Certification Number']?.toString() ?? '',
        'cert_number':          d['cert_number']?.toString()          ?? '',
        'Cert #':               d['Cert #']?.toString()               ?? '',
        'certNo':               d['certNo']?.toString()               ?? '',
        'Grading Service':      d['Grading Service']?.toString()      ?? '',
        'Description':          d['Description']?.toString()          ?? '',
        'Original Description from source': d['Original Description from source']?.toString() ?? '',
        'CoinName':             d['CoinName']?.toString()             ?? '',
        'Title':                d['Title']?.toString()                ?? '',
        'name':                 d['name']?.toString()                 ?? '',
        'coin_id': docId,
        'year': _getField(d, ['Year', 'year']),
        'denomination': TextSanitizer.fixMojibake(_getField(d, ['Denomination', 'denomination'])),
        'mint_mark': _getField(d, ['Mint Mark', 'mint_mark']),
        'condition': _getField(d, ['Condition', 'condition']),
        'theme_subject': TextSanitizer.fixMojibake(_getField(d, ['Theme/Subject', 'theme_subject'])),
        'program_series': TextSanitizer.fixMojibake(_getField(d, ['Program/Series', 'program_series'])),
        'ai_estimated_value': _getField(
            d, ['AI Estimated Value', 'ai_estimated_value'],
            defaultVal: '\$0.00'),
        'cost': _getField(d, ['Cost', 'cost', 'purchase_cost'],
            defaultVal: '\$0.00'),
        'Quantity': d['Quantity'] ?? d['quantity'] ?? 1,
        'quantity': d['quantity'] ?? d['Quantity'] ?? 1,
        'from_set': null,
        'from_set_name': null,
        'is_set_parent': false,
      });
    }
  }

  final parentOnly = allItems.where((r) => r['from_set'] == null).toList();
  final totalCoins = allItems
      .where((r) => isPhysicalCoin(r))
      .fold<int>(0, (sum, r) => sum + getCoinQuantity(r));
  final totalLots = parentOnly.length;

  return ExpansionResult(
    allItems: allItems,
    parentOnly: parentOnly,
    totalCoins: totalCoins,
    totalLots: totalLots,
    setCount: setCount,
  );
}

// ---------------------------------------------------------------------------
// Counting Rules
// ---------------------------------------------------------------------------

/// Safely extracts quantity from a coin record, defaulting to 1.
int getCoinQuantity(Map<String, dynamic> row) {
  final q = row['Quantity'] ?? row['quantity'] ?? row['qty'];
  if (q is int) return q > 0 ? q : 1;
  if (q is num) return q.toInt() > 0 ? q.toInt() : 1;
  if (q is String) {
    final parsed = int.tryParse(q.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  return 1;
}

/// True if this row is a set parent (after expansion).

bool isSetParent(Map<String, dynamic> row) {
  final flag = row['is_set_parent'];
  if (flag != null) return flag == true;
  return (row['item_type']?.toString() ?? '').toLowerCase() == 'set';
}

/// True if this row represents a countable physical coin.
bool isPhysicalCoin(Map<String, dynamic> row) {
  final it = (row['item_type']?.toString() ?? 'coin').toLowerCase().trim();
  if (it != 'coin' && it != '') return false;
  return !isSetParent(row);
}

// ---------------------------------------------------------------------------
// Lot Value
// ---------------------------------------------------------------------------

/// Deterministic value for a kept set lot.
///
/// WHILE KEPT: parent > 0 → parent, else sum of children. Never both.
double lotValue(double parentVal, List<double> childrenVals) {
  if (parentVal > 0) return parentVal;
  return childrenVals.where((v) => v > 0).fold(0.0, (a, b) => a + b);
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

String _getField(dynamic d, List<String> keys, {String defaultVal = ''}) {
  if (d is! Map) return defaultVal;
  for (final k in keys) {
    final v = d[k];
    if (v != null && v.toString().trim().isNotEmpty) {
      return v.toString().trim();
    }
  }
  return defaultVal;
}
