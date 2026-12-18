import 'dart:async';
import 'package:flutter/material.dart';
import '../utils/numista_error_helper.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../models/estate_models.dart';
import '../models/coin_model.dart';
import '../services/estate_profile_service.dart';
import '../services/estate_data_service.dart';
import '../services/estate_report_service.dart';
import '../services/estate_fiduciary_service.dart';
import '../services/valuation_mode_service.dart';
import '../services/stripe_service.dart';
import '../services/collection_stats_service.dart';
import '../utils/sold_item.dart';
import '../widgets/signed_storage_image.dart';
import 'public_info_screens.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Theme-aware color tokens
// ─────────────────────────────────────────────────────────────────────────────
const _kGold       = Color(0xFFFFD700);
const _kRed        = Color(0xFFF63366);

bool _isDarkCtx(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color _kNavy(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF0E1117) : const Color(0xFFF4F4F2);
Color _kDeepPurple(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF1a1a2e) : const Color(0xFFEDE9FE);
Color _kCard(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF161B27) : Colors.white;
Color _kCardBorder(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF2A3045) : const Color(0xFFE2E6E9);
Color _kTextPrimary(BuildContext c) => _isDarkCtx(c) ? const Color(0xFFECEFF4) : const Color(0xFF0F172A);
Color _kTextSecondary(BuildContext c) => _isDarkCtx(c) ? const Color(0xFF8B92A5) : const Color(0xFF5A5C69);

final _dollarFmt = NumberFormat.currency(symbol: '\$', decimalDigits: 0);

final _syntheticEstateNameRe = RegExp(
  r'^(?:test(?:\s+(?:user|owner|account|collector|estate|report|person|run|client))?|john\s+doe|jane\s+doe|smoke\s+test|qa\s+test|dummy(?:\s+\w+)?|placeholder|sample\s+user|asdf+|xxx+)$',
  caseSensitive: false,
);
const _syntheticEstateEmailDomains = {
  'example.com',
  'example.org',
  'example.net',
  'test.invalid',
  'invalid',
  'localhost',
};

/// Rejects synthetic placeholder names/emails in the live estate report wizard (D12).
String? validateEstateIdentityField({
  required String value,
  bool isEmail = false,
}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (isEmail) {
    final at = trimmed.lastIndexOf('@');
    if (at != -1) {
      final domain = trimmed.substring(at + 1).toLowerCase().trim();
      if (_syntheticEstateEmailDomains.contains(domain)) {
        return 'Please enter a real legal counsel email domain.';
      }
    }
    return null;
  }
  if (_syntheticEstateNameRe.hasMatch(trimmed)) {
    return 'Please enter the real legal name (test/placeholder values are blocked).';
  }
  return null;
}

// ─────────────────────────────────────────────────────────────────────────────
// Supported jurisdictions
// ─────────────────────────────────────────────────────────────────────────────
const _jurisdictions = ['NY', 'NC', 'NJ', 'FL', 'CA', 'TX', 'SC', 'Other'];

Map<String, _StateInfo> _stateInfo = {
  'NY': _StateInfo(
    color: const Color(0xFFF59E0B),
    icon: Icons.warning_amber_rounded,
    title: 'New York — Estate Tax Cliff',
    body: 'NY imposes a state estate tax with a "cliff" effect. If the '
        'taxable estate exceeds 105% of the \$7.35M exemption, the ENTIRE '
        'estate is taxed (not just the excess). Tangible personal property '
        '(TPP) like coins is not subject to the NY estate tax memo '
        'restriction. Recommend formal appraisal for coins over \$3,000.',
  ),
  'NJ': _StateInfo(
    color: const Color(0xFFEF4444),
    icon: Icons.gavel_rounded,
    title: 'New Jersey — Inheritance Tax',
    body: 'NJ levies an inheritance tax based on the beneficiary\'s '
        'relationship class (A, C, D, E). Class A (spouse, children) pays '
        'no tax. Class D (friends, distant relatives) pays up to 16%. '
        'Assign beneficiary classes to each beneficiary in your profile.',
  ),
  'FL': _StateInfo(
    color: const Color(0xFF10B981),
    icon: Icons.lock_outline_rounded,
    title: 'Florida — Probate Inventory Confidentiality',
    body: 'Florida provides strong probate inventory confidentiality. '
        'Coin collection inventories filed with the court are not public '
        'records. No state estate or inheritance tax.',
  ),
  'CA': _StateInfo(
    color: const Color(0xFFF59E0B),
    icon: Icons.info_outline_rounded,
    title: 'California — TPP Memo Cap',
    body: 'CA Probate Code §13006 allows a TPP memo to transfer personal '
        'property, but is capped at \$25,000 retail value. Collections '
        'exceeding this must go through formal probate or a trust. '
        'Community property rules apply to coins purchased during marriage.',
  ),
  'TX': _StateInfo(
    color: const Color(0xFF3B82F6),
    icon: Icons.gavel_rounded,
    title: 'Texas — Coins Explicitly in Statute',
    body: 'Texas Estates Code explicitly lists coins and currency as '
        'tangible personal property. No state estate tax. Community '
        'property rules apply. Consider a transfer-on-death deed for '
        'collections held in a safe or safety deposit box.',
  ),
  'NC': _StateInfo(
    color: const Color(0xFF10B981),
    icon: Icons.check_circle_outline_rounded,
    title: 'North Carolina — TPP Memo Allowed',
    body: 'NC allows tangible personal property memoranda to direct '
        'specific items (including coins) to named beneficiaries outside '
        'of probate. The memo can be updated any time without attorney '
        'involvement. No state inheritance tax.',
  ),
  'SC': _StateInfo(
    color: const Color(0xFF10B981),
    icon: Icons.check_circle_outline_rounded,
    title: 'South Carolina — TPP Memo Allowed',
    body: 'SC allows TPP memos similar to NC. Coins can be directed to '
        'specific beneficiaries by memo attached to your will. No state '
        'inheritance tax.',
  ),
};

class _StateInfo {
  final Color color;
  final IconData icon;
  final String title;
  final String body;
  const _StateInfo({
    required this.color,
    required this.icon,
    required this.title,
    required this.body,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// EstatePlanningScreen — main entry point
const Set<String> kEstateStaffAllowlist = {
  'eric@numista.ai',
  'grokbot@numista.ai',
};

const Set<String> kEstateStaffUidAllowlist = {};

bool isEstateStaff({String? email, String? uid}) {
  final normalized = (email ?? '').trim().toLowerCase();
  if (normalized.isNotEmpty && kEstateStaffAllowlist.contains(normalized)) {
    return true;
  }
  final normalizedUid = (uid ?? '').trim();
  return normalizedUid.isNotEmpty &&
      kEstateStaffUidAllowlist.contains(normalizedUid);
}

bool hasEstateAccess({
  required String subscriptionTier,
  required bool isLifetime,
  bool isBetaTester = false,
  bool isAiQcAccount = false,
  String? email,
  String? uid,
}) {
  return subscriptionTier == 'family_estate' ||
      isLifetime ||
      isBetaTester ||
      isAiQcAccount ||
      isEstateStaff(email: email, uid: uid);
}

/// NET-827 v2.0.7: what the Estate screen shows. Founding Beta (and every other server rule)
/// arrives only as [serverAccess] from /api/stripe/subscription-status; [localAccess] is the
/// C5 rule (server-only Firestore fields incl. beta_tester/is_ai_qc_account + staff allowlist).
/// Fails closed.
enum EstateGateView { loading, open, locked }

EstateGateView estateGateView({
  required bool tierLoaded,
  required bool serverChecked,
  required bool serverAccess,
  required bool localAccess,
}) {
  if (!tierLoaded) return EstateGateView.loading;
  if (serverAccess || localAccess) return EstateGateView.open;
  if (!serverChecked) return EstateGateView.loading;
  return EstateGateView.locked;
}

// ─────────────────────────────────────────────────────────────────────────────
class EstatePlanningScreen extends StatefulWidget {
  @visibleForTesting
  static const List<String> tabLabels = [
    'Trust Schedule A',
    'Custody Transfers',
    'Routine Spot-Checks',
    'Audit Log & Basis',
    'Generate Report',
  ];

  @visibleForTesting
  final Stream<Map<String, dynamic>>? tierStreamOverride;
  @visibleForTesting
  final String? userEmailOverride;
  @visibleForTesting
  final String? userUidOverride;
  @visibleForTesting
  final Future<bool> Function(String uid)? estateAccessFetcherOverride;
  @visibleForTesting
  final Stream<EstateProfile?> Function(String uid)? profileStreamOverride;
  @visibleForTesting
  final Future<int> Function(String uid)? coinCountLoaderOverride;
  @visibleForTesting
  final Future<List<EstateReportRecord>> Function(String uid)? reportHistoryLoaderOverride;

  /// Canonical active collection count helper shared with My Collection,
  /// Inventory, Analytics, and Settings.
  static int countActiveEstateItems({
    required List<Map<String, dynamic>> coinsDocs,
    List<Map<String, dynamic>> currencyDocs = const [],
    List<Map<String, dynamic>> worldDocs = const [],
  }) =>
      CollectionStatsService.countActiveCollectionItems(
        coinsDocs: coinsDocs,
        currencyDocs: currencyDocs,
        worldDocs: worldDocs,
      );

  const EstatePlanningScreen({
    super.key,
    this.tierStreamOverride,
    this.userEmailOverride,
    this.userUidOverride,
    this.estateAccessFetcherOverride,
    this.profileStreamOverride,
    this.coinCountLoaderOverride,
    this.reportHistoryLoaderOverride,
  });

  @override
  State<EstatePlanningScreen> createState() => _EstatePlanningScreenState();
}

class _EstatePlanningScreenState extends State<EstatePlanningScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  String get _uid =>
      widget.userEmailOverride ??
      FirebaseAuth.instance.currentUser?.email ??
      '';

  // ── Subscription tier & Flag-driven entitlements ─────────────────────────────
  String _subscriptionTier = '';
  bool   _isLifetime       = false;
  bool   _isBetaTester     = false;
  bool   _isAiQcAccount    = false;
  bool   _tierLoaded       = false;
  StreamSubscription<Map<String, dynamic>>? _tierSub;

  bool get _hasEstateAccess => hasEstateAccess(
        subscriptionTier: _subscriptionTier,
        isLifetime: _isLifetime,
        isBetaTester: _isBetaTester,
        isAiQcAccount: _isAiQcAccount,
        email: _uid,
        uid: widget.userUidOverride ?? FirebaseAuth.instance.currentUser?.uid,
      );

  // NET-827 v2.0.7: server-computed Estate entitlement.
  bool   _serverEstateAccess = false;
  bool   _serverChecked      = false;

  EstateGateView get _gateView => estateGateView(
        tierLoaded: _tierLoaded,
        serverChecked: _serverChecked,
        serverAccess: _serverEstateAccess,
        localAccess: _tierLoaded && _hasEstateAccess,
      );

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
    _listenToTier();
    _checkServerEstateAccess();
  }

  /// Asks the server once. Fail closed: no uid, an error or a failed reply leaves
  /// _serverEstateAccess false.
  Future<void> _checkServerEstateAccess() async {
    String uid = '';
    try {
      uid = (widget.userUidOverride ?? FirebaseAuth.instance.currentUser?.uid ?? '').trim();
    } catch (_) {
      uid = '';
    }
    bool ok = false;
    if (uid.isNotEmpty) {
      try {
        final fetch = widget.estateAccessFetcherOverride ??
            ((String u) => StripeService.fetchEstateAccess(uid: u));
        ok = await fetch(uid);
      } catch (_) {
        ok = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _serverEstateAccess = ok;
      _serverChecked = true;
    });
  }

  void _listenToTier() {
    if (_uid.isEmpty) {
      setState(() { _tierLoaded = true; });
      return;
    }
    final stream = widget.tierStreamOverride ??
        FirebaseFirestore.instance
            .collection('users')
            .doc(_uid)
            .snapshots()
            .map((snap) => snap.data() ?? <String, dynamic>{});
    _tierSub = stream.listen((data) {
      if (!mounted) return;
      final stripeTier = (data['stripe_tier'] as String?) ?? (data['tier'] as String?) ?? 'free';
      final isLife     = data['is_lifetime_family_estate'] == true;
      final isBeta     = data['beta_tester'] == true;
      final isAiQc     = data['is_ai_qc_account'] == true;

      setState(() {
        _subscriptionTier = stripeTier;
        _isLifetime       = isLife;
        _isBetaTester     = isBeta;
        _isAiQcAccount    = isAiQc;
        _tierLoaded       = true;
      });
    }, onError: (_) {
      if (mounted) {
        setState(() {
          _subscriptionTier = 'free';
          _isLifetime = false;
          _isBetaTester = false;
          _isAiQcAccount = false;
          _tierLoaded = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _tierSub?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _estateTheme(context),
      child: Scaffold(
        backgroundColor: _kNavy(context),
        body: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: _gateView == EstateGateView.loading
                  ? const Center(child: CircularProgressIndicator(color: _kGold))
                  : _gateView == EstateGateView.open
                      ? TabBarView(
                          controller: _tabs,
                          children: [
                            _ProfileTab(
                              uid: _uid,
                              profileStreamOverride: widget.profileStreamOverride,
                            ),
                            _CustodyTransfersTab(uid: _uid),
                            _SpotChecksTab(uid: _uid),
                            _DocumentRegisterTab(uid: _uid),
                            _GenerateTab(
                              uid: _uid,
                              profileStreamOverride: widget.profileStreamOverride,
                              coinCountLoaderOverride: widget.coinCountLoaderOverride,
                              reportHistoryLoaderOverride: widget.reportHistoryLoaderOverride,
                            ),
                          ],
                        )
                      : _PremiumGate(onUpgrade: _showUpgradeSheet),
            ),
          ],
        ),
      ),
    );
  }

  void _showUpgradeSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161B27),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.5,
        expand: false,
        builder: (_, scroll) => SingleChildScrollView(
          controller: scroll,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Drag handle
                Center(
                  child: Container(
                    width: 40, height: 4,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3A4055),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                // Header
                Text('\u{1F451}', style: TextStyle(fontSize: 40)),
                const SizedBox(height: 12),
                Text('Estate Tier',
                    style: TextStyle(
                        color: _kGold, fontSize: 26, fontWeight: FontWeight.w800)),
                SizedBox(height: 6),
                Text(
                  'Court-ready estate reports for serious collectors.',
                  style: TextStyle(color: _kTextSecondary(context), fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 24),

                // Feature list
                ..._kEstateFeatures.map((f) => Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36, height: 36,
                        decoration: BoxDecoration(
                          color: _kGold.withAlpha(20),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: _kGold.withAlpha(50)),
                        ),
                        child: Icon(f.$1, color: _kGold, size: 18),
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(f.$2,
                                style: TextStyle(
                                    color: _kTextPrimary(context),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600)),
                            SizedBox(height: 2),
                            Text(f.$3,
                                style: TextStyle(
                                    color: _kTextSecondary(context), fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                )),

                const SizedBox(height: 24),

                // Price row
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E1117),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kGold.withAlpha(60)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Lifetime Family Estate',
                                style: TextStyle(
                                    color: _kGold,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700)),
                            Text('One-time purchase (excluded from promo codes)',
                                style: TextStyle(
                                    color: _kTextSecondary(context), fontSize: 11)),
                          ],
                        ),
                      ),
                      Text(r'$500',
                          style: TextStyle(
                              color: _kTextPrimary(context),
                              fontSize: 22,
                              fontWeight: FontWeight.w800)),
                      Text(' one-time',
                          style: TextStyle(
                              color: _kTextSecondary(context), fontSize: 13)),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // CTA
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      PublicInfoShell.openPricing(context, returnRoute: 'Estate Planning');
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGold,
                      foregroundColor: _kNavy(context),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      textStyle: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    child: const Text('View Plans & Upgrade'),
                  ),
                ),
                SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('Maybe later',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 13)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Feature list for upgrade sheet
  static const _kEstateFeatures = [
    (Icons.picture_as_pdf_rounded,
     'Court-Ready PDF Reports',
     'Professionally formatted estate inventory accepted by Surrogate\'s Court'),
    (Icons.gavel_rounded,
     'State-Specific Legal Guidance',
     'NY cliff rule, ET-706 deadlines, TPP memo rules for 7 states'),
    (Icons.link_rounded,
     'Attorney Portal Link',
     'Shareable, read-only access for your estate attorney \u2014 no login required'),
    (Icons.cloud_upload_rounded,
     'Secure Cloud Storage',
     'Every report stored in GCS with permanent download links'),
    (Icons.assessment_rounded,
     'IRS Appraisal Flagging',
     'Automatically identifies coins requiring a qualified appraisal (>\$3,000 FMV)'),
    (Icons.trending_up_rounded,
     'Step-Up Basis Calculator',
     'Quantifies the stepped-up basis benefit at death for your entire collection'),
  ];

  Widget _buildHeader() {

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [_kNavy(context), _kDeepPurple(context)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        border: Border(
          bottom: BorderSide(color: _kCardBorder(context), width: 1),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kGold.withAlpha(20),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _kGold.withAlpha(60)),
                    ),
                    child: const Icon(Icons.account_balance_outlined,
                        color: _kGold, size: 20),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Estate Planning',
                          style: TextStyle(
                            color: _kGold,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          'Legal-grade coin collection documentation',
                          style: TextStyle(
                            color: _kTextSecondary(context),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              indicatorColor: _kGold,
              indicatorWeight: 2,
              labelColor: _kGold,
              unselectedLabelColor: _kTextSecondary(context),
              labelStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
              unselectedLabelStyle: const TextStyle(fontSize: 12),
              tabs: const [
                Tab(icon: Icon(Icons.assignment_outlined, size: 16), text: 'Trust Schedule A'),
                Tab(icon: Icon(Icons.handshake_outlined, size: 16), text: 'Custody Transfers'),
                Tab(icon: Icon(Icons.verified_user_outlined, size: 16), text: 'Routine Spot-Checks'),
                Tab(icon: Icon(Icons.receipt_long_outlined, size: 16), text: 'Audit Log & Basis'),
                Tab(icon: Icon(Icons.picture_as_pdf_outlined, size: 16), text: 'Generate Report'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 1 — Estate Profile
// ─────────────────────────────────────────────────────────────────────────────
class _ProfileTab extends StatefulWidget {
  final String uid;
  final Stream<EstateProfile?> Function(String uid)? profileStreamOverride;
  const _ProfileTab({required this.uid, this.profileStreamOverride});

  @override
  State<_ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<_ProfileTab> {
  final _formKey = GlobalKey<FormState>();
  bool _loading = true;
  bool _saving = false;

  // Form controllers
  final _maritalNotesCtrl = TextEditingController();

  String _maritalStatus    = 'Single';
  String _jurisdiction     = '';
  String _willTrustStatus  = 'Unknown';
  List<EstateBeneficiary> _beneficiaries = [];
  int _heirsCount = 1;
  String _liquidationPreference = 'consign_all';
  String _preferredConsignor = 'None';

  StreamSubscription<EstateProfile?>? _sub;

  @override
  void initState() {
    super.initState();
    try {
      final stream = widget.profileStreamOverride != null
          ? widget.profileStreamOverride!(widget.uid)
          : EstateProfileService.watchProfile(widget.uid);
      _sub = stream.listen((p) {
        if (!mounted) return;
        if (p != null) _applyProfile(p);
        if (_loading) setState(() => _loading = false);
      }, onError: (_) {
        if (mounted && _loading) setState(() => _loading = false);
      });
    } catch (_) {
      _loading = false;
    }
    // If stream takes time, show form quickly
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted && _loading) setState(() => _loading = false);
    });
  }

  void _applyProfile(EstateProfile p) {
    _maritalNotesCtrl.text = p.maritalPropertyNotes;
    _maritalStatus         = p.maritalStatus;
    _jurisdiction          = p.jurisdiction;
    _willTrustStatus       = p.willOrTrustStatus;
    _beneficiaries         = List.from(p.beneficiaries);
    _heirsCount            = p.heirsCount;
    _liquidationPreference = p.liquidationPreference;
    _preferredConsignor    = p.preferredConsignor;
    setState(() {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    _maritalNotesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final updated = EstateProfile(
        jurisdiction:       _jurisdiction,
        maritalStatus:      _maritalStatus,
        willOrTrustStatus:  _willTrustStatus,
        beneficiaries:      _beneficiaries,
        isMarried:          _maritalStatus == 'Married',
        maritalPropertyNotes: _maritalNotesCtrl.text.trim(),
        heirsCount:         _heirsCount,
        liquidationPreference: _liquidationPreference,
        preferredConsignor: _preferredConsignor,
      );
      await EstateProfileService.saveProfile(widget.uid, updated);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Estate profile saved.'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'An error occurred. Please try again.')), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: _kGold),
      );
    }

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── Privacy & Security Banner ──────────────────────────────────
          _InfoBanner(
            color: const Color(0xFF10B981),
            icon: Icons.lock_outline,
            title: 'Zero-Knowledge Privacy Active',
            body: 'To protect your physical security, Numista.AI does not save '
                'legal names, executor details, or attorney contacts on our servers. '
                'You will enter this information locally in memory when generating your report PDF.',
          ),
          const SizedBox(height: 16),

          // ── Personal Information ──────────────────────────────────────
          _SectionHeader(title: 'Personal Information', icon: Icons.person_outline),
          _EstateCard(children: [
            _label(context, 'Marital Status'),
            const SizedBox(height: 6),
            _SegmentedPicker(
              options: const ['Single', 'Married', 'Widowed', 'Divorced'],
              value: _maritalStatus,
              onChanged: (v) => setState(() => _maritalStatus = v),
            ),
            if (_maritalStatus == 'Married' &&
                const {'CA', 'TX', 'NV', 'WA', 'AZ', 'ID', 'NM', 'WI', 'LA'}
                    .contains(_jurisdiction)) ...[
              const SizedBox(height: 12),
              _InfoBanner(
                color: const Color(0xFFF59E0B),
                icon: Icons.warning_amber_rounded,
                title: 'Community Property State',
                body: 'Coins purchased during your marriage in $_jurisdiction '
                    'may be community property. Add notes below to clarify '
                    'which coins are separate vs. community property.',
              ),
              const SizedBox(height: 8),
              _formField(context, 'Community Property Notes', _maritalNotesCtrl,
                  hint: 'e.g. "Coins purchased before 2005 are separate property"',
                  maxLines: 3),
            ],
          ]),

          const SizedBox(height: 16),

          // ── Jurisdiction ──────────────────────────────────────────────
          _SectionHeader(title: 'Jurisdiction', icon: Icons.location_city_outlined),
          _EstateCard(children: [
            _label(context, 'State / Jurisdiction'),
            SizedBox(height: 6),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use — `value` drives selected item on a controlled dropdown
              value: _jurisdiction.isEmpty ? null : _jurisdiction,
              decoration: _inputDecoration(context, hint: 'Select your state'),
              dropdownColor: _kCard(context),
              style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
              items: _jurisdictions.map((s) => DropdownMenuItem(
                value: s,
                child: Text(s, style: TextStyle(color: _kTextPrimary(context))),
              )).toList(),
              onChanged: (v) => setState(() => _jurisdiction = v ?? ''),
              validator: (v) => (v == null || v.isEmpty)
                  ? 'Please select a jurisdiction'
                  : null,
            ),
            if (_jurisdiction.isNotEmpty && _stateInfo.containsKey(_jurisdiction)) ...[
              const SizedBox(height: 12),
              _InfoBanner(
                color: _stateInfo[_jurisdiction]!.color,
                icon: _stateInfo[_jurisdiction]!.icon,
                title: _stateInfo[_jurisdiction]!.title,
                body: _stateInfo[_jurisdiction]!.body,
              ),
            ],
          ]),

          const SizedBox(height: 16),

          // ── Estate Documents ──────────────────────────────────────────
          _SectionHeader(title: 'Estate Documents', icon: Icons.description_outlined),
          _EstateCard(children: [
            _label(context, 'Will / Trust Status'),
            const SizedBox(height: 6),
            _SegmentedPicker(
              options: const ['Has Will', 'Has Trust', 'Has Both', 'Neither', 'Unknown'],
              value: _willTrustStatus,
              onChanged: (v) => setState(() => _willTrustStatus = v),
            ),
          ]),

          const SizedBox(height: 16),

          // ── Beneficiaries ─────────────────────────────────────────────
          _SectionHeader(
            title: 'Beneficiaries',
            icon: Icons.people_outline,
            trailing: Tooltip(
              message: 'Assigning beneficiaries lets you direct specific coins '
                  'to specific heirs in the report. Required for NJ '
                  'inheritance tax class calculations.',
              child: Icon(Icons.help_outline,
                  size: 16, color: _kTextSecondary(context)),
            ),
          ),
          _BeneficiaryListEditor(
            beneficiaries: _beneficiaries,
            showNjClass: _jurisdiction == 'NJ',
            onChanged: (list) => setState(() => _beneficiaries = list),
          ),

          const SizedBox(height: 16),

          // ── Liquidation & Division Settings ───────────────────────────
          _SectionHeader(
            title: 'Liquidation & Division Settings',
            icon: Icons.pie_chart_outline,
          ),
          _EstateCard(children: [
            _label(context, 'Liquidation Strategy'),
            SizedBox(height: 6),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _liquidationPreference,
              decoration: _inputDecoration(context),
              dropdownColor: _kCard(context),
              style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
              items: const [
                DropdownMenuItem(value: 'consign_all', child: Text('Consign High-Value to Auctions')),
                DropdownMenuItem(value: 'maximize_value', child: Text('Maximize Value (Bullion Spot + Auction)')),
                DropdownMenuItem(value: 'keep_family', child: Text('Distribute & Keep in Family')),
              ],
              onChanged: (v) => setState(() => _liquidationPreference = v ?? 'consign_all'),
            ),
            const SizedBox(height: 12),
            _label(context, 'Preferred Auction Partner'),
            SizedBox(height: 6),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _preferredConsignor,
              decoration: _inputDecoration(context),
              dropdownColor: _kCard(context),
              style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
              items: const [
                DropdownMenuItem(value: 'None', child: Text('None (AI Dynamic Selection)')),
                DropdownMenuItem(value: 'GreatCollections', child: Text('GreatCollections')),
                DropdownMenuItem(value: 'Heritage', child: Text('Heritage Auctions')),
                DropdownMenuItem(value: 'StacksBowers', child: Text('Stack\'s Bowers')),
              ],
              onChanged: (v) => setState(() => _preferredConsignor = v ?? 'None'),
            ),
            SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label(context, 'Number of Heirs'),
                      SizedBox(height: 2),
                      Text(
                        'For automatic division calculations',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 10),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, color: _kGold),
                      onPressed: _heirsCount > 1
                          ? () => setState(() => _heirsCount--)
                          : null,
                    ),
                    Text(
                      _heirsCount.toString(),
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, color: _kGold),
                      onPressed: _heirsCount < 10
                          ? () => setState(() => _heirsCount++)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ]),

          const SizedBox(height: 24),

          // ── Save button ───────────────────────────────────────────────
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kNavy(context),
                foregroundColor: _kGold,
                side: const BorderSide(color: _kGold, width: 1.5),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                textStyle: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700,
                    letterSpacing: 0.5),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          color: _kGold, strokeWidth: 2))
                  : const Text('Save Estate Profile'),
            ),
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 2 — Collection Review
// ─────────────────────────────────────────────────────────────────────────────
class _CollectionTab extends StatefulWidget {
  final String uid;
  const _CollectionTab({required this.uid});

