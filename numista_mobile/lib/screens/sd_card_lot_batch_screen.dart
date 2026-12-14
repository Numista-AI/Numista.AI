import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/hand_receipt_model.dart';
import '../services/box_hand_receipt_pdf_generator.dart';
import '../services/hand_receipt_service.dart';
import '../services/lot_card_pdf_generator.dart';
import '../services/sd_lot_batch_service.dart';
import '../widgets/lot_label_print_dialog.dart';
import '../utils/sd_folder_picker.dart';
import '../widgets/scan_lookup_bar.dart';
import '../widgets/signed_storage_image.dart';

/// Guided 4-step 60+-friendly SD Card + Numbered Lot Card workflow screen.
///
/// Brand-neutral copy (zero "Numista" strings) for multi-category estate cataloging:
/// Coins, Paper Currency, Stamps, Postcards, Depression Glass, Art, and Other.
class SdCardLotBatchScreen extends StatefulWidget {
  final SdLotBatchService? service;
  final int initialStep;
  final String? initialBatchId;
  final List<SdLotGroup>? initialLots;
  final List<SdBatchItem>? initialItems;
  final List<SdBatchSummary>? initialRecentBatches;
  final SdDailyQuota? initialQuota;

  const SdCardLotBatchScreen({
    super.key,
    this.service,
    this.initialStep = 0,
    this.initialBatchId,
    this.initialLots,
    this.initialItems,
    this.initialRecentBatches,
    this.initialQuota,
  });

  @override
  State<SdCardLotBatchScreen> createState() => _SdCardLotBatchScreenState();
}

class _SdCardLotBatchScreenState extends State<SdCardLotBatchScreen> {
  static const Color _kInk = Color(0xFF0F172A);
  static const Color _kMuted = Color(0xFF475569);
  static const Color _kSurface = Color(0xFFF8FAFC);
  static const Color _kBorder = Color(0xFFCBD5E1);
  static const Color _kPrimary = Color(0xFF1D4ED8);
  static const Color _kAmberBg = Color(0xFFFFFBEB);
  static const Color _kAmberBorder = Color(0xFFD97706);
  static const Color _kGreenBg = Color(0xFFECFDF5);
  static const Color _kGreenText = Color(0xFF065F46);

  late final SdLotBatchService _service;
  final TextEditingController _sessionCtrl = TextEditingController();
  final TextEditingController _locationCtrl = TextEditingController();

  int _step = 0; // 0=Pick, 1=Check Lots, 2=Review Items, 3=Backup & Save
  bool _loadingBatches = false;
  bool _busy = false;
  String _busyMessage = '';
  double? _busyProgress;
  String? _errorBanner;

  List<SdBatchSummary> _recentBatches = const <SdBatchSummary>[];
  String? _batchId;
  SdDailyQuota? _dailyQuota;

  // Step 1 picked photos (lazy handles, never all in RAM)
  List<SdPickedPhoto> _allPickedPhotos = const <SdPickedPhoto>[];
  int _splitCap = 300;
  String? _skippedNotice;
  Map<int, String> _displayFilenames = const <int, String>{};
  Map<String, dynamic> _uploadedSeqs = const <String, dynamic>{};

  // Step 2 Lot review state
  List<SdLotGroup> _lots = const <SdLotGroup>[];
  List<Map<String, dynamic>> _droppedPhotos = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _exifWarnings = const <Map<String, dynamic>>[];
  bool _canUndo = false;
  bool _onlyReviewLots = false;
  bool _showHiddenDrawer = false;
  final Map<int, Uint8List> _localThumbCache = <int, Uint8List>{};
  final Map<int, String> _signedThumbUrls = <int, String>{};

  // Step 3 Review Items state
  List<SdBatchItem> _items = const <SdBatchItem>[];
  bool _onlyReviewItems = false;
  String? _tierFilter;

