import 'package:cloud_firestore/cloud_firestore.dart';

/// Plain-language grade line for the local AI Insights fallback.
String gradeDescription(String grade) {
  final g = grade.trim().toUpperCase();
  if (g.isEmpty || g == 'UNGRADED') return 'condition not yet graded';
  if (g.contains('MS-7') || g.contains('MS-6')) return 'exceptional mint-state preservation';
  if (g.contains('UNCIRCULATED') || g.contains('UNC') || g == 'BU' || g.contains('BRILLIANT UNCIRCULATED')) {
    return 'uncirculated condition';
  }
  if (g.contains('MS')) return 'mint-state condition';
  if (g.contains('PROOF') || g.contains('PR-') || g.contains('PF-') || g == 'PR' || g == 'PF') {
    return 'premium proof quality';
  }
  if (g.contains('AU')) return 'about-uncirculated quality with minimal wear';
  if (g.contains('VF')) return 'very fine condition';
  return 'condition not yet graded';
}

/// Hide an invoice number that is really the product code.
String? visibleInvoiceNumber({
  required String invoice,
  required String sku,
  required String mintProductId,
}) {
  final inv = invoice.trim();
  if (inv.isEmpty) return null;
  final norm = inv.toLowerCase();
  final skuNorm = sku.trim().toLowerCase();
  final mintNorm = mintProductId.trim().toLowerCase();
  if (skuNorm.isNotEmpty && norm == skuNorm) return null;
  if (mintNorm.isNotEmpty && norm == mintNorm) return null;
  return inv;
}

/// Leave the invoice blank when the form only repeated the product code.
String guardedInvoiceWrite({
  required String invoice,
  required String sku,
  required String mintProductId,
}) {
  return visibleInvoiceNumber(invoice: invoice, sku: sku, mintProductId: mintProductId) ?? '';
}

String? _methodFromProvenanceText(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return null;
  if (s == 'manual') return 'manual entry';
  if (s == 'manual_sku') return 'Mint number / SKU';
  if (s.contains('binder') || s.contains('scan')) return 'binder scan';
  if (s.contains('invoice') || s.contains('import') || s.contains('csv') || s.contains('spreadsheet')) {
    return 'invoice import';
  }
  // Photo ID writes source "AI Photo Identifier" and save_path "photo_id_fast_save".
  if (s == 'ai photo identifier' ||
      s.contains('photo_id') ||
      s.contains('photo id') ||
      s == 'photo') {
    return 'photo';
  }
  return null;
}

/// Added / timestamp / created_at as stored on a coin, note, or world item.
DateTime? readRecordDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is Timestamp) return raw.toDate();
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw);
  return null;
}

/// Method from the fields a record actually stores. An empty `source` is not
/// the end of the trail: a source file or import batch can still name it.
/// Returns null when none of those fields name a method.
String? provenanceMethodLabel(
  String source, {
  String sourceFile = '',
  String importBatch = '',
}) {
  final fromSource = _methodFromProvenanceText(source);
  if (fromSource != null) return fromSource;
  final fileName = sourceFile.trim().toLowerCase().split(RegExp(r'[/\\]')).last;
  final fromFile = _methodFromProvenanceText(fileName);
  if (fromFile != null) return fromFile;
  if (fileName.endsWith('.csv') || fileName.endsWith('.xlsx') || fileName.endsWith('.xls')) {
    return 'invoice import';
  }
  return _methodFromProvenanceText(importBatch);
}

String formatAddedDate(DateTime added) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final utc = added.toUtc();
  return '${utc.day} ${months[utc.month - 1]} ${utc.year}';
}

/// "Added on [date] via [method]". No method is invented when source, the
/// source file, and the import batch are all empty.
String? provenanceAddedSentence({
  DateTime? added,
  String purchaseDate = '',
  String source = '',
  String sourceFile = '',
  String importBatch = '',
}) {
  final dateText = added != null ? formatAddedDate(added) : purchaseDate.trim();
  final method = provenanceMethodLabel(
    source,
    sourceFile: sourceFile,
    importBatch: importBatch,
  );
  if (dateText.isEmpty && method == null) return null;
  if (dateText.isEmpty) return 'Added via $method';
  if (method == null) return 'Added on $dateText';
  return 'Added on $dateText via $method';
}

