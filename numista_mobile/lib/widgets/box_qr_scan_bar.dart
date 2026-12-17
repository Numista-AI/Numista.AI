import 'package:flutter/material.dart';

import '../models/inventory_container_model.dart';
import '../services/box_qr_camera_scanner.dart';
import '../services/box_qr_label_service.dart';

class BoxQrScanBar extends StatefulWidget {
  final List<InventoryContainer> containers;
  final List<InventoryItemRecord> allItems;
  final String? initialScanCode;
  final VoidCallback? onClearInitialScanCode;
  final bool showRomanNumerals;
  final ValueChanged<InventoryContainer>? onEditContainer;
  final ValueChanged<InventoryContainer>? onLinkItemsToContainer;
  final ValueChanged<InventoryContainer>? onReprintLabel;
  final ValueChanged<InventoryContainer>? onOpenContainerFilter;
  final Future<InventoryContainer?> Function(int number)? onCreateNumberedLabel;

  const BoxQrScanBar({
    super.key,
    required this.containers,
    required this.allItems,
    this.initialScanCode,
    this.onClearInitialScanCode,
    this.showRomanNumerals = false,
    this.onEditContainer,
    this.onLinkItemsToContainer,
    this.onReprintLabel,
    this.onOpenContainerFilter,
    this.onCreateNumberedLabel,
  });

  @override
  State<BoxQrScanBar> createState() => _BoxQrScanBarState();
}

class _BoxQrScanBarState extends State<BoxQrScanBar> {
  static const Color _ink = Color(0xFF0F172A);
  static const Color _mutedInk = Color(0xFF334155);
  static const Color _primary = Color(0xFF0F4C81);
  static const Color _border = Color(0xFF94A3B8);
  static const Color _green = Color(0xFF065F46);
  static const Color _greenBg = Color(0xFFECFDF5);
  static const Color _red = Color(0xFF991B1B);
  static const Color _redBg = Color(0xFFFEF2F2);
  static const Color _infoBg = Color(0xFFEFF6FF);

  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  String? _lastQueriedRaw;
  BoxQrLookupResult? _lookupResult;
  bool _hasSearched = false;
  bool _includeValues = false; // Strictly OFF by default
  bool _creating = false;
  String? _cameraNotice;

  @override
  void initState() {
    super.initState();
    _consumeInitialScanCode();
  }

  @override
  void didUpdateWidget(BoxQrScanBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialScanCode != oldWidget.initialScanCode &&
        (widget.initialScanCode ?? '').trim().isNotEmpty) {
      _consumeInitialScanCode();
    } else if (_hasSearched &&
        (!identical(widget.containers, oldWidget.containers) ||
            !identical(widget.allItems, oldWidget.allItems)) &&
        _lastQueriedRaw != null) {
      _lookupResult = BoxQrLabelService.resolveScan(
        _lastQueriedRaw!,
        containers: widget.containers,
        items: widget.allItems,
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _consumeInitialScanCode() {
    final init = (widget.initialScanCode ?? '').trim();
    if (init.isEmpty) return;
    _ctrl.text = init;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _runLookup(init);
      widget.onClearInitialScanCode?.call();
    });
  }

  void _runLookup([String? overrideInput]) {
    final raw = (overrideInput ?? _ctrl.text).trim();
    if (raw.isEmpty) {
      setState(() {
        _hasSearched = false;
        _lookupResult = null;
        _lastQueriedRaw = null;
        _cameraNotice = null;
      });
      return;
    }
    final result = BoxQrLabelService.resolveScan(
      raw,
      containers: widget.containers,
      items: widget.allItems,
    );
    setState(() {
      _hasSearched = true;
      _lastQueriedRaw = raw;
      _lookupResult = result;
      _includeValues = false; // Reset Values OFF per lookup
      _cameraNotice = null;
    });
  }

  void _clearAndFocus() {
    _ctrl.clear();
    setState(() {
      _hasSearched = false;
      _lookupResult = null;
      _lastQueriedRaw = null;
      _includeValues = false;
      _cameraNotice = null;
    });
    _focusNode.requestFocus();
  }

  Future<void> _handleCameraScan() async {
    final outcome = await BoxQrCameraScanner.scanOnce(context);
    if (!mounted) return;
    final code = (outcome.code ?? '').trim();
    if (code.isNotEmpty) {
      _ctrl.text = code;
      _runLookup(code);
      return;
    }
    if (outcome.unsupported || outcome.message.isNotEmpty) {
      setState(() => _cameraNotice = outcome.message);
      _focusNode.requestFocus();
    }
  }

