import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/numista_error_helper.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/auth_service.dart';
import '../services/guest_seed_service.dart';
import '../services/morgan_prefs.dart';
import '../widgets/morgan_settings_panel.dart';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/http_auth_client.dart';
import '../constants.dart';
import '../services/photo_sharing_service.dart';
import '../services/inspector_service.dart';
import '../services/valuation_mode_service.dart';
import '../services/stripe_service.dart';
import 'public_info_screens.dart';
import 'welcome_screen.dart';

import '../services/epn_service.dart';
import '../services/theme_provider.dart';
import '../services/backup_export_service.dart';
import '../services/collector_profile_service.dart';
import '../services/display_preferences_service.dart';
import '../services/hardware_service.dart';
import '../widgets/morgan_owl_avatar.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsScreen extends StatefulWidget {
  final bool testSkipInitialLoad;
  @visibleForTesting
  final Future<SubscriptionStatusSnapshot?> Function(String uid)? statusFetcherOverride;
  @visibleForTesting
  final Future<CustomerPortalResult> Function()? portalStarterOverride;
  @visibleForTesting
  final VoidCallback? onOpenPricingOverride;
  @visibleForTesting
  final int? initialClearCountOverride;

  /// Canonical Danger Zone active item count extractor matching
  /// GET /api/collection/count (prefers unified `active_items`, then `lots`, then `coins`).
  static int extractCollectionItemCount(Map<String, dynamic> data) {
    final raw = data['active_items'] ?? data['lots'] ?? data['coins'] ?? 0;
    return raw is num ? raw.toInt() : (int.tryParse(raw.toString()) ?? 0);
  }

  const SettingsScreen({
    super.key,
    this.testSkipInitialLoad = false,
    this.statusFetcherOverride,
    this.portalStarterOverride,
    this.onOpenPricingOverride,
    this.initialClearCountOverride,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _campIdController = TextEditingController();
  final _mkridController = TextEditingController();
  final _appIdController = TextEditingController();
  bool _isLoading = true;
  bool _dedupRunning = false;
  Map<String, dynamic>? _dedupResults;

  // ── Danger Zone state ──────────────────────────────────────────────────────
  bool _clearRunning = false;
  int? _clearCoinCount;                          // null = not yet fetched
  // Display-only. The wipe endpoint ignores client-supplied emails and uses
  // the Firebase ID token to identify whose collection to clear.
  String get _defaultClearTarget =>
      widget.testSkipInitialLoad ? 'test@example.com' : AuthService.userEmail;

  static const _apiUrl = kApiBaseUrl;

  bool? _photoSharingOptedIn;
  bool _inspectorMode = false;
  bool _advancedValuationMode = false;
  bool _desktopHotkeysEnabled = true;
  bool _microscopeEnabled = false;
  String _defaultCollectionView = 'All';
  String? _initialStripeReturnStatus;

  @override
  void initState() {
    super.initState();
    DisplayPreferencesService.instance.ensureLoaded();
    _initialStripeReturnStatus =
        WelcomeScreen.pendingStripeStatus ?? SettingsPlanBillingCard.extractStripeStatus(Uri.base);
    WelcomeScreen.pendingStripeStatus = null;
    if (widget.initialClearCountOverride != null) {
      _clearCoinCount = widget.initialClearCountOverride;
    }
    if (widget.testSkipInitialLoad) {
      _isLoading = false;
      return;
    }
    _loadSettings();
    _loadPhotoSharingPref();
    _loadInspectorModePref();
    _loadValuationModePref();
    _loadDefaultCollectionView();
    _loadDesktopHotkeysPref();
    _loadMicroscopePref();
    // Pre-fetch the coin count for the Danger Zone card.
    _fetchCoinCount(AuthService.userEmail);
  }

  void _loadMicroscopePref() async {
    final enabled = await HardwareService.isMicroscopeConfigured();
    if (mounted) {
      setState(() {
        _microscopeEnabled = enabled;
      });
    }
  }

  void _loadDesktopHotkeysPref() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('desktop_hotkeys_enabled') ?? true;
    if (mounted) {
      setState(() {
        _desktopHotkeysEnabled = enabled;
      });
    }
  }

  void _loadValuationModePref() async {
    final enabled = await ValuationModeService.isAdvancedMode();
    if (mounted) {
      setState(() {
        _advancedValuationMode = enabled;
      });
    }
  }

  void _loadDefaultCollectionView() async {
    final prefs = await SharedPreferences.getInstance();
    final val = prefs.getString('my_collection_default_tab') ?? 'All';
    if (mounted) {
      setState(() {
        _defaultCollectionView = val;
      });
    }
  }

  Future<void> _loadSettings() async {
    try {
      final settings = await EpnService.getSettings();
      if (!mounted) return;
      setState(() {
        _campIdController.text = settings['campaignId'] ?? '';
        _mkridController.text = settings['rotationId'] ?? '';
        _appIdController.text = settings['appId'] ?? '';
      });
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _saveEpnSettings() async {
    await EpnService.saveSettings(
      _campIdController.text.trim(),
      _mkridController.text.trim(),
      appId: _appIdController.text.trim(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Affiliate settings saved!')),
      );
    }
  }

  @override
  void dispose() {
    _campIdController.dispose();
    _mkridController.dispose();
    _appIdController.dispose();
    super.dispose();
  }

  void _loadPhotoSharingPref() async {
    // Try Firestore first (cross-device), fall back to SharedPreferences
    await PhotoSharingService.syncFromFirestore();
    final opted = await PhotoSharingService.isOptedIn();
    if (mounted) setState(() => _photoSharingOptedIn = opted);
  }

  void _loadInspectorModePref() async {
    final enabled = await InspectorService.isEnabled();
    if (mounted) setState(() => _inspectorMode = enabled);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator(color: Color(0xFFD4A843)));
    
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerColor = isDark ? Colors.white : const Color(0xFF31333F);
    final sectionHeaderColor = isDark ? Colors.white70 : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);
    
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Text(
            'Settings & Backup',
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: headerColor),
          ),
          const SizedBox(height: 8),
          Text('Manage your account preferences and export data.', style: TextStyle(color: descColor, fontSize: 14)),
          if (_initialStripeReturnStatus == 'success' || _initialStripeReturnStatus == 'cancel') ...[
            const SizedBox(height: 20),
            SettingsPlanBillingCard(
              key: const Key('settings_top_checkout_return_card'),
              initialStripeStatusOverride: _initialStripeReturnStatus,
              statusFetcherOverride: widget.statusFetcherOverride,
              portalStarterOverride: widget.portalStarterOverride,
              onOpenPricingOverride: widget.onOpenPricingOverride,
            ),
          ],
          const SizedBox(height: 32),
          
          // ── Morgan Settings Section ───────────────────────────────────
          _buildMorganCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── Collector Memory & AI Preferences Section ─────────────────
          _buildCollectorMemoryCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── Theme Configuration Section ───────────────────────────────
          _buildThemeConfigCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── Display Preferences Section ──────────────────────────────
          _buildDisplayPreferencesCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── Default Collection View Section ───────────────────────────
          _buildDefaultCollectionViewCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          _buildDesktopHotkeysCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── USB Microscope Scanner Configuration ──────────────────────
          _buildMicroscopeCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),
 
          // ── Privacy & Photo Sharing Card ───────────────────────────
          _buildPrivacyCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),

          // ── Valuation Preferences Section ────────────────────────────
          _buildValuationPreferencesCard(context),
          const SizedBox(height: 24),
          Divider(color: borderColor),
          const SizedBox(height: 24),
 
          // ── Data Export & Legal Backup Card ───────────────────────
          _buildSettingsCard(
            context,
            icon: Icons.download_for_offline_outlined,
            title: 'Export Collection (JSON / CSV)',
            description: 'Download your full collection backup (JSON). Includes coins, currency, sets, valuations, checklist progress, and estate data.',
            actionLabel: 'Download JSON',
            onAction: () async {
              if (!GuestSeedService.canDownload) {
                _showCreateAccountDialog(context);
              } else {
                try {
                  await BackupExportService.exportJsonDownload();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Collection JSON exported successfully!')),
                    );
                  }
                } catch (e) {
                  debugPrint('[SettingsScreen] JSON export failed: $e');
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Export failed. Please try again.')),
                        backgroundColor: Colors.red.shade700,
                      ),
                    );
                  }
                }
              }
            },
            isPrimary: true,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.table_chart_outlined, size: 16),
              label: const Text('Download Companion CSV'),
              onPressed: () async {
                if (!GuestSeedService.canDownload) {
                  _showCreateAccountDialog(context);
                } else {
                  await BackupExportService.exportCsvDownload();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Collection CSV spreadsheet downloaded!')),
                    );
                  }
                }
              },
            ),
          ),


          const SizedBox(height: 16),
          // ── Dedup Sweep card ───────────────────────────────────────────────
          _buildDedupCard(context),
 
          const SizedBox(height: 16),
          _buildSettingsCard(
            context,
            icon: Icons.feedback_outlined,
            title: 'Submit App Feedback',
            description: 'Found a bug or have a feature suggestion? Let us know!',
            actionLabel: 'Send Email',
            onAction: () async {
              final Uri emailLaunchUri = Uri(
                scheme: 'mailto',
                path: 'eric@numista.ai',
                queryParameters: {
                  'subject': 'Numista.AI Feedback',
                  'body': 'Hi Numista.AI Team,\n\nHere is my feedback:\n\n',
                },
              );
              try {
                if (await canLaunchUrl(emailLaunchUri)) {
                  await launchUrl(emailLaunchUri, mode: LaunchMode.externalApplication);
                } else {
                  throw 'Could not launch email';
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Could not open email client. Please send feedback to eric@numista.ai.'),
                    ),
                  );
                }
              }
            },
            isPrimary: false,
          ),
          
          const SizedBox(height: 32),
          Divider(color: borderColor),
          const SizedBox(height: 32),

          // EPN / Affiliate Section -- only visible to admin (eric@numista.ai)
          if (!widget.testSkipInitialLoad && AuthService.userEmail.toLowerCase() == 'eric@numista.ai') ...[
          Text('eBay Partner Network (EPN)', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: sectionHeaderColor)),
          const SizedBox(height: 8),
          Text(
            'Monetize your shared wishlist. Enter your EPN credentials to earn commissions when others buy coins through your links.',
            style: TextStyle(color: descColor, fontSize: 14),
          ),
          const SizedBox(height: 16),
          
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border.all(color: borderColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _campIdController,
                  style: TextStyle(color: headerColor),
                  decoration: InputDecoration(
                    labelText: 'Campaign ID',
                    labelStyle: TextStyle(color: descColor),
                    hintText: 'e.g. 5339055376',
                    hintStyle: TextStyle(color: descColor.withAlpha(120)),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: borderColor)),
                    focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF1565C0))),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _mkridController,
                  style: TextStyle(color: headerColor),
                  decoration: InputDecoration(
                    labelText: 'Rotation ID (Marketplace)',
                    labelStyle: TextStyle(color: descColor),
                    hintText: 'e.g. 711-53200-19255-0',
                    hintStyle: TextStyle(color: descColor.withAlpha(120)),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: borderColor)),
                    focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF1565C0))),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => launchUrl(Uri.parse('https://partner.ebay.com')),
                  child: const Text(
                    'What is a Campaign ID? Learn more at partner.ebay.com',
                    style: TextStyle(color: Color(0xFF3B82F6), fontSize: 13, decoration: TextDecoration.underline),
                  ),
                ),
                const SizedBox(height: 32),
                Text('eBay Developer API (Optional)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: sectionHeaderColor)),
                const SizedBox(height: 8),
                Text(
                  'Enter these to enable live price lookups and current listings in your collection and wishlist.',
                  style: TextStyle(color: descColor, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _appIdController,
                  style: TextStyle(color: headerColor),
                  decoration: InputDecoration(
                    labelText: 'App ID (Client ID)',
                    labelStyle: TextStyle(color: descColor),
                    hintText: 'e.g. SGroup-NumismaA-PRD-f18f0640-...',
                    hintStyle: TextStyle(color: descColor.withAlpha(120)),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: borderColor)),
                    focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF1565C0))),
                    border: const OutlineInputBorder(),
                  ),
                ),

                const SizedBox(height: 12),
                InkWell(
                  onTap: () => launchUrl(Uri.parse('https://developer.ebay.com/my/keys')),
                  child: const Text(
                    'Get your API keys at developer.ebay.com',
                    style: TextStyle(color: Color(0xFF3B82F6), fontSize: 13, decoration: TextDecoration.underline),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saveEpnSettings,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDark ? const Color(0xFF1565C0) : const Color(0xFF0F172A),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: const Text('Save Affiliate Settings', style: TextStyle(color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
          ], // end admin-only EPN section
          
          const SizedBox(height: 32),
          Divider(color: borderColor),
          const SizedBox(height: 32),
          
          // Account Settings
          Text('Account Management', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: sectionHeaderColor)),
          const SizedBox(height: 16),
          
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border.all(color: borderColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                  child: const Icon(Icons.person, size: 32, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.testSkipInitialLoad ? 'Test Collector' : AuthService.displayName, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: sectionHeaderColor)),
                      Text(widget.testSkipInitialLoad ? 'test@example.com' : AuthService.userEmail, style: TextStyle(color: descColor, fontSize: 14)),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await AuthService.resetCredential(AuthService.userEmail);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('PIN reset link sent — check your inbox.'),
                          duration: Duration(seconds: 4),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.lock_reset, size: 16),
                  label: const Text('Reset 6-Digit PIN'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark ? Colors.white : const Color(0xFF31333F),
                    side: BorderSide(color: isDark ? Colors.white24 : Colors.black26),
                  ),
                ),
              ],
            ),
          ),

          if (_initialStripeReturnStatus != 'success' && _initialStripeReturnStatus != 'cancel') ...[
            const SizedBox(height: 16),
            SettingsPlanBillingCard(
              statusFetcherOverride: widget.statusFetcherOverride,
              portalStarterOverride: widget.portalStarterOverride,
              onOpenPricingOverride: widget.onOpenPricingOverride,
            ),
          ],
 
          // ── Developer & Auditing Tools ─────────────────────────────────────
          const SizedBox(height: 32),
          _buildAdvancedTools(context),

          // ── Danger Zone (all signed-in users) ──────────────────────────────
          const SizedBox(height: 32),
          Divider(color: borderColor),
          const SizedBox(height: 32),
          _buildDangerZoneCard(context),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  // ─── Danger Zone ──────────────────────────────────────────────────────────

  Future<void> _fetchCoinCount(String email) async {
    try {
      final resp = await HttpAuthClient.get(
        Uri.parse('$_apiUrl/api/collection/count?user_email=${Uri.encodeComponent(email)}'),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        if (mounted) {
          setState(() => _clearCoinCount = SettingsScreen.extractCollectionItemCount(data));
        }
      }
    } catch (_) {}
  }

  Widget _buildDisplayPreferencesCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: ValueListenableBuilder<bool>(
        valueListenable: DisplayPreferencesService.instance.showCollectionValue,
        builder: (context, showValue, _) {
          return Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(
                Icons.visibility_outlined,
                color: Color(0xFF1D4F91),
                size: 28,
              ),
              title: Text(
                'Show Collection Value on Home',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              subtitle: Text(
                'Display your total collection value card on the Home screen by default.',
                style: TextStyle(fontSize: 13, color: descColor),
              ),
              value: showValue,
              onChanged: (val) =>
                  DisplayPreferencesService.instance.setShowCollectionValue(val),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDesktopHotkeysCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          const Icon(Icons.keyboard_outlined, color: Color(0xFFF63366), size: 28),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enable Desktop Keyboard Shortcuts',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Use Ctrl+K (Cmd+K) to open Coin Search and Ctrl+M (Cmd+M) to open Morgan AI Chat. Press Esc to exit modals.',
                  style: TextStyle(fontSize: 13, color: descColor),
                ),
              ],
            ),
          ),
          Switch(
            value: _desktopHotkeysEnabled,
            activeThumbColor: const Color(0xFFF63366),
            onChanged: (val) async {
              setState(() => _desktopHotkeysEnabled = val);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('desktop_hotkeys_enabled', val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMicroscopeCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          const Icon(Icons.biotech_outlined, color: Color(0xFF2DD4BF), size: 28),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enable USB Microscope Scanner (Local Agent)',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Connect a USB microscope to identify coins up close.',
                  style: TextStyle(fontSize: 16, color: descColor),
                ),
              ],
            ),
          ),
          Switch(
            value: _microscopeEnabled,
            activeThumbColor: const Color(0xFF2DD4BF),
            onChanged: (val) async {
              setState(() => _microscopeEnabled = val);
              await HardwareService.setMicroscopeConfigured(val);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(val
                        ? 'USB Microscope enabled — agent can connect.'
                        : 'USB Microscope disabled — localhost polling stopped.'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _clearCollection() async {
    if (mounted) setState(() => _clearRunning = true);
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse('$_apiUrl/api/collection/clear'),
        body: jsonEncode({'confirm': 'DELETE'}),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final deleted = (data['coins_deleted'] as num).toInt();
        final owner = (data['user_email'] ?? AuthService.userEmail).toString();
        if (mounted) {
          setState(() => _clearCoinCount = 0);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('✅ $deleted coin${deleted == 1 ? '' : 's'} deleted from $owner'),
            backgroundColor: const Color(0xFF166534),
            duration: const Duration(seconds: 6),
          ));
        }
      } else if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw Exception('Not authorized to clear this collection.');
      } else {
        throw Exception('HTTP ${resp.statusCode}: ${resp.body}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Clear failed. Please try again.')),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 8),
        ));
      }
    } finally {
      if (mounted) setState(() => _clearRunning = false);
    }
  }

  void _showClearConfirmDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmController = TextEditingController();
    bool confirmEnabled = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
            ),
            title: const Row(
              children: [
                Icon(Icons.warning_rounded, color: Color(0xFFEF4444)),
                SizedBox(width: 8),
                Text('Confirm Full Wipe',
                    style: TextStyle(color: Color(0xFFEF4444), fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You are about to permanently delete '
                  '${_clearCoinCount != null ? '$_clearCoinCount item${_clearCoinCount == 1 ? '' : 's'}' : 'all items'} '
                  'from the collection below. This cannot be undone.',
                  style: TextStyle(color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 16),
                Text('This account:', style: TextStyle(color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 12)),
                const SizedBox(height: 4),
                Text(
                  _defaultClearTarget,
                  style: TextStyle(
                    color: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
                    fontFamily: 'monospace',
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 20),
                RichText(
                  text: TextSpan(
                    style: TextStyle(color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 13),
                    children: const [
                      TextSpan(text: 'Type '),
                      TextSpan(
                        text: 'DELETE',
                        style: TextStyle(
                          color: Color(0xFFEF4444),
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                      TextSpan(text: ' to confirm:'),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: confirmController,
                  autofocus: true,
                  style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontFamily: 'monospace',
                    letterSpacing: 2,
                    fontSize: 15,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Type DELETE here',
                    hintStyle: TextStyle(color: isDark ? const Color(0xFF4B5563) : const Color(0xFF94A3B8), letterSpacing: 1),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: isDark ? const Color(0xFF374151) : const Color(0xFFCBD5E1))),
                    focusedBorder: const OutlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFEF4444))),
                    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    filled: true,
                  ),
                  onChanged: (v) =>
                      setDialogState(() => confirmEnabled = v.trim() == 'DELETE'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69))),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.delete_forever, size: 18),
                label: const Text('Wipe Collection'),
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      confirmEnabled ? const Color(0xFFDC2626) : (isDark ? const Color(0xFF374151) : const Color(0xFFE2E8F0)),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: isDark ? const Color(0xFF374151) : const Color(0xFFE2E8F0),
                  disabledForegroundColor: isDark ? const Color(0xFF6B7280) : const Color(0xFF94A3B8),
                ),
                onPressed: confirmEnabled
                    ? () {
                        Navigator.pop(ctx);
                        _clearCollection();
                      }
                    : null,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBetaInspectorCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF31333F);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF4C8CDA).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.bug_report_outlined,
                      color: Color(0xFF4C8CDA), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Inspector Mode',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: headerColor),
                      ),
                      Text(
                        'Audits coin metadata discrepancies',
                        style: TextStyle(
                            fontSize: 13,
                            color: descColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Switch.adaptive(
                  value: _inspectorMode,
                  activeThumbColor: const Color(0xFFF63366),
                  onChanged: (val) async {
                    await InspectorService.setEnabled(val);
                    setState(() {
                      _inspectorMode = val;
                    });
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(val
                              ? 'Inspector Mode enabled! Inline data bubbles are visible.'
                              : 'Inspector Mode disabled.'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'When enabled, you will see speech bubble icons next to coin details (Year, Mint Mark, Variety, Denomination). Tap them to submit corrections directly to the AI Training team.',
              style: TextStyle(color: descColor, fontSize: 13, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeConfigCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.palette_outlined,
                      color: Color(0xFFF59E0B), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Application Theme',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: headerColor),
                      ),
                      Text(
                        'Choose between Light and Dark mode',
                        style: TextStyle(
                            fontSize: 13,
                            color: descColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Switch.adaptive(
                  value: ThemeProvider.instance.isDarkMode,
                  activeThumbColor: const Color(0xFFF63366),
                  onChanged: (val) {
                    ThemeProvider.instance.setThemeMode(val ? ThemeMode.dark : ThemeMode.light);
                    setState(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Force Light Mode or enable Dark Mode across the entire application.',
              style: TextStyle(color: descColor, fontSize: 13, height: 1.4),
            ),
            // ── ITEM 3: Text Size Selector ───────────────────────────────────
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.text_fields_rounded,
                      color: Color(0xFF3B82F6), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Text Size',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: headerColor),
                      ),
                      Text(
                        'Make text larger for easier reading',
                        style: TextStyle(fontSize: 13, color: descColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // ignore: deprecated_member_use
            // RadioGroup is announced for post-3.41 Flutter; RadioListTile.groupValue
            // is the correct API until RadioGroup ships in stable SDK.
            ...TextScaleMode.values.map((mode) {
              final isSelected =
                  ThemeProvider.instance.textScaleMode == mode;
              // ignore: deprecated_member_use
              return Material(
                type: MaterialType.transparency,
                child: RadioListTile<TextScaleMode>(
                  title: Text(
                    mode.label,
                    style: TextStyle(
                      color: isSelected
                          ? const Color(0xFF3B82F6)
                          : headerColor,
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.normal,
                      fontSize: 15,
                    ),
                  ),
                  subtitle: Text(
                    '${(mode.factor * 100).round()}% text size',
                    style: TextStyle(color: descColor, fontSize: 12),
                  ),
                  value: mode,
                  // ignore: deprecated_member_use
                  groupValue: ThemeProvider.instance.textScaleMode,
                  activeColor: const Color(0xFF3B82F6),
                  // ignore: deprecated_member_use
                  onChanged: (val) {
                    if (val != null) {
                      ThemeProvider.instance.setTextScaleMode(val);
                      setState(() {});
                    }
                  },
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildDefaultCollectionViewCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    final dropdownItems = const {
      'All': 'All',
      'Coins': 'Coins',
      'Currency': 'Currency Collection',
      'World & Specialty': 'World and Specialty',
    };

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF63366).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.collections_bookmark_outlined,
                      color: Color(0xFFF63366), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Default Collection View',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: headerColor),
                      ),
                      Text(
                        'Select the default view when loading My Collection',
                        style: TextStyle(
                            fontSize: 13,
                            color: descColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                DropdownButton<String>(
                  value: _defaultCollectionView,
                  dropdownColor: cardBg,
                  style: TextStyle(color: headerColor, fontSize: 14, fontWeight: FontWeight.w600),
                  underline: const SizedBox(),
                  onChanged: (String? newValue) async {
                    if (newValue != null) {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString('my_collection_default_tab', newValue);
                      setState(() {
                        _defaultCollectionView = newValue;
                      });
                    }
                  },
                  items: dropdownItems.entries.map<DropdownMenuItem<String>>((entry) {
                    return DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(entry.value),
                    );
                  }).toList(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdvancedTools(BuildContext context) {
    if (widget.testSkipInitialLoad || !AuthService.isBetaTester) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF31333F);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          title: Text(
            'Developer & Auditing Tools',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: headerColor),
          ),
          subtitle: Text(
            'Access internal diagnostics and developer tools',
            style: TextStyle(fontSize: 12, color: descColor),
          ),
          leading: const Icon(Icons.developer_mode, color: Color(0xFFF63366)),
          childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            _buildBetaInspectorCard(context),
            const SizedBox(height: 16),
            // ITEM 8: Clear Demo Coins button (soft-archive only, no delete)
            _buildClearDemoCoinsCard(context),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  /// ITEM 8: Clear Demo Coins card — calls POST /api/sandbox/clear (server-side).
  /// Soft-archives all is_demo == true coins by setting is_demo_cleared: true.
  /// Never deletes documents or mutations IDs.
  Widget _buildClearDemoCoinsCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF0F1C2E) : const Color(0xFFFFF3E0);
    final borderColor = Colors.orange.withAlpha(160);
    final textColor = isDark ? Colors.orange.shade200 : Colors.orange.shade900;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const Icon(Icons.science_outlined, color: Colors.orange, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Clear Demo Coins',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Hide all seeded demo coins from your collection. '
                  'This does not delete anything — data is soft-archived.',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? Colors.orange.shade300
                        : Colors.orange.shade800,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: () => _confirmAndClearDemoCoins(context),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.orange,
              side: const BorderSide(color: Colors.orange),
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndClearDemoCoins(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Demo Coins?'),
        content: const Text(
          'This will hide all seeded demo coins from your collection view. '
          'No data is deleted — this is a soft-archive only. '
          'You can re-seed from the getting started guide if needed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
            child: const Text('Clear Demo Coins'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    try {
      final idToken = await FirebaseAuth.instance.currentUser?.getIdToken();
      if (idToken == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Please sign in to clear demo coins.')),
          );
        }
        return;
      }

      final response = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/sandbox/clear'),
      );

      if (!context.mounted) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final count = data['archived'] as int? ?? 0;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(count > 0
                ? 'Demo coins cleared: $count coins soft-archived.'
                : 'No demo coins found to clear.'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Could not clear demo coins. Please try again.'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Network error. Please try again.')),
        );
      }
    }
  }

  Widget _buildPrivacyCard(BuildContext context) {
    final opted = _photoSharingOptedIn;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF31333F);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);
    final toggleBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF63366).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.volunteer_activism,
                      color: Color(0xFFF63366), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Privacy & Photo Sharing',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: headerColor),
                      ),
                      Text(
                        'Control how your coin photos are used',
                        style: TextStyle(
                            fontSize: 12, color: descColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            // Toggle row
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: toggleBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Contribute photos to reference library',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: headerColor),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          opted == null
                              ? 'Loading preference…'
                              : opted
                                  ? 'Your personal photos may be used as reference '
                                    'images for other collectors. No personal info is shared.'
                                  : 'Your personal photos are kept private and '
                                    'will not be shared with other users.',
                          style: TextStyle(
                              fontSize: 12, color: descColor, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  opted == null
                      ? const SizedBox(
                          width: 40,
                          height: 24,
                          child: Center(
                              child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFFF63366)))))
                      : Switch(
                          value: opted,
                          activeThumbColor: const Color(0xFFF63366),
                          onChanged: (val) async {
                            setState(() => _photoSharingOptedIn = val);
                            final messenger = ScaffoldMessenger.of(context);
                            await PhotoSharingService.saveConsent(
                                optedIn: val);
                            if (mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(val
                                      ? 'Photo sharing enabled. Thank you! 🎉'
                                      : 'Photo sharing disabled. Your photos stay private.'),
                                  backgroundColor: val
                                      ? const Color(0xFF4CAF50)
                                      : const Color(0xFF64748B),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          },
                        ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Fine print
            Row(
              children: [
                const Icon(Icons.lock_outline,
                    size: 13, color: Color(0xFF94A3B8)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Only photos you upload are considered. '
                    'Images are reviewed before being added to the library.',
                    style: TextStyle(
                        fontSize: 11,
                        color: descColor,
                        height: 1.4),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildValuationPreferencesCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF31333F);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4A843).withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.account_balance_wallet_outlined,
                      color: Color(0xFFD4A843), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Valuation Preferences',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: headerColor,
                        ),
                      ),
                      Text(
                        'Configure how portfolio metrics are displayed',
                        style: TextStyle(fontSize: 13, color: descColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Advanced Numismatist View',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: headerColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Shows CPG Retail, Wholesale, and Ask values simultaneously. If disabled, simplifies dashboard and division totals to Estate / Liquidation View.',
                        style: TextStyle(fontSize: 12, color: descColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Switch.adaptive(
                  value: _advancedValuationMode,
                  activeThumbColor: const Color(0xFFD4A843),
                  onChanged: (val) async {
                    await ValuationModeService.setAdvancedMode(val);
                    setState(() {
                      _advancedValuationMode = val;
                    });
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(val
                              ? 'Advanced Numismatist View enabled! Showing Bid, Ask, and CPG.'
                              : 'Estate / Liquidation View active.'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDangerZoneCard(BuildContext context) {

    final countText = _clearCoinCount != null
        ? '$_clearCoinCount item${_clearCoinCount == 1 ? '' : 's'}'
        : 'loading...';
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFFFFE4E6),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 20),
                SizedBox(width: 8),
                Text('Danger Zone',
                    style: TextStyle(
                        color: Color(0xFFDC2626),
                        fontWeight: FontWeight.bold,
                        fontSize: 15)),
                SizedBox(width: 8),
                Text('— irreversible actions',
                    style: TextStyle(color: Color(0xFF9F1239), fontSize: 13)),
              ],
            ),
          ),
          // Action row
          Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFE4E6),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.delete_sweep_rounded,
                      color: Color(0xFFDC2626)),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Clear Entire Collection',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Color(0xFF0F172A))),
                      const SizedBox(height: 4),
                      Text(
                        'Permanently delete $countText from $_defaultClearTarget. '
                        'Receipts and import history are not affected.',
                        style: const TextStyle(
                            color: Color(0xFF64748B), fontSize: 13, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                _clearRunning
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Color(0xFFDC2626)))
                    : ElevatedButton.icon(
                        icon: const Icon(Icons.delete_forever, size: 18),
                        label: const Text('Clear'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 14),
                        ),
                        onPressed: () => _showClearConfirmDialog(context),
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Dedup Sweep ─────────────────────────────────────────────────────────

  Widget _buildDedupCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFFF97316).withAlpha(30) : const Color(0xFFFFF7ED),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.find_replace_rounded,
                color: Color(0xFFF97316)),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Find & Merge Duplicates',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: headerColor)),
                const SizedBox(height: 4),
                Text(
                  _dedupResults == null
                      ? 'Scan your collection for coins that may have been imported more than once.'
                      : 'Found ${_dedupResults!["duplicate_groups"]} duplicate group(s) in ${_dedupResults!["total_coins"]} coins.',
                  style: TextStyle(color: descColor, fontSize: 14),
                ),
              ],
            ),
          ),
          const SizedBox(width: 24),
          _dedupRunning
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Color(0xFFF97316)))
              : ElevatedButton(
                  onPressed: _runDedupSweep,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF97316),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 16),
                  ),
                  child: Text(_dedupResults == null ? 'Scan Now' : 'Re-Scan'),
                ),
        ],
      ),
    );
  }

  Future<void> _runDedupSweep() async {
    if (!GuestSeedService.canDownload) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sign in to use duplicate detection.')));
      return;
    }
    setState(() => _dedupRunning = true);
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse('$_apiUrl/api/dedup_sweep'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'user_email': AuthService.userEmail},
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        setState(() => _dedupResults = data);
        if (mounted) _showDedupResultsDialog(data);
      } else {
        throw Exception('HTTP ${resp.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Sweep failed. Please try again.')),
                backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _dedupRunning = false);
    }
  }

  void _showDedupResultsDialog(Map<String, dynamic> data) {
    final groups =
        (data['duplicates'] as List).cast<Map<String, dynamic>>();
    showDialog<void>(
      context: context,
      builder: (ctx) => _DedupDialog(
        groups: groups,
        userEmail: AuthService.userEmail,
        onDeleted: (docId) async {
          await FirebaseFirestore.instance
              .collection(AuthService.coinsPath)
              .doc(docId)
              .delete();
          // Re-run sweep to refresh results
          if (mounted) _runDedupSweep();
        },
      ),
    );
  }

  // ── Morgan Settings Card ────────────────────────────────────────────────────
  Widget _buildMorganCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<String?>(
      future: MorganPrefs.getPreferredName(),
      builder: (ctx, snap) {
        final name = (snap.data ?? '').isNotEmpty ? snap.data! : null;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark 
                  ? const [Color(0xFF0B1220), Color(0xFF112240)]
                  : const [Color(0xFFF8FAFC), Color(0xFFE2E8F0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: const Color(0xFFD4A843).withAlpha(isDark ? 60 : 120), width: 1.5),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                // Avatar
                Container(
                  width: 52, height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [Color(0xFFD4A843), Color(0xFF8B6914)],
                    ),
                    border: Border.all(
                        color: const Color(0xFFD4A843).withAlpha(120), width: 2),
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/morgan_avatar.png',
                      fit: BoxFit.cover,
                      errorBuilder: (ctx2, err, stack) => const Icon(
                          Icons.smart_toy_rounded,
                          color: Colors.white, size: 26),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                // Text
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Morgan — Your AI Guide',
                          style: TextStyle(
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                              fontSize: 15,
                              fontWeight: FontWeight.bold)),
                      const SizedBox(height: 3),
                      Text(
                        name != null
                            ? 'Morgan knows you as "$name"'
                            : 'Tell Morgan your name to personalise your experience',
                        style: TextStyle(
                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Button
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2DD4BF),
                    foregroundColor: Colors.black87,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    elevation: 0,
                  ),
                  onPressed: () async {
                    final changed = await showMorganSettings(context);
                    if (changed && mounted) setState(() {});
                  },
                  child: const Text('Personalise',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCollectorMemoryCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<Map<String, dynamic>>(
      future: widget.testSkipInitialLoad
          ? Future.value(CollectorProfileService.defaultProfile)
          : CollectorProfileService.getProfile(),
      builder: (ctx, snap) {
        final profile = snap.data ?? CollectorProfileService.defaultProfile;
        final targetMin = (profile['target_grade_min'] ?? '').toString();
        final targetMax = (profile['target_grade_max'] ?? '').toString();
        final servicesList = profile['preferred_services'] as List? ?? ['PCGS', 'NGC'];
        final services = servicesList.map((e) => e.toString()).join(', ');
        final rawGoal = (profile['investment_goal'] ?? 'numismatic_study').toString();
        final isOptedIn = profile['opt_in_chat_extraction'] != false;

        String gradeSummary;
        if (targetMin.isNotEmpty && targetMax.isNotEmpty) {
          gradeSummary = '$targetMin → $targetMax';
        } else if (targetMin.isNotEmpty) {
          gradeSummary = 'Min $targetMin';
        } else if (targetMax.isNotEmpty) {
          gradeSummary = 'Max $targetMax';
        } else {
          gradeSummary = 'Unset (Full Sheldon 1–70)';
        }

        String goalSummary;
        if (rawGoal == 'estate_planning') {
          goalSummary = 'Estate Planning';
        } else if (rawGoal == 'commercial_trade') {
          goalSummary = 'Commercial Trade';
        } else {
          goalSummary = 'Numismatic Study';
        }

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark 
                  ? const [Color(0xFF0F172A), Color(0xFF1E1B4B)]
                  : const [Color(0xFFF8FAFC), Color(0xFFEDE9FE)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: const Color(0xFF8B5CF6).withAlpha(isDark ? 80 : 120),
              width: 1.5,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
                    ),
                    border: Border.all(
                      color: const Color(0xFFA78BFA).withAlpha(120),
                      width: 2,
                    ),
                  ),
                  child: const Center(
                    child: MorganOwlAvatar(size: 32),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Learned Preferences & AI Memory',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: isOptedIn
                                  ? const Color(0xFF10B981).withAlpha(40)
                                  : const Color(0xFF64748B).withAlpha(40),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isOptedIn ? const Color(0xFF10B981) : const Color(0xFF64748B),
                              ),
                            ),
                            child: Text(
                              isOptedIn ? 'Active' : 'Paused',
                              style: TextStyle(
                                color: isOptedIn ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669)) : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Target Grades: $gradeSummary  •  Services: ${services.isEmpty ? 'None' : services}  •  Goal: $goalSummary',
                        style: TextStyle(color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569), fontSize: 13),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Continuous in-context learning personalizes Morgan and document scanning to your terminology, grading standards, and collection goals.',
                        style: TextStyle(color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF8B5CF6),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    elevation: 0,
                  ),
                  onPressed: () => _showCollectorMemoryDialog(profile),
                  child: const Text(
                    'Configure AI Memory',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showCollectorMemoryDialog(Map<String, dynamic> initialProfile) async {
    final gradeOptions = [
      'Unset',
      'PO-01', 'FR-02', 'AG-03', 'G-04', 'VG-08', 'F-12', 'VF-20', 'VF-30',
      'XF-40', 'XF-45', 'AU-50', 'AU-55', 'AU-58',
      'MS-60', 'MS-61', 'MS-62', 'MS-63', 'MS-64', 'MS-65', 'MS-66', 'MS-67', 'MS-68', 'MS-69', 'MS-70',
      'PR-65', 'PR-67', 'PR-70'
    ];
    final allServices = ['PCGS', 'NGC', 'CACG', 'CAC', 'ANACS', 'ICG'];
    final goalOptions = [
      {'value': 'numismatic_study', 'label': 'Numismatic Study'},
      {'value': 'estate_planning', 'label': 'Estate Planning'},
      {'value': 'commercial_trade', 'label': 'Commercial Trade'},
    ];

    String targetMin = (initialProfile['target_grade_min'] ?? '').toString();
    if (!gradeOptions.contains(targetMin)) targetMin = 'Unset';

    String targetMax = (initialProfile['target_grade_max'] ?? '').toString();
    if (!gradeOptions.contains(targetMax)) targetMax = 'Unset';

    List<String> selectedServices = List<String>.from(
      (initialProfile['preferred_services'] as List? ?? ['PCGS', 'NGC']).map((e) => e.toString())
    );

    String selectedGoal = (initialProfile['investment_goal'] ?? 'numismatic_study').toString();
    if (!goalOptions.any((g) => g['value'] == selectedGoal)) {
      selectedGoal = 'numismatic_study';
    }
    bool optInExtraction = initialProfile['opt_in_chat_extraction'] != false;
    bool isSaving = false;

    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Dialog(
              backgroundColor: const Color(0xFF0F172A),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFF334155), width: 1.5),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 600,
                  maxHeight: MediaQuery.of(context).size.height * 0.85,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF8B5CF6).withAlpha(40),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const MorganOwlAvatar(size: 28),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              'Learned Preferences & AI Memory',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white54),
                            onPressed: isSaving ? null : () => Navigator.pop(dialogCtx, false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Customize your personal episodic AI memory. Gemini and Morgan will dynamically factor these preferences into grading reviews, checklist scanning, and estate solvers.',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                      ),
                      const SizedBox(height: 20),
                      const Divider(color: Color(0xFF334155)),
                      const SizedBox(height: 16),

                      // Preferred Services Multi-Select
                      const Text(
                        'Preferred Grading Services',
                        style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: allServices.map((svc) {
                          final isSelected = selectedServices.contains(svc);
                          return FilterChip(
                            label: Text(svc),
                            selected: isSelected,
                            selectedColor: const Color(0xFF8B5CF6).withAlpha(60),
                            backgroundColor: const Color(0xFF1E293B),
                            checkmarkColor: const Color(0xFFA78BFA),
                            labelStyle: TextStyle(
                              color: isSelected ? const Color(0xFFA78BFA) : const Color(0xFFCBD5E1),
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            ),
                            side: BorderSide(
                              color: isSelected ? const Color(0xFF8B5CF6) : const Color(0xFF475569),
                            ),
                            onSelected: (checked) {
                              setModalState(() {
                                if (checked) {
                                  selectedServices.add(svc);
                                } else {
                                  selectedServices.remove(svc);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),

                      // Target Grade Range
                      const Text(
                        'Target Grade Range (Minimum & Maximum)',
                        style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: targetMin,
                              dropdownColor: const Color(0xFF1E293B),
                              decoration: InputDecoration(
                                labelText: 'Minimum Grade',
                                labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                                filled: true,
                                fillColor: const Color(0xFF1E293B),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(color: Color(0xFF475569)),
                                ),
                              ),
                              style: const TextStyle(color: Colors.white),
                              items: gradeOptions.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                              onChanged: (val) {
                                if (val != null) setModalState(() => targetMin = val);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Text('to', style: TextStyle(color: Colors.white54)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: targetMax,
                              dropdownColor: const Color(0xFF1E293B),
                              decoration: InputDecoration(
                                labelText: 'Maximum Grade',
                                labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                                filled: true,
                                fillColor: const Color(0xFF1E293B),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(color: Color(0xFF475569)),
                                ),
                              ),
                              style: const TextStyle(color: Colors.white),
                              items: gradeOptions.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                              onChanged: (val) {
                                if (val != null) setModalState(() => targetMax = val);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Numismatic / Investment Goal
                      const Text(
                        'Numismatic / Investment Focus',
                        style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: selectedGoal,
                        dropdownColor: const Color(0xFF1E293B),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: const Color(0xFF1E293B),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: Color(0xFF475569)),
                          ),
                        ),
                        style: const TextStyle(color: Colors.white),
                        items: goalOptions.map((item) {
                          return DropdownMenuItem<String>(
                            value: item['value'],
                            child: Text(item['label']!),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) setModalState(() => selectedGoal = val);
                        },
                      ),
                      const SizedBox(height: 20),

                      // Continuous Extraction Toggle
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Continuous In-Context AI Memory',
                          style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Automatically learn from manual field corrections in Review Hub and chat sessions.',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                        ),
                        value: optInExtraction,
                        activeThumbColor: const Color(0xFF8B5CF6),
                        onChanged: (val) => setModalState(() => optInExtraction = val),
                      ),
                      const SizedBox(height: 24),
                      const Divider(color: Color(0xFF334155)),
                      const SizedBox(height: 16),

                      // Dialog Action Row
                      Row(
                        children: [
                          TextButton.icon(
                            icon: const Icon(Icons.restart_alt, color: Color(0xFFEF4444), size: 18),
                            label: const Text(
                              'Reset to Defaults',
                              style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final confirm = await showDialog<bool>(
                                      context: dialogCtx,
                                      builder: (alertCtx) => AlertDialog(
                                        backgroundColor: const Color(0xFF0F172A),
                                        title: const Text('Reset AI Memory?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                        content: const Text(
                                          'This will reset your personalized collector memory, preferred services, and grading rules to standard defaults.',
                                          style: TextStyle(color: Color(0xFFCBD5E1)),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(alertCtx, false),
                                            child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                                          ),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                                            onPressed: () => Navigator.pop(alertCtx, true),
                                            child: const Text('Reset', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm == true) {
                                      setModalState(() => isSaving = true);
                                      await CollectorProfileService.resetProfile();
                                      if (dialogCtx.mounted) Navigator.pop(dialogCtx, true);
                                    }
                                  },
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: isSaving ? null : () => Navigator.pop(dialogCtx, false),
                            child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF8B5CF6),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    setModalState(() => isSaving = true);
                                    final success = await CollectorProfileService.updateProfile({
                                      'preferred_services': selectedServices,
                                      'target_grade_min': targetMin == 'Unset' ? '' : targetMin,
                                      'target_grade_max': targetMax == 'Unset' ? '' : targetMax,
                                      'investment_goal': selectedGoal,
                                      'opt_in_chat_extraction': optInExtraction,
                                    });
                                    if (dialogCtx.mounted) {
                                      Navigator.pop(dialogCtx, success);
                                    }
                                  },
                            child: isSaving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Text('Save Preferences', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (updated == true) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🧠 AI Memory & Collector Preferences saved successfully!'),
          backgroundColor: Color(0xFF10B981),
        ),
      );
      setState(() {});
    }
  }

  Widget _buildSettingsCard(BuildContext context, {required IconData icon, required String title, required String description, required String actionLabel, required VoidCallback onAction, bool isPrimary = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final headerColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    final iconBgColor = isPrimary 
        ? (isDark ? const Color(0xFF1E3A8A).withAlpha(50) : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF334155).withAlpha(50) : const Color(0xFFF1F5F9));
        
    final iconColor = isPrimary 
        ? const Color(0xFF3B82F6) 
        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: iconBgColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: headerColor)),
                const SizedBox(height: 4),
                Text(description, style: TextStyle(color: descColor, fontSize: 14)),
              ],
            ),
          ),
          const SizedBox(width: 24),
          ElevatedButton(
            onPressed: onAction,
            style: ElevatedButton.styleFrom(
              backgroundColor: isPrimary 
                  ? const Color(0xFF3B82F6) 
                  : (isDark ? const Color(0xFF334155) : Colors.white),
              foregroundColor: isPrimary 
                  ? Colors.white 
                  : (isDark ? Colors.white : const Color(0xFF0F172A)),
              elevation: isPrimary ? 2 : 0,
              side: isPrimary 
                  ? null 
                  : BorderSide(color: isDark ? const Color(0xFF475569) : const Color(0xFFE2E6E9)),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            ),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }



  void _showCreateAccountDialog(BuildContext context) {
    final theme = Theme.of(context);
    final cardBg = theme.cardColor;
    final headerColor = theme.textTheme.titleMedium?.color ?? Colors.white;
    final descColor = theme.textTheme.bodyMedium?.color ?? Colors.grey;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        title: Text('Create a Free Account', style: TextStyle(color: headerColor)),
        content: Text(
            'Collection export is available to registered users. Create a free account to download your collection \u2014 your current session will be saved automatically.',
            style: TextStyle(color: descColor)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Not Now', style: TextStyle(color: descColor))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1565C0)),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Create Account', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

// ─── Duplicate Results Dialog ─────────────────────────────────────────────────

class _DedupDialog extends StatefulWidget {
  final List<Map<String, dynamic>> groups;
  final Future<void> Function(String docId) onDeleted;
  final String userEmail;

  const _DedupDialog({
    required this.groups,
    required this.onDeleted,
    required this.userEmail,
  });

  @override
  State<_DedupDialog> createState() => _DedupDialogState();
}

class _DedupDialogState extends State<_DedupDialog> {
  final Set<String> _deleting = {};
  bool _autoCleanRunning = false;

  static const _apiUrl = kApiBaseUrl;

  // Groups the auto-clean will process: invoice + attribute (NOT possible)
  int get _cleanableGroupCount =>
      widget.groups.where((g) =>
        g['match_type'] == 'invoice' || g['match_type'] == 'attribute').length;

  Future<void> _autoClean() async {
    final nav = Navigator.of(context);

    // Build cleanable groups: invoice + attribute matches (NOT possible)
    final cleanableGroups = widget.groups
        .where((g) =>
            g['match_type'] == 'invoice' || g['match_type'] == 'attribute')
        .toList();

    // Count how many coins would be deleted
    int willDelete = 0;
    for (final g in cleanableGroups) {
      final coins = (g['coins'] as List).cast<Map<String, dynamic>>();
      willDelete += coins.length - 1; // keep 1, delete rest
    }

    // Show detailed preview before committing
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 560),
          child: Column(
            children: [
              // Header
              Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
                decoration: const BoxDecoration(
                  color: Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFE11D48), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Review: $willDelete coin${willDelete == 1 ? '' : 's'} will be deleted',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Invoice Match groups: same Invoice # + Item # imported twice.\n'
                          'Attribute Match groups: identical coin on the same purchase date.\n'
                          '🔵 Multiple Copies are NOT auto-cleaned — those need manual review.\n'
                          'One copy per group is always kept (shown in green).',
                          style: TextStyle(
                              color: Color(0xFF64748B), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(ctx, false),
                  ),
                ]),
              ),
              // Scrollable preview
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: cleanableGroups.length,
                  itemBuilder: (_, gi) {
                    final group = cleanableGroups[gi];
                    final coins = (group['coins'] as List)
                        .cast<Map<String, dynamic>>();
                    final isInvoice = (group['match_type'] as String? ?? '') == 'invoice';
                    final invLabel = isInvoice
                        ? 'Invoice ${coins.first['invoice']} · '
                        : '';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Group label
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              '$invLabel'
                              '${coins.first['year']} ${coins.first['denom']}'
                              '${((coins.first['theme'] as String?) ?? '').isNotEmpty ? ' · ${coins.first['theme']}' : ''}'
                              '${!isInvoice && ((coins.first['date'] as String?) ?? '').isNotEmpty ? ' · ${coins.first['date']}' : ''}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: Color(0xFF0F172A)),
                            ),
                          ),
                          ...coins.asMap().entries.map((e) {
                            final keep = e.key == 0;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 3),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: keep
                                    ? const Color(0xFFF0FDF4)
                                    : const Color(0xFFFFF1F2),
                                border: Border.all(
                                    color: keep
                                        ? const Color(0xFFBBF7D0)
                                        : const Color(0xFFFFCDD2)),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(children: [
                                Icon(
                                  keep
                                      ? Icons.check_circle_outline
                                      : Icons.delete_outline,
                                  size: 14,
                                  color: keep
                                      ? const Color(0xFF16A34A)
                                      : const Color(0xFFE11D48),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    [
                                      if (((e.value['year'] as String?) ?? '').isNotEmpty) e.value['year'],
                                      if (((e.value['mint'] as String?) ?? '').isNotEmpty) e.value['mint'],
                                      if (((e.value['cond'] as String?) ?? '').isNotEmpty) e.value['cond'],
                                      if (((e.value['date'] as String?) ?? '').isNotEmpty) 'Date: ${e.value['date']}',
                                    ].join(' · '),
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: keep
                                            ? const Color(0xFF15803D)
                                            : const Color(0xFF9F1239)),
                                  ),
                                ),
                                Text(
                                  keep ? 'KEEP' : 'DELETE',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: keep
                                          ? const Color(0xFF16A34A)
                                          : const Color(0xFFE11D48)),
                                ),
                              ]),
                            );
                          }),
                          if (gi < cleanableGroups.length - 1)
                            const Divider(height: 16),
                        ],
                      ),
                    );
                  },
                ),
              ),
              // Footer buttons
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel — Keep Everything'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.delete_sweep, size: 18),
                      label: Text('Delete $willDelete Duplicate${willDelete == 1 ? '' : 's'}'),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirm != true) return;

    setState(() => _autoCleanRunning = true);
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse('$_apiUrl/api/dedup_sweep/auto_clean'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'user_email': widget.userEmail},
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final deleted = data['coins_deleted'] as int;
        final cleaned = data['groups_cleaned'] as int;
        if (mounted) {
          nav.pop(); // close dedup dialog
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
              '✅ Cleaned $cleaned groups — $deleted duplicate coins removed. '
              'Run Scan Now again to verify.'),
            backgroundColor: const Color(0xFF16A34A),
            duration: const Duration(seconds: 6),
          ));
        }
      } else {
        throw Exception('HTTP ${resp.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(NumistaErrorHelper.toUserFriendly(e, fallback: 'Auto-clean failed. Please try again.')),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _autoCleanRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 620),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
              decoration: const BoxDecoration(
                color: Color(0xFFFFF7ED),
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.find_replace_rounded,
                      color: Color(0xFFF97316), size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.groups.isEmpty
                              ? '✅ No Duplicates Found'
                              : '${widget.groups.length} Duplicate Group${widget.groups.length == 1 ? '' : 's'} Found',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                              color: Color(0xFF0F172A)),
                        ),
                        if (widget.groups.isNotEmpty)
                          const Text(
                            'Tap Delete on the copy you want to remove. The first entry is suggested to keep.',
                            style: TextStyle(
                                color: Color(0xFF64748B), fontSize: 13),
                          ),
                        // Auto-clean prompt when cleanable groups exist
                        if (_cleanableGroupCount > 0) ...[
                          const SizedBox(height: 6),
                          Text(
                            '$_cleanableGroupCount group${_cleanableGroupCount == 1 ? '' : 's'} can be auto-cleaned.',
                            style: const TextStyle(
                                color: Color(0xFFEA580C),
                                fontSize: 12,
                                fontWeight: FontWeight.w600),
                          ),
                        ],
                      ],
                    ),
                  ),
                  // Auto-clean button
                  if (_cleanableGroupCount > 0)
                    _autoCleanRunning
                        ? const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFFE11D48))),
                          )
                        : TextButton.icon(
                            onPressed: _autoClean,
                            icon: const Icon(Icons.auto_fix_high,
                                size: 16, color: Color(0xFFE11D48)),
                            label: const Text('Auto-Clean',
                                style: TextStyle(
                                    color: Color(0xFFE11D48),
                                    fontWeight: FontWeight.bold)),
                          ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            // Body
            Expanded(
              child: widget.groups.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.verified_outlined,
                                size: 56, color: Color(0xFF22C55E)),
                            SizedBox(height: 16),
                            Text('Your collection is clean!',
                                style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0F172A))),
                            SizedBox(height: 8),
                            Text('No duplicate coins were detected.',
                                style: TextStyle(color: Color(0xFF64748B))),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: widget.groups.length,
                      separatorBuilder: (_, i) => const Divider(height: 24),
                      itemBuilder: (_, gi) {
                        final group = widget.groups[gi];
                        final coins = (group['coins'] as List)
                            .cast<Map<String, dynamic>>();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Group header
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    // Match type badge — three tiers
                                    Builder(builder: (context) {
                                      final matchType = group['match_type'] as String? ?? 'attribute';
                                      Color bgColor;
                                      Color textColor;
                                      String label;
                                      switch (matchType) {
                                        case 'invoice':
                                          bgColor   = const Color(0xFFFEE2E2);
                                          textColor = const Color(0xFFDC2626);
                                          label     = '🔴 Invoice Match';
                                        case 'possible':
                                          bgColor   = const Color(0xFFEFF6FF);
                                          textColor = const Color(0xFF1D4ED8);
                                          label     = '🔵 Multiple Copies';
                                        default:
                                          bgColor   = const Color(0xFFFEF3C7);
                                          textColor = const Color(0xFFB45309);
                                          label     = '🟡 ${coins.length} copies';
                                      }
                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: bgColor,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(label,
                                          style: TextStyle(
                                            color: textColor,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                      );
                                    }),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Builder(builder: (context) {
                                        final theme = (coins.first['theme'] as String? ?? '').trim();
                                        final label = theme.isNotEmpty
                                            ? '${coins.first['year']} ${coins.first['denom']} · $theme'
                                            : '${coins.first['year']} ${coins.first['denom']} — ${coins.first['series']}';
                                        return Text(
                                          label,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF0F172A)),
                                          overflow: TextOverflow.ellipsis,
                                        );
                                      }),
                                    ),
                                  ]),
                                  // Explanatory note for possible duplicates
                                  if ((group['match_type'] as String? ?? '') == 'possible')
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                         'Same coin type stored in multiple locations — '
                                         'may be intentional. Review manually.',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF1D4ED8),
                                            fontStyle: FontStyle.italic),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            // Each coin in the group
                            ...coins.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final coin = entry.value;
                              final docId = coin['id'] as String;
                              final isDeleting = _deleting.contains(docId);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: idx == 0
                                      ? const Color(0xFFF0FDF4)
                                      : const Color(0xFFFFF1F2),
                                  border: Border.all(
                                    color: idx == 0
                                        ? const Color(0xFFBBF7D0)
                                        : const Color(0xFFFFCDD2),
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      idx == 0
                                          ? Icons.check_circle_outline
                                          : Icons.content_copy_outlined,
                                      size: 16,
                                      color: idx == 0
                                          ? const Color(0xFF16A34A)
                                          : const Color(0xFFE11D48),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        [
                                          if ((coin['year'] as String).isNotEmpty)
                                            coin['year'],
                                          if ((coin['mint'] as String).isNotEmpty)
                                            coin['mint'],
                                          coin['denom'],
                                          if ((coin['cond'] as String).isNotEmpty)
                                            coin['cond'],
                                          if ((coin['invoice'] as String).isNotEmpty)
                                            'Inv: ${coin['invoice']}',
                                          if ((coin['date'] as String).isNotEmpty)
                                            coin['date'],
                                        ].join(' · '),
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: idx == 0
                                              ? const Color(0xFF15803D)
                                              : const Color(0xFF9F1239),
                                        ),
                                      ),
                                    ),
                                    if (idx == 0)
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(horizontal: 8),
                                        child: Text('Keep',
                                            style: TextStyle(
                                                color: Color(0xFF16A34A),
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12)),
                                      )
                                    else
                                      TextButton.icon(
                                        onPressed: isDeleting
                                            ? null
                                            : () async {
                                                final nav = Navigator.of(context);
                                                setState(() =>
                                                    _deleting.add(docId));
                                                await widget.onDeleted(docId);
                                                if (mounted) nav.pop();
                                              },
                                        icon: isDeleting
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                        strokeWidth: 2))
                                            : const Icon(Icons.delete_outline,
                                                size: 16),
                                        label: const Text('Delete'),
                                        style: TextButton.styleFrom(
                                          foregroundColor:
                                              const Color(0xFFE11D48),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        );
                      },
                    ),
            ),
            // Footer
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// PAID-CHECKOUT-FIX (R5-04): Account Plan & Billing card rendered inside
/// SettingsScreen -> Account Management, with distinct Compare Plans & Upgrade
/// vs Manage Subscription & Receipts rows and a friendly dialog when no Stripe
/// billing account exists yet.
class SettingsPlanBillingCard extends StatefulWidget {
  @visibleForTesting
  final Future<SubscriptionStatusSnapshot?> Function(String uid)? statusFetcherOverride;
  @visibleForTesting
  final Future<CustomerPortalResult> Function()? portalStarterOverride;
  @visibleForTesting
  final VoidCallback? onOpenPricingOverride;
  @visibleForTesting
  final String? initialStripeStatusOverride;

