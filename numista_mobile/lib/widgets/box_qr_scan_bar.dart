import 'package:flutter/material.dart';

import '../models/inventory_container_model.dart';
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

  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  String? _lastQueriedRaw;
  BoxQrParsedScan? _parsed;
  InventoryContainer? _matchedContainer;
  bool _hasSearched = false;
  bool _includeValues = false; // Strictly OFF by default
  bool _creating = false;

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
        !identical(widget.containers, oldWidget.containers) &&
        _lastQueriedRaw != null) {
      // Refresh matched container reference after create/edit updates.
      _matchedContainer = BoxQrLabelService.resolveContainer(
        _lastQueriedRaw!,
        widget.containers,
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
        _matchedContainer = null;
        _parsed = null;
        _lastQueriedRaw = null;
      });
      return;
    }
    final parsed = BoxQrCodeParser.parse(raw);
    final hit = BoxQrLabelService.resolveContainer(raw, widget.containers);
    setState(() {
      _hasSearched = true;
      _lastQueriedRaw = raw;
      _parsed = parsed;
      _matchedContainer = hit;
      _includeValues = false; // Reset Values OFF per lookup
    });
  }

  void _clearAndFocus() {
    _ctrl.clear();
    setState(() {
      _hasSearched = false;
      _matchedContainer = null;
      _parsed = null;
      _lastQueriedRaw = null;
      _includeValues = false;
    });
    _focusNode.requestFocus();
  }

  Future<void> _handleCreateParsedLabel(int n) async {
    final cb = widget.onCreateNumberedLabel;
    if (cb == null || _creating) return;
    setState(() => _creating = true);
    try {
      final created = await cb(n);
      if (mounted && created != null) {
        setState(() {
          _matchedContainer = created;
          _hasSearched = true;
        });
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                  'Scan QR Label or Box Number',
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
              final narrow = constraints.maxWidth < 520;
              final field = TextField(
                key: const Key('box_qr_scan_input'),
                controller: _ctrl,
                focusNode: _focusNode,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 16, color: _ink),
                decoration: InputDecoration(
                  hintText:
                      'Scan QR link, Label 1 text, or box # (e.g. 34 or 75)',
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
              final btn = ElevatedButton(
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
                        btn,
                        if (_hasSearched)
                          OutlinedButton(
                            onPressed: _clearAndFocus,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(100, 48),
                            ),
                            child: const Text('Scan Next'),
                          ),
                      ],
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 10),
                  btn,
                  if (_hasSearched) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _clearAndFocus,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(104, 48),
                      ),
                      child: const Text('Scan Next'),
                    ),
                  ],
                ],
              );
            },
          ),
          if (_hasSearched) ...[
            const SizedBox(height: 12),
            if (_matchedContainer != null)
              _buildMatchedCard(_matchedContainer!)
            else
              _buildNotFoundCard(),
          ],
        ],
      ),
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
                labelNum != null
                    ? (roman.isNotEmpty
                        ? 'Label $labelNum ($roman) - ${c.name.isEmpty ? c.code : c.name}'
                        : 'Label $labelNum - ${c.name.isEmpty ? c.code : c.name}')
                    : '${c.code} - ${c.name}',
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
    final parsedNum = _parsed?.boxNumber;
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
            parsedNum != null
                ? 'Label #$parsedNum is not set up in your collection yet.'
                : 'No container matched "${_lastQueriedRaw ?? ""}" in your collection.',
            style: const TextStyle(fontSize: 15, color: _ink),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (parsedNum != null && widget.onCreateNumberedLabel != null)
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