  // Step 4 Backup & Save state
  bool _applySessionLocationIfBlank = false;
  SdCommitResult? _commitResult;
  String? _lastExportMessage;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SdLotBatchService();
    _step = widget.initialStep.clamp(0, 3);
    _batchId = widget.initialBatchId;
    if (widget.initialLots != null) _lots = List<SdLotGroup>.from(widget.initialLots!);
    if (widget.initialItems != null) _items = List<SdBatchItem>.from(widget.initialItems!);
    if (widget.initialRecentBatches != null) {
      _recentBatches = List<SdBatchSummary>.from(widget.initialRecentBatches!);
    }
    _dailyQuota = widget.initialQuota;
    if (widget.initialRecentBatches == null && _step == 0) {
      _loadRecentBatches();
    }
  }

  @override
  void dispose() {
    _sessionCtrl.dispose();
    _locationCtrl.dispose();
    super.dispose();
  }

  List<SdPickedPhoto> get _activeUploadPhotos {
    if (_allPickedPhotos.length <= 300) return _allPickedPhotos;
    final cap = _splitCap.clamp(1, 300);
    return _allPickedPhotos.sublist(0, cap);
  }

  Future<void> _loadRecentBatches() async {
    if (!mounted) return;
    setState(() => _loadingBatches = true);
    try {
      final list = await _service.listBatches(limit: 10);
      if (!mounted) return;
      setState(() {
        _recentBatches = list
            .where((b) =>
                b.status != 'committed' &&
                b.status != 'archived')
            .toList();
      });
    } catch (_) {
      // Quietly ignore on offline/uninitialized load
    } finally {
      if (mounted) setState(() => _loadingBatches = false);
    }
  }

  Future<void> _resumeBatch(SdBatchSummary summary) async {
    setState(() {
      _busy = true;
      _busyMessage = 'Loading "${summary.sessionLabel}"...';
      _errorBanner = null;
    });
    try {
      final data = await _service.getBatch(
        summary.batchId,
        include: const ['photos', 'lots', 'items'],
        limit: 300,
      );
      if (!mounted) return;
      final batchMap = data['batch'] is Map
          ? Map<String, dynamic>.from(data['batch'] as Map)
          : const <String, dynamic>{};
      final parsedBatch = SdBatchSummary.fromJson(batchMap);
      final quotaMap = data['daily_quota'] is Map
          ? Map<String, dynamic>.from(data['daily_quota'] as Map)
          : null;
      final rawLots = (data['lots'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SdLotGroup.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final rawItems = (data['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SdBatchItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final rawPhotos = (data['photos'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final dropped = rawPhotos
          .where((p) => p['dropped'] == true)
          .map((p) => <String, dynamic>{
                'seq_index': p['seq_index'],
                'source_filename': p['display_source_filename'] ?? p['source_filename'] ?? '',
              })
          .toList();

      int targetStep = 0;
      if (rawItems.isNotEmpty) {
        targetStep = 2;
      } else if (rawLots.isNotEmpty) {
        targetStep = 1;
      }

      setState(() {
        _batchId = summary.batchId;
        _sessionCtrl.text = parsedBatch.sessionLabel;
        _locationCtrl.text = parsedBatch.locationLabel;
        _dailyQuota = quotaMap != null ? SdDailyQuota.fromJson(quotaMap) : _dailyQuota;
        _uploadedSeqs = data['uploaded_seqs'] is Map
            ? Map<String, dynamic>.from(data['uploaded_seqs'] as Map)
            : const <String, dynamic>{};
        _lots = rawLots;
        _items = rawItems;
        _droppedPhotos = dropped;
        _canUndo = parsedBatch.canUndo;
        _exifWarnings = parsedBatch.exifOrderWarnings;
        _step = targetStep;
      });

      if (targetStep == 1 && rawLots.isNotEmpty) {
        await _ensureSignedThumbsForLots(rawLots);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorBanner = _friendlyError(e));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
        });
      }
    }
  }

  Future<void> _ensureSignedThumbsForLots(List<SdLotGroup> lots) async {
    final bid = _batchId;
    if (bid == null) return;
    final missingSeqs = <int>[];
    for (final l in lots) {
      for (final seq in l.photoSeqs) {
        if (!_localThumbCache.containsKey(seq) && !_signedThumbUrls.containsKey(seq)) {
          missingSeqs.add(seq);
        }
      }
    }
    if (missingSeqs.isEmpty) return;
    try {
      final res = await _service.signThumbsWithEmbed(
        bid,
        missingSeqs,
        embedJpegB64: true,
      );
      if (mounted) {
        setState(() {
          _signedThumbUrls.addAll(res.signedUrls);
          _localThumbCache.addAll(res.embeddedThumbs);
        });
      }
    } catch (_) {
      // Non-fatal; cards still show filenames cleanly
    }
  }

  Future<void> _pickPhotos({required bool folderMode}) async {
    setState(() => _errorBanner = null);
    try {
      final res = folderMode
          ? await SdFolderPicker.pickFolder()
          : await SdFolderPicker.pickIndividualPhotos();
      if (!mounted) return;
      if (res.isEmpty) {
        setState(() {
          _skippedNotice = res.skippedNotice ??
              'No supported JPEG, PNG, WebP, or HEIC photos were selected.';
        });
        return;
      }
      setState(() {
        _allPickedPhotos = res.photos;
        _splitCap = res.photos.length > 300 ? 300 : res.photos.length;
        _skippedNotice = res.skippedNotice;
        _displayFilenames = res.displaySourceFilenames;
        if (_sessionCtrl.text.trim().isEmpty) {
          final now = DateTime.now();
          _sessionCtrl.text =
              'SD Card Batch ${now.month}/${now.day}/${now.year}';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    }
  }

  Future<void> _startUploadAndDetect() async {
    final photos = _activeUploadPhotos;
    if (photos.isEmpty) {
      setState(() => _errorBanner = 'Please select your SD card folder or photos first.');
      return;
    }
    final label = _sessionCtrl.text.trim().isEmpty
        ? 'SD Card Batch'
        : _sessionCtrl.text.trim();

    setState(() {
      _busy = true;
      _busyProgress = 0.0;
      _busyMessage = 'Creating upload session...';
      _errorBanner = null;
    });

    try {
      var bid = _batchId;
      if (bid == null) {
        final created = await _service.createBatch(
          sessionLabel: label,
          locationLabel: _locationCtrl.text.trim(),
          expectedPhotoCount: photos.length,
        );
        bid = created.batchId;
        if (mounted) {
          setState(() {
            _batchId = bid;
            _dailyQuota = created.dailyQuota;
          });
        }
      }

      // Generate lightweight 160px local thumbnails lazily (zero /sign_thumbs quota on fresh upload)
      final uploadRes = await _service.uploadBatchPhotos(
        batchId: bid,
        photos: photos,
        alreadyUploadedSeqs: _uploadedSeqs,
        concurrency: 3,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _busyProgress = p.total > 0 ? p.completed / p.total : 0.0;
            _busyMessage =
                'Uploading photo ${p.completed} of ${p.total} (${p.currentFilename})...';
          });
        },
      );

      // Build lightweight local thumbs for Step 2 display when browser supports canvas thumbnails
      for (var i = 0; i < photos.length; i++) {
        final thumbFn = photos[i].readThumbnailBytes;
        if (thumbFn != null && !_localThumbCache.containsKey(i)) {
          final t = await thumbFn();
          if (t != null && t.isNotEmpty) {
            _localThumbCache[i] = t;
          }
        }
      }

      if (uploadRes.failedSeqs.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _errorBanner =
              '${uploadRes.failedSeqs.length} photo(s) failed to upload. '
              'Click "Start Upload & Scan Lot Cards" again to retry only the missing photos.';
        });
        return;
      }

      // Stage 1: Chunked Lot Card OCR scan (8 photos/call)
      int? nextSeq = 0;
      List<SdLotGroup> latestLots = const <SdLotGroup>[];
      List<Map<String, dynamic>> latestExif = const <Map<String, dynamic>>[];

      while (nextSeq != null) {
        if (!mounted) return;
        setState(() {
          _busyProgress = photos.isNotEmpty ? nextSeq! / photos.length : null;
          _busyMessage =
              'Reading handwritten Lot Cards (starting at photo ${nextSeq! + 1} of ${photos.length})...';
        });
        final det = await _service.detectLots(bid, startSeq: nextSeq, limit: 8);
        latestLots = det.lots;
        latestExif = det.exifOrderWarnings;
        if (det.done || det.nextSeq == null) {
          nextSeq = null;
        } else {
          nextSeq = det.nextSeq;
        }
      }

      if (!mounted) return;
      setState(() {
        _lots = latestLots;
        _exifWarnings = latestExif;
        _step = 1;
      });
      await _ensureSignedThumbsForLots(latestLots);
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
          _busyProgress = null;
        });
      }
    }
  }

  Future<void> _mutateLots(Map<String, dynamic> body) async {
    final bid = _batchId;
    if (bid == null) return;
    setState(() {
      _busy = true;
      _busyMessage = 'Updating Lot groups...';
      _errorBanner = null;
    });
    try {
      final res = await _service.patchLots(bid, body);
      if (!mounted) return;
      setState(() {
        _lots = res.lots;
        _droppedPhotos = res.droppedPhotos;
        _canUndo = res.canUndo;
      });
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
        });
      }
    }
  }

  Future<void> _promptRenameLot(SdLotGroup lot) async {
    final ctrl = TextEditingController(
      text: lot.lotNumber == 'UNASSIGNED'
          ? (lot.tentativeLotNumber.isNotEmpty ? lot.tentativeLotNumber : '1')
          : lot.lotNumber,
    );
    final newNum = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          lot.isUnassigned
              ? 'Assign Lot Number'
              : 'Rename Lot #${lot.lotNumber}',
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Physical Lot Number (e.g., 4 or 4A)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Save Lot #'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newNum != null && newNum.isNotEmpty) {
      await _mutateLots({
        'action': 'rename_lot',
        'lot_doc_id': lot.lotDocId,
        'new_lot_number': newNum,
      });
    }
  }

  Future<void> _runStage2Extraction() async {
    final bid = _batchId;
    if (bid == null) return;
    final hasUnassigned = _lots.any((l) => l.isUnassigned);
    var includeUnassigned = false;

    if (hasUnassigned) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Unassigned Photos Need a Lot #'),
          content: const Text(
            'You still have photos marked UNASSIGNED (missing or unreadable Lot card). '
            'Would you like to go back and assign a Lot number, or include them labeled "UNASSIGNED"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Go Back & Fix'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('include'),
              child: const Text('Keep as UNASSIGNED'),
            ),
          ],
        ),
      );
      if (choice != 'include') return;
      includeUnassigned = true;
    }

    setState(() {
      _busy = true;
      _busyProgress = 0.0;
      _busyMessage = 'Identifying items in each Lot with AI...';
      _errorBanner = null;
    });

    try {
      final totalLots = _lots.length;
      var doneLots = 0;
      var windowIdx = 0;
      List<String>? activeLotIds;

      while (true) {
        if (!mounted) return;
        setState(() {
          _busyProgress = totalLots > 0 ? (doneLots / totalLots).clamp(0.0, 0.99) : null;
          _busyMessage =
              'Identifying Lot ${doneLots + 1} of $totalLots'
              '${windowIdx > 0 ? ' (continued photos)' : ''}...';
        });
        final res = await _service.extractLots(
          bid,
          lotIds: activeLotIds,
          maxLots: 1,
          windowIndex: windowIdx,
          includeUnassigned: includeUnassigned,
        );
        if (res.activeLotNextWindow != null) {
          windowIdx = res.activeLotNextWindow!;
          if (res.remainingLotIds.isNotEmpty) {
            activeLotIds = <String>[res.remainingLotIds.first];
          }
          continue;
        }
        windowIdx = 0;
        activeLotIds = null;
        doneLots += res.extractedLotIds.length;
        if (res.done || res.remainingLotIds.isEmpty) {
          break;
        }
      }

      // Reload full sorted items list
      final full = await _service.getBatch(bid, include: const ['items'], limit: 300);
      final loadedItems = (full['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SdBatchItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();

      if (!mounted) return;
      setState(() {
        _items = loadedItems;
        _step = 2;
      });
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
          _busyProgress = null;
        });
      }
    }
  }

  Future<void> _toggleItemIncluded(SdBatchItem item, bool include) async {
    final bid = _batchId;
    if (bid == null) return;
    try {
      final updated = await _service.patchItem(bid, item.id, {
        'excluded_from_commit': !include,
      });
      if (!mounted) return;
      setState(() {
        _items = _items.map((x) => x.id == item.id ? updated : x).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    }
  }

  Future<void> _openEditItemDialog(SdBatchItem item) async {
    final titleCtrl = TextEditingController(text: item.title);
    final yearCtrl = TextEditingController(text: item.yearOrEra);
    final mintMarkCtrl = TextEditingController(text: item.mintMark);
    final condCtrl = TextEditingController(text: item.condition);
    final notesCtrl = TextEditingController(text: item.estimatedCollectorNotes);
    var selectedCat = item.category;
    var mintConfirmed = item.mintUserConfirmed;

    final saved = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text('Edit Lot #${item.lotItemId}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Item Title',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedCat,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'coin', child: Text('Coin')),
                    DropdownMenuItem(value: 'currency', child: Text('Paper Currency')),
                    DropdownMenuItem(value: 'stamp', child: Text('Stamp')),
                    DropdownMenuItem(value: 'postcard', child: Text('Postcard')),
                    DropdownMenuItem(value: 'depression_glass', child: Text('Depression Glass')),
                    DropdownMenuItem(value: 'art', child: Text('Art')),
                    DropdownMenuItem(value: 'other', child: Text('Other Collectible')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlgState(() => selectedCat = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: yearCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Year or Era',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (selectedCat == 'coin') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: mintMarkCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Mint Mark (leave blank if not visible)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  CheckboxListTile(
                    value: mintConfirmed,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('I confirmed this mint mark physically'),
                    onChanged: (v) => setDlgState(() => mintConfirmed = v ?? false),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: condCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Condition',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Collector Notes',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(<String, dynamic>{
                'title': titleCtrl.text.trim(),
                'category': selectedCat,
                'year_or_era': yearCtrl.text.trim(),
                if (selectedCat == 'coin') 'mint_mark': mintMarkCtrl.text.trim(),
                if (selectedCat == 'coin') 'mint_user_confirmed': mintConfirmed,
                'condition': condCtrl.text.trim(),
                'estimated_collector_notes': notesCtrl.text.trim(),
              }),
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    titleCtrl.dispose();
    yearCtrl.dispose();
    mintMarkCtrl.dispose();
    condCtrl.dispose();
    notesCtrl.dispose();

    final bid = _batchId;
    if (saved == null || bid == null) return;
    setState(() {
      _busy = true;
      _busyMessage = 'Saving item changes...';
      _errorBanner = null;
    });
    try {
      final updated = await _service.patchItem(bid, item.id, saved);
      if (!mounted) return;
      setState(() {
        _items = _items.map((x) => x.id == item.id ? updated : x).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
        });
      }
    }
  }

  Future<void> _downloadExport(String format) async {
    final bid = _batchId;
    if (bid == null) return;
    setState(() {
      _busy = true;
      _busyMessage = format == 'csv'
          ? 'Preparing Excel Spreadsheet (CSV)...'
          : 'Preparing Full Backup (JSON)...';
      _errorBanner = null;
    });
    try {
      final fname = await _service.downloadExport(bid, format: format);
      if (!mounted) return;
      setState(() {
        _lastExportMessage = 'Downloaded $fname';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup ready: $fname')),
      );
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
        });
      }
    }
  }

  Future<void> _commitCheckedItems() async {
    final bid = _batchId;
    if (bid == null) return;
    final checkedIds = _items
        .where((i) => !i.excludedFromCommit)
        .map((i) => i.id)
        .toList();
    if (checkedIds.isEmpty) {
      setState(() => _errorBanner = 'No items are checked to save.');
      return;
    }

    setState(() {
      _busy = true;
      _busyMessage = 'Saving ${checkedIds.length} items to your collection...';
      _errorBanner = null;
    });
    try {
      final res = await _service.commitBatch(
        bid,
        itemIds: checkedIds,
        applySessionLocationIfBlank: _applySessionLocationIfBlank,
      );
      if (!mounted) return;
      setState(() => _commitResult = res);
      final parts = <String>[];
      if (res.coinsWritten > 0) parts.add('${res.coinsWritten} Coins');
      if (res.currencyWritten > 0) parts.add('${res.currencyWritten} Paper Bills');
      if (res.worldItemsWritten > 0) {
        parts.add('${res.worldItemsWritten} Other Collectibles');
      }
      final summaryText = parts.isEmpty
          ? 'All selected items were already saved.'
          : 'Saved ${parts.join(', ')}.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(summaryText)));
    } catch (e) {
      if (mounted) setState(() => _errorBanner = _friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = '';
        });
      }
    }
  }

  String _friendlyError(Object err) {
    if (err is SdBatchApiException) {
      return err.message;
    }
    return 'Something went wrong: $err';
  }

  String _friendlyFlagLabel(String code) {
    switch (code) {
      case 'verify_mint_mark':
        return 'Check mint mark with loupe';
      case 'check_uv_uranium_glow':
        return 'Test glass with UV light';
      case 'verify_grade_physically':
        return 'Verify condition in hand';
      case 'check_watermark_or_perforation':
        return 'Check watermark / perforations';
      case 'weigh_or_measure':
        return 'Weigh or measure piece';
      case 'authenticity_check':
        return 'Check authenticity';
      case 'glare_or_blur_retake':
        return 'Glare or blur — double-check photo';
      default:
        return code.replaceAll('_', ' ');
    }
  }

  String _friendlyWarningLabel(String code) {
    switch (code) {
      case 'leading_unassigned_photos':
        return 'Photos taken before Lot #1 — assign a Lot # or hide them';
      case 'unreadable_lot_card':
        return 'Lot card could not be read clearly — tap Assign Lot #';
      case 'possible_upside_down_6_or_9':
        return 'Lot card may be upside down (6 / 9 check)';
      case 'non_adjacent_duplicate_lot':
        return 'This Lot number already appeared earlier — merge or rename';
      case 'low_confidence_lot_card':
        return 'Handwritten card was hard to read — please confirm Lot #';
      case 'multiple_cards_in_frame':
        return 'Multiple Lot cards detected in one frame — split or assign each photo manually';
      case 'unassigned_split_group':
        return 'Split group needs a Lot # — tap Assign Lot #';
      case 'lot_exceeds_30_photos':
        return 'Over 30 photos in one Lot — tap Split Lot Here to divide it';
      case 'skipped_lot_number':
        return 'Note: a Lot number was skipped before this one';
      case 'out_of_order_lot_number':
        return 'Lot number is lower than the previous Lot — please verify';
      case 'large_lot_jump_check':
        return 'Big jump in Lot numbers — please verify card reading';
      case 'stage1_detection_failed':
        return 'One photo could not be scanned automatically — check placement';
      default:
        return code.replaceAll('_', ' ');
    }
  }

  static int? _seqFromPhotoMap(Map<String, dynamic> photo, String url) {
    final idStr = (photo['id'] ?? '').toString();
    final idMatch = RegExp(r'_(\d{4})$').firstMatch(idStr);
    if (idMatch != null) return int.tryParse(idMatch.group(1)!);
    final urlMatch = RegExp(r'/(\d{4})_').firstMatch(url);
    if (urlMatch != null) return int.tryParse(urlMatch.group(1)!);
    return null;
  }

  Widget _buildSmartPhoto(
    String url, {
    int? seqIndex,
    double width = 96,
    double height = 96,
    BoxFit fit = BoxFit.cover,
  }) {
    if (seqIndex != null && _localThumbCache.containsKey(seqIndex)) {
      return Image.memory(
        _localThumbCache[seqIndex]!,
        width: width,
        height: height,
        fit: fit,
      );
    }
    final clean = url.trim();
    if (clean.isEmpty) {
      return Container(
        width: width,
        height: height,
        color: const Color(0xFFE2E8F0),
        child: const Icon(Icons.photo_outlined, color: _kMuted),
      );
    }
    if (clean.startsWith('data:image')) {
      try {
        final commaIdx = clean.indexOf(',');
        final b64 = commaIdx >= 0 ? clean.substring(commaIdx + 1) : clean;
        final bytes = base64Decode(b64);
        return Image.memory(
          bytes,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, _, _) => Container(
            width: width,
            height: height,
            color: const Color(0xFFE2E8F0),
            child: const Icon(Icons.broken_image_outlined, color: _kMuted),
          ),
        );
      } catch (_) {
        return Container(
          width: width,
          height: height,
          color: const Color(0xFFE2E8F0),
          child: const Icon(Icons.broken_image_outlined, color: _kMuted),
        );
      }
    }
    return SignedStorageImage(
      url: clean,
      width: width,
      height: height,
      fit: fit,
      placeholderBuilder: (_) => Container(
        width: width,
        height: height,
        color: const Color(0xFFE2E8F0),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      errorBuilder: (_) => Container(
        width: width,
        height: height,
        color: const Color(0xFFE2E8F0),
        child: const Icon(Icons.photo_outlined, color: _kMuted),
      ),
    );
  }

  void _openPhotoZoom(String url, String caption) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      caption,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _kInk,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 420,
              width: double.infinity,
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Center(
                  child: _buildSmartPhoto(
                    url,
                    width: 400,
                    height: 400,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kSurface,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: _kInk,
        elevation: 0.5,
        title: const Text(
          'SD Card Photos (Lot Cards)',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _kInk),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Your progress is saved safely. Come back anytime to resume.'),
                ),
              );
              Navigator.of(context).maybePop();
            },
            icon: const Icon(Icons.pause_circle_outline, size: 20),
            label: const Text('Pause & Come Back Later'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildStepHeader(),
            if (_busy)
              Container(
                width: double.infinity,
                color: const Color(0xFFEFF6FF),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _busyMessage.isEmpty ? 'Working...' : _busyMessage,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: _kInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: _busyProgress),
                  ],
                ),
              ),
            if (_errorBanner != null)
              Container(
                width: double.infinity,
                color: const Color(0xFFFEF2F2),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Color(0xFFB91C1C)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorBanner!,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Color(0xFF991B1B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF991B1B)),
                      onPressed: () => setState(() => _errorBanner = null),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: switch (_step) {
                0 => _buildStep1PickPhotos(),
                1 => _buildStep2CheckLots(),
                2 => _buildStep3ReviewItems(),
                _ => _buildStep4BackupAndSave(),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepHeader() {
    const labels = [
      '1. Pick Photos',
      '2. Check Lots',
      '3. Review Items',
      '4. Backup & Save',
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < labels.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: i == _step
                    ? _kPrimary
                    : (i < _step ? _kGreenBg : const Color(0xFFF1F5F9)),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                labels[i],
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: i == _step
                      ? Colors.white
                      : (i < _step ? _kGreenText : _kMuted),
                ),
              ),
            ),
          const Text(
            'Safe to pause and resume later',
            style: TextStyle(fontSize: 13, color: _kMuted),
          ),
        ],
      ),
    );
  }

  // ── STEP 1: PICK SD CARD PHOTOS ───────────────────────────────────────────

  Widget _buildStep1PickPhotos() {
    final activeCount = _activeUploadPhotos.length;
    final overFreeQuota = _dailyQuota != null && activeCount > _dailyQuota!.detectRemaining;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Resume Unfinished Batches card
              if (_loadingBatches)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: LinearProgressIndicator(),
                ),
              if (_recentBatches.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kPrimary, width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Continue Unfinished SD Card Upload',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final b in _recentBatches)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _kSurface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _kBorder),
                            ),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      b.sessionLabel.isEmpty ? b.batchId : b.sessionLabel,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: _kInk,
                                      ),
                                    ),
                                    Text(
                                      '${b.uploadedPhotoCount}/${b.expectedPhotoCount} photos · '
                                      '${b.lotCount} Lots · ${b.extractedItemCount} items',
                                      style: const TextStyle(fontSize: 14, color: _kMuted),
                                    ),
                                  ],
                                ),
                                FilledButton(
                                  onPressed: _busy ? null : () => _resumeBatch(b),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(120, 48),
                                  ),
                                  child: const Text('Resume'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // Plain-English helper card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Start a New SD Card Upload',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _kInk,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Plug in your SD card and pick its DCIM folder (or the folder where you copied your photos). '
                      'Your browser may ask "Upload N files?" — click Upload to continue. '
                      'All hidden GPS location data is removed automatically before saving.',
                      style: TextStyle(fontSize: 16, height: 1.45, color: _kInk),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('sd_session_label_field'),
                      controller: _sessionCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Session Name',
                        hintText: "e.g., Aunt's House — SD Card 1",
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('sd_location_label_field'),
                      controller: _locationCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Where Stored (Optional)',
                        hintText: 'e.g., Dining Room Table / Blue Tote',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        FilledButton.icon(
                          key: const Key('sd_pick_folder_btn'),
                          onPressed: _busy ? null : () => _pickPhotos(folderMode: true),
                          icon: const Icon(Icons.folder_open, size: 22),
                          label: const Text(
                            'Select SD Card Folder',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: _kPrimary,
                            minimumSize: const Size(220, 52),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('sd_pick_individual_btn'),
                          onPressed: _busy ? null : () => _pickPhotos(folderMode: false),
                          icon: const Icon(Icons.photo_library_outlined, size: 20),
                          label: const Text(
                            'Select Individual Photos',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(200, 52),
                          ),
                        ),
                        TextButton.icon(
                          key: const Key('sd_step1_print_lot_cards_btn'),
                          onPressed: () => LotLabelPrintDialog.show(context),
                          icon: const Icon(Icons.print_outlined),
                          label: const Text('Print Lot Labels & Cards'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(180, 48),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (_skippedNotice != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _kAmberBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _kAmberBorder),
                  ),
                  child: Text(
                    _skippedNotice!,
                    style: const TextStyle(fontSize: 15, color: _kInk),
                  ),
                ),
              ],

              // Collector-safe >300-photo split chooser
              if (_allPickedPhotos.length > 300) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _kAmberBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kAmberBorder, width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your folder has ${_allPickedPhotos.length} photos (300 max per batch)',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Pick a clean stopping photo between #250 and #300 (right before a new Lot Card) '
                        'for Part 1. You can upload the remaining photos as Part 2 right after.',
                        style: TextStyle(fontSize: 15, color: _kInk),
                      ),
                      const SizedBox(height: 10),
                      Slider(
                        value: _splitCap.clamp(250, 300).toDouble(),
                        min: 250,
                        max: 300,
                        divisions: 50,
                        label: '$_splitCap photos in Part 1',
                        onChanged: (v) => setState(() => _splitCap = v.round()),
                      ),
                      Text(
                        'Part 1 ends at photo #$_splitCap (${_displayFilenames[_splitCap - 1] ?? _allPickedPhotos[_splitCap - 1].basename}). '
                        'Remaining ${_allPickedPhotos.length - _splitCap} photos stay ready for Part 2.',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _kInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (overFreeQuota) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _kAmberBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _kAmberBorder),
                  ),
                  child: Text(
                    'Heads up: You selected $activeCount photos, and your current daily scan allowance has '
                    '${_dailyQuota!.detectRemaining} photos remaining today (out of ${_dailyQuota!.detectLimit}/day). '
                    'You can still upload a smaller batch today or upgrade anytime.',
                    style: const TextStyle(fontSize: 15, color: _kInk),
                  ),
                ),
              ],

              if (activeCount > 0) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$activeCount photos ready in exact camera order',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'First: ${_displayFilenames[0] ?? _activeUploadPhotos.first.basename}  →  '
                        'Last: ${_displayFilenames[activeCount - 1] ?? _activeUploadPhotos.last.basename}',
                        style: const TextStyle(fontSize: 14, color: _kMuted),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const Key('sd_start_upload_btn'),
                          onPressed: _busy ? null : _startUploadAndDetect,
                          icon: const Icon(Icons.cloud_upload_outlined),
                          label: Text(
                            'Upload $activeCount Photos & Read Lot Cards',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: _kPrimary,
                            minimumSize: const Size(double.infinity, 54),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ── STEP 2: CHECK YOUR LOT GROUPS ─────────────────────────────────────────

  Widget _buildStep2CheckLots() {
    final reviewCount = _lots.where((l) => l.needsBoundaryReview).length;
    final visibleLots = _onlyReviewLots
        ? _lots.where((l) => l.needsBoundaryReview).toList()
        : _lots;
    final totalActivePhotos = _lots.fold<int>(0, (acc, l) => acc + l.photoSeqs.length);
    final quotaNote = _dailyQuota != null
        ? ' · $totalActivePhotos of ${_dailyQuota!.extractLimit} daily photos'
        : '';

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: _kBorder)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Check Your Lot Groups (${_lots.length} Lots · $totalActivePhotos photos)',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _kInk,
                ),
              ),
              if (reviewCount > 0)
                FilterChip(
                  key: const Key('sd_filter_review_lots_chip'),
                  selected: _onlyReviewLots,
                  label: Text('Show only $reviewCount needing review'),
                  onSelected: (v) => setState(() => _onlyReviewLots = v),
                ),
              OutlinedButton.icon(
                key: const Key('sd_undo_lots_btn'),
                onPressed: (_busy || !_canUndo)
                    ? null
                    : () => _mutateLots({'action': 'undo'}),
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Undo Last Change'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
              ),
              if (_droppedPhotos.isNotEmpty)
                ActionChip(
                  key: const Key('sd_hidden_photos_chip'),
                  avatar: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: Text('Hidden Photos (${_droppedPhotos.length}) — Tap to Restore'),
                  onPressed: () =>
                      setState(() => _showHiddenDrawer = !_showHiddenDrawer),
                ),
            ],
          ),
        ),
        if (_exifWarnings.isNotEmpty)
          Container(
            width: double.infinity,
            color: _kAmberBg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(
              'Timestamp notice: ${_exifWarnings.first['message'] ?? 'Check camera clock order — filename order was kept.'}',
              style: const TextStyle(fontSize: 14, color: _kInk),
            ),
          ),
        if (_showHiddenDrawer && _droppedPhotos.isNotEmpty)
          Container(
            width: double.infinity,
            color: const Color(0xFFF1F5F9),
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final dp in _droppedPhotos)
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _mutateLots({
                              'action': 'restore_photo',
                              'seq_index': dp['seq_index'],
                            }),
                    icon: const Icon(Icons.restore, size: 18),
                    label: Text('Restore ${dp['source_filename'] ?? '#${dp['seq_index']}'}'),
                  ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: visibleLots.length,
            itemBuilder: (ctx, idx) => _buildLotCard(visibleLots[idx]),
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: _kBorder)),
          ),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('sd_proceed_extract_btn'),
              onPressed: (_busy || _lots.isEmpty) ? null : _runStage2Extraction,
              icon: const Icon(Icons.auto_awesome),
              label: Text(
                'Identify ${_lots.length} Lots with AI ($totalActivePhotos photos$quotaNote)',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: _kPrimary,
                minimumSize: const Size(double.infinity, 54),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLotCard(SdLotGroup lot) {
    final firstFn = lot.sourceFilenames.isNotEmpty ? lot.sourceFilenames.first : '';
    final lastFn = lot.sourceFilenames.isNotEmpty ? lot.sourceFilenames.last : '';
    final rangeText = firstFn == lastFn ? firstFn : '$firstFn – $lastFn';

    // Find earlier matching Lot if non_adjacent_duplicate_lot
    SdLotGroup? earlierDuplicate;
    if (lot.sequenceWarnings.contains('non_adjacent_duplicate_lot')) {
      for (final other in _lots) {
        if (other.lotDocId != lot.lotDocId &&
            other.lotNumber == lot.lotNumber &&
            other.sortOrder < lot.sortOrder) {
          earlierDuplicate = other;
          break;
        }
      }
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: lot.needsBoundaryReview ? _kAmberBorder : _kBorder,
          width: lot.needsBoundaryReview ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  lot.isUnassigned
                      ? (lot.displayGroupName.isNotEmpty
                          ? '${lot.displayGroupName} (Unassigned)'
                          : 'UNASSIGNED')
                      : 'LOT #${lot.lotNumber}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: _kInk,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: lot.needsBoundaryReview ? _kAmberBg : _kGreenBg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    lot.needsBoundaryReview ? 'Check Card' : 'Ready',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: lot.needsBoundaryReview
                          ? const Color(0xFF92400E)
                          : _kGreenText,
                    ),
                  ),
                ),
                Text(
                  '${lot.photoSeqs.length} ${lot.photoSeqs.length == 1 ? 'photo' : 'photos'} · $rangeText',
                  style: const TextStyle(fontSize: 14, color: _kMuted),
                ),
              ],
            ),

            if (lot.sequenceWarnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final w in lot.sequenceWarnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• ${_friendlyWarningLabel(w)}',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Color(0xFF92400E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],

            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (lot.suggestedLotNumber.isNotEmpty)
                  FilledButton(
                    key: Key('sd_fix_69_${lot.lotDocId}'),
                    onPressed: _busy
                        ? null
                        : () => _mutateLots({
                              'action': 'rename_lot',
                              'lot_doc_id': lot.lotDocId,
                              'new_lot_number': lot.suggestedLotNumber,
                            }),
                    style: FilledButton.styleFrom(
                      backgroundColor: _kAmberBorder,
                      minimumSize: const Size(140, 48),
                    ),
                    child: Text('Change ${lot.lotNumber} → ${lot.suggestedLotNumber}'),
                  ),
                if (earlierDuplicate != null)
                  FilledButton(
                    key: Key('sd_merge_dup_${lot.lotDocId}'),
                    onPressed: _busy
                        ? null
                        : () => _mutateLots({
                              'action': 'merge_lots',
                              'source_lot_doc_id': lot.lotDocId,
                              'target_lot_doc_id': earlierDuplicate!.lotDocId,
                            }),
                    style: FilledButton.styleFrom(
                      backgroundColor: _kPrimary,
                      minimumSize: const Size(150, 48),
                    ),
                    child: Text('Merge with Lot ${earlierDuplicate.lotNumber}'),
                  ),
                OutlinedButton(
                  key: Key('sd_rename_${lot.lotDocId}'),
                  onPressed: _busy ? null : () => _promptRenameLot(lot),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
                  child: Text(
                    lot.isUnassigned ? 'Assign Lot #' : 'Rename Lot #',
                  ),
                ),
                if (lot.sortOrder > 0)
                  OutlinedButton(
                    key: Key('sd_merge_prev_${lot.lotDocId}'),
                    onPressed: _busy
                        ? null
                        : () => _mutateLots({
                              'action': 'merge_with_prev',
                              'lot_doc_id': lot.lotDocId,
                            }),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
                    child: const Text('Merge with Previous'),
                  ),
              ],
            ),

            const SizedBox(height: 12),
            SizedBox(
              height: 162,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: lot.photoSeqs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (ctx, i) {
                  final seq = lot.photoSeqs[i];
                  final fn = i < lot.sourceFilenames.length
                      ? lot.sourceFilenames[i]
                      : 'Photo #${seq + 1}';
                  final localBytes = _localThumbCache[seq];
                  final signedUrl = _signedThumbUrls[seq];

                  Widget thumb;
                  if (localBytes != null) {
                    thumb = Image.memory(localBytes, width: 112, height: 84, fit: BoxFit.cover);
                  } else if (signedUrl != null && signedUrl.isNotEmpty) {
                    thumb = Image.network(
                      signedUrl,
                      width: 112,
                      height: 84,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 112,
                        height: 84,
                        color: const Color(0xFFE2E8F0),
                        child: const Icon(Icons.photo_outlined, color: _kMuted),
                      ),
                    );
                  } else {
                    thumb = Container(
                      width: 112,
                      height: 84,
                      color: const Color(0xFFE2E8F0),
                      child: const Icon(Icons.photo_camera_outlined, color: _kMuted),
                    );
                  }

                  return Container(
                    width: 164,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: _kSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _kBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(width: 150, height: 78, child: thumb),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          fn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (i > 0)
                              Flexible(
                                child: InkWell(
                                  key: Key('sd_split_${lot.lotDocId}_$seq'),
                                  onTap: _busy
                                      ? null
                                      : () => _mutateLots({
                                            'action': 'split_at_seq',
                                            'lot_doc_id': lot.lotDocId,
                                            'seq_index': seq,
                                          }),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                    child: Text(
                                      'Split',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: _kPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            Flexible(
                              child: InkWell(
                                key: Key('sd_drop_$seq'),
                                onTap: _busy
                                    ? null
                                    : () => _mutateLots({
                                          'action': 'drop_photo',
                                          'seq_index': seq,
                                        }),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                  child: Text(
                                    'Hide',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFB91C1C),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── STEP 3: REVIEW ITEMS & SIDE-BY-SIDE VISUAL COMPARE ────────────────────

  Widget _buildStep3ReviewItems() {
    final reviewCount = _items.where((i) => i.needsReview).length;
    final visibleItems = _items.where((i) {
      if (_onlyReviewItems && !i.needsReview) return false;
      if (_tierFilter != null && i.reconciliationStatus != _tierFilter) {
        return false;
      }
      return true;
    }).toList();
    final checkedCount = _items.where((i) => !i.excludedFromCommit).length;
    const tierOptions = <(String, String)>[
      ('CONFIRMED', 'Confirmed'),
      ('ADD_TO_COLLECTION', 'Add New'),
      ('PROBABLE_MATCH', 'Probable'),
      ('POSSIBLE_MATCH', 'Possible'),
      ('UNKNOWN', 'Unknown'),
    ];

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: _kBorder)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Review Extracted Items (${_items.length} total · $checkedCount checked)',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _kInk,
                ),
              ),
              if (reviewCount > 0)
                FilterChip(
                  key: const Key('sd_filter_review_items_chip'),
                  selected: _onlyReviewItems,
                  label: Text('Show only $reviewCount needing review'),
                  onSelected: (v) => setState(() => _onlyReviewItems = v),
                ),
              for (final opt in tierOptions)
                if (_items.any((i) => i.reconciliationStatus == opt.$1))
                  FilterChip(
                    key: Key('sd_tier_chip_${opt.$1}'),
                    selected: _tierFilter == opt.$1,
                    label: Text(
                      '${opt.$2} (${_items.where((i) => i.reconciliationStatus == opt.$1).length})',
                    ),
                    onSelected: (v) =>
                        setState(() => _tierFilter = v ? opt.$1 : null),
                  ),
              OutlinedButton.icon(
                key: const Key('sd_step3_print_hand_receipt_btn'),
                onPressed: _items.isEmpty ? null : _printBatchHandReceipt,
                icon: const Icon(Icons.assignment_outlined, size: 18),
                style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
                label: const Text('Box Hand Receipt'),
              ),
              OutlinedButton(
                onPressed: () => setState(() => _step = 1),
                style: OutlinedButton.styleFrom(minimumSize: const Size(110, 48)),
                child: const Text('Back to Lots'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: ScanLookupBar(
            onJumpToBatch: (_) {},
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: visibleItems.length,
            itemBuilder: (ctx, idx) => _buildItemReviewCard(visibleItems[idx]),
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: _kBorder)),
          ),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('sd_goto_step4_btn'),
              onPressed: _items.isEmpty ? null : () => setState(() => _step = 3),
              icon: const Icon(Icons.arrow_forward),
              label: Text(
                'Continue to Backup & Save ($checkedCount items)',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: _kPrimary,
                minimumSize: const Size(double.infinity, 54),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildItemReviewCard(SdBatchItem item) {
    final photoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < item.ownerPhotos.length; i++)
              GestureDetector(
                onTap: () => _openPhotoZoom(
                  (item.ownerPhotos[i]['url'] ?? '').toString(),
                  'Lot #${item.lotItemId} — ${item.ownerPhotos[i]['source_filename'] ?? ''}',
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: _buildSmartPhoto(
                        (item.ownerPhotos[i]['url'] ?? '').toString(),
                        seqIndex: _seqFromPhotoMap(
                          item.ownerPhotos[i],
                          (item.ownerPhotos[i]['url'] ?? '').toString(),
                        ),
                        width: 112,
                        height: 92,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 112,
                      child: Text(
                        (item.ownerPhotos[i]['source_filename'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: _kMuted),
                      ),
                    ),
                  ],
                ),
              ),
            if (item.ownerPhotos.isEmpty)
              for (final fn in item.sourceFilenames)
                Chip(label: Text(fn, style: const TextStyle(fontSize: 12))),
          ],
        ),
      ],
    );

    final detailsColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _kInk,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Lot #${item.lotItemId}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
            Chip(
              label: Text(item.category.replaceAll('_', ' ')),
              visualDensity: VisualDensity.compact,
            ),
            Chip(
              label: Text('${item.confidenceLevel} confidence'),
              visualDensity: VisualDensity.compact,
            ),
            if (item.reconciliationStatus.isNotEmpty)
              Chip(
                label: Text('${item.reconciliationStatus} (${item.matchScore}%)'),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          item.title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: _kInk,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [
            if (item.yearOrEra.isNotEmpty) item.yearOrEra,
            if (item.denomination.isNotEmpty) item.denomination,
            if (item.mint.isNotEmpty) 'Mint: ${item.mint} (${item.mintMark})',
            if (item.condition.isNotEmpty) 'Condition: ${item.condition}',
            if (item.gradingService.isNotEmpty)
              '${item.gradingService} ${item.certNumber}'.trim(),
          ].join(' · '),
          style: const TextStyle(fontSize: 15, color: _kMuted),
        ),
        if (item.estimatedCollectorNotes.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            item.estimatedCollectorNotes,
            style: const TextStyle(fontSize: 14, color: _kInk),
          ),
        ],
        if (item.needsPhysicalVerification.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in item.needsPhysicalVerification)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _kAmberBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _kAmberBorder),
                  ),
                  child: Text(
                    _friendlyFlagLabel(f),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (item.duplicateCandidates.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _kAmberBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kAmberBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Possible Duplicate Already in Your Account — Visual Compare',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
                const SizedBox(height: 8),
                for (final dup in item.duplicateCandidates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          children: [
                            const Text('SD Photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: _buildSmartPhoto(
                                item.imageUrlObverse,
                                width: 72,
                                height: 72,
                              ),
                            ),
                          ],
                        ),
                        Column(
                          children: [
                            const Text('Existing Item', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: _buildSmartPhoto(
                                dup.existingPhotoUrl,
                                width: 72,
                                height: 72,
                              ),
                            ),
                          ],
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                dup.title,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: _kInk,
                                ),
                              ),
                              Text(
                                dup.matchReason,
                                style: const TextStyle(fontSize: 13, color: _kMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: Key('sd_edit_item_${item.id}'),
              onPressed: (_busy || item.committedDocId != null)
                  ? null
                  : () => _openEditItemDialog(item),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit Details'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(130, 48)),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  key: Key('sd_include_item_${item.id}'),
                  value: !item.excludedFromCommit,
                  onChanged: (_busy || item.committedDocId != null)
                      ? null
                      : (v) => _toggleItemIncluded(item, v ?? true),
                ),
                const Text(
                  'Include when Saving',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _kBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (ctx, constraints) {
            if (constraints.maxWidth >= 680) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 248, child: photoColumn),
                  const SizedBox(width: 18),
                  Expanded(child: detailsColumn),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                photoColumn,
                const SizedBox(height: 14),
                detailsColumn,
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _printBatchHandReceipt() async {
    try {
      final batchId = _batchId ?? 'pending';
      final lineItems = HandReceiptService.fromSdBatchItems(_items);
      final preloaded = <String, Uint8List>{};
      for (final item in _items) {
        for (final p in item.ownerPhotos) {
          final url = (p['url'] ?? '').toString();
          final seq = _seqFromPhotoMap(p, url);
          if (seq != null && _localThumbCache.containsKey(seq)) {
            preloaded[url] = _localThumbCache[seq]!;
          }
        }
      }
      final thumbPairs = await HandReceiptService().fetchBoundedThumbnails(
        lineItems,
        preloadedBytesByRef: preloaded,
      );
      final lotHeader = LotCardPdfGenerator.formatBoxLotHeader(
        _lots
            .where((l) => !l.isUnassigned && l.lotNumber.trim().isNotEmpty)
            .map((l) => l.lotNumber.trim())
            .toList(),
      );
      final now = DateTime.now().toUtc();
      final record = HandReceiptRecord(
        receiptId: 'HR-$batchId-R1_${now.millisecondsSinceEpoch}',
        receiptNumber: HandReceiptService.formatReceiptNumber(batchId, 1),
        revision: 1,
        receiptType: 'initial',
        sdBatchId: batchId,
        lotHeader: lotHeader,
        storageLocation: _locationCtrl.text.trim(),
        mmYy: HandReceiptService.formatMmYy(now),
        includeValues: false,
        itemsSnapshot: lineItems,
        createdAtIso: now.toIso8601String(),
      );
      final bytes = await BoxHandReceiptPdfGenerator.buildPdfBytes(
        record: record,
        thumbnails: thumbPairs,
      );
      await BoxHandReceiptPdfGenerator.printReceipt(
        bytes: bytes,
        receiptNumber: record.receiptNumber,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not build Box Hand Receipt: $e')),
      );
    }
  }

  Future<void> _printBoxSummaryLabel() async {
    try {
      final batchId = _batchId ?? 'pending';
      final sessionLabel = _sessionCtrl.text.trim().isNotEmpty
          ? _sessionCtrl.text.trim()
          : (_activeSummaryLabel() ?? 'SD Card Batch');
      final bytes = await LotCardPdfGenerator.buildBatchSummary4x6Pdf(
        batchId: batchId,
        sessionLabel: sessionLabel,
        locationLabel: _locationCtrl.text.trim(),
        lots: _lots,
        items: _items,
      );
      await LotCardPdfGenerator.printWithExactFormat(
        bytes: bytes,
        format: LotCardPdfGenerator.pageFormatFor(LotLabelFormat.thermal4x6),
        jobName: 'Box_Summary_$batchId',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not print 4"x6" summary label: $e')),
      );
    }
  }

  String? _activeSummaryLabel() {
    final id = _batchId;
    if (id == null) return null;
    for (final b in _recentBatches) {
      if (b.batchId == id && b.sessionLabel.trim().isNotEmpty) {
        return b.sessionLabel.trim();
      }
    }
    return null;
  }

  // ── STEP 4: DOWNLOAD BACKUP & SAVE TO COLLECTION ──────────────────────────

  Widget _buildStep4BackupAndSave() {
    final checkedCount = _items.where((i) => !i.excludedFromCommit).length;
    final isFreeTier = _dailyQuota != null && _dailyQuota!.uploadLimit <= 50;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Always-unlocked exports FIRST
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '1. Download Your Backup Copies (Always Free)',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: _kInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Every item includes its physical Lot Number (e.g., 4a) and original SD card photo filenames '
                      '(e.g., IMG_0010.JPG) so your spreadsheet always matches your bags and boxes.',
                      style: TextStyle(fontSize: 15, color: _kMuted),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        FilledButton.icon(
                          key: const Key('sd_download_csv_btn'),
                          onPressed: _busy ? null : () => _downloadExport('csv'),
                          icon: const Icon(Icons.table_chart_outlined),
                          label: const Text(
                            'Download Excel Spreadsheet (CSV)',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF065F46),
                            minimumSize: const Size(260, 54),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('sd_download_json_btn'),
                          onPressed: _busy ? null : () => _downloadExport('json'),
                          icon: const Icon(Icons.data_object),
                          label: const Text(
                            'Download Full Backup (JSON)',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(240, 54),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('sd_lot_print_box_summary_btn'),
                          onPressed: _busy ? null : _printBoxSummaryLabel,
                          icon: const Icon(Icons.print_outlined),
                          label: const Text(
                            'Print 4"x6" Box Summary Label',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(240, 54),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('sd_print_hand_receipt_btn'),
                          onPressed: (_busy || _items.isEmpty) ? null : _printBatchHandReceipt,
                          icon: const Icon(Icons.assignment_outlined),
                          label: const Text(
                            'Print Box Hand Receipt (8.5" x 11")',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(260, 54),
                          ),
                        ),
                      ],
                    ),
                    if (_lastExportMessage != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _lastExportMessage!,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _kGreenText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Direct Save to Collection
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '2. Save Checked Items to Your Collection',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: _kInk,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Coins, Paper Currency, and Other Collectibles (Stamps, Glass, Postcards, Art) are filed '
                      'automatically into their proper sections with your high-res SD photos attached. '
                      'Existing items and Storage Locations are never overwritten.',
                      style: TextStyle(fontSize: 15, color: _kMuted),
                    ),
                    if (isFreeTier) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _kAmberBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: _kAmberBorder),
                        ),
                        child: const Text(
                          'Your Free plan keeps your oldest 10 coins open and safely locks extras until upgrade '
                          '— download your full spreadsheet backup above anytime!',
                          style: TextStyle(fontSize: 14, color: _kInk),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _applySessionLocationIfBlank,
                        onChanged: (v) =>
                            setState(() => _applySessionLocationIfBlank = v),
                        title: const Text(
                          'Fill blank Storage Location with Session Location',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Off by default — only fills new items when turned on.',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const Key('sd_commit_btn'),
                        onPressed:
                            (_busy || checkedCount == 0) ? null : _commitCheckedItems,
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(
                          'Save $checkedCount Checked Items to My Collection',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: _kPrimary,
                          minimumSize: const Size(double.infinity, 56),
                        ),
                      ),
                    ),
                    if (_commitResult != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _kGreenBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _kGreenText),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Saved ${_commitResult!.committedCount} new item(s) cleanly!',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: _kGreenText,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Coins: ${_commitResult!.coinsWritten} · '
                              'Paper Currency: ${_commitResult!.currencyWritten} · '
                              'Other Collectibles: ${_commitResult!.worldItemsWritten}',
                              style: const TextStyle(fontSize: 15, color: _kInk),
                            ),
                            if (_commitResult!.lockedOverflowCount > 0) ...[
                              const SizedBox(height: 6),
                              Text(
                                '${_commitResult!.lockedOverflowCount} extra coin(s) are safely stored and locked under the Free 10-coin limit until you upgrade. Nothing is lost.',
                                style: const TextStyle(fontSize: 14, color: _kInk),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => setState(() => _step = 2),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Back to Item Review'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(180, 48)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
