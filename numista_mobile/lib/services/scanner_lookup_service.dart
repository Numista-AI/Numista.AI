import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/inventory_container_model.dart';

enum ScannerTargetType {
  box,
  batch,
  lot,
  pcgsCert,
  ngcCert,
  serialOrSku,
  unknown,
}

class ParsedScanCode {
  final String raw;
  final ScannerTargetType type;
  final String normalizedKey;
  final List<String> lookupTokens;
  final String displayLabel;
  final String pcgsSpec;
  final String pcgsGrade;

  const ParsedScanCode({
    required this.raw,
    required this.type,
    required this.normalizedKey,
    this.lookupTokens = const <String>[],
    required this.displayLabel,
    this.pcgsSpec = '',
    this.pcgsGrade = '',
  });
}

class ScannerCollectionMatch {
  final String collection; // coins | currency | banknotes | world_items | sd_lot_batch
  final String docId;
  final String title;
  final String subtitle;
  final String containerId;
  final String batchId;
  final String lotItemId;
  final Map<String, dynamic> data;

  const ScannerCollectionMatch({
    required this.collection,
    required this.docId,
    required this.title,
    this.subtitle = '',
    this.containerId = '',
    this.batchId = '',
    this.lotItemId = '',
    this.data = const <String, dynamic>{},
  });
}

class ScannerLookupResult {
  final bool found;
  final bool requiresAuth;
  final ParsedScanCode parsed;
  final InventoryContainer? container;
  final String? batchId;
  final List<ScannerCollectionMatch> itemMatches;

  const ScannerLookupResult({
    required this.found,
    this.requiresAuth = false,
    required this.parsed,
    this.container,
    this.batchId,
    this.itemMatches = const <ScannerCollectionMatch>[],
  });

  factory ScannerLookupResult.unauthenticated(ParsedScanCode parsed) =>
      ScannerLookupResult(
        found: false,
        requiresAuth: true,
        parsed: parsed,
      );
}

/// Deterministic parser for Rabitpos 1D/2D/QR HID keyboard-wedge scans:
/// 1. Box QRs (`AJBOX:BOX-001`, bare `BOX-001`, `?route=Inventory&container=...`)
/// 2. SD Batch QRs (`AJBATCH:sdb_...`)
/// 3. Lot QRs / Lot Codes (`AJLOT:AJ42`, `AJ42`, `AJ10000`, `AJ42a`)
/// 4. PCGS Slab Barcodes / QRs (22-digit ITF, 16-digit legacy, `spec.grade/cert`, URL)
/// 5. NGC Slab Barcodes / QRs (`1234567-003`, 18-digit NGC, URL)
/// 6. Serial / SKU / 7-10 digit fallback (`WL-...`, `ST609`, ...)
class ScannerCodeParser {
  ScannerCodeParser._();

  static final RegExp _boxCodeRe = RegExp(
    r'^(?:BOX|CASE|TRAY|BINDER|SAFE|BAG|BIN)[-_]?\d{1,5}[A-Z]?$',
    caseSensitive: false,
  );
  static final RegExp _lotCodeRe = RegExp(
    r'^([A-Z]{1,4})([1-9]\d{0,4})([A-Z]{0,3})$',
    caseSensitive: false,
  );
  static final RegExp _pcgsSlashRe = RegExp(
    r'^\d{1,6}\.\d{1,2}\+?[/\-]([0-9]{5,12})$',
  );
  static final RegExp _pcgsUrlRe = RegExp(
    r'pcgs\.com/(?:cert|coinfacts/coin/detail)/([0-9]{5,12})',
    caseSensitive: false,
  );
  static final RegExp _ngcHyphenRe = RegExp(
    r'^([0-9]{6,9})-([0-9]{1,4})$',
  );
  static final RegExp _ngcUrlRe = RegExp(
    r'ngccoin\.com/certlookup/([0-9]{6,9}-[0-9]{1,4}|[0-9]{7,12})',
    caseSensitive: false,
  );

