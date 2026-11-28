import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:numista_ai/constants.dart';
import 'package:numista_ai/services/camera_capture_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/morgan_first_service.dart';
import 'package:numista_ai/widgets/morgan_full_site_toggle.dart';
import 'package:numista_ai/widgets/morgan_owl_avatar.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

enum _MorganStep { home, typeCoin, answerCard, photoScan, confirmCard, fixDetails, done }

class MorganProposedCoin {
  final String proposalId;
  final String name;
  final String year;
  final String denomination;
  final String mintMark;
  final String condition;
  final double? confidencePct;
  final bool isTypedEntry;
  final String certNumber;
  final String gradingService;
  final Uint8List? frontBytes;

  const MorganProposedCoin({
    required this.proposalId,
    required this.name,
    required this.year,
    required this.denomination,
    required this.mintMark,
    required this.condition,
    this.confidencePct,
    this.isTypedEntry = false,
    this.certNumber = '',
    this.gradingService = '',
    this.frontBytes,
  });

  MorganProposedCoin copyWith({
    String? proposalId,
    String? name,
    String? year,
    String? denomination,
    String? mintMark,
    String? condition,
    double? confidencePct,
    bool? isTypedEntry,
    String? certNumber,
    String? gradingService,
    Uint8List? frontBytes,
  }) {
    return MorganProposedCoin(
      proposalId: proposalId ?? this.proposalId,
      name: name ?? this.name,
      year: year ?? this.year,
      denomination: denomination ?? this.denomination,
      mintMark: mintMark ?? this.mintMark,
      condition: condition ?? this.condition,
      confidencePct: confidencePct ?? this.confidencePct,
      isTypedEntry: isTypedEntry ?? this.isTypedEntry,
      certNumber: certNumber ?? this.certNumber,
      gradingService: gradingService ?? this.gradingService,
      frontBytes: frontBytes ?? this.frontBytes,
    );
  }
}

