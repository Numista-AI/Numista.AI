import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Persistent Morgan AI preferences stored in SharedPreferences.
///
/// All keys are user-scoped (prefixed with the Firebase UID) so multiple
/// accounts on the same device each have independent settings.
class MorganPrefs {
  MorganPrefs._();

  // ── Key helpers ─────────────────────────────────────────────────────────────
  static String _uid() {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? 'guest';
    } catch (_) {
      return 'guest';
    }
  }

  static String _key(String k) => 'morgan_${_uid()}_$k';

  // ── Preferred name ───────────────────────────────────────────────────────────
  /// The name Morgan uses when addressing this user (e.g. "Eric", "Sir").
  static Future<String?> getPreferredName() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_key('preferred_name'));
  }

  static Future<void> setPreferredName(String name) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key('preferred_name'), name);
  }

  // ── Setup complete flag ──────────────────────────────────────────────────────
  /// True once the user has completed the one-time name setup dialog.
  static Future<bool> isSetupDone() async {
    final p = await SharedPreferences.getInstance();
    return (p.getBool(_key('setup_done')) ?? false) ||
           (p.getBool('morgan_setup_done_global') ?? false) ||
           (p.getBool('morgan_guest_setup_done') ?? false);
  }

  static Future<void> markSetupDone() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key('setup_done'), true);
    await p.setBool('morgan_setup_done_global', true);
    await p.setBool('morgan_guest_setup_done', true);
  }

  // ── Show on startup ──────────────────────────────────────────────────────────
  /// Whether the legacy greeter flag has been written.
  ///
  /// [MorganGreeter.markSeen] stores this as the unscoped `morgan_greeter_seen`
  /// boolean. It records that the user has already been greeted. It does not
  /// by itself opt the user back in.
  static Future<bool> isSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool('morgan_greeter_seen') ?? false;
  }

  /// Whether Morgan greets the user when the app opens.
  ///
  /// An explicit settings value always wins: `setShowOnStartup(true)` shows
  /// Morgan again, and `setShowOnStartup(false)` keeps Morgan hidden. When
  /// the preference has never been set (`null`), return `!(await isSeen())`
  /// so a first visit still sees Morgan once and a previous dismiss stays
  /// dismissed. This replaces the 13 Oct 2026 "every login" default.
  static Future<bool> showOnStartup() async {
    final p = await SharedPreferences.getInstance();
    final explicit = p.getBool(_key('show_on_startup'));
    if (explicit != null) return explicit;
    return !(await isSeen());
  }

  static Future<void> setShowOnStartup(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key('show_on_startup'), value);
  }

  // ── Voice enabled (Phase 4 placeholder) ─────────────────────────────────────
  static Future<bool> isVoiceEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_key('voice_enabled')) ?? false;
  }

  static Future<void> setVoiceEnabled(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key('voice_enabled'), value);
  }

  // ── Computed display name ────────────────────────────────────────────────────
  /// Returns the Morgan-preferred name, falling back to:
  ///   Firebase displayName first word → email prefix → 'there'
  static Future<String> getDisplayName() async {
    final saved = await getPreferredName();
    if (saved != null && saved.isNotEmpty) return saved;
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }
    final raw = user?.displayName?.trim().isNotEmpty == true
        ? user!.displayName!.trim()
        : (user?.email?.split('@').first ?? 'there');
    return raw.split(' ').first;
  }

  // ── Intro video (Demo Vault, until played or dismissed) ─────────────────────
  static const String introVideoSeenKey = 'morgan_intro_video_seen_v1';

  static Future<bool> isIntroVideoSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(introVideoSeenKey) ?? false;
  }

  static Future<void> markIntroVideoSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(introVideoSeenKey, true);
  }

  /// Clears all Morgan preferences for this user.
  /// Safe to call from user-facing settings (not restricted to debug mode).
  static Future<void> clearAll() async {
    final p = await SharedPreferences.getInstance();
    final uid = _uid();
    final keys = p.getKeys().where((k) => k.startsWith('morgan_${uid}_')).toList();
    for (final k in keys) {
      await p.remove(k);
    }
    await p.remove(introVideoSeenKey);
  }
}
