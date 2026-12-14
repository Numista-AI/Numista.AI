import 'package:flutter/material.dart';

import '../models/inventory_container_model.dart';
import '../services/scanner_lookup_service.dart';

/// 60+ High-Contrast Rabitpos 1D/2D/QR HID Keyboard-Wedge Scanner Lookup Bar.
///
/// Receives HID keystrokes + `Enter` (`CR`) suffix via `TextField.onSubmitted`,
/// provides continuous `"Keep Scanner Ready"` focus lock, Rabitpos 3-step tips,
/// and renders a clear non-blank `"Not Found in Your Collection"` card whenever
/// zero signed-in owner records match.
class ScanLookupBar extends StatefulWidget {
  final ScannerLookupService? service;
  final String? initialScanCode;
  final ValueChanged<InventoryContainer>? onJumpToContainer;
  final ValueChanged<String>? onJumpToBatch;
  final void Function(String query, List<ScannerCollectionMatch> matches)?
      onJumpToCollectionSearch;
  final String? ownerEmailOverrideForTest;
  final bool? isAuthenticatedOverrideForTest;

  const ScanLookupBar({
    super.key,
    this.service,
    this.initialScanCode,
    this.onJumpToContainer,
    this.onJumpToBatch,
    this.onJumpToCollectionSearch,
    this.ownerEmailOverrideForTest,
    this.isAuthenticatedOverrideForTest,
  });

  @override
  State<ScanLookupBar> createState() => _ScanLookupBarState();
}

class _ScanLookupBarState extends State<ScanLookupBar> {
  static const Color _kInk = Color(0xFF0F172A);
  static const Color _kPrimary = Color(0xFF0F4C81);
  static const Color _kBorder = Color(0xFF94A3B8);
  static const Color _kRed = Color(0xFF991B1B);
  static const Color _kRedTint = Color(0xFFFEF2F2);
  static const Color _kGreen = Color(0xFF065F46);
  static const Color _kGreenTint = Color(0xFFECFDF5);

  late final TextEditingController _ctrl;
  late final FocusNode _focusNode;
  late final ScannerLookupService _service;

  bool _keepScannerReady = false;
  bool _busy = false;
  ScannerLookupResult? _lastResult;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ScannerLookupService();
    final initCode = (widget.initialScanCode ?? '').trim();
    _ctrl = TextEditingController(text: initCode);
    _focusNode = FocusNode();
    if (initCode.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runLookup(initCode);
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _runLookup([String? explicitCode]) async {
    final code = (explicitCode ?? _ctrl.text).trim();
    if (code.isEmpty || _busy) return;

    if (widget.isAuthenticatedOverrideForTest == false) {
      setState(() {
        _lastResult = ScannerLookupResult.unauthenticated(
          ScannerCodeParser.parse(code),
        );
      });
      return;
    }

    setState(() {
      _busy = true;
    });

    try {
      final result = await _service.lookup(
        code,
        ownerEmailOverride: widget.ownerEmailOverrideForTest,
      );
      if (!mounted) return;
      setState(() {
        _lastResult = result;
        _busy = false;
      });

      if (result.found) {
        if (result.container != null) {
          widget.onJumpToContainer?.call(result.container!);
        } else if (result.batchId != null && result.batchId!.isNotEmpty) {
          widget.onJumpToBatch?.call(result.batchId!);
        } else if (result.itemMatches.isNotEmpty) {
          final matches = result.itemMatches;
          if (matches.length > 1 && widget.onJumpToCollectionSearch == null) {
            await _showMatchPicker(matches);
          } else {
            widget.onJumpToCollectionSearch?.call(
              result.parsed.normalizedKey,
              matches,
            );
          }
        }
      }

      if (_keepScannerReady) {
        _ctrl.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusNode.requestFocus();
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _lastResult = ScannerLookupResult(
          found: false,
          parsed: ScannerCodeParser.parse(code),
        );
      });
    }
  }

