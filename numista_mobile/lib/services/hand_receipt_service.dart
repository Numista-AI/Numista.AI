import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../models/hand_receipt_model.dart';
import '../models/inventory_container_model.dart';
import '../utils/inventory_label_sanitizer.dart';
import '../utils/mint_helpers.dart';
import 'sd_lot_batch_service.dart';

class HandReceiptService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;
  final http.Client? _httpClient;

  HandReceiptService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    http.Client? httpClient,
  })  : _firestoreOverride = firestore,
        _authOverride = auth,
        _httpClient = httpClient;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;

  String _requireOwnerEmail() {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) {
      throw StateError('Owner sign-in is required for Box Hand Receipts.');
    }
    final email = (user.email ?? '').trim().toLowerCase();
    if (email.isEmpty) {
      throw StateError('Signed-in account email is required.');
    }
    return email;
  }

  CollectionReference<Map<String, dynamic>> _receiptsCol(String ownerEmail) =>
      _firestore.collection('users').doc(ownerEmail).collection('hand_receipts');

  static String formatReceiptNumber(String codeOrId, int revision) {
    final cleanCode = codeOrId.trim().isEmpty ? 'BOX' : codeOrId.trim().toUpperCase();
    final safeRev = revision < 1 ? 1 : revision;
    return 'HR-$cleanCode-R$safeRev';
  }

  static String formatMmYy([DateTime? dt]) {
    final d = dt ?? DateTime.now();
    final mm = d.month.toString().padLeft(2, '0');
    final yy = (d.year % 100).toString().padLeft(2, '0');
    return '$mm/$yy';
  }

  /// Deterministic Mint display per Eric's 11 Dec 2026 rule + NMM (P) rule:
  /// - Missing reverse verification -> 'CHECK'
  /// - Confirmed Philadelphia NMM -> 'NMM (P)'
  /// - Unknown facility NMM -> 'NMM'
  /// - Explicit mint mark (D, S, O, CC, W, P) -> exact mark
  static String formatMintForHandReceipt(Map<String, dynamic> data) {
    final rawVerify = data['needs_physical_verification'];
    if (rawVerify is List &&
        rawVerify.any((e) => e.toString().trim() == 'verify_mint_mark')) {
      return 'CHECK';
    }
    final mark = MintHelpers.readMintMark(data);
    if (mark.isNotEmpty) return mark;
    final facility = MintHelpers.readMintFacility(data).toLowerCase();
    if (facility == 'philadelphia' ||
        data['mint_mark_verified_none'] == true && facility.contains('philadelphia')) {
      return 'NMM (P)';
    }
    final category = (data['category'] ?? data['item_type'] ?? '').toString().toLowerCase();
    if (category.contains('currency') || category.contains('banknote')) {
      return '';
    }
    return 'NMM';
  }

  static String _readOwnerEstValueText(Map<String, dynamic> data) {
    // Strictly owner-recorded value ONLY — NEVER reads Greysheet bid/ask.
    for (final key in const [
      'Purchase Price',
      'purchase_price',
      'purchasePrice',
      'Estimated Value',
      'estimated_value',
      'User Value',
      'user_value',
      'Est. Value',
    ]) {
      final raw = data[key];
      if (raw == null) continue;
      final str = raw.toString().trim();
      if (str.isEmpty) continue;
      final parsed = double.tryParse(str.replaceAll(RegExp(r'[^0-9.]'), ''));
      if (parsed != null && parsed > 0) {
        return '\$${parsed.toStringAsFixed(2)}';
      }
    }
    return '';
  }

  static HandReceiptLineItem fromInventoryRecord(InventoryItemRecord item) {
    final d = item.data;
    final qty = item.inventoriedQty > 0 ? item.inventoriedQty : item.quantity;
    final year = (d['Year'] ?? d['year'] ?? d['era'] ?? '').toString().trim();
    final grader = (d['Grading Service'] ?? d['grading_service'] ?? '').toString().trim();
    final cert = (d['Certification Number'] ??
            d['certificationNumber'] ??
            d['cert_number'] ??
            d['PCGS Number'] ??
            '')
        .toString()
        .trim();
    final grade = (d['Condition'] ?? d['condition'] ?? d['Grade'] ?? '').toString().trim();
    final lotItem = (d['lot_item_id'] ?? d['Retailer Item No.'] ?? d['retailer_item_num'] ?? '')
        .toString()
        .trim();
    final rawObv = (d['image_url_obverse'] ??
            d['image_url_obverse_gcs'] ??
            d['image_obverse'] ??
            d['primary_image_url'] ??
            '')
        .toString()
        .trim();
    final rawRev = (d['image_url_reverse'] ??
            d['image_url_reverse_gcs'] ??
            d['image_reverse'] ??
            '')
        .toString()
        .trim();
    final mintDisplay = formatMintForHandReceipt(d);
    final rawNote = (d['Personal Notes'] ?? d['notes'] ?? '').toString().trim();
    final note = rawNote.isNotEmpty
        ? truncateWithEllipsis(rawNote, 28)
        : (mintDisplay == 'CHECK' ? 'Check reverse' : 'OK');

    return HandReceiptLineItem(
      itemKey: '${item.collection}:${item.id}',
      lotItemId: lotItem.isNotEmpty ? lotItem : item.id.substring(0, item.id.length > 6 ? 6 : item.id.length),
      qty: qty <= 0 ? 1 : qty,
      year: year.isEmpty ? 'N/D' : year,
      mintDisplay: mintDisplay,
      description: sanitizePdfAscii(item.title),
      grader: sanitizePdfAscii(grader),
      certNumber: sanitizePdfAscii(cert),
      gradeDisplay: sanitizePdfAscii(grade),
      estValueText: _readOwnerEstValueText(d),
      lineNotes: sanitizePdfAscii(note),
      category: item.collection == 'currency'
          ? 'currency'
          : (item.collection == 'world_items' ? 'other' : 'coin'),
      obvRef: rawObv,
      revRef: rawRev,
    );
  }

  static List<HandReceiptLineItem> fromSdBatchItems(List<SdBatchItem> items) {
    return items.map((it) {
      final rawMap = <String, dynamic>{
        'mint': it.mint,
        'mint_mark': it.mintMark,
        'needs_physical_verification': it.needsPhysicalVerification,
        'category': it.category,
      };
      final mintDisplay = formatMintForHandReceipt(rawMap);
      final desc = it.title.trim().isNotEmpty
          ? it.title.trim()
          : '${it.yearOrEra} ${it.denomination}'.trim();
      final noteParts = <String>[];
      if (it.reconciliationStatus.isNotEmpty) {
        noteParts.add(it.reconciliationStatus);
      } else if (mintDisplay == 'CHECK') {
        noteParts.add('Check rev');
      }
      return HandReceiptLineItem(
        itemKey: 'sd:${it.id}',
        lotItemId: it.lotItemId.isEmpty ? it.lotNumber : it.lotItemId,
        qty: 1,
        year: it.yearOrEra.trim().isEmpty ? 'N/D' : it.yearOrEra.trim(),
        mintDisplay: mintDisplay,
        description: sanitizePdfAscii(desc),
        grader: sanitizePdfAscii(it.gradingService),
        certNumber: sanitizePdfAscii(it.certNumber),
        gradeDisplay: sanitizePdfAscii(it.condition),
        estValueText: '',
        lineNotes: sanitizePdfAscii(noteParts.isEmpty ? 'Staged' : noteParts.join(' ')),
        category: it.category == 'currency'
            ? 'currency'
            : (it.category == 'coin' ? 'coin' : 'other'),
        obvRef: it.imageUrlObverse,
        revRef: it.imageUrlReverse,
      );
    }).toList();
  }

  /// Compare prior immutable snapshot vs current line items to build
  /// `RE-VERIFICATION AUDIT DELTA` (ADDED / REMOVED / MODIFIED / INSPECTION ONLY).
  static HandReceiptDelta computeRevisionDelta(
    List<HandReceiptLineItem> prior,
    List<HandReceiptLineItem> current,
  ) {
    final priorByKey = {for (final p in prior) p.itemKey: p};
    final currentByKey = {for (final c in current) c.itemKey: c};

    final added = <HandReceiptDeltaEntry>[];
    final removed = <HandReceiptDeltaEntry>[];
    final modified = <HandReceiptDeltaEntry>[];
    var unchanged = 0;

    for (final cur in current) {
      final old = priorByKey[cur.itemKey];
      if (old == null) {
        added.add(
          HandReceiptDeltaEntry(
            changeType: 'ADDED',
            itemKey: cur.itemKey,
            lotItemId: cur.lotItemId,
            summaryText: sanitizePdfAscii('${cur.year} ${cur.mintDisplay} ${cur.description}'.trim()),
            detailText: 'Qty ${cur.qty}',
          ),
        );
        continue;
      }
      final diffs = <String>[];
      if (old.qty != cur.qty) diffs.add('Qty ${old.qty}->${cur.qty}');
      if (old.year != cur.year) diffs.add('Year ${old.year}->${cur.year}');
      if (old.mintDisplay != cur.mintDisplay) {
        diffs.add('Mint ${old.mintDisplay}->${cur.mintDisplay}');
      }
      if (old.description != cur.description) diffs.add('Description updated');
      if (old.certNumber != cur.certNumber || old.gradeDisplay != cur.gradeDisplay) {
        diffs.add('Grade/Cert updated');
      }
      if (diffs.isEmpty) {
        unchanged++;
      } else {
        modified.add(
          HandReceiptDeltaEntry(
            changeType: 'MODIFIED',
            itemKey: cur.itemKey,
            lotItemId: cur.lotItemId,
            summaryText: sanitizePdfAscii(cur.description),
            detailText: sanitizePdfAscii(diffs.join(', ')),
          ),
        );
      }
    }

    for (final old in prior) {
      if (!currentByKey.containsKey(old.itemKey)) {
        removed.add(
          HandReceiptDeltaEntry(
            changeType: 'REMOVED',
            itemKey: old.itemKey,
            lotItemId: old.lotItemId,
            summaryText: sanitizePdfAscii('${old.year} ${old.mintDisplay} ${old.description}'.trim()),
            detailText: 'Qty ${old.qty}',
          ),
        );
      }
    }

    return HandReceiptDelta(
      added: added,
      removed: removed,
      modified: modified,
      unchangedCount: unchanged,
    );
  }

  /// Issue an append-only immutable `Rev N` snapshot in `users/{email}/hand_receipts/{receiptId}`.
  Future<HandReceiptRecord> issueHandReceiptSnapshot({
    InventoryContainer? container,
    String sdBatchId = '',
    String lotHeader = '',
    required List<HandReceiptLineItem> items,
    required String preparedBy,
    required String verifiedBy,
    String sealSerial = '',
    bool includeValues = false,
    DateTime? issuedAt,
  }) async {
    final ownerEmail = _requireOwnerEmail();
    final safePrep = preparedBy.contains('@') ? '' : sanitizePdfAscii(preparedBy.trim());
    final safeVer = verifiedBy.contains('@') ? '' : sanitizePdfAscii(verifiedBy.trim());
    final now = issuedAt ?? DateTime.now().toUtc();
    final code = (container?.code.trim().isNotEmpty ?? false)
        ? container!.code.trim()
        : (sdBatchId.trim().isNotEmpty ? sdBatchId.trim() : 'BATCH');

    final priorList = await fetchReceiptHistory(
      containerId: container?.id ?? '',
      sdBatchId: sdBatchId,
    );
    final prior = priorList.isNotEmpty ? priorList.first : null;
    final nextRev = (prior?.revision ?? 0) + 1;
    final receiptNumber = formatReceiptNumber(code, nextRev);
    final receiptId = '${receiptNumber}_${now.millisecondsSinceEpoch}';
    final delta = prior == null
        ? null
        : computeRevisionDelta(prior.itemsSnapshot, items);

    final record = HandReceiptRecord(
      receiptId: receiptId,
      receiptNumber: receiptNumber,
      revision: nextRev,
      receiptType: nextRev > 1 ? 'reverification' : 'initial',
      containerId: container?.id ?? '',
      containerCode: container?.code ?? '',
      sdBatchId: sdBatchId,
      lotHeader: lotHeader,
      sealSerial: sanitizePdfAscii(sealSerial.trim().isNotEmpty
          ? sealSerial.trim()
          : (container?.sealSerial ?? '')),
      priorSealSerial: prior?.sealSerial ?? '',
      priorReceiptId: prior?.receiptId ?? '',
      storageLocation: sanitizePdfAscii(container?.storageLocation ?? ''),
      mmYy: formatMmYy(now),
      preparedBy: safePrep,
      verifiedBy: safeVer,
      includeValues: includeValues,
      itemsSnapshot: items,
      deltaSummary: delta,
      createdAtIso: now.toIso8601String(),
    );

    // Append-only write: distinct receiptId never mutates Rev 1..N-1.
    await _receiptsCol(ownerEmail).doc(receiptId).set(record.toMap());

    if (container != null && container.id.trim().isNotEmpty) {
      await _firestore
          .collection('users')
          .doc(ownerEmail)
          .collection('inventory_containers')
          .doc(container.id)
          .set(
        {
          'last_receipt_id': receiptId,
          'last_receipt_number': receiptNumber,
          'last_receipt_revision': nextRev,
          'last_verified_by': safeVer,
          'last_verified_at': now.toIso8601String(),
        },
        SetOptions(merge: true),
      );
    }

    return record;
  }

  Future<List<HandReceiptRecord>> fetchReceiptHistory({
    String containerId = '',
    String sdBatchId = '',
  }) async {
    final ownerEmail = _requireOwnerEmail();
    Query<Map<String, dynamic>> q = _receiptsCol(ownerEmail);
    if (containerId.trim().isNotEmpty) {
      q = q.where('container_id', isEqualTo: containerId.trim());
    } else if (sdBatchId.trim().isNotEmpty) {
      q = q.where('sd_batch_id', isEqualTo: sdBatchId.trim());
    }
    final snap = await q.get();
    final list = snap.docs
        .map((d) => HandReceiptRecord.fromMap(d.data(), id: d.id))
        .toList();
    list.sort((a, b) => b.revision.compareTo(a.revision));
    return list;
  }

  /// Bounded thumbnail loader (max 4 concurrent requests, 5s timeout, graceful null fallback).
  Future<Map<String, HandReceiptThumbnailPair>> fetchBoundedThumbnails(
    List<HandReceiptLineItem> items, {
    Map<String, Uint8List>? preloadedBytesByRef,
    int maxConcurrent = 4,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final cache = <String, Uint8List?>{};
    if (preloadedBytesByRef != null) {
      cache.addAll(preloadedBytesByRef);
    }

    final urlsToFetch = <String>{};
    for (final it in items) {
      if (it.obvRef.startsWith('http') && !cache.containsKey(it.obvRef)) {
        urlsToFetch.add(it.obvRef);
      }
      if (it.revRef.startsWith('http') && !cache.containsKey(it.revRef)) {
        urlsToFetch.add(it.revRef);
      }
    }

    if (urlsToFetch.isNotEmpty) {
      final queue = urlsToFetch.toList();
      final ownClient = _httpClient == null;
      final client = _httpClient ?? http.Client();
      var cursor = 0;

      Future<void> worker() async {
        while (cursor < queue.length) {
          final url = queue[cursor++];
          try {
            final resp = await client.get(Uri.parse(url)).timeout(timeout);
            if (resp.statusCode >= 200 && resp.statusCode < 300 && resp.bodyBytes.isNotEmpty) {
              cache[url] = resp.bodyBytes;
            } else {
              cache[url] = null;
            }
          } catch (_) {
            cache[url] = null;
          }
        }
      }

      try {
        final n = maxConcurrent.clamp(1, queue.length);
        await Future.wait(List.generate(n, (_) => worker()));
      } finally {
        if (ownClient) client.close();
      }
    }

    return {
      for (final it in items)
        it.itemKey: HandReceiptThumbnailPair(
          obvBytes: cache[it.obvRef],
          revBytes: cache[it.revRef],
        ),
    };
  }
}
