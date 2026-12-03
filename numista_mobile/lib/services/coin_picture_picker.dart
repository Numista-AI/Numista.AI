import '../utils/collection_image_utils.dart';
import '../utils/owned_storage_url.dart';
import 'canonical_mint_asset_service.dart';
import 'coin_image_service.dart';

/// Unified image selection result used across Collection Cards, Vault Gallery,
/// and Coin Details screens.
class CoinPictureSelection {
  final String? primaryObverseUrl;
  final String? primaryReverseUrl;
  final String? preferredCardUrl;
  final String preferredSide; // 'obverse' or 'reverse'
  final bool hasUserObverse;
  final bool hasUserReverse;
  final bool needsReferenceFetch;
  final bool isUnownedUserUpload;
  final String? referenceObverseUrl;
  final String? referenceReverseUrl;
  final String? attribution;

  const CoinPictureSelection({
    this.primaryObverseUrl,
    this.primaryReverseUrl,
    this.preferredCardUrl,
    required this.preferredSide,
    this.hasUserObverse = false,
    this.hasUserReverse = false,
    this.needsReferenceFetch = false,
    this.isUnownedUserUpload = false,
    this.referenceObverseUrl,
    this.referenceReverseUrl,
    this.attribution,
  });

  bool get hasAny =>
      (primaryObverseUrl != null && primaryObverseUrl!.isNotEmpty) ||
      (primaryReverseUrl != null && primaryReverseUrl!.isNotEmpty);

  String? get fallbackCardUrl {
    if (preferredSide == 'obverse') {
      if (referenceObverseUrl != null &&
          referenceObverseUrl!.isNotEmpty &&
          isOwnedStorageUrl(referenceObverseUrl)) {
        return referenceObverseUrl;
      }
      if (referenceReverseUrl != null &&
          referenceReverseUrl!.isNotEmpty &&
          isOwnedStorageUrl(referenceReverseUrl)) {
        return referenceReverseUrl;
      }
      return null;
    }
    if (referenceReverseUrl != null &&
        referenceReverseUrl!.isNotEmpty &&
        isOwnedStorageUrl(referenceReverseUrl)) {
      return referenceReverseUrl;
    }
    if (referenceObverseUrl != null &&
        referenceObverseUrl!.isNotEmpty &&
        isOwnedStorageUrl(referenceObverseUrl)) {
      return referenceObverseUrl;
    }
    return null;
  }
}

/// Single shared picture-picker replacing divergent image selection logic
/// across collection cards, vault gallery/inspector, and coin detail screens.
class CoinPicturePicker {
  CoinPicturePicker._();

  static const _obverseKeys = <String>[
    'image_url_obverse',
    'image_url_obverse_gcs',
    'imageUrlObverse',
    'obverse_image_url',
    'obverse_url',
    'imageObverse',
    'image_obverse',
    'obverseUrl',
    'photo_obverse',
  ];

  static const _reverseKeys = <String>[
    'image_url_reverse',
    'image_url_reverse_gcs',
    'imageUrlReverse',
    'reverse_image_url',
    'reverse_url',
    'imageReverse',
    'image_reverse',
    'reverseUrl',
    'photo_reverse',
  ];

  /// Display URI for one side. A `_gcs` object, an `owner_photos` entry, a
  /// data URI, or a raw JPEG/PNG thumbnail beats a catalog URL. Reference
  /// library paths are ignored.
  static String? userDisplayUrl(
    Map<String, dynamic> data, {
    required bool isObverse,
  }) {
    final gcsKey = isObverse ? 'image_url_obverse_gcs' : 'image_url_reverse_gcs';
    final gcs = _asUserDisplay(data[gcsKey]);
    if (gcs != null) return gcs;

    final fromOwner = _ownerCaptionUrl(data, isObverse: isObverse);
    if (fromOwner != null) return fromOwner;

    final keys = isObverse ? _obverseKeys : _reverseKeys;
    for (final key in keys) {
      if (key.endsWith('_gcs')) continue;
      final shown = _asUserDisplay(data[key]);
      if (shown != null) return shown;
    }
    return null;
  }

