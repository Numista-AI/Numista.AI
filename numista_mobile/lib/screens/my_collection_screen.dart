import 'dart:async';
import 'dart:math' as math;
import 'package:intl/intl.dart' as intl;
import '../utils/numista_error_helper.dart';
import '../utils/text_sanitizer.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/valuation_mode_service.dart';
import '../services/morgan_action_bus.dart';
import 'currency_collection_screen.dart';
import 'unified_coin_detail_screen.dart';
import '../services/world_item_service.dart';
import '../services/auth_service.dart';
import '../utils/sold_item.dart';
import '../models/coin_model.dart';
import '../services/guest_seed_service.dart';
import '../services/coin_image_service.dart';
import '../services/coin_picture_picker.dart';
import '../utils/owned_storage_url.dart';
import '../widgets/grade_badge_widget.dart';
import '../widgets/signed_storage_image.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/http_auth_client.dart';
import 'dart:convert';
import '../services/melt_value_service.dart';
import '../services/batch_valuation_service.dart';
import '../services/coin_normalizer_service.dart';
import '../services/photo_sharing_service.dart';
import '../services/estate_report_service.dart';
import '../services/estate_profile_service.dart';
import '../models/estate_models.dart';
import 'coin_detail_screen.dart';
import '../widgets/morgan_guide_flow.dart'; // Morgan guide step advancement
import '../services/morgan_screen_state_registry.dart';
import '../widgets/header_stats_bar.dart';
import '../services/set_expansion_helper.dart';
import '../services/collection_stats_service.dart';
import '../utils/collection_item_labels.dart';
import '../utils/collection_valuation_label.dart';
import '../services/morgan_chat_context.dart';
import '../services/set_grouping_service.dart';
import '../utils/mint_helpers.dart';
import '../models/collection_row.dart';
import '../constants.dart';
import '../utils/collection_search_filter.dart';
import '../utils/collection_search_index.dart';
import '../widgets/collection_card_valuation_row.dart';
import '../widgets/collection_card_image.dart';
import '../widgets/batch_valuation_confirm_dialog.dart';
import '../widgets/custom_print_inventory_sheet.dart';
import '../models/inventory_container_model.dart';
import '../services/physical_inventory_service.dart';
import '../widgets/add_to_box_dialog.dart';
import '../widgets/find_related_coins_sheet.dart';

/// Same title the coin cards use: year, mint, and the design name.
String collectionCardDisplayTitle(Map<String, dynamic> m, {bool virtualChild = false}) {
  String read(String snake, String pascal) {
    final raw = (m[snake] ?? m[pascal] ?? '').toString().trim();
    if (raw.isEmpty || raw == 'None' || raw == 'null') return '';
    return raw;
  }

  final year = read('year', 'Year').replaceAll(RegExp(r'\.0+$'), '');
  final mintFacility = MintHelpers.readMintFacility(m);
  final rawMint = MintHelpers.readMintMark(m);
  final displayMint = MintHelpers.formatMintMarkForDisplay(
    mintFacility,
    rawMint,
    knownNoMintMark: m['mint_mark_verified_none'] == true,
  );
  final denom = read('denomination', 'Denomination');
  final theme = read('theme_subject', 'Theme/Subject');
  final series = read('program_series', 'Program/Series');
  final yearMint = displayMint.isEmpty
      ? year
      : (displayMint.startsWith('NMM')
          ? (year.isNotEmpty ? '$year $displayMint' : displayMint)
          : '$year$displayMint');
  var label = theme.isNotEmpty ? theme : (series.isNotEmpty ? series : denom);
  if (year.isNotEmpty) {
    label = label.replaceFirst(RegExp('^(${RegExp.escape(year)})\\s+\\1\\b'), year);
  }
  final startsWithYearMint = yearMint.isNotEmpty &&
      label.toLowerCase().startsWith(yearMint.toLowerCase());
  final startsWithYear = year.isNotEmpty &&
      label.toLowerCase().startsWith(year.toLowerCase());
  final String title;
  if (startsWithYearMint) {
    title = label.trim();
  } else if (startsWithYear) {
    if (displayMint.startsWith('NMM') && !label.toLowerCase().contains('nmm')) {
      final rest = label.substring(year.length).trim();
      title = '$yearMint $rest'.trim();
    } else {
      title = label.trim();
    }
  } else {
    title = '$yearMint $label'.trim();
  }
  final shown = title.isEmpty ? 'Coin' : title;
  return virtualChild ? '\u21b3 $shown' : shown;
}

/// Mint-aware collection row search matcher (supports "P", "NMM", "NMM (P)",
/// "1885 nmm (p)", "Philadelphia", plus SD Lot SKU / Invoice tokens like "#ST-78").
bool collectionRowMatchesSearch(Map<String, dynamic> m, String query) =>
    MyCollectionScreen.matchesCollectionSearchQuery(m, query);

// --- Field name constants -----------------------------------------------------
class _F {
  static const country          = 'Country';
  static const year             = 'Year';
  static const mintMark         = 'Mint Mark';
  static const denomination     = 'Denomination';
  static const programSeries    = 'Program/Series';
  static const themeSubject     = 'Theme/Subject';
  static const condition        = 'Condition';
  static const holderType       = 'Holder Type';
  static const gradingService   = 'Grading Service';
  static const gradingCert      = 'Certification Number';
  static const metalContent     = 'Metal Content';
  static const cost             = 'Cost';
  static const purchaseDate     = 'Purchase Date';
  static const retailerItemNo   = 'Retailer Item No.';
  static const retailerInvoice  = 'Retailer Invoice #';
  static const variety          = 'Variety';
  static const personalNotes    = 'Personal Notes';
  static const personalRef      = 'Personal Reference #';
  static const storageLocation  = 'Storage Location';
  // originalDesc removed — field exists in Firestore but not used in this screen

  // Internal/Legacy
  static const aiValue          = 'AI Estimated Value';
  static const meltValue        = 'Melt Value';
  static const isSilver         = 'Is Silver';
  static const pcgsNumber       = 'PCGS Number';
  static const imageObverse     = 'image_url_obverse';
  static const imageReverse     = 'image_url_reverse';
}

// --- Column definition --------------------------------------------------------
class _ColDef {
  final String field;
  final String header;
  final int    width;
  const _ColDef(this.field, this.header, this.width);
}

enum CollectionLimitMode { all, last50, last100 }

class MyCollectionScreen extends StatefulWidget {
  final String? initialTab;
  final Function(String)? onNavigate;
  /// Navigate to a screen AND pass an initial query (used for AI Deep Dive).
  final Function(String route, String query)? onNavigateWithQuery;
  final Function(String)? onTabChanged;
  @visibleForTesting
  final List<QueryDocumentSnapshot<Map<String, dynamic>>>? initialDocsForTest;
  /// Keeps the All-tab counts on the loading skeleton. Widget tests only.
  final bool holdCountsForTest;
  @visibleForTesting
  final bool initialIsCardViewForTest;

  const MyCollectionScreen({
    super.key,
    this.initialTab,
    this.onNavigate,
    this.onNavigateWithQuery,
    this.onTabChanged,
    this.initialDocsForTest,
    this.holdCountsForTest = false,
    this.initialIsCardViewForTest = true,
  });

  /// Matches both PascalCase/snake_case coin fields (with mint-aware
  /// word-boundary-safe NMM/(P) matching) and normalized Retailer Item No. /
  /// SKU / Invoice tokens (e.g. "ST78", "#ST-78", "st646a").
  static bool matchesCollectionSearchQuery(
    Map<String, dynamic> m,
    String rawQuery,
  ) {
    final trimmedQuery = rawQuery.trim().toLowerCase();
    if (trimmedQuery.isEmpty) return true;

    final denomCanonical = DenominationCanon.colloquialMap[trimmedQuery];
    const searchFields = [
      _F.year, 'year',
      _F.denomination, 'denomination',
      'Mint', 'mint', 'mint_facility',
      _F.country, 'country',
      _F.programSeries, 'program_series',
      _F.themeSubject, 'theme_subject',
      _F.variety, 'variety',
      _F.condition, 'condition',
      _F.gradingCert,
      _F.pcgsNumber,
      _F.meltValue,
      _F.aiValue, 'ai_estimated_value',
      _F.storageLocation, 'storage_location',
      _F.retailerItemNo, 'retailer_item_num', 'item_number', 'retailerItemNo',
      'retailer_item_no', 'sku',
      _F.retailerInvoice, 'retailer_invoice_num',
      'Retailer/Website', 'retailer_website', 'retailer',
    ];
    final metadataValues = <String>[
      for (final k in searchFields)
        if (m[k] != null && m[k].toString().trim().isNotEmpty) m[k].toString(),
    ];

    if (MintHelpers.matchesMintAwareSearch(
      trimmedQuery,
      metadataValues,
      mint: MintHelpers.readMintFacility(m),
      mintMark: MintHelpers.readMintMark(m),
      knownNoMintMark: m['mint_mark_verified_none'] == true,
      denomCanonical: denomCanonical,
    )) {
      return true;
    }

    // Normalized alphanumeric token matching (e.g. "#ST-78" <-> "ST78").
    // Skip when any query token is a mint code or "nmm" so single-letter "p"
    // or "(p)" cannot substring-match words like "Copper" or "Proof".
    const mintGuardTokens = {'p', 'd', 's', 'o', 'w', 'c', 'm', 'nmm'};
    final rawWhitespaceTokens = trimmedQuery.split(RegExp(r'\s+'));
    final hasMintToken = rawWhitespaceTokens.any((tok) {
      final stripped = tok.replaceAll(RegExp(r'^[()]+|[()]+$'), '');
      return mintGuardTokens.contains(stripped);
    });
    if (!hasMintToken) {
      final queryTokens = rawWhitespaceTokens
          .map(InventoryItemRecord.normalizeSearchToken)
          .where((t) => t.isNotEmpty)
          .toList();
      if (queryTokens.isNotEmpty) {
        final combinedNorm = InventoryItemRecord.normalizeSearchToken(
          [
            ...metadataValues,
            MintHelpers.readMintMark(m),
          ].where((s) => s.trim().isNotEmpty).join(' '),
        );
        if (queryTokens.every(combinedNorm.contains)) {
          return true;
        }
      }
    }
    return false;
  }

  @override
  State<MyCollectionScreen> createState() => _MyCollectionScreenState();
}

class _MyCollectionScreenState extends State<MyCollectionScreen> {

  // --- UI / filter state ---------------------------------------------------
  String _currentTab = 'All';
  /// R3: Sold items keep their doc but stay out of My Collection unless the user asks to see them.
  bool _showSold = false;
  bool _boxSelectMode = false;
  final Set<String> _selectedCoinIdsForBox = <String>{};
  String? _selectedCoinId;
  CollectionLimitMode _limitMode = CollectionLimitMode.all;
  String  _searchQuery      = '';
  String? _selectedMintMark;
  String? _selectedDenomination;
  Set<String>? _morganCoinIdsFilter;
  Set<String>? _relatedFilterIds;
  String? _relatedFilterLabel;

  // Snapshot-scoped search index & dropdown option cache (built once per snapshot)
  CollectionSearchIndex? _searchIndex;
  List<QueryDocumentSnapshot<Map<String, dynamic>>>? _indexedDocsRef;
  int _indexedDocsLen = -1;
  bool _indexedShowSold = false;
  String _indexedTab = '';
  List<CollectionRow>? _cachedVisibleRows;

  bool get _hasActiveFilters =>
      _searchQuery.trim().isNotEmpty ||
      _coinOriginFilter != 'All' ||
      _selectedMintMark != null ||
      _selectedDenomination != null ||
      (_morganCoinIdsFilter != null && _morganCoinIdsFilter!.isNotEmpty) ||
      (_relatedFilterIds != null && _relatedFilterIds!.isNotEmpty);