  static String normalizeCertToken(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    return cleaned;
  }

  static void _addTokenVariants(List<String> out, String tok) {
    final lower = tok.trim().toLowerCase();
    if (lower.isNotEmpty && !out.contains(lower)) out.add(lower);
    final alnum = lower.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (alnum.isNotEmpty && !out.contains(alnum)) out.add(alnum);
    final stripped = alnum.replaceFirst(RegExp(r'^0+'), '');
    if (stripped.isNotEmpty && !out.contains(stripped)) out.add(stripped);
  }

  static ParsedScanCode parse(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) {
      return const ParsedScanCode(
        raw: '',
        type: ScannerTargetType.unknown,
        normalizedKey: '',
        displayLabel: 'Empty Scan',
      );
    }

    final upper = raw.toUpperCase();

    // Support wrapped app URLs: /scan?code=... or /?route=Inventory&container=...
    if (raw.contains('://') || raw.startsWith('/?')) {
      final parsedUri = Uri.tryParse(raw);
      if (parsedUri != null) {
        final nestedCode = (parsedUri.queryParameters['code'] ?? '').trim();
        if (nestedCode.isNotEmpty && nestedCode != raw) {
          return parse(nestedCode);
        }
        final containerParam =
            (parsedUri.queryParameters['container'] ?? '').trim();
        if (containerParam.isNotEmpty) {
          final tokens = <String>[];
          _addTokenVariants(tokens, containerParam);
          return ParsedScanCode(
            raw: raw,
            type: ScannerTargetType.box,
            normalizedKey: containerParam,
            lookupTokens: tokens,
            displayLabel: 'Box $containerParam',
          );
        }
      }
    }