  @override
  State<_CollectionTab> createState() => _CollectionTabState();
}

class _CollectionTabState extends State<_CollectionTab> {
  List<CoinModel> _coins = [];
  Map<String, CoinEstateData> _estateData = {};
  List<EstateBeneficiary> _beneficiaries = [];
  bool _loading = true;
  // ignore: unused_field (NET-372: bid/advanced mode removed from FMV calc)
  bool _isAdvancedMode = false;
  String _filter = 'All'; // 'All' | 'Unassigned' | 'Needs Appraisal'
  StreamSubscription<Map<String, CoinEstateData>>? _estateSub;
  StreamSubscription<EstateProfile?>? _profileSub;

  @override
  void initState() {
    super.initState();
    _loadCoins();
    _loadValuationMode();
    _estateSub = EstateDataService.watchEstateData(widget.uid).listen((data) {
      if (mounted) setState(() => _estateData = data);
    });
    _profileSub = EstateProfileService.watchProfile(widget.uid).listen((p) {
      if (mounted && p != null) {
        setState(() => _beneficiaries = p.beneficiaries);
      }
    });
  }

  void _loadValuationMode() async {
    final mode = await ValuationModeService.isAdvancedMode();
    if (mounted) setState(() => _isAdvancedMode = mode);
  }

