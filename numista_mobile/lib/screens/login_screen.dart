import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/numista_error_helper.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../constants.dart';
import '../services/auth_service.dart';
import '../services/http_auth_client.dart';
import '../services/guest_seed_service.dart';
import 'privacy_screen.dart';
import 'terms_screen.dart';
import 'public_info_screens.dart';
import '../widgets/auth_gate.dart';
import '../widgets/morgan_owl_avatar.dart';
import '../widgets/sba_vetcert_widgets.dart';
import '../theme/numista_theme.dart';

class LoginScreen extends StatefulWidget {
  final int initialTab;
  final bool showResetForm;
  const LoginScreen({super.key, this.initialTab = 1, this.showResetForm = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {

  late final TabController _tabCtrl;
  // ignore: unused_field
  static const _signInTab = 0; // Tab-index constant (kept for readability)

  // ─── Form controllers ─────────────────────────────────────────────────────
  final _emailCtrl       = TextEditingController();
  final _pinCtrl         = TextEditingController();
  final _nameCtrl        = TextEditingController();
  final _emailCreateCtrl = TextEditingController();
  final _pinCreateCtrl   = TextEditingController();
  final _resetEmailCtrl  = TextEditingController();

  bool _loading          = false;
  bool _pinSignInVisible = false;   // Show/hide on Sign In tab
  bool _pinCreateVisible = false;   // Show/hide on Create Account tab (independent)
  bool _usePasswordSignIn = true;   // SU-4: Default to Password on Sign In tab
  bool _usePasswordCreate = true;   // SU-4: Default to Password on Create Account tab
  late bool _showResetForm;
  bool _termsAccepted    = false;   // Must be true before Create My Vault button enables
  String? _error;
  String? _successMsg;

  final List<String> _pinDigits = List.filled(6, '');
  bool _pinBoxVisible = false;
  final FocusNode _pinKeyboardFocus = FocusNode();

  void _onKeypadDigit(String d) {
    // Re-request focus so physical keyboard continues to work after on-screen keypad tap
    _pinKeyboardFocus.requestFocus();
    final current = _pinCtrl.text;
    if (current.length < 6) {
      final next = current + d;
      _pinCtrl.text = next;
      setState(() {
        for (int i = 0; i < 6; i++) {
          _pinDigits[i] = i < next.length ? next[i] : '';
        }
        _error = null;
      });
    }
  }

  void _onKeypadBackspace() {
    final current = _pinCtrl.text;
    if (current.isNotEmpty) {
      final next = current.substring(0, current.length - 1);
      _pinCtrl.text = next;
      setState(() {
        for (int i = 0; i < 6; i++) {
          _pinDigits[i] = i < next.length ? next[i] : '';
        }
        _error = null;
      });
    }
  }

  // ─── Colour tokens — light/professional theme ────────────────────────────
  static const _bg       = Color(0xFFF0F2F6); // App body gray
  static const _surface  = Colors.white;
  static const _blue     = Color(0xFF1565C0); // Primary blue (matches owl)
  static const _blueSoft = Color(0xFFE3F2FD); // Light blue fills
  static const _text     = Color(0xFF0F172A); // Near-black
  static const _grey     = Color(0xFF94A3B8); // Hint gray
  static const _border   = Color(0xFFCBD5E1); // Input borders
  static const _inputBg  = Color(0xFFF8FAFC); // Input fill
  static const _green    = Color(0xFF16A34A);

  @override
  void initState() {
    super.initState();
    _showResetForm = widget.showResetForm;
    final initialIdx = (widget.initialTab >= 0 && widget.initialTab <= 1) ? widget.initialTab : 0;
    _tabCtrl = TabController(length: 2, vsync: this, initialIndex: initialIdx);
    _tabCtrl.addListener(() {
      if (!_tabCtrl.indexIsChanging) {
        setState(() { _error = null; _successMsg = null; });
      }
    });
    // Rebuild on every keystroke so the strength hint is live
    _pinCreateCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _emailCtrl.dispose();
    _pinCtrl.dispose();
    _nameCtrl.dispose();
    _emailCreateCtrl.dispose();
    _pinCreateCtrl.dispose();
    _resetEmailCtrl.dispose();
    _pinKeyboardFocus.dispose();
    super.dispose();
  }

  // ─── Actions ─────────────────────────────────────────────────────────────
  Future<void> _signIn() async {
    final email      = _emailCtrl.text.trim();
    final credential = _pinCtrl.text.trim();
    if (email.isEmpty || credential.isEmpty) {
      setState(() => _error = _usePasswordSignIn
          ? 'Please enter your email and password.'
          : 'Please enter your email and PIN.');
      return;
    }
    if (!_usePasswordSignIn) {
      if (credential.length != 6 || int.tryParse(credential) == null) {
        setState(() => _error = 'Your PIN must be exactly 6 digits.');
        return;
      }
    } else {
      // Smart detect: 6-digit all-numeric input in password mode = collector meant PIN.
      final looksLikePin = credential.length == 6 && int.tryParse(credential) != null;
      if (looksLikePin) {
        // Heal UI mode so retry failures show PIN UX, not password hints.
        setState(() => _usePasswordSignIn = false);
      } else if (credential.length < 8) {
        setState(() => _error = 'Password must be at least 8 characters.');
        return;
      }
    }
    GuestSeedService.deactivateBrowseDemo();
    setState(() { _loading = true; _error = null; });
    final result = await AuthService.signIn(email, credential,
        passwordMode: _usePasswordSignIn);
    if (mounted) {
      setState(() { _loading = false; _error = result.error; });
      if (result.error == null) TextInput.finishAutofillContext(shouldSave: true);
    }
  }

  Future<void> _createAccount() async {
    final email      = _emailCreateCtrl.text.trim();
    final name       = _nameCtrl.text.trim();
    final credential = _pinCreateCtrl.text.trim();
    if (email.isEmpty || credential.isEmpty) {
      setState(() => _error = _usePasswordCreate
          ? 'Please fill in your email and choose a password.'
          : 'Please fill in your email and choose a PIN.');
      return;
    }
    if (!_usePasswordCreate) {
      if (credential.length != 6 || int.tryParse(credential) == null) {
        setState(() => _error = 'PIN must be exactly 6 digits (numbers only).');
        return;
      }
    } else {
      // Smart detect: 6-digit all-numeric input in password mode = collector meant PIN.
      final looksLikePin = credential.length == 6 && int.tryParse(credential) != null;
      if (looksLikePin) {
        // Heal UI mode so retry failures show PIN UX, not password hints.
        setState(() => _usePasswordCreate = false);
      } else if (credential.length < 8) {
        setState(() => _error = 'Password must be at least 8 characters.');
        return;
      }
    }
    if (!_termsAccepted) {
      setState(() => _error = 'Please accept the Terms of Use and Privacy Policy to continue.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    final result = await AuthService.createAccount(
        email, name.isEmpty ? email.split('@').first : name, credential);
    if (mounted) {
      setState(() { _loading = false; _error = result.error; });
      if (result.error == null) TextInput.finishAutofillContext(shouldSave: true);
    }
  }

  Future<void> _googleSignIn() async {
    GuestSeedService.deactivateBrowseDemo(); // same clearance as _signIn
    setState(() { _loading = true; _error = null; });
    final result = await AuthService.signInWithGoogle();
    if (mounted) setState(() { _loading = false; _error = result.error; });
  }

  Future<void> _browseDemo() async {
    setState(() => _loading = true);
    await GuestSeedService.activateBrowseDemo();
    if (mounted) {
      setState(() => _loading = false);
      // Navigate directly to the app in demo mode (no Firebase auth needed)
      AuthGate.navigateTo(context, isDemo: true);
    }
  }

  Future<void> _sendResetLink() async {
    final email = _resetEmailCtrl.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Please enter your email address.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    final result = await AuthService.resetCredential(email);
    if (mounted) {
      setState(() {
        _loading    = false;
        _error      = result.error;
        _successMsg = result.message;
        if (result.ok) _showResetForm = false;
      });
    }
  }

  // ─── Build ───────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          // Wide screen (tablet / desktop): side-by-side panels (SU-7: full-height brand panel & compact card padding)
          if (constraints.maxWidth >= 800) {
            final isDesktop1024 = constraints.maxWidth >= 1024;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: isDesktop1024 ? 1 : 5, child: _buildBrandPanel()),
                Expanded(
                  flex: isDesktop1024 ? 1 : 4,
                  child: Container(
                    color: _surface,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.symmetric(
                          horizontal: isDesktop1024 ? 10 : 24,
                          vertical: isDesktop1024 ? 8 : 12,
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: isDesktop1024 ? 520 : 440),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isDesktop1024 ? 12 : 20,
                              vertical: isDesktop1024 ? 10 : 16,
                            ),
                            decoration: BoxDecoration(
                              color: _surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: _border),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF0F172A).withAlpha(12),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: _showResetForm
                                ? _buildResetForm()
                                : _buildAuthForm(isDesktop1024: isDesktop1024),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          // Narrow screen (phone): stacked layout
          return Container(
            color: _surface,
            child: SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    // ── Compact mobile header ──────────────────────────────
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFF0F4FA), Color(0xFFE8EFF8)],
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _buildBrandMedallion(40),
                          const SizedBox(width: 12),
                          const Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'NUMISTA.AI',
                                  style: TextStyle(
                                    color: _text,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                                Text(
                                  'AI-Powered Coin Collection Manager',
                                  style: TextStyle(
                                    color: Color(0xFF334155),
                                    fontSize: NumistaTheme.textLg,
                                    height: 1.25,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Independent platform — not affiliated with Numista.com',
                                  style: TextStyle(
                                    color: Color(0xFF334155),
                                    fontSize: NumistaTheme.textLg,
                                    height: 1.25,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // ── SBA VetCert Trust Block (2nd in reading order — strictly above auth form) ──
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: SbaVetCertTrustBlock(
                        onAboutTap: () => _openPublicRoute('/about'),
                      ),
                    ),

                    // ── Auth form (mini stats strip placed below auth actions & above footer) ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: _showResetForm
                          ? _buildResetForm()
                          : _buildAuthForm(showNarrowMiniStats: true),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }


  // ─── Left Brand Panel ─────────────────────────────────────────────────────
  Widget _buildBrandPanel() {
    return Container(
      height: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF0F4FA), Color(0xFFE8EFF8)],
        ),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Logo medallion
            _buildBrandMedallion(64),
            const SizedBox(height: 12),

            // Headline
            const Text(
              'NUMISTA.AI',
              style: TextStyle(
                color: _text,
                fontSize: 36,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.8,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'AI-Powered Coin Collection Manager',
              style: TextStyle(color: Color(0xFF334155), fontSize: NumistaTheme.textLg),
            ),
            const SizedBox(height: 4),
            // SU-8: Visible non-affiliation disclaimer near logo
            const Text(
              'Independent platform — not affiliated with Numista.com',
              style: TextStyle(color: Color(0xFF334155), fontSize: NumistaTheme.textLg, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 12),

            // SBA VetCert Trust Block (2nd in reading order)
            SbaVetCertTrustBlock(
              onAboutTap: () => _openPublicRoute('/about'),
            ),
            const SizedBox(height: 16),

            // Feature bullets
            ...const [
              (
                Icon(Icons.auto_graph_rounded, color: Color(0xFF1D4F91), size: 20),
                'AI-estimated values for every coin in your collection',
              ),
              (
                Icon(Icons.collections_bookmark_outlined, color: Color(0xFF1D4F91), size: 20),
                'Organize thousands of coins instantly',
              ),
              (
                Icon(Icons.verified_user_outlined, color: Color(0xFF1D4F91), size: 20),
                'Estate documentation, reports, and lateral transfer',
              ),
              (
                MorganOwlAvatar(size: 26),
                'Morgan AI numismatic assistant — research any coin',
              ),
              (
                Icon(Icons.how_to_vote_outlined, color: Color(0xFF1D4F91), size: 20),
                'Human AI Trainer Review Board — community-powered accuracy',
              ),
            ].map((f) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _blueSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(child: f.$1),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        f.$2,
                        style: const TextStyle(color: _text, fontSize: NumistaTheme.textLg, height: 1.35),
                      ),
                    ),
                  ),
                ],
              ),
            )),

