import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/inventory_container_model.dart';
import '../services/box_qr_label_pdf_service.dart';
import '../services/box_qr_label_service.dart';
import '../services/physical_inventory_service.dart';

class BoxQrLabelPrintDialog extends StatefulWidget {
  final PhysicalInventoryService service;
  final List<InventoryContainer> existingContainers;
  final InventoryContainer? initialSingleContainer;
  final int defaultStartNumber;
  final ValueChanged<List<InventoryContainer>>? onContainersUpdated;
  final Future<void> Function(Uint8List bytes, String filename)? onPrintPdfForTest;

  const BoxQrLabelPrintDialog({
    super.key,
    required this.service,
    required this.existingContainers,
    this.initialSingleContainer,
    this.defaultStartNumber = 1,
    this.onContainersUpdated,
    this.onPrintPdfForTest,
  });

  @override
  State<BoxQrLabelPrintDialog> createState() => _BoxQrLabelPrintDialogState();
}

class _BoxQrLabelPrintDialogState extends State<BoxQrLabelPrintDialog> {
  static const Color _primary = Color(0xFF0F4C81);

  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;
  late List<InventoryContainer> _knownContainers;
  bool _isRange = false;
  bool _showRoman = false; // OFF by default per spec
  bool _busy = false;
  String? _error;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    final initNum = widget.initialSingleContainer?.boxNumber ?? widget.defaultStartNumber;
    _startCtrl = TextEditingController(text: '$initNum');
    _endCtrl = TextEditingController(text: '$initNum');
    _knownContainers = List<InventoryContainer>.from(widget.existingContainers);
    _isRange = false;
    _loadPrefs();
  }

  @override
  void didUpdateWidget(covariant BoxQrLabelPrintDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.existingContainers, widget.existingContainers)) {
      final merged = List<InventoryContainer>.from(_knownContainers);
      for (final incoming in widget.existingContainers) {
        final idx = merged.indexWhere(
          (e) =>
              e.id == incoming.id ||
              (incoming.boxNumber != null && e.boxNumber == incoming.boxNumber),
        );
        if (idx >= 0) {
          merged[idx] = incoming;
        } else {
          merged.add(incoming);
        }
      }
      _knownContainers = merged;
    }
  }

  Future<void> _loadPrefs() async {
    final roman = await BoxQrLabelService.getShowRomanNumerals();
    if (mounted) setState(() => _showRoman = roman);
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  int? _parseStart() => int.tryParse(_startCtrl.text.trim());
  int? _parseEnd() => _isRange ? int.tryParse(_endCtrl.text.trim()) : _parseStart();

  Future<void> _printLabels() async {
    final start = _parseStart();
    final end = _parseEnd();
    if (start == null || end == null || start < 1 || end < start || end > 99999) {
      setState(() => _error = 'Enter valid label numbers (1 to 99999).');
      return;
    }
    if ((end - start + 1) > 500) {
      setState(() => _error = 'Maximum 500 labels per batch.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _statusMsg = null;
    });

    try {
      final batch = await widget.service.createOrFetchNumberedLabels(
        startNumber: start,
        endNumber: end,
        existingContainers: _knownContainers,
      );

      final updatedList = List<InventoryContainer>.from(_knownContainers);
      for (final c in batch.containers) {
        final idx = updatedList.indexWhere(
          (e) =>
              e.id == c.id ||
              (c.boxNumber != null && e.boxNumber == c.boxNumber),
        );
        if (idx >= 0) {
          updatedList[idx] = c;
        } else {
          updatedList.add(c);
        }
      }
      _knownContainers = updatedList;
      widget.onContainersUpdated?.call(updatedList);

      final pdfBytes = await BoxQrLabelPdfService.buildTwoUpPdfFromContainers(
        batch.containers,
        showRoman: _showRoman,
      );

      final filename = start == end
          ? 'box_qr_label_$start.pdf'
          : 'box_qr_labels_${start}_to_$end.pdf';
      if (widget.onPrintPdfForTest != null) {
        await widget.onPrintPdfForTest!(pdfBytes, filename);
      } else {
        await BoxQrLabelPdfService.printPdf(
          bytes: pdfBytes,
          filename: filename,
        );
      }

      if (mounted) {
        setState(() {
          _statusMsg =
              'Ready: ${batch.containers.length} label(s) (${batch.createdNumbers.length} new, ${batch.reusedNumbers.length} reprinted with same QR).';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Print failed: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final start = _parseStart();
    final end = _parseEnd();
    final romanPreview =
        (start != null && _showRoman) ? BoxQrLabelService.toRoman(start) : '';

    return AlertDialog(
      title: const Text(
        'Print 2.25 x 1.25 QR Labels',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Two labels per 2.25 x 1.25 in sticker (odd on left, even on right with cut line). Existing labels reprint with the exact same QR code.',
                style: TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('qr_mode_single'),
                    label: const Text('Single Label'),
                    selected: !_isRange,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                              _isRange = false;
                              _error = null;
                            }),
                  ),
                  ChoiceChip(
                    key: const Key('qr_mode_range'),
                    label: const Text('Number Range'),
                    selected: _isRange,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                              _isRange = true;
                              final s = _parseStart() ?? 1;
                              if ((_parseEnd() ?? 0) < s) {
                                _endCtrl.text = '${s + 9}';
                              }
                              _error = null;
                            }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (ctx) {
                  final stack = MediaQuery.sizeOf(ctx).width < 520 || !_isRange;
                  final startField = TextField(
                    key: const Key('qr_start_number_field'),
                    controller: _startCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: _isRange ? 'Start Number' : 'Label Number',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  );
                  final endField = TextField(
                    key: const Key('qr_end_number_field'),
                    controller: _endCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'End Number',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  );
                  if (!_isRange) return startField;
                  if (stack) {
                    return Column(
                      children: [
                        startField,
                        const SizedBox(height: 10),
                        endField,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: startField),
                      const SizedBox(width: 10),
                      Expanded(child: endField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                key: const Key('qr_show_roman_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Show Roman numeral (10 pt second line)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  romanPreview.isNotEmpty
                      ? 'Preview: $start ($romanPreview) - outside QR'
                      : 'Off by default (supports 1 to 3999)',
                  style: const TextStyle(fontSize: 13),
                ),
                value: _showRoman,
                onChanged: _busy
                    ? null
                    : (v) async {
                        setState(() => _showRoman = v);
                        await BoxQrLabelService.setShowRomanNumerals(v);
                      },
              ),
              if (start != null && end != null && end >= start)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Pages to print: ${BoxQrLabelPdfService.pairTwoUp([
                      for (var n = start; n <= end; n++)
                        BoxQrLabelSpec(number: n, scanCode: 'PREVIEW'),
                    ]).length} physical sticker(s)',
                    style: const TextStyle(fontSize: 14, color: _primary),
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF991B1B),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (_statusMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMsg!,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF065F46),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        ElevatedButton(
          key: const Key('qr_print_submit_btn'),
          style: ElevatedButton.styleFrom(
            backgroundColor: _primary,
            foregroundColor: Colors.white,
          ),
          onPressed: _busy ? null : _printLabels,
          child: Text(_busy ? 'Preparing PDF...' : 'Print 2.25x1.25 PDF'),
        ),
      ],
    );
  }
}