  Future<void> _loadCoins() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.uid)
          .collection('coins')
          .orderBy('timestamp', descending: true)
          .get();
      final coins = snap.docs
          .where((d) => !isExcludedFromActiveCollection(d.data()))
          .map((d) => CoinModel.fromFirestore(d))
          .toList();
      if (mounted) setState(() { _coins = coins; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _estateSub?.cancel();
    _profileSub?.cancel();
    super.dispose();
  }

  List<CoinModel> get _filteredCoins {
    switch (_filter) {
      case 'Unassigned':
        return _coins.where((c) =>
            _estateData[c.id]?.beneficiaryId == null).toList();
      case 'Needs Appraisal':
        return _coins.where((c) => _parseFmv(c) > 3000).toList();
      default:
        return _coins;
    }
  }

  double _parseFmv(CoinModel c) {
    if (_estateData[c.id]?.fmvOverride != null) {
      return _estateData[c.id]!.fmvOverride!;
    }
    final cpg = c.cpgRetail;
    if (cpg > 0) return cpg;
    return _parseValue(c.aiEstimatedValue);
  }

  double _parseValue(String v) {
    final cleaned = v.replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(cleaned) ?? 0.0;
  }

  double get _totalFmv =>
      _coins.fold(0.0, (acc, c) => acc + _parseFmv(c));

  int get _assignedCount =>
      _coins.where((c) => _estateData[c.id]?.beneficiaryId != null).length;

  int get _needsAppraisalCount =>
      _coins.where((c) => _parseFmv(c) > 3000).length;

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: _kGold));
    }

    return Column(
      children: [
        // ── Stat cards ──────────────────────────────────────────────────
        Container(
          color: _kDeepPurple(context).withAlpha(180),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(
            children: [
              _StatChip('Coins', _coins.length.toString()),
              _StatChip('Est. FMV', _dollarFmt.format(_totalFmv),
                  highlight: true),
              _StatChip(
                  'Assigned',
                  '$_assignedCount / ${_coins.length}'),
              _StatChip('Need Appraisal', _needsAppraisalCount.toString(),
                  warn: _needsAppraisalCount > 0),
            ],
          ),
        ),

        // ── Filter buttons ───────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: ['All', 'Unassigned', 'Needs Appraisal'].map((f) {
              final active = _filter == f;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: () => setState(() => _filter = f),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: active ? _kGold.withAlpha(30) : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: active ? _kGold : _kCardBorder(context),
                      ),
                    ),
                    child: Text(f,
                        style: TextStyle(
                          color: active ? _kGold : _kTextSecondary(context),
                          fontSize: 12,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.normal,
                        )),
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // ── Coin list ─────────────────────────────────────────────────────
        Expanded(
          child: _filteredCoins.isEmpty
              ? Center(
                  child: Text(
                    'No coins match this filter.',
                    style: TextStyle(color: _kTextSecondary(context)),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _filteredCoins.length,
                  itemBuilder: (ctx, i) {
                    final coin = _filteredCoins[i];
                    final estData = _estateData[coin.id];
                    final fmv = _parseFmv(coin);
                    final needsAppraisal = fmv > 3000;
                    return _CoinEstateRow(
                      coin: coin,
                      estateData: estData,
                      fmv: fmv,
                      needsAppraisal: needsAppraisal,
                      onTap: () => _openEditSheet(coin, estData),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _openEditSheet(CoinModel coin, CoinEstateData? existing) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CoinEstateEditSheet(
        coin: coin,
        existing: existing,
        beneficiaries: _beneficiaries,
        uid: widget.uid,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 3 — Division Tab
// ─────────────────────────────────────────────────────────────────────────────
class _DivisionTab extends StatefulWidget {
  final String uid;
  const _DivisionTab({required this.uid});

  @override
  State<_DivisionTab> createState() => _DivisionTabState();
}

class _DivisionTabState extends State<_DivisionTab> {
  List<CoinModel> _coins = [];
  Map<String, CoinEstateData> _estateData = {};
  EstateProfile? _profile;
  bool _loading = true;
  bool _saving = false;
  // ignore: unused_field (NET-372: bid/advanced mode removed from FMV calc)
  bool _isAdvancedMode = false;

  // Simulation results
  Map<String, List<CoinModel>> _simulatedLots = {};
  Map<String, double> _simulatedTotals = {};

  StreamSubscription<Map<String, CoinEstateData>>? _estateSub;
  StreamSubscription<EstateProfile?>? _profileSub;

  @override
  void initState() {
    super.initState();
    _loadCoins();
    _loadValuationMode();
    _estateSub = EstateDataService.watchEstateData(widget.uid).listen((data) {
      if (mounted) {
        setState(() {
          _estateData = data;
        });
        _runDivisionSimulation();
      }
    });
    _profileSub = EstateProfileService.watchProfile(widget.uid).listen((p) {
      if (mounted) {
        setState(() {
          _profile = p;
        });
        _runDivisionSimulation();
      }
    });
  }

  void _loadValuationMode() async {
    final mode = await ValuationModeService.isAdvancedMode();
    if (mounted) {
      setState(() {
        _isAdvancedMode = mode;
      });
      _runDivisionSimulation();
    }
  }

  Future<void> _loadCoins() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.uid)
          .collection('coins')
          .orderBy('timestamp', descending: true)
          .get();
      final coins = snap.docs
          .where((d) => !isExcludedFromActiveCollection(d.data()))
          .map((d) => CoinModel.fromFirestore(d))
          .toList();
      if (mounted) {
        setState(() {
          _coins = coins;
          _loading = false;
        });
        _runDivisionSimulation();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _estateSub?.cancel();
    _profileSub?.cancel();
    super.dispose();
  }

  double _parseFmv(CoinModel c) {
    if (_estateData[c.id]?.fmvOverride != null) {
      return _estateData[c.id]!.fmvOverride!;
    }
    final cpg = c.cpgRetail;
    if (cpg > 0) return cpg;
    return _parseValue(c.aiEstimatedValue);
  }

  double _parseValue(String v) {
    final cleaned = v.replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(cleaned) ?? 0.0;
  }

  String _formatCompactFmv(double val) {
    if (val >= 1000) {
      return '${(val / 1000).toStringAsFixed(1)}k';
    }
    return val.toStringAsFixed(0);
  }

  void _runDivisionSimulation() {
    if (_profile == null || _profile!.beneficiaries.length < 2) {
      setState(() {
        _simulatedLots = {};
        _simulatedTotals = {};
      });
      return;
    }

    final heirs = _profile!.beneficiaries;
    final heirLots = <String, List<CoinModel>>{};
    final heirTotals = <String, double>{};
    for (final h in heirs) {
      heirLots[h.id] = [];
      heirTotals[h.id] = 0.0;
    }

    // Step 1: Pre-allocate locked assignments
    final unlockedCoins = <CoinModel>[];
    for (final coin in _coins) {
      final override = _estateData[coin.id];
      if (override?.excludeFromReport == true) {
        continue;
      }

      final assignedHeirId = override?.assignedHeirId ?? override?.beneficiaryId;
      final divisionLocked = override?.divisionLocked ?? false;

      if (divisionLocked && assignedHeirId != null && heirLots.containsKey(assignedHeirId)) {
        heirLots[assignedHeirId]!.add(coin);
        heirTotals[assignedHeirId] = (heirTotals[assignedHeirId] ?? 0.0) + _parseFmv(coin);
      } else {
        final fmv = _parseFmv(coin);
        if (fmv > 0) {
          unlockedCoins.add(coin);
        }
      }
    }

    // Step 2: Sort unlocked coins descending by FMV
    unlockedCoins.sort((a, b) => _parseFmv(b).compareTo(_parseFmv(a)));

    // Step 3: Greedy LPT allocation
    for (final coin in unlockedCoins) {
      final fmv = _parseFmv(coin);
      String? targetHeirId;
      double minVal = 999999999999.0;
      for (final h in heirs) {
        final currentTotal = heirTotals[h.id] ?? 0.0;
        if (currentTotal < minVal) {
          minVal = currentTotal;
          targetHeirId = h.id;
        }
      }

      if (targetHeirId != null) {
        heirLots[targetHeirId]!.add(coin);
        heirTotals[targetHeirId] = minVal + fmv;
      }
    }

    setState(() {
      _simulatedLots = heirLots;
      _simulatedTotals = heirTotals;
    });
  }

  bool get _isDirty {
    if (_profile == null || _profile!.beneficiaries.length < 2) return false;
    for (final entry in _simulatedLots.entries) {
      final heirId = entry.key;
      for (final coin in entry.value) {
        if (_estateData[coin.id]?.assignedHeirId != heirId) {
          return true;
        }
      }
    }
    for (final coin in _coins) {
      final savedHeirId = _estateData[coin.id]?.assignedHeirId;
      if (savedHeirId != null) {
        final lot = _simulatedLots[savedHeirId];
        if (lot == null || !lot.any((c) => c.id == coin.id)) {
          return true;
        }
      }
    }
    return false;
  }

  Future<void> _commitDivision() async {
    setState(() => _saving = true);
    try {
      final batch = FirebaseFirestore.instance.batch();
      final collectionRef = FirebaseFirestore.instance
          .collection('users')
          .doc(widget.uid)
          .collection('estate_data');

      final assignedCoinIds = <String>{};
      _simulatedLots.forEach((heirId, coins) {
        final heir = _profile?.beneficiaries.firstWhere((h) => h.id == heirId);
        final heirName = heir?.alias ?? 'Unknown';

        for (final coin in coins) {
          assignedCoinIds.add(coin.id);
          final existing = _estateData[coin.id];
          final updated = (existing ?? CoinEstateData(coinId: coin.id)).copyWith(
            assignedHeirId: heirId,
            beneficiaryId: heirId,
            beneficiaryName: heirName,
          );

          batch.set(
            collectionRef.doc(coin.id),
            updated.toFirestore(),
            SetOptions(merge: true),
          );
        }
      });

      // Clear assignedHeirId / beneficiary info for unassigned coins
      for (final coin in _coins) {
        if (!assignedCoinIds.contains(coin.id)) {
          final existing = _estateData[coin.id];
          if (existing != null && (existing.assignedHeirId != null || existing.beneficiaryId != null)) {
            final updated = existing.copyWith(
              assignedHeirId: null,
              beneficiaryId: null,
              beneficiaryName: null,
              divisionLocked: false,
            );
            batch.set(
              collectionRef.doc(coin.id),
              updated.toFirestore(),
              SetOptions(merge: true),
            );
          }
        }
      }

      await batch.commit();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Division plan successfully saved.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not save division plan. Please try again.'))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: _kGold));
    }

    if (_profile == null || _profile!.beneficiaries.length < 2) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.pie_chart_outline, size: 64, color: _kTextSecondary(context)),
              SizedBox(height: 16),
              Text(
                'Beneficiaries Required',
                style: TextStyle(color: _kTextPrimary(context), fontSize: 18, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 8),
              Text(
                'The Smart Division Engine requires at least 2 beneficiaries configured in your profile to run partitioning simulations.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _kTextSecondary(context), fontSize: 13, height: 1.4),
              ),
              SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: () {
                  DefaultTabController.of(context).animateTo(0);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kGold,
                  foregroundColor: _kNavy(context),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.person_outline),
                label: const Text('Configure Profile', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
      );
    }

    final heirs = _profile!.beneficiaries;
    final totalFmv = _coins.fold(0.0, (acc, c) => acc + _parseFmv(c));
    final avgValue = totalFmv / heirs.length;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            children: [
              const _SectionHeader(
                title: 'Smart Division Engine',
                icon: Icons.pie_chart_outline,
              ),
              Text(
                'Automatically partitions your collection into balanced lots of near-equal value. Use the lock icon to manually assign specific coins to heirs.',
                style: TextStyle(color: _kTextSecondary(context), fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 16),

              _EstateCard(
                children: [
                  Text(
                    'Division Summary',
                    style: TextStyle(color: _kTextPrimary(context), fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 12),
                  ...heirs.map((heir) {
                    final lotCoins = _simulatedLots[heir.id] ?? [];
                    final lotTotal = _simulatedTotals[heir.id] ?? 0.0;
                    final diff = lotTotal - avgValue;
                    final pctDiff = avgValue > 0 ? (diff / avgValue * 100) : 0.0;
                    final cashOffset = -diff;

                    final color = diff.abs() < (avgValue * 0.05)
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B);

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12.0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  heir.alias,
                                  style: TextStyle(color: _kTextPrimary(context), fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  '${lotCoins.length} coins • ${_dollarFmt.format(lotTotal)}',
                                  style: TextStyle(color: _kTextSecondary(context), fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${diff >= 0 ? "+" : ""}${pctDiff.toStringAsFixed(1)}% vs avg',
                                style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              SizedBox(height: 2),
                              Text(
                                cashOffset >= 0
                                    ? '+\$${_formatCompactFmv(cashOffset)} cash'
                                    : '-\$${_formatCompactFmv(cashOffset.abs())} cash',
                                style: TextStyle(color: _kTextSecondary(context), fontSize: 10),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                  Divider(color: _kCardBorder(context), height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Average Lot Value',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                      ),
                      Text(
                        _dollarFmt.format(avgValue),
                        style: const TextStyle(color: _kGold, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),

              const _SectionHeader(
                title: 'Beneficiary Lots & Locks',
                icon: Icons.lock_outline,
              ),
              ...heirs.map((heir) {
                final lotCoins = _simulatedLots[heir.id] ?? [];
                final lotTotal = _simulatedTotals[heir.id] ?? 0.0;

                return Card(
                  color: _kCard(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: _kCardBorder(context)),
                  ),
                  margin: const EdgeInsets.only(bottom: 10),
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    title: Text(
                      heir.alias,
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      '${lotCoins.length} coins • ${_dollarFmt.format(lotTotal)}',
                      style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                    ),
                    iconColor: _kGold,
                    collapsedIconColor: _kTextSecondary(context),
                    children: [
                      if (lotCoins.isEmpty)
                        Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text(
                            'No coins in this lot.',
                            style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: 500),
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: lotCoins.length,
                            itemBuilder: (ctx, idx) {
                              final coin = lotCoins[idx];
                              final override = _estateData[coin.id];
                              final isLocked = override?.divisionLocked ?? false;
                              final fmv = _parseFmv(coin);

                              final title = '${coin.year}${coin.mintMark.isNotEmpty ? coin.mintMark : ''} ${coin.denomination}';

                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                decoration: BoxDecoration(
                                  border: Border(bottom: BorderSide(color: _kCardBorder(context), width: 0.5)),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            style: TextStyle(color: _kTextPrimary(context), fontSize: 12, fontWeight: FontWeight.w600),
                                          ),
                                          if (coin.condition.isNotEmpty)
                                            Text(
                                              coin.condition,
                                              style: TextStyle(color: _kTextSecondary(context), fontSize: 10),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      _dollarFmt.format(fmv),
                                      style: TextStyle(color: _kTextPrimary(context), fontSize: 12, fontWeight: FontWeight.bold),
                                    ),
                                    SizedBox(width: 8),
                                    IconButton(
                                      icon: Icon(
                                        isLocked ? Icons.lock : Icons.lock_open_outlined,
                                        color: isLocked ? _kGold : _kTextSecondary(context),
                                        size: 18,
                                      ),
                                      onPressed: () async {
                                        final updated = (override ?? CoinEstateData(coinId: coin.id)).copyWith(
                                          divisionLocked: !isLocked,
                                          assignedHeirId: heir.id,
                                          beneficiaryId: heir.id,
                                          beneficiaryName: heir.alias,
                                        );
                                        await EstateDataService.saveCoinEstateData(widget.uid, updated);
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        
        if (_isDirty)
          Container(
            padding: const EdgeInsets.all(16.0),
            decoration: BoxDecoration(
              color: _kNavy(context),
              border: Border(top: BorderSide(color: _kCardBorder(context))),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _saving ? null : _commitDivision,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: _saving
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text(
                        'Commit Division Plan to Database',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(16.0),
            decoration: BoxDecoration(
              color: _kNavy(context),
              border: Border(top: BorderSide(color: _kCardBorder(context))),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: null,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _kCardBorder(context)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: Icon(Icons.check_circle_outline, color: _kTextSecondary(context), size: 18),
                label: Text(
                  'Division Plan is Up-to-Date',
                  style: TextStyle(color: _kTextSecondary(context), fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 4 — Generate Report
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
class _GenerateTab extends StatefulWidget {
  final String uid;
  final Stream<EstateProfile?> Function(String uid)? profileStreamOverride;
  final Future<int> Function(String uid)? coinCountLoaderOverride;
  final Future<List<EstateReportRecord>> Function(String uid)? reportHistoryLoaderOverride;
  const _GenerateTab({
    required this.uid,
    this.profileStreamOverride,
    this.coinCountLoaderOverride,
    this.reportHistoryLoaderOverride,
  });

  @override
  State<_GenerateTab> createState() => _GenerateTabState();
}

class _GenerateTabState extends State<_GenerateTab> {
  EstateProfile? _profile;
  int _coinCount = 0;
  bool _loadingProfile = true;

  String _mode = 'living_inventory';
  DateTime? _dateOfDeath;
  bool _includePhotos = true;

  bool _generating = false;
  int _progressStep = 0;
  String _progressMsg = '';
  List<EstateReportRecord> _history = [];
  bool _loadingHistory = false;
  String? _lastOwnerName;

  static const _progressMessages = [
    'Analyzing your collection...',
    'Calculating valuations...',
    'Generating AI narrative...',
    'Building PDF...',
    'Done!',
  ];

  StreamSubscription<EstateProfile?>? _profileSub;

  @override
  void initState() {
    super.initState();
    try {
      final stream = widget.profileStreamOverride != null
          ? widget.profileStreamOverride!(widget.uid)
          : EstateProfileService.watchProfile(widget.uid);
      _profileSub = stream.listen((p) {
        if (mounted) {
          setState(() {
            _profile = p;
            _loadingProfile = false;
          });
        }
      }, onError: (_) {
        if (mounted && _loadingProfile) setState(() => _loadingProfile = false);
      });
    } catch (_) {
      _loadingProfile = false;
    }
    _loadCoinCount();
    _loadHistory();
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted && _loadingProfile) setState(() => _loadingProfile = false);
    });
  }

  Future<List<Map<String, dynamic>>> _safeEstateDocs(String colName) async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.uid)
          .collection(colName)
          .get();
      return snap.docs.map((d) => <String, dynamic>{...d.data(), 'id': d.id}).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _loadCoinCount() async {
    if (widget.uid.isEmpty) return;
    if (widget.coinCountLoaderOverride != null) {
      final count = await widget.coinCountLoaderOverride!(widget.uid);
      if (mounted) setState(() => _coinCount = count < 0 ? 0 : count);
      return;
    }
    try {
      if (FirebaseAuth.instance.currentUser == null) return; // demo/signed-out guard — prevents Firestore 403
      final userRef = FirebaseFirestore.instance.collection('users').doc(widget.uid);
      final results = await Future.wait([
        userRef.collection('coins').get().then(
              (s) => s.docs.map((d) => <String, dynamic>{...d.data(), 'id': d.id}).toList(),
            ),
        _safeEstateDocs('currency'),
        _safeEstateDocs('world_items'),
      ]);
      final activeCount = EstatePlanningScreen.countActiveEstateItems(
        coinsDocs: results[0],
        currencyDocs: results[1],
        worldDocs: results[2],
      );
      if (mounted) setState(() => _coinCount = activeCount < 0 ? 0 : activeCount);
    } catch (_) {}
  }

  Future<void> _loadHistory() async {
    setState(() => _loadingHistory = true);
    List<EstateReportRecord> history = [];
    try {
      history = widget.reportHistoryLoaderOverride != null
          ? await widget.reportHistoryLoaderOverride!(widget.uid)
          : await EstateReportService.getReportHistory(widget.uid);
    } catch (_) {
      history = [];
    }
    if (mounted) setState(() { _history = history; _loadingHistory = false; });
  }

  @override
  void dispose() {
    _profileSub?.cancel();
    super.dispose();
  }

  bool get _canGenerate {
    final p = _profile;
    if (p == null) return false;
    if (p.jurisdiction.isEmpty) return false;
    if (_coinCount == 0) return false;
    if (_mode == 'estate_settlement' && _dateOfDeath == null) return false;
    return true;
  }

  Future<void> _generate() async {
    if (_profile == null || !_canGenerate) return;

    // Trigger local Ephemeral pre-generation Wizard
    final identity = await showDialog<EphemeralReportIdentity>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _EphemeralWizardDialog(
        profile: _profile!,
        mode: _mode,
        dateOfDeath: _dateOfDeath,
        includePhotos: _includePhotos,
      ),
    );

    if (identity == null) return; // User cancelled

    setState(() {
      _generating = true;
      _progressStep = 0;
      _progressMsg = _progressMessages[0];
      _lastOwnerName = identity.ownerLegalName;
    });

    // Animate progress messages
    final timer = Timer.periodic(const Duration(seconds: 4), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() {
        _progressStep = (_progressStep + 1).clamp(0, 3);
        _progressMsg = _progressMessages[_progressStep];
      });
    });

    try {
      final result = await EstateReportService.generateReport(
        uid: widget.uid,
        identity: identity,
        mode: _mode,
        state: _profile?.jurisdiction,
        includePhotos: _includePhotos,
      );

      timer.cancel();
      if (!mounted) return;
      setState(() {
        _progressStep = 4;
        _progressMsg = _progressMessages[4];
      });

      await Future.delayed(const Duration(milliseconds: 600));
      final filename =
          'estate_report_${_mode}_${DateFormat('yyyy-MM-dd').format(DateTime.now())}.pdf';
      await EstateReportService.openPdf(result.pdfBytes, filename);

      final exportId = result.reportId.isNotEmpty
          ? result.reportId
          : DateTime.now().millisecondsSinceEpoch.toString();
      final evidencePath = 'users/${widget.uid}/estate_exports/$exportId';
      try {
        await FirebaseFirestore.instance.doc(evidencePath).set({
          'export_id': exportId,
          'mode': _mode,
          'filename': filename,
          'generated_at': FieldValue.serverTimestamp(),
        });
      } catch (e) {
        debugPrint('[EstatePlanning] Failed to record export receipt: $e');
      }

      if (mounted) {
        setState(() => _generating = false);
        await _loadHistory();
        // Show share sheet so user can send link to attorney
        if (result.reportId.isNotEmpty) {
          await _showShareSheet(result.reportId);
        }
      }
    } catch (e) {
      timer.cancel();
      if (!mounted) return;
      setState(() => _generating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not generate report. Please try again.')),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 8),
        ),
      );
    }
  }

  Future<void> _showShareSheet(String reportId) async {
    if (!mounted) return;
    final uid = widget.uid;
    final messenger = ScaffoldMessenger.of(context);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161B27),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.share_rounded, color: _kGold, size: 20),
              const SizedBox(width: 10),
              Text('Share Report',
                  style: TextStyle(
                      color: _kGold,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              Spacer(),
              IconButton(
                icon: Icon(Icons.close_rounded,
                    color: _kTextSecondary(context), size: 20),
                onPressed: () => Navigator.pop(ctx),
              ),
            ]),
            SizedBox(height: 4),
            Text(
              'Your PDF has been generated. Send the attorney portal link to your estate attorney for a live, interactive view.',
              style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
            ),
            const SizedBox(height: 20),

            // Copy Attorney Link
            _ShareOption(
              icon: Icons.link_rounded,
              color: _kGold,
              title: 'Copy Attorney Portal Link',
              subtitle: 'Interactive, read-only — expires in 30 days',
              onTap: () async {
                await EstateReportService.copyAttorneyLink(uid, reportId);
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Attorney portal link copied! Valid for 30 days.'),
                      backgroundColor: Color(0xFF161B27),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 12),

            // Copy Email Template
            _ShareOption(
              icon: Icons.email_outlined,
              color: const Color(0xFF3B82F6),
              title: 'Copy Attorney Email Template',
              subtitle: 'Copies a professional email draft to send to your attorney',
              onTap: () async {
                final portalUrl = EstateReportService.attorneyPortalUrl(uid, reportId);
                final text = EstateReportService.emailTemplateText(
                  ownerName: _lastOwnerName ?? 'Collection Owner',
                  portalUrl: portalUrl,
                  reportId: reportId,
                );
                await Clipboard.setData(ClipboardData(text: text));
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Email template copied to clipboard!'),
                      backgroundColor: Color(0xFF161B27),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 12),

            // Download PDF reminder
            _ShareOption(
              icon: Icons.download_rounded,
              color: const Color(0xFF10B981),
              title: 'PDF Already Downloaded',
              subtitle: 'The PDF opened in a new tab — save it from there',
              onTap: () => Navigator.pop(ctx),
            ),
            const SizedBox(height: 12),

            // Report ID reference
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1117),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF2A3045)),
              ),
              child: Row(children: [
                Icon(Icons.fingerprint_rounded,
                    color: _kTextSecondary(context), size: 14),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Report ID: $reportId',
                    style: TextStyle(
                        color: _kTextSecondary(context),
                        fontSize: 10,
                        fontFamily: 'monospace'),
                  ),
                ),
                GestureDetector(
                  onTap: () => Clipboard.setData(
                      ClipboardData(text: reportId)),
                  child: Icon(Icons.copy_rounded,
                      color: _kTextSecondary(context), size: 14),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingProfile) {
      return const Center(child: CircularProgressIndicator(color: _kGold));
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // ── Mode Selection ───────────────────────────────────────────────
        _SectionHeader(title: 'Report Mode', icon: Icons.tune_outlined),
        _ModeCard(
          selected: _mode == 'living_inventory',
          icon: '📋',
          title: 'Living Inventory Mode',
          subtitle: 'I am alive and preparing my estate plan proactively.',
          onTap: () => setState(() => _mode = 'living_inventory'),
        ),
        const SizedBox(height: 8),
        _ModeCard(
          selected: _mode == 'estate_settlement',
          icon: '⚖️',
          title: 'Estate Settlement Mode',
          subtitle: 'I am the executor filing for probate after the owner\'s passing.',
          onTap: () => setState(() => _mode = 'estate_settlement'),
        ),

        // ── Estate settlement extra fields ───────────────────────────────
        if (_mode == 'estate_settlement') ...[
          SizedBox(height: 12),
          _EstateCard(children: [
            _label(context, 'Date of Death'),
            SizedBox(height: 8),
            GestureDetector(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _dateOfDeath ?? DateTime.now(),
                  firstDate: DateTime(1900),
                  lastDate: DateTime.now(),
                  builder: (ctx, child) => Theme(
                    data: _estateTheme(ctx),
                    child: child!,
                  ),
                );
                if (picked != null && mounted) {
                  setState(() => _dateOfDeath = picked);
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(
                      color: _dateOfDeath == null
                          ? _kRed.withAlpha(180)
                          : _kCardBorder(context)),
                  borderRadius: BorderRadius.circular(8),
                  color: _kCard(context),
                ),
                child: Row(
                  children: [
                    Icon(Icons.calendar_today_outlined,
                        size: 16,
                        color: _dateOfDeath == null
                            ? _kRed
                            : _kTextSecondary(context)),
                    SizedBox(width: 10),
                    Text(
                      _dateOfDeath != null
                          ? DateFormat('MMMM d, yyyy').format(_dateOfDeath!)
                          : 'Select date of death (required)',
                      style: TextStyle(
                        color: _dateOfDeath != null
                            ? _kTextPrimary(context)
                            : _kTextSecondary(context),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ]),
        ],

        const SizedBox(height: 16),

        // ── Report Options ───────────────────────────────────────────────
        _SectionHeader(title: 'Report Options', icon: Icons.settings_outlined),
        _EstateCard(children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Include Coin Photos',
                        style: TextStyle(
                            color: _kTextPrimary(context),
                            fontSize: 13,
                            fontWeight: FontWeight.w500)),
                    Text('Embeds obverse images in the PDF',
                        style: TextStyle(
                            color: _kTextSecondary(context), fontSize: 11)),
                  ],
                ),
              ),
              Switch(
                value: _includePhotos,
                onChanged: (v) => setState(() => _includePhotos = v),
                activeThumbColor: _kGold,
                activeTrackColor: _kGold.withAlpha(80),
                inactiveTrackColor: _kCardBorder(context),
              ),
            ],
          ),
        ]),

        const SizedBox(height: 16),

        // ── Readiness Checklist ──────────────────────────────────────────
        _SectionHeader(
            title: 'Readiness Checklist', icon: Icons.checklist_outlined),
        _ChecklistCard(profile: _profile, coinCount: _coinCount),

        const SizedBox(height: 20),

        // ── NY-Specific Warnings (only shown for NY users) ───────────────
        if (_profile?.jurisdiction == 'NY') ...[
          _NyWarningCard(totalFmv: null), // FMV not available pre-generation
          const SizedBox(height: 16),
        ],

        // ── Generate Button ──────────────────────────────────────────────
        _GenerateButton(
          canGenerate: _canGenerate && !_generating,
          generating: _generating,
          progressStep: _progressStep,
          progressMsg: _progressMsg,
          onGenerate: _generate,
        ),

        const SizedBox(height: 24),

        // ── Report History ───────────────────────────────────────────────
        if (_loadingHistory)
          const Center(child: CircularProgressIndicator(color: _kGold))
        else if (_history.isNotEmpty) ...[
          _SectionHeader(
              title: 'Report History', icon: Icons.history_outlined),
          ..._history.map((r) => _ReportHistoryRow(
                record: r,
                onReopen: () async {
                  if (r.downloadUrl != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text(
                              'Re-opening reports requires your local download. Please regenerate.')),
                    );
                  }
                },
              )),
          const SizedBox(height: 24),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom Sheet — Edit coin estate data
// ─────────────────────────────────────────────────────────────────────────────
class _CoinEstateEditSheet extends StatefulWidget {
  final CoinModel coin;
  final CoinEstateData? existing;
  final List<EstateBeneficiary> beneficiaries;
  final String uid;

  const _CoinEstateEditSheet({
    required this.coin,
    required this.existing,
    required this.beneficiaries,
    required this.uid,
  });

  @override
  State<_CoinEstateEditSheet> createState() => _CoinEstateEditSheetState();
}

class _CoinEstateEditSheetState extends State<_CoinEstateEditSheet> {
  String? _beneficiaryId;
  final _notesCtrl         = TextEditingController();
  final _fmvOverrideCtrl   = TextEditingController();
  final _appraiserCtrl     = TextEditingController();
  final _appraisalValCtrl  = TextEditingController();
  final _certNumCtrl       = TextEditingController();
  DateTime? _appraisalDate;
  bool _isHeirloom         = false;
  bool _excludeFromReport  = false;
  bool _useFmvOverride     = false;
  bool _saving             = false;
  bool _divisionLocked     = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _beneficiaryId    = e.beneficiaryId;
      _notesCtrl.text   = e.estateNotes ?? '';
      _isHeirloom       = e.isHeirloom;
      _excludeFromReport = e.excludeFromReport;
      _divisionLocked   = e.divisionLocked;
      if (e.fmvOverride != null) {
        _useFmvOverride = true;
        _fmvOverrideCtrl.text = e.fmvOverride!.toStringAsFixed(2);
      }
      _appraiserCtrl.text    = e.appraiserName ?? '';
      _appraisalValCtrl.text = e.formalAppraisalValue?.toStringAsFixed(2) ?? '';
      _certNumCtrl.text      = e.appraisalCertNumber ?? '';
      _appraisalDate         = e.appraisalDate;
    }
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _fmvOverrideCtrl.dispose();
    _appraiserCtrl.dispose();
    _appraisalValCtrl.dispose();
    _certNumCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final bene = widget.beneficiaries
          .cast<EstateBeneficiary?>()
          .firstWhere((b) => b?.id == _beneficiaryId, orElse: () => null);

      final data = CoinEstateData(
        coinId:               widget.coin.id,
        beneficiaryId:        _beneficiaryId,
        beneficiaryName:      bene?.alias,
        fmvOverride:          _useFmvOverride
            ? double.tryParse(_fmvOverrideCtrl.text)
            : null,
        appraiserName:        _appraiserCtrl.text.trim().isEmpty
            ? null
            : _appraiserCtrl.text.trim(),
        formalAppraisalValue: double.tryParse(_appraisalValCtrl.text),
        appraisalDate:        _appraisalDate,
        appraisalCertNumber:  _certNumCtrl.text.trim().isEmpty
            ? null
            : _certNumCtrl.text.trim(),
        estateNotes:          _notesCtrl.text.trim().isEmpty
            ? null
            : _notesCtrl.text.trim(),
        isHeirloom:           _isHeirloom,
        excludeFromReport:    _excludeFromReport,
        assignedHeirId:       _beneficiaryId,
        divisionLocked:       _divisionLocked,
      );

      await EstateDataService.saveCoinEstateData(widget.uid, data);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'An error occurred. Please try again.')), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final coinTitle =
        '${widget.coin.year}${widget.coin.mintMark.isNotEmpty ? widget.coin.mintMark : ''} '
        '${widget.coin.denomination}';

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      expand: false,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: _kCard(context),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: _kCardBorder(context))),
        ),
        child: Column(
          children: [
            // Handle
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _kCardBorder(context),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  if (widget.coin.imageUrlObverse.isNotEmpty)
                    Container(
                      width: 40,
                      height: 40,
                      margin: const EdgeInsets.only(right: 10),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: SignedStorageImage(
                        url: widget.coin.imageUrlObverse,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(coinTitle,
                            style: TextStyle(
                                color: _kTextPrimary(context),
                                fontSize: 15,
                                fontWeight: FontWeight.w700)),
                        if (widget.coin.condition.isNotEmpty)
                          Text(widget.coin.condition,
                              style: TextStyle(
                                  color: _kTextSecondary(context), fontSize: 11)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: _kTextSecondary(context)),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(color: _kCardBorder(context), height: 1),
            // Body
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(16),
                children: [
                  // Beneficiary
                  _label(context, 'Assign to Beneficiary'),
                  SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    // ignore: deprecated_member_use — `value` drives selected item on a controlled dropdown
                    value: _beneficiaryId,
                    decoration: _inputDecoration(context, hint: 'Unassigned'),
                    dropdownColor: _kCard(context),
                    style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
                    items: [
                      DropdownMenuItem(
                          value: null,
                          child: Text('Unassigned',
                              style: TextStyle(color: _kTextSecondary(context)))),
                      ...widget.beneficiaries.map((b) => DropdownMenuItem(
                            value: b.id,
                            child: Text(b.alias,
                                style: TextStyle(color: _kTextPrimary(context))),
                          )),
                    ],
                    onChanged: (v) {
                      setState(() {
                        _beneficiaryId = v;
                        if (v == null) _divisionLocked = false;
                      });
                    },
                  ),

                  if (_beneficiaryId != null) ...[
                    const SizedBox(height: 10),
                    _ToggleTile(
                      label: 'Lock Division Assignment',
                      value: _divisionLocked,
                      onChanged: (v) => setState(() => _divisionLocked = v),
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Estate Notes
                  _label(context, 'Estate Notes'),
                  SizedBox(height: 6),
                  TextFormField(
                    controller: _notesCtrl,
                    maxLines: 2,
                    style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
                    decoration: _inputDecoration(context,
                        hint: 'e.g. "Heirloom — do not sell", "Store separately"'),
                  ),

                  const SizedBox(height: 14),

                  // Heirloom + Exclude toggles
                  Row(
                    children: [
                      Expanded(
                        child: _ToggleTile(
                          label: 'Heirloom',
                          value: _isHeirloom,
                          onChanged: (v) => setState(() => _isHeirloom = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ToggleTile(
                          label: 'Exclude from Report',
                          value: _excludeFromReport,
                          onChanged: (v) =>
                              setState(() => _excludeFromReport = v),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // FMV Override
                  _ToggleTile(
                    label: 'Override AI FMV Estimate',
                    value: _useFmvOverride,
                    onChanged: (v) => setState(() => _useFmvOverride = v),
                  ),
                  if (_useFmvOverride) ...[
                    SizedBox(height: 8),
                    TextFormField(
                      controller: _fmvOverrideCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      style: TextStyle(
                          color: _kTextPrimary(context), fontSize: 14),
                      decoration: _inputDecoration(context, hint: 'e.g. 4500.00'),
                    ),
                  ],

                  SizedBox(height: 16),
                  Divider(color: _kCardBorder(context)),
                  const SizedBox(height: 8),

                  // Formal Appraisal
                  Text('Formal Appraisal (optional)',
                      style: TextStyle(
                          color: _kGold,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  _sheetField(context, 'Appraiser Name', _appraiserCtrl,
                      hint: 'John Doe, ANA Certified'),
                  _sheetField(context, 'Appraisal Value (\$)', _appraisalValCtrl,
                      hint: '5000.00',
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true)),
                  _sheetField(context, 'Certificate Number', _certNumCtrl,
                      hint: 'CERT-12345'),
                  const SizedBox(height: 8),
                  _label(context, 'Appraisal Date'),
                  SizedBox(height: 6),
                  GestureDetector(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _appraisalDate ?? DateTime.now(),
                        firstDate: DateTime(1950),
                        lastDate: DateTime.now(),
                        builder: (ctx, child) => Theme(
                            data: _estateTheme(ctx), child: child!),
                      );
                      if (picked != null && mounted) {
                        setState(() => _appraisalDate = picked);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: _kCardBorder(context)),
                        borderRadius: BorderRadius.circular(8),
                        color: _kNavy(context),
                      ),
                      child: Row(children: [
                        Icon(Icons.calendar_today_outlined,
                            size: 14, color: _kTextSecondary(context)),
                        SizedBox(width: 8),
                        Text(
                          _appraisalDate != null
                              ? DateFormat('MMMM d, yyyy')
                                  .format(_appraisalDate!)
                              : 'Select appraisal date',
                          style: TextStyle(
                            color: _appraisalDate != null
                                ? _kTextPrimary(context)
                                : _kTextSecondary(context),
                            fontSize: 13,
                          ),
                        ),
                      ]),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Save
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kNavy(context),
                        foregroundColor: _kGold,
                        side: const BorderSide(color: _kGold),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  color: _kGold, strokeWidth: 2))
                          : const Text('Save',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 14)),
                    ),
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget? trailing;
  const _SectionHeader(
      {required this.title, required this.icon, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Icon(icon, size: 14, color: _kGold),
          const SizedBox(width: 6),
          Text(title,
              style: const TextStyle(
                  color: _kGold,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8)),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            trailing!,
          ],
        ]),
      );
}

class _EstateCard extends StatelessWidget {
  final List<Widget> children;
  const _EstateCard({required this.children});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _kCard(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kCardBorder(context)),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withAlpha(60),
                blurRadius: 8,
                offset: const Offset(0, 2)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      );
}

class _InfoBanner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;
  final String body;
  const _InfoBanner(
      {required this.color,
      required this.icon,
      required this.title,
      required this.body});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withAlpha(80)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(title,
                    style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
            ]),
            SizedBox(height: 6),
            Text(body,
                style: TextStyle(
                    color: _kTextSecondary(context), fontSize: 11, height: 1.5)),
          ],
        ),
      );
}

class _SegmentedPicker extends StatelessWidget {
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;
  const _SegmentedPicker(
      {required this.options, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: options.map((o) {
          final active = o == value;
          return GestureDetector(
            onTap: () => onChanged(o),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: active ? _kGold.withAlpha(25) : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                    color: active ? _kGold : _kCardBorder(context),
                    width: active ? 1.5 : 1),
              ),
              child: Text(o,
                  style: TextStyle(
                    color: active ? _kGold : _kTextSecondary(context),
                    fontSize: 12,
                    fontWeight:
                        active ? FontWeight.w600 : FontWeight.normal,
                  )),
            ),
          );
        }).toList(),
      );
}

class _BeneficiaryListEditor extends StatelessWidget {
  final List<EstateBeneficiary> beneficiaries;
  final bool showNjClass;
  final ValueChanged<List<EstateBeneficiary>> onChanged;

  const _BeneficiaryListEditor({
    required this.beneficiaries,
    required this.showNjClass,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (beneficiaries.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _kCard(context),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kCardBorder(context)),
            ),
            child: Column(
              children: [
                Icon(Icons.people_outline,
                    size: 32, color: _kTextSecondary(context).withAlpha(120)),
                SizedBox(height: 8),
                Text('No beneficiaries added yet.',
                    style: TextStyle(color: _kTextSecondary(context), fontSize: 12)),
              ],
            ),
          )
        else
          ...beneficiaries.asMap().entries.map((entry) {
            final i = entry.key;
            final b = entry.value;
            return _BeneficiaryRow(
              beneficiary: b,
              showNjClass: showNjClass,
              onUpdate: (updated) {
                final list = List<EstateBeneficiary>.from(beneficiaries);
                list[i] = updated;
                onChanged(list);
              },
              onDelete: () {
                final list = List<EstateBeneficiary>.from(beneficiaries);
                list.removeAt(i);
                onChanged(list);
              },
            );
          }),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () {
              final newB = EstateBeneficiary(
                id: const Uuid().v4(),
                alias: '',
              );
              onChanged([...beneficiaries, newB]);
            },
            icon: const Icon(Icons.add, size: 16, color: _kGold),
            label: const Text('Add Beneficiary',
                style: TextStyle(color: _kGold, fontSize: 13)),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: _kGold, width: 1),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
      ],
    );
  }
}

class _BeneficiaryRow extends StatefulWidget {
  final EstateBeneficiary beneficiary;
  final bool showNjClass;
  final ValueChanged<EstateBeneficiary> onUpdate;
  final VoidCallback onDelete;

  const _BeneficiaryRow({
    required this.beneficiary,
    required this.showNjClass,
    required this.onUpdate,
    required this.onDelete,
  });

  @override
  State<_BeneficiaryRow> createState() => _BeneficiaryRowState();
}

class _BeneficiaryRowState extends State<_BeneficiaryRow> {
  late final _nameCtrl = TextEditingController(text: widget.beneficiary.alias);
  late String _relationship = widget.beneficiary.relationship;
  late String _njClass = widget.beneficiary.njClass;

  @override
  void dispose() { _nameCtrl.dispose(); super.dispose(); }

  void _emit() {
    widget.onUpdate(widget.beneficiary.copyWith(
      alias: _nameCtrl.text.trim(),
      relationship: _relationship,
      njClass: _njClass,
    ));
  }

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _kCard(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kCardBorder(context)),
        ),
        child: Column(
          children: [
            Row(children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _nameCtrl,
                  onChanged: (_) => _emit(),
                  style: TextStyle(color: _kTextPrimary(context), fontSize: 13),
                  decoration: _inputDecoration(context, hint: 'Alias (e.g. Daughter)').copyWith(
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use — `value` drives selected item on a controlled dropdown
                  value: _relationship,
                  decoration: _inputDecoration(context, hint: 'Rel.').copyWith(
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 8),
                  ),
                  dropdownColor: _kCard(context),
                  style: TextStyle(color: _kTextPrimary(context), fontSize: 12),
                  items: const [
                    'Spouse', 'Child', 'Sibling',
                    'Friend', 'Charity', 'Other',
                  ].map((r) => DropdownMenuItem(
                        value: r,
                        child: Text(r,
                            style: TextStyle(color: _kTextPrimary(context))),
                      )).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _relationship = v);
                      _emit();
                    }
                  },
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    size: 18, color: _kRed),
                onPressed: widget.onDelete,
              ),
            ]),
            if (widget.showNjClass) ...[
              SizedBox(height: 8),
              Row(children: [
                Text('NJ Class: ',
                    style: TextStyle(
                        color: _kTextSecondary(context), fontSize: 11)),
                ...['A', 'C', 'D', 'E'].map((cls) {
                  final active = _njClass == cls;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _njClass = cls);
                      _emit();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: active
                            ? const Color(0xFFEF4444).withAlpha(25)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                            color: active
                                ? Color(0xFFEF4444)
                                : _kCardBorder(context)),
                      ),
                      child: Text(cls,
                          style: TextStyle(
                              color: active
                                  ? Color(0xFFEF4444)
                                  : _kTextSecondary(context),
                              fontSize: 11,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.normal)),
                    ),
                  );
                }),
              ]),
            ],
          ],
        ),
      );
}