            const SizedBox(height: 24),

            // Stats strip
            Container(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
                boxShadow: [
                  BoxShadow(color: Colors.black.withAlpha(10), blurRadius: 8, offset: const Offset(0, 2)),
                ],
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Flexible(child: _StatBadge(value: '274', label: 'U.S. Coin & Note\nSeries')),
                  _StatDivider(),
                  Flexible(child: _StatBadge(value: '3,202', label: 'Cataloged Date &\nMint Issues')),
                  _StatDivider(),
                  Flexible(child: _StatBadge(value: 'U.S. & World', label: 'AI Photo & Slab\nRecognition')),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Coverage includes U.S. Mint reference catalogs plus AI recognition for world coins & slabs.',
              style: TextStyle(color: Color(0xFF334155), fontSize: NumistaTheme.textLg, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Auth Form ────────────────────────────────────────────────────────────
  Widget _buildAuthForm({
    bool showNarrowMiniStats = false,
    bool isDesktop1024 = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Tab bar
        Container(
          decoration: BoxDecoration(
            color: _bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: TabBar(
            controller: _tabCtrl,
            indicator: BoxDecoration(
              color: _blue,
              borderRadius: BorderRadius.circular(8),
            ),
            indicatorSize: TabBarIndicatorSize.tab,
            labelColor: Colors.white,
            unselectedLabelColor: const Color(0xFF334155),
            labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: NumistaTheme.textLg),
            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: NumistaTheme.textLg),
            labelPadding: const EdgeInsets.symmetric(horizontal: 8),
            dividerColor: Colors.transparent,
            tabs: const [
              Tab(
                height: 48,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Sign In', maxLines: 1),
                ),
              ),
              Tab(
                height: 48,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Create Account', maxLines: 1),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: isDesktop1024 ? 8 : 12),

        // Error / success banners
        if (_error != null) ...[ _banner(_error!, isError: true), const SizedBox(height: 10) ],
        if (_successMsg != null) ...[ _banner(_successMsg!, isError: false), const SizedBox(height: 10) ],

        // SU-7: Render only active tab so Create Account does not inherit PIN keypad height
        _tabCtrl.index == 0
            ? _buildSignInTab()
            : _buildCreateTab(isDesktop1024: isDesktop1024),

        SizedBox(height: isDesktop1024 ? 4 : 8),
        SizedBox(width: double.infinity, child: _divider('or')),
        SizedBox(height: isDesktop1024 ? 4 : 8),

        // Responsive secondary auth actions: Google + Explore Demo Vault side-by-side
        // on screens >= 1024px wide (or >= 340px card width at normal text scale; stacks at 200% zoom)
        _buildSecondaryAuthActions(isDesktop1024: isDesktop1024),

        if (showNarrowMiniStats) ...[
          const SizedBox(height: 16),
          _buildNarrowMiniStats(),
        ],

        const SizedBox(height: 16),
        NumistaPublicFooter(
          onAboutTap: () => _openPublicRoute('/about'),
          compactOnFirstPage: true,
        ),
      ],
    );
  }

  Widget _buildSecondaryAuthActions({bool isDesktop1024 = false}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        // Side-by-side ONLY on desktop >= 1024px (wider card) at normal text scale;
        // always stack on phones (e.g. 390x844) and at 200% zoom so full button labels show.
        final sideBySide =
            isDesktop1024 && constraints.maxWidth >= 440 && textScale <= 1.35;
        if (sideBySide) {
          return Row(
            children: [
              Expanded(flex: 53, child: _googleButton()),
              const SizedBox(width: 8),
              Expanded(flex: 47, child: _demoButton()),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _googleButton(),
            const SizedBox(height: 10),
            _demoButton(),
          ],
        );
      },
    );
  }

  Widget _buildNarrowMiniStats() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
      ),
      child: const FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          mainAxisSize: MainAxisSize.min,
          children: [
            _StatBadge(value: '274', label: 'U.S. Coin &\nNote Series'),
            _StatDivider(),
            _StatBadge(value: '3,202', label: 'Cataloged\nIssues'),
            _StatDivider(),
            _StatBadge(value: 'U.S. & World', label: 'AI Photo &\nSlabs'),
          ],
        ),
      ),
    );
  }

  void _openPublicRoute(String route) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PublicInfoShell(targetRoute: route),
      ),
    );
  }

  Widget _buildSignInTab() {
    return AutofillGroup(
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
          _label('Email Address'),
          const SizedBox(height: 4),
          _textField(controller: _emailCtrl, hint: 'your@email.com', keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.username, AutofillHints.email]),
          const SizedBox(height: 10),
          // ── Credential label row ──────────────────────────────────────────
          _label(_usePasswordSignIn ? 'Password' : '6-Digit PIN'),
          const SizedBox(height: 4),
          // ── Credential input — PIN or password ───────────────────────────
          if (_usePasswordSignIn)
            _passwordField(_pinCtrl, _pinSignInVisible,
                () => setState(() => _pinSignInVisible = !_pinSignInVisible))
          else ...[
            const SizedBox.shrink(),
            // T3 Fix 1: KeyboardListener enables physical keyboard digit entry
            KeyboardListener(
              focusNode: _pinKeyboardFocus,
              autofocus: true,
              onKeyEvent: (event) {
                if (event is KeyDownEvent) {
                  final label = event.logicalKey.keyLabel;
                  if (label.length == 1 && RegExp(r'[0-9]').hasMatch(label)) {
                    _onKeypadDigit(label);
                  } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
                    _onKeypadBackspace();
                  } else if (event.logicalKey == LogicalKeyboardKey.enter ||
                             event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                    if (_pinCtrl.text.length == 6 && !_loading) _signIn();
                  }
                }
              },
              child: Column(
                children: [
                  // T3 Fix 1b: GestureDetector re-requests focus so physical keyboard
                  // works even after user tapped the email TextField (which steals focus).
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _pinKeyboardFocus.requestFocus(),
                    child: ListenableBuilder(
                      listenable: _pinKeyboardFocus,
                      builder: (context, _) => _PinBoxRow(
                        filled: List.generate(6, (i) => i < _pinCtrl.text.length),
                        digits: _pinDigits,
                        showDigits: _pinBoxVisible,
                        hasFocus: _pinKeyboardFocus.hasFocus,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      onPressed: () => setState(() => _pinBoxVisible = !_pinBoxVisible),
                      child: Text(
                        _pinBoxVisible ? 'Hide PIN' : 'Show PIN',
                        style: const TextStyle(fontSize: NumistaTheme.textBody),
                      ),
                    ),
                  ),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: _NumKeypad(
                        onDigit: _onKeypadDigit,
                        onBackspace: _onKeypadBackspace,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          // Forgot PIN / Reset link — visible in both PIN and password mode
          Center(
            child: SizedBox(
              height: 48,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
                onPressed: () => setState(() { _showResetForm = true; _error = null; }),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _usePasswordSignIn ? 'Forgot your password?' : 'Forgot your PIN?',
                    style: const TextStyle(color: Color(0xFF475569), fontSize: NumistaTheme.textLg),
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(height: 8),
          _primaryButton(
            key: const Key('login_sign_in_submit_button'),
            label: _loading ? 'Signing in…' : 'Sign In',
            onTap: _loading ? null : _signIn,
          ),
          const SizedBox(height: 8),
          // ── SU-4: Explicit Password / 6-Digit PIN segmented toggle ────────
          _buildAuthModeToggle(
            usePassword: _usePasswordSignIn,
            onSelectPassword: (usePwd) => setState(() {
              _usePasswordSignIn = usePwd;
              if (!_usePasswordSignIn) {
                final digits = _pinCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
                _pinCtrl.text = digits.length > 6 ? digits.substring(0, 6) : digits;
                for (int i = 0; i < 6; i++) {
                  _pinDigits[i] = i < _pinCtrl.text.length ? _pinCtrl.text[i] : '';
                }
              }
              _error = null;
            }),
          ),
          const SizedBox(height: 4),
          // SU-3: Clear CTA for first-time visitors on Sign In tab
          Center(
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: () => setState(() => _tabCtrl.animateTo(1)),
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'New here? Create a free account',
                  style: TextStyle(color: Color(0xFF1D4F91), fontSize: NumistaTheme.textLg, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreateTab({bool isDesktop1024 = false}) {
    final labelGap = isDesktop1024 ? 2.0 : 4.0;
    final fieldGap = isDesktop1024 ? 6.0 : 8.0;
    final sectionGap = isDesktop1024 ? 4.0 : 6.0;
    return AutofillGroup(
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
          _label('Your Name (optional)'),
          SizedBox(height: labelGap),
          _textField(
            controller: _nameCtrl,
            hint: 'e.g. Alex',
            keyboardType: TextInputType.name,
            compactVertical: isDesktop1024,
          ),
          SizedBox(height: fieldGap),
          _label('Email Address'),
          SizedBox(height: labelGap),
          _textField(
            controller: _emailCreateCtrl,
            hint: 'your@email.com',
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            compactVertical: isDesktop1024,
          ),
          SizedBox(height: fieldGap),
          _label(_usePasswordCreate ? 'Choose a Password' : 'Choose a 6-Digit PIN'),
          SizedBox(height: labelGap),
          _usePasswordCreate
              ? _passwordField(
                  _pinCreateCtrl,
                  _pinCreateVisible,
                  () => setState(() => _pinCreateVisible = !_pinCreateVisible),
                  compactVertical: isDesktop1024,
                )
              : _pinField(_pinCreateCtrl, _pinCreateVisible,
                  () => setState(() => _pinCreateVisible = !_pinCreateVisible)),
          // ── Password strength hint (password mode only) ───────────────────
          if (_usePasswordCreate && _pinCreateCtrl.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _strengthHint(_pinCreateCtrl.text),
            ),
          SizedBox(height: sectionGap),
          // ── SU-4: Explicit Password / 6-Digit PIN segmented toggle ────────
          _buildAuthModeToggle(
            usePassword: _usePasswordCreate,
            compactVertical: isDesktop1024,
            onSelectPassword: (usePwd) => setState(() {
              _usePasswordCreate = usePwd;
              if (!_usePasswordCreate) {
                final digits = _pinCreateCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
                _pinCreateCtrl.text = digits.length > 6 ? digits.substring(0, 6) : digits;
              }
              _error = null;
            }),
          ),
          SizedBox(height: sectionGap),
          // Terms of Use + Privacy Policy acceptance (48x48 minimum hit target)
          InkWell(
            onTap: () => setState(() => _termsAccepted = !_termsAccepted),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: isDesktop1024 ? 0 : 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Checkbox(
                      value: _termsAccepted,
                      activeColor: _blue,
                      onChanged: (v) => setState(() => _termsAccepted = v ?? false),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          color: const Color(0xFF334155),
                          fontSize: NumistaTheme.textLg,
                          height: isDesktop1024 ? 1.2 : 1.35,
                        ),
                        children: [
                          const TextSpan(text: 'I agree to the Numista.AI '),
                          WidgetSpan(
                            child: GestureDetector(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const TermsScreen()),
                                );
                              },
                              child: const Text('Terms of Use',
                                  style: TextStyle(color: Color(0xFF1D4F91), fontSize: NumistaTheme.textLg,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                          const TextSpan(text: ' and '),
                          WidgetSpan(
                            child: GestureDetector(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const PrivacyScreen()),
                                );
                              },
                              child: const Text('Privacy Policy',
                                  style: TextStyle(color: Color(0xFF1D4F91), fontSize: NumistaTheme.textLg,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                          const TextSpan(text: '.'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: isDesktop1024 ? 6 : 8),
          _primaryButton(
            key: const Key('login_create_account_submit_button'),
            label: _loading ? 'Setting up your vault...' : 'Create My Account and Vault',
            onTap: (_loading || !_termsAccepted) ? null : _createAccount,
          ),
          SizedBox(height: sectionGap),
          // SU-6: Vault explanation helper line
          Text(
            'Your Vault is your private workspace for collections, valuations, and estate records.',
            style: TextStyle(
              color: const Color(0xFF334155),
              fontSize: NumistaTheme.textLg,
              height: isDesktop1024 ? 1.2 : 1.3,
            ),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: isDesktop1024 ? 2 : 6),
          if (!_termsAccepted)
            Text(
              'Please accept the Terms of Use and Privacy Policy above to create your account.',
              style: TextStyle(
                color: const Color(0xFF475569),
                fontSize: NumistaTheme.textLg,
                height: isDesktop1024 ? 1.2 : null,
              ),
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  // ─── SU-4: Explicit Password / 6-Digit PIN segmented toggle ──────────────
  Widget _buildAuthModeToggle({
    required bool usePassword,
    required ValueChanged<bool> onSelectPassword,
    bool compactVertical = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _border),
          ),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onSelectPassword(true),
                  child: Container(
                    padding: EdgeInsets.symmetric(vertical: compactVertical ? 5 : 7),
                    decoration: BoxDecoration(
                      color: usePassword ? _surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: usePassword
                          ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 3)]
                          : null,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Password',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: usePassword ? FontWeight.w700 : FontWeight.w500,
                          color: usePassword ? _text : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onSelectPassword(false),
                  child: Container(
                    padding: EdgeInsets.symmetric(vertical: compactVertical ? 5 : 7),
                    decoration: BoxDecoration(
                      color: !usePassword ? _surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: !usePassword
                          ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 3)]
                          : null,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '6-Digit PIN',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: !usePassword ? FontWeight.w700 : FontWeight.w500,
                          color: !usePassword ? _text : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: compactVertical ? 2 : 4),
        const Text(
          'Optional 6-digit PIN for fast keypad sign-in',
          style: TextStyle(color: Color(0xFF475569), fontSize: 11.5),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ─── Reset PIN Form ───────────────────────────────────────────────────────
  Widget _buildResetForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Reset Your 6-Digit PIN',
            style: TextStyle(color: _text, fontSize: 26, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text("Enter your account email address. We'll send a PIN reset link from auth@numista.ai directly to your Inbox.",
            style: TextStyle(color: Color(0xFF334155), fontSize: NumistaTheme.textLg)),
        const SizedBox(height: 24),
        if (_error != null) ...[ _banner(_error!, isError: true), const SizedBox(height: 16) ],
        if (_successMsg != null) ...[ _banner(_successMsg!, isError: false), const SizedBox(height: 16) ],
        _label('Email Address'),
        const SizedBox(height: 6),
        _textField(controller: _resetEmailCtrl, hint: 'your@email.com', keyboardType: TextInputType.emailAddress),
        const SizedBox(height: 20),
        _primaryButton(label: _loading ? 'Sending…' : 'Send PIN Reset Link', onTap: _loading ? null : _sendResetLink),
        const SizedBox(height: 12),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => setState(() { _showResetForm = false; _error = null; _successMsg = null; }),
          child: const Text('← Back to Sign In', style: TextStyle(color: Color(0xFF1D4F91), fontSize: NumistaTheme.textLg)),
        ),
      ],
    );
  }

  // ─── Widget helpers ───────────────────────────────────────────────────────
  Widget _buildBrandMedallion(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _surface,
        border: Border.all(color: const Color(0xFFC9A227), width: 2.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1D4F91).withAlpha(24),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipOval(
        child: Padding(
          padding: EdgeInsets.all(size * 0.06),
          child: ClipOval(
            child: Image.asset(
              'assets/logo_owl.png',
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) => Icon(
                Icons.shield_outlined,
                size: size * 0.56,
                color: const Color(0xFF1D4F91),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: const TextStyle(
        color: Color(0xFF334155),
        fontSize: NumistaTheme.textLg,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: 0.3,
      ));

  Widget _textField({
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboardType,
    List<String>? autofillHints,
    bool compactVertical = false,
  }) =>
      TextField(
        controller: controller,
        keyboardType: keyboardType,
        autofillHints: autofillHints,
        style: const TextStyle(color: _text, fontSize: NumistaTheme.textLg),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: _grey.withAlpha(180), fontSize: NumistaTheme.textLg),
          filled: true,
          fillColor: _inputBg,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: compactVertical ? 9 : 11,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF1D4F91), width: 2.0)),
        ),
      );

  Widget _pinField(TextEditingController ctrl, bool visible, VoidCallback onToggle) => TextField(
        controller: ctrl,
        obscureText: !visible,
        maxLength: 6,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        autofillHints: const [AutofillHints.password, AutofillHints.oneTimeCode],
        onChanged: (val) {
          final digits = val.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits != ctrl.text) {
            ctrl.text = digits.length > 6 ? digits.substring(0, 6) : digits;
            ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
          }
          if (_error != null) setState(() => _error = null);
        },
        style: const TextStyle(color: _text, fontSize: 20, letterSpacing: 8),
        textAlign: TextAlign.center,
        decoration: InputDecoration(
          hintText: '● ● ● ● ● ●',
          hintStyle: TextStyle(color: _grey.withAlpha(140), letterSpacing: 6, fontSize: 14),
          counterText: '',
          filled: true,
          fillColor: _inputBg,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF1D4F91), width: 2.0)),
          suffixIcon: IconButton(
            icon: Icon(visible ? Icons.visibility_off : Icons.visibility, color: _grey, size: 18),
            onPressed: onToggle,
          ),
        ),
      );

  Widget _primaryButton({Key? key, required String label, required VoidCallback? onTap}) =>
      ElevatedButton(
        key: key,
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, NumistaTheme.tapTargetLg),
          backgroundColor: _blue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _blue.withAlpha(100),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          textStyle: const TextStyle(fontSize: NumistaTheme.textLg, fontWeight: FontWeight.w700),
        ),
        child: _loading
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
            : FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)),
      );

  Widget _googleButton() => OutlinedButton.icon(
        onPressed: _loading ? null : _googleSignIn,
        icon: const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 18, fontWeight: FontWeight.bold)),
        label: const Text('Continue with Google', maxLines: 1, softWrap: false),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 50),
          foregroundColor: _text,
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          textStyle: const TextStyle(fontSize: NumistaTheme.textLg, fontWeight: FontWeight.w600),
        ),
      );

  Widget _demoButton() => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          side: const BorderSide(color: Color(0xFF8C7355), width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          backgroundColor: const Color(0xFFFBF8F3),
          foregroundColor: const Color(0xFF8C7355),
          textStyle: const TextStyle(
            fontSize: NumistaTheme.textLg,
            fontWeight: FontWeight.w700,
          ),
        ),
        onPressed: _loading ? null : _browseDemo,
        icon: const Icon(Icons.explore_outlined, size: 18, color: Color(0xFF8C7355)),
        label: const Text('Explore Demo Vault', maxLines: 1, softWrap: false),
      );

  Widget _divider(String label) => Row(children: [
        const Expanded(child: Divider(color: _border)),
        Flexible(
          flex: 10,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              label,
              style: TextStyle(color: _grey.withAlpha(180), fontSize: NumistaTheme.textBodySm),
              overflow: TextOverflow.ellipsis,
              softWrap: false,
            ),
          ),
        ),
        const Expanded(child: Divider(color: _border)),
      ]);

  Widget _banner(String msg, {required bool isError}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: isError ? const Color(0xFFDC2626).withAlpha(15) : _green.withAlpha(15),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isError ? const Color(0xFFDC2626).withAlpha(60) : _green.withAlpha(60)),
        ),
        child: Text(msg, style: TextStyle(color: isError ? const Color(0xFFDC2626) : _green, fontSize: NumistaTheme.textBodySm)),
      );

  // ─── Password field (full text, no digit restriction) ────────────────────
  Widget _passwordField(
    TextEditingController ctrl,
    bool visible,
    VoidCallback onToggle, {
    bool compactVertical = false,
  }) =>
      TextField(
        controller: ctrl,
        obscureText: !visible,
        autofillHints: const [AutofillHints.password],
        style: const TextStyle(color: _text, fontSize: NumistaTheme.textLg),
        decoration: InputDecoration(
          hintText: 'Min. 8 characters',
          hintStyle: TextStyle(color: _grey.withAlpha(180), fontSize: NumistaTheme.textLg),
          filled: true,
          fillColor: _inputBg,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: compactVertical ? 9 : 11,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _blue, width: 1.5)),
          suffixIcon: IconButton(
            icon: Icon(visible ? Icons.visibility_off : Icons.visibility, color: _grey, size: 18),
            onPressed: onToggle,
          ),
        ),
      );

  // ─── Password strength hint ────────────────────────────────────────────────
  Widget _strengthHint(String pw) {
    final hasLength  = pw.length >= 8;
    final hasUpper   = pw.contains(RegExp(r'[A-Z]'));
    final hasDigit   = pw.contains(RegExp(r'[0-9]'));
    final hasSpecial = pw.contains(RegExp(r'[^A-Za-z0-9]'));
    final score = [hasLength, hasUpper, hasDigit, hasSpecial].where((b) => b).length;

    final (label, color) = switch (score) {
      0 || 1 => ('Weak', const Color(0xFFDC2626)),
      2      => ('Fair', const Color(0xFFF59E0B)),
      3      => ('Good', const Color(0xFF16A34A)),
      _      => ('Strong', const Color(0xFF15803D)),
    };

    return Row(
      children: [
        // Progress bar
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: score / 4,
              minHeight: 4,
              backgroundColor: _border,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(color: color, fontSize: NumistaTheme.textBodySm, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

// ─── Helper widgets ────────────────────────────────────────────────────────

class _StatBadge extends StatelessWidget {
  final String value;
  final String label;
  const _StatBadge({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF1565C0))),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: NumistaTheme.textBodySm, color: Color(0xFF64748B), height: 1.3), textAlign: TextAlign.center),
      ],
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider();
  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 36, color: const Color(0xFFCBD5E1));
}

