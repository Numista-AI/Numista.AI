import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'backup_export_stub.dart'
    if (dart.library.js_interop) 'backup_export_web.dart' as dl_impl;
import 'auth_service.dart';
import 'package:intl/intl.dart';
import '../utils/text_sanitizer.dart';
import '../utils/mint_helpers.dart';
import '../constants.dart' show kAppVersion;

/// Handles exporting the user's Firestore collection into a schemaVersion: 1 JSON bundle
/// or a companion CSV spreadsheet for legal estate planning and offline backup.
class BackupExportService {
  BackupExportService._();

  /// Generates schemaVersion: 2 full-fidelity JSON export bundle.
  /// Includes coins, currency, world items, transfers, estate, and preferences.
  static Future<Map<String, dynamic>> generateExportPayload({
    List<Map<String, dynamic>>? mockCoins,
  }) async {
    if (mockCoins != null) {
      final coins = mockCoins;
      final setCount = coins.where((c) => c['is_set'] == true || c['Denomination'] == 'Set').length;
      return {
        'schemaVersion': 2,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'user_email': 'test@numista.ai',
        'app_version': kAppVersion.replaceFirst('v', ''),
        'collections': {
          'coins': coins,
          'currency': <Map<String, dynamic>>[],
          'world_items': <Map<String, dynamic>>[],
          'transferred_coins': <Map<String, dynamic>>[],
          'transferred_currency': <Map<String, dynamic>>[],
        },
        'estate': {
          'profile': null,
          'coin_data': <Map<String, dynamic>>[],
        },
        'preferences': {
          'program_preferences': <Map<String, dynamic>>[],
          'beta_checklist': null,
        },
        'metadata': {
          'coin_count': coins.length,
          'currency_count': 0,
          'world_item_count': 0,
          'transferred_coin_count': 0,
          'transferred_currency_count': 0,
          'set_count': setCount,
          'estate_data_count': 0,
          'program_preference_count': 0,
        },
        // Legacy compat: flat 'coins' key for schemaVersion: 1 consumers
        'coins': coins,
        'item_count': coins.length,
      };
    }

    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email ?? 'guest@numista.ai';
    final fs = FirebaseFirestore.instance;

    // Helper: strip non-exportable bid/ask fields per NET-372
    Map<String, dynamic> sanitizeDoc(Map<String, dynamic> doc) {
      final copy = Map<String, dynamic>.from(doc);
      copy.remove('greysheetBid');
      copy.remove('greysheet_bid');
      copy.remove('greysheetAsk');
      copy.remove('greysheet_ask');
      copy.remove('bid_total');
      return copy;
    }

    // Helper: query a subcollection under the user doc and return list of maps
    Future<List<Map<String, dynamic>>> fetchCollection(String subcollection) async {
      final List<Map<String, dynamic>> results = [];
      try {
        final snap = await fs.doc(AuthService.userDocPath).collection(subcollection).get();
        for (final doc in snap.docs) {
          results.add(sanitizeDoc({'_id': doc.id, ...doc.data()}));
        }
      } catch (e) {
        debugPrint('[BackupExportService] Error fetching $subcollection: $e');
      }
      return results;
    }

    // Helper: fetch a single document
    Future<Map<String, dynamic>?> fetchSingleDoc(String subcollection, String docId) async {
      try {
        final docSnap = await fs.doc(AuthService.userDocPath).collection(subcollection).doc(docId).get();
        if (docSnap.exists && docSnap.data() != null) {
          return sanitizeDoc({'_id': docSnap.id, ...docSnap.data()!});
        }
      } catch (e) {
        debugPrint('[BackupExportService] Error fetching $subcollection/$docId: $e');
      }
      return null;
    }

    if (AuthService.isGuest || user == null) {
      return {
        'schemaVersion': 2,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'user_email': email,
        'collections': {'coins': [], 'currency': [], 'world_items': [], 'transferred_coins': [], 'transferred_currency': []},
        'estate': {'profile': null, 'coin_data': []},
        'preferences': {'program_preferences': [], 'beta_checklist': null},
        'metadata': {'coin_count': 0, 'currency_count': 0, 'world_item_count': 0, 'set_count': 0},
      };
    }

    // Fetch all collections in parallel for speed
    final results = await Future.wait([
      fetchCollection('coins'),              // 0
      fetchCollection('currency'),           // 1
      fetchCollection('world_items'),        // 2
      fetchCollection('transferred_coins'),  // 3
      fetchCollection('transferred_currency'), // 4
      fetchCollection('estate_data'),        // 5
      fetchCollection('program_preferences'), // 6
    ]);

    final coins = results[0];
    final currency = results[1];
    final worldItems = results[2];
    final transferredCoins = results[3];
    final transferredCurrency = results[4];
    final estateData = results[5];
    final programPrefs = results[6];

    // Single docs
    final estateProfile = await fetchSingleDoc('estate_profile', 'data');
    final betaChecklist = await fetchSingleDoc('settings', 'beta_checklist');

    // Count sets for metadata
    final setCount = coins.where((c) => c['is_set'] == true || c['Denomination'] == 'Set').length;

    final payload = {
      'schemaVersion': 2,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'user_email': email,
      'app_version': kAppVersion.replaceFirst('v', ''),
      'collections': {
        'coins': coins,
        'currency': currency,
        'world_items': worldItems,
        'transferred_coins': transferredCoins,
        'transferred_currency': transferredCurrency,
      },
      'estate': {
        'profile': estateProfile,
        'coin_data': estateData,
      },
      'preferences': {
        'program_preferences': programPrefs,
        'beta_checklist': betaChecklist,
      },
      'metadata': {
        'coin_count': coins.length,
        'currency_count': currency.length,
        'world_item_count': worldItems.length,
        'transferred_coin_count': transferredCoins.length,
        'transferred_currency_count': transferredCurrency.length,
        'set_count': setCount,
        'estate_data_count': estateData.length,
        'program_preference_count': programPrefs.length,
      },
      // Legacy compat: flat 'coins' key for schemaVersion: 1 consumers
      'coins': coins,
      'item_count': coins.length,
    };

    return payload;
  }