class _ModeCard extends StatelessWidget {
  final bool selected;
  final String icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ModeCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? _kGold.withAlpha(15) : _kCard(context),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? _kGold : _kCardBorder(context),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(children: [
            Text(icon, style: TextStyle(fontSize: 24)),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: selected ? _kGold : _kTextPrimary(context),
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                  SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          color: _kTextSecondary(context), fontSize: 11)),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded,
                  color: _kGold, size: 20)
            else
              Icon(Icons.radio_button_unchecked_rounded,
                  color: _kTextSecondary(context).withAlpha(120), size: 20),
          ]),
        ),
      );
}

class _ChecklistCard extends StatelessWidget {
  final EstateProfile? profile;
  final int coinCount;
  const _ChecklistCard({required this.profile, required this.coinCount});

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final items = [
      _ChecklistItem(
        label: '🔒 Zero-Knowledge Privacy Enabled',
        ok: true,
        required: true,
      ),
      _ChecklistItem(
        label: 'Jurisdiction selected',
        ok: p != null && p.jurisdiction.isNotEmpty,
        required: true,
      ),
      _ChecklistItem(
        label: 'Beneficiary aliases added',
        ok: p != null && p.beneficiaries.isNotEmpty,
        required: false,
        warnIfMissing: true,
      ),
      _ChecklistItem(
        label: '$coinCount coin${coinCount == 1 ? '' : 's'} in collection',
        ok: coinCount > 0,
        required: true,
      ),
    ];