    // 1. Box / Container QRs (`AJBOX:...` or bare `BOX-001`)
    if (upper.startsWith('AJBOX:')) {
      final code = raw.substring(6).trim();
      final tokens = <String>[];
      _addTokenVariants(tokens, code);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.box,
        normalizedKey: code,
        lookupTokens: tokens,
        displayLabel: 'Box ${code.isEmpty ? raw : code}',
      );
    }
    if (_boxCodeRe.hasMatch(raw)) {
      final key = upper;
      final tokens = <String>[];
      _addTokenVariants(tokens, key);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.box,
        normalizedKey: key,
        lookupTokens: tokens,
        displayLabel: 'Box $key',
      );
    }

    // 2. SD Batch QRs (`AJBATCH:...`)
    if (upper.startsWith('AJBATCH:')) {
      final bid = raw.substring(8).trim();
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.batch,
        normalizedKey: bid,
        lookupTokens: [bid.toLowerCase()],
        displayLabel: 'SD Batch $bid',
      );
    }

    // 3. Lot QRs / Lot Codes (`AJLOT:AJ42` or `AJ42` or `AJ10000` or `AJ42a`)
    if (upper.startsWith('AJLOT:')) {
      final lotCode = raw.substring(6).trim().toUpperCase();
      final tokens = <String>[];
      _addTokenVariants(tokens, lotCode);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.lot,
        normalizedKey: lotCode,
        lookupTokens: tokens,
        displayLabel: 'Lot $lotCode',
      );
    }
    final lotMatch = _lotCodeRe.firstMatch(upper);
    if (lotMatch != null &&
        lotMatch.group(1) != 'ST' &&
        lotMatch.group(1) != 'WL' &&
        lotMatch.group(1) != 'PCGS' &&
        lotMatch.group(1) != 'NGC') {
      final key = upper;
      final tokens = <String>[];
      _addTokenVariants(tokens, key);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.lot,
        normalizedKey: key,
        lookupTokens: tokens,
        displayLabel: 'Lot $key',
      );
    }

    // 4a. 22-digit PCGS Interleaved 2 of 5 (ITF) barcode:
    // e.g. 0100888201650025651776 -> spec=8882 ([2..8]), [8..10]=01, grade=65 ([10..12]), cert=25651776 ([14..22])
    final compactNoSpace = raw.replaceAll(RegExp(r'\s+'), '');
    if (compactNoSpace.length == 22 && RegExp(r'^\d{22}$').hasMatch(compactNoSpace)) {
      final spec = compactNoSpace.substring(2, 8).replaceFirst(RegExp(r'^0+'), '');
      final grade = compactNoSpace.substring(10, 12);
      final rawCert = compactNoSpace.substring(14, 22);
      final cleanCert = rawCert.replaceFirst(RegExp(r'^0+'), '');
      final cert = cleanCert.isEmpty ? rawCert : cleanCert;
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      _addTokenVariants(tokens, rawCert);
      _addTokenVariants(tokens, compactNoSpace);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.pcgsCert,
        normalizedKey: cert,
        lookupTokens: tokens,
        displayLabel: 'PCGS Cert #$cert',
        pcgsSpec: spec,
        pcgsGrade: grade,
      );
    }

    // 4b. 16-digit legacy PCGS barcode
    if (compactNoSpace.length == 16 && RegExp(r'^\d{16}$').hasMatch(compactNoSpace)) {
      final tail8 = compactNoSpace.substring(8, 16);
      final tail7 = compactNoSpace.substring(9, 16);
      final cert = tail8.replaceFirst(RegExp(r'^0+'), '');
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      _addTokenVariants(tokens, tail8);
      _addTokenVariants(tokens, tail7);
      _addTokenVariants(tokens, compactNoSpace);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.pcgsCert,
        normalizedKey: cert.isEmpty ? tail8 : cert,
        lookupTokens: tokens,
        displayLabel: 'PCGS Cert #${cert.isEmpty ? tail8 : cert}',
      );
    }

    // 4c. PCGS Coin.Grade/Cert slash format or PCGS URL QR
    final slashMatch = _pcgsSlashRe.firstMatch(compactNoSpace);
    if (slashMatch != null) {
      final cert = slashMatch.group(1)!;
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.pcgsCert,
        normalizedKey: cert,
        lookupTokens: tokens,
        displayLabel: 'PCGS Cert #$cert',
      );
    }
    final pcgsUrlMatch = _pcgsUrlRe.firstMatch(raw);
    if (pcgsUrlMatch != null) {
      final cert = pcgsUrlMatch.group(1)!;
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.pcgsCert,
        normalizedKey: cert,
        lookupTokens: tokens,
        displayLabel: 'PCGS Cert #$cert',
      );
    }

    // 5. NGC Certs: `1234567-003`, `ngccoin.com/certlookup/1234567-003`, or 18-digit NGC
    final ngcUrlMatch = _ngcUrlRe.firstMatch(raw);
    if (ngcUrlMatch != null) {
      final cert = ngcUrlMatch.group(1)!;
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.ngcCert,
        normalizedKey: cert,
        lookupTokens: tokens,
        displayLabel: 'NGC Cert #$cert',
      );
    }
    final ngcHyphen = _ngcHyphenRe.firstMatch(compactNoSpace);
    if (ngcHyphen != null) {
      final cert = '${ngcHyphen.group(1)}-${ngcHyphen.group(2)}';
      final tokens = <String>[];
      _addTokenVariants(tokens, cert);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.ngcCert,
        normalizedKey: cert,
        lookupTokens: tokens,
        displayLabel: 'NGC Cert #$cert',
      );
    }
    if (compactNoSpace.length == 18 && RegExp(r'^\d{18}$').hasMatch(compactNoSpace)) {
      final hyph =
          '${compactNoSpace.substring(0, 7)}-${compactNoSpace.substring(7, 10)}';
      final tokens = <String>[];
      _addTokenVariants(tokens, hyph);
      _addTokenVariants(tokens, compactNoSpace.substring(0, 10));
      _addTokenVariants(tokens, compactNoSpace);
      return ParsedScanCode(
        raw: raw,
        type: ScannerTargetType.ngcCert,
        normalizedKey: hyph,
        lookupTokens: tokens,
        displayLabel: 'NGC Cert #$hyph',
      );
    }

    // 6. Serial / SKU / 7-10 digit numeric fallback (`WL-4806193928`, `ST609`, etc.)
    final tokens = <String>[];
    _addTokenVariants(tokens, raw);
    final digitsOnly = raw.replaceAll(RegExp(r'\D'), '');
    if (digitsOnly.length >= 6 && digitsOnly.length <= 12) {
      _addTokenVariants(tokens, digitsOnly);
    }
    return ParsedScanCode(
      raw: raw,
      type: ScannerTargetType.serialOrSku,
      normalizedKey: raw.toUpperCase(),
      lookupTokens: tokens,
      displayLabel: 'Cert / Serial / SKU "$raw"',
    );
  }

  /// Shared cert matcher usable by both [ScannerLookupService] and
  /// [MyCollectionScreen.matchesCollectionSearchQuery] (keeps PCGS 22-digit /
  /// 16-digit / slash / NGC barcode queries matching uniformly).
  static bool matchesCertToken(Map<String, dynamic> doc, String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return false;
    final parsed = parse(trimmed);
    if (parsed.type != ScannerTargetType.pcgsCert &&
        parsed.type != ScannerTargetType.ngcCert &&
        parsed.lookupTokens.isEmpty) {
      return false;
    }

    final queryTokens = parsed.lookupTokens.toSet();
    if (queryTokens.isEmpty) return false;

    const certKeys = <String>[
      'Certification Number',
      'certificationNumber',
      'cert_number',
      'Cert #',
      'certNo',
      'PCGS Number',
      'pcgs_number',
      'Retailer Item No.',
      'retailer_item_num',
      'item_number',
      'retailerItemNo',
      'sku',
    ];
    for (final k in certKeys) {
      final rawField = (doc[k] ?? '').toString().trim();
      if (rawField.isEmpty) continue;
      final docTokens = <String>[];
      _addTokenVariants(docTokens, rawField);
      if (docTokens.any(queryTokens.contains)) {
        return true;
      }
    }
    return false;
  }
}