  static String _formatDate(dynamic val) {
    if (val == null) return '';
    if (val is Timestamp) return DateFormat('yyyy-MM-dd').format(val.toDate());
    if (val is DateTime) return DateFormat('yyyy-MM-dd').format(val);
    final str = val.toString().trim();
    if (str.isEmpty) return '';
    if (str.contains('Timestamp(seconds=')) {
      final match = RegExp(r'seconds=(\d+)').firstMatch(str);
      if (match != null) {
        final sec = int.tryParse(match.group(1)!) ?? 0;
        return DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(sec * 1000));
      }
    }
    if (str.contains('T')) {
      final parsed = DateTime.tryParse(str);
      if (parsed != null) return DateFormat('yyyy-MM-dd').format(parsed);
    }
    return str;
  }

  static String _formatYear(dynamic val) {
    if (val == null) return '';
    if (val is num) {
      final intVal = val.toInt();
      return intVal > 0 ? intVal.toString() : '';
    }
    final s = val.toString().trim();
    final parsed = double.tryParse(s)?.toInt() ?? int.tryParse(s);
    if (parsed != null && parsed > 0) return parsed.toString();
    return s.replaceAll(RegExp(r'\.0$'), '');
  }

  static String _formatCost(dynamic val) {
    if (val == null) return '\$0.00';
    if (val is num) {
      return '\$${val.toDouble().toStringAsFixed(2)}';
    }
    final raw = val.toString().replaceAll(r'$', '').replaceAll(',', '').trim();
    final d = double.tryParse(raw);
    if (d == null) return '\$0.00';
    return '\$${d.toStringAsFixed(2)}';
  }

  static int _formatQuantity(dynamic val) {
    if (val == null) return 1;
    if (val is num) {
      final i = val.toInt();
      return i > 0 ? i : 1;
    }
    final s = val.toString().trim();
    final i = int.tryParse(s) ?? double.tryParse(s)?.toInt() ?? 1;
    return i > 0 ? i : 1;
  }

  /// Generates full-fidelity JSON string from an export payload map.
  static String generateJsonStringFromPayload(Map<String, dynamic> payload) {
    final jsonEncoder = JsonEncoder.withIndent('  ', (object) {
      if (object is Timestamp) return object.toDate().toIso8601String();
      if (object is DateTime) return object.toIso8601String();
      return object.toString();
    });
    return jsonEncoder.convert(payload);
  }

  /// Triggers JSON file download in browser or web target.
  static Future<void> exportJsonDownload() async {
    final payload = await generateExportPayload();
    final jsonStr = generateJsonStringFromPayload(payload);
    final filename = 'numista_collection_backup_${DateTime.now().millisecondsSinceEpoch}.json';

    if (kIsWeb) {
      _triggerWebDownload(jsonStr, filename, 'application/json');
    } else {
      debugPrint('[BackupExportService] Non-web export triggered. Length: ${jsonStr.length}');
    }
  }

  /// Generates the CSV string from an export payload map.
  static String generateCsvStringFromPayload(Map<String, dynamic> payload) {
    final List coins = payload['coins'] as List? ?? (payload['collections'] as Map?)?['coins'] as List? ?? [];

    final StringBuffer csv = StringBuffer();
    csv.writeln('Year,Mint,Mint Mark,Denomination,Program/Series,Theme/Subject,Condition,Qty,Cost,AI Estimated Value,Certification Number,Retailer,Invoice,Storage Location,Notes,Owner Photo URLs,Added,Lot Number,Lot Item ID,Source Filenames,Mint Mark Display');

    for (final c in coins) {
      final map = c as Map<String, dynamic>;
      csv.writeln([
        _cleanCsvCell(_formatYear(map['Year'] ?? map['year'])),
        _cleanCsvCell(MintHelpers.readMintFacility(map)),
        _cleanCsvCell(MintHelpers.readMintMark(map)),
        _cleanCsvCell(map['Denomination'] ?? map['denomination']),
        _cleanCsvCell(map['Program/Series'] ?? map['program_series']),
        _cleanCsvCell(map['Theme/Subject'] ?? map['theme_subject']),
        _cleanCsvCell((() {
          final cond = map['Condition'] ?? map['condition'];
          final grd = map['Grade'] ?? map['grade'];
          if (cond != null && cond.toString().trim().isNotEmpty && cond.toString().trim() != 'Ungraded') {
            return cond;
          }
          if (grd != null && grd.toString().trim().isNotEmpty) {
            return grd;
          }
          return cond ?? 'Ungraded';
        })()),
        _cleanCsvCell(_formatQuantity(map['Quantity'] ?? map['quantity'] ?? map['qty'])),
        _cleanCsvCell(_formatCost(map['Cost'] ?? map['cost'] ?? map['purchase_cost'])),
        _cleanCsvCell(map['AI Estimated Value'] ?? map['ai_estimated_value']),
        _cleanCsvCell(map['Certification Number'] ?? map['cert_number'] ?? map['certNo'] ?? map['Cert #'] ?? ''),
        _cleanCsvCell(map['Retailer/Website'] ?? map['Retailer'] ?? map['retailer'] ?? map['Dealer'] ?? map['dealer']),
        _cleanCsvCell(map['Retailer Invoice #'] ?? map['Invoice #'] ?? map['Invoice'] ?? map['invoice']),
        _cleanCsvCell(map['Storage Location'] ?? map['storage_location'] ?? map['Location'] ?? map['location']),
        _cleanCsvCell(map['Notes'] ?? map['notes'] ?? map['Personal Notes']),
        _cleanCsvCell(_extractOwnerPhotoUrls(map)),
        _cleanCsvCell(_formatDate(map['Added'] ?? map['timestamp'] ?? map['created_at'])),
        _cleanCsvCell(map['lot_number'] ?? ''),
        _cleanCsvCell(map['lot_item_id'] ?? map['lot_number'] ?? ''),
        _cleanCsvCell(_extractSourceFilenames(map)),
        _cleanCsvCell(MintHelpers.formatMintMarkForDisplay(
          MintHelpers.readMintFacility(map),
          MintHelpers.readMintMark(map),
          knownNoMintMark: map['mint_mark_verified_none'] == true,
        )),
      ].join(','));
    }
    return csv.toString();
  }

  /// Triggers CSV file download in browser or web target.
  static Future<void> exportCsvDownload() async {
    final payload = await generateExportPayload();
    final csvStr = generateCsvStringFromPayload(payload);
    final filename = 'numista_collection_${DateTime.now().millisecondsSinceEpoch}.csv';

    if (kIsWeb) {
      _triggerWebDownload(csvStr, filename, 'text/csv');
    } else {
      debugPrint('[BackupExportService] CSV non-web export length: ${csvStr.length}');
    }
  }

  /// Generates and triggers download of a pre-formatted CSV template containing
  /// the full Numista Golden Schema headers and example rows for Coins, Banknotes, and Medals.
  static Future<void> downloadCsvTemplate() async {
    final StringBuffer csv = StringBuffer();
    // UTF-8 BOM for automatic Excel/Google Sheets encoding recognition
    csv.write('\uFEFF');
    csv.writeln('Category,Year,Mint Mark,Denomination,Program/Series,Theme/Subject,Variety,Condition/Grade,Grading Service,Certification Number,Strike Type,Holder Type,Metal Content,Quantity,Purchase Cost,Purchase Date,Retailer/Dealer,Storage Location,Personal Notes,Country');

    // Example 1: Coin
    csv.writeln('"Coin (Example - Delete Me)","1921","S","Morgan Dollar","Morgan Silver Dollars","Liberty Head","VAM-1A Top 100","MS64","PCGS","43521234","Business","Slab","90% Silver","1","65.00","2024-03-15","GreatCollections","Safe Box A","Toned obverse","USA"');
    // Example 2: Banknote / Paper Money
    csv.writeln('"Banknote (Example - Delete Me)","1934","","\$20 Silver Certificate","US Federal Reserve Notes","Julian-Morgenthau","Fr. 2201-A","EPQ65","PMG","80912345","Regular Issue","Slab","Paper","1","120.00","2024-05-10","Heritage Auctions","Binder 1","Crisp Uncirculated","USA"');
    // Example 3: Medal / Token
    csv.writeln('"Medal (Example - Delete Me)","1969","","Apollo 11 Commemorative Medal","NASA Space Medals","First Moon Landing","Robbins Medal #123","MS67","NGC","60123984","Proof","Slab","Sterling Silver","1","250.00","2024-06-20","Stack\'s Bowers","Display Case","Original capsule","USA"');

    const filename = 'numista_bulk_import_template.csv';

    if (kIsWeb) {
      _triggerWebDownload(csv.toString(), filename, 'text/csv;charset=utf-8;');
    } else {
      debugPrint('[BackupExportService] CSV template non-web download length: ${csv.length}');
    }
  }


  /// Extracts owner photo URLs from a coin/set map as a semicolon-delimited string.
  /// Returns empty string for non-set coins or sets without owner photos.
  static String _extractOwnerPhotoUrls(Map<String, dynamic> map) {
    final photos = map['owner_photos'];
    if (photos == null || photos is! List || photos.isEmpty) return '';
    return photos
        .map((p) => (p is Map ? p['url'] ?? '' : '').toString())
        .where((url) => url.isNotEmpty)
        .join('; ');
  }

  static String _extractSourceFilenames(Map<String, dynamic> map) {
    final names = map['source_filenames'];
    if (names == null || names is! List || names.isEmpty) return '';
    return names
        .map((n) => n.toString().trim())
        .where((n) => n.isNotEmpty)
        .join(' | ');
  }

  static String cleanCsvCell(dynamic val) {
    if (val == null) return '""';
    var str = TextSanitizer.fixMojibake(val.toString()).replaceAll('"', '""');
    if (str.isNotEmpty && '=+-@\t\r'.contains(str[0])) {
      str = "'$str";
    }
    return '"$str"';
  }

  static String _cleanCsvCell(dynamic val) => cleanCsvCell(val);

  static void _triggerWebDownload(String content, String filename, String mimeType) {
    dl_impl.triggerWebDownload(content, filename, mimeType);
  }
}