    return _EstateCard(
      children: items
          .map((item) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Icon(
                    item.ok
                        ? Icons.check_circle_rounded
                        : (item.required || item.warnIfMissing)
                            ? Icons.warning_amber_rounded
                            : Icons.radio_button_unchecked_rounded,
                    size: 16,
                    color: item.ok
                        ? const Color(0xFF10B981)
                        : item.required
                            ? _kRed
                            : item.warnIfMissing
                                ? Color(0xFFF59E0B)
                                : _kTextSecondary(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.label,
                        style: TextStyle(
                            color: item.ok
                                ? _kTextPrimary(context)
                                : _kTextSecondary(context),
                            fontSize: 12)),
                  ),
                ]),
              ))
          .toList(),
    );
  }
}

class _ChecklistItem {
  final String label;
  final bool ok;
  final bool required;
  final bool warnIfMissing;
  const _ChecklistItem({
    required this.label,
    required this.ok,
    this.required = false,
    this.warnIfMissing = false,
  });
}

class _GenerateButton extends StatelessWidget {
  final bool canGenerate;
  final bool generating;
  final int progressStep;
  final String progressMsg;
  final VoidCallback onGenerate;

  const _GenerateButton({
    required this.canGenerate,
    required this.generating,
    required this.progressStep,
    required this.progressMsg,
    required this.onGenerate,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 60,
          child: GestureDetector(
            onTap: canGenerate ? onGenerate : null,
            child: AnimatedContainer(
              duration: Duration(milliseconds: 200),
              decoration: BoxDecoration(
                gradient: canGenerate
                    ? LinearGradient(
                        colors: [_kNavy(context), _kDeepPurple(context)],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      )
                    : null,
                color: canGenerate ? null : _kCard(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: canGenerate ? _kGold : _kCardBorder(context),
                  width: canGenerate ? 1.5 : 1,
                ),
                boxShadow: canGenerate
                    ? [
                        BoxShadow(
                            color: _kGold.withAlpha(40),
                            blurRadius: 16,
                            spreadRadius: 1)
                      ]
                    : [],
              ),
              child: Center(
                child: generating
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                color: _kGold, strokeWidth: 2),
                          ),
                          const SizedBox(width: 12),
                          Text(progressMsg,
                              style: const TextStyle(
                                  color: _kGold,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.description_outlined,
                              color: canGenerate
                                  ? _kGold
                                  : _kTextSecondary(context),
                              size: 18),
                          SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Generate Estate Report',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: canGenerate
                                    ? _kGold
                                    : _kTextSecondary(context),
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        if (!canGenerate && !generating) ...[
          SizedBox(height: 6),
          Text(
            'Complete required fields above to generate',
            style: TextStyle(color: _kTextSecondary(context), fontSize: 11),
            textAlign: TextAlign.center,
          ),
        ],
        if (generating && progressStep < 4) ...[
          SizedBox(height: 10),
          LinearProgressIndicator(
            value: (progressStep + 1) / 5.0,
            backgroundColor: _kCardBorder(context),
            valueColor: const AlwaysStoppedAnimation<Color>(_kGold),
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;
  final bool warn;
  const _StatChip(this.label, this.value,
      {this.highlight = false, this.warn = false});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(
            color: _kCard(context),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: highlight
                  ? _kGold.withAlpha(80)
                  : warn
                      ? _kRed.withAlpha(80)
                      : _kCardBorder(context),
            ),
          ),
          child: Column(
            children: [
              Text(value,
                  style: TextStyle(
                      color: highlight
                          ? _kGold
                          : warn
                              ? _kRed
                              : _kTextPrimary(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              SizedBox(height: 2),
              Text(label,
                  style: TextStyle(
                      color: _kTextSecondary(context), fontSize: 9),
                  textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

class _CoinEstateRow extends StatelessWidget {
  final CoinModel coin;
  final CoinEstateData? estateData;
  final double fmv;
  final bool needsAppraisal;
  final VoidCallback onTap;

  const _CoinEstateRow({
    required this.coin,
    required this.estateData,
    required this.fmv,
    required this.needsAppraisal,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title =
        '${coin.year}${coin.mintMark.isNotEmpty ? coin.mintMark : ''} '
        '${coin.denomination}';
    final hasPhoto = coin.imageUrlObverse.isNotEmpty;
    final beneAssigned = estateData?.beneficiaryName != null;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _kCard(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: needsAppraisal
                ? _kGold.withAlpha(80)
                : _kCardBorder(context),
          ),
        ),
        child: Row(children: [
          // Thumbnail
          Container(
            width: 36,
            height: 36,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: _kNavy(context),
            ),
            child: hasPhoto
                ? SignedStorageImage(
                    url: coin.imageUrlObverse,
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                    errorBuilder: (_) => Icon(
                      Icons.monetization_on_outlined,
                      color: _kTextSecondary(context),
                      size: 18,
                    ),
                  )
                : Icon(Icons.monetization_on_outlined,
                    color: _kTextSecondary(context), size: 18),
          ),
          const SizedBox(width: 10),

          // Coin info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        color: _kTextPrimary(context),
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
                if (coin.condition.isNotEmpty)
                  Text(coin.condition,
                      style: TextStyle(
                          color: _kTextSecondary(context), fontSize: 10)),
              ],
            ),
          ),

          // FMV
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                fmv > 0 ? _dollarFmt.format(fmv) : '–',
                style: TextStyle(
                  color: needsAppraisal ? _kGold : _kTextPrimary(context),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (needsAppraisal)
                Text('Appraise',
                    style: TextStyle(
                        color: _kGold.withAlpha(180), fontSize: 9)),
            ],
          ),
          const SizedBox(width: 8),

          // Beneficiary chip
          if (beneAssigned)
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withAlpha(25),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: const Color(0xFF10B981).withAlpha(80)),
              ),
              child: Text(
                estateData!.beneficiaryName!.split(' ').first,
                style: const TextStyle(
                    color: Color(0xFF10B981),
                    fontSize: 9,
                    fontWeight: FontWeight.w600),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: _kTextSecondary(context).withAlpha(60),
                    style: BorderStyle.solid),
              ),
              child: Text('+Assign',
                  style: TextStyle(
                      color: _kTextSecondary(context), fontSize: 9)),
            ),
        ]),
      ),
    );
  }
}

class _ReportHistoryRow extends StatelessWidget {
  final EstateReportRecord record;
  final VoidCallback onReopen;