  Future<void> _handleCreateParsedLabel(int n) async {
    final cb = widget.onCreateNumberedLabel;
    if (cb == null || _creating) return;
    setState(() => _creating = true);
    try {
      final created = await cb(n);
      if (mounted && created != null) {
        setState(() {
          _lookupResult = BoxQrLookupResult(
            parsed: _lookupResult?.parsed ?? BoxQrCodeParser.parse('$n'),
            container: created,
          );
          _hasSearched = true;
        });
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  static String _formatMintDisplay(InventoryItemRecord item) {
    final rawMint = (item.data['Mint Mark'] ?? '').toString().trim();
    if (rawMint.isNotEmpty) return rawMint;
    if (item.collection == 'coins') {
      final yr = int.tryParse((item.data['Year'] ?? '').toString().trim());
      if (yr != null && yr < 1980) {
        return 'NMM (P)';
      }
      return 'NMM';
    }
    return '';
  }

  static String _pickPhotoUrl(Map<String, dynamic> data, List<String> keys) {
    for (final k in keys) {
      final v = (data[k] ?? '').toString().trim();
      if (v.startsWith('http://') || v.startsWith('https://')) {
        return v;
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final matchedItem = _lookupResult?.item;
    final matchedContainer = _lookupResult?.container;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.qr_code_scanner_rounded, color: _primary, size: 22),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Scan Label',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 560;
              final field = TextField(
                key: const Key('box_qr_scan_input'),
                controller: _ctrl,
                focusNode: _focusNode,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 16, color: _ink),
                decoration: InputDecoration(
                  hintText:
                      'Scan QR link (ajscollections.ai/i/71-01), Label 69-01, Box 70, or 75',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onSubmitted: (_) => _runLookup(),
              );
              final submitBtn = ElevatedButton(
                key: const Key('box_qr_scan_submit'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(110, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: () => _runLookup(),
                child: const Text(
                  'Look Up',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              );
              final cameraBtn = OutlinedButton.icon(
                key: const Key('box_qr_camera_scan_btn'),
                onPressed: _handleCameraScan,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(136, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text(
                  'Scan with Camera',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              );
              final nextBtn = OutlinedButton(
                onPressed: _clearAndFocus,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(100, 48),
                ),
                child: const Text('Scan Next'),
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field,
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        submitBtn,
                        cameraBtn,
                        if (_hasSearched) nextBtn,
                      ],
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 10),
                  submitBtn,
                  const SizedBox(width: 8),
                  cameraBtn,
                  if (_hasSearched) ...[
                    const SizedBox(width: 8),
                    nextBtn,
                  ],
                ],
              );
            },
          ),
          if (_cameraNotice != null && _cameraNotice!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('box_qr_camera_notice'),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _infoBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _primary),
              ),
              child: Text(
                _cameraNotice!,
                style: const TextStyle(fontSize: 14, color: _ink),
              ),
            ),
          ],
          if (_hasSearched) ...[
            const SizedBox(height: 12),
            if (matchedItem != null)
              _buildMatchedItemCard(matchedItem, _lookupResult?.parentContainer)
            else if (matchedContainer != null)
              _buildMatchedCard(matchedContainer)
            else
              _buildNotFoundCard(),
          ],
        ],
      ),
    );
  }

  Widget _buildMatchedItemCard(
    InventoryItemRecord item,
    InventoryContainer? parentBox,
  ) {
    final parsed = _lookupResult?.parsed;
    final lblId = (item.labelId ?? parsed?.labelId ?? '').trim();
    final boxNum = item.boxNumber ?? parentBox?.boxNumber ?? parsed?.boxNumber;
    final mintDisplay = _formatMintDisplay(item);
    final cert = (item.data['Cert #'] ?? item.data['Certification #'] ?? '')
        .toString()
        .trim();
    final condition = (item.data['Condition'] ?? '').toString().trim();
    final notes = (item.data['Personal Notes'] ?? '').toString().trim();
    final printDate = (item.labelPrintedAt ?? parsed?.printedDate ?? '').trim();
    final obvUrl = _pickPhotoUrl(item.data, const [
      'obverse_image_url',
      'Obverse Image URL',
      'obverseImageUrl',
      'image_url',
    ]);
    final revUrl = _pickPhotoUrl(item.data, const [
      'reverse_image_url',
      'Reverse Image URL',
      'reverseImageUrl',
    ]);

    final qty = item.inventoriedQty > 0 ? item.inventoriedQty : item.quantity;
    final unitVal =
        _includeValues ? BoxQrLabelService.readOwnerUnitValue(item.data) : 0.0;
    final totalVal = unitVal * qty;

    return Container(
      key: Key('box_qr_item_match_${item.id}'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _greenBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _green, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                lblId.isNotEmpty
                    ? 'Label $lblId - ${item.title}'
                    : item.title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              FilterChip(
                key: const Key('box_qr_values_toggle'),
                label: Text(
                  _includeValues ? 'Values: ON' : 'Values: OFF',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                selected: _includeValues,
                onSelected: (v) => setState(() => _includeValues = v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Qty: $qty'
            '${mintDisplay.isNotEmpty ? " · Mint: $mintDisplay" : ""}'
            '${condition.isNotEmpty ? " · Grade/Cond: $condition" : ""}'
            '${cert.isNotEmpty ? " · Cert #$cert" : ""}',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Location: ${item.storageLocation.isEmpty ? (parentBox?.storageLocation.isNotEmpty == true ? parentBox!.storageLocation : "Unassigned") : item.storageLocation}'
            '${boxNum != null ? " | Box #$boxNum" : ""}'
            '${parentBox != null && parentBox.name.isNotEmpty ? " (${parentBox.name})" : ""}',
            style: const TextStyle(fontSize: 15, color: _mutedInk),
          ),
          if (printDate.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Label Printed: $printDate',
              style: const TextStyle(fontSize: 14, color: _mutedInk),
            ),
          ],
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Notes: $notes',
              style: const TextStyle(fontSize: 15, color: _ink),
            ),
          ],
          if (_includeValues) ...[
            const SizedBox(height: 4),
            Text(
              totalVal > 0
                  ? 'Owner Estimated Value: \$${totalVal.toStringAsFixed(2)}'
                  : 'Owner Estimated Value: Not entered',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _primary,
              ),
            ),
          ],
          if (obvUrl.isNotEmpty || revUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (obvUrl.isNotEmpty) _photoThumb('Obverse', obvUrl),
                if (revUrl.isNotEmpty) _photoThumb('Reverse', revUrl),
              ],
            ),
          ],
          if (parentBox != null && widget.onOpenContainerFilter != null) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('box_qr_open_parent_box_btn'),
              onPressed: () => widget.onOpenContainerFilter!(parentBox),
              style: OutlinedButton.styleFrom(minimumSize: const Size(120, 46)),
              child: Text(
                boxNum != null ? 'Open Box #$boxNum' : 'Open Box',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _photoThumb(String label, String url) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            url,
            width: 92,
            height: 92,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              width: 92,
              height: 92,
              color: Colors.white,
              alignment: Alignment.center,
              child: const Text('No photo', style: TextStyle(fontSize: 12)),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 13, color: _mutedInk)),
      ],
    );
  }

  Widget _buildMatchedCard(InventoryContainer c) {
    final summary = BoxQrLabelService.summarizeContainerContents(
      c,
      widget.allItems,
      allContainers: widget.containers,
      includeValues: _includeValues,
    );
    final labelNum = c.boxNumber;
    final roman = (widget.showRomanNumerals && labelNum != null)
        ? BoxQrLabelService.toRoman(labelNum)
        : '';
    final parentRoman =
        (widget.showRomanNumerals && summary.parentContainer?.boxNumber != null)
            ? BoxQrLabelService.toRoman(summary.parentContainer!.boxNumber!)
            : '';
    final printDate =
        (c.labelPrintedAt.isNotEmpty
                ? c.labelPrintedAt
                : (_lookupResult?.parsed.printedDate ?? ''))
            .trim();

    final trimmedName = c.name.trim();
    final defaultLabelName = labelNum != null ? 'label $labelNum' : '';
    final hasDistinctName = trimmedName.isNotEmpty &&
        trimmedName.toLowerCase() != defaultLabelName &&
        trimmedName.toLowerCase() != c.code.trim().toLowerCase();
    final baseLabelTitle = labelNum != null
        ? (roman.isNotEmpty ? 'Label $labelNum ($roman)' : 'Label $labelNum')
        : c.code;
    final cardTitle = hasDistinctName
        ? '$baseLabelTitle - $trimmedName'
        : baseLabelTitle;

    return Container(
      key: Key('box_qr_match_${c.id}'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _greenBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _green, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                cardTitle,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              FilterChip(
                key: const Key('box_qr_values_toggle'),
                label: Text(
                  _includeValues ? 'Values: ON' : 'Values: OFF',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                selected: _includeValues,
                onSelected: (v) => setState(() => _includeValues = v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Contents: ${summary.totalPieces} pieces (${summary.coinsCount} coins, ${summary.notesCount} notes, ${summary.worldOtherCount} other) across ${summary.items.length} line(s)',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Location: ${c.storageLocation.isEmpty ? "Unassigned" : c.storageLocation}'
            '${summary.parentContainer != null ? " | Parent: ${summary.parentContainer!.name.isEmpty ? summary.parentContainer!.code : summary.parentContainer!.name}${parentRoman.isNotEmpty ? " (MB-$parentRoman)" : ""}" : ""}',
            style: const TextStyle(fontSize: 15, color: _mutedInk),
          ),
          if (printDate.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Label Printed: $printDate',
              style: const TextStyle(fontSize: 14, color: _mutedInk),
            ),
          ],
          if (c.notes.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Notes: ${c.notes.trim()}',
              style: const TextStyle(fontSize: 15, color: _ink),
            ),
          ],
          if (_includeValues) ...[
            const SizedBox(height: 4),
            Text(
              'Owner Estimated Value: \$${summary.ownerTotalValue.toStringAsFixed(2)} (${summary.valuedItemCount} valued item(s))',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _primary,
              ),
            ),
          ],
          if (summary.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 6),
            for (final item in summary.items.take(6)) ...[
              Builder(
                builder: (_) {
                  final qty = item.inventoriedQty > 0
                      ? item.inventoriedQty
                      : item.quantity;
                  final val = _includeValues
                      ? BoxQrLabelService.readOwnerUnitValue(item.data)
                      : 0.0;
                  final valSuffix = (_includeValues && val > 0)
                      ? ' (\$${(val * qty).toStringAsFixed(2)})'
                      : '';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      '- ${item.title} x$qty$valSuffix',
                      style: const TextStyle(fontSize: 14, color: _ink),
                    ),
                  );
                },
              ),
            ],
            if (summary.items.length > 6)
              Text(
                '+ ${summary.items.length - 6} more item(s) inside this container',
                style: const TextStyle(fontSize: 14, color: _mutedInk),
              ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onEditContainer != null)
                ElevatedButton(
                  key: const Key('box_qr_edit_btn'),
                  onPressed: () => widget.onEditContainer!(c),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(120, 46),
                  ),
                  child: const Text('Edit Details & Notes'),
                ),
              if (widget.onLinkItemsToContainer != null)
                OutlinedButton(
                  key: const Key('box_qr_link_items_btn'),
                  onPressed: () => widget.onLinkItemsToContainer!(c),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(120, 46),
                  ),
                  child: const Text('Link Collection Items'),
                ),
              if (widget.onReprintLabel != null)
                OutlinedButton(
                  key: const Key('box_qr_reprint_btn'),
                  onPressed: () => widget.onReprintLabel!(c),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(120, 46),
                  ),
                  child: const Text('Reprint QR Label'),
                ),
              if (widget.onOpenContainerFilter != null)
                OutlinedButton(
                  onPressed: () => widget.onOpenContainerFilter!(c),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(110, 46),
                  ),
                  child: const Text('Open Box'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNotFoundCard() {
    final parsed = _lookupResult?.parsed;
    final parsedNum = parsed?.boxNumber;
    final parsedLabelId = (parsed?.labelId ?? '').trim();
    final isItem = parsed?.isItemTarget == true;

    return Container(
      key: const Key('box_qr_not_found'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _redBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _red, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Not found in your collection',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: _red,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            isItem && parsedLabelId.isNotEmpty
                ? 'Item label $parsedLabelId is not in your collection yet.'
                : (parsedNum != null
                    ? 'Label $parsedNum is not set up in your collection yet.'
                    : 'No item or box matched "${_lastQueriedRaw ?? ""}" in your collection.'),
            style: const TextStyle(fontSize: 15, color: _ink),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isItem && parsedNum != null && widget.onCreateNumberedLabel != null)
                ElevatedButton(
                  key: Key('box_qr_create_label_$parsedNum'),
                  onPressed: _creating
                      ? null
                      : () => _handleCreateParsedLabel(parsedNum),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(140, 46),
                  ),
                  child: Text(_creating ? 'Creating...' : 'Create Label $parsedNum'),
                ),
              OutlinedButton(
                onPressed: _clearAndFocus,
                style: OutlinedButton.styleFrom(minimumSize: const Size(110, 46)),
                child: const Text('Scan Next'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
