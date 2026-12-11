import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../services/auth_service.dart';
import '../services/manual_coin_store.dart';
import '../services/owner_photo_uploader.dart';
import '../services/camera_capture_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../widgets/add_coin_manual_form.dart';
import '../widgets/extraction_success_dialog.dart';
import '../services/wishlist_service.dart';
import '../models/coin_model.dart';
import '../utils/mint_helpers.dart';
import '../services/pcgs_import_service.dart';
import '../services/backup_export_service.dart';
import '../services/batch_valuation_service.dart';
import '../utils/sold_item.dart';
import '../services/coin_data_normalizer.dart';
import '../widgets/roll_entry_dialog.dart';
import '../widgets/morgan_guide_flow.dart';
import '../widgets/upgrade_prompt_dialog.dart';
import 'public_info_screens.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants.dart';
import '../theme/numista_theme.dart';
import '../services/http_auth_client.dart';
import '../utils/platform_gate.dart';
import '../services/hardware_service.dart';
import '../services/morgan_screen_state_registry.dart';
import '../services/camera_recovery_service.dart';
import '../services/guest_seed_service.dart';
import '../utils/numista_error_helper.dart';
import '../utils/collection_item_labels.dart';
import '../config/ai_config.dart';
import '../services/lot_card_pdf_generator.dart';
import 'sd_card_lot_batch_screen.dart';

/// Camera failures should tell the user they can upload a photo instead.
String cameraErrorWithUploadHint(String message) {
  final trimmed = message.trim();
  if (trimmed.toLowerCase().contains('upload')) return trimmed;
  if (trimmed.isEmpty) {
    return 'No camera found on this device — upload a photo file instead.';
  }
  return '$trimmed Upload a photo file instead.';
}

/// Builds the path for the bulk import add_coins.html page, passing ?mode=, ?from=, and ?api= if non-standard.
String buildAddCoinsHtmlPath(
  String email, {
  String apiBase = kApiBaseUrl,
  String? mode,
  String? from,
}) {
  const liveBackend = 'https://numista-backend-568985927038.us-central1.run.app';
  final params = <String>[];
  if (email.trim().isNotEmpty) {
    params.add('email=${Uri.encodeComponent(email)}');
  }
  if (mode != null && mode.isNotEmpty) {
    params.add('mode=${Uri.encodeComponent(mode)}');
  }
  if (from != null && from.isNotEmpty) {
    params.add('from=${Uri.encodeComponent(from)}');
  }
  if (apiBase != liveBackend) {
    params.add('api=${Uri.encodeComponent(apiBase)}');
  }
  return '/add_coins.html${params.isEmpty ? '' : '?${params.join('&')}'}';
}

class AddCoinsHub extends StatefulWidget {
  @visibleForTesting
  static Map<String, dynamic> buildSkuCoinDoc(Map<String, dynamic> data, String itemSku) {
    final isSetItem = data['item_type'] == 'set';
    final coinDoc = <String, dynamic>{
      'source': 'manual_sku',
      'sku': itemSku,
      'mint_product_id': itemSku,
      'Added': FieldValue.serverTimestamp(),
      'created_at': FieldValue.serverTimestamp(),
      'committed_at': FieldValue.serverTimestamp(),
      'deep_dive_status': 'PENDING',
      'is_demo': false,
      'is_demo_cleared': false,
    };

    if (isSetItem) {
      coinDoc.addAll({
        'set_id': data['set_id'] ?? '',
        'item_type': 'set',
        'is_set': true,
        'kept_as_set': true,
        'set_broken_up': false,
        'Year': data['year']?.toString() ?? '',
        'Country': 'USA',
        'Denomination': 'Set',
        'Condition': 'Uncirculated',
        'Quantity': 1,
        'name': data['name'] ?? '',
        'Program/Series': data['program'] ?? data['program_series'] ?? '',
        'Theme/Subject': data['description'] ?? '',
      });
    } else {
      coinDoc.addAll({
        'Year': data['year']?.toString() ?? '',
        'Mint Mark': data['mint_mark'] ?? '',
        'Denomination': data['denomination'] ?? '',
        'Program/Series': data['program_series'] ?? '',
        'Theme/Subject': data['description'] ?? '',
        'Condition': data['implied_condition'] ?? 'Uncirculated',
        'Quantity': 1,
        'Country': 'United States',
        'item_type': 'coin',
      });
    }
    return coinDoc;
  }

  final Function(String)? onNavigate;
  final String? initialTabName;
  final bool showCertFullScreen;
  final bool showManualFullScreen;
  final bool showCameraFullScreen;
  final bool showAddAnotherConfirm;
  final Map<String, dynamic>? initialCoinPreset;
  final String? initialCamError;
  final Map<String, dynamic>? initialCamResult;

  const AddCoinsHub({
    super.key,
    this.onNavigate,
    this.initialTabName,
    this.showCertFullScreen = false,
    this.showManualFullScreen = false,
    this.showCameraFullScreen = false,
    this.showAddAnotherConfirm = false,
    this.initialCoinPreset,
    this.initialCamError,
    this.initialCamResult,
  });

  @visibleForTesting
  static EdgeInsets floatingSnackBarMargin(BuildContext context) => _AddCoinsHubState._floatingSnackBarMargin(context);

  /// When set, manual add uses this store instead of Firestore `.add`.
  @visibleForTesting
  static ManualCoinStore? debugManualCoinStore;

  @override
  State<AddCoinsHub> createState() => _AddCoinsHubState();
}

@visibleForTesting
const Map<String, Map<String, dynamic>> kFallbackUsMintSkus = {
  '26EA': {
    'sku': '26EA',
    'name': 'American Silver Eagle Proof',
    'program_series': 'American Silver Eagle',
    'year': '2026',
    'item_type': 'coin',
  },
  '26XE': {
    'sku': '26XE',
    'name': 'Morgan Dollar Enhanced Uncirculated',
    'program_series': 'Morgan and Peace Silver Dollars',
    'year': '2026',
    'item_type': 'coin',
  },
  '26XL': {
    'sku': '26XL',
    'name': 'Peace Dollar Reverse Proof',
    'program_series': 'Morgan and Peace Silver Dollars',
    'year': '2026',
    'item_type': 'coin',
  },
  '26XH': {
    'sku': '26XH',
    'name': 'Peace Dollar Uncirculated',
    'program_series': 'Morgan and Peace Silver Dollars',
    'year': '2026',
    'item_type': 'coin',
  },
  '26XF': {
    'sku': '26XF',
    'name': 'Morgan Dollar Proof',
    'program_series': 'Morgan and Peace Silver Dollars',
    'year': '2026',
    'item_type': 'coin',
  },
  '26GC': {
    'sku': '26GC',
    'name': 'American Innovation \$1 Proof Set',
    'program_series': 'American Innovation \$1 Coins',
    'year': '2026',
    'item_type': 'set',
  },
  '26SQRP': {
    'sku': '26SQRP',
    'name': '2026 Semiquincentennial President Donald J. Trump \$1 Coin 25-Coin Roll',
    'program_series': 'Presidential \$1 Coins',
    'year': '2026',
    'item_type': 'coin',
  },
  '26RG': {
    'sku': '26RG',
    'name': '2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set',
    'title': '2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set',
    'program_series': 'Proof Sets',
    'theme_subject': '2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set',
    'strike_type': 'Proof',
    'implied_condition': 'Proof',
    'year': '2026',
    'item_type': 'set',
    'thumbnail_url': 'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26rg_b.webp',
    'image_url': 'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26rg_b.webp',
    'image_url_obverse': 'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26rg_b.webp',
  },
  '23RG': {
    'sku': '23RG',
    'name': '2023 Clad Proof Set',
    'program_series': 'Proof Sets',
    'year': '2023',
    'item_type': 'set',
  },
  '26RH': {
    'sku': '26RH',
    'name': 'Silver Proof Set',
    'program_series': 'Proof Sets',
    'year': '2026',
    'item_type': 'set',
  },
  '23RH': {
    'sku': '23RH',
    'name': '2023 Silver Proof Set',
    'program_series': 'Proof Sets',
    'year': '2023',
    'item_type': 'set',
  },
};
const _kFallbackUsMintSkus = kFallbackUsMintSkus;