  static String? _ownerCaptionUrl(
    Map<String, dynamic> data, {
    required bool isObverse,
  }) {
    final photos = data['owner_photos'];
    if (photos is! List) return null;
    final want = isObverse ? 'front' : 'back';
    for (final entry in photos) {
      if (entry is! Map) continue;
      final caption = (entry['caption'] ?? '').toString().trim().toLowerCase();
      if (caption != want) continue;
      final shown = _asUserDisplay(entry['url']) ?? _asUserDisplay(entry['original_url']);
      if (shown != null) return shown;
    }
    return null;
  }

  static String? _asUserDisplay(dynamic val) {
    if (val == null) return null;
    final raw = val.toString().trim();
    if (raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (lower.contains('/reference_images/') || lower.contains('reference_library')) return null;
    if (lower.startsWith('data:image')) return raw;
    if (raw.startsWith('/9j/')) return 'data:image/jpeg;base64,$raw';
    if (raw.startsWith('iVBORw0KGgo')) return 'data:image/png;base64,$raw';
    if (raw.startsWith('R0lGOD')) return 'data:image/gif;base64,$raw';
    final ownedPath = lower.contains('/users/') ||
        lower.contains('users%2f') ||
        lower.contains('/user_uploads/') ||
        lower.contains('user_upload') ||
        lower.contains('/microscope/') ||
        lower.contains('studio-9101802118-8c9a8-uploads') ||
        lower.contains('numista-uploads-studio-');
    if (!ownedPath) return null;
    if (lower.startsWith('gs://') && isOwnedStorageUrl(raw)) return raw;
    if ((lower.startsWith('https://') || lower.startsWith('http://') || raw.startsWith('/')) &&
        isOwnedStorageUrl(raw)) {
      return raw;
    }
    return null;
  }

  /// Extracts a user-supplied URL, admitting both `extractUserPhoto` HTTP(S)
  /// URLs and owned `gs://` storage URIs (validated via `isOwnedStorageUrl`).
  static String extractUserStorageUrl(
    Map<String, dynamic> data, {
    required bool isObverse,
  }) {
    final direct = extractUserPhoto(data, isObverse: isObverse);
    if (direct.isNotEmpty) return direct;

    final keys = isObverse ? _obverseKeys : _reverseKeys;
    for (final k in keys) {
      final val = data[k];
      if (val == null) continue;
      final s = val.toString().trim();
      if (s.toLowerCase().startsWith('gs://') && isOwnedStorageUrl(s)) {
        return s;
      }
    }
    return '';
  }

  /// Program-aware distinctive side for collection cards.
  ///
  /// - `presidential-dollars`: `obverse` (per-president portrait; shared Liberty reverse)
  /// - `50-state-quarters`, `america-the-beautiful`, `american-women-quarters`,
  ///   `american-innovation`, `native-american-dollar` (2009+): `reverse`
  /// - `2026` Semiquincentennial dimes: defaults to `obverse` (mint-specific)
  ///   unless [prefer2026DimeObverse] is explicitly set to `false`.
  static String distinctiveSide({
    String? program,
    String? year,
    String? denomination,
    bool prefer2026DimeObverse = true,
  }) {
    final p = (program ?? '').trim().toLowerCase();
    final y = (year ?? '').trim().replaceFirst(RegExp(r'\.0+$'), '');
    final d = (denomination ?? '').trim().toLowerCase();

    if (p == 'presidential-dollars') return 'obverse';
    if (p == '50-state-quarters' ||
        p == 'america-the-beautiful' ||
        p == 'american-women-quarters' ||
        p == 'american-innovation') {
      return 'reverse';
    }
    if (p == 'native-american-dollar') {
      final yr = int.tryParse(y);
      if (yr != null && yr >= 2009) return 'reverse';
    }
    if (y == '2026' && (p == 'dime' || d.contains('dime'))) {
      return prefer2026DimeObverse ? 'obverse' : 'reverse';
    }
    return 'reverse';
  }

  static String _readField(
    Map<String, dynamic> data,
    String snakeKey,
    String legacyKey,
  ) {
    final s = data[snakeKey]?.toString();
    if (s != null && s.trim().isNotEmpty && s.trim() != 'None' && s.trim() != 'null') {
      return s.trim();
    }
    final l = data[legacyKey]?.toString();
    if (l != null && l.trim().isNotEmpty && l.trim() != 'None' && l.trim() != 'null') {
      return l.trim();
    }
    return '';
  }

  /// Resolves the best obverse, reverse, and card-preferred image URLs for [data].
  ///
  /// Precedence per side:
  /// 1. Owned user photo (`https://`, `/`, or owned `gs://`)
  /// 2. Canonical Mint Asset (when not suppressed by user upload)
  /// 3. Reference Library (`referenceResult`, if provided)
  ///
  /// When [ignoreUserPhotos] is true (e.g., after a user photo failed to load),
  /// user photos are skipped so canonical/reference fallback is selected cleanly.
  static CoinPictureSelection select(
    Map<String, dynamic> data, {
    CoinImageResult? referenceResult,
    bool ignoreUserPhotos = false,
    bool prefer2026DimeObverse = true,
  }) {
    final year = CanonicalMintAssetService.canonicalYear(data);
    final denom = _readField(data, 'denomination', 'Denomination');
    final series = _readField(data, 'program_series', 'Program/Series');
    final subject = _readField(data, 'theme_subject', 'Theme/Subject');

    final program = CoinImageService.resolveProgram(
      denom.isEmpty ? null : denom,
      series.isEmpty ? null : series,
      subject: subject.isEmpty ? null : subject,
    );
    final prefSide = distinctiveSide(
      program: program,
      year: year,
      denomination: denom,
      prefer2026DimeObverse: prefer2026DimeObverse,
    );

    final rawObv = extractUserStorageUrl(data, isObverse: true);
    final rawRev = extractUserStorageUrl(data, isObverse: false);
    final userUploaded = !ignoreUserPhotos &&
        CanonicalMintAssetService.hasUserUploadedPhotos(data);
    final userObv = ignoreUserPhotos ? null : userDisplayUrl(data, isObverse: true);
    final userRev = ignoreUserPhotos ? null : userDisplayUrl(data, isObverse: false);

    // Fail closed only when the distinctive side has no user photo and the
    // URL sitting there is an unowned https link. A data URI or `_gcs` on
    // that side is the user photo and is shown.
    if (!ignoreUserPhotos && userUploaded) {
      final preferredUser = prefSide == 'obverse' ? userObv : userRev;
      final preferredHasUser = preferredUser != null && preferredUser.isNotEmpty;
      if (!preferredHasUser) {
        final preferredRaw = prefSide == 'obverse' ? rawObv : rawRev;
        if (preferredRaw.isNotEmpty && !isOwnedStorageUrl(preferredRaw)) {
          return CoinPictureSelection(
            preferredSide: prefSide,
            isUnownedUserUpload: true,
            needsReferenceFetch: false,
          );
        }
      }
    }

    // A present user photo wins on that side. The empty side stays empty so
    // a catalog fill cannot paint a pair-wide reference caption.
    if (!ignoreUserPhotos) {
      if ((userObv != null && userObv.isNotEmpty) || (userRev != null && userRev.isNotEmpty)) {
        final String? cardUrl;
        if (prefSide == 'obverse') {
          cardUrl = (userObv != null && userObv.isNotEmpty) ? userObv : userRev;
        } else {
          cardUrl = (userRev != null && userRev.isNotEmpty) ? userRev : userObv;
        }
        return CoinPictureSelection(
          primaryObverseUrl: userObv,
          primaryReverseUrl: userRev,
          preferredCardUrl: cardUrl,
          preferredSide: prefSide,
          hasUserObverse: userObv != null && userObv.isNotEmpty,
          hasUserReverse: userRev != null && userRev.isNotEmpty,
          needsReferenceFetch: false,
          isUnownedUserUpload: false,
        );
      }
    }

    String? legacyObv;
    String? legacyRev;
    bool isUnownedUser = false;

    if (userUploaded) {
      final preferredRaw = prefSide == 'obverse' ? rawObv : rawRev;
      final preferredUser = prefSide == 'obverse' ? userObv : userRev;
      final preferredHasUser = preferredUser != null && preferredUser.isNotEmpty;
      if (!preferredHasUser && preferredRaw.isNotEmpty && !isOwnedStorageUrl(preferredRaw)) {
        return CoinPictureSelection(
          preferredSide: prefSide,
          isUnownedUserUpload: true,
          needsReferenceFetch: false,
        );
      }
      if (rawObv.isNotEmpty) {
        if (isOwnedStorageUrl(rawObv)) {
          legacyObv = rawObv;
        } else {
          isUnownedUser = true;
        }
      }
      if (rawRev.isNotEmpty) {
        if (isOwnedStorageUrl(rawRev)) {
          legacyRev = rawRev;
        } else {
          isUnownedUser = true;
        }
      }
      if (isUnownedUser && legacyObv == null && legacyRev == null && userObv == null && userRev == null) {
        return CoinPictureSelection(
          preferredSide: prefSide,
          isUnownedUserUpload: true,
          needsReferenceFetch: false,
        );
      }
    }

    // Canonical Mint Asset (suppressed if confirmed user upload)
    final canon = userUploaded ? null : CanonicalMintAssetService.resolveFromMap(data);
    final canonObv = (canon != null && canon.obverseUrl.isNotEmpty && isOwnedStorageUrl(canon.obverseUrl))
        ? canon.obverseUrl
        : null;
    final canonRev = (canon != null && canon.reverseUrl.isNotEmpty && isOwnedStorageUrl(canon.reverseUrl))
        ? canon.reverseUrl
        : null;

    // Direct owned URLs when not confirmed userUploaded (legacy/non-user field)
    final directObv = (!ignoreUserPhotos && !userUploaded && rawObv.isNotEmpty && isOwnedStorageUrl(rawObv))
        ? rawObv
        : null;
    final directRev = (!ignoreUserPhotos && !userUploaded && rawRev.isNotEmpty && isOwnedStorageUrl(rawRev))
        ? rawRev
        : null;

    // Reference library URLs
    final refObv = (referenceResult?.obverseUrl != null &&
            referenceResult!.obverseUrl!.isNotEmpty &&
            isOwnedStorageUrl(referenceResult.obverseUrl))
        ? referenceResult.obverseUrl
        : null;
    final refRev = (referenceResult?.reverseUrl != null &&
            referenceResult!.reverseUrl!.isNotEmpty &&
            isOwnedStorageUrl(referenceResult.reverseUrl))
        ? referenceResult.reverseUrl
        : null;

    final chosenObv = userObv ?? legacyObv;
    final chosenRev = userRev ?? legacyRev;
    final finalObv = chosenObv ?? canonObv ?? directObv ?? refObv;
    final finalRev = chosenRev ?? canonRev ?? directRev ?? refRev;

    // Card URL based on distinctiveSide — no subject guard blocking obverse!
    String? cardUrl;
    if (prefSide == 'obverse') {
      cardUrl = (finalObv != null && finalObv.isNotEmpty) ? finalObv : finalRev;
    } else {
      cardUrl = (finalRev != null && finalRev.isNotEmpty) ? finalRev : finalObv;
    }

    final needsRef = (finalObv == null || finalRev == null) &&
        !(chosenObv != null && chosenRev != null) &&
        !(canonObv != null && canonRev != null);

    return CoinPictureSelection(
      primaryObverseUrl: finalObv,
      primaryReverseUrl: finalRev,
      preferredCardUrl: cardUrl,
      preferredSide: prefSide,
      hasUserObverse: chosenObv != null,
      hasUserReverse: chosenRev != null,
      needsReferenceFetch: needsRef,
      isUnownedUserUpload: false,
      referenceObverseUrl: refObv ?? canonObv,
      referenceReverseUrl: refRev ?? canonRev,
      attribution: referenceResult?.attribution ?? (canon != null ? 'U.S. Mint' : null),
    );
  }
}