  static String? extractStripeStatus(Uri uri) {
    final direct = (uri.queryParameters['stripe'] ?? '').trim().toLowerCase();
    if (direct == 'success' || direct == 'cancel') return direct;
    if (uri.fragment.contains('stripe=')) {
      final fragUri = Uri.tryParse(uri.fragment);
      final fragVal = (fragUri?.queryParameters['stripe'] ?? '').trim().toLowerCase();
      if (fragVal == 'success' || fragVal == 'cancel') return fragVal;
    }
    return null;
  }

  const SettingsPlanBillingCard({
    super.key,
    this.statusFetcherOverride,
    this.portalStarterOverride,
    this.onOpenPricingOverride,
    this.initialStripeStatusOverride,
  });

  @override
  State<SettingsPlanBillingCard> createState() => _SettingsPlanBillingCardState();
}

class _SettingsPlanBillingCardState extends State<SettingsPlanBillingCard> {
  SubscriptionStatusSnapshot? _subscriptionStatus;
  bool _openingBillingPortal = false;
  String? _stripeReturnStatus;
  bool _retriedAfterSuccess = false;

  @override
  void initState() {
    super.initState();
    _stripeReturnStatus = widget.initialStripeStatusOverride ??
        WelcomeScreen.pendingStripeStatus ??
        SettingsPlanBillingCard.extractStripeStatus(Uri.base);
    WelcomeScreen.pendingStripeStatus = null;
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    try {
      String uid = '';
      if (widget.statusFetcherOverride != null) {
        uid = 'test_uid';
      } else {
        final user = FirebaseAuth.instance.currentUser;
        if (user == null || user.isAnonymous) return;
        uid = user.uid;
      }
      final fetcher = widget.statusFetcherOverride ??
          ((String id) => StripeService.fetchSubscriptionStatus(uid: id));
      final snap = await fetcher(uid);
      if (mounted && snap != null) {
        setState(() => _subscriptionStatus = snap);
        // R5-08: If Stripe redirected before webhook finished writing, retry once.
        if (_stripeReturnStatus == 'success' &&
            !_retriedAfterSuccess &&
            !snap.hasPaidSubscription &&
            !snap.lifetimeFamilyEstate &&
            widget.statusFetcherOverride == null) {
          _retriedAfterSuccess = true;
          Future<void>.delayed(const Duration(seconds: 2), () {
            if (mounted) _loadStatus();
          });
        }
      }
    } catch (_) {}
  }