// ─────────────────────────────────────────────────────────────────────────────
// FREE SCAN PREVIEW SCREEN
// ─────────────────────────────────────────────────────────────────────────────
class FreeScanPreviewScreen extends StatefulWidget {
  const FreeScanPreviewScreen({super.key});

  @override
  State<FreeScanPreviewScreen> createState() => _FreeScanPreviewScreenState();
}

class _FreeScanPreviewScreenState extends State<FreeScanPreviewScreen> {
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  
  Uint8List? _obverseBytes;
  Uint8List? _reverseBytes;
  String? _obverseName;
  String? _reverseName;

  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _result;

  Future<void> _pickImage(bool isObverse) async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final f = res.files.first;
      if (f.bytes == null) return;

      setState(() {
        if (isObverse) {
          _obverseBytes = f.bytes;
          _obverseName = f.name;
        } else {
          _reverseBytes = f.bytes;
          _reverseName = f.name;
        }
        _result = null; // Clear previous result
        _error = null;
      });
    } catch (e) {
      setState(() => _error = NumistaErrorHelper.toUserFriendly(e, fallback: 'Could not pick image. Please try again.'));
    }
  }

  Future<void> _runScan() async {
    if (_obverseBytes == null || _reverseBytes == null) {
      setState(() => _error = 'Please select both Obverse and Reverse photos.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });

    try {
      final uri = Uri.parse('$kApiBaseUrl/api/identify_coin_photo');

      // Helper to parse content type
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
        http.MultipartFile.fromBytes(
          'image_a',
          _obverseBytes!,
          filename: _obverseName ?? 'obverse.jpg',
          contentType: getMediaType(_obverseName ?? 'obverse.jpg'),
        ),
        http.MultipartFile.fromBytes(
          'image_b',
          _reverseBytes!,
          filename: _reverseName ?? 'reverse.jpg',
          contentType: getMediaType(_reverseName ?? 'reverse.jpg'),
        ),
      ];

      final streamedResponse = await HttpAuthClient.multipartPost(
        uri,
        fields: {
          'user_email': 'guest@numista.ai',
          'save_to_collection': 'false',
        },
        files: files,
        timeout: const Duration(seconds: 45),
      );
      final responseBody = await streamedResponse.stream.bytesToString();

      if (streamedResponse.statusCode == 200) {
        final data = jsonDecode(responseBody);
        setState(() {
          _result = data as Map<String, dynamic>;
          _loading = false;
        });
      } else {
        setState(() {
          _error = 'Scan failed: Server returned status code ${streamedResponse.statusCode}';
          _loading = false;
        });
      }
    } catch (e) {
      // "ClientException: Load failed" is the Flutter Web error for a browser-blocked
      // request (typically a CORS preflight rejection on mobile Safari / iOS).
      // Never surface raw Dart exception objects to the user.
      final isCorsLike = e.toString().toLowerCase().contains('load failed') ||
          e.toString().toLowerCase().contains('xmlhttprequest');
      setState(() {
        _error = isCorsLike
            ? 'Upload blocked by your browser. For best results, use a desktop browser '
                '(Chrome or Edge on PC/Mac). Mobile Safari may block photo uploads.'
            : 'Scan temporarily unavailable — please try again in a moment.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF4F4F2), // Premium Dark
      appBar: AppBar(
        backgroundColor: _isDark ? const Color(0xFF1E293B) : Colors.white,
        title: Text('Free AI Scan Preview', style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: _isDark ? Colors.white : const Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Test Our AI Coin Scanner',
              style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 22, fontWeight: FontWeight.w900),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Upload obverse (front) and reverse (back) photos to see AI identification in action.',
              style: TextStyle(color: _isDark ? Colors.white60 : const Color(0xFF5A5C69), fontSize: NumistaTheme.textBodySm),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),

            // Photo picker row
            Row(
              children: [
                Expanded(
                  child: _imagePickerBox('Obverse (Front)', _obverseBytes, () => _pickImage(true)),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _imagePickerBox('Reverse (Back)', _reverseBytes, () => _pickImage(false)),
                ),
              ],
            ),
            const SizedBox(height: 28),

            if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withAlpha(20),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.withAlpha(50)),
                ),
                child: Text(_error!, style: TextStyle(color: Colors.redAccent, fontSize: NumistaTheme.textBodySm)),
              ),
              const SizedBox(height: 16),
            ],

            if (_loading) ...[
              Card(
                color: _isDark ? const Color(0xFF1E293B) : Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(color: Color(0xFFF59E0B)),
                      const SizedBox(height: 16),
                      Text('Morgan is scanning your coin...', style: TextStyle(color: _isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: 14)),
                      const SizedBox(height: 6),
                      Text('Analyzing details & estimating value', style: TextStyle(color: _isDark ? Colors.white38 : const Color(0xFF8B92B4), fontSize: NumistaTheme.textBodySm)),
                    ],
                  ),
                ),
              ),
            ] else if (_result != null) ...[
              _buildResultCard(),
            ] else ...[
              ElevatedButton.icon(
                onPressed: (_obverseBytes == null || _reverseBytes == null) ? null : _runScan,
                icon: const Icon(Icons.flash_on_rounded),
                label: const Text('Scan Coin Now', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _isDark ? Colors.white10 : Colors.black12,
                  disabledForegroundColor: _isDark ? Colors.white30 : Colors.black38,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _imagePickerBox(String label, Uint8List? bytes, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 160,
        decoration: BoxDecoration(
          color: _isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _isDark ? Colors.white10 : Colors.black12),
        ),
        child: bytes != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(bytes, fit: BoxFit.cover),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_a_photo_outlined, color: _isDark ? Colors.white38 : const Color(0xFF8B92B4), size: 36),
                  const SizedBox(height: 10),
                  Text(label, style: TextStyle(color: _isDark ? Colors.white60 : const Color(0xFF5A5C69), fontSize: NumistaTheme.textBodySm, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('Tap to upload', style: TextStyle(color: _isDark ? Colors.white30 : Colors.black38, fontSize: NumistaTheme.textBodySm)),
                ],
              ),
      ),
    );
  }

  Widget _buildResultCard() {
    final r = _result!;
    final title = [
      r['Year']?.toString() ?? '',
      if (r['Mint Mark'] != null && r['Mint Mark'].toString().isNotEmpty) '(${r['Mint Mark']})',
      r['Denomination']?.toString() ?? 'Unknown Coin'
    ].where((s) => s.isNotEmpty).join(' ');

    return Card(
      color: _isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.green, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            Divider(color: _isDark ? Colors.white10 : Colors.black12, height: 24),
            _buildResultRow('Series', r['Program/Series'] ?? 'N/A'),
            _buildResultRow('Grade', r['Condition'] ?? 'Ungraded'),
            _buildResultRow('AI Value', r['AI Estimated Value'] ?? 'Pending'),
            _buildResultRow('Metal', r['Metal Content'] ?? 'N/A'),
            const SizedBox(height: 24),

            // CTA container
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF4F4F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  const Text(
                    '🔒 Want to save this coin?',
                    style: TextStyle(color: Color(0xFFF59E0B), fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Create a free account to track your collection, log values, and export estate plans.',
                    style: TextStyle(color: _isDark ? Colors.white70 : const Color(0xFF5A5C69), fontSize: NumistaTheme.textBodySm),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop(); // Back to Login page
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text('Create Free Account', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: _isDark ? Colors.white38 : const Color(0xFF8B92B4), fontSize: NumistaTheme.textBodySm)),
          Text(value, style: TextStyle(color: _isDark ? Colors.white : const Color(0xFF0F172A), fontSize: NumistaTheme.textBodySm, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

/// Custom 6-digit PIN entry widget. No TextEditingController glyphs.
class PinBoxRow extends StatelessWidget {
  final List<bool> filled;
  final List<String> digits;
  final bool showDigits;
  final bool hasFocus;

  const PinBoxRow({
    super.key,
    required this.filled,
    required this.digits,
    required this.showDigits,
    this.hasFocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final activeIndex = filled.where((f) => f).length.clamp(0, 5);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(6, (i) {
          final isCurrentFocus = hasFocus && !filled[i] && i == activeIndex;
          final borderColor = filled[i]
              ? const Color(0xFFF63366)
              : (isCurrentFocus
                  ? const Color(0xFF1D4F91)
                  : (hasFocus ? const Color(0xFF93C5FD) : Colors.grey.shade400));
          return Container(
            width: 44,
            height: 50,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              border: Border.all(
                color: borderColor,
                width: 2,
              ),
              borderRadius: BorderRadius.circular(8),
              color: Colors.transparent,
            ),
            alignment: Alignment.center,
            child: filled[i]
                ? (showDigits
                    ? Text(digits[i],
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))
                    : Container(
                        width: 14,
                        height: 14,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFFF63366),
                        ),
                      ))
                : const SizedBox.shrink(),
          );
        }),
      ),
    );
  }

}

typedef _PinBoxRow = PinBoxRow;

/// Number keypad (3×4 grid).
class NumKeypad extends StatelessWidget {
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  const NumKeypad({super.key, required this.onDigit, required this.onBackspace});

  @override
  Widget build(BuildContext context) {
    final keys = ['1','2','3','4','5','6','7','8','9','','0','⌫'];
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.6,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      children: keys.map((k) {
        if (k.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.all(4),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: k == '⌫' ? onBackspace : () => onDigit(k),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(k,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

typedef _NumKeypad = NumKeypad;