  void _clearAllFilters() {
    _searchDebounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _searchQuery = '';
      _coinOriginFilter = 'All';
      _selectedMintMark = null;
      _selectedDenomination = null;
      _morganCoinIdsFilter = null;
      _relatedFilterIds = null;
      _relatedFilterLabel = null;
    });
    MorganScreenStateRegistry.instance.updateContextData({
      'activeSearchQuery': '',
    });
  }

  /// Builds the precomputed CollectionSearchIndex once per Firestore snapshot /
  /// visibility toggle rather than re-scanning every row on each keystroke.
  void _ensureSnapshotCache() {
    final docs = _cachedCoinsDocs;
    if (_searchIndex != null &&
        identical(_indexedDocsRef, docs) &&
        _indexedDocsLen == docs.length &&
        _indexedShowSold == _showSold &&
        _indexedTab == _currentTab) {
      return;
    }
    final expanded = _expandedRows();
    final visible = _visibleCoinRows(expanded);
    _cachedVisibleRows = visible;
    _searchIndex = CollectionSearchIndex.build(visible);
    _indexedDocsRef = docs;
    _indexedDocsLen = docs.length;
    _indexedShowSold = _showSold;
    _indexedTab = _currentTab;
  }
  // _showInspector removed — inspector is now always expanded in the dialog
  // Default: sort by date added, newest first (column index -1 = special Added sort)
  // Users can click any column header to override.
  int     _sortColumnIndex  = -1;   // -1 = sort by Added timestamp
  bool    _sortAscending    = false; // false = newest first
  /// Default: hide columns where every visible row is empty
  bool    _showOnlyPopulated = true;
  // Card view first: TableView.builder has a history of web-release gray-screen
  // layout exceptions. Users can still switch to Table via the toggle.
  bool    _isCardView = true;

  final _searchCtrl      = TextEditingController();
  final _searchFocus     = FocusNode();
  Timer? _searchDebounce;
  
  Stream<QuerySnapshot<Map<String, dynamic>>>? _coinsStream;
  StreamSubscription<User?>? _authSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _coinsSnapSub;
  bool _isLoadingCoins = true;
  String? _coinsError;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _cachedCoinsDocs = [];
  Timer? _coinsTimeoutTimer;
  
  // ── Batch valuation progress ────────────────────────────────────────────────
  BatchValuationProgress _valuation = BatchValuationProgress();
  StreamSubscription<BatchValuationProgress>? _valuationSub;
  bool _valuationBannerDismissed = false;
  bool _isPreviewingValuation = false;

  // Scroll controllers for the TableView (horizontal + vertical)
  final _tvHorizCtrl     = ScrollController();
  final _tvVertCtrl      = ScrollController();
  // Per-coin upload progress (null = idle, 0.0-1.0 = uploading)
  double? _uploadProgressObverse;
  double? _uploadProgressReverse;


  // --- Coin origin filter state ('All', 'U.S.', 'World') ------------------
  String _coinOriginFilter = 'All';

  // --- Live spot prices (fetched once on mount, same endpoint as dashboard) --
  Map<String, double> _spotPrices = {};
  Map<String, dynamic> _completionStats = {};
  bool _isLoadingCompletion = true;
  bool _shownRemainingValuationPrompt = false;

  Future<void> _fetchSpotPrices() async {
    try {
      final resp = await HttpAuthClient.get(Uri.parse(
          '$kApiBaseUrl/api/spot_prices'));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (!mounted) return;
        setState(() {
          _spotPrices = {
            'Gold':      (data['Gold']      ?? 0).toDouble(),
            'Silver':    (data['Silver']    ?? 0).toDouble(),
            'Platinum':  (data['Platinum']  ?? 0).toDouble(),
            'Palladium': (data['Palladium'] ?? 0).toDouble(),
          };
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchCompletionStats() async {
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null || authUser.isAnonymous) return;  // demo: skip
    try {
      final userEmail = AuthService.userEmail;
      if (userEmail.isEmpty) return;
      
      final response = await HttpAuthClient.get(
        Uri.parse('$kApiBaseUrl/api/collection/completion_stats?user_email=$userEmail')
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (!mounted) return;
        setState(() {
          _completionStats = data;
          _isLoadingCompletion = false;
        });
      } else {
        if (!mounted) return;
        setState(() => _isLoadingCompletion = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingCompletion = false);
    }
  }

  // --- Colours (match dynamic dark/light brightness toggle) ----------------
  Color get _bg => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0B1120) : const Color(0xFFF4F4F2);
  Color get _surface => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1E2937) : Colors.white;
  Color get _text => Theme.of(context).brightness == Brightness.dark ? const Color(0xFFE8EAF0) : const Color(0xFF0F172A);
  Color get _subtext => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF8B92B4) : const Color(0xFF5A5C69);
  Color get _border => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2D3143) : const Color(0xFFE2E8F0);
  Color get _accent => Theme.of(context).brightness == Brightness.dark ? const Color(0xFFC9A227) : const Color(0xFF8C7355);

  static const _green     = Color(0xFF28A745);
  static const _red       = Color(0xFFDC3545);

  // --- Column definitions -------------------------------------------------------
  // AI Value sits right after Condition so it is visible without scrolling.
  // Metal and Melt Value moved right (after Cost) since they are reference data
  // that collectors check less frequently than the estimated value.
  static const _columns = [
    // Year and Mint are narrow + adjacent so they read as one unit (e.g. 2025 W)
    // but remain independently sortable columns.
    _ColDef(_F.year,             'Year',           48),
    _ColDef(_F.mintMark,         'Mint',           68),
    _ColDef(_F.denomination,     'Denomination',  110),
    _ColDef(_F.programSeries,    'Program/Series',160),
    _ColDef(_F.themeSubject,     'Theme/Subject', 140),
    _ColDef(_F.variety,          'Variety/Error', 120),
    _ColDef(_F.condition,        'Condition',      70),
    _ColDef(_F.gradingService,   'Service',        90),
    _ColDef(_F.gradingCert,      'Cert #',        120),
    _ColDef(_F.aiValue,          'AI Value',      100), // moved left — visible on load
    _ColDef(_F.cost,             'Cost',           90),
    _ColDef(_F.isSilver,         'Metal',          62), // moved right
    _ColDef(_F.meltValue,        'Melt Value',     80), // moved right
    _ColDef(_F.pcgsNumber,       'PCGS #',         80),
    _ColDef(_F.purchaseDate,     'Date',           80),
    _ColDef(_F.retailerItemNo,   'Item #',         80),
    _ColDef(_F.retailerInvoice,  'Invoice #',      90),
    _ColDef(_F.storageLocation,  'Location',      100),
  ];

  /// Currency formatter shared across all cost/value cells.
  static final _currencyFmt =
      intl.NumberFormat.currency(symbol: r'$', decimalDigits: 2);

  // --- Lifecycle -----------------------------------------------------------
  @override
  void initState() {
    super.initState();
    _isCardView = widget.initialIsCardViewForTest;
    if (widget.initialTab != null) {
      _currentTab = widget.initialTab!;
    } else {
      _loadDefaultTab();
    }
    _loadSortPreferences();
    final pendingIds = MorganActionBus.instance.pendingCollectionCoinIdsFilter;
    if (pendingIds != null && pendingIds.isNotEmpty) {
      _morganCoinIdsFilter = Set<String>.from(pendingIds);
      MorganActionBus.instance.pendingCollectionCoinIdsFilter = null;
    }
    MorganScreenStateRegistry.instance.markScreenHydrated(
      route: 'My Collection',
      hydrated: true,
      contextPatch: {
        'activeSearchQuery': _searchQuery,
      },
      targets: [
        MorganUiTarget(
          id: 'apply_collection_filter',
          label: 'Filter collection',
          isEnabled: true,
          onInvoke: ([params]) async {
            final q = params?['query']?.toString() ?? '';
            final rawIds = params?['coinIds'] as List<dynamic>?;
            if (mounted) {
              _searchCtrl.text = q;
              setState(() {
                _searchQuery = q.toLowerCase();
                if (rawIds != null) {
                  _morganCoinIdsFilter = rawIds.map((e) => e.toString()).toSet();
                }
              });
              MorganScreenStateRegistry.instance.updateContextData({
                'activeSearchQuery': q.toLowerCase(),
              });
            }
          },
        ),
      ],
    );

    if (widget.initialDocsForTest != null) {
      _cachedCoinsDocs = widget.initialDocsForTest!;
      _isLoadingCoins = false;
      _isLoadingCompletion = false;
    } else {
      _loadDefaultTab();
      _loadSortPreferences();

      // Listen to Firebase Auth state before binding collection stream
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user != null || GuestSeedService.isBrowseDemoMode) {
          _subscribeCoinsStream();
        } else {
          if (mounted) {
            setState(() {
              _isLoadingCoins = true;
              _coinsError = null;
              _cachedCoinsDocs = [];
            });
          }
        }
      });

      // If demo mode or user already present, kick off stream subscription immediately
      if (GuestSeedService.isBrowseDemoMode || FirebaseAuth.instance.currentUser != null) {
        _subscribeCoinsStream();
      }

      // Listen to batch valuation progress for the live badge in _buildFiltersRow
      _valuationSub = BatchValuationService.instance.progressStream.listen((p) {
        if (mounted) setState(() => _valuation = p);
      });
      _valuation = BatchValuationService.instance.current;
      // Restore persisted progress so AI Valuation badge appears after page refresh
      BatchValuationService.instance.restoreFromFirestore();

      _fetchSpotPrices();
      _fetchCompletionStats();
    }

    CoinNormalizerService.remainingUnvaluedCount
        .addListener(_onRemainingUnvaluedChanged);
    _onRemainingUnvaluedChanged();

    // Debounced search: 150ms after last keystroke before applying filter.
    // Short enough to feel instant; long enough to avoid per-character rebuilds.
    _searchCtrl.addListener(() {
      _searchDebounce?.cancel();
      _searchDebounce = Timer(Duration(milliseconds: 150), () {
        if (mounted) {
          setState(() => _searchQuery = _searchCtrl.text.toLowerCase());
          // Re-request focus after setState to guard against Flutter Web
          // losing the active text field during the rebuild cycle.
          _searchFocus.requestFocus();
          // If Morgan is on Step 1 of the collection guide (the search-box
          // tutorial step), advance to Step 2 now that the user has used search.
          // This makes the guide reactive and prevents it from mysteriously
          // disappearing due to Flutter web rebuild cycles.
          _tryAdvanceMorganSearchStep();
        }
      });
    });
  }

  Future<void> _loadSortPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final colIdx = prefs.getInt('col_sort_index');
      final asc = prefs.getBool('col_sort_asc');
      if (mounted && colIdx != null && asc != null) {
        setState(() {
          _sortColumnIndex = colIdx;
          _sortAscending = asc;
        });
      }
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        if (doc.exists && doc.data() != null) {
          final data = doc.data()!;
          if (data.containsKey('default_sort_field') && data.containsKey('default_sort_asc')) {
            final f = data['default_sort_field'] as String?;
            final a = data['default_sort_asc'] as bool?;
            if (f != null && a != null && mounted) {
              int foundIdx = -1;
              for (int i = 0; i < _columns.length; i++) {
                if (_columns[i].field == f) {
                  foundIdx = i;
                  break;
                }
              }
              setState(() {
                _sortColumnIndex = foundIdx;
                _sortAscending = a;
              });
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[MyCollection] Error loading sort prefs: $e');
    }
  }

  Future<void> _saveSortPreferences(int colIdx, bool asc) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('col_sort_index', colIdx);
      await prefs.setBool('col_sort_asc', asc);

      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final fieldName = (colIdx >= 0 && colIdx < _columns.length) ? _columns[colIdx].field : 'created_at';
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'default_sort_field': fieldName,
          'default_sort_asc': asc,
        }, SetOptions(merge: true));
      }
    } catch (e) {
      debugPrint('[MyCollection] Error saving sort prefs: $e');
    }
  }

  void _loadDefaultTab() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTab = prefs.getString('my_collection_default_tab');
    if (!mounted) return;
    final tab = widget.initialTab ?? savedTab ?? 'All';
    if (tab != _currentTab) {
      setState(() => _currentTab = tab);
    }
    // Parent may be mid-build (e.g. its own prefs load). Notify after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onTabChanged?.call(tab);
    });
  }

  void _onTabChanged(String tab) async {
    if (tab == _currentTab) return;
    setState(() {
      _currentTab = tab;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('my_collection_default_tab', tab);
    widget.onTabChanged?.call(tab);
  }

  @override
  void didUpdateWidget(MyCollectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Parent already owns initialTab. Sync locally for the upcoming build.
    // Do not setState (this runs during the parent's build) and do not
    // echo onTabChanged back — that was the web crash loop.
    if (widget.initialTab != null &&
        widget.initialTab != oldWidget.initialTab &&
        widget.initialTab != _currentTab) {
      _currentTab = widget.initialTab!;
    }
  }

  /// Advances the Morgan guide from Step 1 (search-box tutorial) to Step 2
  /// automatically when the user types their first search query.
  ///
  /// Only fires once per guide run: the guide must be on the collection flow
  /// AND on step 0 (the search step).  All other situations are ignored.
  void _tryAdvanceMorganSearchStep() {
    final gs = MorganGuideService.current.value;
    if (gs != null &&
        gs.guide.id == 'guide_collection' &&
        gs.step == 0 &&
        _searchCtrl.text.isNotEmpty) {
      MorganGuideService.next();
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _buildCoinsStream() {
    // Auth-primary gate: a real non-anonymous Firebase user always reads from
    // Firestore, regardless of the in-memory demo flag. The demo branch is only
    // reached when there is no authenticated user (Browse Demo path, State B).
    final authUser = FirebaseAuth.instance.currentUser;
    final isRealUser = authUser != null && !authUser.isAnonymous;

    if (!isRealUser && GuestSeedService.isBrowseDemoMode) {
      return GuestSeedService.getDemoCoinsStream().asBroadcastStream();
    }
    if (AuthService.coinsPath.contains('unknown')) {
      return const Stream.empty();
    }
    Query<Map<String, dynamic>> q =
        FirebaseFirestore.instance.collection(AuthService.coinsPath);
    if (_limitMode == CollectionLimitMode.last50) {
      q = q.limit(50);
    } else if (_limitMode == CollectionLimitMode.last100) {
      q = q.limit(100);
    }
    return q.snapshots().asBroadcastStream();
  }

  void _subscribeCoinsStream() {
    _coinsSnapSub?.cancel();
    _coinsTimeoutTimer?.cancel();

    final authUser = FirebaseAuth.instance.currentUser;
    final isRealUser = authUser != null && !authUser.isAnonymous;
    if (!isRealUser && !GuestSeedService.isBrowseDemoMode && AuthService.coinsPath.contains('unknown')) {
      if (mounted) {
        setState(() {
          _coinsError = 'Unauthenticated access attempt';
          _isLoadingCoins = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _isLoadingCoins = true;
        _coinsError = null;
      });
    }

    try {
      final stream = _buildCoinsStream().asBroadcastStream();
      _coinsStream = stream;

      // 6-second fallback timer if no first event arrives
      _coinsTimeoutTimer = Timer(const Duration(seconds: 6), () {
        if (mounted && _isLoadingCoins && _cachedCoinsDocs.isEmpty) {
          setState(() {
            _coinsError = 'Connection timed out';
            _isLoadingCoins = false;
          });
        }
      });

      _coinsSnapSub = stream.listen((snap) {
        _coinsTimeoutTimer?.cancel();
        MorganChatContextService.invalidate();
        if (mounted) {
          setState(() {
            _cachedCoinsDocs = snap.docs;
            _isLoadingCoins = false;
            _coinsError = null;
          });
        }
      }, onError: (e) {
        _coinsTimeoutTimer?.cancel();
        if (mounted) {
          setState(() {
            _coinsError = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not load your collection. Please try again.');
            _isLoadingCoins = false;
          });
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _coinsError = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not load your collection. Please try again.');
          _isLoadingCoins = false;
        });
      }
    }
  }

  /// DEC-013 Item 3: Both Est. and Value All open the plain-English
  /// confirmation dialog with live unvalued item count and today's allowance
  /// before starting any batch valuation.
  Future<void> _handleRequestBatchValuation() async {
    if (_isPreviewingValuation || _valuation.isRunning) return;
    setState(() {
      _isPreviewingValuation = true;
      _valuationBannerDismissed = false;
    });
    try {
      final preview = await BatchValuationService.instance.previewBatch();
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => BatchValuationConfirmDialog(preview: preview),
      );
      if (confirmed == true && mounted) {
        BatchValuationService.instance.start();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            NumistaErrorHelper.toUserFriendly(
              e,
              fallback: 'Could not check your daily estimate allowance right now. Please try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isPreviewingValuation = false);
      }
    }
  }

  Widget _buildBatchValuationBanner() {
    final v = _valuation;
    if (!v.isRunning && (!v.isPaused || _valuationBannerDismissed)) {
      return const SizedBox.shrink();
    }

    const Color bannerBg = Color(0xFFFFFFFF);
    const Color bannerBorder = Color(0xFF1D4F91);
    const Color textColor = Color(0xFF0B1A2E);
    const Color primaryBtn = Color(0xFF1D4F91);

    final int remaining = v.remaining;
    final String itemWord = remaining == 1 ? 'item' : 'items';

    late final String message;
    late final Widget actionButton;

    if (v.isRunning) {
      message =
          'Estimating your collection: ${v.completed} of ${v.total} done'
          '${v.etaLabel.isNotEmpty ? ' (${v.etaLabel})' : ''}.';
      actionButton = OutlinedButton(
        key: const Key('valuation_banner_pause_btn'),
        onPressed: () => BatchValuationService.instance.pause(),
        style: OutlinedButton.styleFrom(
          foregroundColor: textColor,
          side: const BorderSide(color: textColor, width: 1.5),
          minimumSize: const Size(110, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        child: const Text(
          'Pause',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
    } else if (v.stoppedByCap) {
      message =
          "Paused for today after reaching today's estimate allowance "
          '(${v.completed} of ${v.total} done). '
          'Your remaining $remaining $itemWord stay untouched and ready to continue tomorrow.';
      actionButton = OutlinedButton(
        key: const Key('valuation_banner_ok_btn'),
        onPressed: () => setState(() => _valuationBannerDismissed = true),
        style: OutlinedButton.styleFrom(
          foregroundColor: textColor,
          side: const BorderSide(color: textColor, width: 1.5),
          minimumSize: const Size(96, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        child: const Text(
          'OK',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
    } else {
      message =
          'Ready to continue estimating your collection: '
          '$remaining $itemWord left (${v.completed} of ${v.total} done).';
      actionButton = ElevatedButton(
        key: const Key('valuation_banner_continue_btn'),
        onPressed: _handleRequestBatchValuation,
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryBtn,
          foregroundColor: Colors.white,
          minimumSize: const Size(168, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          elevation: 0,
        ),
        child: const Text(
          'Continue Estimating',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
    }

    return Container(
      key: const Key('batch_valuation_status_banner'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bannerBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: bannerBorder, width: 1.5),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                v.isRunning ? Icons.autorenew : Icons.schedule,
                color: bannerBorder,
                size: 22,
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          actionButton,
        ],
      ),
    );
  }

  void _onRemainingUnvaluedChanged() {
    final rem = CoinNormalizerService.remainingUnvaluedCount.value;
    if (!mounted || rem <= 0 || _shownRemainingValuationPrompt) return;
    _shownRemainingValuationPrompt = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$rem unvalued coins remain after auto-cleanup. Value the rest now?',
          ),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Value All',
            onPressed: _handleRequestBatchValuation,
          ),
        ),
      );
    });
  }

  @override
  void dispose() {
    CoinNormalizerService.remainingUnvaluedCount
        .removeListener(_onRemainingUnvaluedChanged);
    _authSub?.cancel();
    _coinsSnapSub?.cancel();
    _coinsTimeoutTimer?.cancel();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _tvHorizCtrl.dispose();
    _tvVertCtrl.dispose();
    _valuationSub?.cancel();
    super.dispose();
  }

  // --- Sort + filter helpers -----------------------------------------------
  // ---------------------------------------------------------------------------
  // _sortKey — returns a Comparable that represents the column's logical sort
  // order for a single coin data map.  This mirrors _getCellValue logic so that
  // the sort order always matches what the user *sees* in the cell.
  // ---------------------------------------------------------------------------
  Comparable _sortKey(String field, Map<String, dynamic> m) {
    switch (field) {
      // ── AI Value ────────────────────────────────────────────────────────────
      // NET-372: Display logic prefers cpgRetail over raw AI Estimated Value.
      // Greysheet bid is removed from display and sorting.
      case _F.aiValue:
        final cpg = _parseNumber(m['cpgRetail']);
        final gVal = cpg;
        if (gVal > 0) return gVal;
        final av = m[_F.aiValue]?.toString() ?? '';
        return _parseAiValue(av); // strips ~, $, commas → double (0 if empty)

      // ── Condition ──────────────────────────────────────────────────────────
      // Sort by Sheldon numeric grade (0–70) so grades appear in proper order.
      // Blank / unknown values sort last (use -1 so they sink to the bottom
      // when ascending, which is more useful than floating to the top).
      case _F.condition:
        final raw = m[_F.condition]?.toString().trim() ?? '';
        return _conditionToGrade(raw); // returns double 0–70

      // ── Melt Value ─────────────────────────────────────────────────────────
      // Live value from spot prices if available, otherwise stored string.
      case _F.meltValue:
        if (_spotPrices.isNotEmpty) {
          final lv = MeltValueService.compute(
            metalContent: m[_F.metalContent]?.toString() ?? '',
            denomination: m[_F.denomination]?.toString() ?? '',
            spotPrices: _spotPrices,
          );
          return lv ?? 0.0;
        }
        final mv = m[_F.meltValue]?.toString() ?? '';
        return double.tryParse(mv.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;

      // ── Cost ───────────────────────────────────────────────────────────────
      case _F.cost:
        final raw = m[_F.cost]?.toString() ?? '';
        return double.tryParse(raw.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;

      // ── Year ───────────────────────────────────────────────────────────────
      case _F.year:
        // Dual-read: PascalCase 'Year' first, then lowercase 'year' fallback
        final raw = (m[_F.year] ?? m['year'])?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';
        final yearNum = double.tryParse(raw) ?? 0.0;
        // Composite key: Year | Theme/Subject | Mint Mark
        // Groups same-year same-design coins (e.g. 1999 NJ-P next to 1999 NJ-D)
        final theme = (m[_F.themeSubject] ?? m['theme_subject'])?.toString().toLowerCase() ?? '';
        final mint = (m[_F.mintMark] ?? m['mint_mark'])?.toString().toLowerCase() ?? '';
        return '${yearNum.toStringAsFixed(4).padLeft(10, '0')}|$theme|$mint';

      // ── Default: plain text (alphabetical) ─────────────────────────────────
      default:
        final v = m[field]?.toString().trim() ?? '';
        return (v == 'null' || v == 'nan') ? '' : v;
    }
  }

  // Converts a raw condition string → Sheldon grade (0–70).
  // Unknown/blank values return -1 so they sort consistently to the bottom.
  static double _conditionToGrade(String raw) {
    if (raw.isEmpty || raw == 'null') return -1;
    final lower = raw.toLowerCase();
    // Text shorthands
    if (lower == 'p-1'   || lower == 'p')    return 1;
    if (lower == 'fr-2'  || lower == 'fr')   return 2;
    if (lower == 'ag-3'  || lower == 'ag')   return 3;
    if (lower == 'g-4')                      return 4;
    if (lower == 'g-6')                      return 6;
    if (lower == 'g-8')                      return 8;
    if (lower == 'vg-10' || lower == 'vg')   return 10;
    if (lower == 'f-12')                     return 12;
    if (lower == 'f-15')                     return 15;
    if (lower == 'vf-20' || lower == 'vf')   return 20;
    if (lower == 'vf-25')                    return 25;
    if (lower == 'vf-30')                    return 30;
    if (lower == 'vf-35')                    return 35;
    if (lower == 'ef-40' || lower == 'xf-40' || lower == 'ef' || lower == 'xf') return 40;
    if (lower == 'ef-45' || lower == 'xf-45') return 45;
    if (lower == 'au-50' || lower == 'au50') return 50;
    if (lower == 'au-55' || lower == 'au55') return 55;
    if (lower == 'au-58' || lower == 'au58') return 58;
    // Circulated shorthand (mid-range estimate: ~25)
    if (lower.contains('circ') && !lower.contains('unc')) return 25;
    // Uncirculated shorthand (≈ MS-60)
    if (lower.contains('unc') || lower.contains('uncirculated')) return 60;
    // Proof (≈ PF-65)
    if (lower.contains('proof')) return 65;
    // MS-xx or PF-xx (e.g. "MS-65", "MS65", "PF-68")
    final msMatch = RegExp(r'(?:ms|pf|pr)[-\s]?(\d{1,2})', caseSensitive: false).firstMatch(lower);
    if (msMatch != null) return double.tryParse(msMatch.group(1)!) ?? 60;
    // Raw numeric Sheldon (stored as integer string)
    final n = double.tryParse(raw.replaceAll(RegExp(r'[^\d.]'), ''));
    return n ?? -1;
  }

  List<QueryDocumentSnapshot> _sorted(List<QueryDocumentSnapshot> raw) {
    final copy = List<QueryDocumentSnapshot>.from(raw);

    // Special case: index -1 = sort by Added/timestamp (most recently added first)
    if (_sortColumnIndex < 0) {
      copy.sort((a, b) {
        final ad = a.data() as Map<String, dynamic>;
        final bd = b.data() as Map<String, dynamic>;
        final aTs = ad['Added'] ?? ad['timestamp'] ?? ad['created_at'];
        final bTs = bd['Added'] ?? bd['timestamp'] ?? bd['created_at'];

        final aHas = aTs is Timestamp;
        final bHas = bTs is Timestamp;

        if (aHas && bHas) {
          // Both timestamped -- sort by time
          return _sortAscending ? aTs.compareTo(bTs) : bTs.compareTo(aTs);
        }
        // One has a timestamp, the other doesn't.
        // The timestamped coin was added via a known flow (newer) -- sort it first.
        if (aHas && !bHas) return _sortAscending ? 1  : -1;  // a newer > a first (desc)
        if (!aHas && bHas) return _sortAscending ? -1 : 1;   // b newer > b first (desc)
        // Neither has a timestamp -- stable fallback by doc ID
        return _sortAscending ? a.id.compareTo(b.id) : b.id.compareTo(a.id);
      });
      return copy;
    }

    final field = _columns[_sortColumnIndex].field;
    copy.sort((a, b) {
      final ak = _sortKey(field, a.data() as Map<String, dynamic>);
      final bk = _sortKey(field, b.data() as Map<String, dynamic>);
      // Compare: if both are numeric use numeric comparison, else string
      int cmp;
      if (ak is double && bk is double) {
        cmp = ak.compareTo(bk);
      } else {
        cmp = ak.toString().compareTo(bk.toString());
      }
      return _sortAscending ? cmp : -cmp;
    });
    return copy;
  }

  // ---------------------------------------------------------------------------
  // Fix B: CollectionRow pipeline — virtual set children as table rows
  // ---------------------------------------------------------------------------

  /// Dual-key field getter: tries snake_case first, then legacy PascalCase.
  /// Treats literal 'None' / 'null' strings (Python serialization artifacts)
  /// as empty so the fallback key can supply the real value.
  static String _rowField(Map<String, dynamic> data, String snakeKey, String legacyKey) {
    final s = data[snakeKey]?.toString();
    if (s != null && s.trim().isNotEmpty && s.trim() != 'None' && s.trim() != 'null') return s.trim();
    final l = data[legacyKey]?.toString();
    if (l != null && l.trim().isNotEmpty && l.trim() != 'None' && l.trim() != 'null') return l.trim();
    return '';
  }

  /// Map from snake_case helper keys to PascalCase _F constants.
  /// Used to stamp PascalCase aliases on virtual child data maps so that
  /// _getCellValue and _sortKey (which use _F constants) work without changes.
  static const _snakeToPascal = <String, String>{
    'year': _F.year,                  // 'Year'
    'denomination': _F.denomination,  // 'Denomination'
    'mint_mark': _F.mintMark,         // 'Mint Mark'
    'condition': _F.condition,        // 'Condition'
    'theme_subject': _F.themeSubject, // 'Theme/Subject'
    'program_series': _F.programSeries, // 'Program/Series'
    'country': _F.country,           // 'Country'
    'ai_estimated_value': _F.aiValue, // 'AI Estimated Value'
    'cost': _F.cost,                 // 'Cost'
    'item_type': 'Item Type',
  };

  /// Expand _cachedCoinsDocs into CollectionRows.
  /// Calls expandCollection() ONCE. One flat pass over allItems.
  /// Virtual child test: from_set != null && isNotEmpty.
  /// Exclusive rule: if real child docs exist for parent P, skip virtual children for P.
  List<CollectionRow> _expandedRows() {
    final maps = _cachedCoinsDocs
        .map((d) => (d.data() as Map<String, dynamic>?) ?? {})
        .toList();
    final ids = _cachedCoinsDocs.map((d) => d.id).toList();
    final expansion = expandCollection(maps, ids); // ONE call

    // Build parent_set_id exclusion set: which parents have real child docs?
    final parentSetIdSet = <String>{};
    for (final doc in _cachedCoinsDocs) {
      final m = (doc.data() as Map<String, dynamic>?) ?? {};
      final psid = m['parent_set_id']?.toString() ?? '';
      if (psid.isNotEmpty) parentSetIdSet.add(psid);
    }

    // Build snapshot lookup: docId → QueryDocumentSnapshot
    final snapById = <String, QueryDocumentSnapshot>{};
    for (final doc in _cachedCoinsDocs) {
      snapById[doc.id] = doc;
    }

    final List<CollectionRow> rows = [];

    for (final item in expansion.allItems) {
      final coinId = item['coin_id'] as String;
      final fromSet = item['from_set'];

      // Virtual child: from_set is non-null and non-empty
      if (fromSet != null && fromSet.toString().isNotEmpty) {
        // Exclusive rule: if real child docs exist for this parent, skip virtual
        if (parentSetIdSet.contains(fromSet)) continue;

        // Stamp PascalCase aliases so _getCellValue / _sortKey work
        final data = Map<String, dynamic>.from(item);
        for (final e in _snakeToPascal.entries) {
          if (data.containsKey(e.key) && !data.containsKey(e.value)) {
            data[e.value] = data[e.key];
          }
        }

        rows.add(CollectionRow(
          id: coinId,
          data: data,
          isVirtualChild: true,
          parentDocId: fromSet as String,
          snapshot: null,
        ));
      } else {
        // Real doc (parent or loose coin) — use the ORIGINAL Firestore snapshot
        // map, not the expansion projection. expandCollection()'s item is a
        // snake_case-only projection that drops photos, grades, metal, and every
        // PascalCase field that _getCellValue / Coin Inspector expect.
        // Virtual children still use stamped item (stamped in the branch above).
        final snap = snapById[coinId];
        final raw = (snap?.data() as Map<String, dynamic>?) ?? {};
        final data = Map<String, dynamic>.from(raw);
        // Safety backfill: if the snapshot is missing a PascalCase alias but
        // the expansion item has the snake equivalent, copy it in so dual-key
        // consumers work even on pre-contract legacy docs.
        for (final e in _snakeToPascal.entries) {
          if (!data.containsKey(e.value) && item.containsKey(e.key)) {
            data[e.value] = item[e.key];
          }
        }
        rows.add(CollectionRow(
          id: coinId,
          data: data,
          isVirtualChild: false,
          parentDocId: null,
          snapshot: snap,
        ));
      }
    }

    return rows;
  }

  /// Phase-1 visibility gate for Coins tab rows (shared by filter + option builders).
  List<CollectionRow> _visibleCoinRows(List<CollectionRow> rows) {
    return rows.where((row) {
      final m = row.data;
      if (m.isEmpty) return false;

      // Transferred & soft-voided items
      final tStatus = m['transferStatus']?.toString() ?? '';
      if (tStatus == 'transferred') return false;
      if (isVoidedItem(m)) return false;

      // Sold items (status == 'sold') are hidden unless "Show sold" is on
      if (isSoldItem(m) && !_showSold) return false;

      // Supplies
      final itemType = _rowField(m, 'item_type', 'Item Type').toLowerCase();
      final isSupply = m['is_supply'] == true || itemType == 'supply';
      if (isSupply) return false;

      // Non-destructive read fallback (AI-3): keep legacy misfiled currency/medals/other out of Coins tab
      const nonCoinTypes = {'paper_currency', 'medal', 'token', 'bar', 'exonumia', 'other'};
      if (_currentTab == 'Coins' && nonCoinTypes.contains(itemType)) {
        return false;
      }

      // Virtual children: tab gate
      if (row.isVirtualChild) {
        // Coins tab: only coin-type virtual children
        if (_currentTab == 'Coins' && itemType != 'coin' && itemType.isNotEmpty) {
          return false;
        }
        // All tab / other tabs: all virtual children pass
      }

      // Active filters reveal everything (including parent_set_id real children)
      if (_hasActiveFilters) return true;

      // Real docs: real parent_set_id children always show.
      // The exclusive rule in _expandedRows() already prevents virtual dupes
      // for parents that have real child docs.
      if (!row.isVirtualChild) {
        final parentSetId = m['parent_set_id']?.toString() ?? '';
        if (parentSetId.isNotEmpty) {
          // This is a real child doc — always visible
          return true;
        }
      }

      return true;
    }).toList();
  }

  /// Filter & rank CollectionRows using the snapshot-cached CollectionSearchIndex.
  /// - Transferred items / supplies / sold (unless shown): excluded in _visibleCoinRows
  /// - Origin filter (U.S. / World), Morgan coinIds, Related group IDs
  /// - Mint Mark + Denomination dropdowns + multi-word AND search + cert match tiering
  List<RankedRowResult> _filteredAndRankedRows() {
    _ensureSnapshotCache();
    final visible = _cachedVisibleRows!;
    final index = _searchIndex!;

    Set<String>? allowedIds;
    final hasOrigin = _coinOriginFilter != 'All';
    final hasMorgan = _morganCoinIdsFilter != null && _morganCoinIdsFilter!.isNotEmpty;
    final hasRelated = _relatedFilterIds != null && _relatedFilterIds!.isNotEmpty;

    if (hasOrigin || hasMorgan || hasRelated) {
      const usAllowList = {
        'united states', 'usa', 'us', 'united states of america', 'u.s.', 'u.s.a.',
        'united states mint', 'puerto rico', 'guam', 'u.s. virgin islands', 'usvi',
        'american samoa', 'northern mariana islands', 'confederate states', 'csa', 'us philippines'
      };
      const usDenoms = {
        'quarter dollar', 'quarter', 'dime', 'one cent', 'cent', 'penny',
        'lincoln cent', 'jefferson nickel', 'half dollar', 'dollar',
        'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle',
        'silver eagle', 'gold eagle', 'sacagawea', 'susan b. anthony'
      };

      allowedIds = <String>{};
      for (final row in visible) {
        if (hasMorgan && !_morganCoinIdsFilter!.contains(row.id)) continue;
        if (hasRelated && !_relatedFilterIds!.contains(row.id)) continue;
        if (hasOrigin) {
          final m = row.data;
          final countryClean = _rowField(m, 'country', 'Country').toLowerCase().trim();
          final denomClean = _rowField(m, 'denomination', 'Denomination').toLowerCase().trim();
          final isUSCountry = usAllowList.contains(countryClean);
          final isUSDenom = usDenoms.contains(denomClean) ||
              denomClean.contains('quarter') ||
              denomClean.contains('dime') ||
              denomClean.contains('cent');

          bool isForeign;
          if (m['is_foreign'] == false) {
            isForeign = false;
          } else if (isUSCountry) {
            isForeign = false;
          } else if ((countryClean.isEmpty || countryClean == 'none') && isUSDenom) {
            isForeign = false;
          } else {
            isForeign = (m['is_foreign'] as bool?) ?? false;
          }

          if (_coinOriginFilter == 'World' && !isForeign) continue;
          if (_coinOriginFilter == 'U.S.' && isForeign) continue;
        }
        allowedIds.add(row.id);
      }
      if (allowedIds.isEmpty) return const <RankedRowResult>[];
    }

    return index.filterAndRank(
      query: _searchQuery,
      selectedMintMark: _selectedMintMark,
      selectedDenomination: _selectedDenomination,
      allowedIds: allowedIds,
    );
  }

  int _compareRowsByUserSort(CollectionRow a, CollectionRow b) {
    if (_sortColumnIndex < 0) {
      final aTs = a.data['Added'] ?? a.data['timestamp'] ?? a.data['created_at'];
      final bTs = b.data['Added'] ?? b.data['timestamp'] ?? b.data['created_at'];

      final aHas = aTs is Timestamp;
      final bHas = bTs is Timestamp;

      if (aHas && bHas) {
        return _sortAscending ? aTs.compareTo(bTs) : bTs.compareTo(aTs);
      }
      if (aHas && !bHas) return _sortAscending ? 1 : -1;
      if (!aHas && bHas) return _sortAscending ? -1 : 1;
      return _sortAscending ? a.id.compareTo(b.id) : b.id.compareTo(a.id);
    }

    final field = _columns[_sortColumnIndex].field;
    final ak = _sortKey(field, a.data);
    final bk = _sortKey(field, b.data);
    final int cmp;
    if (ak is double && bk is double) {
      cmp = ak.compareTo(bk);
    } else {
      cmp = ak.toString().compareTo(bk.toString());
    }
    return _sortAscending ? cmp : -cmp;
  }

  /// Sort RankedRowResults:
  /// - Empty search: pure user column sort.
  /// - Active search: match tier ASC (exact cert first -> cert prefix/item ->
  ///   general match), with same-NGC-submission line order on default sort
  ///   and user column sort as tie-breaker inside each tier.
  List<RankedRowResult> _sortedRankedRows(List<RankedRowResult> raw) {
    final copy = List<RankedRowResult>.from(raw);
    final hasSearch = _searchQuery.trim().isNotEmpty;

    copy.sort((a, b) {
      if (hasSearch) {
        final tierCmp = a.tier.index.compareTo(b.tier.index);
        if (tierCmp != 0) return tierCmp;
        if (_sortColumnIndex < 0 &&
            a.tier == SearchMatchTier.certPrefixOrExactItem &&
            a.ngcSubmissionPrefix != null &&
            a.ngcSubmissionPrefix == b.ngcSubmissionPrefix &&
            a.ngcSubmissionLine != null &&
            b.ngcSubmissionLine != null) {
          final lineCmp = a.ngcSubmissionLine!.compareTo(b.ngcSubmissionLine!);
          if (lineCmp != 0) return lineCmp;
        }
      }
      return _compareRowsByUserSort(a.row, b.row);
    });
    return copy;
  }

  List<QueryDocumentSnapshot> _filtered(
    List<QueryDocumentSnapshot> docs, {
    bool hideSetMembers = true,
  }) {
    // Option A: individual set-member coins are hidden from the default grid.
    // Only the parent SET card is shown. When actively searching, ALL coins
    // (including set members) are revealed so Morgan/AI never misses them.
    // The Coins-only header total passes hideSetMembers: false so its dollar
    // matches the All-tab Coins tile, which prices set members too.
    final List<QueryDocumentSnapshot> visible = docs.where((doc) {
      final m = (doc.data() as Map<String, dynamic>?) ?? {};
      if (m.isEmpty) return false;
      final tStatus = m['transferStatus']?.toString() ?? '';
      if (tStatus == 'transferred') return false;
      final itemType = m['item_type']?.toString().toLowerCase().trim() ?? '';
      final isSupply = m['is_supply'] == true || itemType == 'supply';
      if (isSupply) return false;
      if (_hasActiveFilters || !hideSetMembers) return true;
      final parentSetId = m['parent_set_id']?.toString() ?? '';
      return parentSetId.isEmpty;
    }).toList();

    const usAllowList = {
      'united states', 'usa', 'us', 'united states of america', 'u.s.', 'u.s.a.',
      'united states mint', 'puerto rico', 'guam', 'u.s. virgin islands', 'usvi',
      'american samoa', 'northern mariana islands', 'confederate states', 'csa', 'us philippines'
    };

    const usDenoms = {
      'quarter dollar', 'quarter', 'dime', 'one cent', 'cent', 'penny', 
      'lincoln cent', 'jefferson nickel', 'half dollar', 'dollar', 
      'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle', 
      'silver eagle', 'gold eagle', 'sacagawea', 'susan b. anthony'
    };

    final originFiltered = visible.where((doc) {
      if (_coinOriginFilter == 'All') return true;
      final m = (doc.data() as Map<String, dynamic>?) ?? {};
      final countryClean = (m['country'] ?? m['Country'] ?? '').toString().toLowerCase().trim();
      final denomClean = (m['denomination'] ?? m['Denomination'] ?? '').toString().toLowerCase().trim();
      final isUSCountry = usAllowList.contains(countryClean);
      final isUSDenom = usDenoms.contains(denomClean) || denomClean.contains('quarter') || denomClean.contains('dime') || denomClean.contains('cent');
      
      bool isForeign;
      if (m['is_foreign'] == false) {
        isForeign = false;
      } else if (isUSCountry) {
        isForeign = false;
      } else if ((countryClean.isEmpty || countryClean == 'none') && isUSDenom) {
        isForeign = false;
      } else {
        isForeign = (m['is_foreign'] as bool?) ?? false;  // FIXED: missing is_foreign defaults to US, not foreign
      }

      if (_coinOriginFilter == 'World') return isForeign;
      if (_coinOriginFilter == 'U.S.') return !isForeign;
      return true;
    }).toList();

    final hasMorganFilter =
        _morganCoinIdsFilter != null && _morganCoinIdsFilter!.isNotEmpty;
    final hasRelatedFilter =
        _relatedFilterIds != null && _relatedFilterIds!.isNotEmpty;
    if (!hasMorganFilter &&
        !hasRelatedFilter &&
        _selectedMintMark == null &&
        _selectedDenomination == null &&
        _searchQuery.trim().isEmpty) {
      return originFiltered;
    }
    return originFiltered.where((doc) {
      if (hasMorganFilter && !_morganCoinIdsFilter!.contains(doc.id)) {
        return false;
      }
      if (hasRelatedFilter && !_relatedFilterIds!.contains(doc.id)) {
        return false;
      }
      final m = (doc.data() as Map<String, dynamic>?) ?? {};
      if (!CollectionSearchFilter.matchesMintMark(m, _selectedMintMark)) {
        return false;
      }
      if (!CollectionSearchFilter.matchesDenomination(m, _selectedDenomination)) {
        return false;
      }
      return CollectionSearchFilter.matchesSearchQuery(m, _searchQuery);
    }).toList();
  }

  // --- Returns columns that have ≥1 non-empty value in current docs ---------
  // When _showOnlyPopulated is false, returns all columns unchanged.
  List<_ColDef> _visibleColumns(List<QueryDocumentSnapshot> docs) {
    if (!_showOnlyPopulated) return _columns;
    return _columns.where((col) {
      return docs.any((doc) {
        final m = (doc.data() as Map<String, dynamic>?) ?? {};
        final v = m[col.field]?.toString().trim() ?? '';
        return v.isNotEmpty && v != 'null' && v != 'N/A' && v != '\$0.00';
      });
    }).toList();
  }

  String _yearMint(Map m) {
    final map = m is Map<String, dynamic> ? m : Map<String, dynamic>.from(m);
    final y = (map['year'] ?? map[_F.year] ?? '').toString().replaceAll(RegExp(r'\.0$'), '').trim();
    final displayMint = MintHelpers.formatMintMarkForDisplay(
      MintHelpers.readMintFacility(map),
      MintHelpers.readMintMark(map),
      knownNoMintMark: map['mint_mark_verified_none'] == true,
    );
    if (displayMint.isEmpty) return y;
    if (displayMint.startsWith('NMM')) {
      return y.isNotEmpty ? '$y $displayMint' : displayMint;
    }
    return y.isNotEmpty ? '$y-$displayMint' : displayMint;
  }

  /// Converts a raw Firestore condition value to a display-friendly label.
  /// Handles tokenized strings like "Unspecified / Raw" -> "Raw", while
  /// preserving Sheldon grades like "Unspecified / MS-63" -> "MS-63".
  static String _conditionLabel(String raw) {
    if (raw.isEmpty || raw == 'null') return '';

    if (raw.contains('/')) {
      final parts = raw.split('/').map((s) => s.trim()).toList();
      final left = parts[0].toLowerCase();
      final right = parts.length > 1 ? parts[1].trim() : '';

      if (left.contains('unspecified')) {
        if (right.isEmpty ||
            right.toLowerCase() == 'raw' ||
            right.toLowerCase() == 'ungraded' ||
            right.toLowerCase() == 'unspecified') {
          return 'Raw';
        }
        return _formatConditionToken(right);
      }
      if (right.isEmpty) {
        return _formatConditionToken(parts[0]);
      }
      final formattedRight = _formatConditionToken(right);
      if (formattedRight.isNotEmpty) return formattedRight;
      return _formatConditionToken(parts[0]);
    }

    return _formatConditionToken(raw);
  }

  static String _formatConditionToken(String raw) {
    if (raw.isEmpty || raw == 'null') return '';
    final lower = raw.toLowerCase().trim();
    if (lower == 'unspecified' || lower == 'ungraded' || lower == 'raw') return 'Raw';
    if (lower.contains('proof')) return 'Proof';
    if (lower.contains('uncirculated') || lower == 'unc' || lower == 'unc.') return 'Unc.';
    if (lower.contains('circulated') || lower == 'circ' || lower == 'circ.') return 'Circ.';
    if (lower.startsWith('ms-') || lower.startsWith('ms ') || lower.startsWith('ms')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('pr-') || lower.startsWith('pr ') || lower.startsWith('pr')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('pf-') || lower.startsWith('pf ') || lower.startsWith('pf')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('au-') || lower.startsWith('au ') || lower.startsWith('au')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('vf-') || lower.startsWith('vf ') || lower.startsWith('vf')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('xf-') || lower.startsWith('xf ') || lower.startsWith('xf')) return raw.toUpperCase().replaceAll(' ', '-');
    if (lower.startsWith('ef-') || lower.startsWith('ef ') || lower.startsWith('ef')) return raw.toUpperCase().replaceAll(' ', '-');

    // Numeric Sheldon scale codes
    final n = int.tryParse(raw);
    if (n == null) return raw; // unknown string -- return as-is
    if (n == 1)   return 'P-1';
    if (n == 2)   return 'FR-2';
    if (n == 3)   return 'AG-3';
    if (n == 6)   return 'G-6';
    if (n == 8)   return 'G-8';
    if (n == 10)  return 'VG-10';
    if (n == 12)  return 'F-12';
    if (n == 15)  return 'F-15';
    if (n == 20)  return 'VF-20';
    if (n == 25)  return 'VF-25';
    if (n == 30)  return 'VF-30';
    if (n == 35)  return 'VF-35';
    if (n == 40)  return 'EF-40';
    if (n == 45)  return 'EF-45';
    if (n == 50)  return 'AU-50';
    if (n == 55)  return 'AU-55';
    if (n == 58)  return 'AU-58';
    if (n >= 60 && n <= 70) return 'MS-$n';
    return 'Grade $n';
  }

  // --- Root build ---------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final email = widget.initialDocsForTest != null
        ? ''
        : (FirebaseAuth.instance.currentUser?.email ?? '');

    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      backgroundColor: _bg,
      body: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isNarrow ? 12 : 24,
          vertical: 10,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header & Segmented Tab Picker
            LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth > 720;
                final headerText = Text(
                  'My Collection',
                  style: TextStyle(
                    fontSize: isWide ? 28 : 22,
                    fontWeight: FontWeight.w900,
                    color: _text,
                  ),
                );
                final picker = MyCollectionSegmentedControl(
                  selectedTab: _currentTab,
                  onTabChanged: _onTabChanged,
                );

                if (isWide) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      headerText,
                      if (_currentTab == 'Coins' && _cachedCoinsDocs.isNotEmpty) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: HeaderStatsBar(
                            docs: _sorted(_filtered(_cachedCoinsDocs, hideSetMembers: false))
                                .where((d) => CollectionStatsService.isOwnedCoinOrSetDoc(
                                      (d.data() as Map<String, dynamic>?) ?? {},
                                    ))
                                .toList(),
                            totalCoinsCount: CollectionStatsService.computeUnifiedCounts(
                              coinsDocs: _cachedCoinsDocs
                                  .map((d) => (d.data() as Map<String, dynamic>?) ?? {})
                                  .toList(),
                              currencyDocs: const [],
                              worldDocsCount: 0,
                            ).ownedCoinLots,
                            spotPrices: _spotPrices,
                            valuation: _valuation,
                            onRunValuation: _handleRequestBatchValuation,
                            isFiltered: _hasActiveFilters,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      picker,
                    ],
                  );
                } else {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      headerText,
                      const SizedBox(height: 8),
                      picker,
                      if (_currentTab == 'Coins' && _cachedCoinsDocs.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        HeaderStatsBar(
                          docs: _sorted(_filtered(_cachedCoinsDocs, hideSetMembers: false))
                              .where((d) => CollectionStatsService.isOwnedCoinOrSetDoc(
                                    (d.data() as Map<String, dynamic>?) ?? {},
                                  ))
                              .toList(),
                          totalCoinsCount: CollectionStatsService.computeUnifiedCounts(
                            coinsDocs: _cachedCoinsDocs
                                .map((d) => (d.data() as Map<String, dynamic>?) ?? {})
                                .toList(),
                            currencyDocs: const [],
                            worldDocsCount: 0,
                          ).ownedCoinLots,
                          spotPrices: _spotPrices,
                          valuation: _valuation,
                          onRunValuation: _handleRequestBatchValuation,
                          isFiltered: _hasActiveFilters,
                        ),
                      ],
                    ],
                  );
                }
              },
            ),
            const SizedBox(height: 6),
            _buildBatchValuationBanner(),

            // Each tab scrolls inside a bounded height. Currency must not sit
            // in an outer scroll view, because its list uses Expanded.
            Expanded(child: _buildTabContent(email)),
          ],
        ),
      ),
    );
  }

  Widget _buildTabContent(String email) {
    switch (_currentTab) {
      case kCollectionTabCoins:
        if (_isLoadingCoins && _cachedCoinsDocs.isEmpty && _coinsError == null) {
          return Center(child: CircularProgressIndicator(color: _accent));
        }
        if (_coinsError != null && _cachedCoinsDocs.isEmpty) {
          return _buildErrorState(onRetry: _subscribeCoinsStream);
        }
        _ensureSnapshotCache();
        final sortedRanked = _sortedRankedRows(_filteredAndRankedRows());
        final rows = sortedRanked.map((r) => r.row).toList();
        final hasExactCertMatch = _searchQuery.trim().isNotEmpty &&
            sortedRanked.any((r) => r.tier == SearchMatchTier.exactCert);

        if (_selectedCoinId == null && rows.isNotEmpty) {
          // For initial selection, pick the first real doc
          final firstReal = rows.where((r) => !r.isVirtualChild).firstOrNull;
          _selectedCoinId = firstReal?.id ?? rows.first.id;
        }
        // Ensure selected coin is in the filtered list
        if (rows.isNotEmpty) {
          final hasSelected = rows.any((r) => r.id == _selectedCoinId);
          if (!hasSelected) {
            final firstReal = rows.where((r) => !r.isVirtualChild).firstOrNull;
            _selectedCoinId = firstReal?.id ?? rows.first.id;
          }
        }

        return FutureBuilder<bool>(
          future: ValuationModeService.isAdvancedMode(),
          builder: (context, modeSnap) {
            final advanced = modeSnap.data ?? false;
            return SingleChildScrollView(
              child: _buildCoinsTab(
                rows,
                _cachedVisibleRows ?? const [],
                advanced: advanced,
                hasExactCertMatch: hasExactCertMatch,
              ),
            );
          },
        );
      case kCollectionTabCurrency:
        return const CurrencyCollectionScreen(showAppBar: false);
      case kCollectionTabOther:
      case 'World & Specialty':
        return _buildWorldItemsTab();
      case kCollectionTabAll:
      default:
        return SingleChildScrollView(child: _buildUnifiedDashboard(email));
    }
  }

  bool _isRowEligibleForBox(CollectionRow row) {
    if (row.isVirtualChild || row.snapshot == null) return false;
    final m = row.data;
    final tStatus =
        (m['transferStatus'] ?? '').toString().toLowerCase().trim();
    if (isSoldItem(m) || isVoidedItem(m) || tStatus == 'pending') {
      return false;
    }
    return true;
  }

  Future<void> _handleBulkAddSelectedToBox(List<CollectionRow> visibleRows) async {
    if (GuestSeedService.isBrowseDemoMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Adding items to boxes is disabled in Browse Demo Mode.'),
        ),
      );
      return;
    }

    final selectedRecords = <InventoryItemRecord>[];
    final byId = <String, CollectionRow>{
      for (final r in visibleRows) r.id: r,
    };
    for (final id in _selectedCoinIdsForBox) {
      final row = byId[id];
      if (row != null && _isRowEligibleForBox(row)) {
        selectedRecords.add(
          InventoryItemRecord.fromMap(
            collection: 'coins',
            id: row.id,
            data: row.data,
          ),
        );
      }
    }
    if (selectedRecords.isEmpty) return;

    final target = await PickBoxToAddDialog.show(
      context,
      itemCount: selectedRecords.length,
    );
    if (target == null || !mounted) return;

    final invSvc = PhysicalInventoryService();
    try {
      final res = await invSvc.bulkAddItemsToContainer(
        items: selectedRecords,
        container: target,
      );
      if (!mounted) return;
      setState(() {
        _selectedCoinIdsForBox.clear();
        _boxSelectMode = false;
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 10),
            content: Text(
              'Added ${res.updatedCount} items to ${target.code} (${target.name}).',
              style: const TextStyle(fontSize: 16),
            ),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                await invSvc.undoBulkAddToContainer(res.undoSnapshots);
              },
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add items to box: $e')),
      );
    }
  }

  Widget _buildFilterDropdown<T>({
    required Key dropdownKey,
    required T? value,
    required String allLabel,
    required List<T> options,
    required String Function(T) optionLabel,
    required ValueChanged<T?> onChanged,
    required double width,
  }) {
    return Container(
      width: width,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(
          color: value != null ? _accent : _border,
          width: value != null ? 1.5 : 1.0,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T?>(
          key: dropdownKey,
          value: value,
          isExpanded: true,
          icon: Icon(Icons.keyboard_arrow_down, size: 18, color: _text),
          dropdownColor: _surface,
          items: [
            DropdownMenuItem<T?>(
              value: null,
              child: Text(
                allLabel,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _subtext, fontSize: 13),
              ),
            ),
            ...options.map(
              (opt) => DropdownMenuItem<T?>(
                value: opt,
                child: Text(
                  optionLabel(opt),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _text, fontSize: 13),
                ),
              ),
            ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildCoinsTab(
    List<CollectionRow> rows,
    List<CollectionRow> visibleCoinsRows, {
    bool advanced = false,
    bool hasExactCertMatch = false,
  }) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isWideViewport = mediaSize.width >= 900;
    final chromeReserve = isWideViewport ? 248.0 : 372.0;
    final double gridHeight = math.max(
      isWideViewport ? 540.0 : 420.0,
      mediaSize.height - chromeReserve,
    );

    final index = _searchIndex!;
    final mintOptions = index.availableMintMarks(
      activeSelection: _selectedMintMark,
    );
    final denomOptions = index.availableDenominations(
      activeSelection: _selectedDenomination,
    );
    final effectiveMint =
        (_selectedMintMark != null && mintOptions.contains(_selectedMintMark))
            ? _selectedMintMark
            : null;
    final effectiveDenom = (_selectedDenomination != null &&
            denomOptions.contains(_selectedDenomination))
        ? _selectedDenomination
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFiltersRow(_cachedCoinsDocs),
        const SizedBox(height: 6),

        // Mint Mark, Denomination, match count, and Clear Filters bar
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildFilterDropdown<String>(
                dropdownKey: const Key('collection_mint_mark_filter'),
                value: effectiveMint,
                allLabel: 'All Mints',
                options: mintOptions,
                optionLabel: CollectionSearchFilter.formatMintMarkOptionLabel,
                onChanged: (v) => setState(() => _selectedMintMark = v),
                width: 175,
              ),
              _buildFilterDropdown<String>(
                dropdownKey: const Key('collection_denomination_filter'),
                value: effectiveDenom,
                allLabel: 'All Denominations',
                options: denomOptions,
                optionLabel: (v) => v,
                onChanged: (v) => setState(() => _selectedDenomination = v),
                width: 185,
              ),
              Container(
                key: const Key('collection_match_count'),
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: _hasActiveFilters ? _accent.withAlpha(22) : _surface,
                  border: Border.all(
                    color: _hasActiveFilters ? _accent : _border,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Center(
                  widthFactor: 1.0,
                  child: Text(
                    _hasActiveFilters
                        ? 'Showing ${rows.length} of ${visibleCoinsRows.length}'
                        : '${rows.length} ${rows.length == 1 ? 'coin' : 'coins'}',
                    style: TextStyle(
                      color: _hasActiveFilters ? _accent : _subtext,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (hasExactCertMatch)
                Container(
                  key: const Key('collection_exact_cert_rank_chip'),
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    border: Border.all(color: const Color(0xFF1D4F91)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_outlined,
                          size: 16, color: Color(0xFF1D4F91)),
                      SizedBox(width: 6),
                      Text(
                        'Exact cert match first',
                        style: TextStyle(
                          color: Color(0xFF1D4F91),
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              if (_relatedFilterIds != null && _relatedFilterIds!.isNotEmpty)
                InputChip(
                  key: const Key('collection_related_filter_chip'),
                  avatar: const Icon(Icons.hub_outlined,
                      size: 16, color: Color(0xFF1D4F91)),
                  label: Text(
                    'Related: ${_relatedFilterLabel ?? 'Group'}',
                    style: const TextStyle(
                      color: Color(0xFF1D4F91),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  backgroundColor: const Color(0xFFEFF6FF),
                  side: const BorderSide(color: Color(0xFF1D4F91)),
                  deleteIconColor: const Color(0xFF1D4F91),
                  onDeleted: () => setState(() {
                    _relatedFilterIds = null;
                    _relatedFilterLabel = null;
                  }),
                ),
              if (_hasActiveFilters)
                SizedBox(
                  height: 44,
                  child: TextButton.icon(
                    key: const Key('collection_clear_filters_button'),
                    onPressed: _clearAllFilters,
                    icon: Icon(Icons.filter_alt_off, size: 16, color: _accent),
                    label: Text(
                      'Clear Filters',
                      style: TextStyle(
                        color: _accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                        side: BorderSide(color: _accent.withAlpha(120)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // Toolbar: origin sub-filter + view toggle + column visibility toggle + AI Report button
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              // Origin Sub-Filter Chips (All | U.S. | World)
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _toggleSegment(
                      label: 'All Coins',
                      icon: Icons.public,
                      active: _coinOriginFilter == 'All',
                      onTap: () => setState(() => _coinOriginFilter = 'All'),
                      isLeft: true,
                    ),
                    _toggleSegment(
                      label: 'U.S.',
                      icon: Icons.flag_outlined,
                      active: _coinOriginFilter == 'U.S.',
                      onTap: () => setState(() => _coinOriginFilter = 'U.S.'),
                      isLeft: false,
                    ),
                    _toggleSegment(
                      label: 'World',
                      icon: Icons.language,
                      active: _coinOriginFilter == 'World',
                      onTap: () => setState(() => _coinOriginFilter = 'World'),
                      isLeft: false,
                    ),
                  ],
                ),
              ),

              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  // Card / Table View Toggle
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _toggleSegment(
                          label: 'Table',
                          icon: Icons.table_chart_outlined,
                          active: !_isCardView,
                          onTap: () => setState(() => _isCardView = false),
                          isLeft: true,
                        ),
                        _toggleSegment(
                          label: 'Cards',
                          icon: Icons.grid_view_outlined,
                          active: _isCardView,
                          onTap: () => setState(() => _isCardView = true),
                          isLeft: false,
                        ),
                      ],
                    ),
                  ),
                  // Column visibility toggle (only relevant when table is visible)
                  if (!_isCardView) ...[
                    _columnToggleButton(),
                    _buildPanButtonsToolbar(),
                  ],
                  OutlinedButton.icon(
                    onPressed: GuestSeedService.isBrowseDemoMode
                        ? null
                        : () => setState(() {
                              _boxSelectMode = !_boxSelectMode;
                              if (!_boxSelectMode) {
                                _selectedCoinIdsForBox.clear();
                              }
                            }),
                    icon: Icon(
                      _boxSelectMode
                          ? Icons.check_box
                          : Icons.check_box_outlined,
                      size: 18,
                    ),
                    label: Text(_boxSelectMode ? 'Done Selecting' : 'Select for Box'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 56),
                      backgroundColor: _boxSelectMode
                          ? const Color(0xFF1B365D)
                          : Colors.white,
                      foregroundColor: _boxSelectMode
                          ? Colors.white
                          : const Color(0xFF1B365D),
                      side: const BorderSide(color: Color(0xFF1B365D)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: GuestSeedService.isBrowseDemoMode
                        ? null
                        : () => _openCustomPrintSheet(context),
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const Text('Print Custom List'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 56),
                      foregroundColor: const Color(0xFF1B365D),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _showGenerateReportModal(),
                    icon: const Icon(Icons.auto_awesome, size: 15),
                    label: const Text('Generate AI Report Now'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF63366),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_boxSelectMode) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF1B365D)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${_selectedCoinIdsForBox.length} selected for box',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    textStyle: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      for (final r in rows) {
                        if (_isRowEligibleForBox(r)) {
                          _selectedCoinIdsForBox.add(r.id);
                        }
                      }
                    });
                  },
                  child: Text(
                    'Select All Shown (${rows.where(_isRowEligibleForBox).length})',
                  ),
                ),
                if (_selectedCoinIdsForBox.isNotEmpty)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 56),
                      textStyle: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: () => setState(_selectedCoinIdsForBox.clear),
                    child: const Text('Clear'),
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    backgroundColor: const Color(0xFF15803D),
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: _selectedCoinIdsForBox.isEmpty
                      ? null
                      : () => _handleBulkAddSelectedToBox(rows),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: Text('Add to Box (${_selectedCoinIdsForBox.length})'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),

        // Data view -- three distinct states
        if (_cachedCoinsDocs.isEmpty)
          _buildCollectionEmptyState()
        else if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'No coins match your filter.',
                    style: TextStyle(color: _subtext),
                  ),
                  if (_hasActiveFilters) ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      key: const Key('collection_empty_clear_filters_button'),
                      onPressed: _clearAllFilters,
                      icon: Icon(Icons.filter_alt_off, size: 16, color: _accent),
                      label: Text(
                        'Clear Filters',
                        style: TextStyle(
                          color: _accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          SizedBox(
            height: gridHeight,
            child: _isCardView
                ? _buildCardGrid(rows, advanced: advanced)
                : Builder(
                    builder: (context) {
                      try {
                        return _buildDataTable(rows, advanced: advanced);
                      } catch (e, stack) {
                        debugPrint('Collection table build error: $e\n$stack');
                        return _buildCardGrid(rows, advanced: advanced);
                      }
                    },
                  ),
          ),
      ],
    );
  }

  Widget _buildUnifiedDashboard(String email) {
    final isUnauthOrDemo = GuestSeedService.isBrowseDemoMode ||
        email.isEmpty ||
        AuthService.statsDocPath.contains('unknown');

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: isUnauthOrDemo
          ? const Stream.empty()
          : FirebaseFirestore.instance.doc(AuthService.statsDocPath).snapshots(),
      builder: (context, statsSnap) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _coinsStream,
          initialData: _cachedCoinsDocs.isNotEmpty
              ? DemoQuerySnapshot(_cachedCoinsDocs)
              : (GuestSeedService.isBrowseDemoMode ? GuestSeedService.cachedDemoSnapshot : null),
          builder: (context, coinsSnap) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: (!isUnauthOrDemo && email.isNotEmpty)
                  ? FirebaseFirestore.instance.collection(AuthService.currencyPath).snapshots()
                  : const Stream.empty(),
              builder: (context, currencySnap) {
                return StreamBuilder<List<WorldItem>>(
                  stream: (email.isEmpty && !GuestSeedService.isBrowseDemoMode)
                      ? const Stream.empty()
                      : WorldItemService.worldItemsStream(),
                  initialData: GuestSeedService.isBrowseDemoMode
                      ? WorldItemService.cachedDemoWorldItems
                      : null,
                  builder: (context, worldSnap) {
                    return FutureBuilder<bool>(
                      future: ValuationModeService.isAdvancedMode(),
                      builder: (context, modeSnap) {
                        // ignore: unused_local_variable (NET-372: bid/advanced mode removed)
                        final advanced = modeSnap.data ?? false;
                        // Use _cachedCoinsDocs (same data source as Coins tab)
                        // falling back to coinsSnap which resolves stream data
                        final usingTestDocs = widget.initialDocsForTest != null;
                        final coinsDocs = _cachedCoinsDocs.isNotEmpty ? _cachedCoinsDocs : (coinsSnap.data?.docs ?? []);
                        final currencyDocs = currencySnap.data?.docs ?? [];
                        final worldDocs = worldSnap.data ?? [];
                        final countsReady = collectionCountsReady(
                          authResolved: usingTestDocs ||
                              GuestSeedService.isBrowseDemoMode ||
                              (email.isNotEmpty && !AuthService.coinsPath.contains('/unknown/')),
                          coinsReady: usingTestDocs ||
                              _cachedCoinsDocs.isNotEmpty ||
                              coinsSnap.hasData ||
                              coinsSnap.connectionState == ConnectionState.done,
                          currencyReady: collectionStreamReady(
                            subscribed: !isUnauthOrDemo && email.isNotEmpty,
                            hasData: currencySnap.hasData,
                            finished: currencySnap.connectionState == ConnectionState.done,
                          ),
                          worldReady: collectionStreamReady(
                            subscribed: email.isNotEmpty || GuestSeedService.isBrowseDemoMode,
                            hasData: worldSnap.hasData,
                            finished: worldSnap.connectionState == ConnectionState.done,
                          ),
                        );
                        if (!countsReady || widget.holdCountsForTest) {
                          return const _CollectionLoadingSkeleton();
                        }

                        final portfolioTotals = CollectionStatsService.computeTotals(
                          coinsDocs: coinsDocs.map((d) => d.data()).toList(),
                          currencyDocs: currencyDocs.map((d) => d.data()).toList(),
                          worldItems: worldDocs.map((item) => item.toFirestore()).toList(),
                        );

                        final coinsCount = portfolioTotals.coins.itemCount;
                        final currencyCount = portfolioTotals.currency.itemCount;
                        final otherItemsCount = portfolioTotals.other.itemCount;
                        final grandTotalValue = portfolioTotals.portfolioValue;

                        // Recent additions use the same owned set as the tiles.
                        // Sold, supply, and transferred records are the extras the
                        // old "N of …" count kept and the tiles already left out.
                        DateTime? readAdded(Map<String, dynamic> data) {
                          final addedTs = data['Added'] ?? data['timestamp'] ?? data['created_at'];
                          if (addedTs is Timestamp) return addedTs.toDate();
                          if (addedTs is String) return DateTime.tryParse(addedTs);
                          return null;
                        }

                        final coinItems = <UnifiedCollectionItem>[];
                        for (final doc in coinsDocs) {
                          final data = doc.data();
                          if (CollectionStatsService.isExcludedFromOwnedTotals(data)) continue;
                          final price = CollectionStatsService.ownedItemPrice(data);
                          coinItems.add(UnifiedCollectionItem(
                            title: TextSanitizer.fixMojibake(collectionCardDisplayTitle(data)),
                            category: 'Coin',
                            emoji: '🪙',
                            country: data['Country']?.toString() ?? 'US',
                            dateAdded: readAdded(data),
                            value: price.amount,
                            valueIsAiEstimate: price.usedAiEstimate,
                            rawData: {'id': doc.id, ...data},
                          ));
                        }

                        final currencyItems = <UnifiedCollectionItem>[];
                        for (final doc in currencyDocs) {
                          final data = doc.data();
                          if (CollectionStatsService.isExcludedFromOwnedTotals(data)) continue;
                          final price = CollectionStatsService.ownedItemPrice(data);
                          currencyItems.add(UnifiedCollectionItem(
                            title: currencyDisplayTitle(data),
                            category: 'Currency',
                            emoji: '💵',
                            country: data['Country']?.toString() ?? 'US',
                            dateAdded: readAdded(data),
                            value: price.amount,
                            valueIsAiEstimate: price.usedAiEstimate,
                            rawData: {'id': doc.id, '_storage': 'currency', ...data},
                          ));
                        }

                        final worldItemsList = <UnifiedCollectionItem>[];
                        for (final item in worldDocs) {
                          final data = item.toFirestore();
                          if (CollectionStatsService.isExcludedFromOwnedTotals(data)) continue;
                          final price = CollectionStatsService.ownedItemPrice(data);
                          worldItemsList.add(UnifiedCollectionItem(
                            title: item.name.isNotEmpty ? item.name : 'World Item',
                            category: 'World & Specialty',
                            emoji: item.itemCategory.emoji,
                            country: item.country,
                            dateAdded: item.createdAt,
                            value: price.amount,
                            valueIsAiEstimate: price.usedAiEstimate,
                            worldItem: item,
                          ));
                        }

                        // Combine and sort by date added, newest first
                        final combinedItems = [...coinItems, ...currencyItems, ...worldItemsList];
                        combinedItems.sort((a, b) {
                          if (a.dateAdded == null && b.dateAdded == null) return 0;
                          if (a.dateAdded == null) return 1;
                          if (b.dateAdded == null) return -1;
                          return b.dateAdded!.compareTo(a.dateAdded!);
                        });

                        // Take top 10
                        final recentAdditions = combinedItems.take(10).toList();
                        final allTabCurrencyFmt =
                            intl.NumberFormat.currency(symbol: r'$', decimalDigits: 2);
                        // Tile subtitles name one bucket. "Coins only" is the coins
                        // subtotal, never the grand total that also holds notes and medals.
                        String bucketLine(TabPortfolioTotals tab) {
                          final money = allTabCurrencyFmt.format(tab.portfolioValue);
                          if (tab.retailValue <= 0 && tab.aiEstimateValue > 0) {
                            return '${tab.label} · AI estimate $money';
                          }
                          return '${tab.label} · $money';
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Portfolio Stats Grid
                            GridView(
                              shrinkWrap: true,
                              physics: NeverScrollableScrollPhysics(),
                              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 280,
                                crossAxisSpacing: 16,
                                mainAxisSpacing: 16,
                                // Fixed height avoids yellow/black overflow
                                // stripes when 2-col cells get short via aspect ratio.
                                mainAxisExtent: 132,
                              ),
                              children: [
                                _buildDashboardCard(
                                  'Total Inventory Value',
                                  'ESTIMATED PORTFOLIO VALUE',
                                  allTabCurrencyFmt.format(grandTotalValue),
                                  'Coins, banknotes, and other items',
                                  Icons.account_balance_wallet_rounded,
                                  _accent,
                                ),
                                _buildDashboardCard(
                                  'Coins',
                                  'COIN COLLECTION',
                                  '$coinsCount ${coinsCount == 1 ? 'Item' : 'Items'}',
                                  bucketLine(portfolioTotals.coins),
                                  Icons.monetization_on_rounded,
                                  Colors.amber,
                                  tabId: kCollectionTabCoins,
                                  cardKey: const Key('dashboard_card_coins'),
                                ),
                                _buildDashboardCard(
                                  'Currency',
                                  'PAPER BANKNOTES',
                                  '$currencyCount ${currencyCount == 1 ? 'Item' : 'Items'}',
                                  bucketLine(portfolioTotals.currency),
                                  Icons.money_rounded,
                                  Colors.green,
                                  tabId: kCollectionTabCurrency,
                                  cardKey: const Key('dashboard_card_currency'),
                                ),
                                _buildDashboardCard(
                                  'Non-Legal Tender',
                                  'OTHER ITEMS',
                                  '$otherItemsCount ${otherItemsCount == 1 ? 'Item' : 'Items'}',
                                  bucketLine(portfolioTotals.other),
                                  Icons.language_rounded,
                                  Colors.teal,
                                  tabId: kCollectionTabOther,
                                  cardKey: const Key('dashboard_card_other'),
                                ),
                                _buildCompletionCard(),
                              ],
                            ),
                        SizedBox(height: 32),

                        // ITEM 7: Estate $0.00 warning — shown when coins exist
                        // but no valuation has run yet (all values are zero).
                        // Guides users to Batch Valuation so estate report is meaningful.
                        if (coinsCount > 0 && grandTotalValue == 0.0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.orange.withAlpha(20),
                                border: Border.all(
                                    color: Colors.orange.withAlpha(160)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.warning_amber_rounded,
                                      color: Colors.orange, size: 18),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Your collection shows \$0.00 — '
                                      'run Batch Valuation to price your coins.',
                                      style: TextStyle(
                                        color: Colors.orange.shade800,
                                        fontSize: 13,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // Recent Additions Title
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Recent additions (${recentAdditions.length} of ${combinedItems.length})',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: _text,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _onTabChanged(kCollectionTabCoins),
                              child: const Text('View all coins'),
                            ),
                          ],
                        ),
                        SizedBox(height: 12),

                        // Combined Feed List
                        if (recentAdditions.isEmpty)
                          Card(
                            color: _surface,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: _border),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(child: Text('No items in your collection yet.')),
                            ),
                          )
                        else
                          ListView.builder(
                            shrinkWrap: true,
                            physics: NeverScrollableScrollPhysics(),
                            itemCount: recentAdditions.length,
                            itemBuilder: (context, index) {
                              final item = recentAdditions[index];
                              final isCurrency  = item.category == 'Currency';
                              final isWorldItem = item.category == 'World & Specialty';
                              final coinData = item.rawData;
                              final isCoin = !isCurrency && !isWorldItem && coinData != null;
                              final isTappable  = isCurrency || isWorldItem || isCoin;

                              return Card(
                                color: _surface,
                                margin: EdgeInsets.symmetric(vertical: 4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(color: _border),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: Key('recent_addition_${coinData?['id'] ?? item.title}'),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: isTappable
                                      ? () {
                                          if (isCurrency) {
                                            _openCurrencyDetail(context, item);
                                          } else if (isWorldItem) {
                                            _openWorldItemDetail(context, item);
                                          } else if (coinData != null) {
                                            final coinId = coinData['id']?.toString() ?? '';
                                            final snap = _cachedCoinsDocs.where((d) => d.id == coinId).firstOrNull;
                                            _openCoinDetails(
                                              coinId: coinId,
                                              data: coinData,
                                              snapshot: snap,
                                              docs: const [],
                                            );
                                          }
                                        }
                                      : null,
                                  child: ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: _bg,
                                      child: Text(item.emoji, style: TextStyle(fontSize: 18)),
                                    ),
                                    title: Text(item.title, style: TextStyle(color: _text, fontWeight: FontWeight.w600)),
                                    subtitle: Text('${item.category} · ${item.country}', style: TextStyle(color: _subtext)),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Builder(builder: (context) {
                                          final recentMap = item.rawData ??
                                              <String, dynamic>{
                                                if (item.valueIsAiEstimate)
                                                  'ai_estimated_value': item.value,
                                                if (!item.valueIsAiEstimate && item.value > 0)
                                                  'cpgRetail': item.value,
                                              };
                                          final recentLabel = CollectionValuationLabel.fromMap(recentMap);
                                          return Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                recentLabel.amountText,
                                                style: TextStyle(
                                                  color: recentLabel.amountText == '—'
                                                      ? const Color(0xFFD97706)
                                                      : Colors.green,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              if (recentLabel.isAiEstimate) ...[
                                                const SizedBox(width: 4),
                                                const Text(
                                                  'AI estimate',
                                                  style: TextStyle(
                                                    color: Color(0xFFD97706),
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 11,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          );
                                        }),
                                        if (isTappable) ...[
                                          SizedBox(width: 4),
                                          Icon(Icons.chevron_right_rounded, color: _subtext, size: 18),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  },
);
}

  Widget _buildDashboardCard(
    String title,
    String subtitle,
    String value,
    String description,
    IconData icon,
    Color color, {
    String? tabId,
    Key? cardKey,
  }) {
    final card = Card(
      color: _surface,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _border),
      ),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    subtitle,
                    style: TextStyle(color: _subtext, fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
            SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  color: _text,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            SizedBox(height: 4),
            Text(
              description,
              style: TextStyle(color: _subtext, fontSize: 10),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
    if (tabId == null) return card;
    // tabId is one of the segmented-control values: Coins, Currency, Non-Legal Tender.
    return InkWell(
      key: cardKey,
      onTap: () => _onTabChanged(tabId),
      borderRadius: BorderRadius.circular(12),
      child: card,
    );
  }

  Widget _buildCompletionCard() {
    if (_isLoadingCompletion || _completionStats.isEmpty) {
      return Card(
        color: _surface,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: _border),
        ),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
          ),
        ),
      );
    }

    final pct = _parseNumber(_completionStats['completion_percentage']);
    final owned = _parseNumber(_completionStats['owned_count']).toInt();
    final total = _parseNumber(_completionStats['total_count']).toInt();

    return Card(
      color: _surface,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _border),
      ),
      child: InkWell(
        onTap: () => _showCompletionBreakdownBottomSheet(),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle_outline, color: _green, size: 24),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'U.S. CURRENCY COMPLETION',
                      style: TextStyle(color: _subtext, fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: TextStyle(
                      color: _text,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '($owned / $total varieties)',
                      style: TextStyle(
                        color: _subtext,
                        fontSize: 10,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Collection coverage across all legal tender',
                style: TextStyle(color: _subtext, fontSize: 10),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showCompletionBreakdownBottomSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        final breakdown = _completionStats['breakdown'] as Map<String, dynamic>? ?? {};
        
        Widget buildRow(String title, String key, IconData icon, Color color) {
          final data = breakdown[key] as Map<String, dynamic>? ?? {};
          final bPct = _parseNumber(data['percentage']);
          final bOwned = _parseNumber(data['owned']).toInt();
          final bTotal = _parseNumber(data['total']).toInt();
          
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withAlpha(30),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 18),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(color: _text, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Collected $bOwned of $bTotal varieties',
                        style: TextStyle(color: _subtext, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${bPct.toStringAsFixed(1)}%',
                      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 80,
                      height: 4,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: bPct / 100,
                          backgroundColor: _border,
                          valueColor: AlwaysStoppedAnimation<Color>(color),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'U.S. Legal Tender Breakdown',
                style: TextStyle(color: _text, fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 20),
              buildRow('Coins', 'coin', Icons.circle_outlined, const Color(0xFF2DD4BF)),
              Divider(color: _border),
              buildRow('Banknotes', 'banknote', Icons.wallet_membership_outlined, const Color(0xFF3B82F6)),
              Divider(color: _border),
              buildRow('Medals', 'medal', Icons.military_tech_outlined, const Color(0xFFFFD700)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWorldItemsTab() {
    return StreamBuilder<List<WorldItem>>(
      stream: WorldItemService.worldItemsStream(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(child: CircularProgressIndicator());
        }
        final items = snapshot.data ?? [];
        final legacyOther = CollectionStatsService.visibleLegacyDocsForTab(
          'Non-Legal Tender',
          _cachedCoinsDocs.map((d) => d.data()).toList(),
        );
        if (items.isEmpty && legacyOther.isEmpty) {
          return Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.language_rounded, size: 48, color: Colors.grey),
                  SizedBox(height: 16),
                  Text(
                    'No World & Specialty items yet',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: _text),
                  ),
                  SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: () {
                      if (widget.onNavigate != null) {
                        widget.onNavigate!('Add World Item');
                      }
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: _accent),
                    child: Text('Add Your First Item', style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Other items only · ${items.length + legacyOther.length} Items Found',
                  style: TextStyle(color: _subtext, fontSize: 14),
                ),
                ElevatedButton.icon(
                  onPressed: () {
                    if (widget.onNavigate != null) {
                      widget.onNavigate!('Add World Item');
                    }
                  },
                  icon: Icon(Icons.add, size: 16, color: Colors.white),
                  label: Text('Add World Item', style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                ),
              ],
            ),
            SizedBox(height: 16),
            Expanded(
              child: ListView(
                children: [
            if (legacyOther.isNotEmpty)
              ...legacyOther.map((doc) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      collectionCardDisplayTitle(doc),
                      style: TextStyle(color: _text, fontWeight: FontWeight.w600),
                    ),
                  )),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 280,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                childAspectRatio: 0.8,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return Card(
                  color: _surface,
                  elevation: 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: _border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: _bg,
                            borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                          ),
                          child: Center(
                            child: item.imageObverse != null
                                ? SignedStorageImage(
                                    url: item.imageObverse!,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_) => Text(item.itemCategory.emoji, style: TextStyle(fontSize: 36)),
                                  )
                                : Text(item.itemCategory.emoji, style: TextStyle(fontSize: 36)),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name.isNotEmpty ? item.name : 'Unnamed Item',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _text,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              '${item.country} · ${item.era}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _subtext,
                                fontSize: 11,
                              ),
                            ),
                            SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: _accent.withAlpha(20),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    item.itemCategory.displayLabel,
                                    style: TextStyle(
                                      color: _accent,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (item.estimatedValue != null)
                                  Text(
                                    '\$${item.estimatedValue!.toStringAsFixed(2)}',
                                    style: TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  )
                                else
                                  Text(
                                    'No Value',
                                    style: TextStyle(
                                      color: _subtext,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  // ── All-view tap-navigation helpers ──────────────────────────────────────────

  /// Opens the currency/banknote detail dialog using data already cached in
  /// [item.rawData].  No Firestore re-fetch — pure cache-first.
  void _openCurrencyDetail(BuildContext context, UnifiedCollectionItem item) {
    final data = item.rawData;
    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Item detail not available — please switch to the Currency tab.')),
      );
      return;
    }

    final isDark   = Theme.of(context).brightness == Brightness.dark;
    final kBg      = isDark ? const Color(0xFF0E1117) : const Color(0xFFF1F5F9);
    final kSurface = isDark ? const Color(0xFF1A1D27) : Colors.white;
    final kBorder  = isDark ? const Color(0xFF2D3143) : const Color(0xFFE2E8F0);
    final kText    = isDark ? const Color(0xFFE8EAF0) : const Color(0xFF0F172A);
    final kSubtext = isDark ? const Color(0xFF8B92B4) : const Color(0xFF475569);

    String labelForType(String? raw) {
      switch ((raw ?? '').toLowerCase()) {
        case 'federal_reserve_note': return 'Federal Reserve Note';
        case 'silver_certificate':  return 'Silver Certificate';
        case 'gold_certificate':    return 'Gold Certificate';
        case 'legal_tender':        return 'Legal Tender';
        case 'national_bank_note':  return 'National Bank Note';
        default:                    return 'Currency';
      }
    }

    Color colorForType(String? raw) {
      switch ((raw ?? '').toLowerCase()) {
        case 'federal_reserve_note': return const Color(0xFF059669);
        case 'silver_certificate':  return const Color(0xFF3B82F6);
        case 'gold_certificate':    return const Color(0xFFFFD700);
        case 'legal_tender':        return const Color(0xFFEF4444);
        case 'national_bank_note':  return const Color(0xFF8B5CF6);
        default:                    return const Color(0xFF6366F1);
      }
    }

    String extractDenomination(Map<String, dynamic> note) {
      final denom = (note['Denomination'] ?? '').toString().trim();
      if (denom.isNotEmpty && denom != 'null') return denom;
      final desc = (note['Description'] ?? '').toString();
      final m = RegExp(r'^\$(\d+(?:\.\d+)?)').firstMatch(desc);
      return m != null ? '\$${m.group(1)}' : '?';
    }

    final typeRaw = data['currency_type']?.toString();
    showDialog(
      context: context,
      builder: (ctx) => NoteDetailDialog(
        note: data,
        kBg:      kBg,
        kSurface: kSurface,
        kBorder:  kBorder,
        kText:    kText,
        kSubtext: kSubtext,
        kAccent:  const Color(0xFF6366F1),
        kGreen:   const Color(0xFF10B981),
        typeLabel:    labelForType(typeRaw),
        typeColor:    colorForType(typeRaw),
        denomination: extractDenomination(data),
      ),
    );
  }

  /// Opens the World & Specialty detail dialog using [item.worldItem].
  /// No Firestore re-fetch — pure cache-first.
  void _openWorldItemDetail(BuildContext context, UnifiedCollectionItem item) {
    final wi = item.worldItem;
    if (wi == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Item detail not available — please switch to the World & Specialty tab.')),
      );
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => WorldItemDetailDialog(item: wi),
    );
  }

  Widget _buildErrorState({VoidCallback? onRetry}) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 48, color: _red),
            SizedBox(height: 16),
            Text(
              'Could not load your collection',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _text),
            ),
            SizedBox(height: 8),
            Text(
              'Check your internet connection and try refreshing.\nIf the problem persists, contact support at support@numista.ai',
              textAlign: TextAlign.center,
              style: TextStyle(color: _subtext, height: 1.5),
            ),
            if (onRetry != null) ...[
              SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: onRetry,
                icon: Icon(Icons.refresh, size: 16),
                label: Text('Reload Collection'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final s = val.toString().replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(s) ?? 0.0;
  }

  static double _parseAiValue(String raw) {
    if (raw.isEmpty || raw == 'Pending' || raw == 'null') return 0.0;
    final norm = raw
        .replaceAll(',', '')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2012', '-');
    final rangeMatch = RegExp(r'(\d+\.?\d*)\s*-\s*[^0-9]*(\d+\.?\d*)').firstMatch(norm);
    if (rangeMatch != null) {
      final a = double.tryParse(rangeMatch.group(1)!) ?? 0.0;
      return a > 100000 ? 0.0 : a;
    }
    final v = double.tryParse(norm.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;
    return v > 100000 ? 0.0 : v;
  }

  // --- Filters row --------------------------------------------------------
  Widget _buildFiltersRow(List<QueryDocumentSnapshot> allDocs) {
    final showDropdown = SizedBox(
      width: 118,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Show:', style: TextStyle(color: _text, fontSize: 13)),
        const SizedBox(height: 4),
        _styledDropdown<CollectionLimitMode>(
          value: _limitMode,
          items: const [CollectionLimitMode.all, CollectionLimitMode.last100, CollectionLimitMode.last50],
          label: (v) => v == CollectionLimitMode.all
              ? 'All'
              : (v == CollectionLimitMode.last100 ? 'Last 100' : 'Last 50'),
          onChanged: (v) => setState(() {
            _limitMode = v ?? CollectionLimitMode.all;
            _subscribeCoinsStream();
          }),
        ),
      ]),
    );

    final searchField = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.search, size: 15, color: _text),
        const SizedBox(width: 4),
        Text('Search', style: TextStyle(color: _text, fontSize: 13)),
      ]),
      const SizedBox(height: 4),
      SizedBox(
        height: 44,
        child: TextField(
          controller: _searchCtrl,
          focusNode: _searchFocus,
          style: TextStyle(color: _text, fontSize: 14),
          decoration: InputDecoration(
            filled: true,
            fillColor: _surface,
            focusColor: _surface,
            hoverColor: _surface,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: _border, width: 1.5)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: _border, width: 1.5)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: _accent, width: 2.0)),
            hintText: 'Search year, mint, cert #, item #, series...',
            hintStyle: TextStyle(color: _subtext, fontSize: 14),
            contentPadding: EdgeInsets.symmetric(horizontal: 12),
            prefixIcon: Icon(Icons.search, size: 18, color: _subtext),
            // The "Show sold" toggle lives inside the (flexible) search field so the filters Row
            // never gains a fixed-width child: a FilterChip here overflowed a 390px phone by 47px.
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_searchQuery.isNotEmpty)
                  IconButton(
                      icon: Icon(Icons.clear, size: 16, color: _subtext),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      }),
                Tooltip(
                  message: _showSold ? 'Hide sold items' : 'Show sold items',
                  child: IconButton(
                    key: const Key('show_sold_chip'),
                    icon: Icon(Icons.sell_outlined, size: 18, color: _showSold ? _accent : _subtext),
                    onPressed: () => setState(() => _showSold = !_showSold),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ]);

    Widget? aiRefButton({required bool compactTopMargin}) {
      if (widget.onNavigate == null) return null;
      return Container(
        margin: EdgeInsets.only(top: compactTopMargin ? 0 : 22),
        child: Tooltip(
          message: 'Search 11,900+ coin reference entries with Vertex AI',
          child: SizedBox(
            height: 44,
            child: ElevatedButton.icon(
              onPressed: () => widget.onNavigate!('Coin Search'),
              icon: Icon(Icons.manage_search, size: 16),
              label: Text('AI Reference Search'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Color(0xFF0D9488),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6)),
                padding: EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                textStyle: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 600) {
          final btn = aiRefButton(compactTopMargin: true);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              searchField,
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  showDropdown,
                  if (btn != null) btn,
                ],
              ),
            ],
          );
        }
        final btn = aiRefButton(compactTopMargin: false);
        return Row(children: [
          showDropdown,
          const SizedBox(width: 12),
          Expanded(child: searchField),
          if (btn != null) ...[
            const SizedBox(width: 12),
            btn,
          ],
        ]);
      },
    );
  }

  void _toggleColumnVisibility(bool showOnlyPopulated) {
    setState(() {
      _showOnlyPopulated = showOnlyPopulated;
    });
    // Event-driven post-frame offset correction when maxScrollExtent shrinks
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_tvHorizCtrl.hasClients &&
          _tvHorizCtrl.position.hasContentDimensions &&
          _tvHorizCtrl.offset > _tvHorizCtrl.position.maxScrollExtent) {
        _tvHorizCtrl.jumpTo(_tvHorizCtrl.position.maxScrollExtent);
      }
    });
  }

  void _panTable(bool scrollRight) {
    if (!_tvHorizCtrl.hasClients || !_tvHorizCtrl.position.hasContentDimensions) return;
    final double viewport = _tvHorizCtrl.position.viewportDimension;
    final double panDelta = viewport * 0.6; // Viewport-relative step size
    final double maxExtent = _tvHorizCtrl.position.maxScrollExtent;
    final double currentOffset = _tvHorizCtrl.offset;
    final double targetOffset = scrollRight
        ? (currentOffset + panDelta).clamp(0.0, maxExtent)
        : (currentOffset - panDelta).clamp(0.0, maxExtent);

    _tvHorizCtrl.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  Widget _buildPanButtonsToolbar() {
    return ListenableBuilder(
      listenable: _tvHorizCtrl,
      builder: (context, _) {
        final bool canScroll = _tvHorizCtrl.hasClients &&
            _tvHorizCtrl.position.hasContentDimensions &&
            _tvHorizCtrl.position.maxScrollExtent > 0;
        final bool canScrollLeft = canScroll && _tvHorizCtrl.offset > 0;
        final bool canScrollRight = canScroll && _tvHorizCtrl.offset < _tvHorizCtrl.position.maxScrollExtent;

        return Focus(
          autofocus: false,
          onKeyEvent: (node, event) {
            if (!canScroll) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _panTable(false);
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _panTable(true);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  tooltip: 'Pan Left (←)',
                  onPressed: canScrollLeft ? () => _panTable(false) : null,
                  visualDensity: VisualDensity.compact,
                ),
                Container(width: 1, height: 20, color: _border),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  tooltip: 'Pan Right (→)',
                  onPressed: canScrollRight ? () => _panTable(true) : null,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // --- Column visibility toggle button -------------------------------------
  Widget _columnToggleButton() {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _toggleSegment(
          label: 'Only with data',
          icon: Icons.filter_alt_outlined,
          active: _showOnlyPopulated,
          onTap: () => _toggleColumnVisibility(true),
          isLeft: true,
        ),
        Container(width: 1, height: 36, color: _border),
        _toggleSegment(
          label: 'All columns',
          icon: Icons.view_column_outlined,
          active: !_showOnlyPopulated,
          onTap: () => _toggleColumnVisibility(false),
          isLeft: false,
        ),
      ]),
    );
  }

  Widget _toggleSegment({
    required String label,
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
    required bool isLeft,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: Duration(milliseconds: 150),
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? _accent : Colors.white,
          borderRadius: BorderRadius.only(
            topLeft:     isLeft  ? Radius.circular(5) : Radius.zero,
            bottomLeft:  isLeft  ? Radius.circular(5) : Radius.zero,
            topRight:    !isLeft ? Radius.circular(5) : Radius.zero,
            bottomRight: !isLeft ? Radius.circular(5) : Radius.zero,
          ),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: active ? Colors.white : _subtext),
          SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? Colors.white : _subtext,
              )),
        ]),
      ),
    );
  }

  // --- Data Table (TableView -- external header + pinned Actions col) --------
  //
  // Option A: Header is a normal Row OUTSIDE the TableView. It scrolls
  // horizontally via Transform.translate slaved to _tvHorizCtrl, so taps
  // never share the pinned-row hit-test coordinate space with data cells.
  // This eliminates the scroll-offset hit-test mismatch that caused header
  // clicks to open Coin Inspector after horizontal panning on Flutter web
  // (two_dimensional_scrollables 0.4.2, pinnedRowCount: 1).
  Widget _buildDataTable(List<CollectionRow> docs, {bool advanced = false}) {
    final visCols   = _visibleColumns(_cachedCoinsDocs);
    final totalCols = 1 + visCols.length; // col 0 = Actions (pinned)

    final double actionsW   = _boxSelectMode ? 132.0 : 96.0;
    const double headerH    = 44.0;
    const double dataH      = 44.0;
    const double colPadding = 8.0;

    // Total scrollable content width for header (must match TableView extents)
    final double scrollableHeaderW = visCols.fold<double>(
        0.0, (acc, c) => acc + c.width.toDouble() + 2 * colPadding);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TopScrollbarTrackWidget(
          controller: _tvHorizCtrl,
          accentColor: _accent,
          trackColor: _border.withAlpha(80),
        ),
        const SizedBox(height: 6),

        // ── EXTERNAL HEADER ROW ─────────────────────────────────────────
        // Not inside the TableView. Not pinned. Normal Flutter Row.
        // Taps here NEVER fall through to data cells.
        Container(
          height: headerH,
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF151B26) : const Color(0xFFE2E2DF),
            border: Border(
              left: BorderSide(color: _border),
              top: BorderSide(color: _border),
              right: BorderSide(color: _border),
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(8),
              topRight: Radius.circular(8),
            ),
          ),
          child: Row(
            children: [
              // Fixed Actions header (matches pinned col 0 width + padding)
              SizedBox(
                width: actionsW + 2 * colPadding,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(color: _border, width: 0.8),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Actions',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _text),
                      ),
                    ),
                  ),
                ),
              ),
              // Scrollable header cells — slaved to _tvHorizCtrl via Transform
              Expanded(
                child: ClipRect(
                  child: ListenableBuilder(
                    listenable: _tvHorizCtrl,
                    builder: (context, _) {
                      final double offset = _tvHorizCtrl.hasClients
                          ? _tvHorizCtrl.offset
                          : 0.0;
                      return Transform.translate(
                        offset: Offset(-offset, 0),
                        child: SizedBox(
                          width: scrollableHeaderW,
                          height: headerH,
                          child: Row(
                            children: [
                              for (int i = 0; i < visCols.length; i++)
                                _buildExternalHeaderCell(
                                  visCols[i],
                                  colPadding,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── DATA-ONLY TABLE VIEW ────────────────────────────────────────
        // pinnedRowCount: 0 — no header inside the TableView.
        // All rows are data rows. Index = docs[row], not docs[row-1].
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _surface,
                border: Border.all(color: _border),
                borderRadius: const BorderRadius.only(
                  bottomLeft: Radius.circular(8),
                  bottomRight: Radius.circular(8),
                ),
              ),
              child: TableView.builder(
            horizontalDetails: ScrollableDetails.horizontal(
                controller: _tvHorizCtrl),
            verticalDetails: ScrollableDetails.vertical(
                controller: _tvVertCtrl),
          // -- Pinning: NO header row; freeze column 0 only ----------------
          pinnedRowCount:    0,
          pinnedColumnCount: 1,
          columnCount: totalCols,
          rowCount:    docs.length,

          // -- Column sizing -----------------------------------------------
          columnBuilder: (col) {
            final width = col == 0
                ? actionsW
                : visCols[col - 1].width.toDouble();
            return TableSpan(
              extent: FixedTableSpanExtent(width),
              padding: TableSpanPadding(
                  leading: colPadding, trailing: colPadding),
              foregroundDecoration: col == 0
                  ? TableSpanDecoration(
                      border: TableSpanBorder(
                        trailing: BorderSide(color: _border, width: 0.8),
                      ))
                  : null,
            );
          },

          // -- Row sizing --------------------------------------------------
          rowBuilder: (row) => TableSpan(
            extent: FixedTableSpanExtent(dataH),
            backgroundDecoration: TableSpanDecoration(
              color: (docs.length > row &&
                          docs[row].id == _selectedCoinId
                      ? _accent.withAlpha(28)
                      : (docs.length > row && docs[row].isVirtualChild
                          ? (Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF0D1520) : const Color(0xFFF5F5F0))
                          : null)),
              border: TableSpanBorder(
                trailing: BorderSide(color: _border.withAlpha(120), width: 0.5),
              ),
            ),
          ),

          // -- Cell builder ------------------------------------------------
          cellBuilder: (context, vicinity) {
            try {
              final col = vicinity.column;
              final row = vicinity.row;

            // -- ALL ROWS ARE DATA (no row == 0 header branch) ----------
            final crw = docs[row];
            final m   = crw.data;
            final sel = crw.id == _selectedCoinId;

            void onTap() => _openCoinDetailsForRow(crw, docs);

            // Actions cell (col 0)
            if (col == 0) {
              final canMutate = crw.snapshot != null; // real doc with valid reference
              final canSelectBox = _boxSelectMode && _isRowEligibleForBox(crw);
              return TableViewCell(
                child: InkWell(
                  onTap: canSelectBox
                      ? () => setState(() {
                            if (!_selectedCoinIdsForBox.remove(crw.id)) {
                              _selectedCoinIdsForBox.add(crw.id);
                            }
                          })
                      : onTap,
                  hoverColor: _accent.withAlpha(20),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 2),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (canSelectBox)
                            Checkbox(
                              value: _selectedCoinIdsForBox.contains(crw.id),
                              onChanged: (_) => setState(() {
                                if (!_selectedCoinIdsForBox.remove(crw.id)) {
                                  _selectedCoinIdsForBox.add(crw.id);
                                }
                              }),
                            ),
                          _iconBtn(
                            Icons.info_outline,
                            crw.isVirtualChild ? 'View Parent Set' : 'View Details',
                            () => _openCoinDetailsForRow(crw, docs),
                          ),
                          _iconBtn(
                            Icons.hub_outlined,
                            'Find related coins',
                            () => _openFindRelated(
                              crw.isVirtualChild
                                  ? (crw.parentDocId ?? crw.id)
                                  : crw.id,
                              m,
                              docs,
                            ),
                            key: Key('coin_row_find_related_${crw.id}'),
                          ),
                          if (canMutate) _iconBtn(Icons.edit_outlined, 'Edit',
                              () => _onEdit(crw.id, m)),
                          if (canMutate) _iconBtn(Icons.auto_stories, 'AI Deep Dive',
                              () => _onDeepDive(crw.id, m)),
                          if (canMutate) _iconBtn(Icons.delete_outline, 'Delete',
                              () => _onDelete(crw.id, m)),
                          // "Group as set" for loose coins not already in a set
                          if (canMutate
                              && m['is_set'] != true && m['isSet'] != true
                              && (m['parent_set_id'] == null || m['parent_set_id'].toString().isEmpty))
                            _iconBtn(Icons.create_new_folder_outlined, 'Group as Set', () => _showGroupAsSetDialog(crw.id, m)),
                          if (canMutate && (m['is_set'] == true || m['isSet'] == true))
                            _iconBtn(Icons.link_off, 'Ungroup', () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Ungroup Set'),
                                content: const Text('Are you sure you want to ungroup this set? The child coins will remain in your collection.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                  TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ungroup')),
                                ],
                              ),
                            );
                            if (confirm != true) return;
                            if (!context.mounted) return;

                            // Gap A (M3): Ask about keeping photos on children
                            final ownerPhotos = m['owner_photos'] as List<dynamic>?;
                            bool keepPhotos = true;
                            if (ownerPhotos != null && ownerPhotos.isNotEmpty) {
                              final photoChoice = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Keep your photo on each coin?'),
                                  content: const Text(
                                    'This set has an owner photo. Would you like to keep a copy of it on each individual coin?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, false),
                                      child: const Text('No, remove photos'),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Yes, keep photos'),
                                    ),
                                  ],
                                ),
                              );
                              keepPhotos = photoChoice ?? true; // Default Yes
                            }

                            try {
                              await SetGroupingService.ungroupSet(
                                parentSetDocId: crw.id,
                                deleteOwnerPhotos: !keepPhotos,
                                preservePhotosOnChildren: keepPhotos,
                              );
                              if (mounted) {
                                messenger.showSnackBar(const SnackBar(content: Text('Set ungrouped successfully.')));
                              }
                            } catch (e) {
                              if (mounted) {
                                messenger.showSnackBar(SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not ungroup set. Please try again.')), backgroundColor: Colors.red));
                              }
                            }
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            // Data cell
            final colDef = visCols[col - 1];
            final value  = _getCellValue(colDef, m, advanced: advanced);

            // -- Cert # column: interactive verification link pop-up -------------------------
            if (colDef.field == _F.gradingCert && value.isNotEmpty) {
              final coinModel = CoinModel.fromMap(m, crw.id);
              final verifyUrl = coinModel.getVerificationUrl();
              final hasUrl = verifyUrl != null;
              final svcName = coinModel.gradingService.isNotEmpty
                  ? coinModel.gradingService
                  : (coinModel.holderType.isNotEmpty ? coinModel.holderType : 'Service');

              return TableViewCell(
                child: Tooltip(
                  message: hasUrl ? 'Verify cert on $svcName' : value,
                  child: InkWell(
                    onTap: hasUrl
                        ? () async {
                            final uri = Uri.parse(verifyUrl);
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                                webOnlyWindowName: '_blank',
                              );
                            }
                          }
                        : onTap,
                    hoverColor: _accent.withAlpha(20),
                    mouseCursor: hasUrl
                        ? SystemMouseCursors.click
                        : MouseCursor.defer,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              value,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: hasUrl ? _accent : _text,
                                decoration: hasUrl
                                    ? TextDecoration.underline
                                    : TextDecoration.none,
                              ),
                            ),
                          ),
                          if (hasUrl) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.open_in_new_rounded, size: 12, color: _accent),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            if (colDef.field == _F.condition && value.isNotEmpty) {
              return TableViewCell(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: GradeBadgeWidget(
                    gradeCode: value,
                  ),
                ),
              );
            }

            try {
              return TableViewCell(
                child: InkWell(
                  onTap: onTap,
                  hoverColor: _accent.withAlpha(20),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      // First data column on virtual children gets ↳ prefix
                      (crw.isVirtualChild && col == 1) ? '↳ $value' : value,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          color: sel ? _accent : (crw.isVirtualChild ? _subtext : _text)),
                    ),
                  ),
                ),
              );
            } catch (e, stack) {
              debugPrint('Collection table cell build error at col ${vicinity.column}, row ${vicinity.row}: $e\n$stack');
              return TableViewCell(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('—', style: TextStyle(fontSize: 12, color: _subtext)),
                ),
              );
            }
          } catch (e, stack) {
            debugPrint('Outer table cell build error: $e\n$stack');
            return TableViewCell(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('—', style: TextStyle(fontSize: 12, color: _subtext)),
              ),
            );
          }
        },
      ),         // TableView.builder
    ),           // DecoratedBox
  ),             // ClipRRect
),               // Expanded
],
);
  }



  Widget _buildCardGrid(List<CollectionRow> docs, {bool advanced = false}) {
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 220,
        mainAxisSpacing: 6,
        crossAxisSpacing: 10,
        mainAxisExtent: 162,
      ),
      itemCount: docs.length,
      itemBuilder: (context, index) {
        final crw = docs[index];
        final m = crw.data;
        final canMutate = crw.snapshot != null;
        
        final displayTitle = collectionCardDisplayTitle(m, virtualChild: crw.isVirtualChild);
        final series = _rowField(m, 'program_series', _F.programSeries);
        final variety = _rowField(m, 'variety', _F.variety);
        final condition = _rowField(m, 'condition', _F.condition);
        // Valuation precedence and pending chip encapsulated in CollectionCardValuationRow (NET-780b v2.3)

                        // For virtual children, selection targets parent doc
        final effectiveId = crw.isVirtualChild ? (crw.parentDocId ?? crw.id) : crw.id;
        final relatedCount =
            _searchIndex?.relatedCountFor(effectiveId, m) ?? 0;

        return Card(
          color: crw.isVirtualChild
              ? (Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF0D1520) : const Color(0xFFF5F5F0))
              : _surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: (_boxSelectMode && _selectedCoinIdsForBox.contains(crw.id))
                  ? const Color(0xFF15803D)
                  : (crw.id == _selectedCoinId ? _accent : _border),
              width: (_boxSelectMode && _selectedCoinIdsForBox.contains(crw.id)) ||
                      crw.id == _selectedCoinId
                  ? 2.0
                  : 1.0,
            ),
          ),
          elevation: crw.id == _selectedCoinId ? 4 : 1,
          child: InkWell(
            onTap: (_boxSelectMode && _isRowEligibleForBox(crw))
                ? () => setState(() {
                      if (!_selectedCoinIdsForBox.remove(crw.id)) {
                        _selectedCoinIdsForBox.add(crw.id);
                      }
                    })
                : () {
                    setState(() => _selectedCoinId = effectiveId);
                    _openCoinDetailsForRow(crw, docs);
                  },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Container(
                            decoration: BoxDecoration(
                              color: Theme.of(context).brightness == Brightness.dark 
                                  ? const Color(0xFF0B1120) 
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: _CollectionCardImage(data: m),
                          ),
                        ),
                        // ITEM 6: Amber DEMO badge — shown only on sandbox coins.
                        // is_demo is set server-side; never derive from string heuristics.
                        if (!crw.isVirtualChild && canMutate && m['is_set'] != true && m['isSet'] != true && (m['parent_set_id'] == null || m['parent_set_id'].toString().isEmpty))
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Material(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: () => _showGroupAsSetDialog(crw.id, m),
                                child: const Tooltip(
                                  message: 'Group as Set',
                                  child: Padding(
                                    padding: EdgeInsets.all(4),
                                    child: Icon(Icons.create_new_folder_outlined, size: 16, color: Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_boxSelectMode && _isRowEligibleForBox(crw))
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white.withAlpha(230),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Checkbox(
                                value: _selectedCoinIdsForBox.contains(crw.id),
                                onChanged: (_) => setState(() {
                                  if (!_selectedCoinIdsForBox.remove(crw.id)) {
                                    _selectedCoinIdsForBox.add(crw.id);
                                  }
                                }),
                              ),
                            ),
                          ),
                        if (m['is_demo'] == true)
                          Positioned(
                            top: _boxSelectMode ? 40 : 4,
                            left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'DEMO',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.black,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                        if (!crw.isVirtualChild && relatedCount > 0)
                          Positioned(
                            bottom: 4,
                            right: 4,
                            child: Material(
                              color: const Color(0xFF1D4F91),
                              borderRadius: BorderRadius.circular(6),
                              child: InkWell(
                                key: Key('coin_card_find_related_${crw.id}'),
                                borderRadius: BorderRadius.circular(6),
                                onTap: () => _openFindRelated(
                                  effectiveId,
                                  m,
                                  docs,
                                ),
                                child: Tooltip(
                                  message: 'Find related coins ($relatedCount)',
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.hub_outlined,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Related ($relatedCount)',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (m['parent_set_id'] != null && m['parent_set_id'].toString().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: InkWell(
                        onTap: () {
                          if (m.isEmpty) return; // crw.data is non-nullable Map<String, dynamic> (collection_row.dart:15)
                          final parentId = m['parent_set_id']?.toString();
                          if (parentId == null || parentId.isEmpty) return;
                          final parentDoc = _cachedCoinsDocs.where((d) => d.id == parentId).firstOrNull;
                          if (parentDoc == null) return;
                          _openCoinDetails(
                            coinId: parentDoc.id,
                            data: parentDoc.data(),
                            snapshot: parentDoc,
                            docs: docs,
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC9A227).withAlpha(30),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFC9A227).withAlpha(60)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.folder_open, size: 12, color: Color(0xFFC9A227)),
                              const SizedBox(width: 4),
                              Text(
                                'Part of set',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: const Color(0xFFC9A227).withAlpha(200),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Text(
                    displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    series.isNotEmpty ? series : (variety.isNotEmpty ? variety : 'General Item'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: _subtext),
                  ),
                  const SizedBox(height: 4),
                  CollectionCardValuationRow(
                    data: m,
                    condition: condition,
                    spotPrices: _spotPrices,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// External header cell for the sort header Row (Option A).
  /// Returns a plain Widget (not TableViewCell) sized to the column width.
  /// Sort tap fills the entire cell — no pinned-row hit-test mismatch.
  Widget _buildExternalHeaderCell(_ColDef colDef, double colPadding) {
    final sortIdx  = _columns.indexOf(colDef);
    final isSorted = _sortColumnIndex == sortIdx;
    final bool? sortAsc = isSorted ? _sortAscending : null;

    return SizedBox(
      width: colDef.width.toDouble() + 2 * colPadding,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            setState(() {
              if (_sortColumnIndex == sortIdx) {
                _sortAscending = !_sortAscending;
              } else {
                _sortColumnIndex = sortIdx;
                _sortAscending   = true;
              }
            });
            _saveSortPreferences(_sortColumnIndex, _sortAscending);
          },
          mouseCursor: SystemMouseCursors.click,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      colDef.header,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _text),
                    ),
                  ),
                  if (sortAsc != null) ...[
                    const SizedBox(width: 2),
                    Icon(
                      sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
                      size: 11,
                      color: _accent,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Extracts a formatted display string for [col] from the coin data map [m].
  /// All cell value logic lives here so it can be called from the TableView
  /// cellBuilder without duplicating the switch statement.
  String _getCellValue(_ColDef col, Map<String, dynamic> m, {bool advanced = false}) {
    switch (col.field) {
      case _F.year:
        final v = _rowField(m, 'year', _F.year).replaceAll(RegExp(r'\.0$'), '');
        return v == 'null' ? '' : v;
      case _F.mintMark:
        final display = MintHelpers.formatMintMarkForDisplay(
          MintHelpers.readMintFacility(m),
          MintHelpers.readMintMark(m),
          knownNoMintMark: m['mint_mark_verified_none'] == true,
        );
        return (display == 'null' || display == 'nan') ? '' : display;
      case _F.denomination:
        final rawD = _rowField(m, 'denomination', _F.denomination).replaceAll('Â£', '£').replaceAll('Â', '').trim();
        if (rawD.isEmpty || rawD == 'null') return '';
        if (rawD.startsWith(r'$') || rawD.startsWith('£') || rawD.startsWith('€') || rawD.startsWith('¥')) return rawD;         // '$1', '£2' etc -- keep as-is
        if (RegExp(r'^\d+(\.\d+)?$').hasMatch(rawD)) { // '1', '25' etc -- add $
          final n = double.tryParse(rawD);
          return (n != null && n == n.truncateToDouble())
              ? r'$' + n.toInt().toString()
              : r'$' + rawD;
        }
        // Word-form denomination: normalize to official US Mint terms, then capitalise
        final dRaw = rawD.trim();
        if (dRaw.isEmpty) return '';
        if (dRaw.toLowerCase() == 'penny' || dRaw.toLowerCase() == 'cent') {
          return 'One Cent'; // Official US Mint term
        }
        return dRaw[0].toUpperCase() + dRaw.substring(1);
      case _F.condition:
        return _conditionLabel(_rowField(m, 'condition', _F.condition).trim());
      case _F.gradingService:
        final svc = m[_F.gradingService]?.toString().trim() ??
                    m[_F.holderType]?.toString().trim() ?? '';
        return (svc.isEmpty || svc == 'null') ? '' : svc;
      case _F.gradingCert:
        final cert = m[_F.gradingCert]?.toString().trim() ??
                     m['Cert #']?.toString().trim() ??
                     m['Cert No']?.toString().trim() ?? '';
        return (cert.isEmpty || cert == 'null') ? '' : cert;
      case _F.isSilver:
        // Derive metal type from Metal Content field
        final mc2 = (m[_F.metalContent]?.toString() ?? '').toLowerCase();
        if (mc2.contains('gold')) return 'Au';
        if (mc2.contains('silver')) return 'Ag';
        if (mc2.contains('platinum')) return 'Pt';
        if (mc2.contains('palladium')) return 'Pd';
        // Fallback to legacy Is Silver boolean
        final rawS = m[_F.isSilver];
        if (rawS == true || rawS == 'true' || rawS == 1) return 'Ag';
        return '';
      case _F.pcgsNumber:
        final pn = m[_F.pcgsNumber]?.toString().trim() ?? '';
        return (pn.isEmpty || pn == 'null') ? '' : pn;
      case _F.meltValue:
        // Compute live from spot prices when available
        if (_spotPrices.isNotEmpty) {
          final lv = MeltValueService.compute(
            metalContent: m[_F.metalContent]?.toString() ?? '',
            denomination: m[_F.denomination]?.toString() ?? '',
            spotPrices: _spotPrices,
          );
          return lv != null ? '\$${lv.toStringAsFixed(2)}' : '';
        }
        final mv = m[_F.meltValue]?.toString().trim() ?? '';
        return (mv.isEmpty || mv == 'null' || mv == '--') ? '' : mv;
      case _F.storageLocation:
        final v = m[_F.storageLocation]?.toString().trim() ??
                  m['storage_location']?.toString().trim() ?? '';
        return (v.isEmpty || v == 'null' || v == 'Hardware Scan') ? '' : v;
      case _F.cost:
        final rawC = m[_F.cost]?.toString().trim() ?? '';
        if (rawC == r'$0.00' || rawC == '0' || rawC == '0.0' || rawC == '0.00' || rawC == r'$0') {
          return r'$0.00';
        }
        if (rawC.isEmpty || rawC == 'null' || rawC == 'UKN' || rawC == 'Unknown') { return ''; }
        final n = double.tryParse(rawC.replaceAll(RegExp(r'[^\d.]'), ''));
        return n != null ? _currencyFmt.format(n) : rawC;
      case _F.aiValue:
        final cellLabel = CollectionValuationLabel.fromMap(m);
        if (cellLabel.amountText == '—') return '—';
        if (cellLabel.isAiEstimate) return '${cellLabel.amountText} · AI estimate';
        return cellLabel.amountText;
      case _F.themeSubject:
        final v = m['theme_subject']?.toString().trim() ??
                  m[_F.themeSubject]?.toString().trim() ?? '';
        return (v == 'null' || v == 'nan') ? '' : v;
      default:
        final v = m[col.field]?.toString().trim() ?? '';
        return (v == 'null' || v == 'nan') ? '' : v;
    }
  }


  Widget _iconBtn(IconData icon, String tip, VoidCallback onTap, {Key? key}) => IconButton(
    key: key,
    icon: Icon(icon, size: 16),
    tooltip: tip,
    color: _subtext,
    padding: EdgeInsets.zero,
    constraints: BoxConstraints(minWidth: 48, minHeight: 48, maxWidth: 48, maxHeight: 48),
    onPressed: onTap,
  );

  // --- Empty state (zero coins in collection) -------------------------------
  Widget _buildCollectionEmptyState() {
    return Container(
      margin: EdgeInsets.symmetric(vertical: 32),
      padding: EdgeInsets.all(48),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
        boxShadow: [BoxShadow(color: Colors.black.withAlpha(6), blurRadius: 20, offset: Offset(0, 4))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Coin icon with gradient ring
          Container(
            width: 88, height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [Color(0xFFF63366), Color(0xFFFF8C42)],
                begin: Alignment.topLeft, end: Alignment.bottomRight,
              ),
              boxShadow: [BoxShadow(color: _accent.withAlpha(60), blurRadius: 20, spreadRadius: 2)],
            ),
            child: Icon(Icons.toll_rounded, size: 44, color: Colors.white),
          ),
          SizedBox(height: 24),
          Text(
            'Your collection is empty',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: _text),
          ),
          SizedBox(height: 8),
          Text(
            'Add your first coin using any of the methods below.\nYou can scan an invoice, enter it manually, import from PCGS,\nor add a whole roll in one step.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: _subtext, height: 1.6),
          ),
          SizedBox(height: 32),
          Wrap(
            spacing: 12, runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                icon: Icon(Icons.edit_note, size: 18),
                label: Text('Add Manually'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent, foregroundColor: Colors.white,
                  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => widget.onNavigate?.call('Add New Coins'),
              ),
              OutlinedButton.icon(
                icon: Icon(Icons.auto_awesome_motion, size: 18),
                label: Text('Browse Add Methods'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _accent,
                  side: BorderSide(color: _accent),
                  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => widget.onNavigate?.call('Add New Coins'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- Dropdown helper -----------------------------------------------------
  Widget _styledDropdown<T>({
    required T value,
    required List<T> items,
    required String Function(T) label,
    required ValueChanged<T?> onChanged,
  }) =>
      Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
            color: _bg, borderRadius: BorderRadius.circular(4)),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            icon: Icon(Icons.keyboard_arrow_down, color: _text),
            items: items
                .map((v) => DropdownMenuItem<T>(
                    value: v,
                    child: Text(label(v),
                        style: TextStyle(color: _text, fontSize: 14))))
                .toList(),
            onChanged: onChanged,
          ),
        ),
      );

  // --- Actions -------------------------------------------------------------

  /// Opens an edit dialog pre-populated with all editable fields for this coin.
  void _onEdit(String id, Map<String, dynamic> data) {
    final fieldKeys = [
      _F.year, _F.mintMark, _F.denomination, _F.programSeries,
      _F.themeSubject, _F.variety, _F.condition, _F.holderType,
      _F.gradingService, _F.gradingCert, _F.metalContent, _F.cost,
      _F.purchaseDate, _F.retailerItemNo, _F.retailerInvoice,
      _F.storageLocation, _F.personalNotes, _F.personalRef,
    ];
    const fieldLabels = [
      'Year', 'Mint Mark', 'Denomination', 'Program/Series',
      'Theme/Subject', 'Variety', 'Condition', 'Holder Type',
      'Grading Service', 'Cert #', 'Metal Content', 'Cost',
      'Purchase Date', 'Item #', 'Invoice #',
      'Storage Location', 'Personal Notes', 'Personal Ref #',
    ];
    final controllers = {
      for (final f in fieldKeys)
        f: TextEditingController(text: data[f]?.toString() ?? '')
    };
    final year  = data[_F.year]?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';
    final mint  = MintHelpers.formatMintMarkForDisplay(
      MintHelpers.readMintFacility(data),
      MintHelpers.readMintMark(data),
      knownNoMintMark: data['mint_mark_verified_none'] == true,
    );
    final denom = data[_F.denomination]?.toString() ?? '';
    final coinLabel = [year, if (mint.isNotEmpty) mint, denom]
        .where((s) => s.isNotEmpty).join(' ');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit -- $coinLabel'),
        content: SizedBox(
          width: 520,
          height: 500,
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 12, runSpacing: 12,
              children: List.generate(fieldKeys.length, (i) => SizedBox(
                width: 240,
                child: TextField(
                  controller: controllers[fieldKeys[i]],
                  decoration: InputDecoration(
                    labelText: fieldLabels[i],
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                  ),
                  style: TextStyle(fontSize: 13),
                ),
              )),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                for (final c in controllers.values) { c.dispose(); }
                Navigator.pop(ctx);
              },
              child: Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _accent, foregroundColor: Colors.white),
            onPressed: () async {
              final updates = <String, dynamic>{
                for (final f in fieldKeys)
                  if ((controllers[f]?.text.trim() ?? '').isNotEmpty)
                    f: controllers[f]!.text.trim()
              };
              try {
                // set(merge:true) treats map keys as literal field names --
                // unlike update() which interprets '/' as a subcollection
                // separator, breaking fields like 'Program/Series'.
                await FirebaseFirestore.instance
                    .collection(AuthService.coinsPath)
                    .doc(id)
                    .set(updates, SetOptions(merge: true));
                for (final c in controllers.values) { c.dispose(); }
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('Coin updated.'),
                      backgroundColor: _green));
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Save failed. Please try again.')),
                      backgroundColor: _red,
                      duration: Duration(seconds: 6)));
                }
              }
            },
            child: Text('Save'),
          ),
        ],
      ),
    );
  }

  void _onDeepDive(String id, Map<String, dynamic> data) {
    final year   = data[_F.year]?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';
    final mint   = MintHelpers.formatMintMarkForDisplay(
      MintHelpers.readMintFacility(data),
      MintHelpers.readMintMark(data),
      knownNoMintMark: data['mint_mark_verified_none'] == true,
    );
    final series = data[_F.programSeries]?.toString() ?? '';
    final denom  = data[_F.denomination]?.toString() ?? '';
    final condition = data[_F.condition]?.toString() ?? '';

    // Build a descriptive coin name for the AI query
    final coinDesc = [
      if (year.isNotEmpty) year,
      if (mint.isNotEmpty) mint,
      if (series.isNotEmpty) series else if (denom.isNotEmpty) denom,
      if (condition.isNotEmpty && condition != 'Ungraded') condition,
    ].join(' ');

    final query = 'Tell me about the $coinDesc in my collection: '
        'its history, current market value, key varieties or errors I should '
        'look for, and any tips for a collector.';

    if (widget.onNavigateWithQuery != null) {
      widget.onNavigateWithQuery!('AI Deepdive', query);
    } else if (widget.onNavigate != null) {
      widget.onNavigate!('AI Deepdive');
    }
  }

  /// Shows a dialog to group the current coin with other loose coins as a set.
  /// Finds coins with the same Year + Mint Mark and presents them as candidates.
  Future<void> _showGroupAsSetDialog(String coinId, Map<String, dynamic> data) async {
    final year = (data['Year'] ?? data['year'] ?? '').toString();
    final mint = (data['Mint Mark'] ?? data['mint_mark'] ?? '').toString();
    final defaultTitle = '$year${mint.isNotEmpty ? '-$mint' : ''} Year Set';

    // Find candidate coins: same year+mint, not in a set, not a set themselves
    final candidates = <Map<String, dynamic>>[];
    final userEmail = AuthService.userEmail;

    final snap = await FirebaseFirestore.instance
        .collection('users').doc(userEmail).collection('coins')
        .where('Year', isEqualTo: year)
        .get();

    for (final doc in snap.docs) {
      final d = doc.data();
      if (doc.id == coinId) continue; // skip current coin
      if (d['is_set'] == true) continue; // skip existing sets
      if (d['parent_set_id'] != null && d['parent_set_id'].toString().isNotEmpty) continue;
      final docMint = (d['Mint Mark'] ?? d['mint_mark'] ?? '').toString();
      if (mint.isNotEmpty && docMint != mint) continue; // match mint mark if provided
      candidates.add({...d, '_doc_id': doc.id});
    }

    if (!mounted) return;

    // Show dialog with candidates
    final nameCtrl = TextEditingController(text: defaultTitle);
    final selected = <String>{coinId}; // pre-select the current coin

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A2E),
          title: const Text('Group as Set', style: TextStyle(color: Colors.white)),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Set Name',
                      labelStyle: TextStyle(color: Colors.white54),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFC9A227)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Select coins to include (${selected.length} selected):',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  // Current coin (always selected)
                  CheckboxListTile(
                    dense: true,
                    value: true,
                    onChanged: null, // can't deselect the source coin
                    activeColor: const Color(0xFFC9A227),
                    title: Text(
                      '${data['Denomination'] ?? ''} — ${data['Theme/Subject'] ?? data['Program/Series'] ?? ''}',
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    subtitle: Text(
                      '$year ${mint.isNotEmpty ? mint : ''}  (this coin)',
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                  ),
                  // Candidate coins
                  ...candidates.map((c) {
                    final cId = c['_doc_id'] as String;
                    return CheckboxListTile(
                      dense: true,
                      value: selected.contains(cId),
                      activeColor: const Color(0xFFC9A227),
                      onChanged: (val) {
                        setDialogState(() {
                          if (val == true) {
                            selected.add(cId);
                          } else {
                            selected.remove(cId);
                          }
                        });
                      },
                      title: Text(
                        '${c['Denomination'] ?? ''} — ${c['Theme/Subject'] ?? c['Program/Series'] ?? ''}',
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      subtitle: Text(
                        '$year ${(c['Mint Mark'] ?? c['mint_mark'] ?? '').toString()}',
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                    );
                  }),
                  if (candidates.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'No other loose coins found with the same year/mint.',
                        style: TextStyle(color: Colors.white38, fontSize: 12, fontStyle: FontStyle.italic),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: selected.length >= 2 ? () => Navigator.pop(ctx, true) : null,
              child: Text(
                'Create Set (${selected.length} coins)',
                style: TextStyle(
                  color: selected.length >= 2 ? const Color(0xFFC9A227) : Colors.white24,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (result != true || !mounted) return;

    try {
      await SetGroupingService.linkCoinsAsSet(
        coinIds: selected.toList(),
        setTitle: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : defaultTitle,
        year: year.isNotEmpty ? year : null,
        mintMark: mint.isNotEmpty ? mint : null,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Created "${nameCtrl.text.trim()}" with ${selected.length} coins.'),
            backgroundColor: const Color(0xFF1A5D2A),
          ),
        );
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not create set. Please try again.')), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _onDelete(String id, Map<String, dynamic> data) {
    if (!ownerMayDeleteRecord(data)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This item cannot be deleted.')),
      );
      return;
    }
    final ym = _yearMint(data).trim();
    final denom = (data[_F.denomination] ?? '').toString().trim();
    final theme = (data[_F.themeSubject] ?? data['theme_subject'] ?? '').toString().trim();
    final series = (data[_F.programSeries] ?? data['program_series'] ?? '').toString().trim();
    final itemLabel = [ym, denom.isNotEmpty ? denom : (theme.isNotEmpty ? theme : series)]
        .where((s) => s.isNotEmpty)
        .join(' ')
        .trim();
    final safeLabel = itemLabel.isNotEmpty ? itemLabel : 'this item';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Coin'),
        content: Text('Remove $safeLabel from your collection?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _red, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(ctx);
              // Show snackbar IMMEDIATELY -- don't wait for Firestore round-trip
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Coin deleted.'),
                    backgroundColor: _red,
                    duration: Duration(seconds: 2)));
                setState(() => _selectedCoinId = null);
              }
              // Delete runs in background after UI has already updated
              FirebaseFirestore.instance
                  .collection(AuthService.coinsPath)
                  .doc(id)
                  .delete();
            },
            child: Text('Delete'),
          ),
        ],
      ),
    );
  }
  void _openFindRelated(
    String coinId,
    Map<String, dynamic> data,
    List<CollectionRow> docs,
  ) {
    _ensureSnapshotCache();
    final matches = _searchIndex!.findRelatedFor(coinId, data);
    FindRelatedCoinsSheet.show(
      context,
      sourceId: coinId,
      sourceTitle: collectionCardDisplayTitle(data),
      sourceSubtitle: FindRelatedCoinsSheet.buildCoinSubtitle(data),
      matches: matches,
      onOpenCoin: (match) {
        final targetDoc =
            _cachedCoinsDocs.where((d) => d.id == match.id).firstOrNull;
        _openCoinDetails(
          coinId: match.id,
          data: match.data,
          snapshot: targetDoc ?? match.row?.snapshot,
          docs: docs,
        );
      },
      onFilterToGroup: (ids, label) {
        setState(() {
          _relatedFilterIds = ids;
          _relatedFilterLabel = label;
        });
      },
    );
  }

  void _openCoinDetails({
    required String coinId,
    required Map<String, dynamic> data,
    required DocumentSnapshot? snapshot,
    required List<CollectionRow> docs,
  }) {
    _ensureSnapshotCache();
    final relatedCount = _searchIndex?.relatedCountFor(coinId, data) ?? 0;
    final coin = CoinModel.fromMap(data, coinId);
    UnifiedCoinDetailScreen.show(
      context,
      coin: coin,
      snapshot: snapshot,
      initialParentIndex: resolveParentIndex(docs, coinId),
      collectionRows: docs,
      cachedCoinsDocs: _cachedCoinsDocs,
      relatedCount: relatedCount,
      onFindRelated: () => _openFindRelated(coinId, data, docs),
      onFilterToRelatedGroup: (ids, label) {
        setState(() {
          _relatedFilterIds = ids;
          _relatedFilterLabel = label;
        });
      },
      legacyOpen: () => CoinDetailScreen.show(
        context,
        coin: coin,
        spotPrices: _spotPrices,
        onNavigateToAiChat: widget.onNavigateWithQuery != null
            ? (q) => widget.onNavigateWithQuery!('AI Deepdive', q)
            : null,
        onDeleted: () => setState(() {}),
        onEdited: () => setState(() {}),
        relatedCount: relatedCount,
        onFindRelated: () => _openFindRelated(coinId, data, docs),
      ),
    );
  }

  void _openCoinDetailsForRow(
    CollectionRow crw,
    List<CollectionRow> docs,
  ) {
    final targetId = crw.isVirtualChild ? crw.parentDocId : crw.id;
    if (targetId == null || targetId.isEmpty) return;

    final targetDoc = crw.isVirtualChild
        ? _cachedCoinsDocs.where((d) => d.id == targetId).firstOrNull
        : crw.snapshot;

    if (crw.isVirtualChild && targetDoc == null) return; // Parent missing — skip

    final data = (targetDoc?.data() as Map<String, dynamic>?) ?? crw.data;
    _openCoinDetails(
      coinId: targetId,
      data: data,
      snapshot: targetDoc,
      docs: docs,
    );
  }

  Future<void> _openCustomPrintSheet(BuildContext context) async {
    final rawItems = <Map<String, dynamic>>[
      for (final d in _cachedCoinsDocs)
        <String, dynamic>{
          ...(d.data() as Map<String, dynamic>? ?? <String, dynamic>{}),
          '_collection': 'coins',
        },
    ];
    try {
      final currSnap = await FirebaseFirestore.instance
          .collection(AuthService.currencyPath)
          .get();
      for (final d in currSnap.docs) {
        rawItems.add(<String, dynamic>{
          ...d.data(),
          '_collection': 'currency',
        });
      }
    } catch (_) {}
    if (!context.mounted) return;
    await CustomPrintInventorySheet.show(
      context: context,
      rawItems: rawItems,
      collectorDisplayName: FirebaseAuth.instance.currentUser?.displayName,
    );
  }

  void _showGenerateReportModal() {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _GenerateReportDialog(userEmail: AuthService.userEmail),
    );
  }

  // --- Coin Vault Gallery state ---------------------------------------------
  bool _vaultShowObverse = true; // true = obverse, false = reverse

  // --- Coin Vault Gallery widget --------------------------------------------
  /// Replaces the old upload-zone pair with a premium personal scan gallery.
  /// Shows the user's microscope photo with a 📷 YOUR SCAN badge when present,
  /// or an inviting "Add Your Photo" prompt otherwise.
  // ignore: unused_element — kept for CoinDetailScreen integration (Phase 2)
  Widget _buildCoinVaultGallery(Map<String, dynamic> data) {
    final sel = CoinPicturePicker.select(data);
    final obvUrl = sel.primaryObverseUrl ?? '';
    final revUrl = sel.primaryReverseUrl ?? '';
    final hasObv = obvUrl.isNotEmpty && isOwnedStorageUrl(obvUrl);
    final hasRev = revUrl.isNotEmpty && isOwnedStorageUrl(revUrl);
    final hasAny = sel.hasAny;

    // If switching to reverse but no reverse exists, stay on obverse
    final showObverse = _vaultShowObverse || (!hasRev && hasObv);
    final activeUrl   = showObverse ? obvUrl : revUrl;
    final hasActive   = showObverse ? hasObv : hasRev;

    final scanSource   = data['scan_source']?.toString();
    final isMicroscope = scanSource == 'microscope';

    final year  = _rowField(data, 'year', _F.year).replaceAll(RegExp(r'\.0$'), '');
    final mint  = _rowField(data, 'mint_mark', _F.mintMark);
    final denom = _rowField(data, 'denomination', _F.denomination);
    final series = _rowField(data, 'program_series', _F.programSeries);
    final subject = _rowField(data, 'theme_subject', _F.themeSubject);

    Future<CoinImageResult> fetchRef() => CoinImageService.fetchReferenceImages(
          year:         year,
          mint:         mint.isEmpty ? null : mint,
          denomination: denom.isEmpty ? null : denom,
          series:       series.isEmpty ? null : series,
          subject:      subject.isEmpty ? null : subject,
        );

    // When no user photo exists, try to fetch a reference image from GCS index
    if (!hasAny) {
      return FutureBuilder<CoinImageResult>(
        future: fetchRef(),
        builder: (context, snap) {
          final ref = snap.data;
          final refObvUrl = ref?.obverseUrl ?? '';
          final refRevUrl = ref?.reverseUrl ?? '';
          final hasRefObv = refObvUrl.isNotEmpty;
          final hasRefRev = refRevUrl.isNotEmpty;
          final hasRef    = hasRefObv || hasRefRev;
          final refUrl    = _vaultShowObverse
              ? (hasRefObv ? refObvUrl : refRevUrl)
              : (hasRefRev ? refRevUrl : refObvUrl);
          final hasRefActive = refUrl.isNotEmpty;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // -- Header row -------------------------------------------------
              Row(
                children: [
                  if (hasRef) ...[
                    Container(
                      padding: EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Color(0xFF1A237E).withAlpha(25),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                            color: Color(0xFF1A237E), width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.collections_outlined,
                              size: 12, color: Color(0xFF1A237E)),
                          SizedBox(width: 4),
                          Text('REFERENCE IMAGE',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1A237E),
                                letterSpacing: 0.8,
                              )),
                        ],
                      ),
                    ),
                    Spacer(),
                    _vaultToggleButton('Obverse', _vaultShowObverse,
                        hasRefObv, () {
                      setState(() => _vaultShowObverse = true);
                    }),
                    SizedBox(width: 6),
                    _vaultToggleButton('Reverse', !_vaultShowObverse,
                        hasRefRev, () {
                      setState(() => _vaultShowObverse = false);
                    }),
                  ] else ...[
                    Icon(Icons.add_photo_alternate_outlined,
                        size: 14, color: _subtext),
                    SizedBox(width: 6),
                    Text('Personal Coin Photos',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _subtext)),
                  ],
                ],
              ),
              SizedBox(height: 10),

              // -- Image panel ------------------------------------------------
              GestureDetector(
                onTap: hasRefActive
                    ? () => _showImageLightbox(refUrl,
                          label: _vaultShowObverse ? 'Obverse' : 'Reverse',
                          isMicroscope: false)
                    : null,
                child: AnimatedSwitcher(
                  duration: Duration(milliseconds: 300),
                  child: hasRefActive
                      ? ClipRRect(
                          key: ValueKey(refUrl),
                          borderRadius: BorderRadius.circular(8),
                          child: Stack(
                            children: [
                              SignedStorageImage(
                                url: refUrl,
                                width: double.infinity,
                                height: 220,
                                fit: BoxFit.contain,
                                placeholderBuilder: (_) => Container(
                                  height: 220,
                                  color: Color(0xFFF0F2F6),
                                  child: Center(
                                    child: CircularProgressIndicator(
                                      color: _accent,
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                                errorBuilder: (_) => _vaultPlaceholder(
                                  _vaultShowObverse ? 'Obverse' : 'Reverse',
                                  isError: true,
                                ),
                              ),
                              Positioned(
                                bottom: 8, right: 8,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.zoom_in,
                                          size: 12, color: Colors.white),
                                      SizedBox(width: 3),
                                      Text('Enlarge',
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.white)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : snap.connectionState == ConnectionState.waiting
                          ? Container(
                              height: 220,
                              decoration: BoxDecoration(
                                color: Color(0xFFF0F2F6),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Center(
                                  child: CircularProgressIndicator(
                                      color: _accent, strokeWidth: 2)),
                            )
                          : _vaultPlaceholder(
                              _vaultShowObverse ? 'Obverse' : 'Reverse'),
                ),
              ),

              // Attribution caption
              if (hasRef && ref!.attribution != null &&
                  ref.attribution!.isNotEmpty) ...[
                SizedBox(height: 6),
                Text(
                  ref.attribution!,
                  style: TextStyle(
                      fontSize: 9,
                      color: _subtext,
                      fontStyle: FontStyle.italic),
                ),
              ],

              SizedBox(height: 10),

              // -- Upload buttons ----------------------------------------------
              Row(
                children: [
                  Expanded(
                    child: _vaultUploadButton(
                      label: '+ Add My Photo',
                      icon: Icons.add_photo_alternate_outlined,
                      progress: _uploadProgressObverse,
                      onTap: () => _onUploadVaultImage(
                        side: 'obverse',
                        field: _F.imageObverse,
                        setProgress: (p) =>
                            setState(() => _uploadProgressObverse = p),
                      ),
                    ),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: _vaultUploadButton(
                      label: '+ Add Reverse',
                      icon: Icons.add_photo_alternate_outlined,
                      progress: _uploadProgressReverse,
                      onTap: () => _onUploadVaultImage(
                        side: 'reverse',
                        field: _F.imageReverse,
                        setProgress: (p) =>
                            setState(() => _uploadProgressReverse = p),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      );
    }

    // -- User has their own photo -- show it ------------------------------------
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding:
                  EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isMicroscope
                    ? Color(0xFFFFC107).withAlpha(30)
                    : _accent.withAlpha(30),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: isMicroscope
                        ? Color(0xFFFFC107)
                        : _accent,
                    width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isMicroscope
                        ? Icons.camera_alt
                        : Icons.photo_outlined,
                    size: 12,
                    color: isMicroscope
                        ? Color(0xFFFFC107)
                        : _accent,
                  ),
                  SizedBox(width: 4),
                  Text(
                    isMicroscope ? 'YOUR SCAN' : 'YOUR PHOTO',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: isMicroscope
                          ? Color(0xFFFFC107)
                          : _accent,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
            ),
            Spacer(),
            _vaultToggleButton('Obverse', _vaultShowObverse, hasObv, () {
              setState(() => _vaultShowObverse = true);
            }),
            SizedBox(width: 6),
            _vaultToggleButton('Reverse', !_vaultShowObverse, hasRev, () {
              setState(() => _vaultShowObverse = false);
            }),
          ],
        ),
        SizedBox(height: 10),

        GestureDetector(
          onTap: hasActive
              ? () => _showImageLightbox(activeUrl,
                    label: showObverse ? 'Obverse' : 'Reverse',
                    isMicroscope: isMicroscope)
              : null,
          child: AnimatedSwitcher(
            duration: Duration(milliseconds: 300),
            child: hasActive
                ? ClipRRect(
                    key: ValueKey(activeUrl),
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      children: [
                        SignedStorageImage(
                          url: activeUrl,
                          width: double.infinity,
                          height: 220,
                          fit: BoxFit.cover,
                          placeholderBuilder: (_) => Container(
                            height: 220,
                            color: Color(0xFFF0F2F6),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: _accent,
                                strokeWidth: 2,
                              ),
                            ),
                          ),
                          errorBuilder: (_) => FutureBuilder<CoinImageResult>(
                            future: fetchRef(),
                            builder: (ctx, refSnap) {
                              final fallbackSel = CoinPicturePicker.select(
                                data,
                                referenceResult: refSnap.data,
                                ignoreUserPhotos: true,
                              );
                              final fbUrl = showObverse
                                  ? (fallbackSel.primaryObverseUrl ?? fallbackSel.primaryReverseUrl ?? '')
                                  : (fallbackSel.primaryReverseUrl ?? fallbackSel.primaryObverseUrl ?? '');
                              if (fbUrl.isNotEmpty && isOwnedStorageUrl(fbUrl)) {
                                return Stack(
                                  children: [
                                    SignedStorageImage(
                                      url: fbUrl,
                                      width: double.infinity,
                                      height: 220,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_) => _vaultPlaceholder(
                                        showObverse ? 'Obverse' : 'Reverse',
                                        isError: true,
                                      ),
                                    ),
                                    Positioned(
                                      top: 8,
                                      left: 8,
                                      child: Container(
                                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          'Reference fallback',
                                          style: TextStyle(fontSize: 10, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              }
                              if (refSnap.connectionState == ConnectionState.waiting) {
                                return Container(
                                  height: 220,
                                  color: Color(0xFFF0F2F6),
                                  child: Center(
                                    child: CircularProgressIndicator(color: _accent, strokeWidth: 2),
                                  ),
                                );
                              }
                              return _vaultPlaceholder(
                                showObverse ? 'Obverse' : 'Reverse',
                                isError: true,
                              );
                            },
                          ),
                        ),
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                                horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.zoom_in,
                                    size: 12, color: Colors.white),
                                SizedBox(width: 3),
                                Text('Enlarge',
                                    style: TextStyle(
                                        fontSize: 10, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : _vaultPlaceholder(showObverse ? 'Obverse' : 'Reverse'),
          ),
        ),

        SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              child: _vaultUploadButton(
                label: hasObv ? 'Replace Obverse' : '+ Obverse',
                icon: hasObv
                    ? Icons.refresh
                    : Icons.add_photo_alternate_outlined,
                progress: _uploadProgressObverse,
                onTap: () => _onUploadVaultImage(
                  side: 'obverse',
                  field: _F.imageObverse,
                  setProgress: (p) =>
                      setState(() => _uploadProgressObverse = p),
                ),
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: _vaultUploadButton(
                label: hasRev ? 'Replace Reverse' : '+ Reverse',
                icon: hasRev
                    ? Icons.refresh
                    : Icons.add_photo_alternate_outlined,
                progress: _uploadProgressReverse,
                onTap: () => _onUploadVaultImage(
                  side: 'reverse',
                  field: _F.imageReverse,
                  setProgress: (p) =>
                      setState(() => _uploadProgressReverse = p),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }


  Widget _vaultToggleButton(
      String label, bool active, bool hasImage, VoidCallback onTap) {
    return GestureDetector(
      onTap: hasImage ? onTap : null,
      child: AnimatedContainer(
        duration: Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? _accent : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: active ? _accent : _border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: active ? Colors.white : (hasImage ? _subtext : _border),
          ),
        ),
      ),
    );
  }

  Widget _vaultPlaceholder(String side, {bool isError = false}) {
    return Container(
      key: ValueKey('placeholder_$side'),
      height: 220,
      width: double.infinity,
      decoration: BoxDecoration(
        color: Color(0xFFF0F2F6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isError ? _red.withAlpha(80) : _border, width: 1.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isError ? Icons.broken_image_outlined : Icons.add_photo_alternate_outlined,
            size: 40,
            color: isError ? _red.withAlpha(120) : _border,
          ),
          SizedBox(height: 8),
          Text(
            isError ? 'Image unavailable' : 'No $side photo yet',
            style: TextStyle(
                fontSize: 12,
                color: isError ? _red.withAlpha(160) : _subtext),
          ),
          if (!isError) ...[
            SizedBox(height: 4),
            Text(
              'Use the button below to upload',
              style: TextStyle(fontSize: 10, color: _subtext.withAlpha(160)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _vaultUploadButton({
    required String label,
    required IconData icon,
    required double? progress,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: progress == null ? onTap : null,
      child: AnimatedContainer(
        duration: Duration(milliseconds: 200),
        padding: EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Color(0xFFF0F2F6),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: _border),
        ),
        child: progress != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 80,
                    child: LinearProgressIndicator(
                      value: progress,
                      backgroundColor: _border,
                      color: _accent,
                      minHeight: 3,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text('${(progress * 100).toInt()}%',
                      style:
                          TextStyle(fontSize: 10, color: _subtext)),
                ],
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: _accent),
                  SizedBox(width: 5),
                  Text(label,
                      style: TextStyle(
                          fontSize: 11,
                          color: _accent,
                          fontWeight: FontWeight.w600)),
                ],
              ),
      ),
    );
  }

  /// Shows a source picker (camera vs. file) then uploads to Firebase Storage.
  /// Firestore is updated with the download URL under the logged-in user's path.
  Future<String?> _onUploadVaultImage({
    required String side,        // 'obverse' | 'reverse'
    required String field,       // Firestore field name
    required void Function(double?) setProgress,
  }) async {
    if (_selectedCoinId == null) return null;

    Uint8List? bytes;
    String ext = 'jpg';

    // On mobile: offer camera vs gallery; on web: use file picker directly.
    final bool isMobile = !identical(0, 0.0) ? false : (Theme.of(context).platform == TargetPlatform.android || Theme.of(context).platform == TargetPlatform.iOS);

    if (isMobile) {
      final source = await showModalBottomSheet<ImageSource>(
        context: context,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
        builder: (_) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(height: 8),
            Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
            SizedBox(height: 16),
            ListTile(leading: Icon(Icons.camera_alt, color: Color(0xFFF63366)), title: Text('Take Photo'), onTap: () => Navigator.pop(context, ImageSource.camera)),
            ListTile(leading: Icon(Icons.photo_library, color: Color(0xFF4C8CDA)),  title: Text('Choose from Gallery'), onTap: () => Navigator.pop(context, ImageSource.gallery)),
            SizedBox(height: 8),
          ]),
        ),
      );
      if (source == null) return null;
      final picked = await ImagePicker().pickImage(source: source, imageQuality: 90, maxWidth: 2000);
      if (picked == null) return null;
      bytes = await picked.readAsBytes();
      ext   = picked.path.split('.').last.toLowerCase();
    } else {
      final result = await FilePicker.pickFiles(type: FileType.image, withData: true, allowMultiple: false);
      if (result == null || result.files.isEmpty) return null;
      final f = result.files.first;
      bytes = f.bytes;
      if (bytes == null) return null;
      ext = f.extension?.toLowerCase() ?? 'jpg';
    }

    setProgress(0.0);
    try {
      // Use per-user storage path so data is isolated
      final userEmail = AuthService.userEmail;
      final storagePath = 'users/$userEmail/coins/${_selectedCoinId!}/$side.$ext';
      final ref = FirebaseStorage.instance.ref(storagePath);

      final task = ref.putData(
        bytes,
        SettableMetadata(contentType: 'image/$ext'),
      );

      task.snapshotEvents.listen((snap) {
        final pct = snap.bytesTransferred / (snap.totalBytes == 0 ? 1 : snap.totalBytes);
        setProgress(pct);
      });

      final snap = await task;
      final url  = 'gs://${snap.ref.bucket}/${snap.ref.fullPath}';

      // Use the currently authenticated user's Firestore path
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userEmail)
          .collection('coins')
          .doc(_selectedCoinId!)
          .update({
        field: url,
        'scan_source': 'manual_upload',
        'scan_date': DateTime.now().toIso8601String(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${side[0].toUpperCase()}${side.substring(1)} photo saved!'),
          backgroundColor: _green,
        ));
        // ── Photo-sharing consent ─────────────────────────────────────────────
        // On the user's very first upload: show a one-time opt-out popup.
        // On subsequent uploads: silently honour their stored preference.
        final firstUpload = await PhotoSharingService.shouldShowConsent();
        bool contributionOptedIn;
        if (firstUpload && mounted) {
          contributionOptedIn = await _showPhotoSharingConsent();
          await PhotoSharingService.saveConsent(optedIn: contributionOptedIn);
        } else {
          contributionOptedIn = await PhotoSharingService.isOptedIn();
        }
        // Tag this coin so the backend can queue it for library review
        if (contributionOptedIn && _selectedCoinId != null) {
          try {
            await FirebaseFirestore.instance
                .collection('users')
                .doc(userEmail)
                .collection('coins')
                .doc(_selectedCoinId!)
                .update({
              'contribute_to_library': true,
              'contribute_side':       side,
              'contribute_queued_at':  DateTime.now().toIso8601String(),
            });
          } catch (_) {
            // Non-fatal — library contribution tag is best-effort
          }
        }
      }
      return url;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Photo upload failed. Please try again.')),
          backgroundColor: _red,
        ));
      }
      return null;
    } finally {
      setProgress(null);
    }
  }

  /// One-time consent dialog for contributing personal coin photos to the
  /// Numista.AI shared reference library.  Returns true = opt in, false = opt out.
  Future<bool> _showPhotoSharingConsent() async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            titlePadding: EdgeInsets.fromLTRB(20, 20, 20, 0),
            title: Row(
              children: [
                Container(
                  padding: EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Color(0xFFF63366).withAlpha(25),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.volunteer_activism,
                      color: Color(0xFFF63366), size: 22),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Help Other Collectors',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: 4),
                Text(
                  'Your photo looks great! 🎉',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                SizedBox(height: 10),
                Text(
                  'Would you like to contribute it to the Numista.AI reference '
                  'library? Other collectors will see it when they view the same '
                  'coin — no personal info is shared.',
                  style: TextStyle(fontSize: 13, height: 1.5),
                ),
                SizedBox(height: 14),
                Container(
                  padding: EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Color(0xFF4CAF50).withAlpha(20),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: Color(0xFF4CAF50).withAlpha(100)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline,
                          color: Color(0xFF388E3C), size: 16),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'You\'ll never be asked this again. '  
                          'Change anytime in Settings → Privacy.',
                          style: TextStyle(
                              fontSize: 11,
                              color: Colors.green.shade800,
                              height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actionsPadding:
                EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('No thanks',
                    style: TextStyle(color: Colors.grey, fontSize: 13)),
              ),
              ElevatedButton.icon(
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: Icon(Icons.check_circle_outline, size: 18),
                label: Text('Yes, Contribute!'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Color(0xFFF63366),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Full-screen image lightbox with tap-anywhere-to-close.
  void _showImageLightbox(String url,
      {required String label, bool isMicroscope = false}) {
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (dialogCtx) => GestureDetector(
        onTap: () => Navigator.pop(dialogCtx),
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Badge
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isMicroscope)
                    Container(
                      margin: EdgeInsets.only(bottom: 8),
                      padding: EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Color(0xFFFFC107).withAlpha(30),
                        borderRadius: BorderRadius.circular(4),
                        border:
                            Border.all(color: Color(0xFFFFC107)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.camera_alt,
                              size: 12, color: Color(0xFFFFC107)),
                          SizedBox(width: 4),
                          Text('YOUR MICROSCOPE SCAN',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFFFC107),
                                  letterSpacing: 0.8)),
                        ],
                      ),
                    ),
                ],
              ),
              // Image
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 5.0,
                  child: SignedStorageImage(
                    url: url,
                    fit: BoxFit.contain,
                    errorBuilder: (_) => Padding(
                      padding: EdgeInsets.all(40),
                      child: Icon(Icons.broken_image_outlined,
                          color: Colors.white30, size: 60),
                    ),
                  ),
                ),
              ),
              SizedBox(height: 12),
              Text('$label  *  Tap anywhere to close',
                  style: TextStyle(
                      color: Colors.white54, fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

}

class _CollectionLoadingSkeleton extends StatelessWidget {
  const _CollectionLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48),
      child: Center(
        key: Key('collection_counts_loading'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            SizedBox(height: 12),
            Text('Loading your collection'),
          ],
        ),
      ),
    );
  }
}

// ── Segmented Tab Selection Control ──────────────────────────────────────────
class MyCollectionSegmentedControl extends StatelessWidget {
  final String selectedTab;
  final ValueChanged<String> onTabChanged;

  const MyCollectionSegmentedControl({
    super.key,
    required this.selectedTab,
    required this.onTabChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? Color(0xFF1E293B) : Color(0xFFE2E8F0);
    final selectedColor = isDark ? Color(0xFF0F172A) : Colors.white;
    final textColor = isDark ? Colors.white70 : Color(0xFF475569);
    final activeTextColor = isDark ? Colors.white : Color(0xFF0F172A);

    final tabs = [
      kCollectionTabAll,
      kCollectionTabCoins,
      kCollectionTabCurrency,
      kCollectionTabOther,
    ];

    final isNarrow = MediaQuery.sizeOf(context).width < 720;

    List<Widget> buildTabButtons() {
      return tabs.map((tab) {
        final isSelected = selectedTab == tab;
        return Semantics(
          button: true,
          selected: isSelected,
          label: tab,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => onTabChanged(tab),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isSelected ? selectedColor : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: Colors.black.withAlpha(20),
                              blurRadius: 4,
                              offset: const Offset(0, 2),
                            )
                          ]
                        : [],
                  ),
                  child: Text(
                    tab,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isSelected ? activeTextColor : textColor,
                      fontSize: 18,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList();
    }

    return Container(
      key: const Key('my_collection_segmented_control'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: isNarrow
          ? Wrap(
              spacing: 6,
              runSpacing: 6,
              children: buildTabButtons(),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: buildTabButtons(),
            ),
    );
  }
}

// ── Unified Portfolio Additions Model ─────────────────────────────────────────
class UnifiedCollectionItem {
  final String title;
  final String category;
  final String emoji;
  final String country;
  final DateTime? dateAdded;
  final double value;
  final bool valueIsAiEstimate;

  /// Full Firestore document data — populated so a tap opens that record
  /// without a second read. Coins and currency both carry it.
  final Map<String, dynamic>? rawData;

  /// The saved WorldItem object — populated for World & Specialty items so the
  /// All-view tap handler can open _WorldItemDetailDialog without re-fetching.
  final WorldItem? worldItem;

  UnifiedCollectionItem({
    required this.title,
    required this.category,
    required this.emoji,
    required this.country,
    this.dateAdded,
    required this.value,
    this.valueIsAiEstimate = false,
    this.rawData,
    this.worldItem,
  });
}

// ── World & Specialty Item Detail Dialog ─────────────────────────────────────
/// Shown when the user taps a World & Specialty card in the All-view recent
/// additions feed. Data comes from the [WorldItem] already cached in the live
/// stream — no extra Firestore read required.
class WorldItemDetailDialog extends StatelessWidget {
  final WorldItem item;
  final void Function(String id)? onDelete;
  const WorldItemDetailDialog({super.key, required this.item, this.onDelete});

  Future<void> _confirmWorldDelete(BuildContext context) async {
    final title = item.name.isNotEmpty
        ? item.name
        : (item.denomination.isNotEmpty ? item.denomination : 'this item');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete item'),
        content: Text('Remove $title from your collection?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            key: const Key('world_item_delete_confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final id = item.id ?? '';
    if (id.isEmpty) return;
    if (onDelete != null) {
      onDelete!(id);
    } else {
      await WorldItemService.delete(id);
    }
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark   = Theme.of(context).brightness == Brightness.dark;
    final kBg      = isDark ? const Color(0xFF0E1117) : const Color(0xFFF1F5F9);
    final kSurface = isDark ? const Color(0xFF1A1D27) : Colors.white;
    final kBorder  = isDark ? const Color(0xFF2D3143) : const Color(0xFFE2E8F0);
    final kText    = isDark ? const Color(0xFFE8EAF0) : const Color(0xFF0F172A);
    final kSubtext = isDark ? const Color(0xFF8B92B4) : const Color(0xFF475569);
    const kAccent  = Color(0xFF4C8CDA);

    Widget imageBox(String? url, String label) {
      return Expanded(
        child: Container(
          height: 120,
          decoration: BoxDecoration(
            color: kBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: kBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: url != null && url.isNotEmpty
              ? Image.network(url, fit: BoxFit.cover,
                  errorBuilder: (ctx, err, st) => Center(
                    child: Text(item.itemCategory.emoji, style: const TextStyle(fontSize: 32)),
                  ))
              : Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(item.itemCategory.emoji, style: const TextStyle(fontSize: 32)),
                      const SizedBox(height: 4),
                      Text(label, style: TextStyle(color: kSubtext, fontSize: 10)),
                    ],
                  ),
                ),
        ),
      );
    }

    Widget chip(String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: kBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: kSubtext, fontSize: 9, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(color: kText, fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ),
      );
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 700),
        decoration: BoxDecoration(
          color: kBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: kSurface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: kAccent.withAlpha(30),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: kAccent.withAlpha(80)),
                    ),
                    child: Text(
                      item.itemCategory.displayLabel,
                      style: const TextStyle(color: kAccent, fontSize: 10, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(Icons.close, color: kSubtext, size: 20),
                  ),
                ],
              ),
            ),

            // ── Body ────────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name.isNotEmpty ? item.name : (item.denomination.isNotEmpty ? item.denomination : 'World Item'),
                      style: TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700, height: 1.3),
                    ),
                    if (item.era.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(item.era, style: TextStyle(color: kSubtext, fontSize: 13)),
                    ],
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        imageBox(item.imageObverse, 'Obverse'),
                        const SizedBox(width: 12),
                        imageBox(item.imageReverse, 'Reverse'),
                      ],
                    ),
                    const SizedBox(height: 16),

                    Text('Details', style: TextStyle(color: kSubtext, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (item.country.isNotEmpty)      chip('Country',      item.country),
                        if (item.denomination.isNotEmpty) chip('Denomination', item.denomination),
                        if (item.material.isNotEmpty)     chip('Material',     item.material),
                        if (item.condition.isNotEmpty)    chip('Condition',    item.condition),
                        if (item.purchasePrice != null)
                          chip('Cost', '\$${item.purchasePrice!.toStringAsFixed(2)}'),
                        if (item.estimatedValue != null)
                          chip('Est. Value', '\$${item.estimatedValue!.toStringAsFixed(2)}'),
                        if (item.storageLocation.isNotEmpty)
                          chip('Location', item.storageLocation),
                      ],
                    ),

                    if (item.aiIdentification.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text('AI Identification', style: TextStyle(color: kSubtext, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: kSurface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: kBorder),
                        ),
                        child: Text(item.aiIdentification, style: TextStyle(color: kText, fontSize: 13, height: 1.4)),
                      ),
                    ],

                    if (item.notes.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text('Notes', style: TextStyle(color: kSubtext, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: kSurface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: kBorder),
                        ),
                        child: Text(item.notes, style: TextStyle(color: kText, fontSize: 13, height: 1.4)),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // ── Footer ──────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('world_item_delete'),
                    onPressed: () => _confirmWorldDelete(context),
                    style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
                    child: const Text('Delete'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: kAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: kBorder),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
                    ),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Interactive AI Collection Report Modal ─────────────────────────────────────