class MorganFirstHomeScreen extends StatefulWidget {
  final VoidCallback onSwitchToFullSite;
  final VoidCallback? onSeeMyCoins;
  final VoidCallback? onSignOut;
  final Future<Map<String, dynamic>> Function(String query)? askQuestionFn;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> coinData)?
      proposeFn;
  final Future<Map<String, dynamic>> Function(String proposalId)? confirmFn;
  final Future<Map<String, dynamic>> Function(
      Uint8List front, Uint8List? back, bool isScan)? identifyPhotoFn;
  final Future<List<CameraDeviceInfo>> Function()? listCamerasFn;
  final Future<CameraCaptureResult?> Function(String? deviceId)? capturePhotoFn;
  final Future<Uint8List?> Function(String slot)? pickFileFn;

  const MorganFirstHomeScreen({
    super.key,
    required this.onSwitchToFullSite,
    this.onSeeMyCoins,
    this.onSignOut,
    this.askQuestionFn,
    this.proposeFn,
    this.confirmFn,
    this.identifyPhotoFn,
    this.listCamerasFn,
    this.capturePhotoFn,
    this.pickFileFn,
  });

  /// Returns true only when [raw] is clearly a coin add description rather than
  /// a question. Fail-safe toward false ("When unsure, answer and offer Add button").
  static bool isCoinAddDescription(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return false;
    final lower = text.toLowerCase();

    if (text.contains('?')) return false;
    if (RegExp(
      r'^(what|how|why|when|where|who|which|is|are|was|were|can|could|should|would|do|does|did|tell me|explain|compare|difference between|estimate|value of)\b',
    ).hasMatch(lower)) {
      return false;
    }
    if (RegExp(
      r'\b(worth|value|price|mintage|history|story|rare|rarity|meaning|fake|authentic|real or fake|clean|cleaning|how much|how many|melt value|spot price|should i)\b',
    ).hasMatch(lower)) {
      return false;
    }

    final hasYear = RegExp(r'\b(1[789]\d{2}|20\d{2})\b').hasMatch(lower);
    final hasCoinTerm = RegExp(
      r'\b(dollar|dollars|morgan|peace|eagle|ase|half|quarter|dime|nickel|cent|penny|wheat|lincoln|kennedy|franklin|walking liberty|mercury|roosevelt|jefferson|buffalo|coin|round|bar|proof|set|commemorative|sovereign|maple|krugerrand|libertad|britannia|pcgs|ngc|anacs|icg)\b',
    ).hasMatch(lower);
    final hasExplicitAddVerb =
        RegExp(r'^(add|log|save|record|put|enter)\b').hasMatch(lower);
    final hasMint = RegExp(
      r'\b(\d{4}-(cc|[dswop])|denver|san francisco|carson city|new orleans|west point|philadelphia|cc)\b',
    ).hasMatch(lower);
    final hasGrade = RegExp(
      r'\b(about uncirculated|uncirculated|mint state|extremely fine|very fine|about fine|very good|au|ms\d*|ef|xf|vf|vg|fine|good)\b',
    ).hasMatch(lower);

    if (hasExplicitAddVerb && (hasYear || hasCoinTerm)) return true;
    if (hasYear && hasCoinTerm) return true;
    if (hasCoinTerm && (hasMint || hasGrade)) return true;
    return false;
  }

  /// Removes redundant year / year+mint tokens from [rawLabel] when other descriptive
  /// text remains so titles do not double the year on save or Fix Details.
  static String stripRedundantYear(
    String rawLabel,
    String year, {
    String mint = '',
  }) {
    final normalized = rawLabel.trim().replaceAll(RegExp(r'\s+'), ' ');
    final cleanYear = year.trim();
    if (normalized.isEmpty || !RegExp(r'^\d{4}$').hasMatch(cleanYear)) {
      return normalized;
    }
    var stripped = normalized;
    final cleanMint = mint.trim();
    if (cleanMint.isNotEmpty) {
      stripped = stripped.replaceAll(
        RegExp(
          '\\b${RegExp.escape(cleanYear)}-?${RegExp.escape(cleanMint)}\\b',
          caseSensitive: false,
        ),
        ' ',
      );
    }
    stripped = stripped.replaceAll(
      RegExp('\\b${RegExp.escape(cleanYear)}\\b', caseSensitive: false),
      ' ',
    );
    stripped = stripped
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'^[-–—:,/\s]+'), '')
        .replaceFirst(RegExp(r'[-–—:,/\s]+$'), '')
        .trim();
    return stripped.isNotEmpty ? stripped : normalized;
  }

  /// Formats "`<year>` `<label>`" without doubling [year] if [rawLabel] already contains it.
  static String formatCoinTitle(String year, String rawLabel) {
    final cleanYear = year.trim();
    final cleanLabel = stripRedundantYear(rawLabel, cleanYear);
    if (cleanYear.isEmpty) return cleanLabel;
    if (cleanLabel.isEmpty) return cleanYear;
    if (cleanLabel.toLowerCase() == cleanYear.toLowerCase() ||
        cleanLabel.toLowerCase().startsWith('${cleanYear.toLowerCase()} ')) {
      return cleanLabel;
    }
    return '$cleanYear $cleanLabel';
  }

  /// Pure typed-coin parser (G1): extracts Year, Denomination + Series, Mint Mark,
  /// and Condition without inventing confidence.
  static Map<String, dynamic> parseTypedCoin(String raw) {
    final text = raw.trim();
    final yearMatch = RegExp(r'\b(1[789]\d{2}|20\d{2})\b').firstMatch(text);
    final year = yearMatch?.group(1) ?? '';
    String mint = '';
    final lower = text.toLowerCase();
    // Support both "1881-S" / "1921-D" hyphenated mint marks and word/token mint marks
    final hyphenMint = RegExp(r'\b\d{4}-(cc|[dswop])\b').firstMatch(lower);
    if (hyphenMint != null) {
      mint = hyphenMint.group(1)!.toUpperCase();
    } else if (lower.contains('denver') || RegExp(r'\bd\b').hasMatch(lower)) {
      mint = 'D';
    } else if (lower.contains('san francisco') ||
        RegExp(r'\bs\b').hasMatch(lower)) {
      mint = 'S';
    } else if (lower.contains('carson city') ||
        RegExp(r'\bcc\b').hasMatch(lower)) {
      mint = 'CC';
    } else if (lower.contains('new orleans') ||
        RegExp(r'\bo\b').hasMatch(lower)) {
      mint = 'O';
    } else if (lower.contains('west point') ||
        RegExp(r'\bw\b').hasMatch(lower)) {
      mint = 'W';
    } else if (lower.contains('philadelphia') ||
        RegExp(r'\bp\b').hasMatch(lower)) {
      mint = 'P';
    }

    // Condition: check "about uncirculated" / "au" BEFORE "uncirculated"
    String cond = 'Circulated';
    if (lower.contains('about uncirculated') || RegExp(r'\bau\b').hasMatch(lower)) {
      cond = 'AU';
    } else if (lower.contains('mint state') ||
        RegExp(r'\bms\b').hasMatch(lower) ||
        lower.contains('uncirculated')) {
      cond = 'Uncirculated';
    } else if (lower.contains('extremely fine') || RegExp(r'\bef\b|\bxf\b').hasMatch(lower)) {
      cond = 'Extremely Fine';
    } else if (lower.contains('very fine') || RegExp(r'\bvf\b').hasMatch(lower)) {
      cond = 'Very Fine';
    } else if (lower.contains('about fine')) {
      cond = 'About Fine';
    } else if (lower.contains('very good') || RegExp(r'\bvg\b').hasMatch(lower)) {
      cond = 'Very Good';
    } else if (RegExp(r'\bfine\b').hasMatch(lower)) {
      cond = 'Fine';
    } else if (RegExp(r'\bgood\b').hasMatch(lower)) {
      cond = 'Good';
    }

    // Denomination + Series together (whole-word/series match; never substring 'ase' on 'purchased')
    String denom = 'Coin';
    String series = '';
    if (lower.contains('morgan dollar') || RegExp(r'\bmorgan\b').hasMatch(lower)) {
      denom = 'Dollar';
      series = 'Morgan Dollar';
    } else if (lower.contains('peace dollar') || RegExp(r'\bpeace\b').hasMatch(lower)) {
      denom = 'Dollar';
      series = 'Peace Dollar';
    } else if (lower.contains('silver eagle') || RegExp(r'\base\b').hasMatch(lower)) {
      denom = 'Dollar';
      series = 'American Silver Eagle';
    } else if (lower.contains('half dollar') ||
        RegExp(r'\b(kennedy|franklin|walking liberty)\b').hasMatch(lower)) {
      denom = 'Half Dollar';
    } else if (RegExp(r'\bquarter\b').hasMatch(lower)) {
      denom = 'Quarter Dollar';
    } else if (RegExp(r'\bdime\b|\b(mercury|roosevelt)\b').hasMatch(lower)) {
      denom = 'Dime';
    } else if (RegExp(r'\bnickel\b|\b(jefferson|buffalo)\b').hasMatch(lower)) {
      denom = 'Nickel';
    } else if (RegExp(r'\b(cent|penny|lincoln|wheat)\b').hasMatch(lower)) {
      denom = 'Cent';
    } else if (RegExp(r'\bdollar\b').hasMatch(lower)) {
      denom = 'Dollar';
    }

    final labelPart = series.isNotEmpty ? series : denom;
    final displayName = '$year $labelPart'.trim();
    return {
      'Year': year,
      'Denomination': denom,
      'Series': series,
      'Mint Mark': mint,
      'Condition': cond,
      'Personal Notes': text,
      'name': displayName.isNotEmpty ? displayName : text,
    };
  }

  /// Detects the image [MediaType] from magic bytes rather than filename extensions.
  static MediaType? detectImageMediaType(Uint8List bytes) {
    if (bytes.length < 4) return null;
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return MediaType('image', 'jpeg');
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return MediaType('image', 'png');
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return MediaType('image', 'webp');
    }
    if (bytes.length >= 6) {
      final header6 = String.fromCharCodes(bytes.sublist(0, 6));
      if (header6 == 'GIF87a' || header6 == 'GIF89a') {
        return MediaType('image', 'gif');
      }
    }
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      const heicBrands = {
        'heic',
        'heix',
        'hevc',
        'hevx',
        'mif1',
        'msf1',
        'heim',
        'heis',
      };
      if (heicBrands.contains(brand)) {
        return MediaType('image', 'heic');
      }
    }
    return null;
  }

  /// Returns the canonical multipart filename for [slot] and [mediaType].
  static String filenameForSlot(String slot, MediaType mediaType) {
    switch (mediaType.mimeType) {
      case 'image/png':
        return '$slot.png';
      case 'image/webp':
        return '$slot.webp';
      case 'image/gif':
        return '$slot.gif';
      case 'image/heic':
        return '$slot.heic';
      case 'image/jpeg':
      default:
        return '$slot.jpg';
    }
  }

  @override
  State<MorganFirstHomeScreen> createState() => _MorganFirstHomeScreenState();
}