  Future<void> _showMatchPicker(List<ScannerCollectionMatch> matches) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Found ${matches.length} Matching Items',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 440,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: matches.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (_, idx) {
              final m = matches[idx];
              return ListTile(
                title: Text(
                  m.title,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(m.subtitle, style: const TextStyle(fontSize: 14)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.onJumpToCollectionSearch?.call(m.docId, [m]);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _showRabitposTipsDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Rabitpos Handheld Scanner Setup',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _kInk),
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '1. Plug in USB receiver or connect in HID Keyboard Mode (no driver needed).',
              style: TextStyle(fontSize: 16, height: 1.4, color: _kInk),
            ),
            SizedBox(height: 8),
            Text(
              '2. Keep the default Enter / Carriage Return (CR) suffix turned ON.',
              style: TextStyle(fontSize: 16, height: 1.4, color: _kInk),
            ),
            SizedBox(height: 8),
            Text(
              '3. Enable Interleaved 2 of 5 (ITF) if scanning PCGS slab barcodes.',
              style: TextStyle(fontSize: 16, height: 1.4, color: _kInk),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Got It', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final res = _lastResult;

    return Container(
      key: const Key('scan_lookup_bar'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 220, maxWidth: 480),
                child: TextField(
                  key: const Key('scan_lookup_input'),
                  controller: _ctrl,
                  focusNode: _focusNode,
                  enabled: !_busy,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 18, color: _kInk),
                  decoration: InputDecoration(
                    labelText: 'Scan Box QR, Lot #, or PCGS/NGC Cert',
                    hintText: 'AJBOX:BOX-001, AJ42, or scan slab barcode',
                    prefixIcon: const Icon(Icons.qr_code_scanner, size: 26),
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 16,
                    ),
                    suffixIcon: _ctrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear scan',
                            onPressed: () {
                              _ctrl.clear();
                              setState(() => _lastResult = null);
                            },
                            icon: const Icon(Icons.clear),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: _runLookup,
                ),
              ),
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  key: const Key('scan_lookup_submit_btn'),
                  onPressed: _busy ? null : () => _runLookup(),
                  style: FilledButton.styleFrom(backgroundColor: _kPrimary),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.search, size: 22),
                  label: const Text('Look Up', style: TextStyle(fontSize: 17)),
                ),
              ),
              FilterChip(
                key: const Key('scan_keep_ready_toggle'),
                selected: _keepScannerReady,
                label: const Text(
                  'Keep Scanner Ready',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onSelected: (v) {
                  setState(() => _keepScannerReady = v);
                  if (v) _focusNode.requestFocus();
                },
              ),
              IconButton(
                key: const Key('scan_rabitpos_tips_btn'),
                tooltip: 'Rabitpos scanner setup guide',
                iconSize: 28,
                onPressed: _showRabitposTipsDialog,
                icon: const Icon(Icons.help_outline, color: _kPrimary),
              ),
            ],
          ),
          if (res != null && res.requiresAuth) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('scan_auth_required_card'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kRedTint,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kRed, width: 1.2),
              ),
              child: const Text(
                'Sign in to scan your collection. Scanned Box and Lot QRs require owner sign-in.',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _kRed,
                ),
              ),
            ),
          ] else if (res != null && !res.found) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('scan_not_found_card'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kRedTint,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kRed, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Not Found in Your Collection',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _kRed,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Scanned ${res.parsed.displayLabel} (raw: ${res.parsed.raw}) - no matching coin, note, lot, or box in your signed-in account.',
                    style: const TextStyle(fontSize: 16, color: _kInk),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      SizedBox(
                        height: 56,
                        child: OutlinedButton.icon(
                          key: const Key('scan_not_found_next_btn'),
                          onPressed: () {
                            _ctrl.clear();
                            setState(() => _lastResult = null);
                            _focusNode.requestFocus();
                          },
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text(
                            'Scan Next',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      if (widget.onJumpToCollectionSearch != null)
                        SizedBox(
                          height: 56,
                          child: FilledButton.icon(
                            key: const Key('scan_not_found_search_btn'),
                            onPressed: () => widget.onJumpToCollectionSearch!(
                              res.parsed.normalizedKey,
                              const [],
                            ),
                            style: FilledButton.styleFrom(backgroundColor: _kPrimary),
                            icon: const Icon(Icons.collections_bookmark_outlined),
                            label: const Text(
                              'Search My Collection',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ] else if (res != null && res.found) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('scan_found_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _kGreenTint,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kGreen, width: 1.2),
              ),
              child: Text(
                res.container != null
                    ? 'Matched Box: ${res.container!.code} (${res.container!.name})'
                    : (res.batchId != null
                        ? 'Matched SD Batch: ${res.batchId}'
                        : 'Matched ${res.itemMatches.length} item(s) for ${res.parsed.displayLabel}'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _kGreen,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
