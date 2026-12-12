import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/lot_card_pdf_generator.dart';

class LotLabelPrintDialog extends StatefulWidget {
  final LotLabelFormat? initialFormat;

  const LotLabelPrintDialog({super.key, this.initialFormat});

  static Future<void> show(
    BuildContext context, {
    LotLabelFormat? initialFormat,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => LotLabelPrintDialog(initialFormat: initialFormat),
    );
  }

  @override
  State<LotLabelPrintDialog> createState() => _LotLabelPrintDialogState();
}

class _LotLabelPrintDialogState extends State<LotLabelPrintDialog> {
  static const String _prefFormat = 'sd_lot_last_format';
  static const String _prefPrefix = 'sd_lot_last_prefix';
  static const String _prefLastEnd = 'sd_lot_last_printed_end';
  static const String _prefTested125x225 = 'sd_lot_tested_thermal125x225';
  static const String _prefTested4x6 = 'sd_lot_tested_thermal4x6';

  static const Color _kInk = Color(0xFF0F172A);
  static const Color _kMuted = Color(0xFF334155);
  static const Color _kBorder = Color(0xFFCBD5E1);
  static const Color _kSurface = Color(0xFFF8FAFC);

  late final TextEditingController _prefixCtrl;
  late final TextEditingController _mmYyCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;

  LotLabelFormat _format = LotLabelFormat.thermal125x225;
  bool _includeQr = true;
  bool _showBrandMark = true;
  bool _rotate90 = false;
  bool _includeCheatSheet = true;

  bool _tested125x225 = false;
  bool _tested4x6 = false;
  int _lastPrintedEnd = 0;

  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat ?? LotLabelFormat.thermal125x225;
    final defaultIsThermal = _format != LotLabelFormat.letter85x11;
    _includeQr = defaultIsThermal;
    _showBrandMark = defaultIsThermal;

    final now = DateTime.now();
    final defaultMmYy =
        '${now.month.toString().padLeft(2, '0')}/${(now.year % 100).toString().padLeft(2, '0')}';

    _prefixCtrl = TextEditingController(text: defaultIsThermal ? 'AJ' : '');
    _mmYyCtrl = TextEditingController(text: defaultMmYy);
    _startCtrl = TextEditingController(text: '1');
    _endCtrl = TextEditingController(text: '50');

    _loadPrefs();
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _mmYyCtrl.dispose();
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final savedFormatName = prefs.getString(_prefFormat);
      final savedPrefix = prefs.getString(_prefPrefix);
      final savedLastEnd = prefs.getInt(_prefLastEnd) ?? 0;
      final tested125 = prefs.getBool(_prefTested125x225) ?? false;
      final tested4x6 = prefs.getBool(_prefTested4x6) ?? false;

      LotLabelFormat nextFormat = _format;
      if (widget.initialFormat == null && savedFormatName != null) {
        for (final f in LotLabelFormat.values) {
          if (f.name == savedFormatName) {
            nextFormat = f;
            break;
          }
        }
      }