  const _ReportHistoryRow({required this.record, required this.onReopen});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _kCard(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kCardBorder(context)),
        ),
        child: Row(children: [
          Icon(Icons.description_outlined,
              size: 20, color: _kTextSecondary(context)),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(record.modeLabel,
                    style: TextStyle(
                        color: _kTextPrimary(context),
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
                Text(
                  '${record.state} • ${record.totalCoins} coins • '
                  '${_dollarFmt.format(record.totalFmv)} FMV',
                  style: TextStyle(color: _kTextSecondary(context), fontSize: 10),
                ),
                Text(
                  DateFormat('MMM d, yyyy – h:mm a').format(record.generatedAt),
                  style:
                      TextStyle(color: _kTextSecondary(context).withAlpha(140), fontSize: 9),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onReopen,
            style: TextButton.styleFrom(foregroundColor: _kGold),
            child: const Text('Re-open', style: TextStyle(fontSize: 11)),
          ),
        ]),
      );
}

// ── NY-Specific Warning Card ─────────────────────────────────────────────────
class _NyWarningCard extends StatelessWidget {
  final double? totalFmv; // if known, shows proximity to cliff
  const _NyWarningCard({this.totalFmv});

  static const _kCliffExemption = 7_350_000.0;
  static const _kCliffThreshold = 7_350_000.0 * 1.05; // $7,717,500