class _MorganFirstHomeScreenState extends State<MorganFirstHomeScreen> {
  static const Color _navy = Color(0xFF0B1A2E);
  static const Color _blue = Color(0xFF1D4F91);
  static const Color _white = Color(0xFFFFFFFF);
  static const Color _softBg = Color(0xFFF3F6FA);

  _MorganStep _step = _MorganStep.home;
  bool _isScanMode = false;
  bool _busy = false;
  String? _errorMsg;

  // Type / Question step
  final TextEditingController _typeCtrl = TextEditingController();
  String _lastTypedText = '';
  String _morganAnswer = '';

  // Photo / Scan step
  Uint8List? _frontBytes;
  Uint8List? _backBytes;
  bool _hasPlasticLabel = false;
  Uint8List? _labelBytes;
  List<CameraDeviceInfo> _cameras = const [
    CameraDeviceInfo(deviceId: 'default', label: 'Default Camera'),
  ];
  String _selectedCameraId = 'default';
  bool _showCameraHelp = false;

  // Confirm / Fix details
  MorganProposedCoin? _proposed;
  final TextEditingController _fixNameCtrl = TextEditingController();
  final TextEditingController _fixYearCtrl = TextEditingController();
  final TextEditingController _fixMintCtrl = TextEditingController();
  final TextEditingController _fixCondCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCameras();
  }

  Future<void> _loadCameras() async {
    try {
      final list = widget.listCamerasFn != null
          ? await widget.listCamerasFn!()
          : await CameraCaptureService.listCameras();
      if (!mounted || list.isEmpty) return;
      setState(() {
        _cameras = list;
        _selectedCameraId = list.first.deviceId;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _typeCtrl.dispose();
    _fixNameCtrl.dispose();
    _fixYearCtrl.dispose();
    _fixMintCtrl.dispose();
    _fixCondCtrl.dispose();
    super.dispose();
  }

  void _goToStep(_MorganStep next, {bool? isScanMode}) {
    setState(() {
      _errorMsg = null;
      if (isScanMode != null) _isScanMode = isScanMode;
      _step = next;
    });
  }

  Future<Map<String, dynamic>> _callAskQuestion(String query) {
    if (widget.askQuestionFn != null) return widget.askQuestionFn!(query);
    return MorganFirstService.askMorganQuestion(query);
  }

  Future<Map<String, dynamic>> _callPropose(Map<String, dynamic> data) {
    if (widget.proposeFn != null) return widget.proposeFn!(data);
    return MorganFirstService.proposeAddCoin(data);
  }

  Future<Map<String, dynamic>> _callConfirm(String proposalId) {
    if (widget.confirmFn != null) return widget.confirmFn!(proposalId);
    return MorganFirstService.confirmProposal(proposalId);
  }

  Future<void> _submitTypedCoin() async {
    final text = _typeCtrl.text.trim();
    if (text.isEmpty || _busy) return;
    _lastTypedText = text;
    if (MorganFirstHomeScreen.isCoinAddDescription(text)) {
      await _proposeTypedCoin(text);
    } else {
      await _askMorganTypedQuestion(text);
    }
  }

  Future<void> _askMorganTypedQuestion(String text) async {
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final res = await _callAskQuestion(text);
      final answer = (res['response'] ?? '').toString().trim();
      if (!mounted) return;
      setState(() {
        _lastTypedText = text;
        _morganAnswer = answer;
        _step = _MorganStep.answerCard;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Could not get an answer: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _proposeTypedCoin(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final parsed = MorganFirstHomeScreen.parseTypedCoin(text);
      final year = (parsed['Year'] ?? '').toString();
      final rawName = (parsed['name'] ?? '').toString();
      final denom = (parsed['Denomination'] ?? 'Coin').toString();
      final series = (parsed['Series'] ?? '').toString();
      final prop = await _callPropose({
        'Year': year,
        'Denomination': denom,
        if (series.isNotEmpty) 'Series': series,
        'Mint Mark': parsed['Mint Mark'],
        'Condition': parsed['Condition'],
        'Personal Notes': parsed['Personal Notes'],
      });
      final propId = (prop['proposal_id'] ?? '').toString();
      if (!mounted) return;
      setState(() {
        _proposed = MorganProposedCoin(
          proposalId: propId,
          name: MorganFirstHomeScreen.formatCoinTitle(year, rawName),
          year: year,
          denomination: denom,
          mintMark: parsed['Mint Mark'] as String,
          condition: parsed['Condition'] as String,
          confidencePct: null,
          isTypedEntry: true,
        );
        _step = _MorganStep.confirmCard;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Could not prepare coin: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _captureFromCamera(String slot) async {
    CameraCaptureResult? result;
    if (widget.capturePhotoFn != null) {
      result = await widget.capturePhotoFn!(_selectedCameraId);
    } else if (mounted) {
      result = await CameraCaptureService.capturePhoto(
        context,
        preferredDeviceId: _selectedCameraId,
      );
    }
    if (result == null || !mounted) return;
    setState(() {
      _errorMsg = null;
      if (slot == 'front') _frontBytes = result!.bytes;
      if (slot == 'back') _backBytes = result!.bytes;
      if (slot == 'label') _labelBytes = result!.bytes;
    });
  }

  Future<void> _pickFileImage(String slot) async {
    Uint8List? bytes;
    if (widget.pickFileFn != null) {
      bytes = await widget.pickFileFn!(slot);
    } else {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      bytes = await picked.readAsBytes();
    }
    if (bytes == null || !mounted) return;
    setState(() {
      _errorMsg = null;
      if (slot == 'front') _frontBytes = bytes;
      if (slot == 'back') _backBytes = bytes;
      if (slot == 'label') _labelBytes = bytes;
    });
  }

  Future<void> _submitPhotoOrScan() async {
    if (_frontBytes == null || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final frontType =
          MorganFirstHomeScreen.detectImageMediaType(_frontBytes!);
      final backType = _backBytes != null
          ? MorganFirstHomeScreen.detectImageMediaType(_backBytes!)
          : null;
      if (frontType == null || (_backBytes != null && backType == null)) {
        if (mounted) {
          setState(() {
            _errorMsg =
                'Unsupported file format. Please choose a JPEG, PNG, WebP, or HEIC coin photo.';
          });
        }
        return;
      }

      Map<String, dynamic> idResult;
      if (widget.identifyPhotoFn != null) {
        idResult = await widget.identifyPhotoFn!(
            _frontBytes!, _backBytes, _isScanMode);
      } else {
        final files = <http.MultipartFile>[
          http.MultipartFile.fromBytes(
            'image_a',
            _frontBytes!,
            filename: MorganFirstHomeScreen.filenameForSlot('front', frontType),
            contentType: frontType,
          ),
          if (_backBytes != null && backType != null)
            http.MultipartFile.fromBytes(
              'image_b',
              _backBytes!,
              filename:
                  MorganFirstHomeScreen.filenameForSlot('back', backType),
              contentType: backType,
            ),
        ];
        final streamed = await HttpAuthClient.multipartPost(
          Uri.parse('$kApiBaseUrl/api/identify_coin_photo'),
          files: files,
          fields: const {
            'save_to_collection': 'false',
          },
        );
        final resp = await http.Response.fromStream(streamed);
        if (resp.statusCode != 200) {
          String? detail;
          try {
            final errBody = jsonDecode(resp.body);
            if (errBody is Map<String, dynamic> && errBody['detail'] != null) {
              detail = errBody['detail'].toString().trim();
            }
          } catch (_) {}
          if (detail != null && detail.isNotEmpty) {
            if (mounted) setState(() => _errorMsg = detail);
            return;
          }
          throw Exception('Identify failed (${resp.statusCode})');
        }
        final rawBody = jsonDecode(resp.body) as Map<String, dynamic>;
        idResult = (rawBody['coin'] is Map<String, dynamic>)
            ? rawBody['coin'] as Map<String, dynamic>
            : rawBody;
      }

      final year = (idResult['Year'] ?? idResult['year'] ?? '').toString();
      final denom = (idResult['Denomination'] ??
              idResult['denomination'] ??
              idResult['name'] ??
              'Coin')
          .toString();
      final mint =
          (idResult['Mint Mark'] ?? idResult['mint_mark'] ?? '').toString();
      final cond =
          (idResult['Condition'] ?? idResult['condition'] ?? 'Circulated')
              .toString();
      final confRaw = idResult['confidence'] ??
          idResult['confidence_pct'] ??
          idResult['ai_confidence'] ??
          85;
      final double confPct;
      if (confRaw is num) {
        confPct = confRaw <= 1 ? confRaw * 100.0 : confRaw.toDouble();
      } else {
        final confStr = confRaw.toString().trim().toUpperCase();
        confPct = confStr == 'HIGH'
            ? 92.0
            : confStr == 'MEDIUM'
                ? 78.0
                : confStr == 'LOW'
                    ? 55.0
                    : (double.tryParse(confStr) ?? 85.0);
      }
      final certNo =
          (idResult['cert_number'] ?? idResult['Certification Number'] ?? '')
              .toString();
      final grader =
          (idResult['grading_service'] ?? idResult['Grading Service'] ?? '')
              .toString();
      final series =
          (idResult['Program/Series'] ?? idResult['Series'] ?? '').toString();

      final prop = await _callPropose({
        'Year': year,
        'Denomination': denom,
        if (series.isNotEmpty) 'Series': series,
        'Mint Mark': mint,
        'Condition': cond,
      });
      if (!mounted) return;
      setState(() {
        _proposed = MorganProposedCoin(
          proposalId: (prop['proposal_id'] ?? '').toString(),
          name: MorganFirstHomeScreen.formatCoinTitle(year, denom),
          year: year,
          denomination: denom,
          mintMark: mint,
          condition: cond,
          confidencePct: confPct,
          certNumber: certNo,
          gradingService: grader,
          frontBytes: _frontBytes,
        );
        _step = _MorganStep.confirmCard;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Could not identify coin: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAdd() async {
    final p = _proposed;
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      await _callConfirm(p.proposalId);
      if (!mounted) return;
      setState(() {
        _proposed = null;
        _frontBytes = null;
        _backBytes = null;
        _labelBytes = null;
        _typeCtrl.clear();
        _step = _MorganStep.done;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Could not add coin: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openFixDetails() {
    final p = _proposed;
    if (p == null) return;
    _fixNameCtrl.text = MorganFirstHomeScreen.stripRedundantYear(
      p.name,
      p.year,
      mint: p.mintMark,
    );
    _fixYearCtrl.text = p.year;
    _fixMintCtrl.text = p.mintMark;
    _fixCondCtrl.text = p.condition;
    _goToStep(_MorganStep.fixDetails);
  }

  Future<void> _saveFixedDetailsAndReturnToCard() async {
    final p = _proposed;
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final newName = _fixNameCtrl.text.trim();
      final newYear = _fixYearCtrl.text.trim();
      final newMint = _fixMintCtrl.text.trim();
      final newCond = _fixCondCtrl.text.trim();
      final cleanDenom = MorganFirstHomeScreen.stripRedundantYear(
        newName,
        newYear,
        mint: newMint,
      );
      final prop = await _callPropose({
        'Year': newYear,
        'Denomination': cleanDenom,
        'Mint Mark': newMint,
        'Condition': newCond,
      });
      if (!mounted) return;
      setState(() {
        _proposed = p.copyWith(
          proposalId: (prop['proposal_id'] ?? p.proposalId).toString(),
          name: MorganFirstHomeScreen.formatCoinTitle(newYear, cleanDenom),
          denomination: cleanDenom,
          year: newYear,
          mintMark: newMint,
          condition: newCond,
        );
        _step = _MorganStep.confirmCard;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Could not update details: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmSkipDialog() async {
    final isTyped = _proposed?.isTypedEntry == true;
    final shouldDiscard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _white,
        title: Text(
          isTyped ? 'Throw away this entry?' : 'Throw away this photo?',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _navy),
        ),
        content: const Text(
          'This coin will not be saved to your collection.',
          style: TextStyle(fontSize: 18, color: _navy),
        ),
        actions: [
          OutlinedButton(
            key: const Key('skip_keep_btn'),
            onPressed: () => Navigator.of(ctx).pop(false),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(120, 56),
              side: const BorderSide(color: _blue, width: 1.5),
            ),
            child: const Text('No, keep it',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _navy)),
          ),
          ElevatedButton(
            key: const Key('skip_discard_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: _blue,
              minimumSize: const Size(140, 56),
            ),
            child: const Text('Yes, throw it away',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _white)),
          ),
        ],
      ),
    );

    if (shouldDiscard == true && mounted) {
      setState(() {
        _errorMsg = null;
        _proposed = null;
        _frontBytes = null;
        _backBytes = null;
        _labelBytes = null;
        _typeCtrl.clear();
        _step = _MorganStep.home;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isPhone = constraints.maxWidth < 600;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTopBar(isPhone),
                      const SizedBox(height: 24),
                      if (_errorMsg != null) ...[
                        Container(
                          key: const Key('morgan_error_banner'),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF3F3),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFB91C1C)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _errorMsg!,
                                  style: const TextStyle(fontSize: 18, color: _navy),
                                ),
                              ),
                              IconButton(
                                key: const Key('error_banner_dismiss_btn'),
                                tooltip: 'Dismiss message',
                                onPressed: () => setState(() => _errorMsg = null),
                                icon: const Icon(Icons.close, color: _navy),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _buildStepBody(isPhone),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(bool isPhone) {
    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: const [
        MorganOwlAvatar(size: 56, borderWidth: 2, borderColor: _blue),
        SizedBox(width: 12),
        Text(
          'Numista.AI',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: _navy,
          ),
        ),
      ],
    );

    final toggle = MorganFullSiteToggle(
      isMorganActive: true,
      expandFullWidth: isPhone,
      onSelectMorgan: () {},
      onSelectFullSite: widget.onSwitchToFullSite,
    );

    final Widget? signOutBtn = widget.onSignOut == null
        ? null
        : OutlinedButton.icon(
            key: const Key('morgan_sign_out_btn'),
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout, size: 20, color: _navy),
            label: const Text(
              'Sign out',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: _navy,
              ),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: Size(isPhone ? 108 : 128, 56),
              padding: EdgeInsets.symmetric(horizontal: isPhone ? 10 : 14),
              side: const BorderSide(color: _blue, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );

    if (isPhone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: brand)),
              if (signOutBtn != null) ...[
                const SizedBox(width: 8),
                signOutBtn,
              ],
            ],
          ),
          const SizedBox(height: 12),
          toggle,
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          brand,
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              toggle,
              if (signOutBtn != null) ...[
                const SizedBox(width: 12),
                signOutBtn,
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody(bool isPhone) {
    switch (_step) {
      case _MorganStep.home:
        return _buildHome(isPhone);
      case _MorganStep.typeCoin:
        return _buildTypeStep();
      case _MorganStep.answerCard:
        return _buildAnswerCard();
      case _MorganStep.photoScan:
        return _buildPhotoScanStep();
      case _MorganStep.confirmCard:
        return _buildConfirmCard();
      case _MorganStep.fixDetails:
        return _buildFixDetailsStep();
      case _MorganStep.done:
        return _buildDoneStep(isPhone);
    }
  }

  Widget _buildHome(bool isPhone) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Hello. I'm Morgan.",
          style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: _navy),
        ),
        const SizedBox(height: 8),
        const Text(
          'Your coins are safe. Values stay hidden.',
          style: TextStyle(fontSize: 20, color: _navy),
        ),
        const SizedBox(height: 24),
        _buildThreeTileGrid(isPhone),
      ],
    );
  }

  /// Balanced 3-tile layout (AG-4 Upload tile cleanly hidden).
  Widget _buildThreeTileGrid(bool isPhone) {
    final tiles = [
      _buildActionTile(
        key: const Key('tile_photo'),
        icon: Icons.photo_camera_outlined,
        title: 'Photo',
        subtitle: 'Use your camera',
        onTap: () => _goToStep(_MorganStep.photoScan, isScanMode: false),
      ),
      _buildActionTile(
        key: const Key('tile_scan'),
        icon: Icons.biotech_outlined,
        title: 'Scan',
        subtitle: 'Use a microscope',
        onTap: () => _goToStep(_MorganStep.photoScan, isScanMode: true),
      ),
      _buildActionTile(
        key: const Key('tile_type'),
        icon: Icons.edit_note_outlined,
        title: 'Type',
        subtitle: 'Write it in',
        onTap: () => _goToStep(_MorganStep.typeCoin),
      ),
    ];

    if (isPhone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tiles[0],
          const SizedBox(height: 12),
          tiles[1],
          const SizedBox(height: 12),
          tiles[2],
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: tiles[0]),
        const SizedBox(width: 14),
        Expanded(child: tiles[1]),
        const SizedBox(width: 14),
        Expanded(child: tiles[2]),
      ],
    );
  }

  Widget _buildActionTile({
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return OutlinedButton(
      key: key,
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: _white,
        minimumSize: const Size(120, 120),
        padding: const EdgeInsets.all(20),
        side: const BorderSide(color: _blue, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 36, color: _blue),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(
                fontSize: 22, fontWeight: FontWeight.w800, color: _navy),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 18, color: _navy),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Ask Morgan or tell me about your coin',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _navy),
        ),
        const SizedBox(height: 8),
        const Text(
          'Ask a question (e.g. What is a 1793 Chain cent worth?) or describe a coin to add (e.g. 1921 Morgan dollar, Denver, about fine).',
          style: TextStyle(fontSize: 18, color: _navy),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('morgan_type_input'),
          controller: _typeCtrl,
          onSubmitted: (_) => _submitTypedCoin(),
          style: const TextStyle(fontSize: 20, color: _navy),
          decoration: InputDecoration(
            hintText: 'Type your question',
            hintStyle: const TextStyle(fontSize: 18, color: _navy),
            contentPadding: const EdgeInsets.all(18),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _blue, width: 2),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _blue, width: 2.5),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            ElevatedButton(
              key: const Key('type_submit_btn'),
              onPressed: _busy ? null : _submitTypedCoin,
              style: ElevatedButton.styleFrom(
                backgroundColor: _blue,
                minimumSize: const Size(180, 56),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                _busy ? 'Checking...' : 'Check this coin',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: _white),
              ),
            ),
            OutlinedButton(
              key: const Key('type_back_btn'),
              onPressed: () => _goToStep(_MorganStep.home),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(120, 56),
                side: const BorderSide(color: _blue, width: 1.5),
              ),
              child: const Text('Back',
                  style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700, color: _navy)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAnswerCard() {
    return Container(
      key: const Key('morgan_answer_card'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _blue, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_lastTypedText.isNotEmpty) ...[
            Text(
              'You asked: "$_lastTypedText"',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: _blue,
              ),
            ),
            const SizedBox(height: 12),
          ],
          const Text(
            'Morgan says',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: _navy,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _morganAnswer,
            key: const Key('morgan_answer_text'),
            style: const TextStyle(fontSize: 18, height: 1.5, color: _navy),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              ElevatedButton.icon(
                key: const Key('answer_add_coin_instead_btn'),
                onPressed: _busy ? null : () => _proposeTypedCoin(_lastTypedText),
                icon: const Icon(Icons.add_circle_outline, color: _white),
                label: Text(
                  _busy ? 'Preparing...' : 'Add this coin instead',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _white,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _blue,
                  minimumSize: const Size(220, 56),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              OutlinedButton(
                key: const Key('answer_ask_another_btn'),
                onPressed: _busy
                    ? null
                    : () {
                        _typeCtrl.clear();
                        _goToStep(_MorganStep.typeCoin);
                      },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(180, 56),
                  side: const BorderSide(color: _blue, width: 1.5),
                ),
                child: const Text(
                  'Ask another question',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _navy,
                  ),
                ),
              ),
              OutlinedButton(
                key: const Key('answer_back_home_btn'),
                onPressed: _busy ? null : () => _goToStep(_MorganStep.home),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(120, 56),
                  side: const BorderSide(color: _blue, width: 1.5),
                ),
                child: const Text(
                  'Back',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _navy,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoScanStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isScanMode ? 'Scan with microscope' : 'Take or choose photos',
          style: const TextStyle(
              fontSize: 28, fontWeight: FontWeight.w800, color: _navy),
        ),
        const SizedBox(height: 12),
        if (_isScanMode) ...[
          const Text(
            'Choose camera',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('choose_camera_dropdown'),
            initialValue: _selectedCameraId,
            items: _cameras
                .map((c) => DropdownMenuItem(
                      value: c.deviceId,
                      child: Text(c.label,
                          style: const TextStyle(fontSize: 18, color: _navy)),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _selectedCameraId = v);
            },
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: _blue, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() => _showCameraHelp = !_showCameraHelp),
            child: const Text(
              "Why can't I see my camera?",
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _blue,
                  decoration: TextDecoration.underline),
            ),
          ),
          if (_showCameraHelp)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _softBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _blue),
              ),
              child: const Text(
                'Check that your USB microscope is plugged in and browser camera permission is allowed. You can also use Type anytime.',
                style: TextStyle(fontSize: 18, color: _navy),
              ),
            ),
          const SizedBox(height: 14),
        ],
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  key: const Key('pick_front_btn'),
                  onPressed: () => _captureFromCamera('front'),
                  icon: Icon(
                      _frontBytes != null
                          ? Icons.check_circle
                          : Icons.photo_camera_outlined,
                      color: _blue),
                  label: Text(
                    _frontBytes != null
                        ? 'Front photo ready'
                        : '1. Take front photo',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(180, 56),
                    side: const BorderSide(color: _blue, width: 1.5),
                  ),
                ),
                TextButton(
                  key: const Key('pick_front_file_btn'),
                  onPressed: () => _pickFileImage('front'),
                  child: const Text(
                    'Or choose a photo file',
                    style: TextStyle(fontSize: 18, color: _blue),
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  key: const Key('pick_back_btn'),
                  onPressed: () => _captureFromCamera('back'),
                  icon: Icon(
                      _backBytes != null
                          ? Icons.check_circle
                          : Icons.photo_camera_outlined,
                      color: _blue),
                  label: Text(
                    _backBytes != null
                        ? 'Back photo ready'
                        : '2. Take back photo (optional)',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(200, 56),
                    side: const BorderSide(color: _blue, width: 1.5),
                  ),
                ),
                TextButton(
                  key: const Key('pick_back_file_btn'),
                  onPressed: () => _pickFileImage('back'),
                  child: const Text(
                    'Or choose a photo file',
                    style: TextStyle(fontSize: 18, color: _blue),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        CheckboxListTile(
          value: _hasPlasticLabel,
          onChanged: (v) => setState(() => _hasPlasticLabel = v ?? false),
          title: const Text(
            'Is this coin in a plastic case with a label?',
            style: TextStyle(fontSize: 18, color: _navy),
          ),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        if (_hasPlasticLabel)
          OutlinedButton.icon(
            onPressed: () => _captureFromCamera('label'),
            icon: Icon(
                _labelBytes != null
                    ? Icons.check_circle
                    : Icons.qr_code_scanner,
                color: _blue),
            label: Text(
              _labelBytes != null
                  ? 'Label photo ready'
                  : '3. Label photo (optional)',
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(220, 56),
              side: const BorderSide(color: _blue, width: 1.5),
            ),
          ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            ElevatedButton(
              key: const Key('identify_photo_btn'),
              onPressed: (_frontBytes != null && !_busy)
                  ? _submitPhotoOrScan
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _blue,
                minimumSize: const Size(200, 56),
              ),
              child: Text(
                _busy ? 'Looking...' : 'Look at this coin',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: _white),
              ),
            ),
            OutlinedButton(
              key: const Key('photo_type_instead_btn'),
              onPressed: () => _goToStep(_MorganStep.typeCoin),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(160, 56),
                side: const BorderSide(color: _blue, width: 1.5),
              ),
              child: const Text('Type instead',
                  style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700, color: _navy)),
            ),
            OutlinedButton(
              key: const Key('photo_back_btn'),
              onPressed: () => _goToStep(_MorganStep.home),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(120, 56),
                side: const BorderSide(color: _blue, width: 1.5),
              ),
              child: const Text('Back',
                  style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700, color: _navy)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildConfirmCard() {
    final p = _proposed;
    if (p == null) return const SizedBox.shrink();

    final confWords = (p.isTypedEntry || p.confidencePct == null)
        ? 'You typed this, please check it.'
        : MorganFirstService.confidenceWords(p.confidencePct!);
    final subline = (p.isTypedEntry || p.confidencePct == null)
        ? null
        : MorganFirstService.confidenceSubline(p.confidencePct!);
    final canAdd = (p.isTypedEntry || p.confidencePct == null)
        ? true
        : MorganFirstService.canAddForConfidence(p.confidencePct!);
    final highlightFix = (p.isTypedEntry || p.confidencePct == null)
        ? false
        : MorganFirstService.highlightFixFirst(p.confidencePct!);

    final addBtn = ElevatedButton(
      key: const Key('confirm_add_btn'),
      onPressed: _busy ? null : _confirmAdd,
      style: ElevatedButton.styleFrom(
        backgroundColor: _blue,
        minimumSize: const Size(220, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Text(
        _busy ? 'Adding...' : 'Add to collection',
        style: const TextStyle(
            fontSize: 20, fontWeight: FontWeight.w800, color: _white),
      ),
    );

    final fixBtn = highlightFix
        ? ElevatedButton(
            key: const Key('confirm_fix_btn'),
            onPressed: _openFixDetails,
            style: ElevatedButton.styleFrom(
              backgroundColor: _blue,
              minimumSize: const Size(170, 56),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Fix details',
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: _white)),
          )
        : OutlinedButton(
            key: const Key('confirm_fix_btn'),
            onPressed: _openFixDetails,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(170, 56),
              side: const BorderSide(color: _blue, width: 1.5),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Fix details',
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: _navy)),
          );

    return Container(
      key: const Key('morgan_confirm_card'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _blue, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (p.frontBytes != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                p.frontBytes!,
                height: 160,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Text(
            p.name.isNotEmpty ? p.name : '${p.year} ${p.denomination}'.trim(),
            style: const TextStyle(
                fontSize: 26, fontWeight: FontWeight.w800, color: _navy),
          ),
          const SizedBox(height: 8),
          Text(
            confWords,
            key: const Key('confirm_confidence_text'),
            style: const TextStyle(
                fontSize: 20, fontWeight: FontWeight.w700, color: _blue),
          ),
          if (subline != null) ...[
            const SizedBox(height: 4),
            Text(subline, style: const TextStyle(fontSize: 18, color: _navy)),
          ],
          const SizedBox(height: 12),
          Text(
            'Mint mark: ${p.mintMark.isEmpty ? "None / Unknown" : p.mintMark}   •   Condition: ${p.condition}',
            style: const TextStyle(fontSize: 18, color: _navy),
          ),
          const SizedBox(height: 8),
          const Text(
            "A slab label (cert number) always beats Morgan's photo guess.",
            style: TextStyle(fontSize: 18, color: _navy),
          ),
          if (p.certNumber.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                final uri = p.gradingService.toUpperCase().contains('NGC')
                    ? Uri.parse(
                        'https://www.ngccoin.com/certlookup/${p.certNumber}/')
                    : Uri.parse(
                        'https://www.pcgs.com/cert/${p.certNumber}');
                launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              icon: const Icon(Icons.open_in_new, color: _blue),
              label: const Text(
                'Check this slab on the PCGS / NGC site',
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(240, 56),
                side: const BorderSide(color: _blue, width: 1.5),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (canAdd && !highlightFix) addBtn,
              if (!canAdd) ...[
                ElevatedButton(
                  key: const Key('confirm_retake_btn'),
                  onPressed: () => _goToStep(_MorganStep.photoScan),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _blue,
                    minimumSize: const Size(160, 56),
                  ),
                  child: const Text('Retake',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _white)),
                ),
                OutlinedButton(
                  key: const Key('confirm_type_fallback_btn'),
                  onPressed: () => _goToStep(_MorganStep.typeCoin),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(140, 56),
                    side: const BorderSide(color: _blue, width: 1.5),
                  ),
                  child: const Text('Type',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _navy)),
                ),
              ],
              if (canAdd) fixBtn,
              if (canAdd && highlightFix) addBtn,
              OutlinedButton(
                key: const Key('confirm_skip_btn'),
                onPressed: _confirmSkipDialog,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(160, 56),
                  side: const BorderSide(color: _blue, width: 1.5),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Skip this coin',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _navy)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFixDetailsStep() {
    return Container(
      key: const Key('morgan_fix_details'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _blue, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Fix details',
            style: TextStyle(
                fontSize: 26, fontWeight: FontWeight.w800, color: _navy),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('fix_name_input'),
            controller: _fixNameCtrl,
            style: const TextStyle(fontSize: 18, color: _navy),
            decoration: const InputDecoration(
              labelText: 'Coin name / denomination',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('fix_year_input'),
            controller: _fixYearCtrl,
            style: const TextStyle(fontSize: 18, color: _navy),
            decoration: const InputDecoration(
              labelText: 'Year',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('fix_mint_input'),
            controller: _fixMintCtrl,
            style: const TextStyle(fontSize: 18, color: _navy),
            decoration: const InputDecoration(
              labelText: 'Mint mark',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('fix_condition_input'),
            controller: _fixCondCtrl,
            style: const TextStyle(fontSize: 18, color: _navy),
            decoration: const InputDecoration(
              labelText: 'Condition',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              ElevatedButton(
                key: const Key('fix_done_btn'),
                onPressed: _busy ? null : _saveFixedDetailsAndReturnToCard,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _blue,
                  minimumSize: const Size(200, 56),
                ),
                child: const Text('Back to confirm card',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _white)),
              ),
              OutlinedButton(
                onPressed: () => _goToStep(_MorganStep.confirmCard),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(120, 56),
                  side: const BorderSide(color: _blue, width: 1.5),
                ),
                child: const Text('Cancel',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _navy)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDoneStep(bool isPhone) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Added. Next coin?',
          key: Key('morgan_done_heading'),
          style: TextStyle(
              fontSize: 30, fontWeight: FontWeight.w800, color: _navy),
        ),
        const SizedBox(height: 16),
        _buildThreeTileGrid(isPhone),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          key: const Key('see_my_coins_btn'),
          onPressed: widget.onSeeMyCoins ?? widget.onSwitchToFullSite,
          icon: const Icon(Icons.collections_bookmark_outlined, color: _blue),
          label: const Text(
            'See my coins',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w700, color: _navy),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(200, 56),
            side: const BorderSide(color: _blue, width: 2),
          ),
        ),
      ],
    );
  }
}