class _AddCoinsHubState extends State<AddCoinsHub> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final ScrollController _nestedScrollController = ScrollController();
  bool _isProcessing = false;
  bool _showMoreWays = false;
  // ignore: prefer_final_fields
  double _processingProgress = 0;
  // ignore: prefer_final_fields
  String _statusMessage = '';



  // PCGS Import state
  final _pcgsTokenCtrl     = TextEditingController();
  final _pcgsCertCtrl      = TextEditingController();  // bulk import
  final _pcgsSingleCtrl    = TextEditingController();  // single cert lookup
  bool   _pcgsTokenSaved   = false;
  bool   _hasPlatformToken = false;  // true = platform token exists, user needs nothing
  bool   _isLoadingToken   = true;
  bool   _showAdvancedToken = false;  // collapsed by default
  bool   _pcgsImporting    = false;
  double _pcgsProgress     = 0;
  String _pcgsStatusMsg    = '';
  PcgsImportResult? _pcgsLastResult;
  // Single-cert lookup result
  Map<String, dynamic>? _pcgsLookupResult;
  bool   _pcgsLookupLoading = false;
  String _pcgsLookupError   = '';
  bool   _pcgsSingleAdding  = false;

  // ─── Unified Cert Lookup state (PCGS / NGC / CAC) ────────────────────────
  // Grader selection: null = auto-detect from number format
  String? _certGrader;   // 'PCGS' | 'NGC' | 'CAC' | null (auto)
  // Manual-entry fallback controllers (used for NGC & CAC, which have no public API)
  final _certManualCoinName  = TextEditingController();
  final _certManualYear      = TextEditingController();
  final _certManualGrade     = TextEditingController();
  final _certManualDenom     = TextEditingController();
  final _certManualMint      = TextEditingController();
  final _certManualNotes     = TextEditingController();
  bool   _certManualSaving   = false;
  // Confirm-before-save state: holds the result data pending user confirmation
  Map<String, dynamic>? _certPendingConfirm;
  // Slab photo scan result (stays on screen until user acts)
  String? _scanResultText;
  String? _scanResultGrader;
  String? _scanErrorMsg;
  String? _scanErrorType;
  bool _photoScanBanner = false;
  String? _photoScanBannerHint;
  // ignore: unused_field
  String? _photoScanTypedCert; // set when photo cert # differs from typed cert #
  final FocusNode _pcgsSingleFocusNode = FocusNode();

  // ─── Excel import state ─────────────────────────────────────────────────
  final _importNameCtrl = TextEditingController();

  // ─── SKU Import state ───────────────────────────────────────────────────
  final _skuCtrl = TextEditingController();
  String _skuRetailer = 'US Mint';
  bool _skuSearching = false;
  Map<String, dynamic>? _skuSearchResult;
  int _skuQty = 1;
  String _skuError = '';

  // ─── AI Photo ID state ───────────────────────────────────────────────────
  final _picYear    = TextEditingController();
  final _picDenom   = TextEditingController();
  final _picSeries  = TextEditingController();
  final _picTheme   = TextEditingController();
  final _picMint    = TextEditingController();
  final _picGrade   = TextEditingController();
  final _picMetal   = TextEditingController();
  final _picVariety = TextEditingController();
  final _picCost    = TextEditingController();
  final _picStorage = TextEditingController();
  final _picNotes   = TextEditingController();
  final _picGradingService = TextEditingController();
  final _picCertNum = TextEditingController();

  // ─── Quick Camera Scanner State ───────────────────────────────────────────
  Uint8List? _camObverseBytes;
  Uint8List? _camReverseBytes;
  String? _camObverseName;
  String? _camReverseName;
  bool _camLoading = false;
  String? _camError;
  Map<String, dynamic>? _camResult;
  bool _camSaving = false;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  // Backend API URL

  @override
  void initState() {
    super.initState();
    MorganScreenStateRegistry.instance.markScreenHydrated(
      route: 'Add New Coins',
      hydrated: true,
      targets: [
        MorganUiTarget(
          id: 'btn_open_bulk_import',
          label: 'Upload an invoice or bulk file',
          isEnabled: true,
          onInvoke: ([_]) async => _launchBulkImporter(),
        ),
        MorganUiTarget(
          id: 'open_file_picker',
          label: 'Pick invoice or photo file',
          isEnabled: true,
          onInvoke: ([_]) async => _launchBulkImporter(),
        ),
      ],
    );
    if (widget.initialCamError != null) {
      _camError = widget.initialCamError;
    }
    if (widget.initialCamResult != null) {
      _camResult = widget.initialCamResult;
    }
    int initialIdx = 0;
    // ITEM 9: Tab order — upload (spreadsheet/invoice) is tab 0 (first/default).
    // Priority: batch import → AI photo → manual → cert (PCGS/NGC/CAC) → SKU → roll → world → set.
    if (isNativePhone) {
      CameraRecoveryService.retrieveLostData().then((recovered) {
        if (recovered != null && mounted) {
          setState(() {
            _camObverseBytes = recovered.bytes;
            _camObverseName = recovered.name;
            _showMoreWays = true;
            _tabController.animateTo(1);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Recovered camera photo from previous capture!'),
              backgroundColor: Color(0xFF10B981),
            ),
          );
        }
      });
    }

    if (widget.initialCoinPreset != null && !widget.showAddAnotherConfirm) {
      _showMoreWays = true;
      initialIdx = 3;
      final preset = widget.initialCoinPreset!;
      final name = preset['name']?.toString() ?? '';
      final year = preset['year']?.toString() ?? '';
      final displayName = name.contains('||')
          ? name.split('||').where((s) => s.isNotEmpty).join(' ')
          : name;
      _certManualCoinName.text = displayName;
      if (year.isNotEmpty) {
        _certManualYear.text = year;
      }
      final mint = (preset['mint'] ?? preset['mintMark'])?.toString() ?? '';
      if (mint.isNotEmpty) {
        _certManualMint.text = mint;
      }
      final certNo = preset['certNo']?.toString() ?? '';
      if (certNo.isNotEmpty) {
        final grader = preset['grader']?.toString() ?? 'NGC';
        _certPendingConfirm = {
          '_grader': grader,
          'certNo': certNo,
        };
      }
    } else if (widget.initialTabName != null) {
      _showMoreWays = true;
      switch (widget.initialTabName) {
        case 'upload':
          initialIdx = 0;
          break;
        case 'camera':
        case 'webcam':
          initialIdx = 1;
          break;
        case 'manual':
          initialIdx = 2;
          break;
        case 'sku':
          initialIdx = 3;
          break;
        case 'roll':
          initialIdx = 4;
          break;
        case 'world':
          initialIdx = 5;
          break;
        case 'set':
          initialIdx = 6;
          break;
        default:
          initialIdx = 0;
      }

    }
    _tabController = TabController(
      length: 7,
      vsync: this,
      initialIndex: initialIdx,
    );
    _loadSavedPcgsToken();
  }

  @override
  void dispose() {
    _nestedScrollController.dispose();
    _tabController.dispose();
    _pcgsTokenCtrl.dispose();
    _pcgsCertCtrl.dispose();
    _pcgsSingleCtrl.dispose();
    _importNameCtrl.dispose();
    _skuCtrl.dispose();
    _mintSetNameCtrl.dispose();
    _mintSetCostCtrl.dispose();
    _mintSetDateCtrl.dispose();
    _mintSetRetailerCtrl.dispose();
    _picYear.dispose();   _picDenom.dispose();   _picSeries.dispose();
    _picTheme.dispose();  _picMint.dispose();    _picGrade.dispose();
    _picMetal.dispose();  _picVariety.dispose(); _picCost.dispose();
    _picStorage.dispose(); _picNotes.dispose();
    _picGradingService.dispose(); _picCertNum.dispose();
    // NGC/CAC manual-entry controllers
    _certManualCoinName.dispose();
    _certManualYear.dispose();
    _certManualGrade.dispose();
    _certManualDenom.dispose();
    _certManualMint.dispose();
    _certManualNotes.dispose();
    _pcgsSingleFocusNode.dispose();
    super.dispose();
  }


  Future<void> _loadSavedPcgsToken() async {
    try {
      // Check for platform token first — if it exists, users need no setup at all.
      final hasPlatform = await PcgsImportService.hasPlatformToken();
      if (hasPlatform) {
        if (mounted) {
          setState(() {
            _hasPlatformToken = true;
            _pcgsTokenSaved   = true;  // enables Verify button immediately
            _isLoadingToken   = false;
          });
        }
        return;
      }
      // No platform token — fall back to checking the user's personal token.
      final token = await PcgsImportService.getToken();
      if (mounted) {
        setState(() {
          _isLoadingToken = false;
          if (token != null) {
            _pcgsTokenCtrl.text = token;
            _pcgsTokenSaved = true;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingToken = false);
      }
    }
  }

  // ─── Automated Ingestion Logic ───────────────────────────────────────────


  void _showPhotoSavedDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PhotoIdSavedDialog(
        onViewCollection: widget.onNavigate == null
            ? null
            : () => widget.onNavigate!('My Collection'),
      ),
    );
  }

  // Review Hub only. Nothing in this screen sends items there today
  // (spreadsheet and invoice import use add_coins.html). Direct saves use
  // _showPhotoSavedDialog.
  // ignore: unused_element
  void _showSuccessDialog(int totalItems) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => ExtractionSuccessDialog(
        count: totalItems,
        onGoToReview: () {
          if (widget.onNavigate != null) {
            widget.onNavigate!('Review Hub');
          }
        },
      ),
    );
  }

  /// Used ONLY for Manual Entry — shows a snackbar since the coin is
  /// saved directly to the collection (not sent to the Review Hub).
  static Future<bool> _checkAttributeDuplicate(Map<String, dynamic> coinData) async {
    try {
      final year = (coinData['Year'] ?? coinData['year'] ?? '').toString().trim();
      final mint = MintHelpers.readMintMark(coinData);
      final rawDenom = (coinData['Denomination'] ?? coinData['denomination'] ?? '').toString().trim();
      if (year.isEmpty || rawDenom.isEmpty) return false;
      final normDenom = rawDenom.replaceAll(RegExp(r'^\$'), '').trim();
      final denomVariants = {rawDenom, normDenom, '\$$normDenom'}.where((s) => s.isNotEmpty).toList();

      final col = FirebaseFirestore.instance.collection(AuthService.coinsPath);
      final base = col
          .where('Year', isEqualTo: year)
          .where('Denomination', whereIn: denomVariants);

      // R3: over-fetch and ignore Sold items so a previously sold coin does not flag a new copy as duplicate.
      final canonicalMatches = mint.isEmpty
          ? [
              await base.where('mint_mark', isEqualTo: '').limit(5).get(),
              await base.where('mint_mark', isNull: true).limit(5).get(),
            ]
          : [await base.where('mint_mark', isEqualTo: mint).limit(5).get()];
      if (canonicalMatches.any((s) => s.docs.any((d) => !isInactiveCollectionItem(d.data())))) return true;

      final legacyMatches = mint.isEmpty
          ? [
              await base.where('Mint Mark', isEqualTo: '').limit(5).get(),
              await base.where('Mint Mark', isNull: true).limit(5).get(),
            ]
          : [await base.where('Mint Mark', isEqualTo: mint).limit(5).get()];
      return legacyMatches.any((s) => s.docs.any((d) => !isInactiveCollectionItem(d.data())));
    } catch (_) {
      return false;
    }
  }

  void _showManualAddedSnackbar({bool isDuplicate = false}) {
    if (!mounted) return;
    final sw = MediaQuery.of(context).size.width;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(bottom: 24, right: 16, left: sw > 440 ? sw - 416 : 16),
        content: Row(children: [
          Icon(isDuplicate ? Icons.warning_amber_rounded : Icons.check_circle, color: Colors.white, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isDuplicate ? 'Added 1 coin, flagged as possible duplicate' : 'Coin added to My Collection!',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ]),
        backgroundColor: isDuplicate ? Colors.amber[800] : const Color(0xFF22C55E),
        duration: const Duration(seconds: 3),
        action: SnackBarAction(
          label: 'View Collection',
          textColor: Colors.white,
          onPressed: () {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            if (widget.onNavigate != null) widget.onNavigate!('My Collection');
          },
        ),
      ),
    );
  }

  void _showWishlistMatchPrompt(WishlistItem item) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1E293B) : Colors.white,
        title: Text('Matched Wishlist Item!', style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF0F172A))),
        content: Text('This coin matches an item on your Wishlist. Would you like to remove it from your Wishlist now?', style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white70 : const Color(0xFF5A5C69))),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _showPhotoSavedDialog();
            },
            child: Text('Keep on Wishlist', style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white54 : const Color(0xFF5A5C69))),
          ),
          ElevatedButton(
            onPressed: () async {
              final navigator = Navigator.of(context);
              await WishlistService.removeFromWishlist(item.id);
              if (mounted) {
                navigator.pop();
                _showPhotoSavedDialog();
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF63366)),
            child: const Text('Remove & Continue', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildAddAnotherConfirmCard() {
    final preset = widget.initialCoinPreset ?? {};
    final rawName = (preset['name'] ?? '').toString();
    final displayName = rawName.contains('||')
        ? rawName.split('||').where((s) => s.isNotEmpty).join(' ')
        : rawName;
    final year = (preset['year'] ?? '').toString();
    final mint = (preset['mint'] ?? '').toString();

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD1FAE5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.add_circle_outline, color: Color(0xFF065F46), size: 24),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Confirm Coin Details',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Divider(height: 1, color: Color(0xFFE2E8F0)),
                  const SizedBox(height: 20),
                  // Coin name
                  Text(
                    displayName.isNotEmpty ? displayName : 'Unknown Coin',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Year & Mint details
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Year: ',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                            Text(
                              year.isNotEmpty ? year : 'N/A',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text(
                              'Mint: ',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                            Text(
                              mint.isNotEmpty ? mint : 'None / Philadelphia',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Primary 56px Save button
                  ElevatedButton(
                    onPressed: _isProcessing ? null : _saveAddAnotherCoin,
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 56),
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _isProcessing
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                          )
                        : const Text(
                            'Save to My Collection',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                  ),
                  const SizedBox(height: 12),
                  // Secondary text button
                  Center(
                    child: TextButton(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AddCoinsHub(
                              showCertFullScreen: true,
                              initialCoinPreset: widget.initialCoinPreset,
                            ),
                          ),
                        );
                      },
                      child: const Text(
                        'Has a slab cert # instead',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveAddAnotherCoin() async {
    final preset = widget.initialCoinPreset ?? {};
    final rawName = (preset['name'] ?? '').toString();
    final displayName = rawName.contains('||')
        ? rawName.split('||').where((s) => s.isNotEmpty).join(' ')
        : rawName;
    final year = (preset['year'] ?? '').toString();
    final mint = (preset['mint'] ?? '').toString();
    final grade = (preset['Grade'] ?? preset['grade'] ?? '').toString().trim();
    final condition = (preset['Condition'] ?? preset['condition'] ?? '').toString().trim();
    final effectiveCond = condition.isNotEmpty && condition != 'Ungraded'
        ? condition
        : (grade.isNotEmpty ? grade : (condition.isNotEmpty ? condition : 'Ungraded'));
    final effectiveGrade = grade.isNotEmpty ? grade : (effectiveCond != 'Ungraded' ? effectiveCond : '');
    final grader = (preset['grader'] ?? preset['Grading Service'] ?? preset['grading_service'] ?? '').toString().trim();
    final certNo = (preset['certNo'] ?? preset['Certification Number'] ?? preset['cert_number'] ?? preset['Cert #'] ?? '').toString().trim();
    final denom = (preset['Denomination'] ?? preset['denomination'] ?? '').toString().trim();
    final resolvedMint = MintHelpers.resolveTwoFieldMint(
      rawMintMark: mint,
      year: year,
      series: displayName,
      denomination: denom,
    );

    setState(() => _isProcessing = true);
    try {
      final coinDoc = <String, dynamic>{
        'CoinName': displayName,
        'Theme/Subject': displayName,
        'Year': year,
        'mint': resolvedMint.mint,
        'mint_mark': resolvedMint.mintMark,
        'Mint Mark': resolvedMint.mintMark,
        'Condition': effectiveCond,
        'condition': effectiveCond,
        if (effectiveGrade.isNotEmpty) 'Grade': effectiveGrade,
        if (effectiveGrade.isNotEmpty) 'grade': effectiveGrade,
        if (grader.isNotEmpty) 'grader': grader,
        if (grader.isNotEmpty) 'Grading Service': grader,
        if (grader.isNotEmpty) 'grading_service': grader,
        if (certNo.isNotEmpty) 'certNo': certNo,
        if (certNo.isNotEmpty) 'cert_number': certNo,
        if (certNo.isNotEmpty) 'Certification Number': certNo,
        if (denom.isNotEmpty) 'Denomination': denom,
        'Quantity': 1,
        'Country': (preset['Country'] ?? preset['country'] ?? 'United States').toString(),
        'source': 'manual',
        'Added': FieldValue.serverTimestamp(),
        'is_demo': false,
        'is_demo_cleared': false,
      };

      final normalizedDoc = CoinDataNormalizer.normalizeCoinMap(coinDoc)
        ..['_norm_v2'] = true;

      final isDupe = await _checkAttributeDuplicate(normalizedDoc);
      if (isDupe) {
        normalizedDoc['possible_duplicate'] = true;
        normalizedDoc['duplicate_flag'] = 'Attribute match (Year, Mint, Denomination)';
      }

      final docRef = await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .add(normalizedDoc);

      BatchValuationService.instance.enqueueSingleCoin(
        AuthService.userEmail,
        docRef.id,
        normalizedDoc,
      );

      if (!mounted) return;
      setState(() => _isProcessing = false);

      final sw = MediaQuery.of(context).size.width;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(bottom: 24, right: 16, left: sw > 440 ? sw - 416 : 16),
        duration: const Duration(seconds: 3),
        content: Text(isDupe ? 'Added 1 coin, flagged as possible duplicate' : '✅ Coin added to your collection!'),
        backgroundColor: isDupe ? Colors.amber[800]! : const Color(0xFF10B981),
        action: widget.onNavigate != null
            ? SnackBarAction(
                label: 'View',
                textColor: Colors.white,
                onPressed: () {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  widget.onNavigate!('My Collection');
                },
              )
            : null,
      ));
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Failed to save coin. Please try again.')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // ─── UI Builders ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (widget.showAddAnotherConfirm) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Add another copy'),
          leading: const BackButton(),
        ),
        body: _buildAddAnotherConfirmCard(),
      );
    }

    if (widget.showCertFullScreen ||
        (widget.initialTabName != null &&
            ['cert', 'pcgs', 'ngc', 'cac']
                .contains(widget.initialTabName!.toLowerCase()))) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Add by Cert #'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back to Add hub',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              if (widget.onNavigate != null) {
                widget.onNavigate!('Add New Coins');
              } else {
                Navigator.pop(context);
              }
            },
          ),
        ),
        body: _buildCertLookupTab(),
      );
    }

    if (widget.showManualFullScreen) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Add Coin Manually'),
          leading: const BackButton(),
        ),
        body: _buildManualEntryTab(),
      );
    }

    if (widget.showCameraFullScreen) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('AI Photo Identification'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back to Add hub',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              if (widget.onNavigate != null) {
                widget.onNavigate!('Add New Coins');
              } else {
                Navigator.pop(context);
              }
            },
          ),
        ),
        body: _buildCameraScannerTab(),
      );
    }

    final entryCards = [
      _buildHeader(context),
      // ── P7 FIX: Cert lookup is TOP LEVEL — always visible ───────────────
      _QuickAddCard(
        icon: Icons.verified_outlined,
        label: 'Add by Cert # (PCGS / NGC / CAC)',
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AddCoinsHub(
                showCertFullScreen: true,
                initialCoinPreset: widget.initialCoinPreset,
              ),
            ),
          );
        },
      ),
      _QuickAddCard(
        icon: Icons.camera_alt_outlined,
        label: 'Take a photo',
        onTap: () {
          if (widget.onNavigate != null) {
            widget.onNavigate!('Take a photo');
          } else {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AddCoinsHub(
                  showCameraFullScreen: true,
                  initialCoinPreset: widget.initialCoinPreset,
                ),
              ),
            );
          }
        },
      ),
      _QuickAddCard(
        icon: Icons.keyboard_outlined,
        label: 'Type it in',
        onTap: () {
          // NOTE: This creates a new AddCoinsHub State on every 'Type it in' tap.
          // Text typed during a visit is lost on Back+re-enter (expected — each visit is fresh).
          // The FT 'first char dropped' bug was investigated in V8.6: see GEMINI38_REVIEW.
          // Within a single visit, controllers in _AddCoinManualFormState prevent rebuild loss.
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AddCoinsHub(
                showManualFullScreen: true,
                initialCoinPreset: widget.initialCoinPreset,
              ),
            ),
          );
        },
      ),
      _QuickAddCard(
        key: const Key('add_coins_upload_invoice_card'),
        icon: Icons.upload_file_outlined,
        label: 'Upload an invoice',
        onTap: () => _launchBulkImporter(mode: 'invoice'),
      ),
      if (!isNativePhone)
        Semantics(
          identifier: 'morgan_add_coins_microscope_card',
          button: true,
          label: 'USB Microscope Scanner',
          child: _QuickAddCard(
            icon: Icons.biotech_rounded,
            label: 'USB Microscope Scanner',
            onTap: () {
              HardwareService.setMicroscopeConfigured(true);
              widget.onNavigate?.call('Microscope Scanner');
            },
          ),
        ),
      if (AiConfig.sdLotBatchEnabled)
        _QuickAddCard(
          key: const Key('add_coins_sd_lot_quick_card'),
          icon: Icons.sd_card_outlined,
          label: 'Upload SD Card Photos (Lot Cards)',
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SdCardLotBatchScreen(),
              ),
            );
          },
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _showMoreWays = !_showMoreWays),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 160),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(_showMoreWays ? Icons.expand_less : Icons.expand_more, size: 20, color: const Color(0xFF2563EB)),
                      const SizedBox(width: 8),
                      Text(
                        _showMoreWays ? 'Fewer ways to add' : 'More ways to add',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF2563EB)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ];

    if (!_showMoreWays) {
      return SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(0, 0, 0, isNativePhone ? 88 : 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: entryCards,
          ),
        ),
      );
    }

    // The short list is not in this tree. The tab panel replaces it.
    return SafeArea(
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('back_to_short_add_list'),
                  onPressed: () => setState(() => _showMoreWays = false),
                  icon: const Icon(Icons.arrow_back, size: 20),
                  label: const Text('Fewer ways to add'),
                ),
              ),
              _buildTabBar(),
              Expanded(
                child: TabBarView(
              controller: _tabController,
              children: [
                // ITEM 9: Tab order matches priority: upload → camera → manual → cert → sku → roll → world → set
                _buildUploadFilesTab(),
                _buildCameraScannerTab(),
                Builder(
                  builder: (ctx) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.push(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => AddCoinsHub(
                          showManualFullScreen: true,
                          initialCoinPreset: widget.initialCoinPreset,
                        ),
                      ),
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.keyboard_outlined, size: 48, color: Color(0xFF64748B)),
                            const SizedBox(height: 16),
                            const Text(
                              'Type it in',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Open the manual entry form to enter full details for your coin.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 18, color: Color(0xFF64748B)),
                            ),
                            const SizedBox(height: 24),
                            ElevatedButton.icon(
                              onPressed: () => Navigator.push(
                                ctx,
                                MaterialPageRoute(
                                  builder: (_) => AddCoinsHub(
                                    showManualFullScreen: true,
                                    initialCoinPreset: widget.initialCoinPreset,
                                  ),
                                ),
                              ),
                              icon: const Icon(Icons.open_in_new, size: 16),
                              label: const Text('Open Manual Entry', style: TextStyle(fontSize: 18)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF3B82F6),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // NET-585: 'Cert Lookup' tab removed — Add by Cert # lives uniquely as top-level card (SS4 dedupe)
                _buildSkuImportTab(),
                _buildRollEntryTab(),
                _buildWorldItemsTab(),
                _buildMintSetTab(),
              ],
                ),
              ),
            ],
          ),
          if (_isProcessing) _buildProcessingOverlay(),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 600;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          isNarrow ? 12 : 20, isNarrow ? 12 : 16, isNarrow ? 12 : 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add New Coins',
            style: TextStyle(
                fontSize: isNarrow ? 22 : 32,
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
                color: const Color(0xFF31333F)),
          ),
          Text(
            'Choose an entry method to expand your collection.',
            style: TextStyle(
                color: const Color(0xFF64748B),
                fontSize: isNarrow ? 13 : 16)),
        ],
      ),
    );
  }

  void _scrollTabsIntoView() {
    if (!_nestedScrollController.hasClients) return;
    final maxScroll = _nestedScrollController.position.maxScrollExtent;
    if (maxScroll > 0) {
      _nestedScrollController.animateTo(
        maxScroll,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 32),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE2E6E9), width: 1)),
      ),
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        onTap: (_) => _scrollTabsIntoView(),
        labelColor: const Color(0xFFF63366),
        unselectedLabelColor: const Color(0xFF64748B),
        indicatorColor: const Color(0xFFF63366),
        indicatorWeight: 3,
        tabs: const [
          Tab(text: 'Upload Files',           icon: Icon(Icons.upload_file_outlined,  size: 20)),
          Tab(text: 'AI Photo ID',            icon: Icon(Icons.photo_camera_outlined, size: 20)),
          Tab(text: 'Manual Entry',           icon: Icon(Icons.edit_note,             size: 20)),
          // NET-585: 'Cert Lookup' deduplicated from tab bar to show Add by Cert only once (SS4 dedupe)
          Tab(text: 'Add by SKU',             icon: Icon(Icons.qr_code,               size: 20)),
          Tab(text: 'Roll/Jar/Batch',         icon: Icon(Icons.currency_exchange,     size: 20)),
          Tab(text: 'World & Specialty',      icon: Icon(Icons.language_rounded,      size: 20)),
          Tab(text: 'Mint Set',               icon: Icon(Icons.collections_bookmark,  size: 20)),

        ],
      ),
    );
  }


  Future<void> _launchBulkImporter({String? mode}) async {
    final guideState = MorganGuideService.current.value;
    if (guideState?.guide.id == 'guide_invoice' && guideState?.step == 0) {
      MorganGuideService.next();
    }
    final email = AuthService.userEmail;
    final path  = buildAddCoinsHtmlPath(email, mode: mode, from: 'add_coins');
    final uri   = kIsWeb
        ? Uri.base.resolve(path)
        : Uri.parse('https://$kAppPublicDomain$path');
    if (kIsWeb) {
      await launchUrl(uri, webOnlyWindowName: '_self');
    } else {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
  }

  Widget _buildUploadFilesTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              // ── Header ──────────────────────────────────────────────────
              Row(children: [
                Container(
                  width: 48, height: 48,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFF0C040), Color(0xFFF97316)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.folder_open_outlined,
                      color: Colors.white, size: 26),
                ),
                const SizedBox(width: 14),
                const Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Folder-Drop Bulk Import',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B))),
                    Text('Drop a folder — AI sorts everything',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                  ],
                )),
              ]),
              const SizedBox(height: 16),

              // ── Launch button (Hero Action) ──────────────────────────
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _launchBulkImporter(),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Open Bulk Import →',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF0C040),
                    foregroundColor: const Color(0xFF1E293B),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _launchBulkImporter(mode: 'spreadsheet'),
                  icon: const Icon(Icons.table_chart_outlined, size: 18),
                  label: const Text('Upload spreadsheet (CSV / Excel)'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _launchBulkImporter(mode: 'invoice'),
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: const Text('Scan receipt or invoice'),
                ),
              ),
              const SizedBox(height: 6),
              const Center(
                child: Text(
                  'Opens in a dedicated full-screen import page',
                  style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                ),
              ),
              const SizedBox(height: 24),

              // ── SD Card + Numbered Lot Cards Workflow ────────────────
              Container(
                key: const Key('sd_card_lot_workflow_section'),
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.sd_card_outlined, size: 24, color: Color(0xFF1D4ED8)),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'SD Card Photos (Numbered Lot Cards)',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Photograph items offline with a digital camera and numbered LOT 1, LOT 2 cards, '
                      'then upload your SD card folder in exact camera order.',
                      style: TextStyle(fontSize: 13.5, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 12),
                    if (AiConfig.sdLotBatchEnabled) ...[
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          key: const Key('add_coins_open_sd_lot_btn'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const SdCardLotBatchScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.folder_copy_outlined, size: 18),
                          label: const Text(
                            'Open SD Card Lot Batch Upload →',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1D4ED8),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            elevation: 0,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const Key('add_coins_print_lot_cards_btn'),
                        onPressed: () => LotCardPdfGenerator.printOrSaveLotCards(),
                        icon: const Icon(Icons.print_outlined, size: 18),
                        label: const Text('Print Numbered Lot Cards (1–50)'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── Description card ─────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Upload almost anything digital you have:',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14,
                          color: Color(0xFF1E293B)),
                    ),
                    const SizedBox(height: 12),
                    ...[
                      (Icons.receipt_long_outlined, 'PDF Invoices & Dealer Receipts',
                          'Parsed by AI — coins extracted automatically'),
                      (Icons.table_chart_outlined,  'Excel, CSV & Access Exports',
                          'Any column format — AI auto-maps to our schema'),
                      (Icons.photo_camera_outlined,  'Coin Photos (JPG, PNG, HEIC)',
                          'Identified & logged to your collection'),
                      (Icons.folder_zip_outlined,    'A Whole Folder at Once',
                          'Mix of hundreds of files — sorted automatically'),
                      (Icons.receipt_rounded,        'Paper Trail',
                          'Original invoices saved permanently; click to view from any coin'),
                      (Icons.find_replace_outlined,  'Duplicate Detection',
                          'Flagged for your review — never auto-merged'),
                    ].map((t) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(t.$1, size: 16, color: const Color(0xFF4C8CDA)),
                        const SizedBox(width: 10),
                        Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.$2, style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600,
                                color: Color(0xFF334155))),
                            Text(t.$3, style: const TextStyle(
                                fontSize: 12, color: Color(0xFF64748B))),
                          ],
                        )),
                      ]),
                    )),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── Downloadable CSV Schema Template Card ─────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.table_chart_rounded, color: Color(0xFF2563EB), size: 22),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Pre-formatted CSV Bulk Import Template',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2563EB).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Full Schema',
                            style: TextStyle(
                              color: Color(0xFF2563EB),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Download our standard CSV spreadsheet pre-formatted with our full schema headers (Coins, Paper Money/Notes, and Medals). Fill out your collection info in Excel, Google Sheets, or Numbers, then upload the CSV file.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF3B82F6)),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: () => BackupExportService.downloadCsvTemplate(),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text(
                        'Download CSV Template (.csv)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1D4ED8),
                        side: const BorderSide(color: Color(0xFF3B82F6), width: 1.5),
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFBBF24)),
                      ),
                      child: Row(
                        children: const [
                          Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Warning: The template includes example rows. Please delete these test rows before uploading, or the system will skip them automatically.',
                              style: TextStyle(
                                color: Color(0xFF92400E),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── High-Speed Parallel Ingestion Card ────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _isDark ? [const Color(0xFF1E293B), const Color(0xFF0F172A)] : [Colors.white, const Color(0xFFF4F4F2)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 10, offset: const Offset(0, 4))
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.bolt, color: Color(0xFFF0C040), size: 24),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'High-Speed Parallel Ingestion',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0C040).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('4x Concurrency', style: TextStyle(color: Color(0xFFF0C040), fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Processes multi-page PDFs and photo batches asynchronously in parallel chunks via Numista AI.',
                      style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final email = AuthService.userEmail;
                        final path  = buildAddCoinsHtmlPath(email, mode: 'invoice', from: 'add_coins');
                        final uri   = kIsWeb
                            ? Uri.base.resolve(path)
                            : Uri.parse('https://$kAppPublicDomain$path');
                        if (kIsWeb) {
                          await launchUrl(uri, webOnlyWindowName: '_self');
                        } else {
                          await launchUrl(uri, mode: LaunchMode.platformDefault);
                        }
                      },
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Open Invoice Importer →'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFF0C040),
                        foregroundColor: const Color(0xFF1E293B),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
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

  Widget _buildRollEntryTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Roll/Jar/Batch Entry', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFF1E293B))),
              const SizedBox(height: 8),
              const Text('Add a coin roll, a sequential set, or an unopened lot to your collection in one step.', style: TextStyle(color: Color(0xFF64748B))),
              const SizedBox(height: 32),
              // Visual cards for each roll type
              _rollTypeCard(Icons.content_copy_outlined,   const Color(0xFF4C8CDA), 'Identical Roll',    'All the same coin — add 20, 40, or 50 at once.'),
              _rollTypeCard(Icons.linear_scale_outlined,    const Color(0xFF22C55E), 'Sequential Years',  'One per year across a date range, auto-filled mint marks.'),
              _rollTypeCard(Icons.shuffle_outlined,          const Color(0xFFF59E0B), 'Mixed Roll',        'Scan each coin individually with the AI Scanner.'),
              _rollTypeCard(Icons.inventory_2_outlined,      const Color(0xFF8B5CF6), 'Unopened Lot',      'Record as a single lot, verify and expand later.'),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.currency_exchange),
                  label: const Text('Start Roll Entry Wizard', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF63366),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () async {
                    final result = await showRollEntryDialog(context);
                    if (!mounted || result == null) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('✅  ${result.coinsAdded} coin${result.coinsAdded == 1 ? '' : 's'} added to your collection!'),
                      backgroundColor: const Color(0xFF22C55E),
                      duration: const Duration(seconds: 2),
                      action: SnackBarAction(
                        label: 'View Collection',
                        textColor: Colors.white,
                        onPressed: () { if (widget.onNavigate != null) widget.onNavigate!('My Collection'); },
                      ),
                    ));
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tab body for the "World & Specialty" tab.
  /// This is a lightweight promotional panel that navigates to the full
  /// AddWorldItemScreen — it intentionally does not embed the whole flow
  /// inline, since the world-item flow is complex enough to deserve a
  /// dedicated full-screen experience.
  Widget _buildWorldItemsTab() {
    const types = [
      ('🌍', 'Foreign / World Coin',        'Coins from any country, any era'),
      ('💵', 'Foreign Currency / Banknote',  'World paper currency & notes'),
      ('🪙', 'Bullion',                      'Gold, silver, platinum, palladium'),
      ('🏛️', 'Specialty Collectible',        'Confederate, uncut sheets, medals, tokens'),
      ('⚔️', 'Ancient Coins',               'Roman Empire, Greek, Byzantine & more'),
      ('❓', 'Unknown Item',                  'Let AI analyse and identify for you'),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(children: [
                Container(
                  width: 48, height: 48,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.language_rounded, color: Colors.white, size: 26),
                ),
                const SizedBox(width: 14),
                const Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('World & Specialty Items',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B))),
                    Text('AI-assisted identification + manual entry',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                  ],
                )),
              ]),
              const SizedBox(height: 20),

              // Info banner
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Color(0xFF3B82F6), size: 18),
                    SizedBox(width: 10),
                    Expanded(child: Text(
                      'Upload a photo and let AI say "This appears to be…". '
                      'Then refine with the Numista world catalogue or fill in details manually. '
                      'Works for any item — if AI is uncertain, the confidence level is shown clearly.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF1E3A5F), height: 1.5),
                    )),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Item type chips
              const Text('SUPPORTED ITEM TYPES',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                    color: Color(0xFF94A3B8), letterSpacing: 0.8)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10, runSpacing: 10,
                children: types.map((t) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    border: Border.all(color: const Color(0xFFE2E6E9)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(t.$1, style: const TextStyle(fontSize: 16)),
                    const SizedBox(width: 8),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.$2,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B))),
                      Text(t.$3,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    ]),
                  ]),
                )).toList(),
              ),
              const SizedBox(height: 32),

              // CTA button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.language_rounded),
                  label: const Text('Add a World or Specialty Item',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6366F1),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () {
                    if (widget.onNavigate != null) {
                      widget.onNavigate!('World & Specialty');
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // MINT SET TAB
  // Records a structured US Mint set as one parent SET document plus N
  // individual coin documents (one per coin), all linked by parentSetId.
  // The My Collection grid shows only the SET card; individual coins are
  // fully searchable by Morgan/AI and visible in the Set Detail View.
  // ─────────────────────────────────────────────────────────────────────────

  // ── Mint Set tab state ──────────────────────────────────────────────────
  final _mintSetNameCtrl     = TextEditingController();
  final _mintSetCostCtrl     = TextEditingController();
  final _mintSetDateCtrl     = TextEditingController();
  final _mintSetRetailerCtrl = TextEditingController();
  bool   _mintSetSaving      = false;
  String _mintSetMsg         = '';
  bool   _mintSetDone        = false;
  bool   _isProofSet         = false;   // true = Silver Proof Set template selected
  // Idempotency: generated once on first tap, reused on retry, null on form reset
  String? _pendingIdempotencyKey;

  // Template: 2026 US Mint Uncirculated Coin Set
  static const _kUncSet2026Name     = '2026 US Mint Uncirculated Coin Set';
  static const _kUncSet2026Retailer = 'US Mint';
  static const _kMints = ['P', 'D'];
  static const _kCoins = [
    // (denomination, programSeries, themeSubject, metalContent)
    // Source: US Mint product description (exact 2026 Uncirculated Coin Set contents)
    ('Cent',           'Lincoln Cent',                  '1776~2026 Bicentennial',                   'Copper-Plated Zinc'),
    ('Five Cents',     'Jefferson Nickel',              '1776~2026 Bicentennial',                   'Cupro-Nickel'),
    ('Dime',           'Emerging Liberty Dime',         'Liberty — first time since 1945',          'Cupro-Nickel'),
    ('Half Dollar',    'Enduring Liberty Half Dollar',  'Statue of Liberty — replaces Kennedy 2026 only', 'Cupro-Nickel'),
    ('Quarter Dollar', 'Semiquincentennial Quarter',    'Mayflower Compact',                        'Cupro-Nickel'),
    ('Quarter Dollar', 'Semiquincentennial Quarter',    'Revolutionary War',                        'Cupro-Nickel'),
    ('Quarter Dollar', 'Semiquincentennial Quarter',    'Declaration of Independence',              'Cupro-Nickel'),
    ('Quarter Dollar', 'Semiquincentennial Quarter',    'U.S. Constitution',                        'Cupro-Nickel'),
    ('Quarter Dollar', 'Semiquincentennial Quarter',    'Gettysburg Address',                       'Cupro-Nickel'),
    ('Dollar',         'Native American Dollar',        'Polly Cooper / Oneida Allies at Valley Forge', 'Manganese-Brass Clad Copper'),
  ];

  // Template: 2026 US Mint Silver Proof Set — Q2-LOCK 2026-08-24
  // Source: US Mint product page + June 2026 press release. 10 coins, all S-mint.
  // 7 of 10 are 99.9% silver; Cent, Nickel, and Native American $1 are base metal.
  // DO NOT modify without a new written answer from Eric.
  static const _kProofSet2026Name     = '2026 US Mint Silver Proof Set';
  static const _kProofSet2026Retailer = 'US Mint';
  static const _kProofMint            = 'S'; // Silver Proof Set = San Francisco Mint only
  static const _kProofCoins = [
    // (denomination, programSeries, themeSubject, metalContent)
    ('Cent',           'Lincoln Cent',               '1776~2026 Bicentennial',                       'Copper-Plated Zinc'),
    ('Five Cents',     'Jefferson Nickel',           '1776~2026 Bicentennial',                       'Cupro-Nickel'),
    ('Dime',           'Emerging Liberty Dime',      'Emerging Liberty',                             '99.9% Silver'),
    ('Quarter Dollar', 'Semiquincentennial Quarter', 'Mayflower Compact',                            '99.9% Silver'),
    ('Quarter Dollar', 'Semiquincentennial Quarter', 'Revolutionary War',                            '99.9% Silver'),
    ('Quarter Dollar', 'Semiquincentennial Quarter', 'Declaration of Independence',                  '99.9% Silver'),
    ('Quarter Dollar', 'Semiquincentennial Quarter', 'U.S. Constitution',                            '99.9% Silver'),
    ('Quarter Dollar', 'Semiquincentennial Quarter', 'Gettysburg Address',                           '99.9% Silver'),
    ('Half Dollar',    'Enduring Liberty Half Dollar','Statue of Liberty',                           '99.9% Silver'),
    ('Dollar',         'Native American Dollar',     'Polly Cooper - Oneida Allies at Valley Forge', 'Manganese-Brass Clad Copper'),
  ];

  Widget _buildMintSetTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              // ── Header ────────────────────────────────────────────────
              Row(children: [
                Container(
                  width: 48, height: 48,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFC9A227), Color(0xFF1E3A5F)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.collections_bookmark, color: Colors.white, size: 26),
                ),
                const SizedBox(width: 14),
                const Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Record a Mint Set',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B))),
                    Text('Keeps packaging intact — records each coin individually',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                  ],
                )),
              ]),
              const SizedBox(height: 20),

              // ── How it works banner ────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Color(0xFFB45309), size: 18),
                    SizedBox(width: 10),
                    Expanded(child: Text(
                      'One parent set record is created (with your package photo) plus '
                      'one individual record per coin. Your collection grid shows the set '
                      'card only — Morgan and AI search see every individual coin. '
                      'Nothing is removed from its original packaging.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF78350F), height: 1.5),
                    )),
                  ],
                ),
              ),
              const SizedBox(height: 28),

              // ── Template chooser ──────────────────────────────────────
              const Text('SET TEMPLATE', style: TextStyle(fontSize: 11,
                  fontWeight: FontWeight.w700, color: Color(0xFF94A3B8), letterSpacing: 0.8)),
              const SizedBox(height: 8),
              GestureDetector(
                onTap: () {
                  _mintSetNameCtrl.text     = _kUncSet2026Name;
                  _mintSetRetailerCtrl.text = _kUncSet2026Retailer;
                  _pendingIdempotencyKey    = null; // new template = new set = new key
                  setState(() => _isProofSet = false);
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _mintSetNameCtrl.text == _kUncSet2026Name
                        ? const Color(0xFFEFF6FF)
                        : const Color(0xFFF8FAFC),
                    border: Border.all(
                      color: _mintSetNameCtrl.text == _kUncSet2026Name
                          ? const Color(0xFF3B82F6)
                          : const Color(0xFFE2E8F0),
                      width: 2,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(children: [
                    const Text('🏛️', style: TextStyle(fontSize: 24)),
                    const SizedBox(width: 12),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('2026 US Mint Uncirculated Coin Set',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold,
                              color: Color(0xFF1E293B))),
                        Text('20 coins · Philadelphia (P) + Denver (D) · 10 denominations each',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    )),
                    if (_mintSetNameCtrl.text == _kUncSet2026Name)
                      const Icon(Icons.check_circle, color: Color(0xFF3B82F6), size: 22),
                  ]),
                ),
              ),
              const SizedBox(height: 10),

              // Silver Proof Set template card (Q2-LOCK 2026-08-24)
              GestureDetector(
                onTap: () {
                  _mintSetNameCtrl.text     = _kProofSet2026Name;
                  _mintSetRetailerCtrl.text = _kProofSet2026Retailer;
                  _pendingIdempotencyKey    = null;
                  setState(() => _isProofSet = true);
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _mintSetNameCtrl.text == _kProofSet2026Name
                        ? const Color(0xFFF5F3FF)
                        : const Color(0xFFF8FAFC),
                    border: Border.all(
                      color: _mintSetNameCtrl.text == _kProofSet2026Name
                          ? const Color(0xFF7C3AED)
                          : const Color(0xFFE2E8F0),
                      width: 2,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(children: [
                    const Text('S', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold,
                        color: Color(0xFF7C3AED))),
                    const SizedBox(width: 12),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('2026 US Mint Silver Proof Set',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold,
                              color: Color(0xFF1E293B))),
                        const Text('10 coins - San Francisco (S) - 7 of 10 are 99.9% silver',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    )),
                    if (_mintSetNameCtrl.text == _kProofSet2026Name)
                      const Icon(Icons.check_circle, color: Color(0xFF7C3AED), size: 22),
                  ]),
                ),
              ),
              const SizedBox(height: 24),

              // ── America250 Checklists Banner ────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _isDark ? [const Color(0xFF0F172A), const Color(0xFF1E293B)] : [Colors.white, const Color(0xFFF4F4F2)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFC9A227), width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('🏛️', style: TextStyle(fontSize: 24)),
                        const SizedBox(width: 10),
                        Text(
                          "America250 Checklists",
                          style: TextStyle(
                            color: _isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC9A227),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            "2026 ONLY",
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      "Track your collection of the U.S. Mint's Semiquincentennial coins. "
                      "Separate checklists for Circulating Currency and Numismatic Collectibles.",
                      style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 13, height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFF94A3B8)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () {
                              widget.onNavigate?.call('Coin Programs:2026_semiquincentennial_currency');
                            },
                            child: Text(
                              "Circulating Currency",
                              style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFC9A227),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () {
                              widget.onNavigate?.call('Coin Programs:2026_semiquincentennial_collectibles');
                            },
                            child: const Text(
                              "Collectibles",
                              style: TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),

              // ── Set details form ──────────────────────────────────────
              const Text('SET DETAILS', style: TextStyle(fontSize: 11,
                  fontWeight: FontWeight.w700, color: Color(0xFF94A3B8), letterSpacing: 0.8)),
              const SizedBox(height: 10),
              _mintSetField(_mintSetNameCtrl,     'Set Name',       'e.g. 2026 US Mint Uncirculated Coin Set'),
              const SizedBox(height: 12),
              _mintSetField(_mintSetCostCtrl,     'Purchase Price', 'e.g. \$27.95',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                  webInputMode: 'decimal'),   // V8.7 Item 3: inputmode="decimal" on web
              const SizedBox(height: 12),
              _mintSetField(_mintSetDateCtrl,     'Purchase Date',  'e.g. 2026-07-22'),
              const SizedBox(height: 12),
              _mintSetField(_mintSetRetailerCtrl, 'Retailer',       'e.g. US Mint'),
              const SizedBox(height: 28),

              // ── Coin preview ──────────────────────────────────────────
              if (_mintSetNameCtrl.text == _kUncSet2026Name) ...[
                const Text('COINS THAT WILL BE CREATED (20 total)',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                      color: Color(0xFF94A3B8), letterSpacing: 0.8)),
                const SizedBox(height: 12),
                for (final mint in _kMints) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    margin: const EdgeInsets.only(bottom: 6),
                    decoration: BoxDecoration(
                      color: mint == 'P'
                          ? const Color(0xFF1E40AF).withAlpha(20)
                          : const Color(0xFFBF360C).withAlpha(20),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: mint == 'P'
                            ? const Color(0xFF1E40AF).withAlpha(60)
                            : const Color(0xFFBF360C).withAlpha(60),
                      ),
                    ),
                    child: Text(
                      mint == 'P' ? '🔵 Philadelphia Mint (P)' : '🔴 Denver Mint (D)',
                      style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.bold,
                        color: mint == 'P'
                            ? const Color(0xFF1E40AF)
                            : const Color(0xFFBF360C),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8, runSpacing: 8,
                    children: _kCoins.map((c) {
                      final label = c.$3.isNotEmpty ? c.$3 : c.$2;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '2026-$mint ${c.$1}\n$label',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 10, color: Color(0xFF334155)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                ],
                const SizedBox(height: 8),
              ],

              // ── Status/error message ──────────────────────────────────
              if (_mintSetMsg.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: _mintSetDone
                        ? const Color(0xFFDCFCE7)
                        : const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _mintSetDone
                          ? const Color(0xFF86EFAC)
                          : const Color(0xFFFCA5A5),
                    ),
                  ),
                  child: Text(
                    _mintSetMsg,
                    style: TextStyle(
                      color: _mintSetDone
                          ? const Color(0xFF166534)
                          : const Color(0xFF991B1B),
                      fontSize: 13,
                    ),
                  ),
                ),

              // ── Save button ───────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: _mintSetSaving
                      ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined),
                  label: Text(
                    _mintSetSaving
                        ? 'Creating set & coins…'
                        : 'Create Set + ${_mintSetNameCtrl.text == _kUncSet2026Name ? "20" : "N"} Coins',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFC9A227),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _mintSetSaving ? null : _saveMintSet,
                ),
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mintSetField(TextEditingController ctrl, String label, String hint,
      {TextInputType? keyboardType, List<TextInputFormatter>? inputFormatters,
       String? webInputMode}) {   // V8.7: 'numeric' or 'decimal' for web inputmode
    return TextField(
      controller: ctrl,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      style: const TextStyle(color: Color(0xFF1E293B)),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFFB0BEC5), fontSize: 13), // Phase 2C
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFFADB5BD), fontSize: 13),
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  Future<void> _saveMintSet() async {
    final name     = _mintSetNameCtrl.text.trim();
    final cost     = _mintSetCostCtrl.text.trim();
    final date     = _mintSetDateCtrl.text.trim();
    final retailer = _mintSetRetailerCtrl.text.trim();

    if (name.isEmpty) {
      setState(() => _mintSetMsg = 'Please enter a set name.');
      return;
    }

    // Idempotency key: generated once per set attempt, reused on retry.
    // Null on form reset or template switch. Not yet server-enforced.
    _pendingIdempotencyKey ??= DateTime.now().millisecondsSinceEpoch.toString();

    setState(() { _mintSetSaving = true; _mintSetMsg = ''; _mintSetDone = false; });

    try {
      final db    = FirebaseFirestore.instance;
      final col   = db.collection(AuthService.coinsPath);
      final batch = db.batch();

      // Resolve template: Silver Proof Set (S-mint only) vs Uncirculated (P+D)
      final bool isProof        = _isProofSet && name == _kProofSet2026Name;
      final coins               = isProof ? _kProofCoins : _kCoins;
      final mints               = isProof ? [_kProofMint] : _kMints;
      final defaultRetailer     = isProof ? _kProofSet2026Retailer : _kUncSet2026Retailer;

      // ── 1. Create the parent SET document ──────────────────────────
      final setRef = col.doc();
      final setId  = setRef.id;
      final List<String> coinDocIds = [];

      batch.set(setRef, {
        'is_set'               : true,
        'in_original_packaging': true,
        'set_type'             : isProof ? 'proof' : 'uncirculated',
        'Program/Series'       : name,
        'Denomination'         : 'Set',
        'Year'                 : '2026',
        'mint'                 : isProof
            ? MintHelpers.resolveTwoFieldMint(
                rawMintMark: _kProofMint,
                year: '2026',
                series: name,
                denomination: 'Set',
              ).mint
            : '',
        'mint_mark'            : isProof ? _kProofMint : '',
        'Mint Mark'            : isProof ? _kProofMint : '',
        'Purchase Cost'        : cost.isEmpty ? '' : cost,
        'Purchase Date'        : date,
        'Retailer/Website'     : retailer.isEmpty ? defaultRetailer : retailer,
        'Condition'            : isProof ? 'PF' : 'MS',
        'Country'              : 'USA',
        'is_foreign'           : false,
        'sub_sets'             : mints.map((m) {
          if (m == 'P') return 'Philadelphia Mint';
          if (m == 'D') return 'Denver Mint';
          return 'San Francisco Mint';
        }).toList(),
        'set_contents'         : [],         // back-filled below after IDs are known
        'image_url_obverse'    : '',
        'image_url_reverse'    : '',
        'image_verification_status': 'unverified',
        'timestamp'            : FieldValue.serverTimestamp(),
        // ITEM 6: stamp is_demo: false so real coins remain visible after display filter ships
        'is_demo'              : false,
        'is_demo_cleared'      : false,
      });

      // ── 2. Create individual coin documents ────────────────────────
      for (final mint in mints) {
        final mintLabel = mint == 'P'
            ? 'Philadelphia Mint'
            : mint == 'D'
                ? 'Denver Mint'
                : 'San Francisco Mint';
        for (final coin in coins) {
          final ref = col.doc();
          coinDocIds.add(ref.id);
          final resolvedCoinMint = MintHelpers.resolveTwoFieldMint(
            rawMintMark: mint,
            year: '2026',
            series: coin.$2,
            denomination: coin.$1,
          );
          batch.set(ref, {
            'is_set'               : false,
            'set_id'               : setId,
            'parent_set_id'        : setId,
            'member_of'            : mintLabel,
            'in_original_packaging': true,
            'Year'                 : '2026',
            'mint'                 : resolvedCoinMint.mint,
            'mint_mark'            : resolvedCoinMint.mintMark,
            'Mint Mark'            : resolvedCoinMint.mintMark,
            'Denomination'         : coin.$1,
            'Program/Series'       : coin.$2,
            'Theme/Subject'        : coin.$3,
            'Metal Content'        : coin.$4,
            'Condition'            : isProof ? 'PF' : 'MS',
            'Country'              : 'USA',
            'is_foreign'           : false,
            'Purchase Cost'        : '',  // cost tracked at set level
            'Purchase Date'        : date,
            'Retailer/Website'     : retailer.isEmpty ? defaultRetailer : retailer,
            'image_url_obverse'    : '',
            'image_url_reverse'    : '',
            'image_verification_status': 'unverified',
            'is_reviewed'          : true,  // skip Review Hub -- set coins are confirmed
            'timestamp'            : FieldValue.serverTimestamp(),
            // ITEM 6: stamp is_demo: false so real coins remain visible after display filter ships
            'is_demo'              : false,
            'is_demo_cleared'      : false,
          });
        }
      }

      // ── 3. Back-fill set_contents with the generated coin IDs ──────
      batch.update(setRef, {'set_contents': coinDocIds});

      await batch.commit();

      setState(() {
        _mintSetDone           = true;
        _mintSetSaving         = false;
        _mintSetMsg            =
            'Set created! 1 parent set + ${coinDocIds.length} coins added to My Collection.';
        _pendingIdempotencyKey = null; // clear on success; keep on failure for retry
      });
    } catch (e) {
      // Friendly message -- do not expose raw error
      // _pendingIdempotencyKey intentionally NOT cleared so retry reuses same key
      setState(() {
        _mintSetSaving = false;
        _mintSetMsg    = NumistaErrorHelper.toUserFriendlyWithContext(e, action: 'save your mint set');
        _mintSetDone   = false;
      });
    }
  }


  Widget _rollTypeCard(IconData icon, Color color, String title, String desc) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withAlpha(12),
        border: Border.all(color: color.withAlpha(60)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        Icon(icon, color: color, size: 24),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: color, fontSize: 14)),
          Text(desc,  style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
        ])),
      ]),
    );
  }

  static EdgeInsets _floatingSnackBarMargin(BuildContext context) {
    final sw = MediaQuery.of(context).size.width;
    return EdgeInsets.only(top: 80, bottom: 120, right: 16, left: sw > 440 ? sw - 416 : 16);
  }

  Uint8List? _manualBytes(dynamic value) {
    if (value is Uint8List) return value;
    return null;
  }

  String _manualPhotoExt(String? name) {
    final raw = (name ?? '').trim().toLowerCase();
    final dot = raw.lastIndexOf('.');
    final ext = dot >= 0 ? raw.substring(dot + 1) : '';
    final cleaned = ext.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return cleaned.isEmpty ? 'jpg' : cleaned;
  }

  Future<ManualCoinDoc> _createManualCoin(Map<String, dynamic> normalizedDoc) async {
    final override = AddCoinsHub.debugManualCoinStore;
    if (override != null) {
      return override.add(AuthService.coinsPath, normalizedDoc);
    }
    final created = await FirebaseFirestore.instance
        .collection(AuthService.coinsPath)
        .add(normalizedDoc);
    return FirebaseManualCoinDoc(created);
  }

  Future<void> _attachManualPhotos({
    required ManualCoinDoc docRef,
    Uint8List? frontBytes,
    String? frontName,
    Uint8List? backBytes,
    String? backName,
  }) async {
    if (frontBytes == null && backBytes == null) return;
    final uploader = OwnerPhotoUploader.instance;
    final email = AuthService.userEmail;
    final photos = <Map<String, dynamic>>[];
    final patch = <String, dynamic>{};
    if (frontBytes != null) {
      final uploaded = await uploader.upload(
        userEmail: email,
        coinId: docRef.id,
        bytes: frontBytes,
        fileExtension: _manualPhotoExt(frontName),
        caption: 'Front',
      );
      photos.add(uploaded.toMap());
      patch['image_url_obverse_gcs'] = uploaded.url;
    }
    if (backBytes != null) {
      final uploaded = await uploader.upload(
        userEmail: email,
        coinId: docRef.id,
        bytes: backBytes,
        fileExtension: _manualPhotoExt(backName),
        caption: 'Back',
      );
      photos.add(uploaded.toMap());
      patch['image_url_reverse_gcs'] = uploaded.url;
    }
    patch['owner_photos'] = photos;
    await docRef.update(patch);
  }

  Widget _buildManualEntryTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add Coin Manually', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFF1E293B))),
              const SizedBox(height: 8),
              const Text('Enter full details for your specimen.', style: TextStyle(color: Color(0xFF64748B))),
              const SizedBox(height: 32),
              AddCoinManualForm(
                isProcessing: _isProcessing,
                onSubmit: (data) async {
                  if (GuestSeedService.isBrowseDemoMode) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        margin: _floatingSnackBarMargin(context),
                        duration: const Duration(seconds: 4),
                        content: const Text('Demo mode — create a free account to save coins.'),
                        backgroundColor: const Color(0xFFF59E0B),
                      ),
                    );
                    return;
                  }

                  setState(() => _isProcessing = true);

                  final frontBytes = _manualBytes(data.remove('_manual_front_bytes'));
                  final frontName = data.remove('_manual_front_name')?.toString();
                  final backBytes = _manualBytes(data.remove('_manual_back_bytes'));
                  final backName = data.remove('_manual_back_name')?.toString();

                  try {
                    final country = (data['Country'] ?? 'United States').toString().trim().toLowerCase();
                    final isForeign = country.isNotEmpty &&
                        country != 'united states' &&
                        country != 'us' &&
                        country != 'usa';

                    // ── Defence-in-depth: validate required fields before write ─
                    final yearStr  = (data['Year'] ?? '').toString().trim();
                    final denomStr = (data['Denomination'] ?? '').toString().trim();
                    final progStr  = (data['Program/Series'] ?? '').toString().trim();
                    if (!RegExp(r'^\d{4}$').hasMatch(yearStr)) {
                      if (!mounted) return;
                      setState(() => _isProcessing = false);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: const Text('Please enter the year on the coin, like 1921.'),
                        backgroundColor: Colors.red,
                      ));
                      return;
                    }
                    if (denomStr.isEmpty || progStr.isEmpty) {
                      if (!mounted) return;
                      setState(() => _isProcessing = false);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: const Text('Denomination and Program/Series are required.'),
                        backgroundColor: Colors.red,
                      ));
                      return;
                    }

                    // ── Build Firestore document from form data (all 13 fields) ─
                    final resolvedMint = MintHelpers.resolveTwoFieldMint(
                      rawMintMark: MintHelpers.readMintMark(data),
                      year: yearStr,
                      series: progStr,
                      denomination: denomStr,
                      variety: (data['Variety'] ?? '').toString().trim(),
                    );
                    final coinDoc = <String, dynamic>{
                      'Year':                yearStr,
                      'mint':                resolvedMint.mint,
                      'mint_mark':           resolvedMint.mintMark,
                      'Mint Mark':           resolvedMint.mintMark,
                      'Denomination':        denomStr,
                      'Program/Series':      progStr,
                      'Theme/Subject':       data['Theme/Subject'] ?? '',
                      'Variety':             data['Variety'] ?? '',
                      'Condition':           data['Condition'] ?? '',
                      'Cost':                data['Cost'] ?? '',
                      'Quantity':            int.tryParse(data['Quantity'] ?? '1') ?? 1,
                      'Storage Location':    data['Storage Location'] ?? '',
                      'Retailer/Website':    data['Retailer/Website'] ?? '',
                      'Retailer Invoice #':  guardedInvoiceWrite(
                        invoice: (data['Retailer Invoice #'] ?? '').toString(),
                        sku: (data['sku'] ?? data['Retailer Item No.'] ?? '').toString(),
                        mintProductId: (data['mint_product_id'] ?? '').toString(),
                      ),
                      'Notes':               data['Notes'] ?? '',
                      'Country':             data['Country'] ?? 'United States',
                      'is_foreign':          isForeign || data['is_foreign'] == true,
                      'source':              'manual',
                      'Added':               FieldValue.serverTimestamp(),
                      // ITEM 6: stamp is_demo: false so real coins remain visible after display filter ships
                      'is_demo':             false,
                      'is_demo_cleared':     false,
                      // Fix 10: Grading service + cert # from manual form
                      'grading_service':     data['grading_service'] ?? data['Grading Service'] ?? 'None',
                      'cert_number':         data['cert_number'] ?? data['Cert #'] ?? '',
                      'Grading Service':     data['Grading Service'] ?? data['grading_service'] ?? 'None',
                      'certNo':              data['cert_number'] ?? data['Cert #'] ?? '',
                    };


                    final normalizedDoc =
                        CoinDataNormalizer.normalizeCoinMap(coinDoc)
                          ..['_norm_v2'] = true;

                    // Widget tests install a store double and have no Firestore.
                    // Production still runs the attribute duplicate query.
                    final isDupe = AddCoinsHub.debugManualCoinStore == null
                        ? await _checkAttributeDuplicate(normalizedDoc)
                        : false;
                    if (isDupe) {
                      normalizedDoc['possible_duplicate'] = true;
                      normalizedDoc['duplicate_flag'] = 'Attribute match (Year, Mint, Denomination)';
                    }

                    // ── Save to Firestore (.add, then photo update on that id) ─
                    final docRef = await _createManualCoin(normalizedDoc);

                    BatchValuationService.instance.enqueueSingleCoin(
                      AuthService.userEmail,
                      docRef.id,
                      normalizedDoc,
                    );

                    if (!mounted) return;

                    if (frontBytes != null || backBytes != null) {
                      try {
                        await _attachManualPhotos(
                          docRef: docRef,
                          frontBytes: frontBytes,
                          frontName: frontName,
                          backBytes: backBytes,
                          backName: backName,
                        );
                      } catch (_) {
                        if (!mounted) return;
                        setState(() => _isProcessing = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Coin saved, but the photo could not be uploaded. Open the coin and add the photo again.',
                            ),
                            backgroundColor: Colors.red,
                          ),
                        );
                        return;
                      }
                    }

                    if (!mounted) return;

                    // ── Smart Wishlist Ownership Detection ───────────────────
                    // The test store stands in for Firestore. Skip the live
                    // wishlist read so a missing plugin does not hide a save
                    // that already succeeded. Production still checks.
                    WishlistItem? match;
                    if (AddCoinsHub.debugManualCoinStore == null) {
                      final coin = CoinModel.fromMap(normalizedDoc, docRef.id);
                      match = await WishlistService.checkMatchAndMarkAsFound(coin);
                    }

                    if (!mounted) return;
                    setState(() => _isProcessing = false);

                    if (match != null && match.type == 'individual') {
                      _showWishlistMatchPrompt(match);
                    } else {
                      _showManualAddedSnackbar(isDuplicate: isDupe);
                    }
                  } catch (e) {
                    if (!mounted) return;
                    setState(() => _isProcessing = false);
                    final year = (data['Year'] ?? '').toString().trim();
                    final coinLabel = year.isNotEmpty ? '$year coin' : 'coin';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(NumistaErrorHelper.toUserFriendlyWithContext(
                          e,
                          action: 'save your $coinLabel',
                        )),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 64),
            ],
          ),
        ),
      ),
    );
  }

  // ─── SKU Number Import Tab ──────────────────────────────────────────────────

  Widget _buildSkuImportTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              const Text(
                'Add by SKU Number',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
              ),
              const SizedBox(height: 8),
              const Text(
                'Add an item instantly by selecting the retailer and entering the product SKU number.',
                style: TextStyle(color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 32),

              // Form Card
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Retailer Dropdown
                    const Text(
                      'RETAILER',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _skuRetailer,
                          isExpanded: true,
                          icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF64748B)),
                          items: <String>['US Mint', 'Littleton Coin Company', 'APMEX', 'JM Bullion', 'Other']
                              .map((String value) {
                            return DropdownMenuItem<String>(
                              value: value,
                              child: Text(value, style: const TextStyle(color: Color(0xFF1E293B))),
                            );
                          }).toList(),
                          onChanged: (newValue) {
                            setState(() {
                              _skuRetailer = newValue ?? 'US Mint';
                              _skuSearchResult = null;
                              _skuError = '';
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // SKU Text Field
                    const Text(
                      'SKU / ITEM NUMBER',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _skuCtrl,
                      style: const TextStyle(color: Color(0xFF1E293B)),
                      decoration: InputDecoration(
                        hintText: _skuRetailer == 'US Mint' ? 'e.g. 26RJ' : 'e.g. ST5866Z',
                        hintStyle: const TextStyle(color: Color(0xFFADB5BD), fontSize: 14),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFFF63366), width: 1.5),
                        ),
                        prefixIcon: const Icon(Icons.tag, color: Color(0xFF94A3B8), size: 20),
                      ),
                      onSubmitted: (_) => _lookupSku(),
                    ),
                    const SizedBox(height: 24),

                    // Lookup Button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _skuSearching ? null : _lookupSku,
                        icon: _skuSearching
                            ? const SizedBox(
                                height: 18, width: 18,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Icon(Icons.search, size: 18),
                        label: Text(
                          _skuSearching ? 'Searching…' : 'Lookup SKU',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFF63366),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (_skuError.isNotEmpty) ...[
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: Color(0xFFEF4444)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _skuError,
                          style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (_skuSearchResult != null) ...[
                const SizedBox(height: 28),
                const Text(
                  'Search Result',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
                const SizedBox(height: 12),
                _buildSkuPreviewCard(),
              ],
              const SizedBox(height: 64),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSkuPreviewCard() {
    if (_skuSearchResult == null) return const SizedBox.shrink();
    final data = _skuSearchResult!;
    final name = data['name'] ?? data['description'] ?? 'Unnamed Item';
    final year = data['year'] ?? data['year']?.toString() ?? 'N/A';
    final program = data['program'] ?? data['program_series'] ?? 'N/A';
    final isSet = data['item_type'] == 'set';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          )
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF22C55E),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(14),
                topRight: Radius.circular(14),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline, color: Colors.white, size: 16),
                const SizedBox(width: 8),
                Text(
                  'Verified SKU Match ($_skuRetailer)',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ],
            ),
          ),
          
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 16),
                
                // Metadata Table/Grid
                Row(
                  children: [
                    Expanded(
                      child: _buildMetaItem('Year', year),
                    ),
                    Expanded(
                      child: _buildMetaItem('Type', isSet ? 'Coin Set' : 'Single Coin'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildMetaItem('Program/Series', program),
                    ),
                    if (!isSet)
                      Expanded(
                        child: _buildMetaItem('Condition', data['implied_condition'] ?? 'Uncirculated'),
                      ),
                  ],
                ),
                // AI-6: Thumbnail preview + Quantity selector (1..99)
                if ((data['thumbnail_url'] ?? data['image_url'] ?? data['image_url_obverse'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      (data['thumbnail_url'] ?? data['image_url'] ?? data['image_url_obverse']).toString(),
                      height: 88,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('Quantity:', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF334155))),
                    const SizedBox(width: 12),
                    IconButton(
                      tooltip: 'Decrease quantity',
                      onPressed: _skuQty > 1 ? () => setState(() => _skuQty--) : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text('$_skuQty', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                    IconButton(
                      tooltip: 'Increase quantity',
                      onPressed: _skuQty < 99 ? () => setState(() => _skuQty++) : null,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                
                // Confirm and Add Button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isProcessing ? null : _addSkuToCollection,
                    icon: _isProcessing
                        ? const SizedBox(
                            height: 18, width: 18,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.add_circle_outline, size: 20),
                    label: const Text(
                      'Add to My Collection',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF3B82F6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaItem(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF94A3B8), letterSpacing: 0.5),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
        ),
      ],
    );
  }

  Future<void> _lookupSku() async {
    final rawSku = _skuCtrl.text.trim();
    if (rawSku.isEmpty) {
      setState(() => _skuError = 'Please enter a SKU number.');
      return;
    }
    setState(() {
      _skuSearching = true;
      _skuSearchResult = null;
      _skuError = '';
    });

    final docId = rawSku.replaceAll(RegExp(r'[^a-zA-Z0-9\-]'), '_').toUpperCase();

    try {
      DocumentSnapshot<Map<String, dynamic>> snap;

      if (_skuRetailer == 'US Mint') {
        snap = await FirebaseFirestore.instance
            .collection('global_metadata')
            .doc('usmint_sku_dictionary')
            .collection('skus')
            .doc(docId)
            .get();
      } else if (_skuRetailer == 'Littleton Coin Company') {
        snap = await FirebaseFirestore.instance
            .collection('global_metadata')
            .doc('littleton_sku_dictionary')
            .collection('skus')
            .doc(docId)
            .get();
      } else {
        setState(() {
          _skuError = 'Automated lookups are currently only supported for US Mint and Littleton Coin Company.';
          _skuSearching = false;
        });
        return;
      }

      if (!snap.exists) {
        final fallback = (_skuRetailer == 'US Mint') ? _kFallbackUsMintSkus[docId] : null;
        if (fallback != null) {
          setState(() {
            _skuSearchResult = {...fallback, 'sku': docId};
            _skuSearching = false;
          });
          return;
        }
        setState(() {
          _skuError = 'SKU "$rawSku" not found in $_skuRetailer dictionary.';
          _skuSearching = false;
        });
        return;
      }

      setState(() {
        final snapData = snap.data();
        _skuSearchResult = snapData != null ? {...snapData, 'sku': docId} : null;
        _skuSearching = false;
      });
    } catch (e) {
      final fallback = (_skuRetailer == 'US Mint') ? _kFallbackUsMintSkus[docId] : null;
      if (fallback != null) {
        setState(() {
          _skuSearchResult = {...fallback, 'sku': docId};
          _skuSearching = false;
        });
        return;
      }
      setState(() {
        _skuError = NumistaErrorHelper.toUserFriendly(e);
        _skuSearching = false;
      });
    }
  }

  Future<void> _addSkuToCollection() async {
    if (_skuSearchResult == null) return;
    setState(() => _isProcessing = true);

    try {
      final data = _skuSearchResult!;
      final itemSku = (_skuSearchResult?['sku'] ?? _skuSearchResult?['mint_product_id'] ?? _skuCtrl.text.trim().replaceAll(RegExp(r'[^a-zA-Z0-9\-]'), '_').toUpperCase()).toString();
      
      final coinDoc = CoinDataNormalizer.normalizeCoinMap(
        AddCoinsHub.buildSkuCoinDoc(data, itemSku),
      )..['_norm_v2'] = true
       ..['Quantity'] = _skuQty
       ..['quantity'] = _skuQty;

      final docRef = await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .add(coinDoc);

      BatchValuationService.instance.enqueueSingleCoin(
        AuthService.userEmail,
        docRef.id,
        coinDoc,
      );

      if (!mounted) return;
      setState(() => _isProcessing = false);

      _showSkuAddedSuccessDialog(docRef.id);

    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Failed to add SKU. Please try again.')), backgroundColor: Colors.red),
      );
    }
  }

  void _showSkuAddedSuccessDialog(String docId) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: _isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(
          children: [
            const Icon(Icons.check_circle, color: Color(0xFF22C55E)),
            const SizedBox(width: 8),
            Text('Item Added!', style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A))),
          ],
        ),
        content: Text(
          'This item has been successfully added to your collection. '
          'Would you like to add more details (such as cost, notes, or storage location) now?',
          style: TextStyle(color: _isDark ? Colors.white70 : const Color(0xFF5A5C69)),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                _skuCtrl.clear();
                _skuSearchResult = null;
              });
            },
            child: Text('No, Add More SKUs', style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69))),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _editSkuDetailsDialog(docId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF63366),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Yes, Add Details', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _editSkuDetailsDialog(String docId) {
    final costCtrl = TextEditingController();
    final locationCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: _isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Add Item Details', style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A))),
        content: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PURCHASE COST (\$)', style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 10, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: costCtrl,
                  style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A)),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                  decoration: InputDecoration(
                    hintText: 'e.g. 197.95',
                    hintStyle: TextStyle(color: _isDark ? Colors.white38 : const Color(0xFF5A5C69)),
                    filled: true,
                    fillColor: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 16),

                Text('STORAGE LOCATION', style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 10, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: locationCtrl,
                  style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A)),
                  decoration: InputDecoration(
                    hintText: 'e.g. Safe Box A, Safe Deposit',
                    hintStyle: TextStyle(color: _isDark ? Colors.white38 : const Color(0xFF5A5C69)),
                    filled: true,
                    fillColor: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 16),

                Text('NOTES / DESCRIPTION', style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 10, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: notesCtrl,
                  style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A)),
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: 'Any extra details...',
                    hintStyle: TextStyle(color: _isDark ? Colors.white38 : const Color(0xFF5A5C69)),
                    filled: true,
                    fillColor: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                _skuCtrl.clear();
                _skuSearchResult = null;
              });
            },
            child: Text('Cancel', style: TextStyle(color: _isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69))),
          ),
          ElevatedButton(
            onPressed: () async {
              final nav = Navigator.of(context);
              final messenger = ScaffoldMessenger.of(context);
              final costVal = costCtrl.text.trim();
              final costStr = costVal.isNotEmpty ? '\$$costVal' : '';
              
              await FirebaseFirestore.instance
                  .collection(AuthService.coinsPath)
                  .doc(docId)
                  .update({
                'Cost': costStr,
                'Purchase Cost': costStr,
                'Storage Location': locationCtrl.text.trim(),
                'Notes': notesCtrl.text.trim(),
                'Personal Notes': notesCtrl.text.trim(),
              });
              
              nav.pop();
              setState(() {
                _skuCtrl.clear();
                _skuSearchResult = null;
              });
              
              if (!mounted) return;
              messenger.showSnackBar(
                const SnackBar(content: Text('Details saved successfully!'), backgroundColor: Color(0xFF22C55E)),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF63366),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Save Details', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // P7 FIX: Unified Cert Lookup Tab — PCGS / NGC / CAC
  //
  // Grader Detection Rules (mirrors cert_routes.py):
  //   CAC   : starts with "CAC" — always manual entry (no public API)
  //   NGC   : 7-digit number (e.g. 1234567 or 1234567-001) — no public API,
  //           fallback to manual entry with cert # prefilled
  //   PCGS  : 8-digit number (e.g. 53652580, or slash format 986403.70/53652580)
  //           uses PcgsImportService (live API if token available)
  //
  // Always shows a confirm-before-save screen regardless of grader.
  // ─────────────────────────────────────────────────────────────────────────

  /// Auto-detects grader from cert number text entered by user.
  String _autoDetectGrader(String raw) {
    final upper = raw.trim().toUpperCase();
    if (upper.startsWith('CACG')) return 'CACG';
    if (upper.startsWith('CAC')) return 'CAC';
    // Extract digits (handle slash format and NGC dash format)
    String digits;
    if (upper.contains('/')) {
      digits = upper.split('/').last.replaceAll(RegExp(r'\D'), '');
    } else if (upper.contains('-')) {
      digits = upper.split('-').first.replaceAll(RegExp(r'\D'), '');
    } else {
      digits = upper.replaceAll(RegExp(r'\D'), '');
    }
    // Strip leading zeros from barcode format
    if (digits.length > 9) digits = digits.replaceFirst(RegExp(r'^0+'), '');
    if (digits.length == 7) return 'NGC';
    if (digits.length == 8) return 'PCGS';
    return 'PCGS';  // default
  }

  Widget _buildCertLookupTab() {
    // Determine effective grader for display:
    // Neutral cert heading when _certGrader == null ('Not sure'); only shows grader when explicitly selected
    final effectiveGrader = _certGrader;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 64),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              // ── Hero header ───────────────────────────────────────────────
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF1E3A8A), Color(0xFF2563EB)]),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.verified_outlined, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Add by Cert # — PCGS / NGC / CAC',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF1E293B))),
                  Text('Type the number on the slab label',
                      style: TextStyle(color: Color(0xFF334155), fontSize: 18, fontWeight: FontWeight.w600)),
                ])),
              ]),
              const SizedBox(height: 20),

              // ── Grader selector (radio buttons) ──────────────────────────
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Who graded it?', style: TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold,
                        color: Color(0xFF334155), letterSpacing: 0.8)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final g in ['Not sure', 'PCGS', 'NGC', 'CACG', 'CAC'])
                          SizedBox(
                            height: 48,
                            child: FilterChip(
                              label: Text(g,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: (_certGrader == (g == 'Not sure' ? null : g))
                                        ? Colors.white
                                        : const Color(0xFF334155),
                                  )),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              selected: (_certGrader == (g == 'Not sure' ? null : g)),
                              onSelected: (_) => setState(() {
                                _certGrader = (g == 'Not sure') ? null : g;
                                _pcgsLookupResult = null;
                                _pcgsLookupError = '';
                                _certPendingConfirm = null;
                                _photoScanBanner = false;
                                _photoScanBannerHint = null;
                                _photoScanTypedCert = null;
                                _scanResultText = null;
                                _scanResultGrader = null;
                              }),
                              selectedColor: const Color(0xFF2563EB),
                              checkmarkColor: Colors.white,
                              backgroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _certGrader == null
                          ? "We'll figure out which service (PCGS, NGC, CACG, or CAC) from the number"
                          : _certGrader == 'PCGS'
                              ? 'PCGS: Look up cert details from PCGS'
                              : _certGrader == 'NGC'
                                  ? 'NGC: Enter slab details with cert # pre-filled'
                                  : _certGrader == 'CACG'
                                      ? 'CACG: Enter slab details with cert # pre-filled'
                                      : 'CAC: Enter slab details with cert # pre-filled',
                      style: const TextStyle(fontSize: 18, color: Color(0xFF334155)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Cert number input card ────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E6E9)),
                  boxShadow: [BoxShadow(
                      color: Colors.black.withAlpha(5), blurRadius: 8,
                      offset: const Offset(0, 2))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                  // Label row
                  Row(children: [
                    Expanded(
                      child: Text(
                        effectiveGrader == null
                            ? 'Certification Number'
                            : '$effectiveGrader Certification Number',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18,
                            color: Color(0xFF1E293B)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: _showCertHelpDialog,
                      borderRadius: BorderRadius.circular(24),
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Icon(Icons.help_outline_rounded, size: 22, color: Color(0xFF2563EB)),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                    effectiveGrader == 'PCGS'
                        ? 'Enter the number after the "/" on your PCGS slab (e.g. 53652580)'
                        : effectiveGrader == 'NGC'
                            ? 'Enter your 7-digit NGC cert number (e.g. 1234567 or 1234567-001)'
                            : effectiveGrader != null
                                ? 'Enter your CAC / CACG cert number (e.g. CAC12345, CACG12345, or digits after "/" on CACG slab)'
                                : 'Enter your certification number from PCGS, NGC, or CAC/CACG',
                    style: const TextStyle(fontSize: 18, color: Color(0xFF334155)),
                  ),
                  const SizedBox(height: 14),

                  // BLOCKER 2: Labeled 56px+ slab photo button
                  OutlinedButton.icon(
                    onPressed: _pcgsLookupLoading ? null : _scanSlabPhoto,
                    icon: const Icon(Icons.camera_alt_outlined, size: 22),
                    label: const Text('📷 Take a photo of the label',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 56),
                      foregroundColor: const Color(0xFF2563EB),
                      side: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tip: PCGS & NGC cert # is on front; CACG cert # is printed on the back under the barcode.',
                    style: TextStyle(fontSize: 18, color: Color(0xFF64748B)),
                  ),

                  // Scan error card (no camera, timeout, unreadable cert)
                  _buildScanErrorCard(),

                  // BLOCKER 2 Part C: Persistent scan result card
                  if (_scanResultText != null && _scanResultText!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF10B981)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 24),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Detected Cert # $_scanResultText${_scanResultGrader != null && _scanResultGrader!.isNotEmpty ? ' ($_scanResultGrader)' : ''}',
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF065F46)),
                                ),
                                const SizedBox(height: 2),
                                const Text('Verify this number and look it up below.',
                                    style: TextStyle(fontSize: 18, color: Color(0xFF065F46))),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: _pcgsLookupLoading ? null : _lookupCertUnified,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 48),
                            ),
                            child: const Text('Yes, look it up', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Cert number input + Look Up button row (56px tall, number keypad, NO camera icon inside)
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _pcgsSingleCtrl,
                        focusNode: _pcgsSingleFocusNode,
                        autofocus: true,
                        keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
                        style: const TextStyle(fontSize: 18, color: Color(0xFF1E293B)),
                        onChanged: (val) {
                          if (_certPendingConfirm != null) {
                            _certPendingConfirm!['certNo'] = val.trim();
                          }
                          setState(() {});
                        },  // trigger auto-detect refresh
                        onSubmitted: (_) => _lookupCertUnified(),
                        decoration: InputDecoration(
                          hintText: effectiveGrader == 'PCGS'
                              ? 'e.g.  53652580'
                              : effectiveGrader == 'NGC'
                                  ? 'e.g.  1234567'
                                  : effectiveGrader != null
                                      ? 'e.g.  CACG12345'
                                      : 'e.g.  53652580 or 1234567',
                          hintStyle: const TextStyle(fontSize: 18, color: Color(0xFF334155)),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
                          prefixIcon: const Icon(Icons.tag, size: 18, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: _pcgsLookupLoading ? null : _lookupCertUnified,
                      icon: _pcgsLookupLoading
                          ? const SizedBox(width: 16, height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.search_rounded, size: 18),
                      label: Text(_pcgsLookupLoading ? 'Looking up...' : 'Look Up',
                          style: const TextStyle(fontSize: 18)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 56),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ]),

                  // Error / fallback UI
                  if (_pcgsLookupError.isNotEmpty)
                    _buildCertLookupFallback(_pcgsLookupError),
                ]),
              ),

              // ── PCGS result card (confirm before save) ───────────────────
              if (_pcgsLookupResult != null) ...[
                const SizedBox(height: 16),
                _buildLookupResultCard(_pcgsLookupResult!),
              ],

              // ── NGC / CAC / CACG manual entry fallback card ─────────────────
              if (_certPendingConfirm != null &&
                  (_certPendingConfirm!['_grader'] == 'NGC' ||
                   _certPendingConfirm!['_grader'] == 'CAC' ||
                   _certPendingConfirm!['_grader'] == 'CACG')) ...[
                const SizedBox(height: 16),
                _buildManualCertEntryCard(_certPendingConfirm!),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Scan error card showing friendly retry and fallback options.
  Widget _buildScanErrorCard({
    String? errorMessage,
    VoidCallback? onRetry,
    VoidCallback? onChoosePhoto,
    VoidCallback? onManual,
  }) {
    final msg = errorMessage ?? _scanErrorMsg;
    if (msg == null && _scanErrorType == null) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final retryAction = onRetry ?? () => _scanSlabPhoto();
    final choosePhotoAction = onChoosePhoto ?? () => _scanSlabPhoto(directSource: ImageSource.gallery);
    final manualAction = onManual ?? () {
      _pcgsSingleFocusNode.requestFocus();
    };

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF332024) : const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isDark ? const Color(0xFF991B1B) : const Color(0xFFF87171)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  msg ?? 'Scan error',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? const Color(0xFFFECACA) : const Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: retryAction,
                icon: const Icon(Icons.refresh, size: 20),
                label: const Text('Try again',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(140, 56),
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              OutlinedButton.icon(
                onPressed: choosePhotoAction,
                icon: const Icon(Icons.photo_library_outlined, size: 20),
                label: const Text('Choose a photo instead',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(140, 56),
                  foregroundColor: isDark ? Colors.white : const Color(0xFF1E293B),
                  side: BorderSide(color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              OutlinedButton.icon(
                onPressed: manualAction,
                icon: const Icon(Icons.keyboard_outlined, size: 20),
                label: const Text('Enter manually',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(140, 56),
                  foregroundColor: isDark ? Colors.white : const Color(0xFF1E293B),
                  side: BorderSide(color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Unified cert lookup — dispatches to PCGS live API or NGC/CAC manual entry.
  // NET-093: Slab photo → cert # pre-fill
  void _launchCertPhotoScan() {
    _scanSlabPhoto();
  }

  Future<void> _scanSlabPhoto({ImageSource? directSource}) async {
    setState(() {
      _scanErrorMsg = null;
      _scanErrorType = null;
    });
    try {
      ImageSource? source = directSource;
      if (source == null && mounted) {
        source = await showModalBottomSheet<ImageSource>(
          context: context,
          builder: (_) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.camera_alt_outlined),
                  title: const Text('Take a photo', style: TextStyle(fontSize: 18)),
                  onTap: () => Navigator.pop(context, ImageSource.camera),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Choose from photos', style: TextStyle(fontSize: 18)),
                  onTap: () => Navigator.pop(context, ImageSource.gallery),
                ),
              ],
            ),
          ),
        );
      }
      if (source == null) return;

      XFile? picked;
      try {
        picked = await ImagePicker().pickImage(
          source: source,
          maxWidth: isNativePhone ? 1600 : 1920,
          maxHeight: isNativePhone ? 1600 : 1920,
          imageQuality: isNativePhone ? 75 : 85,
        );
      } on PlatformException catch (e) {
        final msg = e.toString().toLowerCase();
        if (msg.contains('camera') || msg.contains('device') || msg.contains('not found') || msg.contains('notfound')) {
          if (mounted) {
            setState(() {
              _scanErrorType = 'no_camera';
              _scanErrorMsg = 'No camera found on this device — upload a photo file instead.';
            });
          }
          return;
        }
        rethrow;
      } catch (e) {
        final msg = e.toString().toLowerCase();
        if (msg.contains('notfounderror') || msg.contains('not found') ||
            msg.contains('camera') || msg.contains('devices not found') ||
            msg.contains('permissions-policy') || msg.contains('not allowed') ||
            msg.contains('permission denied')) {
          if (mounted) {
            setState(() {
              _scanErrorType = 'no_camera';
              _scanErrorMsg = 'No camera found on this device — upload a photo file instead.';
            });
          }
          return;
        }
        rethrow;
      }

      if (picked == null) return;

      Uint8List bytes;
      try {
        bytes = await picked.readAsBytes();
      } catch (e) {
        debugPrint('Error reading cert slab photo bytes: $e');
        if (mounted) {
          setState(() {
            _scanErrorType = 'read_error';
            _scanErrorMsg = 'Could not read slab photo. Please try again.';
          });
        }
        return;
      }
      final fileName = picked.name;
      final mime = fileName.endsWith('.png') ? 'image/png' : 'image/jpeg';

      if (!mounted) return;
      setState(() => _pcgsLookupLoading = true);

      final uri = Uri.parse('$kApiBaseUrl/api/scan_cert_number_upload');
      final streamed = await HttpAuthClient.multipartPost(
        uri,
        files: [
          http.MultipartFile.fromBytes(
            'file', bytes, filename: fileName,
            contentType: MediaType.parse(mime),
          ),
        ],
        timeout: const Duration(seconds: 30),
      );
      final body = await streamed.stream.bytesToString();

      if (!mounted) return;
      setState(() => _pcgsLookupLoading = false);

      if (streamed.statusCode == 200) {
        final data = jsonDecode(body) as Map<String, dynamic>;
        final rawCert = (data['cert_number'] as String? ?? '').trim();
        // Guard: reject scan artifacts — must be non-empty, clean alphanumeric,
        // and not a known bad placeholder value.
        final certNum = (rawCert.isEmpty ||
            rawCert.toLowerCase() == 'blurred' ||
            rawCert.toLowerCase() == 'unknown' ||
            rawCert.toLowerCase() == 'none' ||
            rawCert.toLowerCase().contains('blurred') ||
            !RegExp(r'^[0-9A-Za-z\-]+$').hasMatch(rawCert))
            ? '' : rawCert;
        final grader  = (data['grader'] as String? ?? '').trim().toUpperCase();

        // NEW: extract label fields
        final photoYear  = (data['year']         as String? ?? '').trim();
        final photoDenom = (data['denomination'] as String? ?? '').trim();
        final photoGrade = (data['grade']        as String? ?? '').trim();
        final photoMint  = (data['mint']         as String? ?? '').trim();
        final photoVariety = (data['variety']    as String? ?? '').trim();
        final hasLabelData = photoYear.isNotEmpty || photoDenom.isNotEmpty || photoGrade.isNotEmpty || photoMint.isNotEmpty;

        if (certNum.isNotEmpty) {
          final typedCert = _pcgsSingleCtrl.text.trim();
          String chosenCert = certNum;
          if (typedCert.isNotEmpty && typedCert != certNum) {
            // NET-375 / Item 1: Real showDialog when photo cert differs from typed cert
            final chosen = await showDialog<String>(
              context: context,
              builder: (ctx) => AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                title: const Text(
                  'Cert Number Conflict',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'The cert # on the photo differs from the number you typed.\n\nTyped cert #: $typedCert\nPhoto cert #: $certNum\n\nWhich number would you like to use?',
                        style: const TextStyle(fontSize: 18, height: 1.4),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        height: 56,
                        width: double.infinity,
                        child: OutlinedButton(
                          key: const Key('cert_conflict_keep_typed_button'),
                          onPressed: () => Navigator.of(ctx).pop(typedCert),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 56),
                            side: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(
                            'Keep the number I typed ($typedCert)',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Color(0xFF2563EB)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 56,
                        width: double.infinity,
                        child: ElevatedButton(
                          key: const Key('cert_conflict_use_photo_button'),
                          onPressed: () => Navigator.of(ctx).pop(certNum),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 56),
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(
                            'Use the number on the photo ($certNum)',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            if (!mounted) return;
            // If user dismisses dialog (taps outside), keep the typed cert # (safer default)
            chosenCert = chosen ?? typedCert;
          }

          setState(() {
            _pcgsSingleCtrl.text = chosenCert;
            if (grader == 'NGC' || grader == 'CAC' || grader == 'CACG' || grader == 'PCGS') {
              _certGrader = grader;
            }
            _scanResultText   = chosenCert;
            _scanResultGrader = grader.isNotEmpty ? grader : null;
            _scanErrorMsg  = null;
            _scanErrorType = null;

            // prefill manual entry fields from photo label
            if (hasLabelData) {
              if (photoYear.isNotEmpty)    _certManualYear.text  = photoYear;
              if (photoDenom.isNotEmpty)   _certManualDenom.text = photoDenom;
              if (photoGrade.isNotEmpty)   _certManualGrade.text = photoGrade;
              if (photoMint.isNotEmpty)    _certManualMint.text  = photoMint;
              if (photoVariety.isNotEmpty && _certManualNotes.text.isEmpty) {
                _certManualNotes.text = photoVariety;
              }
              // Item 5: coin name should come from cert lookup or manual entry, not slab label scan
              // Store photo_scan metadata in pending confirm
              _photoScanBanner = true;
              _photoScanTypedCert = null;
              if (_certPendingConfirm == null && (grader == 'NGC' || grader == 'CAC' || grader == 'CACG')) {
                _certPendingConfirm = {
                  '_grader': grader,
                  'certNo': chosenCert,
                  '_found': false,
                };
              } else if (_certPendingConfirm != null) {
                _certPendingConfirm!['certNo'] = chosenCert;
                if (grader.isNotEmpty) _certPendingConfirm!['_grader'] = grader;
              }
            }
          });
        } else if (hasLabelData) {
          // NET-401 (5): Front photo or label scan without cert # (e.g. CACG front slab, or cert not in photo)
          final typedCert = _pcgsSingleCtrl.text.trim();
          final effectiveGrader = grader.isNotEmpty ? grader : (_certGrader ?? 'NGC');
          setState(() {
            _certGrader = effectiveGrader;
            _scanResultText = typedCert.isNotEmpty ? typedCert : null;
            _scanResultGrader = effectiveGrader;
            _scanErrorMsg = null;
            _scanErrorType = null;
            if (photoYear.isNotEmpty)    _certManualYear.text  = photoYear;
            if (photoDenom.isNotEmpty)   _certManualDenom.text = photoDenom;
            if (photoGrade.isNotEmpty)   _certManualGrade.text = photoGrade;
            if (photoMint.isNotEmpty)    _certManualMint.text  = photoMint;
            if (photoVariety.isNotEmpty && _certManualNotes.text.isEmpty) {
              _certManualNotes.text = photoVariety;
            }
            _photoScanBanner = true;
            _photoScanBannerHint = 'Cert # not visible — photograph the back of the slab to add it';
            _certPendingConfirm = {
              '_grader': effectiveGrader,
              'certNo': typedCert,
              '_found': false,
            };
          });
        } else {
          final isBlurred = rawCert.toLowerCase().contains('blurred');
          setState(() {
            _scanErrorType = isBlurred ? 'blurred' : 'no_cert';
            _scanErrorMsg = isBlurred
                ? 'The photo is too blurry to read the certificate number. Please hold the camera steady or type the number in instead.'
                : (_certGrader == 'CACG'
                    ? "Couldn't read a cert number. Tip: For CACG slabs, the cert # is printed on the back of the slab beneath the barcode."
                    : "Couldn't read a cert number from that photo");
          });
        }

      } else {
        setState(() {
          _scanErrorType = 'error';
          _scanErrorMsg = "Scan didn't return a result — please try again";
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pcgsLookupLoading = false;
        final msg = e.toString().toLowerCase();
        if (msg.contains('timeout') || msg.contains('timed out')) {
          _scanErrorType = 'timeout';
          _scanErrorMsg = "Scan didn't return a result — please try again";
        } else if (msg.contains('notfound') || msg.contains('not found') || msg.contains('camera')) {
          _scanErrorType = 'no_camera';
          _scanErrorMsg = 'No camera found on this device — upload a photo file instead.';
        } else {
          _scanErrorType = 'error';
          _scanErrorMsg = "Scan didn't return a result — please try again";
        }
      });
    }
  }

  Future<void> _lookupCertUnified() async {
    final raw = _pcgsSingleCtrl.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a cert # before saving'),
        backgroundColor: Color(0xFFD97706),
      ));
      // Do NOT set _pcgsLookupError — that triggers the wrong PCGS fallback card.
      return;
    }
    final grader = _certGrader ?? _autoDetectGrader(raw);

    setState(() {
      _pcgsLookupResult = null;
      _pcgsLookupError = '';
      _certPendingConfirm = null;
      if (_scanResultText == null || raw != _scanResultText) {
        _photoScanBanner = false;
        _photoScanBannerHint = null;
        _photoScanTypedCert = null;
      }
    });

    if (grader == 'PCGS') {
      // Delegate to existing PCGS lookup
      await _lookupSingleCert();
      return;
    }

    // NGC, CAC, CACG, etc. — query unified cert lookup backend (benchmark / cached)
    final certClean = raw.contains('/') ? raw.split('/').last.trim() : raw;
    // Refuse slash-only input like "123/" that yields an empty cert number
    if (certClean.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a cert # before saving'),
        backgroundColor: Color(0xFFD97706),
      ));
      return;
    }

    setState(() {
      _pcgsLookupLoading = true;
    });

    Map<String, dynamic>? lookupData;
    try {
      final uri = Uri.parse('$kApiBaseUrl/api/cert_lookup');
      final resp = await HttpAuthClient.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'cert_num': certClean,
          'grader': grader,
        }),
      );
      if (resp.statusCode == 200) {
        final parsed = jsonDecode(resp.body) as Map<String, dynamic>;
        if (parsed['found'] == true) {
          lookupData = parsed;
        }
      }
    } catch (e) {
      debugPrint('Unified cert lookup failed: $e');
    }

    if (!mounted) return;
    setState(() {
      _pcgsLookupLoading = false;
      if (lookupData != null) {
        _certPendingConfirm = {
          '_grader': grader,
          'certNo': certClean,
          '_found': true,
        };
        _pcgsLookupError = '';
        final coinName = (lookupData['coin_name'] ?? '').toString();
        final year = (lookupData['year'] ?? '').toString();
        final grade = (lookupData['grade'] ?? '').toString();
        final denom = (lookupData['denomination'] ?? '').toString();
        final mint = (lookupData['mint'] ?? '').toString();

        _certManualCoinName.text = coinName.isNotEmpty
            ? coinName
            : (widget.initialCoinPreset?['name']?.toString() ?? '');
        _certManualYear.text = year.isNotEmpty
            ? year
            : (widget.initialCoinPreset?['year']?.toString() ?? '');
        _certManualGrade.text = grade;
        _certManualDenom.text = denom;
        if (mint.isNotEmpty) {
          _certManualMint.text = mint;
        }
        _certManualNotes.clear();
      } else {
        // NET-401 (4): Friendly not found card for NGC / CAC
        _certPendingConfirm = {
          '_grader': grader,
          'certNo': certClean,
          '_found': false,
        };
        _pcgsLookupError = '';
        // Pre-fill manual fields from preset if available, else clear
        if (widget.initialCoinPreset?['name'] != null) {
          _certManualCoinName.text = widget.initialCoinPreset!['name'].toString();
        } else if (!_photoScanBanner) {
          _certManualCoinName.clear();
        }
        if (widget.initialCoinPreset?['year'] != null) {
          _certManualYear.text = widget.initialCoinPreset!['year'].toString();
        } else if (!_photoScanBanner) {
          _certManualYear.clear();
        }
        if (!_photoScanBanner) {
          _certManualGrade.clear();
          _certManualDenom.clear();
          _certManualMint.clear();
        }
        _certManualNotes.clear();
      }
    });
  }

  /// Manual-entry confirm card shown for NGC and CAC (no public API).
  Widget _buildManualCertEntryCard(Map<String, dynamic> pending) {
    final grader = pending['_grader'] as String;
    final certNo = pending['certNo'] as String;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF2563EB),
          width: 2,
        ),
        boxShadow: [BoxShadow(
            color: Colors.black.withAlpha(6), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF1E3A8A),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(grader,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(
            grader == 'NGC'
                ? 'Enter NGC slab details below'
                : (grader == 'CACG' ? 'Enter CACG slab details below' : 'Enter CAC slab details below'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E293B)),
          )),
        ]),
        const SizedBox(height: 4),
        if (pending['_found'] == true) ...[
          Container(
            margin: const EdgeInsets.only(top: 6, bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: const Row(children: [
              Icon(Icons.check_circle_outline, size: 20, color: Color(0xFF16A34A)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cert details found. Please verify details below and save.',
                  style: TextStyle(fontSize: 18, color: Color(0xFF166534), height: 1.4),
                ),
              ),
            ]),
          ),
        ] else ...[
          Container(
            margin: const EdgeInsets.only(top: 6, bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFBD38D)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 24, color: Color(0xFFD97706)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        grader == 'NGC' ? 'NGC lookup coming soon' : 'Cert #$certNo ($grader) not found',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  grader == 'NGC'
                      ? "We can't look up NGC numbers automatically yet. Snap the label or type the details below."
                      : 'Cert #$certNo ($grader) was not found. $grader cert lookup is not available. Please scan the slab photo or enter details manually below.',
                  style: const TextStyle(fontSize: 18, color: Color(0xFF78350F), height: 1.4),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      height: 56,
                      child: ElevatedButton.icon(
                        key: const Key('cert_lookup_scan_slab_button'),
                        onPressed: _launchCertPhotoScan,
                        icon: const Icon(Icons.camera_alt, size: 22),
                        label: const Text(
                          'Take a photo of the label',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        // 18px photo scan banner
        if (_photoScanBanner) ...[ 
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF2563EB), width: 1),
            ),
            child: Text(
              _photoScanBannerHint ?? '📷 Read from your slab photo - please check before saving',
              style: const TextStyle(fontSize: 18, color: Color(0xFF1E3A8A), fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // Cert # (read-only if pre-filled, editable if empty)
        _certManualField(
          'Cert number',
          certNo.isNotEmpty ? TextEditingController(text: certNo) : _pcgsSingleCtrl,
          readOnly: certNo.isNotEmpty,
          hint: 'e.g. 1234567',
        ),
        const SizedBox(height: 14),
        _certManualField('Coin name / description', _certManualCoinName,
            hint: 'e.g. 1921 Morgan Dollar'),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _certManualField('Year', _certManualYear, hint: 'e.g. 1921',
              keyboardType: const TextInputType.numberWithOptions(decimal: false),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              webInputMode: 'numeric')),   // V8.7 Item 3: inputmode="numeric" on web
          const SizedBox(width: 14),
          Expanded(child: _certManualField('Mint mark', _certManualMint, hint: 'e.g. S, D, CC')),
          const SizedBox(width: 14),
          Expanded(child: _certManualField('Grade', _certManualGrade, hint: 'e.g. MS-64')),
        ]),
        const SizedBox(height: 14),
        _certManualField('Denomination', _certManualDenom, hint: 'e.g. Dollar'),
        const SizedBox(height: 14),
        _certManualField('Notes', _certManualNotes, hint: 'Any additional details...', maxLines: 2),
        const SizedBox(height: 20),

        // NET-093 / P7-V5: Verify link — open grader's public cert page before confirming
        // NGC URL uses numeric grade only (PF67→67, MS64→64) per certlookup format.
        ListenableBuilder(
          listenable: _certManualGrade,
          builder: (context, _) {
            final gradeText = _certManualGrade.text.trim();
            final hasGrade = gradeText.isNotEmpty;
            final isNgc = grader.toUpperCase() == 'NGC';
            final labelText = switch (grader.toUpperCase()) {
              'NGC' => 'Check this slab on ngccoin.com',
              'CAC' || 'CACG' => 'Check this slab on cacgrading.com',
              _     => 'Check this slab on pcgs.com',
            };

            return SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: () async {
                  if (isNgc && !hasGrade) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Enter your grade first'),
                      backgroundColor: Color(0xFFD97706),
                    ));
                    return;
                  }

                  final String verifyUrl;
                  switch (grader.toUpperCase()) {
                    case 'NGC':
                      final numericGrade = gradeText.replaceAll(RegExp(r'[^0-9]'), '');
                      final gradeSegment = numericGrade.isNotEmpty ? numericGrade : gradeText;
                      verifyUrl = 'https://www.ngccoin.com/certlookup/$certNo/$gradeSegment/';
                      break;
                    case 'CAC':
                    case 'CACG':
                      verifyUrl = 'https://www.cacgrading.com/cert-verify/$certNo';
                      break;
                    default:
                      verifyUrl = 'https://www.pcgs.com/cert/$certNo';
                  }
                  final uri = Uri.parse(verifyUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(labelText),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  visualDensity: VisualDensity.standard,
                  foregroundColor: const Color(0xFF2563EB),
                  side: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                  backgroundColor: Colors.white,
                  textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 14),

        // Confirm & Save button
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _certManualSaving ? null : () => _saveManualCertEntry(grader, certNo.isNotEmpty ? certNo : _pcgsSingleCtrl.text.trim()),
            icon: _certManualSaving
                ? const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.add_circle_outline_rounded, size: 20),
            label: Text(
              _certManualSaving
                  ? 'Saving...'
                  : 'Confirm & Add to My Collection',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 56),
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton(
            onPressed: () {
              setState(() {
                _certPendingConfirm = null;
                _pcgsSingleCtrl.clear();
              });
            },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              visualDensity: VisualDensity.standard,
              foregroundColor: const Color(0xFF64748B),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Cancel', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          grader == 'CAC'
              ? 'CAC verification is manual — details entered above.'
              : 'NGC cert details entered above.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, color: Color(0xFF334155)),
        ),
      ]),
    );
  }

  Widget _certManualField(String label, TextEditingController ctrl,
      {String? hint, bool readOnly = false, int maxLines = 1,
       TextInputType? keyboardType, List<TextInputFormatter>? inputFormatters,
       FocusNode? focusNode,          // V8.7: for web inputmode injection
       String? webInputMode}) {       // 'numeric', 'decimal', or null
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(
          fontSize: 18, fontWeight: FontWeight.w600,
          color: Color(0xFF334155), letterSpacing: 0.3)),
      const SizedBox(height: 6),
      TextField(
        controller: ctrl,
        focusNode: focusNode,
        readOnly: readOnly,
        maxLines: maxLines,
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        style: TextStyle(
            fontSize: 18,
            color: readOnly ? const Color(0xFF64748B) : const Color(0xFF1E293B)),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 18),
          filled: true,
          fillColor: readOnly ? const Color(0xFFF8FAFC) : Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
          focusedBorder: OutlineInputBorder(

              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5)),
        ),
      ),
    ]);
  }

  Future<bool> _showDuplicateCertDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706)),
          SizedBox(width: 8),
          Text('Duplicate Cert #', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ]),
        content: const Text('This cert # is already in your collection. Add another copy anyway?', style: TextStyle(fontSize: 18)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
            ),
            child: const Text('Add anyway'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _saveManualCertEntry(String grader, String certNo, {bool allowDuplicate = false}) async {
    // Empty-cert guard — must not write a coin with no cert number
    if (certNo.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a cert # before saving'),
        backgroundColor: Color(0xFFD97706),
      ));
      return; // _certManualSaving was never set true — no reset needed
    }
    setState(() => _certManualSaving = true);
    try {
      final grade = _certManualGrade.text.trim();
      final verifyLink = CoinModel.buildVerificationUrl(
            certificationNumber: certNo,
            gradingService: grader,
            condition: grade,
          ) ??
          '';

      final effectiveCond = grade.isNotEmpty ? grade : 'Ungraded';
      final coinDoc = <String, dynamic>{
        'certNo':               certNo,
        'cert_number':          certNo,
        'Certification Number': certNo,
        'Cert #':               certNo,
        'grader':               grader,
        'Grading Service':      grader,
        'grading_service':      grader,
        'CoinName':             _certManualCoinName.text.trim(),
        'Year':                 _certManualYear.text.trim(),
        'year':                 _certManualYear.text.trim(),
        ...(() {
          final resolved = MintHelpers.resolveTwoFieldMint(
            rawMintMark: _certManualMint.text.trim(),
            year: _certManualYear.text.trim(),
            series: _certManualCoinName.text.trim(),
            denomination: _certManualDenom.text.trim(),
          );
          return <String, dynamic>{
            'mint': resolved.mint,
            'mint_mark': resolved.mintMark,
            'Mint Mark': resolved.mintMark,
          };
        })(),
        'Grade':                grade,
        'grade':                grade,
        'Condition':            effectiveCond,
        'condition':            effectiveCond,
        'Denomination':         _certManualDenom.text.trim(),
        'Personal Notes':       _certManualNotes.text.trim(),
        'source':               _photoScanBanner ? 'photo_scan' : 'cert_manual_${grader.toLowerCase()}',
        'Added':                FieldValue.serverTimestamp(),
        'is_demo':              false,
        'is_demo_cleared':      false,
        'is_duplicate_allowed': allowDuplicate,
        // NET-093: public verify link stored as proof; every manual entry starts unverified
        'verify_link':          verifyLink,
        'verified':             false,
      };


      // ── Dup-add check (NET-087 / Task 3): backend is single checker ───────
      if (!allowDuplicate) {
        bool isDuplicate = false;
        try {
          final uri = Uri.parse('$kApiBaseUrl/api/cert_save');
          final payloadData = Map<String, dynamic>.from(coinDoc)..remove('Added');
          final resp = await HttpAuthClient.post(
            uri,
            body: jsonEncode({
              'cert_num': certNo,
              'grader': grader,
              'allow_duplicate': false,
              'coin_data': payloadData,
            }),
            timeout: const Duration(seconds: 4),
          );
          if (resp.statusCode == 409) {
            isDuplicate = true;
          }
        } catch (_) {}

        if (isDuplicate) {
          setState(() => _certManualSaving = false);
          final proceed = await _showDuplicateCertDialog();
          if (proceed) {
            await _saveManualCertEntry(grader, certNo, allowDuplicate: true);
          }
          return;
        }
      }


      final normalizedCertDoc = CoinDataNormalizer.normalizeCoinMap(coinDoc)
        ..['_norm_v2'] = true;

      final isDupe = await _checkAttributeDuplicate(normalizedCertDoc);
      if (isDupe) {
        normalizedCertDoc['possible_duplicate'] = true;
        normalizedCertDoc['duplicate_flag'] = 'Attribute match (Year, Mint, Denomination)';
      }

      final docRef = await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .add(normalizedCertDoc);
      BatchValuationService.instance.enqueueSingleCoin(
        AuthService.userEmail,
        docRef.id,
        normalizedCertDoc,
      );
      if (!mounted) return;
      setState(() {
        _certManualSaving  = false;
        _certPendingConfirm = null;
        _photoScanBanner = false;
        _photoScanBannerHint = null;
        _photoScanTypedCert = null;
        _pcgsSingleCtrl.clear();
        _certManualCoinName.clear();
        _certManualYear.clear();
        _certManualMint.clear();
        _certManualGrade.clear();
        _certManualDenom.clear();
        _certManualNotes.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isDupe ? 'Added 1 coin, flagged as possible duplicate' : '✅ $grader coin added to your collection!'),
        backgroundColor: isDupe ? Colors.amber[800]! : const Color(0xFF10B981),
        action: widget.onNavigate != null
            ? SnackBarAction(
                label: 'View',
                textColor: Colors.white,
                onPressed: () => widget.onNavigate!('My Collection'))
            : null,
      ));
      // NET-585: Auto-pop fullscreen cert flow on successful add (cuts 1 tap on Back button)
      if (widget.showCertFullScreen && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _certManualSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Couldn\'t save coin. Please try again.')),
        backgroundColor: Colors.red,
      ));
    }
  }

  // ─── PCGS Cert Verification Tab (legacy — kept for bulk import) ──────────

  // ignore: unused_element
  Widget _buildPcgsImportTab() {

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 64),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              // ── Hero header ─────────────────────────────────────────────
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF1E3A8A), Color(0xFF2563EB)]),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.verified_outlined, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Verify PCGS Certification', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF1E293B))),
                  Text('Look up a graded coin by its PCGS cert number and add it instantly.', style: TextStyle(color: Color(0xFF64748B), fontSize: 16)),
                ])),
              ]),
              const SizedBox(height: 20),

              // ── Main lookup card ─────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E6E9)),
                  boxShadow: [BoxShadow(color: Colors.black.withAlpha(5), blurRadius: 8, offset: const Offset(0, 2))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                  // Label row with help button
                  Row(children: [
                    const Text('PCGS Certification Number',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: Color(0xFF1E293B))),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: _showCertHelpDialog,
                      borderRadius: BorderRadius.circular(24),
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Icon(Icons.help_outline_rounded, size: 22, color: Color(0xFF2563EB)),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  const Text(
                    'Enter the number after the "/" on your PCGS slab (e.g. for "986403.70/53652580", enter 53652580)',
                    style: TextStyle(fontSize: 16, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 12),

                  // Input + Verify button row
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _pcgsSingleCtrl,
                        keyboardType: TextInputType.number,
                        onSubmitted: (_) => _lookupSingleCert(),
                        decoration: InputDecoration(
                          hintText: 'e.g.  53652580',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          prefixIcon: const Icon(Icons.tag, size: 18, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: _pcgsLookupLoading ? null : _lookupSingleCert,
                      icon: _pcgsLookupLoading
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.search_rounded, size: 18),
                      label: Text(_pcgsLookupLoading ? 'Searching...' : 'Verify'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ]),

                  // Error / fallback UI
                  if (_pcgsLookupError.isNotEmpty)
                    _buildCertLookupFallback(_pcgsLookupError),
                ]),
              ),

              // ── Lookup result card ───────────────────────────────────────
              if (_pcgsLookupResult != null) ...[
                const SizedBox(height: 16),
                _buildLookupResultCard(_pcgsLookupResult!),
              ],

              const SizedBox(height: 16),

              // ── Platform badge OR Advanced section ──────────────────────
              if (_hasPlatformToken)
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      leading: const Icon(Icons.verified_rounded, color: Color(0xFF10B981), size: 18),
                      title: const Text('Powered by Numista.AI',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF065F46))),
                      subtitle: const Text('API access included — no setup needed',
                          style: TextStyle(fontSize: 11, color: Color(0xFF10B981))),
                      initiallyExpanded: _showAdvancedToken,
                      onExpansionChanged: (v) => setState(() => _showAdvancedToken = v),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: _buildBulkImportSection(),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFFE2E6E9)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      leading: const Icon(Icons.tune_rounded, color: Color(0xFF64748B), size: 18),
                      title: const Text('Advanced Options',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                      subtitle: const Text('API token setup & bulk CSV import',
                          style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                      initiallyExpanded: _showAdvancedToken,
                      onExpansionChanged: (v) => setState(() => _showAdvancedToken = v),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Divider(height: 1),
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF7ED),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFFED7AA)),
                              ),
                              child: const Text(
                                '⚠️  A personal PCGS API token is required for lookups. '
                                'Generate yours free at pcgs.com/publicapi/documentation → click "Generate Token". '
                                'Tokens must be called from your browser — they cannot be shared.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF9A3412), height: 1.5),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(children: [
                              Expanded(
                                child: TextField(
                                  controller: _pcgsTokenCtrl,
                                  obscureText: true,
                                  decoration: InputDecoration(
                                    labelText: 'PCGS Bearer Token',
                                    hintText: 'Paste token here...',
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                    suffixIcon: _isLoadingToken
                                        ? const Padding(padding: EdgeInsets.all(10),
                                            child: SizedBox(width: 14, height: 14,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF94A3B8))))
                                        : _pcgsTokenSaved
                                            ? const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 18)
                                            : null,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: () async {
                                  final t = _pcgsTokenCtrl.text.trim();
                                  if (t.isEmpty) return;
                                  await PcgsImportService.saveToken(t);
                                  if (!mounted) return;
                                  setState(() => _pcgsTokenSaved = true);
                                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                    content: Text('✅ Token saved'), backgroundColor: Color(0xFF10B981)));
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: const Text('Save'),
                              ),
                            ]),
                            if (_pcgsTokenSaved) ...[
                              const SizedBox(height: 6),
                              const Text('✅ Token active — lookups ready.',
                                  style: TextStyle(color: Color(0xFF10B981), fontSize: 16)),
                            ],
                            const SizedBox(height: 20),
                            const Divider(),
                            _buildBulkImportSection(),
                          ]),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Bulk import section (shared by both paths) ──────────────────────────
  Widget _buildBulkImportSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Bulk Import from PCGS Registry CSV',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E293B))),
        const SizedBox(height: 4),
        const Text('Enter multiple cert numbers (one per line) or upload a PCGS registry CSV export to import your full graded collection.',
            style: TextStyle(fontSize: 18, color: Color(0xFF64748B))),

        const SizedBox(height: 10),
        TextField(
          controller: _pcgsCertCtrl,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: 'One cert number per line:\n53652580\n43521234\n43521235',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            contentPadding: const EdgeInsets.all(12),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          OutlinedButton.icon(
            onPressed: _pcgsImporting ? null : () async {
              final result = await FilePicker.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['csv', 'xlsx', 'pdf', 'png', 'jpg', 'jpeg'],
                withData: true,
              );
              if (result != null && result.files.isNotEmpty) {
                final file = result.files.first;
                const maxBytes = 20 * 1024 * 1024; // 20MB
                if (file.size > maxBytes) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('File exceeds 20MB limit. Please upload a smaller file.'),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                  }
                  return;
                }
                if (file.bytes != null) {
                  final csvText = String.fromCharCodes(file.bytes!);
                  _showInteractiveMappingWizard(csvText);
                }
              }
            },
            icon: const Icon(Icons.upload_file, size: 16),
            label: const Text('Upload CSV'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF7C3AED),
              side: const BorderSide(color: Color(0xFF7C3AED)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const SizedBox(width: 10),
          if (!_pcgsImporting)
            ElevatedButton.icon(
              onPressed: _pcgsTokenSaved ? _runPcgsImport : null,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Import All'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFE2E6E9),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            )
          else
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_pcgsStatusMsg, style: const TextStyle(fontSize: 16, color: Color(0xFF64748B))),
              const SizedBox(height: 6),
              ClipRRect(borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: _pcgsProgress, minHeight: 8,
                  backgroundColor: const Color(0xFFE2E6E9), color: const Color(0xFF10B981))),
            ])),
        ]),
        if (_pcgsLastResult != null) ...[
          const SizedBox(height: 12),
          _buildResultCard(_pcgsLastResult!),
        ],
      ]),
    );
  }

  // ─── Cert lookup fallback — shown when live lookup is unavailable ─────────

  Widget _buildCertLookupFallback(String errorMessage) {
    final certNo = _pcgsSingleCtrl.text.trim();
    final searchedGrader = _certGrader ?? _autoDetectGrader(certNo);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7ED),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFBD38D)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.warning_amber_rounded, size: 24, color: Color(0xFFD97706)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                certNo.isNotEmpty
                    ? 'Cert #$certNo ($searchedGrader) not found'
                    : 'Cert lookup not found',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Text(
            certNo.isNotEmpty
                ? 'Cert #$certNo ($searchedGrader) was not found. Please double-check the digits, pick a different grader if applicable, or type the coin details in directly.'
                : "We couldn't verify this cert number automatically. Please double-check the digits, pick a different grader if applicable, or type the coin details in directly.",
            style: const TextStyle(fontSize: 18, color: Color(0xFF78350F), height: 1.4),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: () {
                  setState(() {
                    _pcgsLookupError = '';
                  });
                  _lookupCertUnified();
                },
                icon: const Icon(Icons.refresh, size: 20),
                label: const Text('Try again', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(140, 56),
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _pcgsLookupError = '';
                    _tabController.animateTo(2); // Manual Entry tab
                  });
                },
                icon: const Icon(Icons.edit_note, size: 22),
                label: const Text('Type the coin in instead', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(220, 56),
                  foregroundColor: const Color(0xFF1E293B),
                  side: const BorderSide(color: Color(0xFF94A3B8)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ]),
      ),
    );
  }

  // ─── Lookup result preview card ──────────────────────────────────────────


  Widget _buildLookupResultCard(Map<String, dynamic> data) {
    // Supports both old PCGS API shape and new cloudscraper shape
    final designation = data['CoinName']?.toString()
        ?? data['Designation']?.toString()
        ?? data['variety']?.toString()
        ?? 'Unknown Coin';

    // Date field can be "2025-W" (new) or separate Year + MintMark (old API)
    final dateField   = data['Date']?.toString() ?? data['dateMintmark']?.toString() ?? '';
    final year        = data['Year']?.toString() ?? (dateField.contains('-') ? dateField.split('-').first : dateField);
    final mintMark    = data['MintMark']?.toString() ?? (dateField.contains('-') ? dateField.split('-').last : '');

    final grade       = data['Grade']?.toString()
        ?? data['displayGrade']?.toString()
        ?? data['GradeString']?.toString()
        ?? '';
    final pcgsNo      = data['PCGSNo']?.toString()
        ?? data['pcgsDisplayNo']?.toString()
        ?? '';
    final denomination = data['Denomination']?.toString() ?? '';
    final price       = data['PriceGuideValue'];
    final imgObverse  = data['ObverseImageURL']?.toString() ?? '';

    final yearMint = mintMark.isNotEmpty && mintMark != year
        ? '$year-$mintMark' : year;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF10B981), width: 2),
        boxShadow: [BoxShadow(color: const Color(0xFF10B981).withAlpha(20), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
          const SizedBox(width: 8),
          const Text('Coin Found!', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Color(0xFF10B981))),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: const Color(0xFF1E3A8A), borderRadius: BorderRadius.circular(20)),
            child: Text(grade, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
          ),
        ]),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Coin image if available
          if (imgObverse.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(imgObverse, width: 80, height: 80, fit: BoxFit.cover,
                  errorBuilder: (_, a, b) => const SizedBox()),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(designation, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E293B))),
            const SizedBox(height: 4),
            if (yearMint.isNotEmpty || denomination.isNotEmpty)
              Text(
                [if (yearMint.isNotEmpty) yearMint, if (denomination.isNotEmpty) denomination].join(' · '),
                style: const TextStyle(fontSize: 16, color: Color(0xFF64748B)),
              ),
            if (pcgsNo.isNotEmpty)
              Text('PCGS# $pcgsNo', style: const TextStyle(fontSize: 16, color: Color(0xFF94A3B8))),
            const SizedBox(height: 6),
            // Population
            if ((data['Population'] ?? '').toString().isNotEmpty && data['Population'].toString() != '0')
              Text('Pop: ${data['Population']} | Higher: ${data['PopHigher'] ?? 0}',
                  style: const TextStyle(fontSize: 16, color: Color(0xFF64748B))),
            // Price guide
            if (price != null && price != 0) ...[ 
              const SizedBox(height: 4),
              Text('Price Guide: \$$price', style: const TextStyle(fontSize: 16, color: Color(0xFF059669), fontWeight: FontWeight.w600)),
            ],
            // NFC badge — critical fraud protection notice
            if (data['IsNFCSecure'] == true) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF93C5FD)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: const [
                  Icon(Icons.nfc_rounded, size: 14, color: Color(0xFF2563EB)),
                  SizedBox(width: 4),
                  Text('NFC Secured — tap slab label to verify authenticity',
                      style: TextStyle(fontSize: 16, color: Color(0xFF1E40AF), fontWeight: FontWeight.w500)),
                ]),
              ),
            ],
          ])),
        ]),
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 12),
        // NET-093: Verify on PCGS.com before confirming add
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () async {
              final cert = _parseCertNumber(_pcgsSingleCtrl.text.trim());
              final uri = Uri.parse('https://www.pcgs.com/cert/$cert');
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('Verify on PCGS.com →'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF1D4ED8),
              side: const BorderSide(color: Color(0xFF93C5FD)),
              backgroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 10),
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _pcgsSingleAdding ? null : _addLookupResultToCollection,
            icon: _pcgsSingleAdding
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: Text(_pcgsSingleAdding ? 'Adding...' : 'Add to My Collection'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('After adding, open My Collection to fill in cost, retailer, and storage details.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: Color(0xFF94A3B8))),
      ]),
    );
  }


  Widget _buildResultCard(PcgsImportResult result) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _isDark ? [const Color(0xFF064E3B), const Color(0xFF065F46)] : [Colors.white, const Color(0xFFF4F4F2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.check_circle, color: Colors.green, size: 22),
            const SizedBox(width: 10),
            Text('Import Complete', style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontWeight: FontWeight.w900, fontSize: 18)),
          ]),
          const SizedBox(height: 20),
          Row(
            children: [
              _resultStat('${result.successCount}', 'Coins Added', _isDark ? Colors.white : const Color(0xFF0F172A)),
              const SizedBox(width: 24),
              _resultStat('${result.duplicateCount}', 'Duplicates Skipped', _isDark ? Colors.white70 : const Color(0xFF5A5C69)),
              const SizedBox(width: 24),
              _resultStat('${result.failedCount}', 'Failed', result.failedCount > 0 ? const Color(0xFFFCA5A5) : (_isDark ? Colors.white70 : const Color(0xFF5A5C69))),
            ],
          ),
          if (result.failedCerts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Divider(color: _isDark ? Colors.white24 : Colors.black12),
            const SizedBox(height: 8),
            Text(
              'Failed cert numbers:\n${result.failedCerts.take(10).join(', ')}${result.failedCerts.length > 10 ? " ...and ${result.failedCerts.length - 10} more" : ""}',
              style: TextStyle(color: _isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Widget _resultStat(String value, String label, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: TextStyle(color: color, fontSize: 28, fontWeight: FontWeight.w900)),
        Text(label, style: TextStyle(color: color.withAlpha(180), fontSize: 12)),
      ],
    );
  }

  // ─── Single-cert lookup ───────────────────────────────────────────────────

  /// Extracts a clean PCGS cert number from any format a user might paste:
  ///   "986403.70/53652580"  → "53652580"   (full slab label)
  ///   "00053652580"         → "53652580"   (barcode with leading zeros)
  ///   "5365 2580"           → "53652580"   (spaced)
  ///   "5365-2580"           → "53652580"   (dashed)
  ///   "53652580"            → "53652580"   (clean)
  String _parseCertNumber(String raw) {
    // Take the portion after '/' first (handles full slab label)
    var s = raw.contains('/') ? raw.split('/').last.trim() : raw.trim();
    // Remove spaces, dashes and non-digits
    s = s.replaceAll(RegExp(r'[\s\-]'), '');
    // Remove leading zeros if too long (barcode format)
    if (s.length > 9) s = s.replaceFirst(RegExp(r'^0+'), '');
    return s;
  }

  Future<void> _lookupSingleCert() async {
    final raw = _pcgsSingleCtrl.text.trim();
    final cert = _parseCertNumber(raw);

    if (cert.isEmpty || !RegExp(r'^\d{6,9}$').hasMatch(cert)) {
      setState(() => _pcgsLookupError = 'Please enter a valid 6–9 digit cert number (e.g. 53652580).');
      return;
    }
    if (!_pcgsTokenSaved) {
      setState(() => _pcgsLookupError = 'A PCGS API token is required. Expand the "Advanced" section below to add yours.');
      return;
    }

    setState(() {
      _pcgsLookupLoading = true;
      _pcgsLookupResult  = null;
      _pcgsLookupError   = '';
    });

    try {
      final data = await PcgsImportService.getCoinFactsByCertNo(certNo: cert);
      if (!mounted) return;
      if (data == null) {
        setState(() {
          _pcgsLookupLoading = false;
          _pcgsLookupError   = 'Cert #$cert not found in PCGS database. Double-check the number after the "/" on the slab label.';
        });
      } else {
        setState(() {
          _pcgsLookupLoading = false;
          _pcgsLookupResult  = data;
          _pcgsLookupError   = '';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pcgsLookupLoading = false;
        _pcgsLookupError   = NumistaErrorHelper.toUserFriendly(e, fallback: 'Cert lookup failed. Please verify the cert number and try again.');
      });
    }
  }

  Future<void> _addLookupResultToCollection({bool allowDuplicate = false}) async {
    if (_pcgsLookupResult == null) return;
    setState(() => _pcgsSingleAdding = true);
    try {
      final cert = _parseCertNumber(_pcgsSingleCtrl.text.trim());
      final mapped = PcgsImportService.mapToFirestoreSchema(_pcgsLookupResult!, certNo: cert);
      mapped['is_duplicate_allowed'] = allowDuplicate;
      // NET-093: public verify link stored as proof; PCGS lookup entries start unverified
      mapped['verify_link'] = CoinModel.buildVerificationUrl(
            certificationNumber: cert,
            gradingService: mapped['Grading Service']?.toString() ?? 'PCGS',
            condition: mapped['Condition']?.toString() ?? '',
          ) ??
          'https://www.pcgs.com/cert/$cert';
      mapped['verified'] = false;

      // ── Dup-add check (NET-087 / Task 3): backend is single checker ───────
      if (!allowDuplicate) {
        bool isDuplicate = false;
        try {
          final uri = Uri.parse('$kApiBaseUrl/api/cert_save');
          final payloadData = Map<String, dynamic>.from(mapped)..remove('importedAt');
          final resp = await HttpAuthClient.post(
            uri,
            body: jsonEncode({
              'cert_num': cert,
              'grader': 'PCGS',
              'allow_duplicate': false,
              'coin_data': payloadData,
            }),
            timeout: const Duration(seconds: 4),
          );
          if (resp.statusCode == 409) {
            isDuplicate = true;
          }
        } catch (_) {}

        if (isDuplicate) {
          setState(() => _pcgsSingleAdding = false);
          final proceed = await _showDuplicateCertDialog();
          if (proceed) {
            await _addLookupResultToCollection(allowDuplicate: true);
          }
          return;
        }
      }


      final normMapped = CoinDataNormalizer.normalizeCoinMap(mapped)
        ..['_norm_v2'] = true;

      final isDupe = await _checkAttributeDuplicate(normMapped);
      if (isDupe) {
        normMapped['possible_duplicate'] = true;
        normMapped['duplicate_flag'] = 'Attribute match (Year, Mint, Denomination)';
      }

      final docRef = await FirebaseFirestore.instance
          .collection(AuthService.coinsPath)
          .add(normMapped);
      BatchValuationService.instance.enqueueSingleCoin(
        AuthService.userEmail,
        docRef.id,
        normMapped,
      );
      if (!mounted) return;
      setState(() {
        _pcgsSingleAdding  = false;
        _pcgsLookupResult  = null;
        _pcgsSingleCtrl.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isDupe ? 'Added 1 coin, flagged as possible duplicate' : '✅ Coin added to your collection!'),
        backgroundColor: isDupe ? Colors.amber[800]! : const Color(0xFF10B981),
        action: widget.onNavigate != null
            ? SnackBarAction(label: 'View', textColor: Colors.white, onPressed: () => widget.onNavigate!('My Collection'))
            : null,
      ));
      // NET-585: Auto-pop fullscreen cert flow on successful add (cuts 1 tap on Back button)
      if (widget.showCertFullScreen && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _pcgsSingleAdding = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Couldn\'t add coin from PCGS. Please check your cert number and try again.'),
        backgroundColor: Colors.red,
      ));
    }
  }

  void _showCertHelpDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.help_outline, color: Color(0xFF2563EB)),
          SizedBox(width: 8),
          Text('Finding Your Cert Number', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8)),
              child: const Text(
                'On a PCGS slab, you\'ll see two numbers separated by a slash:\n\n'
                '  986403.70 / 53652580\n\n'
                '• The number BEFORE the "/" is the PCGS Coin Number (identifies the coin type)\n'
                '• The number AFTER the "/" is the Certification Number\n\n'
                'Enter just the number after the slash — that\'s your cert number.',
                style: TextStyle(fontSize: 18, height: 1.5, color: Color(0xFF1E3A8A)),
              ),
            ),
            const SizedBox(height: 12),
            const Text('For example, on a slab labelled:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(6)),
              child: const Text('986403.70 / 53652580',
                  style: TextStyle(color: Color(0xFF38BDF8), fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(height: 6),
            const Text('→ Enter: 53652580', style: TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.w600, fontSize: 18)),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it', style: TextStyle(fontSize: 18)))],
      ),
    );
  }

  Future<void> _runPcgsImport() async {
    final rawInput = _pcgsCertCtrl.text.trim();
    if (rawInput.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter at least one PCGS certification number.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    // Parse cert numbers from the text area
    final certNumbers = rawInput
        .split(RegExp(r'[\n,\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && RegExp(r'^\d+$').hasMatch(s))
        .toList();

    if (certNumbers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No valid cert numbers found. Cert numbers should be numeric only.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() {
      _pcgsImporting   = true;
      _pcgsProgress    = 0;
      _pcgsLastResult  = null;
      _pcgsStatusMsg   = 'Connecting to PCGS...';
    });

    try {
      final result = await PcgsImportService.importByCertNumbers(
        certNumbers: certNumbers,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _pcgsProgress  = done / total;
              _pcgsStatusMsg = 'Importing coin $done of $total...';
            });
          }
        },
      );

      if (!mounted) return;
      setState(() {
        _pcgsImporting  = false;
        _pcgsProgress   = 1.0;
        _pcgsLastResult = result;
      });

      if (result.successCount > 0 && widget.onNavigate != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${result.successCount} coins imported! View in My Collection.'),
            backgroundColor: const Color(0xFF10B981),
            action: SnackBarAction(
              label: 'View',
              textColor: Colors.white,
              onPressed: () => widget.onNavigate!('My Collection'),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _pcgsImporting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Import failed. Please check your file format and try again.')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }



  /// Shows a bottom sheet to select how many checklist pages to scan.



  Widget _buildProcessingOverlay() {
    // While progress == 0 (waiting on the AI to process a single file),
    // use an indeterminate indicator so the bar bounces rather than sitting empty.
    final double? progressValue =
        _processingProgress <= 0 ? null : _processingProgress;

    return Container(
      color: Colors.black.withAlpha(120),
      child: Center(
        child: Card(
          elevation: 24,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 60, height: 60,
                  child: CircularProgressIndicator(
                      color: Color(0xFFF63366), strokeWidth: 5),
                ),
                const SizedBox(height: 24),
                Text(_statusMessage,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 18)),
                const SizedBox(height: 8),
                const Text(
                  'AI extraction typically takes 10–30 seconds for PDF files.',
                  style: TextStyle(
                      color: Color(0xFF64748B), fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: 300,
                  child: LinearProgressIndicator(
                    value: progressValue,
                    color: const Color(0xFFF63366),
                    backgroundColor: const Color(0xFFE2E6E9),
                  ),
                ),
                const SizedBox(height: 8),
                // Only show percentage for multi-file bulk uploads
                if (progressValue != null && _processingProgress > 0)
                  Text('${(_processingProgress * 100).toInt()}%',
                      style: const TextStyle(color: Color(0xFF64748B)))
                else
                  const Text('Working…',
                      style: TextStyle(color: Color(0xFF64748B))),
                const SizedBox(height: 12),
                const Text(
                  '💡 Tip: Keep this window open until processing completes.',
                  style: TextStyle(
                      color: Color(0xFF94A3B8), fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Quick Camera Scanner Logic & UI ────────────────────────────────────────

  Future<void> _pickCamImage(bool isObverse, ImageSource source) async {
    try {
      Uint8List? bytes;
      String? name;

      if (source == ImageSource.camera) {
        final result = await CameraCaptureService.capturePhoto(context);
        if (result == null) return;
        bytes = result.bytes;
        name = result.name;
      } else {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1920,
          maxHeight: 1920,
          imageQuality: 80,
        );
        if (picked == null) return;
        bytes = await picked.readAsBytes();
        name = picked.name;
      }

      setState(() {
        if (isObverse) {
          _camObverseBytes = bytes;
          _camObverseName = name;
        } else {
          _camReverseBytes = bytes;
          _camReverseName = name;
        }
        _camResult = null;
        _camError = null;
      });
    } catch (e) {
      final friendly = NumistaErrorHelper.toUserFriendly(e);
      setState(() => _camError = source == ImageSource.camera
          ? cameraErrorWithUploadHint(friendly)
          : friendly);
    }
  }

  // Slot taps call `_pickCamImage` directly so the file chooser stays inside
  // the user gesture. This sheet is kept for the camera/gallery choice and
  // is the anchor the hosting-copy test reads from this file.
  // ignore: unused_element
  void _showImageSourcePicker(bool isObverse) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 16),
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Color(0xFFF63366)),
              title: const Text('Take Photo (Webcam / Phone)'),
              onTap: () {
                Navigator.pop(ctx);
                _pickCamImage(isObverse, ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Color(0xFF4C8CDA)),
              title: const Text('Choose from Gallery / Files'),
              onTap: () {
                Navigator.pop(ctx);
                _pickCamImage(isObverse, ImageSource.gallery);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _runCameraScan() async {
    if (_camObverseBytes == null && _camReverseBytes == null) {
      setState(() => _camError = 'Please capture or upload at least one coin image.');
      return;
    }

    setState(() {
      _camLoading = true;
      _camError = null;
      _camResult = null;
    });

    try {
      final uri = Uri.parse('$kApiBaseUrl/api/identify_coin_photo');

      MediaType getMediaType(String filename) {
        final ext = filename.split('.').last.toLowerCase();
        final mime = {
          'png': 'image/png',
          'gif': 'image/gif',
          'webp': 'image/webp',
        }[ext] ?? 'image/jpeg';
        return MediaType.parse(mime);
      }

      final primaryBytes = _camObverseBytes ?? _camReverseBytes!;
      final primaryName = _camObverseBytes != null
          ? (_camObverseName ?? 'obverse.jpg')
          : (_camReverseName ?? 'reverse.jpg');

      final files = <http.MultipartFile>[
        http.MultipartFile.fromBytes(
          'image_a',
          primaryBytes,
          filename: primaryName,
          contentType: getMediaType(primaryName),
        ),
      ];

      if (_camObverseBytes != null && _camReverseBytes != null) {
        files.add(http.MultipartFile.fromBytes(
          'image_b',
          _camReverseBytes!,
          filename: _camReverseName ?? 'reverse.jpg',
          contentType: getMediaType(_camReverseName ?? 'reverse.jpg'),
        ));
      }

      final streamedResponse = await HttpAuthClient.multipartPost(
        uri,
        fields: {
          'user_email': AuthService.userEmail,
          'save_to_collection': 'false',
        },
        files: files,
        timeout: const Duration(seconds: 60),
      );
      final responseBody = await streamedResponse.stream.bytesToString();

      if (streamedResponse.statusCode == 200) {
        final data = jsonDecode(responseBody);
        final coin = data['coin'] as Map<String, dynamic>? ?? {};
        final confidence = (data['confidence'] as num?)?.toDouble() ?? 1.0;
        final resYear  = coin['Year']?.toString().trim() ?? '';
        final resDenom = coin['Denomination']?.toString().trim() ?? '';
        // Guard: if confidence is very low OR both year and denomination are
        // blank/None/Unknown, treat result as junk and show error card.
        final isJunk = confidence < 0.4 ||
            ((resYear.isEmpty || resYear == 'None') &&
             (resDenom.isEmpty || resDenom == 'Unknown'));
        if (isJunk) {
          setState(() {
            _camError = 'Could not identify this coin. Please try a clearer photo, or make sure the coin fills the frame.';
            _camLoading = false;
          });
          return;
        }
        setState(() {
          _camResult = data as Map<String, dynamic>;
          _camLoading = false;

          // Populate the text fields with identified metadata
          _picYear.text = coin['Year']?.toString() ?? '';
          _picDenom.text = coin['Denomination']?.toString() ?? '';
          _picSeries.text = coin['Program/Series']?.toString() ?? '';
          _picTheme.text = coin['Theme/Subject']?.toString() ?? '';
          final rawMint = coin['Mint Mark']?.toString() ?? '';
          _picMint.text = (rawMint.trim().toUpperCase() == 'W') ? 'W (West Point)' : rawMint;
          _picGrade.text = coin['Condition']?.toString() ?? '';
          _picMetal.text = coin['Metal Content']?.toString() ?? '';
          _picVariety.text = coin['Variety']?.toString() ?? '';
          _picGradingService.text = coin['Grading Service']?.toString() ?? coin['grading_service']?.toString() ?? '';
          _picCertNum.text = coin['Certification Number']?.toString() ?? coin['cert_number']?.toString() ?? '';
          _picCost.text = coin['Cost']?.toString() ?? '\$0.00';
          _picStorage.text = coin['Storage Location']?.toString() ?? '';
          var rawNotes = coin['Personal Notes']?.toString() ?? '';
          rawNotes = rawNotes.replaceAll(RegExp(r'reverse unobserved', caseSensitive: false), 'Back of coin not photographed');
          _picNotes.text = rawNotes;
        });

      } else {
        setState(() {
          _camError = 'AI scan failed: Server returned ${streamedResponse.statusCode}';
          _camLoading = false;
        });
      }
    } catch (e) {
      final isCorsLike = e.toString().toLowerCase().contains('load failed') ||
          e.toString().toLowerCase().contains('xmlhttprequest');
      setState(() {
        _camError = isCorsLike
            ? 'Upload blocked by your browser. For best results, use a desktop browser '
                '(Chrome or Edge on PC/Mac). Mobile Safari may block photo uploads.'
            : 'Scan temporarily unavailable — please try again in a moment.';
        _camLoading = false;
      });
    }
  }

  Future<void> _confirmAndSaveCameraCoin() async {
    if (_camObverseBytes == null && _camReverseBytes == null) {
      setState(() => _camError = 'Add a front or back photo before saving.');
      return;
    }

    setState(() {
      _camSaving = true;
      _camError = null;
    });

    try {
      // Fast-path save (AI-1): persist already-identified + user-edited fields without re-running Gemini Vision
      final uri = Uri.parse('$kApiBaseUrl/api/photo_id/save');

      MediaType getMediaType(String filename) {
        final ext = filename.split('.').last.toLowerCase();
        final mime = {
          'png': 'image/png',
          'gif': 'image/gif',
          'webp': 'image/webp',
        }[ext] ?? 'image/jpeg';
        return MediaType.parse(mime);
      }

      final files = <http.MultipartFile>[
        if (_camObverseBytes != null)
          http.MultipartFile.fromBytes(
            'image_a',
            _camObverseBytes!,
            filename: _camObverseName ?? 'obverse.jpg',
            contentType: getMediaType(_camObverseName ?? 'obverse.jpg'),
          ),
        if (_camReverseBytes != null)
          http.MultipartFile.fromBytes(
            'image_b',
            _camReverseBytes!,
            filename: _camReverseName ?? 'reverse.jpg',
            contentType: getMediaType(_camReverseName ?? 'reverse.jpg'),
          ),
      ];

      final existingCoin = _camResult?['coin'] is Map
          ? Map<String, dynamic>.from(_camResult!['coin'] as Map)
          : <String, dynamic>{};

      final fields = <String, String>{
        'user_email': AuthService.userEmail,
        'override_year': _picYear.text.trim(),
        'override_denom': _picDenom.text.trim(),
        'override_series': _picSeries.text.trim(),
        'override_theme': _picTheme.text.trim(),
        'override_mint': (_picMint.text.trim().toUpperCase() == 'W' || _picMint.text.trim().toUpperCase() == 'W (WEST POINT)') ? 'W' : _picMint.text.trim(),
        'override_grade': _picGrade.text.trim(),
        'override_metal': _picMetal.text.trim(),
        'override_variety': _picVariety.text.trim(),
        'override_cost': _picCost.text.trim(),
        'override_storage': _picStorage.text.trim(),
        'override_notes': _picNotes.text.trim(),
        'override_grading_service': _picGradingService.text.trim(),
        'override_cert_number': _picCertNum.text.trim(),
        'ai_estimated_value': (existingCoin['AI Estimated Value'] ?? '').toString(),
        'numismatic_report': (existingCoin['Numismatic Report'] ?? '').toString(),
        'ai_confidence': (existingCoin['ai_confidence'] ?? '').toString(),
      };

      final streamedResponse = await HttpAuthClient.multipartPost(
        uri,
        fields: fields,
        files: files,
        timeout: const Duration(seconds: 60),
      );
      final responseBody = await streamedResponse.stream.bytesToString();

      if (streamedResponse.statusCode == 200) {
        try {
          final parsed = jsonDecode(responseBody);
          if (parsed is Map<String, dynamic>) {
            final savedId = (parsed['doc_id'] ?? parsed['coin_id'] ?? '').toString();
            final savedCoin = parsed['coin'] is Map<String, dynamic>
                ? Map<String, dynamic>.from(parsed['coin'] as Map<String, dynamic>)
                : parsed;
            if (savedId.isNotEmpty) {
              BatchValuationService.instance.enqueueSingleCoin(
                AuthService.userEmail,
                savedId,
                savedCoin,
              );
            }
          }
        } catch (_) {}
        setState(() {
          _camSaving = false;
        });

        // Photo ID writes the coin immediately. Do not say it went to Review Hub.
        if (mounted) {
          _showPhotoSavedDialog();
          _resetCameraScanner();
        }
      } else if (streamedResponse.statusCode == 403 &&
          (responseBody.contains('tier_limit_exceeded') ||
              responseBody.contains('QUOTA_EXCEEDED'))) {
        String limitMsg =
            'You have reached your current vault item limit. Upgrade your plan to add more items.';
        try {
          final dec = jsonDecode(responseBody);
          if (dec is Map && dec['detail'] is Map && dec['detail']['message'] is String) {
            limitMsg = dec['detail']['message'] as String;
          }
        } catch (_) {}
        setState(() {
          _camError = limitMsg;
          _camSaving = false;
        });
        if (mounted) {
          UpgradePromptDialog.show(
            context,
            title: 'Vault Limit Reached',
            message: limitMsg,
            onSeePlans: () => PublicInfoShell.openPricing(
              context,
              returnRoute: 'Add New Coins',
            ),
          );
        }
      } else {
        setState(() {
          _camError = 'Save failed: Server returned ${streamedResponse.statusCode} ($responseBody)';
          _camSaving = false;
        });
      }
    } catch (e) {
      setState(() {
        _camError = NumistaErrorHelper.toUserFriendly(e);
        _camSaving = false;
      });
    }
  }

  void _resetCameraScanner() {
    setState(() {
      _camObverseBytes = null;
      _camReverseBytes = null;
      _camObverseName = null;
      _camReverseName = null;
      _camResult = null;
      _camError = null;
      _camLoading = false;
      _camSaving = false;
      
      _picYear.clear();
      _picDenom.clear();
      _picSeries.clear();
      _picTheme.clear();
      _picMint.clear();
      _picGrade.clear();
      _picMetal.clear();
      _picVariety.clear();
      _picGradingService.clear();
      _picCertNum.clear();
      _picCost.text = '\$0.00';
      _picStorage.clear();
      _picNotes.clear();
    });
  }

  Widget _imageCamPickerBox(String label, Uint8List? bytes, bool isObverse) {
    return Column(
      children: [
        GestureDetector(
          key: Key(isObverse ? 'cam_slot_front' : 'cam_slot_back'),
          onTap: () => _pickCamImage(isObverse, ImageSource.gallery),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: 200,
              maxHeight: 280,
              minWidth: double.infinity,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: bytes != null ? const Color(0xFF10B981) : const Color(0xFFCBD5E1),
                width: bytes != null ? 3 : 2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                )
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (bytes != null)
                    Center(
                      child: Image.memory(
                        bytes,
                        key: Key(isObverse ? 'cam_front_image' : 'cam_back_image'),
                        fit: BoxFit.contain,
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add_a_photo_outlined, color: Color(0xFF64748B), size: 36),
                            const SizedBox(height: 12),
                            Text(
                              label,
                              style: const TextStyle(
                                color: Color(0xFF334155),
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Tap to take a photo or choose from your library',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // Use Wrap to prevent overflow at narrow column widths (e.g. 360px per column at 800px viewport)
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          children: [
            SizedBox(
              height: 48,
              child: TextButton.icon(
                onPressed: () => _pickCamImage(isObverse, ImageSource.camera),
                icon: const Icon(Icons.photo_camera, size: 18, color: Color(0xFF4C8CDA)),
                label: const Text('Take Photo', style: TextStyle(fontSize: 18, color: Color(0xFF4C8CDA))),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: TextButton.icon(
                key: Key(isObverse ? 'cam_upload_front' : 'cam_upload_back'),
                onPressed: () => _pickCamImage(isObverse, ImageSource.gallery),
                icon: const Icon(Icons.upload, size: 18, color: Color(0xFF64748B)),
                label: const Text('Upload', style: TextStyle(fontSize: 18, color: Color(0xFF64748B))),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          ],
        )
      ],
    );
  }

  Widget _buildCameraScannerTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header callout / instruction ───────────────────────────────
              Row(
                children: [
                  Container(
                    width: 48, height: 48,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFEC4899), Color(0xFFF43F5E)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.photo_camera_outlined,
                        color: Colors.white, size: 26),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                       children: [
                        Text('Quick Camera Scanner',
                            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF1E293B))),
                        Text('Identify and catalog specimens directly via webcam or phone camera',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 18)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // ── Guidance Info Card ─────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline, color: Color(0xFF2563EB), size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Quick Camera Scan provides rapid identification and fast cataloging. '
                        'For high-resolution error analysis and estate-grade verification, '
                        'use the Desktop Agent with a high-res camera.',
                        style: TextStyle(
                          color: const Color(0xFF1E3A8A),
                          fontSize: 18,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 32),

              // ── Camera Photo Capture Boxes ──────────────────────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _imageCamPickerBox('Obverse (Front)', _camObverseBytes, true)),
                  const SizedBox(width: 16),
                  Expanded(child: _imageCamPickerBox('Reverse (Back)', _camReverseBytes, false)),
                ],
              ),
              const SizedBox(height: 24),

              // ── Error Display — 56px action buttons (NET-354 Item 1) ─────
              if (_camError != null) ...[
                _buildScanErrorCard(
                  errorMessage: _camError,
                  onRetry: () {
                    setState(() => _camError = null);
                  },
                  onChoosePhoto: () {
                    // The missing side. Front present and back absent picks back.
                    _pickCamImage(_camObverseBytes == null, ImageSource.gallery);
                  },
                  onManual: () {
                    if (widget.onNavigate != null) {
                      widget.onNavigate!('Type it in');
                    } else {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AddCoinsHub(
                            showManualFullScreen: true,
                            initialCoinPreset: widget.initialCoinPreset,
                          ),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 16),
              ],

              // ── Actions: Scan Button or Loader ─────────────────────────────
              if (_camLoading) ...[
                Center(
                  child: Card(
                    color: _isDark ? const Color(0xFF0F172A) : Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(color: Color(0xFFEC4899)),
                          const SizedBox(height: 16),
                          Text(
                            'Morgan is scanning your coin...',
                            style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Analyzing visual details & estimating grade...',
                            style: TextStyle(color: _isDark ? Colors.white54 : const Color(0xFF5A5C69), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ] else if (_camResult == null) ...[
                Center(
                  child: ElevatedButton.icon(
                    onPressed: (_camObverseBytes == null && _camReverseBytes == null) ? null : _runCameraScan,
                    icon: const Icon(Icons.flash_on_rounded, size: 20),
                    label: const Text('Scan Coin Now', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFEC4899),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.black12,
                      disabledForegroundColor: Colors.black26,
                      minimumSize: const Size(200, 56),
                      padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 4,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    '💡 Have a set or multiple coins in one photo? Ask Morgan with 📎 for automatic multi-coin detection!',
                    style: TextStyle(
                      fontSize: 12,
                      color: _isDark ? Colors.white60 : const Color(0xFF64748B),
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ] else ...[
                // ── AI Scan Results Preview Card ─────────────────────────────
                _buildCameraResultCard(),
              ],
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraResultCard() {
    return Card(
      color: const Color(0xFFF8FAFC),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Title Header
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.insights, color: Color(0xFFEC4899), size: 24),
                    SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'AI Identification Result',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  height: 48,
                  child: TextButton(
                    onPressed: _resetCameraScanner,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Scan Another', style: TextStyle(color: Color(0xFFEC4899), fontSize: 18, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 24, color: Color(0xFFE2E8F0)),

            // Edit Fields Group
            const Text(
              'Verify and edit the AI extracted details below before adding to your collection:',
              style: TextStyle(color: Color(0xFF64748B), fontSize: 18),
            ),
            const SizedBox(height: 20),

            // Form inputs
            _camInputField('Year', _picYear,
                keyboardType: const TextInputType.numberWithOptions(decimal: false),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
            const SizedBox(height: 12),
            _camInputField('Denomination', _picDenom),
            const SizedBox(height: 12),
            _camInputField('Program / Series', _picSeries),
            const SizedBox(height: 12),
            _camInputField('Theme / Subject', _picTheme),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _camInputField('Mint Mark', _picMint)),
                const SizedBox(width: 12),
                Expanded(child: _camInputField('Condition / Grade', _picGrade)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _camInputField('Grading Service', _picGradingService)),
                const SizedBox(width: 12),
                Expanded(child: _camInputField('Certification Number', _picCertNum)),
              ],
            ),
            const SizedBox(height: 12),
            _camInputField('Metal Content', _picMetal),
            const SizedBox(height: 12),
            _camInputField('Variety / Errors', _picVariety, maxLines: 2),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _camInputField('Cost Paid', _picCost,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))])),
                const SizedBox(width: 12),
                Expanded(child: _camInputField('Storage Location', _picStorage)),
              ],
            ),
            const SizedBox(height: 12),
            _camInputField('Personal Notes', _picNotes, maxLines: 3),
            const SizedBox(height: 20),

            // Inline error directly above Confirm & Save so scrolled users always see it (AI-1)
            if (_camError != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _camError!,
                        style: const TextStyle(color: Color(0xFF991B1B), fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Confirm & Save Button
            ElevatedButton.icon(
              onPressed: _camSaving ? null : _confirmAndSaveCameraCoin,
              icon: _camSaving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline, size: 20),
              label: Text(_camSaving ? 'Saving to Collection...' : 'Confirm & Save to Collection',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 56),
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 2,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _camSaving ? null : _resetCameraScanner,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 56),
                foregroundColor: const Color(0xFF64748B),
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Cancel', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _camInputField(String label, TextEditingController ctrl,
      {int maxLines = 1, TextInputType? keyboardType, List<TextInputFormatter>? inputFormatters}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
        const SizedBox(height: 6),
        TextField(
          controller: ctrl,
          maxLines: maxLines,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          style: const TextStyle(fontSize: 18, color: Color(0xFF1E293B)),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            fillColor: Colors.white,
            filled: true,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFEC4899), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  // ─── Interactive CSV Column Mapping Wizard & 5-Row Live Preview ────────────

  void _showInteractiveMappingWizard(String csvText) {
    final lines = csvText.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) return;

    List<String> parseCsvLine(String line) {
      final List<String> result = [];
      bool inQuotes = false;
      final StringBuffer current = StringBuffer();
      for (int i = 0; i < line.length; i++) {
        final char = line[i];
        if (char == '"') {
          inQuotes = !inQuotes;
        } else if (char == ',' && !inQuotes) {
          result.add(current.toString().trim().replaceAll('"', ''));
          current.clear();
        } else {
          current.write(char);
        }
      }
      result.add(current.toString().trim().replaceAll('"', ''));
      return result;
    }

    final headers = parseCsvLine(lines.first);
    final templateCerts = {'43521234', '80912345', '60123984'};
    final mockKeywords = ['example - delete me', 'placeholder'];
    final rawRows = lines.skip(1)
        .map(parseCsvLine)
        .where((r) {
          if (r.length < (headers.length / 2).floor()) return false;
          final hasExample = r.any((cell) {
            final trimmed = cell.trim().toLowerCase();
            return templateCerts.contains(trimmed) ||
                mockKeywords.any((keyword) => trimmed.contains(keyword));
          });
          return !hasExample;
        })
        .toList();
    if (rawRows.isEmpty) return;

    final certs = PcgsImportService.parseCertNumbersFromCsv(csvText);
    if (certs.isNotEmpty) {
      setState(() => _pcgsCertCtrl.text = certs.join('\n'));
    }

    String? findMatchingHeader(List<String> keywords) {
      for (final h in headers) {
        final lower = h.toLowerCase();
        if (keywords.any((k) => lower.contains(k))) return h;
      }
      return headers.isNotEmpty ? headers.first : null;
    }

    String? findOptionalHeader(List<String> keywords) {
      for (final h in headers) {
        final lower = h.toLowerCase();
        if (keywords.any((k) => lower.contains(k))) return h;
      }
      return null;
    }

    String selectedYearHeader = findMatchingHeader(['year', 'date']) ?? headers.first;
    String selectedMintHeader = findMatchingHeader(['mint', 'mm']) ?? (headers.length > 1 ? headers[1] : headers.first);
    String selectedDenomHeader = findMatchingHeader(['denom', 'type', 'coin', 'description', 'title', 'item']) ?? (headers.length > 2 ? headers[2] : headers.first);
    String selectedGradeHeader = findMatchingHeader(['grade', 'condition', 'pcgs', 'ngc', 'state']) ?? (headers.length > 3 ? headers[3] : headers.first);
    String selectedCostHeader = findMatchingHeader(['cost', 'price', 'paid', 'value', 'amount']) ?? (headers.length > 4 ? headers[4] : headers.first);
    String selectedVarietyHeader = findMatchingHeader(['variety', 'error', 'detail', 'attribute']) ?? (headers.length > 5 ? headers[5] : headers.first);
    String selectedRetailerHeader = findOptionalHeader(['retailer', 'website', 'dealer', 'seller', 'vendor', 'source', 'store']) ?? '(None)';
    String selectedInvoiceHeader = findOptionalHeader(['invoice', 'receipt', 'order']) ?? '(None)';
    String selectedNotesHeader = findOptionalHeader(['personal notes', 'note', 'comment', 'notes']) ?? '(None)';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setWizardState) {
            final previewRows = rawRows.take(5).toList();

            String getValue(List<String> row, String headerName) {
              if (headerName.isEmpty || headerName == '(None)') return '';
              final idx = headers.indexOf(headerName);
              if (idx >= 0 && idx < row.length) return row[idx];
              return '';
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: const [
                  Icon(Icons.table_chart, color: Color(0xFF7C3AED)),
                  SizedBox(width: 8),
                  Text('Spreadsheet Mapping Wizard', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                ],
              ),
              content: SizedBox(
                width: 750,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Map your file columns to the Numista Golden Schema standards. Check the 5-row live preview below before importing.',
                        style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 16,
                        runSpacing: 12,
                        children: [
                          _buildColumnMapperDropdown('Year', selectedYearHeader, headers, (val) => setWizardState(() => selectedYearHeader = val!)),
                          _buildColumnMapperDropdown('Mint Mark', selectedMintHeader, headers, (val) => setWizardState(() => selectedMintHeader = val!)),
                          _buildColumnMapperDropdown('Denomination / Type', selectedDenomHeader, headers, (val) => setWizardState(() => selectedDenomHeader = val!)),
                          _buildColumnMapperDropdown('Grade / Condition', selectedGradeHeader, headers, (val) => setWizardState(() => selectedGradeHeader = val!)),
                          _buildColumnMapperDropdown('Cost Basis (\$)', selectedCostHeader, headers, (val) => setWizardState(() => selectedCostHeader = val!)),
                          _buildColumnMapperDropdown('Variety', selectedVarietyHeader, headers, (val) => setWizardState(() => selectedVarietyHeader = val!)),
                          _buildColumnMapperDropdown('Retailer / Website', selectedRetailerHeader, headers, (val) => setWizardState(() => selectedRetailerHeader = val ?? '(None)'), optional: true),
                          _buildColumnMapperDropdown('Retailer Invoice #', selectedInvoiceHeader, headers, (val) => setWizardState(() => selectedInvoiceHeader = val ?? '(None)'), optional: true),
                          _buildColumnMapperDropdown('Personal Notes', selectedNotesHeader, headers, (val) => setWizardState(() => selectedNotesHeader = val ?? '(None)'), optional: true),
                        ],
                      ),
                      const SizedBox(height: 24),
                      const Text('🔍 5-Row Live Preview', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E293B))),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowHeight: 36,
                            dataRowMinHeight: 42,
                            dataRowMaxHeight: 42,
                            columns: const [
                              DataColumn(label: Text('Year', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Mint', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Denomination / Series', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Grade', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Cost', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Variety', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Retailer', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Invoice #', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Notes', style: TextStyle(fontWeight: FontWeight.bold))),
                            ],
                            rows: previewRows.map((r) {
                              return DataRow(cells: [
                                DataCell(Text(getValue(r, selectedYearHeader))),
                                DataCell(Text(getValue(r, selectedMintHeader))),
                                DataCell(Text(getValue(r, selectedDenomHeader))),
                                DataCell(Text(getValue(r, selectedGradeHeader))),
                                DataCell(Text(getValue(r, selectedCostHeader))),
                                DataCell(Text(getValue(r, selectedVarietyHeader))),
                                DataCell(Text(getValue(r, selectedRetailerHeader))),
                                DataCell(Text(getValue(r, selectedInvoiceHeader))),
                                DataCell(Text(getValue(r, selectedNotesHeader))),
                              ]);
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  icon: const Icon(Icons.check_circle, size: 18),
                  label: Text('Confirm & Import (${rawRows.length} Coins)'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final user = FirebaseAuth.instance.currentUser;
                    if (user == null || user.email == null) return;
                    final messenger = ScaffoldMessenger.of(context);
                    int count = 0;
                    for (final r in rawRows) {
                      final csvYear = getValue(r, selectedYearHeader);
                      final csvMintRaw = getValue(r, selectedMintHeader);
                      final csvDenom = getValue(r, selectedDenomHeader);
                      final csvVariety = getValue(r, selectedVarietyHeader);
                      final resolvedMint = MintHelpers.resolveTwoFieldMint(
                        rawMintMark: csvMintRaw,
                        year: csvYear,
                        denomination: csvDenom,
                        variety: csvVariety,
                      );
                      final itemData = {
                        // PascalCase keys matching _F.* UI constants
                        'Year': csvYear,
                        'mint': resolvedMint.mint,
                        'mint_mark': resolvedMint.mintMark,
                        'Mint Mark': resolvedMint.mintMark,
                        'Denomination': csvDenom,
                        'Condition': getValue(r, selectedGradeHeader),
                        'Cost': getValue(r, selectedCostHeader),
                        'Variety': csvVariety,
                        'Retailer/Website': getValue(r, selectedRetailerHeader),
                        'Retailer Invoice #': getValue(r, selectedInvoiceHeader),
                        'Personal Notes': getValue(r, selectedNotesHeader),
                        // Legacy lowercase keys for backward compat
                        'year': csvYear,
                        'denomination': csvDenom,
                        'condition': getValue(r, selectedGradeHeader),
                        'cost_basis': getValue(r, selectedCostHeader),
                        'variety': getValue(r, selectedVarietyHeader),
                        'retailer': getValue(r, selectedRetailerHeader),
                        'invoice_number': getValue(r, selectedInvoiceHeader),
                        'notes': getValue(r, selectedNotesHeader),
                        'status': 'pending_review',
                        'created_at': DateTime.now().toIso8601String(),
                      };
                      await FirebaseFirestore.instance
                          .collection('users')
                          .doc(user.email)
                          .collection('review_queue')
                          .add(itemData);
                      count++;
                    }
                    if (mounted) {
                      messenger.showSnackBar(SnackBar(
                        content: Text('Successfully imported $count coins into your Review Queue!'),
                        backgroundColor: const Color(0xFF10B981),
                      ));
                    }
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildColumnMapperDropdown(String fieldName, String currentValue, List<String> headers, ValueChanged<String?> onChanged, {bool optional = false}) {
    final list = optional ? ['(None)', ...headers] : headers;
    return Container(
      width: 220,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(fieldName, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
          DropdownButton<String>(
            value: list.contains(currentValue) ? currentValue : list.first,
            isExpanded: true,
            underline: const SizedBox(),
            icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF7C3AED)),
            style: const TextStyle(fontSize: 13, color: Color(0xFF1E293B)),
            items: list.map((h) => DropdownMenuItem(value: h, child: Text(h, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

}

/// Full-width quick entry choice card for Add Coins screen.
class QuickAddCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const QuickAddCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 80),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          ),
        ),
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Icon(icon, size: 32, color: const Color(0xFFF63366)),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: NumistaTheme.textLg,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios,
                  size: 16,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef _QuickAddCard = QuickAddCard;
