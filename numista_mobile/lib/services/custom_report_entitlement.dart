import 'auth_service.dart';

/// Entitlement resolution for Custom Reports (Plan A v1.1 §6.1 & §6.2).
///
/// Standing Rule (D1):
/// All current accounts are Founding Beta Lifetime and already include Estate.
/// Any Pro & Estate (or Estate-only) grant automatically includes Founding Beta
/// Lifetime and every account with Estate access, gated via bigger-wins helpers
/// (`founding_beta`, `family_estate`, `is_lifetime_family_estate`,
/// `is_ai_qc_account`, `beta_tester`, pre-cutoff Auth signup date), NEVER
/// `stripe_tier` alone.
class CustomReportEntitlement {
  static const String demoBlockedCta =
      'Create a free account to generate reports.';

  static const Set<String> _estateTiers = {
    'estate',
    'family_estate',
    'founding_beta',
    'sovereign',
    'power_user',
  };

  static const Set<String> _fullReportTiers = {
    'pro',
    'numismatist',
    'dealer',
    'estate',
    'family_estate',
    'founding_beta',
    'sovereign',
    'power_user',
  };

  final bool isDemo;
  final bool hasEstateAccess;
  final bool hasFullAccess;
  final bool canRunStarters;
  final bool canPrint;
  final bool canUseCustomBuilder;
  final bool canSaveOrEdit;
  final bool canDownloadPdf;
  final bool canDownloadCsv;

  const CustomReportEntitlement({
    required this.isDemo,
    required this.hasEstateAccess,
    required this.hasFullAccess,
    required this.canRunStarters,
    required this.canPrint,
    required this.canUseCustomBuilder,
    required this.canSaveOrEdit,
    required this.canDownloadPdf,
    required this.canDownloadCsv,
  });

  /// Bigger-wins Estate-access check matching `EstatePlanningScreen._hasEstateAccess`
  /// and backend `tier_gatekeeper.has_estate_access`.
  static bool computeHasEstateAccess({
    Map<String, dynamic>? userDocData,
    String userEmail = '',
    DateTime? authCreationUtc,
    bool isAnonymous = false,
  }) {
    if (isAnonymous) return false;
    final data = userDocData ?? const <String, dynamic>{};
    final stripeTier =
        (data['stripe_tier'] ?? '').toString().trim().toLowerCase();
    final tier = (data['tier'] ?? '').toString().trim().toLowerCase();
    final isLifetime = data['is_lifetime_family_estate'] == true;
    final isAiQc = data['is_ai_qc_account'] == true;
    final isBetaFlag = data['beta_tester'] == true;
    final isPowerUser = data['power_user'] == true;
    final isDateBeta = AuthService.isBetaFor(
      creationUtc: authCreationUtc,
      isAnonymous: isAnonymous,
    );
    final isStaff = userEmail.trim().toLowerCase().endsWith('@numista.ai');

    return _estateTiers.contains(stripeTier) ||
        _estateTiers.contains(tier) ||
        isLifetime ||
        isAiQc ||
        isBetaFlag ||
        isPowerUser ||
        isDateBeta ||
        isStaff;
  }

  /// Resolves Custom Reports permissions (Plan A v1.1 Q1 Option A + D1 + D2).
  static CustomReportEntitlement resolve({
    required bool isDemoMode,
    Map<String, dynamic>? userDocData,
    String userEmail = '',
    DateTime? authCreationUtc,
    bool isAnonymous = false,
  }) {
    // D2: Demo mode — read-only on-screen sample preview ONLY; block Print,
    // Save, Edit, Download PDF, and Download CSV with exact CTA.
    if (isDemoMode) {
      return const CustomReportEntitlement(
        isDemo: true,
        hasEstateAccess: false,
        hasFullAccess: false,
        canRunStarters: false,
        canPrint: false,
        canUseCustomBuilder: false,
        canSaveOrEdit: false,
        canDownloadPdf: false,
        canDownloadCsv: false,
      );
    }

    final data = userDocData ?? const <String, dynamic>{};
    final stripeTier =
        (data['stripe_tier'] ?? '').toString().trim().toLowerCase();
    final tier = (data['tier'] ?? '').toString().trim().toLowerCase();

    final estateAccess = computeHasEstateAccess(
      userDocData: data,
      userEmail: userEmail,
      authCreationUtc: authCreationUtc,
      isAnonymous: isAnonymous,
    );

    final fullAccess = !isAnonymous &&
        (estateAccess ||
            _fullReportTiers.contains(stripeTier) ||
            _fullReportTiers.contains(tier));

    if (fullAccess) {
      return CustomReportEntitlement(
        isDemo: false,
        hasEstateAccess: estateAccess,
        hasFullAccess: true,
        canRunStarters: true,
        canPrint: true,
        canUseCustomBuilder: true,
        canSaveOrEdit: true,
        canDownloadPdf: true,
        canDownloadCsv: true,
      );
    }

    // Q1 Option A (Free tier, post-cutoff non-beta signed-in collector):
    // Can run the 4 ready-made starter reports and Print / Preview on screen;
    // saving custom reports and PDF/CSV downloads require Pro or Estate.
    return const CustomReportEntitlement(
      isDemo: false,
      hasEstateAccess: false,
      hasFullAccess: false,
      canRunStarters: true,
      canPrint: true,
      canUseCustomBuilder: false,
      canSaveOrEdit: false,
      canDownloadPdf: false,
      canDownloadCsv: false,
    );
  }
}