class _GenerateReportDialog extends StatefulWidget {
  final String userEmail;
  const _GenerateReportDialog({required this.userEmail});

  @override
  State<_GenerateReportDialog> createState() => _GenerateReportDialogState();
}

class _GenerateReportDialogState extends State<_GenerateReportDialog> {
  bool _isLoading = true;
  bool _needsStateSelection = false;
  String? _selectedState;
  String? _error;
  EstateReportResult? _result;

  static const _supportedStates = ['NY', 'NC', 'NJ', 'FL', 'CA', 'TX', 'SC'];

  @override
  void initState() {
    super.initState();
    _checkJurisdictionAndStart();
  }

  Future<void> _checkJurisdictionAndStart() async {
    setState(() {
      _isLoading = true;
      _needsStateSelection = false;
      _error = null;
    });

    try {
      final profile = await EstateProfileService.getProfile(widget.userEmail);
      final jur = profile?.jurisdiction.trim().toUpperCase();
      if (jur != null && jur.isNotEmpty && _supportedStates.contains(jur)) {
        _selectedState = jur;
        await _generate(jur);
      } else {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _needsStateSelection = true;
            _selectedState = null;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _needsStateSelection = true;
          _selectedState = null;
        });
      }
    }
  }

  Future<void> _generate(String state) async {
    setState(() {
      _isLoading = true;
      _needsStateSelection = false;
      _error = null;
    });

    try {
      final ownerName = widget.userEmail.isNotEmpty ? widget.userEmail.split('@').first : 'Collection Owner';
      final identity = EphemeralReportIdentity(
        ownerLegalName: ownerName,
        reportDate: intl.DateFormat('yyyy-MM-dd').format(DateTime.now()),
        state: state,
      );

      final result = await EstateReportService.generateReport(
        uid: widget.userEmail,
        identity: identity,
        mode: 'living_inventory',
        state: state,
        includePhotos: true,
      ).timeout(
        const Duration(seconds: 60),
        onTimeout: () => throw Exception('Report generation timed out. Please try again.'),
      );

      if (mounted) {
        setState(() {
          _result = result;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not load data. Please try again.');
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgCard = isDark ? const Color(0xFF161B27) : Colors.white;
    const pink   = Color(0xFFF63366);

    return AlertDialog(
      backgroundColor: bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(Icons.auto_awesome, color: pink),
          const SizedBox(width: 10),
          Text('AI Collection & Inventory Report', style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_isLoading) ...[
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(color: pink),
                      const SizedBox(height: 16),
                      Text('Compiling legal-grade PDF report via Cloud Run...', style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ] else if (_needsStateSelection) ...[
              Text(
                'Please select your legal jurisdiction for estate tax and probate calculations:',
                style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 13),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: _selectedState,
                hint: Text('Select state...', style: TextStyle(color: isDark ? Colors.white54 : const Color(0xFF94A3B8))),
                dropdownColor: bgCard,
                decoration: InputDecoration(
                  labelText: 'State / Jurisdiction',
                  labelStyle: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69)),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: isDark ? Colors.white24 : Colors.grey.shade400),
                  ),
                ),
                style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 14),
                items: _supportedStates
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (val) {
                  setState(() => _selectedState = val);
                },
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _selectedState != null
                    ? () => _generate(_selectedState!)
                    : null,
                icon: const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text('Generate Report'),
                style: ElevatedButton.styleFrom(backgroundColor: pink, foregroundColor: Colors.white),
              ),
            ] else if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0x25F63366), borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, color: pink),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_error!, style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 13))),
                  ],
                ),
              ),
            ] else if (_result != null) ...[
              Text('Your AI Collection Inventory Report has been compiled successfully!', style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 14)),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        await EstateReportService.openPdf(_result!.pdfBytes, 'Numista_AI_Collection_Report.pdf');
                      },
                      icon: const Icon(Icons.picture_as_pdf, size: 18),
                      label: const Text('📄 Open PDF'),
                      style: ElevatedButton.styleFrom(backgroundColor: pink, foregroundColor: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Copy Attorney Portal Link',
                    icon: Icon(Icons.link, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await EstateReportService.copyAttorneyLink(widget.userEmail, _result!.reportId);
                      if (mounted) {
                        messenger.showSnackBar(const SnackBar(content: Text('Attorney Portal link copied to clipboard!'), backgroundColor: pink));
                      }
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (_error != null)
          TextButton(
            onPressed: () {
              if (_selectedState != null) {
                _generate(_selectedState!);
              } else {
                _checkJurisdictionAndStart();
              }
            },
            child: const Text('Retry', style: TextStyle(color: pink)),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Close', style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF5A5C69))),
        ),
      ],
    );
  }
}