      setState(() {
        _format = nextFormat;
        final isThermal = nextFormat != LotLabelFormat.letter85x11;
        _includeQr = isThermal;
        _showBrandMark = isThermal;
        if (savedPrefix != null) {
          _prefixCtrl.text = savedPrefix;
        } else {
          _prefixCtrl.text = isThermal ? 'AJ' : '';
        }
        _lastPrintedEnd = savedLastEnd;
        _tested125x225 = tested125;
        _tested4x6 = tested4x6;
      });
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable
    }
  }

  Future<void> _saveSelectionPrefs({
    int? printedEnd,
    bool? markTestedForCurrent,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefFormat, _format.name);
      await prefs.setString(
        _prefPrefix,
        _prefixCtrl.text.trim().toUpperCase(),
      );
      if (printedEnd != null && printedEnd > 0) {
        await prefs.setInt(_prefLastEnd, printedEnd);
        if (mounted) setState(() => _lastPrintedEnd = printedEnd);
      }
      if (markTestedForCurrent != null) {
        if (_format == LotLabelFormat.thermal125x225) {
          await prefs.setBool(_prefTested125x225, markTestedForCurrent);
        } else if (_format == LotLabelFormat.thermal4x6) {
          await prefs.setBool(_prefTested4x6, markTestedForCurrent);
        }
      }
    } catch (_) {
      // Best-effort local preference persistence
    }
  }

  bool get _isThermal => _format != LotLabelFormat.letter85x11;

  bool get _isCurrentFormatTested {
    switch (_format) {
      case LotLabelFormat.thermal125x225:
        return _tested125x225;
      case LotLabelFormat.thermal4x6:
        return _tested4x6;
      case LotLabelFormat.letter85x11:
        return true;
    }
  }

  void _setCurrentFormatTested(bool value) {
    setState(() {
      if (_format == LotLabelFormat.thermal125x225) {
        _tested125x225 = value;
      } else if (_format == LotLabelFormat.thermal4x6) {
        _tested4x6 = value;
      }
    });
    _saveSelectionPrefs(markTestedForCurrent: value);
  }

  void _onSelectFormat(LotLabelFormat next) {
    if (next == _format) return;
    final wasThermal = _format != LotLabelFormat.letter85x11;
    final nowThermal = next != LotLabelFormat.letter85x11;
    setState(() {
      _format = next;
      _statusMessage = null;
      _statusIsError = false;
      if (wasThermal != nowThermal) {
        _includeQr = nowThermal;
        _showBrandMark = nowThermal;
        if (nowThermal && _prefixCtrl.text.trim().isEmpty) {
          _prefixCtrl.text = 'AJ';
        } else if (!nowThermal && _prefixCtrl.text.trim() == 'AJ') {
          _prefixCtrl.text = '';
        }
      }
    });
    _saveSelectionPrefs();
  }

  void _applyRange(int start, int end) {
    setState(() {
      _startCtrl.text = '$start';
      _endCtrl.text = '$end';
      _statusMessage = null;
      _statusIsError = false;
    });
  }

  void _applyNextBatch() {
    final baseEnd = _lastPrintedEnd > 0
        ? _lastPrintedEnd
        : (int.tryParse(_endCtrl.text.trim()) ?? 0);
    final nextStart = baseEnd >= LotLabelOptions.maxLotNumber
        ? 1
        : (baseEnd + 1);
    final nextEnd = math.min(LotLabelOptions.maxLotNumber, nextStart + 99);
    _applyRange(nextStart, nextEnd);
  }

  int? get _parsedStart => int.tryParse(_startCtrl.text.trim());
  int? get _parsedEnd => int.tryParse(_endCtrl.text.trim());

  String? get _validationError {
    if (_isThermal) {
      final prefixErr = LotLabelOptions.validatePrefix(_prefixCtrl.text);
      if (prefixErr != null) return prefixErr;
    }
    final mmYy = _mmYyCtrl.text.trim();
    if (_isThermal && !RegExp(r'^(0[1-9]|1[0-2])/\d{2}$').hasMatch(mmYy)) {
      return 'Date stamp must be MM/YY (for example, 12/26).';
    }
    final start = _parsedStart;
    final end = _parsedEnd;
    if (start == null ||
        start < LotLabelOptions.minLotNumber ||
        start > LotLabelOptions.maxLotNumber) {
      return 'Start # must be between 1 and ${LotLabelOptions.maxLotNumber}.';
    }
    if (end == null ||
        end < LotLabelOptions.minLotNumber ||
        end > LotLabelOptions.maxLotNumber) {
      return 'End # must be between 1 and ${LotLabelOptions.maxLotNumber}.';
    }
    if (end < start) {
      return 'End # must be greater than or equal to Start #.';
    }
    final count = (end - start) + 1;
    if (count > LotLabelOptions.maxLabelsPerBatch) {
      return 'Maximum ${LotLabelOptions.maxLabelsPerBatch} labels per PDF (requested $count). Print in batches.';
    }
    return null;
  }

  LotLabelOptions _buildOptions({bool singleTestOnly = false}) {
    final start = _parsedStart ?? 1;
    final end = singleTestOnly ? start : (_parsedEnd ?? 50);
    return LotLabelOptions(
      format: _format,
      prefix: _isThermal ? _prefixCtrl.text.trim().toUpperCase() : '',
      startNumber: start,
      endNumber: end,
      includeQr: _includeQr,
      showBrandMark: _showBrandMark,
      rotateAmbiguousNumbers: true,
      includeCheatSheet: _includeCheatSheet,
      rotate90ForNarrowRoll: _rotate90,
      mmYy: _mmYyCtrl.text.trim(),
    );
  }

  String _outputSummaryText() {
    final start = _parsedStart ?? 1;
    final end = _parsedEnd ?? start;
    final count = (end >= start) ? (end - start + 1) : 0;
    final prefix = _isThermal
        ? (_prefixCtrl.text.trim().toUpperCase())
        : '';
    final lastStr =
        _lastPrintedEnd > 0 ? 'Last printed: $prefix$_lastPrintedEnd | ' : '';
    switch (_format) {
      case LotLabelFormat.thermal125x225:
        final dims = _rotate90 ? '1.25" x 2.25" rotated' : '2.25" x 1.25"';
        return '${lastStr}Output: $count thermal labels ($count pages, $dims)';
      case LotLabelFormat.thermal4x6:
        final pages = count <= 0 ? 0 : ((count + 3) ~/ 4);
        return '${lastStr}Output: $count cards on $pages sheet(s) (4" x 6")';
      case LotLabelFormat.letter85x11:
        final cardPages = count <= 0 ? 0 : ((count + 5) ~/ 6);
        final pages = cardPages + (_includeCheatSheet ? 1 : 0);
        return '${lastStr}Output: $count cards on $pages Letter page(s) (8.5" x 11")';
    }
  }

  Future<void> _handlePrintTestLabel() async {
    final err = _validationError;
    if (err != null) {
      setState(() {
        _statusMessage = err;
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = 'Preparing 1 test sticker...';
      _statusIsError = false;
    });
    try {
      final opts = _buildOptions(singleTestOnly: true);
      final bytes = await LotCardPdfGenerator.buildForOptions(opts);
      final format = LotCardPdfGenerator.pageFormatFor(
        _format,
        rotate90ForNarrowRoll: _rotate90,
      );
      final code = opts.formatLotCode(opts.startNumber);
      await LotCardPdfGenerator.printWithExactFormat(
        bytes: bytes,
        format: format,
        jobName: 'Test_Lot_Label_$code',
      );
      await _saveSelectionPrefs(markTestedForCurrent: true);
      if (!mounted) return;
      setState(() {
        if (_format == LotLabelFormat.thermal125x225) {
          _tested125x225 = true;
        } else if (_format == LotLabelFormat.thermal4x6) {
          _tested4x6 = true;
        }
        _statusMessage =
            'Test label ($code) sent. Check alignment, then click 2. Print All.';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not print test label: $e';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handlePrintAll() async {
    final err = _validationError;
    if (err != null) {
      setState(() {
        _statusMessage = err;
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = 'Preparing labels for printing...';
      _statusIsError = false;
    });
    try {
      final opts = _buildOptions();
      final bytes = await LotCardPdfGenerator.buildForOptions(opts);
      final format = LotCardPdfGenerator.pageFormatFor(
        _format,
        rotate90ForNarrowRoll: _rotate90,
      );
      final startCode = opts.formatLotCode(opts.startNumber);
      final endCode = opts.formatLotCode(opts.endNumber);
      await LotCardPdfGenerator.printWithExactFormat(
        bytes: bytes,
        format: format,
        jobName: 'Lot_Labels_${startCode}_to_$endCode',
      );
      await _saveSelectionPrefs(printedEnd: opts.endNumber);
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Sent $startCode-$endCode to printer.';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Print failed: $e';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleDownloadPdf() async {
    final err = _validationError;
    if (err != null) {
      setState(() {
        _statusMessage = err;
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = 'Building PDF file...';
      _statusIsError = false;
    });
    try {
      final opts = _buildOptions();
      final bytes = await LotCardPdfGenerator.buildForOptions(opts);
      final startCode = opts.formatLotCode(opts.startNumber);
      final endCode = opts.formatLotCode(opts.endNumber);
      final filename = 'lot_labels_${_format.name}_${startCode}_$endCode.pdf';
      await LotCardPdfGenerator.downloadPdf(bytes: bytes, filename: filename);
      await _saveSelectionPrefs(printedEnd: opts.endNumber);
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Downloaded $filename.';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Download failed: $e';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildFormatCard({
    required LotLabelFormat value,
    required Key key,
    required String title,
    required String subtitle,
  }) {
    final selected = _format == value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        key: key,
        onTap: _busy ? null : () => _onSelectFormat(value),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFEFF6FF) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? const Color(0xFF1D4ED8) : _kBorder,
              width: selected ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected ? const Color(0xFF1D4ED8) : _kMuted,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _kInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 15, color: _kMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final validationError = _validationError;
    final startVal = _parsedStart ?? 1;
    final endVal = _parsedEnd ?? startVal;
    final labelCount = (validationError == null && endVal >= startVal)
        ? (endVal - startVal + 1)
        : 0;
    final canPrintAll =
        !_busy && validationError == null && _isCurrentFormatTested;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Print Lot Labels & Cards',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: _kInk,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('lot_label_close_btn'),
                    tooltip: 'Close',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 26),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Choose your label size, lot numbers, and print 1 test label before printing a full roll.',
                style: TextStyle(fontSize: 18, color: _kMuted),
              ),
              const SizedBox(height: 14),
              _buildFormatCard(
                value: LotLabelFormat.thermal125x225,
                key: const Key('lot_label_format_thermal125x225'),
                title: '1.25" x 2.25" Thermal Roll (Jadens C10)',
                subtitle: '1 sticker per label · Large code + QR + MM/YY',
              ),
              _buildFormatCard(
                value: LotLabelFormat.thermal4x6,
                key: const Key('lot_label_format_thermal4x6'),
                title: '4" x 6" Thermal Sheet (4 Cards / Label)',
                subtitle: '4 cut-out bag cards per 4" x 6" label with QR',
              ),
              _buildFormatCard(
                value: LotLabelFormat.letter85x11,
                key: const Key('lot_label_format_letter85x11'),
                title: '8.5" x 11" Regular Paper',
                subtitle: 'Standard 6 cards per page + Page 1 Photo Guide',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (_isThermal) ...[
                    SizedBox(
                      width: 150,
                      child: TextField(
                        key: const Key('lot_label_prefix_field'),
                        controller: _prefixCtrl,
                        enabled: !_busy,
                        textCapitalization: TextCapitalization.characters,
                        style: const TextStyle(fontSize: 18, color: _kInk),
                        decoration: const InputDecoration(
                          labelText: 'Prefix (optional)',
                          hintText: 'AJ',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    SizedBox(
                      width: 150,
                      child: TextField(
                        key: const Key('lot_label_mmyy_field'),
                        controller: _mmYyCtrl,
                        enabled: !_busy,
                        style: const TextStyle(fontSize: 18, color: _kInk),
                        decoration: const InputDecoration(
                          labelText: 'Month / Year',
                          hintText: '12/26',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                  SizedBox(
                    width: 120,
                    child: TextField(
                      key: const Key('lot_label_start_field'),
                      controller: _startCtrl,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 18, color: _kInk),
                      decoration: const InputDecoration(
                        labelText: 'Start #',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: TextField(
                      key: const Key('lot_label_end_field'),
                      controller: _endCtrl,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 18, color: _kInk),
                      decoration: const InputDecoration(
                        labelText: 'End #',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in const <(String, int, int)>[
                    ('1-50', 1, 50),
                    ('1-100', 1, 100),
                    ('1-200', 1, 200),
                    ('201-400', 201, 400),
                    ('1-1000', 1, 1000),
                  ])
                    ChoiceChip(
                      key: Key('lot_label_preset_${preset.$1}'),
                      selected: _parsedStart == preset.$2 &&
                          _parsedEnd == preset.$3,
                      showCheckmark: true,
                      label: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          preset.$1,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      onSelected: _busy
                          ? null
                          : (_) => _applyRange(preset.$2, preset.$3),
                    ),
                  ActionChip(
                    key: const Key('lot_label_preset_next_batch'),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'Next Batch',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    onPressed: _busy ? null : _applyNextBatch,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kBorder),
                ),
                child: Text(
                  _outputSummaryText(),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: _kInk,
                  ),
                ),
              ),
              if (validationError != null) ...[
                const SizedBox(height: 8),
                Text(
                  validationError,
                  key: const Key('lot_label_validation_error'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB91C1C),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const Key('lot_label_include_qr_cb'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'Include QR Code (auto-reads Lot #)',
                  style: TextStyle(fontSize: 18, color: _kInk),
                ),
                value: _includeQr,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _includeQr = v ?? true),
              ),
              CheckboxListTile(
                key: const Key('lot_label_show_brand_cb'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'Show AJsCollections.Ai brand mark',
                  style: TextStyle(fontSize: 18, color: _kInk),
                ),
                value: _showBrandMark,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _showBrandMark = v ?? true),
              ),
              if (_format == LotLabelFormat.thermal125x225)
                CheckboxListTile(
                  key: const Key('lot_label_rotate90_cb'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Rotate 90 degrees for narrow roll feed',
                    style: TextStyle(fontSize: 18, color: _kInk),
                  ),
                  value: _rotate90,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _rotate90 = v ?? false),
                ),
              if (_format == LotLabelFormat.letter85x11)
                CheckboxListTile(
                  key: const Key('lot_label_cheat_sheet_cb'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Include Page 1 Photo Guide',
                    style: TextStyle(fontSize: 18, color: _kInk),
                  ),
                  value: _includeCheatSheet,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _includeCheatSheet = v ?? true),
                ),
              if (_isThermal) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFD97706)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Windows + Jadens C10 Setup Checklist',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _format == LotLabelFormat.thermal125x225
                            ? '1. Printer: Select Jadens C10 (USB on Windows).\n'
                                '2. Paper Size: More settings -> choose 2.25" x 1.25". Toggle Rotate 90 degrees if sideways.\n'
                                '3. Scale & Margins: Actual size / 100%, Margins = None.\n'
                                '4. Tip: Place the sticker flat next to the coin or bag -- keep the QR square off creases and shiny plastic seams.'
                            : '1. Printer: Select Jadens C10 (USB on Windows).\n'
                                '2. Paper Size: More settings -> choose 4" x 6".\n'
                                '3. Scale & Margins: Actual size / 100%, Margins = None.\n'
                                '4. Tip: Place the card flat next to the coin or bag -- keep the QR square off creases and shiny plastic seams.',
                        style: const TextStyle(fontSize: 18, color: _kInk),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  key: const Key('lot_label_verified_test_cb'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'I already verified 1 test sticker on this printer size',
                    style: TextStyle(fontSize: 18, color: _kInk),
                  ),
                  value: _isCurrentFormatTested,
                  onChanged: _busy
                      ? null
                      : (v) => _setCurrentFormatTested(v ?? false),
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _statusIsError
                        ? const Color(0xFFFEF2F2)
                        : const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _statusIsError
                          ? const Color(0xFFB91C1C)
                          : const Color(0xFF065F46),
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: _statusIsError
                          ? const Color(0xFFB91C1C)
                          : const Color(0xFF065F46),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (_isThermal) ...[
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    key: const Key('lot_label_print_test_btn'),
                    onPressed: (_busy || validationError != null)
                        ? null
                        : _handlePrintTestLabel,
                    icon: const Icon(Icons.print_outlined, size: 22),
                    label: const Text(
                      '1. Print 1 Test Label',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    key: const Key('lot_label_print_all_btn'),
                    onPressed: canPrintAll ? _handlePrintAll : null,
                    icon: const Icon(Icons.print, size: 22),
                    label: Text(
                      '2. Print All ($labelCount Labels)',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ] else
                SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    key: const Key('lot_label_print_all_btn'),
                    onPressed: (!_busy && validationError == null)
                        ? _handlePrintAll
                        : null,
                    icon: const Icon(Icons.print, size: 22),
                    label: Text(
                      'Print Lot Cards ($labelCount Cards)',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                  key: const Key('lot_label_download_pdf_btn'),
                  onPressed: (_busy || validationError != null)
                      ? null
                      : _handleDownloadPdf,
                  icon: const Icon(Icons.download_outlined, size: 22),
                  label: const Text(
                    'Download PDF File',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
