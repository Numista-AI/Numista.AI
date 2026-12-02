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