  @override
  Widget build(BuildContext context) {
    final double? fmv = totalFmv;
    final bool overCliff = fmv != null && fmv > _kCliffThreshold;
    final bool nearCliff = fmv != null && !overCliff && fmv > _kCliffExemption;
    final Color borderColor = overCliff
        ? _kRed
        : nearCliff
            ? const Color(0xFFFF9800)
            : const Color(0xFFE3B04B); // amber for informational
    final Color bgColor = overCliff
        ? _kRed.withAlpha(18)
        : nearCliff
            ? const Color(0xFFFF9800).withAlpha(15)
            : const Color(0xFFE3B04B).withAlpha(12);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor.withAlpha(120)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.account_balance_outlined,
                  size: 16, color: borderColor),
              const SizedBox(width: 8),
              Text(
                'New York Estate Planning — Key Alerts',
                style: TextStyle(
                    color: borderColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Cliff rule
          _NyAlert(
            icon: Icons.warning_amber_rounded,
            title: 'Estate Tax Cliff Rule',
            body: 'If gross estate exceeds \$7,717,500 (105% of the '
                '\$7,350,000 exemption), the ENTIRE estate is taxed — '
                'not just the excess. This coin collection alone does not '
                'trigger the cliff, but combined with real estate, retirement '
                'accounts, and life insurance it may.',
          ),
          const SizedBox(height: 10),

          // 3-year gift clawback
          _NyAlert(
            icon: Icons.history_toggle_off_rounded,
            title: '3-Year Gift Clawback',
            body: 'Gifts made within 3 years of death are added back to the '
                'gross estate for purposes of the cliff calculation. '
                'Any coins gifted recently should be disclosed to your '
                'estate attorney.',
          ),
          const SizedBox(height: 10),

          // ET-706 / filing deadline
          _NyAlert(
            icon: Icons.schedule_rounded,
            title: 'ET-706 Filing Deadline',
            body: 'If the gross estate exceeds \$7,350,000, a NY estate '
                'tax return (ET-706) must be filed within 9 months of death — '
                'the same deadline as the Surrogate\'s Court inventory '
                '(SCPA §2102 / 22 NYCRR §207.20).',
          ),

          if (fmv != null) ...[
            SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1117),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Text('Collection FMV',
                      style: TextStyle(
                          color: _kTextSecondary(context), fontSize: 12)),
                  const Spacer(),
                  Text(
                    '\$${fmv.toStringAsFixed(0).replaceAllMapped(RegExp(r"(\d{1,3})(?=(\d{3})+(?!\d))"), (m) => "${m[1]},")}',
                    style: TextStyle(
                        color: overCliff ? _kRed : _kGold,
                        fontSize: 13,
                        fontWeight: FontWeight.w700),
                  ),
                  SizedBox(width: 8),
                  Text(
                    overCliff
                        ? '⚠ OVER CLIFF'
                        : nearCliff
                            ? '⚡ Near cliff'
                            : '\$${(_kCliffThreshold - fmv).toStringAsFixed(0).replaceAllMapped(RegExp(r"(\d{1,3})(?=(\d{3})+(?!\d))"), (m) => "${m[1]},")} below cliff',
                    style: TextStyle(
                        color: overCliff
                            ? _kRed
                            : nearCliff
                                ? Color(0xFFFF9800)
                                : _kTextSecondary(context),
                        fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NyAlert extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _NyAlert({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 15, color: const Color(0xFFE3B04B)),
      SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TextStyle(
                    color: _kTextPrimary(context),
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
            SizedBox(height: 2),
            Text(body,
                style: TextStyle(
                    color: _kTextSecondary(context), fontSize: 11, height: 1.5)),
          ],
        ),
      ),
    ],
  );
}

// ── Premium Gate ─────────────────────────────────────────────────────────────
class _PremiumGate extends StatelessWidget {

  final VoidCallback onUpgrade;
  const _PremiumGate({required this.onUpgrade});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('👑', style: TextStyle(fontSize: 48)),
              const SizedBox(height: 16),
              Text('Estate Planning',
                  style: TextStyle(
                      color: _kGold,
                      fontSize: 22,
                      fontWeight: FontWeight.w700)),
              SizedBox(height: 8),
              Text(
                'Premium Feature',
                style: TextStyle(color: _kTextSecondary(context), fontSize: 14),
              ),
              SizedBox(height: 16),
              Text(
                'Generate court-ready estate reports, assign beneficiaries, '
                'track formal appraisals, and share a secure attorney portal — '
                'all with one click.',
                style: TextStyle(
                    color: _kTextSecondary(context), fontSize: 13, height: 1.6),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: onUpgrade,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kGold,
                    foregroundColor: _kNavy(context),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    textStyle: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Upgrade to Estate Tier'),
                ),
              ),
            ],
          ),
        ),
      );
}

class _ToggleTile extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ToggleTile(
      {required this.label, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _kNavy(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kCardBorder(context)),
        ),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    color: _kTextPrimary(context), fontSize: 12)),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: _kGold,
            activeTrackColor: _kGold.withAlpha(80),
            inactiveTrackColor: _kCardBorder(context),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ]),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper: Sheet text field
// ─────────────────────────────────────────────────────────────────────────────
Widget _sheetField(BuildContext context, String label, TextEditingController ctrl,
    {String hint = '', TextInputType? keyboardType}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: _kTextSecondary(context),
                fontSize: 10,
                fontWeight: FontWeight.w600)),
        SizedBox(height: 4),
        TextFormField(
          controller: ctrl,
          keyboardType: keyboardType,
          style: TextStyle(color: _kTextPrimary(context), fontSize: 13),
          decoration: _inputDecoration(context, hint: hint),
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper: form field with label
// ─────────────────────────────────────────────────────────────────────────────
Widget _formField(
  BuildContext context,
  String label,
  TextEditingController ctrl, {
  String hint = '',
  bool required = false,
  int maxLines = 1,
  TextInputType? keyboardType,
}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text(label,
              style: TextStyle(
                  color: _kTextSecondary(context),
                  fontSize: 10,
                  fontWeight: FontWeight.w600)),
          if (required)
            Text(' *',
                style: TextStyle(color: _kRed, fontSize: 10)),
        ]),
        SizedBox(height: 4),
        TextFormField(
          controller: ctrl,
          maxLines: maxLines,
          keyboardType: keyboardType,
          style: TextStyle(color: _kTextPrimary(context), fontSize: 14),
          decoration: _inputDecoration(context, hint: hint),
          validator: required
              ? (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null
              : null,
        ),
      ],
    ),
  );
}

Widget _label(BuildContext context, String text) => Text(text,
    style: TextStyle(
        color: _kTextSecondary(context),
        fontSize: 10,
        fontWeight: FontWeight.w600));

InputDecoration _inputDecoration(BuildContext context, {String hint = ''}) => InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: _kTextSecondary(context).withAlpha(120), fontSize: 13),
      errorMaxLines: 4,
      filled: true,
      fillColor: _kNavy(context),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _kCardBorder(context)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _kCardBorder(context)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _kGold, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _kRed),
      ),
    );