// --- Custom Top Scrollbar Track Widget ----------------------------------------
class _TopScrollbarTrackWidget extends StatefulWidget {
  final ScrollController controller;
  final Color accentColor;
  final Color trackColor;

  const _TopScrollbarTrackWidget({
    required this.controller,
    required this.accentColor,
    required this.trackColor,
  });

  @override
  State<_TopScrollbarTrackWidget> createState() => _TopScrollbarTrackWidgetState();
}

class _TopScrollbarTrackWidgetState extends State<_TopScrollbarTrackWidget> {
  double? _dragStartLocalX;
  double? _dragStartScrollOffset;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        // TableView attaches a 2D scroll position. Accessing .position as a
        // 1D ScrollPosition can throw on Flutter web and gray-screen the tab.
        late final double maxExtent;
        late final double viewport;
        late final double offset;
        try {
          if (!widget.controller.hasClients ||
              !widget.controller.position.hasContentDimensions ||
              widget.controller.position.maxScrollExtent <= 0) {
            return const SizedBox.shrink();
          }
          maxExtent = widget.controller.position.maxScrollExtent;
          viewport = widget.controller.position.viewportDimension;
          offset = widget.controller.offset.clamp(0.0, maxExtent);
        } catch (e) {
          debugPrint('Top scrollbar track skipped (2D scroll position): $e');
          return const SizedBox.shrink();
        }

