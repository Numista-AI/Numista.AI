/// Authoritative, non-paraphrasable SBA VetCert copy and guardrails.
///
/// Matches Legal Memo (8f342b49), Base Order (a0036dab), and Addendum A
/// (d58b5be4, S1-S4).
class SbaVetCertCopy {
  SbaVetCertCopy._();

  /// W1: Factual founder biography line (NOT an SBA certification claim).
  static const String w1 =
      'Built by a U.S. Army veteran with 26+ years of active duty.';

  /// W2-VO: Veteran-Owned Small Business claim (first page & footer ONLY).
  static const String w2Vo =
      'SGroup LLC, the company behind Numista.Ai, is an SBA-certified Veteran-Owned Small Business.';

  /// W3: Direct SBA verification link label & exact URL (Addendum A S1).
  static const String w3Label = "Verify on SBA's website (new tab)";
  static const String w3DirectUrl =
      'https://search.certifications.sba.gov/profile/XTPVBN1JKY68/283S7';

  /// W4: Dual VOSB + SDVOSB certification claim (About page ONLY).
  static const String w4 =
      'SGroup LLC is certified by the SBA as both a Service-Disabled Veteran-Owned Small Business and a Veteran-Owned Small Business.';

  /// W5: Mandatory non-endorsement notice (next to icon, footer, About).
  static const String w5 =
      'This certification is for our company, SGroup LLC. It is not an endorsement of Numista.Ai by the SBA or the U.S. government.';

  /// W6: Alt text / Semantics label for SDVOSB icon (About page ONLY).
  static const String w6SdvosbAlt =
      'U.S. Small Business Administration icon: Service-Disabled Veteran-Owned Certified';

  /// W7: Alt text / Semantics label for VOSB icon (first page, footer, About).
  static const String w7VosbAlt =
      'U.S. Small Business Administration icon: Veteran-Owned Certified';

  /// W8: Morgan chat certification answer (paired with W5, zero icons).
  static const String w8 = w2Vo;

  /// W9: Exact SBA public listing name (Addendum A S2, character-for-character).
  static const String w9ListedName = 'SGROUP LLC';

  /// W10: Phase 2 schema.org Organization description (JSON-LD only when enabled).
  static const String w10SchemaOrg =
      'SGroup LLC is an SBA-certified Veteran-Owned Small Business.';

  /// W11: About page heading.
  static const String w11AboutHeading = 'Who runs Numista.Ai';

  /// Verified SBA directory identifiers (Addendum A S4).
  static const String sbaUei = 'XTPVBN1JKY68';
  static const String sbaCage = '283S7';
  static const String sbaState = 'North Carolina';
  static const String sbaActiveRange = '5 Dec 2026 through 5 Dec 2029';
  static const String defaultSunsetUtc = '2029-12-05T23:59:59Z';

  /// Official web-only icon paths (never in pubspec.yaml assets or native apps).
  static const String vosbWebIconPath = '/sba-icons/sba_vosb_certified.png';
  static const String sdvosbWebIconPath = '/sba-icons/sba_sdvosb_certified.png';

  /// Pinned SHA-256 digests of unaltered official SBA icon PNGs.
  static const String vosbSha256 =
      '61505b6902a89fdd1d16fcc34bcedd0277f86d3273d532fd317eeeefeaea5cd6';
  static const String sdvosbSha256 =
      '20ac370c29590e5aa8a384a8d5c781d191034db1dca8e46122b1b9a25e71e3bc';

  /// Legal / policy blocklist phrases that must never appear in shipped copy.
  static const List<String> doNotSayTerms = <String>[
    'sba-approved',
    'sba approved',
    'sba-endorsed',
    'sba endorsed',
    'sba-backed',
    'sba backed',
    'sba recommends',
    'sba guarantee',
    'government-approved',
    'government approved',
    'sba-certified app',
    'sba-certified product',
    'certified by the government',
    'sgroup, llc',
    'search for sgroup llc',
    'veterans.certify.sba.gov',
    'appears once sba listing is live',
  ];
}
