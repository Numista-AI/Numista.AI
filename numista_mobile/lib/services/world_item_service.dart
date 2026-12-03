// world_item_service.dart
//
// Handles all network and Firestore operations for World & Specialty Items.
//
// Responsibilities:
//   1. POST /api/identify-world-item  — sends image + hints to backend,
//      returns GeminiIdentification + optional NumistaMatch list.
//   2. saveWorldItem()                — writes a WorldItem document to
//      Firestore at users/{uid}/world_items/{id}.
//   3. worldItemsStream()             — real-time stream of all world items
//      for the current user.
//   4. deleteWorldItem()              — removes a world item by Firestore ID.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'http_auth_client.dart';

import '../constants.dart';
import '../utils/collection_item_labels.dart';
import 'auth_service.dart';
import 'guest_seed_service.dart';

// ── Data Models ───────────────────────────────────────────────────────────────

/// Categories a user can choose when adding a world/specialty item.
enum WorldItemType {
  foreignCoin,
  foreignBanknote,
  bullion,
  specialtyCollectible,
  unknown;

  String get displayLabel {
    switch (this) {
      case WorldItemType.foreignCoin:
        return 'Foreign / World Coin';
      case WorldItemType.foreignBanknote:
        return 'Foreign Currency / Banknote';
      case WorldItemType.bullion:
        return 'Bullion';
      case WorldItemType.specialtyCollectible:
        return 'Specialty Collectible';
      case WorldItemType.unknown:
        return 'Unknown — Let AI Try';
    }
  }

  String get emoji {
    switch (this) {
      case WorldItemType.foreignCoin:
        return '🌍';
      case WorldItemType.foreignBanknote:
        return '💵';
      case WorldItemType.bullion:
        return '🪙';
      case WorldItemType.specialtyCollectible:
        return '🏛️';
      case WorldItemType.unknown:
        return '❓';
    }
  }

  /// Maps to the hint string expected by the backend.
  String get backendHint {
    switch (this) {
      case WorldItemType.foreignCoin:
        return 'coin';
      case WorldItemType.foreignBanknote:
        return 'banknote';
      case WorldItemType.bullion:
        return 'bullion';
      case WorldItemType.specialtyCollectible:
        return 'collectible';
      case WorldItemType.unknown:
        return 'unknown';
    }
  }
}

/// The AI identification returned by Gemini (via the backend).
class GeminiIdentification {
  final String identification;
  final String itemType;
  final String country;
  final String era;
  final String? denomination;
  final String? material;
  final List<String> designKeywords;
  final double confidence;
  final String? confidenceNotes;

  const GeminiIdentification({
    required this.identification,
    required this.itemType,
    required this.country,
    required this.era,
    this.denomination,
    this.material,
    required this.designKeywords,
    required this.confidence,
    this.confidenceNotes,
  });