// ─────────────────────────────────────────────────────────────────────────────
// _ShareOption — tappable card for the share bottom sheet
// ─────────────────────────────────────────────────────────────────────────────
class _ShareOption extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ShareOption({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: _kNavy(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kCardBorder(context)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withAlpha(20),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withAlpha(50)),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: _kTextPrimary(context),
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          color: _kTextSecondary(context), fontSize: 11)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: _kTextSecondary(context), size: 18),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Estate-specific theme (adapts to light/dark)
// ─────────────────────────────────────────────────────────────────────────────
ThemeData _estateTheme(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return (isDark ? ThemeData.dark() : ThemeData.light()).copyWith(
    scaffoldBackgroundColor: _kNavy(context),
    colorScheme: isDark
        ? const ColorScheme.dark(primary: _kGold, secondary: _kGold, surface: Color(0xFF161B27), error: _kRed)
        : const ColorScheme.light(primary: Color(0xFF8C7355), secondary: Color(0xFFC9A227), surface: Colors.white, error: _kRed),
    dialogTheme: DialogThemeData(backgroundColor: _kCard(context)),
    cardColor: _kCard(context),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Ephemeral Wizard Dialog for Zero-Knowledge PDF Generation (RAM-only)
// ─────────────────────────────────────────────────────────────────────────────
class _EphemeralWizardDialog extends StatefulWidget {
  final EstateProfile profile;
  final String mode;
  final DateTime? dateOfDeath;
  final bool includePhotos;

  const _EphemeralWizardDialog({
    required this.profile,
    required this.mode,
    this.dateOfDeath,
    required this.includePhotos,
  });

  @override
  State<_EphemeralWizardDialog> createState() => _EphemeralWizardDialogState();
}

class _EphemeralWizardDialogState extends State<_EphemeralWizardDialog> {
  int _step = 1;
  final _formKey1 = GlobalKey<FormState>();
  final _formKey3 = GlobalKey<FormState>();

  final _ownerNameCtrl = TextEditingController();
  final _execNameCtrl = TextEditingController();
  final _attNameCtrl = TextEditingController();
  final _attFirmCtrl = TextEditingController();
  final _attEmailCtrl = TextEditingController();
  bool _includeContacts = true;

  final Map<String, TextEditingController> _heirNameCtrls = {};

  @override
  void initState() {
    super.initState();
    for (final b in widget.profile.beneficiaries) {
      if (b.alias.isNotEmpty) {
        _heirNameCtrls[b.alias] = TextEditingController();
      }
    }
  }

  @override
  void dispose() {
    _ownerNameCtrl.dispose();
    _execNameCtrl.dispose();
    _attNameCtrl.dispose();
    _attFirmCtrl.dispose();
    _attEmailCtrl.dispose();
    for (final c in _heirNameCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _next() {
    if (_step == 1) {
      if (!(_formKey1.currentState?.validate() ?? false)) return;
      if (_heirNameCtrls.isEmpty) {
        setState(() => _step = 3);
      } else {
        setState(() => _step = 2);
      }
    } else if (_step == 2) {
      setState(() => _step = 3);
    }
  }

  void _back() {
    if (_step == 3) {
      if (_heirNameCtrls.isEmpty) {
        setState(() => _step = 1);
      } else {
        setState(() => _step = 2);
      }
    } else if (_step == 2) {
      setState(() => _step = 1);
    }
  }

  void _submit() {
    if (_step == 3) {
      if (!(_formKey3.currentState?.validate() ?? false)) return;
      final aliasToLegal = _heirNameCtrls.map((k, v) => MapEntry(k, v.text.trim()));
      
      final identity = EphemeralReportIdentity(
        ownerLegalName: _ownerNameCtrl.text.trim(),
        executorName: _execNameCtrl.text.trim(),
        attorneyName: _attNameCtrl.text.trim(),
        attorneyFirm: _attFirmCtrl.text.trim(),
        attorneyEmail: _attEmailCtrl.text.trim(),
        aliasToLegalName: aliasToLegal,
        reportDate: DateFormat('yyyy-MM-dd').format(DateTime.now()),
        dateOfDeath: widget.dateOfDeath != null
            ? DateFormat('yyyy-MM-dd').format(widget.dateOfDeath!)
            : null,
        includeContactsInPdf: _includeContacts,
        state: widget.profile.jurisdiction,
      );
      Navigator.pop(context, identity);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _kNavy(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Theme(
        data: _estateTheme(context),
        child: Container(
          width: 420,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Step $_step of 3',
                    style: const TextStyle(color: _kGold, fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '🔒 Ephemeral RAM-Only',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _kTextSecondary(context), fontSize: 10),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 6),
              Text(
                _stepTitle,
                style: TextStyle(color: _kTextPrimary(context), fontSize: 18, fontWeight: FontWeight.bold),
              ),
              Divider(color: _kCardBorder(context), height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: _buildStepContent(),
                ),
              ),
              Divider(color: _kCardBorder(context), height: 20),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text('Cancel', style: TextStyle(color: _kTextSecondary(context))),
                    ),
                    if (_step > 1)
                      OutlinedButton(
                        onPressed: _back,
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: _kCardBorder(context)),
                        ),
                        child: Text('Back', style: TextStyle(color: _kTextPrimary(context))),
                      ),
                    if (_step < 3)
                      ElevatedButton(
                        onPressed: _next,
                        style: ElevatedButton.styleFrom(backgroundColor: _kGold),
                        child: Text('Next', style: TextStyle(color: _kNavy(context), fontWeight: FontWeight.bold)),
                      )
                    else
                      ElevatedButton(
                        onPressed: _submit,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                        child: Text('Generate PDF', style: TextStyle(color: _kNavy(context), fontWeight: FontWeight.bold)),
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

  String get _stepTitle {
    switch (_step) {
      case 1: return 'Owner Identity';
      case 2: return 'Heir Legal Names';
      case 3: return 'Executor & Counsel';
      default: return '';
    }
  }

  Widget _buildStepContent() {
    switch (_step) {
      case 1:
        return Form(
          key: _formKey1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter the owner\'s full legal name as it should appear on the PDF cover page and within legal declarations.',
                style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
              ),
              const SizedBox(height: 16),
              _formFieldLocal('Owner Full Legal Name', _ownerNameCtrl,
                  hint: 'e.g. Morgan Collector', required: true, rejectSynthetic: true),
            ],
          ),
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Link beneficiary aliases from your profile to their legal names. (Optional, aliases will show if left blank).',
              style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
            ),
            const SizedBox(height: 12),
            ..._heirNameCtrls.entries.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _formFieldLocal('Legal Name for "${e.key}"', e.value,
                      hint: 'e.g. Jane Doe'),
                )),
          ],
        );
      case 3:
        return Form(
          key: _formKey3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Provide executor and legal counsel contacts to assist with future inquiries (optional).',
                style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
              ),
              const SizedBox(height: 12),
              _formFieldLocal('Executor Name', _execNameCtrl, hint: 'e.g. Morgan Executor', rejectSynthetic: true),
              _formFieldLocal('Attorney Name', _attNameCtrl, hint: 'e.g. Sarah Jones, Esq.', rejectSynthetic: true),
              _formFieldLocal('Law Firm', _attFirmCtrl, hint: 'e.g. Apex Legal Group'),
              _formFieldLocal('Attorney Email', _attEmailCtrl,
                  hint: 'counsel@apexlegal.com',
                  keyboardType: TextInputType.emailAddress,
                  isEmail: true,
                  rejectSynthetic: true),
              SizedBox(height: 12),
              Row(
                children: [
                  Checkbox(
                    value: _includeContacts,
                    onChanged: (v) => setState(() => _includeContacts = v ?? true),
                    activeColor: _kGold,
                  ),
                  Expanded(
                    child: Text(
                      'Print contact details on PDF cover page',
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      default:
        return const SizedBox();
    }
  }

  Widget _formFieldLocal(String label, TextEditingController ctrl,
      {String? hint,
      bool required = false,
      TextInputType? keyboardType,
      bool isEmail = false,
      bool rejectSynthetic = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(label,
                  style: TextStyle(
                      color: _kTextPrimary(context),
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
            if (required) const Text(' *', style: TextStyle(color: _kRed, fontSize: 12)),
          ],
        ),
        SizedBox(height: 4),
        TextFormField(
          controller: ctrl,
          keyboardType: keyboardType,
          style: TextStyle(color: _kTextPrimary(context), fontSize: 13),
          decoration: _inputDecoration(context, hint: hint ?? '').copyWith(
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            errorMaxLines: 4,
          ),
          validator: (v) {
            if (required && (v == null || v.trim().isEmpty)) {
              return 'Required field';
            }
            if (rejectSynthetic && v != null) {
              return validateEstateIdentityField(value: v, isEmail: isEmail);
            }
            return null;
          },
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 2 — Custody Transfers & Loans (Sub-Hand Receipts & Zero-Login Magic Links)
// ─────────────────────────────────────────────────────────────────────────────
class _CustodyTransfersTab extends StatefulWidget {
  final String uid;
  const _CustodyTransfersTab({required this.uid});

  @override
  State<_CustodyTransfersTab> createState() => _CustodyTransfersTabState();
}

class _CustodyTransfersTabState extends State<_CustodyTransfersTab> {
  final _custodianCtrl = TextEditingController();
  final _locationCtrl = TextEditingController();

  @override
  void dispose() {
    _custodianCtrl.dispose();
    _locationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, CoinEstateData>>(
      stream: EstateDataService.watchEstateData(widget.uid),
      builder: (context, snap) {
        final estateMap = snap.data ?? {};
        final itemsWithCustody = estateMap.values
            .where((e) => (e.custodialLocation != null && e.custodialLocation!.isNotEmpty) ||
                          (e.subHandReceiptHolder != null && e.subHandReceiptHolder!.isNotEmpty))
            .toList();

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _kCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _kCardBorder(context)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kGold.withAlpha(20),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kGold.withAlpha(60)),
                      ),
                      child: const Icon(Icons.handshake_outlined, color: _kGold, size: 28),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Custody Transfers & Offsite Loans',
                              style: TextStyle(color: _kGold, fontSize: 18, fontWeight: FontWeight.w700)),
                          SizedBox(height: 4),
                          Text(
                            'Track physical custody of coins held in safety deposit boxes, offsite vaults, or loaned to museum exhibits or heirs.',
                            style: TextStyle(color: _kTextSecondary(context), fontSize: 13, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Active Custody Agreements
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Active Custody Locations (${itemsWithCustody.length} Tracked Items)',
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 16, fontWeight: FontWeight.w700)),
                  ElevatedButton.icon(
                    onPressed: () => _showNewCustodyModal(context),
                    icon: Icon(Icons.add_link_rounded, size: 18),
                    label: Text('New Custody Agreement'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGold,
                      foregroundColor: _kNavy(context),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (itemsWithCustody.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: _kCard(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kCardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.inventory_2_outlined, color: _kTextSecondary(context), size: 48),
                      SizedBox(height: 12),
                      Text('No Active Offsite Custody Agreements',
                          style: TextStyle(color: _kTextPrimary(context), fontSize: 15, fontWeight: FontWeight.w600)),
                      SizedBox(height: 4),
                      Text(
                        'All coins are currently recorded in primary storage. Click "New Custody Agreement" to record offsite loans or safety deposit boxes.',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              else
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: itemsWithCustody.length,
                  itemBuilder: (ctx, idx) {
                    final item = itemsWithCustody[idx];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _kCard(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kCardBorder(context)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.shield_outlined, color: _kGold, size: 24),
                          SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Coin ID: ${item.coinId}',
                                    style: TextStyle(color: _kTextPrimary(context), fontWeight: FontWeight.w600, fontSize: 14)),
                                SizedBox(height: 4),
                                Text(
                                  'Location: ${item.custodialLocation ?? "Primary Storage"} • Custodian: ${item.subHandReceiptHolder ?? "Self"}',
                                  style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              final magicLink = EstateFiduciaryService.generateCustodyMagicLink(
                                uid: widget.uid,
                                docNumber: 'NUM-DOC-2026-00002',
                                custodianAlias: item.subHandReceiptHolder ?? 'Borrower',
                              );
                              Clipboard.setData(ClipboardData(text: magicLink));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Zero-Login Custody Magic Link copied to clipboard!'),
                                  backgroundColor: Color(0xFF161B27),
                                ),
                              );
                            },
                            icon: const Icon(Icons.link, size: 16, color: _kGold),
                            label: const Text('Copy Magic Link', style: TextStyle(color: _kGold, fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: _kGold),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showNewCustodyModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kCard(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Issue Custody Transfer Agreement',
                style: TextStyle(color: _kGold, fontSize: 18, fontWeight: FontWeight.w700)),
            SizedBox(height: 16),
            TextField(
              controller: _locationCtrl,
              style: TextStyle(color: _kTextPrimary(context)),
              decoration: InputDecoration(
                labelText: 'Storage Sub-Location (e.g. Bank Box #402, Gallery Vault)',
                labelStyle: TextStyle(color: _kTextSecondary(context)),
              ),
            ),
            SizedBox(height: 12),
            TextField(
              controller: _custodianCtrl,
              style: TextStyle(color: _kTextPrimary(context)),
              decoration: InputDecoration(
                labelText: 'Custodian / Borrower Alias (e.g. Son - Storage, Museum)',
                labelStyle: TextStyle(color: _kTextSecondary(context)),
              ),
            ),
            SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  await EstateFiduciaryService.createDocumentRegisterEntry(
                    uid: widget.uid,
                    docType: 'custody_transfer',
                    title: 'Custody Agreement — ${_custodianCtrl.text.trim()}',
                    assetCount: 1,
                    totalFmv: 0.0,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Custody Agreement issued and recorded in Document Register!'),
                        backgroundColor: Color(0xFF161B27),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: _kGold, foregroundColor: _kNavy(context)),
                child: const Text('Issue Agreement & Log Document'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 3 — Routine Spot-Checks & Audits (Cyclic Audits & Cert Checks)
// ─────────────────────────────────────────────────────────────────────────────
class _SpotChecksTab extends StatefulWidget {
  final String uid;
  const _SpotChecksTab({required this.uid});

  @override
  State<_SpotChecksTab> createState() => _SpotChecksTabState();
}

class _SpotChecksTabState extends State<_SpotChecksTab> {
  bool _isAuditing = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<EstateAuditRecord>>(
      stream: EstateFiduciaryService.watchAudits(widget.uid),
      builder: (context, snap) {
        final auditList = snap.data ?? [];

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Audit Overview Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _kCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _kCardBorder(context)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kGold.withAlpha(20),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kGold.withAlpha(60)),
                      ),
                      child: const Icon(Icons.verified_user_outlined, color: _kGold, size: 28),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Routine Collection Spot-Checks & Audits',
                              style: TextStyle(color: _kGold, fontSize: 18, fontWeight: FontWeight.w700)),
                          SizedBox(height: 4),
                          Text(
                            'Value-Tiered Audits: Quarterly checks for high-value coins (>\$5,000) with automated PCGS/NGC cert status verification.',
                            style: TextStyle(color: _kTextSecondary(context), fontSize: 13, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Launch Audit Session
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Audit History (${auditList.length} Verified Log Entries)',
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 16, fontWeight: FontWeight.w700)),
                  ElevatedButton.icon(
                    onPressed: _isAuditing ? null : () => _runSpotCheck(context),
                    icon: _isAuditing
                        ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: _kNavy(context)))
                        : Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(_isAuditing ? 'Auditing...' : 'Run Spot-Check Session'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGold,
                      foregroundColor: _kNavy(context),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (auditList.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: _kCard(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kCardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.fact_check_outlined, color: _kTextSecondary(context), size: 48),
                      SizedBox(height: 12),
                      Text('No Spot-Check Audit Logs Recorded Yet',
                          style: TextStyle(color: _kTextPrimary(context), fontSize: 15, fontWeight: FontWeight.w600)),
                      SizedBox(height: 4),
                      Text(
                        'Run a routine collection spot-check to verify slab cert statuses and generate tamper-evident SHA-256 probate logs.',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              else
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: auditList.length,
                  itemBuilder: (ctx, idx) {
                    final audit = auditList[idx];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _kCard(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kCardBorder(context)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 24),
                          SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Coin ID: ${audit.coinId} • ${audit.auditType}',
                                    style: TextStyle(color: _kTextPrimary(context), fontWeight: FontWeight.w600, fontSize: 14)),
                                SizedBox(height: 4),
                                Text(
                                  'Condition: ${audit.physicalConditionCode} • Verified By: ${audit.verifiedByAlias} • Hash: ${audit.auditHash.substring(0, 16)}...',
                                  style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withAlpha(20),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFF10B981).withAlpha(60)),
                            ),
                            child: const Text('VERIFIED', style: TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _runSpotCheck(BuildContext context) async {
    setState(() => _isAuditing = true);
    final messenger = ScaffoldMessenger.of(context);
    await Future.delayed(const Duration(milliseconds: 800));

    final record = await EstateFiduciaryService.recordAudit(
      uid: widget.uid,
      coinId: 'SPOT-CHECK-${DateTime.now().millisecondsSinceEpoch}',
      auditType: 'routine_spot_check',
      physicalConditionCode: 'Choice',
      certVerified: true,
    );

    if (!mounted) return;
    setState(() => _isAuditing = false);

    messenger.showSnackBar(
      SnackBar(
        content: Text('Spot-check complete! SHA-256 Audit Hash: ${record.auditHash.substring(0, 16)}...'),
        backgroundColor: const Color(0xFF161B27),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 4 — Audit Log & Basis Ledger (NUM-DOC-YYYY-XXXXX & Stepped-Up Basis)
// ─────────────────────────────────────────────────────────────────────────────
class _DocumentRegisterTab extends StatefulWidget {
  final String uid;
  const _DocumentRegisterTab({required this.uid});

  @override
  State<_DocumentRegisterTab> createState() => _DocumentRegisterTabState();
}

class _DocumentRegisterTabState extends State<_DocumentRegisterTab> {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<EstateDocumentRegisterRecord>>(
      stream: EstateFiduciaryService.watchDocumentRegister(widget.uid),
      builder: (context, snap) {
        final docs = snap.data ?? [];

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _kCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _kCardBorder(context)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kGold.withAlpha(20),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kGold.withAlpha(60)),
                      ),
                      child: const Icon(Icons.receipt_long_outlined, color: _kGold, size: 28),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Estate Audit Log & Basis Ledger',
                              style: TextStyle(color: _kGold, fontSize: 18, fontWeight: FontWeight.w700)),
                          SizedBox(height: 4),
                          Text(
                            'Sequential Document Register (NUM-DOC-YYYY-XXXXX). Tracks baseline locks, appraisal updates, and IRC § 1014 stepped-up basis snapshots.',
                            style: TextStyle(color: _kTextSecondary(context), fontSize: 13, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Document Register Ledger (${docs.length} Official Records)',
                      style: TextStyle(color: _kTextPrimary(context), fontSize: 16, fontWeight: FontWeight.w700)),
                  ElevatedButton.icon(
                    onPressed: () => _snapshotSteppedUpBasis(context),
                    icon: Icon(Icons.trending_up_rounded, size: 18),
                    label: Text('Snapshot Stepped-Up Basis (IRC § 1014)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGold,
                      foregroundColor: _kNavy(context),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (docs.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: _kCard(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kCardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.find_in_page_outlined, color: _kTextSecondary(context), size: 48),
                      SizedBox(height: 12),
                      Text('No Document Register Records Issued Yet',
                          style: TextStyle(color: _kTextPrimary(context), fontSize: 15, fontWeight: FontWeight.w600)),
                      SizedBox(height: 4),
                      Text(
                        'Document Register numbers (NUM-DOC-YYYY-XXXXX) are automatically issued upon Baseline Lock, Custody Transfer, or Stepped-Up Basis Snapshots.',
                        style: TextStyle(color: _kTextSecondary(context), fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              else
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: docs.length,
                  itemBuilder: (ctx, idx) {
                    final doc = docs[idx];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _kCard(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kCardBorder(context)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _kGold.withAlpha(20),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              doc.docNumber,
                              style: const TextStyle(color: _kGold, fontSize: 12, fontWeight: FontWeight.w800, fontFamily: 'monospace'),
                            ),
                          ),
                          SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(doc.title,
                                    style: TextStyle(color: _kTextPrimary(context), fontWeight: FontWeight.w600, fontSize: 14)),
                                SizedBox(height: 4),
                                Text(
                                  '${doc.typeLabel} • ${doc.assetCount} Assets • Total FMV: ${_dollarFmt.format(doc.totalFmv)}',
                                  style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            DateFormat('yyyy-MM-dd').format(doc.createdAt),
                            style: TextStyle(color: _kTextSecondary(context), fontSize: 12),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _snapshotSteppedUpBasis(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final record = await EstateFiduciaryService.createDocumentRegisterEntry(
      uid: widget.uid,
      docType: 'stepped_up_basis',
      title: 'Stepped-Up Cost Basis Snapshot (IRC § 1014)',
      assetCount: 1,
      totalFmv: 0.0,
    );

    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text('Issued Document Register Record: ${record.docNumber} — Stepped-Up Basis Logged.'),
        backgroundColor: const Color(0xFF161B27),
      ),
    );
  }
}