class ScannerLookupService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;

  ScannerLookupService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestoreOverride = firestore,
        _authOverride = auth;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;

  static String? ownerEmailForUser(User? user) {
    if (user == null || user.isAnonymous) return null;
    final email = (user.email ?? '').trim().toLowerCase();
    return email.isEmpty ? null : email;
  }

  Future<ScannerLookupResult> lookup(
    String rawCode, {
    String? ownerEmailOverride,
  }) async {
    final parsed = ScannerCodeParser.parse(rawCode);
    final ownerEmail =
        ownerEmailOverride?.trim().toLowerCase() ?? ownerEmailForUser(_auth.currentUser);
    if (ownerEmail == null || ownerEmail.isEmpty) {
      return ScannerLookupResult.unauthenticated(parsed);
    }
    if (parsed.type == ScannerTargetType.unknown || parsed.normalizedKey.isEmpty) {
      return ScannerLookupResult(found: false, parsed: parsed);
    }

    final userDoc = _firestore.collection('users').doc(ownerEmail);

    // 1. Box / Container lookup
    if (parsed.type == ScannerTargetType.box) {
      final snaps = await userDoc.collection('inventory_containers').get();
      final keyLower = parsed.normalizedKey.toLowerCase();
      for (final d in snaps.docs) {
        final c = InventoryContainer.fromMap(d.id, d.data());
        if (c.id.toLowerCase() == keyLower || c.code.toLowerCase() == keyLower) {
          return ScannerLookupResult(
            found: true,
            parsed: parsed,
            container: c,
          );
        }
      }
      return ScannerLookupResult(found: false, parsed: parsed);
    }

    // 2. SD Card Batch lookup
    if (parsed.type == ScannerTargetType.batch) {
      final snap =
          await userDoc.collection('sd_lot_batches').doc(parsed.normalizedKey).get();
      if (snap.exists) {
        return ScannerLookupResult(
          found: true,
          parsed: parsed,
          batchId: parsed.normalizedKey,
        );
      }
      return ScannerLookupResult(found: false, parsed: parsed);
    }

    final matches = <ScannerCollectionMatch>[];
    final targetTokens = parsed.lookupTokens.toSet();

    // 3. Search Lot Items & Committed Items (coins, currency, banknotes, world_items)
    if (parsed.type == ScannerTargetType.lot) {
      final lotsKey = parsed.normalizedKey.toUpperCase();
      final batchSnaps = await userDoc.collection('sd_lot_batches').get();
      for (final bSnap in batchSnaps.docs.take(25)) {
        final itemSnaps = await bSnap.reference.collection('items').get();
        for (final itSnap in itemSnaps.docs) {
          final m = itSnap.data();
          final lotNum = (m['lot_number'] ?? '').toString().trim().toUpperCase();
          final lotItemId = (m['lot_item_id'] ?? '').toString().trim().toUpperCase();
          if (lotNum == lotsKey || lotItemId == lotsKey) {
            matches.add(
              ScannerCollectionMatch(
                collection: 'sd_lot_batch',
                docId: itSnap.id,
                title: (m['title'] ?? 'Lot $lotItemId').toString(),
                subtitle: 'SD Batch ${bSnap.id} · Lot $lotItemId',
                batchId: bSnap.id,
                lotItemId: lotItemId,
                data: m,
              ),
            );
          }
        }
      }
    }

    for (final colName in const ['coins', 'currency', 'banknotes', 'world_items']) {
      final snap = await userDoc.collection(colName).get();
      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['is_demo'] == true || data['is_demo_cleared'] == true) continue;

        bool hit = false;
        if (parsed.type == ScannerTargetType.lot) {
          final lotNum = (data['lot_number'] ?? '').toString().trim().toUpperCase();
          final lotItem = (data['lot_item_id'] ?? '').toString().trim().toUpperCase();
          if (lotNum == parsed.normalizedKey.toUpperCase() ||
              lotItem == parsed.normalizedKey.toUpperCase()) {
            hit = true;
          }
        } else {
          hit = ScannerCodeParser.matchesCertToken(data, parsed.raw);
          if (!hit && parsed.type == ScannerTargetType.serialOrSku) {
            final notes = (data['Personal Notes'] ?? data['notes'] ?? '')
                .toString()
                .toLowerCase();
            if (notes.isNotEmpty &&
                targetTokens.any((tok) => tok.length >= 4 && notes.contains(tok))) {
              hit = true;
            }
          }
        }

        if (hit) {
          final yr = (data['Year'] ?? data['year'] ?? data['era'] ?? '').toString();
          final title = (data['Title'] ??
                  data['Description'] ??
                  data['name'] ??
                  data['Denomination'] ??
                  doc.id)
              .toString();
          final cid = (data['container_id'] ?? '').toString();
          final cert =
              (data['Certification Number'] ?? data['cert_number'] ?? '').toString();
          matches.add(
            ScannerCollectionMatch(
              collection: colName,
              docId: doc.id,
              title: '$yr $title'.trim(),
              subtitle: cert.isNotEmpty
                  ? 'Cert #$cert ($colName)'
                  : 'Item in $colName',
              containerId: cid,
              batchId: (data['sd_batch_id'] ?? '').toString(),
              lotItemId: (data['lot_item_id'] ?? '').toString(),
              data: data,
            ),
          );
        }
      }
    }

    return ScannerLookupResult(
      found: matches.isNotEmpty,
      parsed: parsed,
      itemMatches: matches,
    );
  }
}