        final double totalContent = maxExtent + viewport;
        final double thumbRatio = (viewport / totalContent).clamp(0.1, 0.9);

        return LayoutBuilder(
          builder: (context, constraints) {
            final double trackWidth = constraints.maxWidth;
            final double thumbWidth = (trackWidth * thumbRatio).clamp(36.0, trackWidth);
            final double maxThumbOffset = trackWidth - thumbWidth;
            final double scrollRatio = maxExtent > 0 ? (offset / maxExtent).clamp(0.0, 1.0) : 0.0;
            final double thumbLeft = scrollRatio * maxThumbOffset;

            return SizedBox(
              height: 24, // 24px hit target for easy mouse / touch interaction
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (details) {
                  _dragStartLocalX = details.localPosition.dx;
                  _dragStartScrollOffset = widget.controller.offset;
                },
                onHorizontalDragUpdate: (details) {
                  if (maxThumbOffset <= 0 || _dragStartLocalX == null || _dragStartScrollOffset == null) return;
                  final double deltaX = details.localPosition.dx - _dragStartLocalX!;
                  final double scrollDelta = (deltaX / maxThumbOffset) * maxExtent;
                  final double targetOffset = (_dragStartScrollOffset! + scrollDelta).clamp(0.0, maxExtent);
                  widget.controller.jumpTo(targetOffset);
                },
                onHorizontalDragEnd: (_) {
                  _dragStartLocalX = null;
                  _dragStartScrollOffset = null;
                },
                onTapDown: (details) {
                  if (maxThumbOffset <= 0) return;
                  final double clickRatio = (details.localPosition.dx - thumbWidth / 2) / maxThumbOffset;
                  final double targetOffset = (clickRatio * maxExtent).clamp(0.0, maxExtent);
                  widget.controller.animateTo(
                    targetOffset,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                  );
                },
                child: Center(
                  child: Container(
                    height: 8, // 8px visual track
                    width: trackWidth,
                    decoration: BoxDecoration(
                      color: widget.trackColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          left: thumbLeft,
                          width: thumbWidth,
                          top: 0,
                          bottom: 0,
                          child: Container(
                            decoration: BoxDecoration(
                              color: widget.accentColor,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// Delegated to production widget CollectionCardImage (NET-780c v2.3)
class _CollectionCardImage extends StatelessWidget {
  final Map<String, dynamic> data;
  const _CollectionCardImage({required this.data});
  @override
  Widget build(BuildContext context) {
    final image = CollectionCardImage(data: data);
    final sold = isSoldItem(data);
    final locked = isLockedItem(data);
    if (!sold && !locked) return image;
    return Stack(children: [
      image,
      Positioned(
        left: 4,
        top: 4,
        child: Container(
          key: Key(sold ? 'sold_badge' : 'locked_badge'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: sold ? Colors.green.shade700 : Colors.amber.shade800,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            sold ? 'SOLD' : 'LOCKED until you upgrade',
            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    ]);
  }
}