/// True when the picture on screen is a catalog reference, not the owner's photo.
bool showsReferenceImageLabel({
  required bool hasUserPhoto,
  required String visibleUrl,
  required String referenceUrl,
}) {
  if (visibleUrl.isEmpty) return false;
  if (hasUserPhoto && visibleUrl != referenceUrl) return false;
  if (referenceUrl.isNotEmpty && visibleUrl == referenceUrl) return true;
  return !hasUserPhoto;
}

const String referenceImageLabel = 'Reference image, not your coin';

/// Tab strings passed to MyCollectionScreen._onTabChanged.
/// These match MyCollectionSegmentedControl, including "Non-Legal Tender".
const String kCollectionTabAll = 'All';
const String kCollectionTabCoins = 'Coins';
const String kCollectionTabCurrency = 'Currency';
const String kCollectionTabOther = 'Non-Legal Tender';

String _recordText(dynamic value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty || text == 'null' || text.toLowerCase() == 'none' || text == 'nan') {
    return '';
  }
  return text;
}

String _nameFromImportMetadata(String meta) {
  const keys = {
    'name', 'title', 'item name', 'item', 'description',
    'banknote name', 'note name', 'currency name', 'bill name',
  };
  for (final part in meta.split('|')) {
    final piece = part.trim();
    final split = piece.indexOf(':');
    if (split <= 0) continue;
    final key = piece.substring(0, split).trim().toLowerCase();
    if (!keys.contains(key)) continue;
    final value = piece.substring(split + 1).trim();
    if (value.isNotEmpty) return value;
  }
  return '';
}

/// Title for a banknote, including older docs that never received Description.
String currencyDisplayTitle(Map<String, dynamic> data) {
  for (final key in const ['Description', 'name', 'title', 'Original Description from source']) {
    final text = _recordText(data[key]);
    if (text.isNotEmpty && text != 'Banknote') return text;
  }
  final fromMeta = _nameFromImportMetadata(_recordText(data['import_source_metadata']));
  if (fromMeta.isNotEmpty) return fromMeta;
  final built = [
    _recordText(data['Year']),
    _recordText(data['Program/Series'] ?? data['Series/Issuer']),
    _recordText(data['Denomination']),
  ].where((part) => part.isNotEmpty).join(' ');
  if (built.isNotEmpty) return built;
  final notes = _recordText(data['Personal Notes']);
  if (notes.isNotEmpty) return notes;
  final description = _recordText(data['Description']);
  if (description.isNotEmpty) return description;
  return 'Banknote';
}

/// Search text for the Currency tab. Includes the fields a typed name can live in.
String currencySearchText(Map<String, dynamic> data) {
  return [
    currencyDisplayTitle(data),
    data['Description'],
    data['name'],
    data['title'],
    data['Personal Notes'],
    data['Denomination'],
    data['Year'],
    data['Program/Series'],
    data['Series/Issuer'],
    data['Condition'],
    data['import_source_metadata'],
    data['currency_type'],
  ].map(_recordText).join(' ').toLowerCase();
}

/// Sold items and transfers that are still pending stay where they are.
bool ownerMayDeleteRecord(Map<String, dynamic> data) {
  final status = (data['status'] ?? 'active').toString();
  final transfer = (data['transferStatus'] ?? 'none').toString();
  return status != 'sold' && transfer != 'pending';
}

/// Which owner subcollection a confirmed delete writes to.
/// A banknote is never sent at the coins collection.
String deleteCollectionFor(Map<String, dynamic> data) {
  final storage = (data['_storage'] ?? '').toString();
  if (storage == 'currency' || storage == 'coins' || storage == 'world_items') {
    return storage;
  }
  final type = (data['item_type'] ?? data['Item Type'] ?? '').toString().toLowerCase().trim();
  if (type == 'paper_currency') return 'currency';
  if (type == 'medal' || type == 'token' || type == 'bar' || type == 'exonumia' || type == 'other') {
    return 'world_items';
  }
  return 'coins';
}