  factory GeminiIdentification.fromJson(Map<String, dynamic> j) {
    return GeminiIdentification(
      identification:  j['identification'] as String? ?? 'This appears to be an unidentified item.',
      itemType:        j['item_type'] as String? ?? 'unknown',
      country:         j['country'] as String? ?? 'Unknown',
      era:             j['era'] as String? ?? 'Unknown',
      denomination:    j['denomination'] as String?,
      material:        j['material'] as String?,
      designKeywords:  (j['design_keywords'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
      confidence:      (j['confidence'] as num?)?.toDouble() ?? 0.5,
      confidenceNotes: j['confidence_notes'] as String?,
    );
  }

  /// Confidence level category for UI display.
  ConfidenceLevel get level {
    if (confidence >= 0.90) return ConfidenceLevel.high;
    if (confidence >= 0.75) return ConfidenceLevel.medium;
    return ConfidenceLevel.low;
  }

  String get confidencePercent => '${(confidence * 100).round()}%';
}

enum ConfidenceLevel { high, medium, low }

/// A single Numista catalogue match returned by the backend.
class NumistaMatch {
  final String? numistaId;
  final String? title;
  final String? issuer;
  final int? minYear;
  final int? maxYear;
  final String? composition;
  final String? imageObverse;
  final String? catalogueUrl;

  const NumistaMatch({
    this.numistaId,
    this.title,
    this.issuer,
    this.minYear,
    this.maxYear,
    this.composition,
    this.imageObverse,
    this.catalogueUrl,
  });

  factory NumistaMatch.fromJson(Map<String, dynamic> j) {
    return NumistaMatch(
      numistaId:    j['numista_id']?.toString(),
      title:        j['title'] as String?,
      issuer:       j['issuer'] as String?,
      minYear:      j['min_year'] as int?,
      maxYear:      j['max_year'] as int?,
      composition:  j['composition'] as String?,
      imageObverse: j['image_obverse'] as String?,
      catalogueUrl: j['catalogue_url'] as String?,
    );
  }

  String get yearRange {
    if (minYear != null && maxYear != null && minYear != maxYear) {
      return '$minYear–$maxYear';
    }
    return minYear?.toString() ?? maxYear?.toString() ?? '';
  }
}

/// Full response from POST /api/identify-world-item.
class WorldItemIdentification {
  final GeminiIdentification gemini;
  final List<NumistaMatch> numistaMatches;
  final bool showDisclaimer;
  final String? disclaimerReason;

  const WorldItemIdentification({
    required this.gemini,
    required this.numistaMatches,
    required this.showDisclaimer,
    this.disclaimerReason,
  });

  factory WorldItemIdentification.fromJson(Map<String, dynamic> j) {
    return WorldItemIdentification(
      gemini:         GeminiIdentification.fromJson(j['gemini'] as Map<String, dynamic>),
      numistaMatches: (j['numista_matches'] as List<dynamic>?)
              ?.map((m) => NumistaMatch.fromJson(m as Map<String, dynamic>))
              .toList() ??
          [],
      showDisclaimer:   j['show_disclaimer'] as bool? ?? true,
      disclaimerReason: j['disclaimer_reason'] as String?,
    );
  }
}

/// The complete data model for a saved world/specialty item.
class WorldItem {
  final String? id;  // Firestore doc ID (null before save)

  // Type
  final WorldItemType itemCategory;

  // AI identification
  final String aiIdentification;
  final double aiConfidence;
  final bool aiConfidenceFlagged;

  // Numista catalogue (nullable — only set when user confirms a match)
  final String? numistaId;
  final String? numistaTitle;
  final bool numistaConfirmedByUser;
  final String? numistaCatalogueUrl;

  // User-entered fields
  final String name;
  final String country;
  final String era;
  final String denomination;
  final String material;
  final String condition;
  final double? purchasePrice;
  final DateTime? datePurchased;
  final String purchasedFrom;
  final double? estimatedValue;
  final String storageLocation;
  final String notes;

  // Provenance. Read from import / Photo ID fields. Not written back here.
  final String source;
  final String sourceFile;
  final String importBatch;
  final DateTime? addedAt;

  // Bullion-specific (all null for non-bullion items)
  final double? bullionWeightOz;
  final double? bullionPurity;
  final String? bullionMetal;
  final double? spotValueAtEntry;

  // Images (GCS URLs)
  final String? imageObverse;
  final String? imageReverse;

  // Metadata
  final DateTime? createdAt;

  const WorldItem({
    this.id,
    required this.itemCategory,
    this.aiIdentification = '',
    this.aiConfidence = 0.0,
    this.aiConfidenceFlagged = false,
    this.numistaId,
    this.numistaTitle,
    this.numistaConfirmedByUser = false,
    this.numistaCatalogueUrl,
    this.name = '',
    this.country = '',
    this.era = '',
    this.denomination = '',
    this.material = '',
    this.condition = '',
    this.purchasePrice,
    this.datePurchased,
    this.purchasedFrom = '',
    this.estimatedValue,
    this.storageLocation = '',
    this.notes = '',
    this.source = '',
    this.sourceFile = '',
    this.importBatch = '',
    this.addedAt,
    this.bullionWeightOz,
    this.bullionPurity,
    this.bullionMetal,
    this.spotValueAtEntry,
    this.imageObverse,
    this.imageReverse,
    this.createdAt,
  });

  Map<String, dynamic> toFirestore() {
    return {
      'item_type':               itemCategory.backendHint,
      'category':                itemCategory.displayLabel,
      'ai_identification':       aiIdentification,
      'ai_confidence':           aiConfidence,
      'ai_confidence_flagged':   aiConfidenceFlagged,
      'numista_id':              numistaId,
      'numista_title':           numistaTitle,
      'numista_confirmed_by_user': numistaConfirmedByUser,
      'numista_catalogue_url':   numistaCatalogueUrl,
      'name':                    name,
      'country':                 country,
      'era':                     era,
      'denomination':            denomination,
      'material':                material,
      'condition':               condition,
      'purchase_price':          purchasePrice,
      'date_purchased':          datePurchased != null
          ? Timestamp.fromDate(datePurchased!)
          : null,
      'purchased_from':          purchasedFrom,
      'estimated_value':         estimatedValue,
      'storage_location':        storageLocation,
      'notes':                   notes,
      'bullion_weight_oz':       bullionWeightOz,
      'bullion_purity':          bullionPurity,
      'bullion_metal':           bullionMetal,
      'spot_value_at_entry':     spotValueAtEntry,
      'image_obverse':           imageObverse,
      'image_reverse':           imageReverse,
      'created_at':              FieldValue.serverTimestamp(),
      'source':                  'world_item_manual',
    };
  }

  factory WorldItem.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    return WorldItem.fromMap(doc.data() ?? const {}, id: doc.id);
  }

  /// Read-side aliases for coin-shaped import docs. Title Case values are
  /// coerced with `toString()`, including a numeric Year.
  factory WorldItem.fromMap(Map<String, dynamic> d, {String? id}) {
    return WorldItem(
      id:                       id,
      itemCategory:             worldItemCategoryFromType(d['item_type']),
      aiIdentification:         _worldText(d['ai_identification']),
      aiConfidence:             (d['ai_confidence'] as num?)?.toDouble() ?? 0.0,
      aiConfidenceFlagged:      d['ai_confidence_flagged'] == true,
      numistaId:                _worldOptional(d['numista_id']),
      numistaTitle:             _worldOptional(d['numista_title']),
      numistaConfirmedByUser:   d['numista_confirmed_by_user'] == true,
      numistaCatalogueUrl:      _worldOptional(d['numista_catalogue_url']),
      name:                     worldItemDisplayName(d),
      country:                  _worldAlias(d, const ['country', 'Country']),
      era:                      _worldAlias(d, const ['era', 'Year'], stripDotZero: true),
      denomination:             _worldAlias(d, const ['denomination', 'Denomination']),
      material:                 _worldAlias(d, const ['material', 'Material', 'Metal Content']),
      condition:                _worldAlias(d, const ['condition', 'Condition']),
      purchasePrice:            _worldDouble(d['purchase_price']),
      datePurchased:            readRecordDate(d['date_purchased']),
      purchasedFrom:            _worldText(d['purchased_from']),
      estimatedValue:           _worldDouble(d['estimated_value']),
      storageLocation:          _worldAlias(d, const ['storage_location', 'Storage Location']),
      notes:                    _worldAlias(d, const ['notes', 'Notes', 'Personal Notes', 'Personal Notes I']),
      source:                   _worldText(d['source']),
      sourceFile:               _worldText(d['source_file']),
      importBatch:              _worldAlias(d, const ['import_batch', 'import_session_id']),
      addedAt:                  readRecordDate(d['Added'] ?? d['timestamp']),
      bullionWeightOz:          _worldDouble(d['bullion_weight_oz']),
      bullionPurity:            _worldDouble(d['bullion_purity']),
      bullionMetal:             _worldOptional(d['bullion_metal']),
      spotValueAtEntry:         _worldDouble(d['spot_value_at_entry']),
      imageObverse:             _worldOptional(d['image_obverse']),
      imageReverse:             _worldOptional(d['image_reverse']),
      createdAt:                readRecordDate(d['created_at']),
    );
  }
}

/// Import `item_type` values that belong on Non-Legal Tender.
WorldItemType worldItemCategoryFromType(dynamic raw) {
  switch ((raw ?? 'unknown').toString().trim().toLowerCase()) {
    case 'coin':
      return WorldItemType.foreignCoin;
    case 'banknote':
      return WorldItemType.foreignBanknote;
    case 'bullion':
      return WorldItemType.bullion;
    case 'collectible':
    case 'medal':
    case 'token':
    case 'bar':
    case 'exonumia':
    case 'other':
      return WorldItemType.specialtyCollectible;
    default:
      return WorldItemType.unknown;
  }
}

String _worldText(dynamic raw) {
  if (raw == null) return '';
  final text = raw.toString().trim();
  if (text.isEmpty || text.toLowerCase() == 'null') return '';
  return text;
}

String? _worldOptional(dynamic raw) {
  final text = _worldText(raw);
  return text.isEmpty ? null : text;
}

/// A number, a numeric string, or null. A non-numeric string does not throw.
double? _worldDouble(dynamic raw) {
  if (raw == null || raw is bool) return null;
  if (raw is num) return raw.toDouble();
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  final match = RegExp(r'^\$?\s*(-?\d+(?:,\d{3})*(?:\.\d+)?)$').firstMatch(text);
  if (match == null) return null;
  return double.tryParse(match.group(1)!.replaceAll(',', ''));
}

String _worldAlias(Map<String, dynamic> data, List<String> keys, {bool stripDotZero = false}) {
  for (final key in keys) {
    if (!data.containsKey(key)) continue;
    final raw = data[key];
    if (raw == null) continue;
    var text = raw.toString().trim();
    if (stripDotZero) text = text.replaceFirst(RegExp(r'\.0+$'), '');
    if (text.isEmpty || text.toLowerCase() == 'null') continue;
    return text;
  }
  return '';
}

/// Older world-item docs stored the title in Description, not name.
String worldItemDisplayName(Map<String, dynamic> data) {
  for (final key in const ['name', 'Description', 'description', 'Program/Series', 'program_series', 'Theme/Subject', 'title']) {
    final text = (data[key] ?? '').toString().trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

// ── Service ───────────────────────────────────────────────────────────────────

class WorldItemService {
  static const String _endpoint = '$kApiBaseUrl/api/identify-world-item';

  // ── Firestore path ──────────────────────────────────────────────────────────
  static CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance
          .doc(AuthService.coinsPath.replaceAll('/coins', ''))
          .collection('world_items');

  // ── AI Identification ───────────────────────────────────────────────────────

  /// Calls the backend to identify a world/specialty item.
  ///
  /// [imageBytes] — raw bytes of the uploaded image (null for text-only).
  /// [imageFileName] — original filename, used to determine MIME type.
  /// [countryHint], [yearHint], [itemTypeHint], [notesHint] — optional text hints.
  static Future<WorldItemIdentification?> identify({
    Uint8List? imageBytes,
    String imageFileName = 'photo.jpg',
    String countryHint = '',
    String yearHint = '',
    WorldItemType itemTypeHint = WorldItemType.unknown,
    String notesHint = '',
  }) async {
    try {
      final files = <http.MultipartFile>[];
      if (imageBytes != null) {
        final ext  = imageFileName.split('.').last.toLowerCase();
        final mime = {
          'png':  'image/png',
          'gif':  'image/gif',
          'webp': 'image/webp',
        }[ext] ?? 'image/jpeg';

        files.add(http.MultipartFile.fromBytes(
          'image',
          imageBytes,
          filename: imageFileName,
          contentType: MediaType.parse(mime),
        ));
      }

      final streamedResp = await HttpAuthClient.multipartPost(
        Uri.parse(_endpoint),
        fields: {
          'country_hint': countryHint,
          'year_hint': yearHint,
          'item_type_hint': itemTypeHint.backendHint,
          'notes_hint': notesHint,
        },
        files: files,
        timeout: const Duration(seconds: 60),
      );
      final body = await streamedResp.stream.bytesToString();

      if (streamedResp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return WorldItemIdentification.fromJson(json);
      } else {
        debugPrint('[WorldItemService] identify failed ${streamedResp.statusCode}: $body');
        return null;
      }
    } catch (e) {
      debugPrint('[WorldItemService] identify error: $e');
      return null;
    }
  }

  // ── Firestore CRUD ──────────────────────────────────────────────────────────

  /// Saves a WorldItem to Firestore. Returns the new document ID.
  static Future<String?> save(WorldItem item) async {
    try {
      final ref = await _col.add(item.toFirestore());
      return ref.id;
    } catch (e) {
      debugPrint('[WorldItemService] save error: $e');
      return null;
    }
  }

  /// Updates an existing WorldItem in Firestore.
  static Future<bool> update(String docId, Map<String, dynamic> fields) async {
    try {
      await _col.doc(docId).update({...fields, 'updated_at': FieldValue.serverTimestamp()});
      return true;
    } catch (e) {
      debugPrint('[WorldItemService] update error: $e');
      return false;
    }
  }

  /// Deletes a WorldItem by Firestore document ID.
  static Future<bool> delete(String docId) async {
    try {
      await _col.doc(docId).delete();
      return true;
    } catch (e) {
      debugPrint('[WorldItemService] delete error: $e');
      return false;
    }
  }

  /// Returns demo world items mapped from in-memory demo coins.
  static List<WorldItem> get cachedDemoWorldItems {
    return GuestSeedService.demoCoinCache
        .where((item) => item['Category'] == 'World' || (item['Country'] != null && item['Country'] != 'USA'))
        .map((item) => WorldItem(
              id: 'demo_${item['Year']}_${item['Denomination']}',
              itemCategory: WorldItemType.foreignCoin,
              name: '${item['Year']} ${item['Country']} ${item['Denomination']}',
              country: item['Country']?.toString() ?? 'World',
              denomination: item['Denomination']?.toString() ?? '',
              condition: item['Condition']?.toString() ?? 'Ungraded',
              estimatedValue: double.tryParse((item['AI Estimated Value'] ?? '').toString().replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0,
              material: item['Metal Content']?.toString() ?? '',
              era: item['Year']?.toString() ?? '',
            ))
        .toList();
  }

  /// Streams the list of [WorldItem]s for the current user from Firestore,
  /// ordered newest first.
  static Stream<List<WorldItem>> worldItemsStream() {
    // Auth-primary gate: a real non-anonymous Firebase user always reads from
    // Firestore, regardless of the in-memory demo flag. The demo branch is only
    // reached when there is no authenticated user (Browse Demo path, State B).
    User? authUser;
    try {
      authUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    final isRealUser = authUser != null && !authUser.isAnonymous;

    if (!isRealUser && GuestSeedService.isBrowseDemoMode) {
      return Stream.multi((controller) {
        controller.add(cachedDemoWorldItems);
      }, isBroadcast: true);
    }
    return _col
        .orderBy('created_at', descending: true)
        .snapshots()
        .map((snap) => snap.docs
            .map((doc) => WorldItem.fromFirestore(doc))
            .toList())
        .asBroadcastStream();
  }

  /// Fetches live spot prices from the backend's existing endpoint.
  /// Returns a map like {'Gold': 3200.0, 'Silver': 34.5, ...}
  static Future<Map<String, double>> fetchSpotPrices() async {
    try {
      final resp = await HttpAuthClient
          .get(Uri.parse('$kApiBaseUrl/api/spot_prices'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        return {
          'Gold':      (data['Gold']      ?? 0).toDouble(),
          'Silver':    (data['Silver']    ?? 0).toDouble(),
          'Platinum':  (data['Platinum']  ?? 0).toDouble(),
          'Palladium': (data['Palladium'] ?? 0).toDouble(),
        };
      }
    } catch (e) {
      debugPrint('[WorldItemService] fetchSpotPrices error: $e');
    }
    // Fallback values
    return {'Gold': 3200.0, 'Silver': 34.0, 'Platinum': 1000.0, 'Palladium': 950.0};
  }

  /// Calculates melt value for a bullion item.
  /// [weightOz] — troy ounces. [purity] — e.g. 0.999 for .999 fine.
  /// [metal]    — 'Gold' | 'Silver' | 'Platinum' | 'Palladium'.
  static double? computeBullionMeltValue({
    required double weightOz,
    required double purity,
    required String metal,
    required Map<String, double> spotPrices,
  }) {
    final spot = spotPrices[metal];
    if (spot == null || spot <= 0) return null;
    return weightOz * purity * spot;
  }
}