  String _currentPlanSummaryLabel() {
    final s = _subscriptionStatus;
    if (s == null) return 'Account Plan & Billing';
    if (s.lifetimeFamilyEstate) {
      return 'Current Plan: ${s.planDisplayName} (${s.planLimitsSummary})';
    }
    if (s.isFoundingBeta && s.hasActiveRecurringSubscription) {
      return 'Current Plan: ${s.planDisplayName} + Founding Beta (Unlimited items · Legal Estate Suite)';
    }
    if (s.isFoundingBeta) {
      return 'Current Plan: Founding Beta (Unlimited items · Legal Estate Suite)';
    }
    return 'Current Plan: ${s.planDisplayName} (${s.planLimitsSummary})';
  }

  Widget _buildStripeReturnBanner() {
    if (_stripeReturnStatus != 'success' && _stripeReturnStatus != 'cancel') {
      return const SizedBox.shrink();
    }
    final isSuccess = _stripeReturnStatus == 'success';
    final s = _subscriptionStatus;
    final String title;
    final String subtitle;
    if (isSuccess) {
      if (s != null && (s.hasPaidSubscription || s.lifetimeFamilyEstate)) {
        title = "You're now on ${s.planDisplayName}!";
        subtitle = '${s.planLimitsSummary}. Your subscription is active.';
      } else {
        title = 'Checkout complete!';
        subtitle = 'Confirming your new plan access now...';
      }
    } else {
      title = 'Checkout canceled';
      subtitle = 'No charges were made. You can choose a plan anytime.';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        key: Key(isSuccess ? 'checkout_success_banner' : 'checkout_cancel_banner'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSuccess ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSuccess ? const Color(0xFF059669) : const Color(0xFFCBD5E1),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isSuccess ? Icons.check_circle_outline_rounded : Icons.info_outline_rounded,
              color: isSuccess ? const Color(0xFF059669) : const Color(0xFF475569),
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: isSuccess ? const Color(0xFF065F46) : const Color(0xFF0F172A),
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: isSuccess ? const Color(0xFF065F46) : const Color(0xFF475569),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: const Key('checkout_banner_dismiss_btn'),
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'Dismiss',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => setState(() => _stripeReturnStatus = null),
            ),
          ],
        ),
      ),
    );
  }

  void _openPricingPage() {
    if (widget.onOpenPricingOverride != null) {
      widget.onOpenPricingOverride!();
      return;
    }
    PublicInfoShell.openPricing(context, returnRoute: 'Settings & Backup');
  }

  Future<void> _handleManageBillingTap() async {
    if (_openingBillingPortal) return;
    setState(() => _openingBillingPortal = true);
    try {
      final res = widget.portalStarterOverride != null
          ? await widget.portalStarterOverride!()
          : await StripeService.openCustomerPortal();
      if (!mounted) return;
      if (!res.opened) {
        if (!res.hasBillingAccount) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              key: const Key('no_billing_account_dialog'),
              title: const Text('No Billing Account Yet'),
              content: Text(
                res.errorMessage ??
                    "You don't have a Stripe billing account yet because you haven't started a paid subscription or Lifetime purchase. Choose a plan to get started, or close this message to continue using your vault.",
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close'),
                ),
                ElevatedButton(
                  key: const Key('no_billing_choose_plan_btn'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E3A8A),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _openPricingPage();
                  },
                  child: const Text('Choose a plan'),
                ),
              ],
            ),
          );
        } else {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Billing Portal Unavailable'),
              content: Text(
                res.errorMessage ??
                    'Unable to reach Stripe billing portal right now. Please try again.',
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
      }
    } finally {
      if (mounted) setState(() => _openingBillingPortal = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sectionHeaderColor = isDark ? Colors.white70 : const Color(0xFF0F172A);
    final descColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF374151) : const Color(0xFFE2E6E9);

    return Container(
      key: const Key('settings_plan_billing_card'),
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildStripeReturnBanner(),
          Row(
            children: [
              Icon(Icons.workspace_premium_outlined,
                  color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF1E3A8A),
                  size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _currentPlanSummaryLabel(),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: sectionHeaderColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Row 1: Primary — Compare Plans & Upgrade
          Material(
            color: isDark ? const Color(0xFF1565C0) : const Color(0xFF1E3A8A),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              key: const Key('settings_plans_billing_btn'),
              onTap: _openPricingPage,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 60),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: const Row(
                  children: [
                    Icon(Icons.workspace_premium_outlined, color: Colors.white, size: 22),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Compare Plans & Upgrade',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'View all plans, vault limits, pricing, and upgrade options',
                            style: TextStyle(color: Colors.white70, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Row 2: Secondary — Manage Subscription & Receipts (Stripe Customer Portal)
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              key: const Key('settings_manage_billing_btn'),
              onTap: _openingBillingPortal ? null : _handleManageBillingTap,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 60),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.receipt_long_outlined,
                      color: isDark ? Colors.white70 : const Color(0xFF334155),
                      size: 22,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Manage Subscription & Receipts',
                                  style: TextStyle(
                                    color: sectionHeaderColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                              if (_subscriptionStatus == null ||
                                  (!_subscriptionStatus!.hasPaidSubscription &&
                                      !_subscriptionStatus!.lifetimeFamilyEstate &&
                                      !_subscriptionStatus!.hasBillingAccount)) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'For active subscribers',
                                    style: TextStyle(
                                      color: descColor,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Open the Stripe billing portal to update payment method, view invoices, or cancel',
                            style: TextStyle(color: descColor, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.open_in_new_rounded,
                      color: descColor,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
