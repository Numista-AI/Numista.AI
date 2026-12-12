import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../services/http_auth_client.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:convert';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:http_parser/http_parser.dart';
import '../models/coin_model.dart';
import '../services/set_grouping_service.dart';
import '../services/auth_service.dart';
import '../services/wishlist_service.dart';
import '../services/morgan_prefs.dart';
import '../services/morgan_chat_context.dart';
import '../services/tts_voice_service.dart';
import '../services/stt_voice_service.dart';
import '../services/morgan_action_bus.dart';
import '../services/morgan_screen_state_registry.dart';
import '../services/morgan_proactive_rescue_observer.dart';
import '../services/morgan_voice_confirmation_parser.dart';
import '../widgets/morgan_settings_panel.dart';
import '../widgets/morgan_copilot_cards.dart';
import '../widgets/upgrade_prompt_dialog.dart';
import 'public_info_screens.dart';
import '../constants.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  AiChatScreen — Phase 3: Collection-Aware Morgan Chat
//  ──────────────────────────────────────────────────────
//  Morgan now knows the user's entire collection from Firestore.
//  • Opens with a personalised greeting ("You've got 47 coins worth $2,450 …")
//  • Passes a system prompt + collection context to every API call
//  • Uses Morgan's dark navy + teal colour palette
//  • Large readable text (≥ 15px) with warm, patient tone
// ══════════════════════════════════════════════════════════════════════════════

/// Extracts a user-friendly message for HTTP 429/422 responses instead of generic error text.
/// Handles both plain-string `detail` and structured `detail.message` JSON maps.
String formatChatErrorResponse(int statusCode, String body, {bool isSignedOut = false}) {
  if (statusCode == 429) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return detail.trim();
        }
        if (detail is Map && detail['message'] is String) {
          final msg = (detail['message'] as String).trim();
          if (msg.isNotEmpty) return msg;
        }
      }
    } catch (_) {
      // Fall through to default 429 message if body is not valid JSON
    }
    return isSignedOut
        ? 'You\'ve used today\'s free value previews. Free previews reset each day — sign in free to keep checking coins.'
        : 'Daily Morgan web lookup limit reached. Please try again tomorrow.';
  }
  if (statusCode == 422) {
    return 'I had trouble reading that question — please try typing the coin\'s year and name again (for example: 1949-D Franklin Half Dollar).';
  }
  return 'Error $statusCode: please try again.';
}

/// Formats a coin display title without leaving a leading "-MINT" when year is unknown.
String formatCoinDisplayTitle({
  dynamic year,
  dynamic mintMark,
  dynamic denomination,
  dynamic series,
}) {
  String clean(dynamic v) {
    final s = (v ?? '').toString().trim();
    final low = s.toLowerCase();
    if (s.isEmpty || low == 'unknown' || low == 'none' || low == 'n/a' || low == 'null') {
      return '';
    }
    return s;
  }

  final yr = clean(year);
  final mm = clean(mintMark);
  final denom = clean(denomination);
  final ser = clean(series);
  final mainNoun = denom.isNotEmpty ? denom : (ser.isNotEmpty ? ser : 'Coin');
  if (yr.isNotEmpty && mm.isNotEmpty) return '$yr-$mm $mainNoun';
  if (yr.isNotEmpty) return '$yr $mainNoun';
  if (mm.isNotEmpty) return '$mainNoun ($mm mint)';
  return mainNoun;
}

/// Parses inline **bold** and *italic* markdown into TextSpans so raw asterisks never leak (AI-2).
List<TextSpan> parseInlineMarkdownSpans(String input, TextStyle baseStyle) {
  final spans = <TextSpan>[];
  final pattern = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
  int lastEnd = 0;
  for (final match in pattern.allMatches(input)) {
    if (match.start > lastEnd) {
      spans.add(TextSpan(text: input.substring(lastEnd, match.start), style: baseStyle));
    }
    if (match.group(1) != null) {
      spans.add(TextSpan(
        text: match.group(1),
        style: baseStyle.copyWith(fontWeight: FontWeight.bold),
      ));
    } else if (match.group(2) != null) {
      spans.add(TextSpan(
        text: match.group(2),
        style: baseStyle.copyWith(fontStyle: FontStyle.italic),
      ));
    }
    lastEnd = match.end;
  }
  if (lastEnd < input.length) {
    spans.add(TextSpan(text: input.substring(lastEnd), style: baseStyle));
  }
  if (spans.isEmpty) {
    spans.add(TextSpan(text: input, style: baseStyle));
  }
  return spans;
}

class AiChatScreen extends StatefulWidget {
  /// Optional pre-populated query (from "Ask Morgan" button on a catalog item or coin).
  final String? initialQuery;
  /// Monotonic nonce incremented by callers so identical repeat queries still dispatch.
  final int initialQueryNonce;
  /// Notified once the initial query has been accepted for dispatch (with its nonce).
  final ValueChanged<int>? onInitialQueryConsumed;
  /// Optional canonical NAC1 catalog code for Tier-0 Catalog-First Morgan lookup (Wave 2 Component C).
  final String? initialNacCode;
  final bool isPopout;
  final bool isMinimized;
  final bool isDocked;
  final VoidCallback? onClose;
  final VoidCallback? onMinimize;
  final VoidCallback? onToggleDock;
  final ValueChanged<DragUpdateDetails>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final VoidCallback? onNavigateToCollection;
  /// Optional callback to open Plans & Billing (/pricing) (R5-03).
  final VoidCallback? onOpenPricing;
  /// Optional callback to open a catalog entry by NAC1 code (Wave 2 Component C).
  final ValueChanged<String>? onOpenCatalogNac;
  @visibleForTesting
  final bool testSkipFirebase;
  @visibleForTesting
  final Future<void> Function()? testLoadGate;
  @visibleForTesting
  final bool testSignedOutPreview;
  @visibleForTesting
  final Uint8List? testInitialPhotoBytes;
  @visibleForTesting
  final String? testInitialPhotoName;

  const AiChatScreen({
    super.key,
    this.initialQuery,
    this.initialQueryNonce = 0,
    this.onInitialQueryConsumed,
    this.initialNacCode,
    this.isPopout = false,
    this.isMinimized = false,
    this.isDocked = false,
    this.onClose,
    this.onMinimize,
    this.onToggleDock,
    this.onDragUpdate,
    this.onDragEnd,
    this.onNavigateToCollection,
    this.onOpenPricing,
    this.onOpenCatalogNac,
    this.testSkipFirebase = false,
    this.testLoadGate,
    this.testSignedOutPreview = false,
    this.testInitialPhotoBytes,
    this.testInitialPhotoName,
  });

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<Map<String, dynamic>> _messages = [];
  late final FocusNode _focusNode;

  bool _isLoading = false;
  bool _isLoadingHistory = true;
  bool _isLoadingContext = true;
  String? _sessionId;
  MorganCollectionContext? _ctx;
  String _displayName = 'there';
  String? _pendingInitialQuery;
  int _pendingInitialNonce = -1;
  int _lastAcceptedNonce = -1;

  // Group photo & Co-Pilot gate state
  Uint8List? _pendingPhotoBytes;
  String? _pendingPhotoName;
  bool _isIdentifyingPhoto = false;
  bool _isUndoingGroup = false;
  MorganGateProposal? _activeGateProposal;

  // ── Morgan colour palette (WCAG AA/AAA >= 4.5:1 / >= 7.0:1) ───────────────
  Color get _bg => Theme.of(context).brightness == Brightness.dark ? Color(0xFF0B1220) : Color(0xFFF4F4F2);
  Color get _surf => Theme.of(context).brightness == Brightness.dark ? Color(0xFF162033) : Colors.white;
  Color get _teal => Color(0xFF2DD4BF);
  static const _gold  = Color(0xFFD4A843);   // Morgan gold
  Color get _sub => Theme.of(context).brightness == Brightness.dark ? Color(0xFFCBD5E1) : Color(0xFF475569);
  Color get _userBubble => Theme.of(context).brightness == Brightness.dark ? Color(0xFF1E4D4D) : Color(0xFFE0F2F1);
  Color get _aiBubble => Theme.of(context).brightness == Brightness.dark ? Color(0xFF162033) : Color(0xFFF0F4F8);
  Color get _textPrimary => Theme.of(context).brightness == Brightness.dark ? Color(0xFFF8FAFC) : Color(0xFF0F172A);

  // ── Firestore session path (Keyed strictly by Auth UID) ────────────────────
  CollectionReference? get _sessionsRef {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    final uid = user.uid.isNotEmpty ? user.uid : (user.email ?? 'guest_uid');
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('ai_chat_sessions');
  }

  DocumentReference? get _currentSessionRef =>
      _sessionId == null ? null : _sessionsRef?.doc(_sessionId);

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    if (widget.testInitialPhotoBytes != null) {
      _pendingPhotoBytes = widget.testInitialPhotoBytes;
      _pendingPhotoName = widget.testInitialPhotoName ?? 'coin.jpg';
      if (widget.initialQuery != null && widget.initialQuery!.trim().isNotEmpty) {
        _controller.text = widget.initialQuery!.trim();
      }
    } else {
      final initQ = widget.initialQuery?.trim();
      if (initQ != null && initQ.isNotEmpty) {
        _pendingInitialQuery = initQ;
        _pendingInitialNonce = widget.initialQueryNonce;
        _lastAcceptedNonce = widget.initialQueryNonce;
      }
    }
    SttVoiceService.instance.addListener(_onSttServiceChanged);
    MorganActionBus.instance.onProposeConfirmation =
        (actionType, summaryText, payload) async {
      if (!mounted) return;
      setState(() {
        _activeGateProposal = MorganGateProposal(
          actionType: actionType,
          summaryText: summaryText,
          payload: payload,
        );
      });
    };
    _loadEverything();
    if (!widget.isPopout) {
      MorganScreenStateRegistry.instance.markScreenHydrated(
        route: 'AI Deepdive',
        hydrated: true,
      );
    }
    if (widget.isPopout) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant AiChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextQ = widget.initialQuery?.trim();
    final changed = nextQ != null &&
        nextQ.isNotEmpty &&
        (widget.initialQueryNonce != oldWidget.initialQueryNonce ||
            widget.initialQuery != oldWidget.initialQuery);
    if (changed &&
        (widget.initialQueryNonce != _lastAcceptedNonce ||
            nextQ != oldWidget.initialQuery?.trim())) {
      _pendingInitialQuery = nextQ;
      _pendingInitialNonce = widget.initialQueryNonce;
      _lastAcceptedNonce = widget.initialQueryNonce;
      _dispatchPendingInitialQueryIfReady();
    }
  }

  void _onSttServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _executeGateProposalConfirm(MorganGateProposal proposal) async {
    final token = proposal.payload['confirm_token']?.toString();
    if (token != null && token.isNotEmpty) {
      try {
        final resp = await HttpAuthClient.post(
          Uri.parse('$kApiBaseUrl/api/morgan/confirm'),
          body: jsonEncode({
            'confirm_token': token,
            'action_type': proposal.actionType,
            'payload': proposal.payload,
          }),
        );
        if (!mounted) return;
        setState(() {
          _activeGateProposal = null;
          _messages.add({
            'role': 'assistant',
            'content': resp.statusCode == 200
                ? 'All saved! Your collection has been updated.'
                : formatChatErrorResponse(resp.statusCode, resp.body),
          });
        });
        _scrollToBottom();
        return;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _activeGateProposal = null;
      _messages.add({
        'role': 'assistant',
        'content': 'Confirmed! That step is complete.',
      });
    });
    _scrollToBottom();
  }

  Future<void> _loadEverything() async {
    if (widget.testLoadGate != null) {
      await widget.testLoadGate!();
    }
    if (widget.testSkipFirebase) {
      _displayName = 'there';
      _ctx = null;
      if (mounted) {
        setState(() {
          _isLoadingContext = false;
          _isLoadingHistory = false;
        });
      }
      _dispatchPendingInitialQueryIfReady();
      return;
    }
    // Load user name and collection context in parallel with session history
    final nameF = MorganPrefs.getDisplayName();
    final ctxF  = MorganChatContextService.load(forceRefresh: true);

    _displayName = await nameF;
    _ctx = await ctxF;
    if (mounted) setState(() => _isLoadingContext = false);

    await _loadOrCreateSession();
  }

  Future<void> _loadOrCreateSession() async {
    if (AuthService.isGuest) {
      if (mounted) setState(() => _isLoadingHistory = false);
      _sendMorganOpener();
      _dispatchPendingInitialQueryIfReady();
      return;
    }

    try {
      final ref = _sessionsRef;
      if (ref == null) {
        if (mounted) setState(() => _isLoadingHistory = false);
        _dispatchPendingInitialQueryIfReady();
        return;
      }

      final snap = await ref
          .orderBy('updated_at', descending: true)
          .limit(1)
          .get();

      if (snap.docs.isNotEmpty && _pendingInitialQuery == null) {
        final doc = snap.docs.first;
        _sessionId = doc.id;
        final raw = (doc.data() as Map<String, dynamic>)['messages'] as List? ?? [];
        final loaded = raw
            .whereType<Map>()
            .map((m) => {
                  'role':    m['role']?.toString() ?? 'user',
                  'content': m['content']?.toString() ?? '',
                })
            .toList();
        if (loaded.isNotEmpty &&
            _ctx != null &&
            loaded.first['role'] == 'assistant' &&
            isReplaceableMorganOpener(loaded.first['content'] ?? '')) {
          loaded.first['content'] = _ctx!.openingMessage;
        }
        if (mounted) {
          setState(() {
            _messages.addAll(loaded.cast<Map<String, dynamic>>());
            _isLoadingHistory = false;
          });
        }
        _scrollToBottom();
      } else {
        await _startNewSession();
        _sendMorganOpener();
      }
    } catch (e) {
      debugPrint('[AiChat] Failed to load session: $e');
      if (mounted) setState(() => _isLoadingHistory = false);
      _sendMorganOpener();
    }
    _dispatchPendingInitialQueryIfReady();
  }

  Future<void> _startNewSession() async {
    final id = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    _sessionId = id;
    await _sessionsRef?.doc(id).set({
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
      'messages':   [],
    });
    if (mounted) {
      setState(() {
        _messages.clear();
        _isLoadingHistory = false;
      });
    }
  }

  /// Insert Morgan's personalised opening message (no API call — generated locally).
  void _sendMorganOpener() {
    if (_ctx == null || _messages.isNotEmpty) return;
    final openerMsg = {
      'role': 'assistant',
      'content': _ctx!.openingMessage,
    };
    if (mounted) setState(() => _messages.add(openerMsg));
    _persistMessages([openerMsg]);
    _scrollToBottom();
  }

  void _dispatchPendingInitialQueryIfReady() {
    if (!mounted) return;
    if (_isLoadingHistory || _isLoadingContext) return;
    if (widget.testInitialPhotoBytes != null && _pendingPhotoBytes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _pendingPhotoBytes == null) return;
        _sendGroupPhoto();
      });
      return;
    }
    final q = _pendingInitialQuery;
    if (q == null || q.isEmpty) return;
    final nonce = _pendingInitialNonce;
    _pendingInitialQuery = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onInitialQueryConsumed?.call(nonce);
      _send(q, restoreInputOnFailure: true);
    });
  }

  @override
  void dispose() {
    SttVoiceService.instance.removeListener(_onSttServiceChanged);
    _controller.dispose();
    _scrollCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pickGroupPhoto() async {
    final isMobile = Theme.of(context).platform == TargetPlatform.android ||
        Theme.of(context).platform == TargetPlatform.iOS;

    Uint8List? bytes;
    String? name;

    if (isMobile) {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 90,
      );
      if (picked == null) return;
      bytes = await picked.readAsBytes();
      name = picked.name;
    } else {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      bytes = result.files.first.bytes;
      name = result.files.first.name;
    }

    if (bytes == null) return;
    setState(() {
      _pendingPhotoBytes = bytes;
      _pendingPhotoName = name ?? 'photo.jpg';
    });
  }

  bool get _isSignedOutMode {
    if (widget.testSignedOutPreview) return true;
    if (widget.testSkipFirebase) return false;
    try {
      return FirebaseAuth.instance.currentUser == null;
    } catch (_) {
      return true;
    }
  }

  /// Sanitizes recent chat messages for backend POSTs: keeps at most [maxEntries] entries
  /// with ONLY role, content, and optional compact coin_context (NEVER photo_bytes).
  List<Map<String, dynamic>> _buildSanitizedHistory({int maxEntries = 6}) {
    final slice = _messages.length > maxEntries
        ? _messages.sublist(_messages.length - maxEntries)
        : _messages;
    return slice
        .where((m) => m['is_loading'] != true)
        .map((m) => <String, dynamic>{
              'role': (m['role'] ?? 'user').toString(),
              'content': (m['content'] ?? '').toString(),
              if (m['coin_context'] is Map) 'coin_context': m['coin_context'],
            })
        .toList(growable: false);
  }

  Future<void> _sendGroupPhoto() async {
    final bytes = _pendingPhotoBytes!;
    final name = _pendingPhotoName ?? 'photo.jpg';
    final userMessage = _controller.text.trim().isNotEmpty
        ? _controller.text.trim()
        : 'What is this coin worth?';
    final bool isSignedOut = _isSignedOutMode;

    setState(() {
      _pendingPhotoBytes = null;
      _pendingPhotoName = null;
      _controller.clear();
      _isIdentifyingPhoto = true;
      // Add user message with photo
      _messages.add({
        'role': 'user',
        'content': userMessage,
        'photo_bytes': bytes,
      });
      // Add Morgan thinking
      _messages.add({
        'role': 'assistant',
        'content': 'Let me take a look at your coin...',
        'is_loading': true,
      });
    });
    _scrollToBottom();

    try {
      final uri = Uri.parse(
        isSignedOut
            ? '$kApiBaseUrl/api/public/morgan/photo_value_preview'
            : '$kApiBaseUrl/api/identify_group_photo',
      );
      final fields = <String, String>{
        if (!isSignedOut)
          'user_email': widget.testSkipFirebase ? 'test@numista.ai' : AuthService.userEmail,
        'message': userMessage,
      };
      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'jpeg';
      final mimeSub = ext == 'jpg' ? 'jpeg' : ext;
      final streamedResponse = await HttpAuthClient.multipartPost(
        uri,
        fields: fields,
        files: [
          http.MultipartFile.fromBytes(
            'image',
            bytes,
            filename: name,
            contentType: MediaType('image', mimeSub),
          ),
        ],
        timeout: const Duration(seconds: 50),
      );
      final responseBody = await streamedResponse.stream
          .bytesToString()
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;

      if (streamedResponse.statusCode != 200) {
        setState(() {
          _isIdentifyingPhoto = false;
          _messages.removeWhere((m) => m['is_loading'] == true);
          _messages.add({
            'role': 'assistant',
            'content': formatChatErrorResponse(
              streamedResponse.statusCode,
              responseBody,
              isSignedOut: isSignedOut,
            ),
            if (isSignedOut) 'is_signed_out_preview': true,
          });
        });
        _scrollToBottom();
        return;
      }

      final data = jsonDecode(responseBody) as Map<String, dynamic>;

      setState(() {
        _isIdentifyingPhoto = false;
        // Remove the loading message
        _messages.removeWhere((m) => m['is_loading'] == true);

        if (data['error'] != null) {
          _messages.add({
            'role': 'assistant',
            'content': (data['morgan_reply']?.toString().trim().isNotEmpty == true)
                ? data['morgan_reply'].toString()
                : 'I had trouble reading that photo. Could you try again with better lighting?',
          });
        } else {
          final coinCount = data['coin_count'] ?? 0;
          final grouped = data['appears_grouped'] == true;
          final groupName = data['suggested_group_name'] ?? 'Coin Set';
          final serverReply = data['morgan_reply']?.toString().trim() ?? '';

          String morganText;
          if (serverReply.isNotEmpty) {
            morganText = serverReply;
          } else if (coinCount == 0) {
            morganText = 'I couldn\'t make out any coins in that photo. Could you try a clearer image?';
          } else if (coinCount == 1) {
            final coin = data['coins'][0];
            final coinTitle = formatCoinDisplayTitle(
              year: coin["year"],
              mintMark: coin["mint_mark"],
              denomination: coin["denomination"],
              series: coin["program_series"],
            );
            morganText = 'I found one coin — a $coinTitle. Would you like to add it to your collection?';
          } else if (grouped) {
            morganText = 'I found $coinCount coins in your photo! They look like they\'re together in one holder.\n\nSave as "$groupName"?';
          } else {
            morganText = 'I found $coinCount coins in your photo. Would you like to save them?';
          }

          final valuations = (data['valuations'] is List)
              ? (data['valuations'] as List)
                  .whereType<Map>()
                  .map((v) => Map<String, dynamic>.from(v))
                  .toList(growable: false)
              : null;

          _messages.add({
            'role': 'assistant',
            'content': morganText,
            if (valuations != null && valuations.isNotEmpty) 'valuations': valuations,
            if (data['coin_context_summary'] is Map)
              'coin_context': Map<String, dynamic>.from(data['coin_context_summary'] as Map),
            if (data['model_fallback_disclosure'] != null)
              'model_fallback_disclosure': data['model_fallback_disclosure'],
            if (data['is_signed_out_preview'] == true || isSignedOut)
              'is_signed_out_preview': true,
            if (data['remaining_anonymous_previews'] != null)
              'remaining_anonymous_previews': data['remaining_anonymous_previews'],
            if (!isSignedOut && data['can_add_to_collection'] != false && (coinCount is int && coinCount > 0))
              'action_payload': {
                'action': 'group_photo_proposal',
                ...data,
              },
          });
        }
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isIdentifyingPhoto = false;
        _messages.removeWhere((m) => m['is_loading'] == true);
        _messages.add({
          'role': 'assistant',
          'content': 'Something went wrong while scanning your photo. Please try again.',
        });
      });
    }
  }

  Future<void> _send(String query, {bool restoreInputOnFailure = false}) async {
    final normalizedInput =
        MorganVoiceConfirmationParser.normalizeNumismaticTranscript(query);
    final rawQuery = normalizedInput.trim();
    if (rawQuery.isEmpty) return;

    void restoreInputIfRequested() {
      if (restoreInputOnFailure && mounted && _controller.text.trim().isEmpty) {
        _controller.text = rawQuery;
        _controller.selection = TextSelection.collapsed(offset: rawQuery.length);
      }
    }

    MorganProactiveRescueObserver.instance.recordUserActivity();

    // Check if previous assistant message was a clarifying question (e.g., asking for mint mark)
    String effectiveQuery = rawQuery;
    if (_messages.isNotEmpty && _messages.last['role'] == 'assistant') {
      final lastAssistantText = _messages.last['content'] ?? '';
      if (rawQuery.length <= 4 && (lastAssistantText.contains('mint') || lastAssistantText.contains('grade') || lastAssistantText.contains('year'))) {
        effectiveQuery = 'Clarification response: "$rawQuery" (in response to: "$lastAssistantText")';
      }
    }

    final userMsg = {'role': 'user', 'content': rawQuery};
    setState(() {
      _messages.add(userMsg);
      _isLoading = true;
    });
    _controller.clear();
    _scrollToBottom();

    final bool isSignedOut = _isSignedOutMode;
    final sanitizedHistory = _buildSanitizedHistory(maxEntries: isSignedOut ? 4 : 6);

    if (!isSignedOut) {
      String? idToken;
      if (widget.testSkipFirebase) {
        idToken = await HttpAuthClient.getIdToken();
      } else {
        final user = FirebaseAuth.instance.currentUser;
        if (user == null) {
          restoreInputIfRequested();
          if (!mounted) return;
          setState(() {
            _messages.add({
              'role': 'assistant',
              'content': 'You need to sign in again to chat with me. Please sign in and try again.',
            });
            _isLoading = false;
          });
          return;
        }
        idToken = await user.getIdToken();
      }

      if (idToken == null || idToken.isEmpty) {
        restoreInputIfRequested();
        if (!mounted) return;
        setState(() {
          _messages.add({
            'role': 'assistant',
            'content': 'Your session has expired. Please sign in again.',
          });
          _isLoading = false;
        });
        return;
      }
    }

    final String requestEmail = isSignedOut
        ? ''
        : (widget.testSkipFirebase ? 'test@numista.ai' : AuthService.userEmail);

    try {
      http.Response response;
      if (isSignedOut) {
        response = await HttpAuthClient.post(
          Uri.parse('$kApiBaseUrl/api/public/morgan/value_preview'),
          body: jsonEncode({
            'query': effectiveQuery,
            'chat_history': sanitizedHistory,
          }),
          timeout: const Duration(seconds: 45),
        );
      } else {
        response = await HttpAuthClient.post(
          Uri.parse('$kApiBaseUrl/api/morgan/copilot'),
          body: jsonEncode({
            'user_email':          requestEmail,
            'query':               effectiveQuery,
            'chat_history':        sanitizedHistory,
            'collection_context':  _ctx?.systemPrompt ?? '',
            'user_name':           _displayName,
            'screen_state':        MorganScreenStateRegistry.instance.toCompactJson(),
            if (widget.initialNacCode != null && widget.initialNacCode!.isNotEmpty)
              'nac_code':          widget.initialNacCode,
          }),
          timeout: const Duration(seconds: 45),
        );

        if (response.statusCode == 404 || response.statusCode == 501) {
          response = await HttpAuthClient.post(
            Uri.parse('$kApiBaseUrl/api/deep_dive'),
            body: jsonEncode({
              'user_email':          requestEmail,
              'query':               effectiveQuery,
              'chat_history':        sanitizedHistory,
              'collection_context':  _ctx?.systemPrompt ?? '',
              'user_name':           _displayName,
              if (widget.initialNacCode != null && widget.initialNacCode!.isNotEmpty)
                'nac_code':          widget.initialNacCode,
            }),
          );
        }
      }
      if (!mounted) return;

      String replyText;
      String? actionPayloadJson;
      List<Map<String, dynamic>>? catalogCards;
      List<Map<String, dynamic>>? valuations;
      List<String>? conditionOptions;
      Map<String, dynamic>? coinContext;
      String? modelFallbackDisclosure;
      bool isSignedOutPreviewResp = isSignedOut;
      int? remainingAnonPreviews;
      dynamic missingItemReportPrompt;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        replyText = data['response'] ?? 'No response.';
        if (data is Map && data['valuations'] is List) {
          final parsedVals = (data['valuations'] as List)
              .whereType<Map>()
              .map((v) => Map<String, dynamic>.from(v))
              .toList(growable: false);
          if (parsedVals.isNotEmpty) {
            valuations = parsedVals;
          }
        }
        if (data is Map && data['condition_options'] is List) {
          final parsedOpts = (data['condition_options'] as List)
              .map((e) => e.toString())
              .where((s) => s.trim().isNotEmpty)
              .toList(growable: false);
          if (parsedOpts.isNotEmpty) {
            conditionOptions = parsedOpts;
          }
        }
        if (data is Map && data['coin_context'] is Map) {
          coinContext = Map<String, dynamic>.from(data['coin_context'] as Map);
        }
        if (data is Map && data['model_fallback_disclosure'] != null) {
          modelFallbackDisclosure = data['model_fallback_disclosure'].toString();
        }
        if (data is Map && data['is_signed_out_preview'] == true) {
          isSignedOutPreviewResp = true;
        }
        if (data is Map && data['remaining_anonymous_previews'] is num) {
          remainingAnonPreviews = (data['remaining_anonymous_previews'] as num).toInt();
        }
        if (data is Map && data['catalog_cards'] is List) {
          final parsed = (data['catalog_cards'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
          if (parsed.isNotEmpty) {
            catalogCards = parsed;
          }
        }
        if (data is Map &&
            data['missing_item_report_prompt'] != null &&
            data['missing_item_report_prompt'] != false) {
          final rawPrompt = data['missing_item_report_prompt'];
          if (rawPrompt is Map) {
            missingItemReportPrompt = Map<String, dynamic>.from(rawPrompt);
          } else if (rawPrompt == true) {
            missingItemReportPrompt = true;
          }
        }
        if (data['action_payload'] != null &&
            !(data['action_payload'] is Map &&
                data['action_payload']['status'] == 'rate_limited')) {
          actionPayloadJson = jsonEncode(data['action_payload']);
        }
        if (data is Map && data['actions'] is List && (data['actions'] as List).isNotEmpty) {
          final cmds = (data['actions'] as List)
              .whereType<Map>()
              .map((m) => MorganActionCommand.fromJson(Map<String, dynamic>.from(m)))
              .toList(growable: false);
          if (cmds.isNotEmpty) {
            await MorganActionBus.instance.executeTurn(
              commands: cmds,
              tierUsed: (data['tier_used'] as int?) ?? 1,
              tokensBilled: (data['tokens_billed'] as int?) ?? 0,
              costUsd: (data['estimated_cost_usd'] as num?)?.toDouble() ?? 0.0,
            );
          }
        }
        if (data is Map && data['proposal'] is Map) {
          final prop = Map<String, dynamic>.from(data['proposal'] as Map);
          _activeGateProposal = MorganGateProposal(
            actionType: prop['action_type']?.toString() ?? 'add_coin',
            summaryText: prop['summary_text']?.toString() ?? replyText,
            payload: prop,
          );
        }
      } else {
        restoreInputIfRequested();
        replyText = formatChatErrorResponse(
          response.statusCode,
          response.body,
          isSignedOut: isSignedOut,
        );
      }

      final bool wantsPricingCta = RegExp(
        r'\b(upgrade|pricing|plans?|subscription|billing|platinum|copper|silver|gold|lifetime)\b',
        caseSensitive: false,
      ).hasMatch(effectiveQuery);
      final bool hitLimit = response.statusCode == 429 || response.statusCode == 403;
      final aiMsg = {
        'role': 'assistant',
        'content': replyText,
        // ignore: use_null_aware_elements
        if (actionPayloadJson != null) 'action_payload': actionPayloadJson,
        'catalog_cards': ?catalogCards,
        'valuations': ?valuations,
        'condition_options': ?conditionOptions,
        'coin_context': ?coinContext,
        'model_fallback_disclosure': ?modelFallbackDisclosure,
        if (isSignedOutPreviewResp) 'is_signed_out_preview': true,
        'remaining_anonymous_previews': ?remainingAnonPreviews,
        'missing_item_report_prompt': ?missingItemReportPrompt,
        if (wantsPricingCta || hitLimit) 'show_pricing_cta': true,
      };
      setState(() {
        _messages.add(aiMsg);
        _isLoading = false;
      });
      if (!isSignedOut) {
        _persistMessages([userMsg, aiMsg]);
      }
    } catch (e) {
      if (!mounted) return;
      restoreInputIfRequested();
      final errorMsg = {
        'role': 'assistant',
        'content':
            'I couldn\'t reach the server just now — please check your connection and try again.',
      };
      setState(() {
        _messages.add(errorMsg);
        _isLoading = false;
      });
      _persistMessages([userMsg, errorMsg]);
    }
    _scrollToBottom();
  }

  void _persistMessages(List<Map<String, dynamic>> newMsgs) {
    if (widget.testSkipFirebase || AuthService.isGuest || _currentSessionRef == null) return;
    _currentSessionRef!.update({
      'messages':     FieldValue.arrayUnion(newMsgs),
      'updated_at':   FieldValue.serverTimestamp(),
      'last_preview': newMsgs.last['content']?.toString().substring(
              0, newMsgs.last['content'].toString().length.clamp(0, 80)) ??
          '',
    }).catchError((e) => debugPrint('[AiChat] Persist error: $e'));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _onNewChat() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surf,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Start a new chat?',
            style: TextStyle(color: _textPrimary, fontWeight: FontWeight.bold)),
        content: Text(
          'I\'ll remember your collection, but this conversation will start fresh.',
          style: TextStyle(color: _sub, fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: _sub)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _teal,
              foregroundColor: Colors.black87,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('New Chat'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      setState(() => _isLoadingHistory = true);
      await _startNewSession();
      _sendMorganOpener();
    }
  }

  // ── Context-aware suggestion pills ───────────────────────────────────────
  List<String> get _suggestions {
    if (_ctx == null || _ctx!.isEmpty) {
      return [
        'How do I add my first coin?',
        'What makes coins valuable?',
        'What is a Morgan Silver Dollar?',
        'How does the Microscope work?',
      ];
    }
    final topCoin = _ctx!.topCoinsByValue.isNotEmpty
        ? _ctx!.topCoinsByValue.first.split(' — ').first
        : null;
    return [
      'What is my most valuable coin?',
      if (topCoin != null) 'Tell me more about my $topCoin',
      'How much profit have I made?',
      if (_ctx!.metals.isNotEmpty) 'How much ${_ctx!.metals.first.toLowerCase()} do I own?',
      'What should I add next to my collection?',
      'Which of my coins should I sell?',
      'Summarise my whole collection',
    ];
  }

  // ── Build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Semantics(
      identifier: 'morgan_chat_panel',
      container: true,
      label: 'Morgan AI Co-Pilot',
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Container(
          color: _bg,
          child: Column(
            children: [
              _buildHeader(),
              if (!widget.isMinimized) ...[
                if (_isLoadingHistory || _isLoadingContext)
                  LinearProgressIndicator(
                    color: _teal, backgroundColor: _surf, minHeight: 2),

                // D7: Non-blocking, dismissible inline Co-Pilot opt-in banner (replaces blocking modal)
                ListenableBuilder(
                  listenable: MorganSettingsService.instance,
                  builder: (context, _) {
                    final settings = MorganSettingsService.instance;
                    if (settings.consentDecided || settings.consentBannerDismissed) {
                      return const SizedBox.shrink();
                    }
                    return Container(
                      key: const Key('morgan_copilot_optin_banner'),
                      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: _surf,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _teal.withAlpha(110)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.visibility_outlined, color: _teal, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Text-Only Mode is on. Turn on Screen Vision & Voice?',
                              style: TextStyle(color: _textPrimary, fontSize: 12),
                            ),
                          ),
                          TextButton(
                            onPressed: () => settings.acceptFullCopilotConsent(),
                            child: Text('Turn On', style: TextStyle(color: _teal, fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                          IconButton(
                            icon: Icon(Icons.close, size: 16, color: _sub),
                            tooltip: 'Keep Text-Only Mode',
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            padding: EdgeInsets.zero,
                            onPressed: () => settings.dismissConsentBanner(),
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Unified Step Guide, Proactive Rescue & Senior Confirmation Gate Host
                MorganCopilotBannerHost(
                  activeProposal: _activeGateProposal,
                  onConfirmProposal: _executeGateProposalConfirm,
                  onCancelProposal: () {
                    setState(() => _activeGateProposal = null);
                  },
                ),

                // Suggestion pills (empty state — scrollable inside Expanded so it never overflows on compact heights/200% zoom)
                if (_messages.isEmpty && !_isLoading && !_isLoadingHistory && !_isLoadingContext)
                  Expanded(child: SingleChildScrollView(child: _buildSuggestions()))
                else
                  Expanded(child: _buildMessageList()),

                // Input bar
                _buildInputBar(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────
  Widget _buildHeader() {
    final dragHandle = Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: widget.onDragUpdate,
        onPanEnd: (_) => widget.onDragEnd?.call(),
        child: Row(
          children: [
            if (widget.isPopout)
              Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.drag_indicator_rounded, color: _teal, size: 18),
              ),
            // Morgan owl avatar
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [Color(0xFFD4A843), Color(0xFF8B6914)],
                ),
                border: Border.all(color: _teal.withAlpha(100), width: 1.5),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/morgan_avatar.png',
                  fit: BoxFit.cover,
                  errorBuilder: (ctx, err, stack) => const Icon(
                      Icons.smart_toy_rounded,
                      color: Color(0xFF2DD4BF),
                      size: 20),
                ),
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.isPopout ? 'Ask Morgan' : 'AI Deepdive',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary),
                  ),
                  Text(
                    _isLoadingContext
                        ? 'Loading your collection…'
                        : _ctx == null || _ctx!.isEmpty
                            ? 'Your personal numismatic guide'
                            : '${_ctx!.totalCoins} coins · \$${_ctx!.portfolioValue.toStringAsFixed(2)}',
                    style: TextStyle(color: _sub, fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
      decoration: BoxDecoration(
        color: _surf,
        border: Border(bottom: BorderSide(color: _gold.withAlpha(50))),
      ),
      child: Row(
        children: [
          dragHandle,
          if (!widget.isMinimized)
            TextButton.icon(
              key: const Key('morgan_header_plans_btn'),
              onPressed: () {
                if (widget.onOpenPricing != null) {
                  widget.onOpenPricing!();
                } else {
                  PublicInfoShell.openPricing(context, returnRoute: 'AI Deepdive');
                }
              },
              icon: const Icon(Icons.workspace_premium_outlined, size: 16),
              label: const Text(
                'Plans',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              style: TextButton.styleFrom(
                foregroundColor: _teal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                minimumSize: const Size(0, 36),
              ),
            ),
          // Settings
          if (!widget.isMinimized)
            IconButton(
              icon: Icon(Icons.tune_rounded, color: _sub, size: 20),
              tooltip: 'Morgan settings',
              onPressed: () async {
                final changed = await showMorganSettings(context);
                if (changed && mounted) {
                  final name = await MorganPrefs.getDisplayName();
                  final ctx  = await MorganChatContextService.load(forceRefresh: true);
                  setState(() {
                    _displayName = name;
                    _ctx = ctx;
                  });
                }
              },
            ),
          // Refresh context
          if (!widget.isMinimized)
            IconButton(
              icon: Icon(Icons.refresh_rounded, color: _sub, size: 20),
              tooltip: 'Refresh collection data',
              onPressed: () async {
                MorganChatContextService.invalidate();
                final ctx = await MorganChatContextService.load(forceRefresh: true);
                if (mounted) setState(() => _ctx = ctx);
              },
            ),
          // New chat
          if (!widget.isMinimized)
            IconButton(
              icon: Icon(Icons.add_comment_outlined, color: _sub, size: 20),
              tooltip: 'New chat',
              onPressed: _isLoading ? null : _onNewChat,
            ),
          // Co-Pilot Privacy & Voice Controls
          if (!widget.isMinimized)
            Semantics(
              identifier: 'morgan_privacy_settings_btn',
              button: true,
              label: 'Morgan Privacy and Voice Controls',
              child: IconButton(
                icon: Icon(Icons.shield_outlined, color: _sub, size: 20),
                tooltip: 'Co-Pilot Privacy & Voice',
                onPressed: () => showMorganCopilotPrivacySettingsDialog(context),
              ),
            ),
          // 1-Tap Side-Dock / Float Toggle
          if (widget.isPopout && widget.onToggleDock != null)
            Semantics(
              identifier: 'morgan_dock_toggle',
              button: true,
              label: widget.isDocked
                  ? 'Undock Morgan into floating window'
                  : 'Dock Morgan to right side',
              child: IconButton(
                icon: Icon(
                  widget.isDocked
                      ? Icons.open_in_new_rounded
                      : Icons.dock_rounded,
                  color: _sub,
                  size: 20,
                ),
                tooltip: widget.isDocked ? 'Float window' : 'Dock to right side',
                onPressed: widget.onToggleDock,
              ),
            ),
          if (widget.isPopout && widget.onMinimize != null)
            IconButton(
              icon: Icon(
                widget.isMinimized ? Icons.open_in_full_rounded : Icons.remove_rounded,
                color: _sub,
                size: 20,
              ),
              tooltip: widget.isMinimized ? 'Restore chat' : 'Minimize chat',
              onPressed: widget.onMinimize,
            ),
          if (widget.isPopout && widget.onClose != null)
            IconButton(
              icon: Icon(Icons.close_rounded, color: _sub, size: 20),
              tooltip: 'Close chat',
              onPressed: widget.onClose,
            ),
        ],
      ),
    );
  }

  // ── Suggestion pills ──────────────────────────────────────────────────────
  Widget _buildSuggestions() {
    return Container(
      color: _bg,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _ctx != null && !_ctx!.isEmpty
                ? 'Hey $_displayName — Morgan here. Pull up a chair and ask:'
                : 'Morgan here — pull up a chair and ask:',
            style: TextStyle(
                color: _sub, fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _suggestions.map(_pill).toList(),
          ),
        ],
      ),
    );
  }

  // ── Message list ──────────────────────────────────────────────────────────
  Widget _buildMessageList() {
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      itemCount: _messages.length + (_isLoading ? 1 : 0),
      itemBuilder: (ctx, i) {
        // Typing indicator
        if (_isLoading && i == _messages.length) {
          return _typingIndicator();
        }
        final msg    = _messages[i];
        final isUser = msg['role'] == 'user';
        return _messageBubble(msg: msg, isUser: isUser);
      },
    );
  }

  Future<void> _addCatalogCardToCollection(Map<String, dynamic> card) async {
    final nacCode = card['nac_code']?.toString() ?? '';
    if (nacCode.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please sign in to add items to your collection (Free tier includes up to 10 items).'),
        ),
      );
      return;
    }
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/v1/collection/catalog-add'),
        body: jsonEncode({
          'nac_code': nacCode,
          'idempotency_key': 'morgan_${nacCode}_${DateTime.now().millisecondsSinceEpoch}',
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200 || resp.statusCode == 201) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added "${card['name'] ?? nacCode}" to your collection!')),
        );
      } else if (resp.statusCode == 403) {
        String limitMsg =
            'You have reached your current plan\'s vault limit. Upgrade to add more items.';
        try {
          final dec = jsonDecode(resp.body);
          if (dec is Map && dec['detail'] is Map && dec['detail']['message'] is String) {
            limitMsg = dec['detail']['message'] as String;
          }
        } catch (_) {}
        UpgradePromptDialog.show(
          context,
          title: 'Vault Limit Reached',
          message: limitMsg,
          onSeePlans: () {
            if (widget.onOpenPricing != null) {
              widget.onOpenPricing!();
            } else {
              PublicInfoShell.openPricing(context, returnRoute: 'AI Deepdive');
            }
          },
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatChatErrorResponse(resp.statusCode, resp.body))),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not reach server to add item. Please try again.')),
      );
    }
  }

  Future<void> _submitMissingCatalogRequest(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please sign in to report a missing catalog item.'),
        ),
      );
      return;
    }
    try {
      final resp = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/v1/collection/catalog-missing-request'),
        body: jsonEncode({'query': trimmed}),
      );
      if (!mounted) return;
      if (resp.statusCode == 200 || resp.statusCode == 201) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Logged for Catalog review — never auto-published until verified.'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatChatErrorResponse(resp.statusCode, resp.body))),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not submit missing-item report. Please try again.'),
        ),
      );
    }
  }

  Widget _buildCatalogCitationCard(Map<String, dynamic> card) {
    final nacCode = card['nac_code']?.toString() ?? '';
    final name = card['name']?.toString() ?? nacCode;
    final year = card['year']?.toString() ?? '';
    final denom = card['denomination']?.toString() ?? '';
    final series = card['series']?.toString() ?? '';
    final mintage =
        (card['mintage_display'] ?? card['mintage_label'])?.toString() ?? '';
    final thumbUrl =
        (card['image_url'] ?? card['thumb_url'])?.toString() ?? '';

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF0F172A)
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _gold.withAlpha(140), width: 1.25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (thumbUrl.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    thumbUrl,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox(
                      width: 48,
                      height: 48,
                      child: Icon(Icons.auto_stories_outlined, size: 22),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: _textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    if (year.isNotEmpty || denom.isNotEmpty || series.isNotEmpty)
                      Text(
                        [if (year.isNotEmpty) year, if (denom.isNotEmpty) denom, if (series.isNotEmpty) series].join(' • '),
                        style: TextStyle(color: _sub, fontSize: 12),
                      ),
                    if (mintage.isNotEmpty)
                      Text(
                        'Mintage: $mintage',
                        style: TextStyle(color: _sub, fontSize: 11),
                      ),
                    if (nacCode.isNotEmpty)
                      Text(
                        nacCode,
                        style: TextStyle(color: _sub.withAlpha(180), fontSize: 10, fontFamily: 'monospace'),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (widget.onOpenCatalogNac != null && nacCode.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => widget.onOpenCatalogNac!(nacCode),
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: const Text('View in Catalog', style: TextStyle(fontSize: 12)),
                ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _teal,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: () => _addCatalogCardToCollection(card),
                icon: const Icon(Icons.add_circle_outline, size: 14),
                label: const Text('Add to Collection', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final coin = CoinModel(
                    id: 'morgan_cat_${DateTime.now().millisecondsSinceEpoch}',
                    year: year,
                    denomination: denom,
                    themeSubject: name,
                    programSeries: series.isNotEmpty ? series : name,
                    personalNotes: nacCode.isNotEmpty ? 'Catalog NAC1: $nacCode' : '',
                  );
                  await WishlistService.addToWishlist(coin);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Added "$name" to your Wishlist!')),
                  );
                },
                icon: const Icon(Icons.favorite_border, size: 14),
                label: const Text('Add to Wishlist', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFormattedMessageText(String content, TextStyle baseStyle) {
    return Text.rich(
      TextSpan(children: parseInlineMarkdownSpans(content, baseStyle)),
    );
  }

  Widget _buildConfirmationCard(Map<String, dynamic> payload) {
    final year = payload['year'] ?? '';
    final denom = payload['denomination'] ?? '';
    final mint = payload['mint_mark'] ?? '';
    final storage = payload['storage_location'] ?? 'Binder';
    final condition = payload['condition'] ?? 'Ungraded';
    final coinId = payload['coin_id'] ?? '';
    final isDupe = payload['is_duplicate'] == true;
    final promptExtra = payload['prompt_extra_details'] == true;

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withAlpha(120), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: _teal, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Added to Binder: ${formatCoinDisplayTitle(year: year, mintMark: mint, denomination: denom)}',
                  style: TextStyle(
                      color: _textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              if (isDupe)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                      color: Colors.amber.withAlpha(50),
                      borderRadius: BorderRadius.circular(4)),
                  child: const Text('Duplicate',
                      style: TextStyle(
                          color: Colors.amber, fontSize: 10, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
          SizedBox(height: 6),
          Text('Storage: $storage  •  Condition: $condition',
              style: TextStyle(color: _sub, fontSize: 11)),
          SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: () => _send('INTERNAL_UNDO:$coinId'),
                icon: const Icon(Icons.undo, size: 14, color: Colors.redAccent),
                label: const Text('Undo',
                    style: TextStyle(color: Colors.redAccent, fontSize: 12)),
              ),
              Row(
                children: [
                  if (promptExtra) ...[
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _teal,
                        side: BorderSide(color: _teal),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        textStyle: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () {
                        final targetId = coinId.isNotEmpty ? " for coin_id:$coinId" : "";
                        _send("I'd like to add details now$targetId");
                      },
                      child: const Text('Add Details Now'),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle:
                          const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      if (widget.onNavigateToCollection != null) {
                        widget.onNavigateToCollection!();
                      } else if (Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.collections_bookmark, size: 14),
                    label: const Text('View Binder'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _messageBubble({required Map<String, dynamic> msg, required bool isUser}) {
    final content = msg['content']?.toString() ?? '';
    final Uint8List? photoBytes = msg['photo_bytes'] as Uint8List?;
    
    Map<String, dynamic>? payload;
    if (msg['action_payload'] != null) {
      try {
        if (msg['action_payload'] is String) {
          payload = jsonDecode(msg['action_payload']) as Map<String, dynamic>;
        } else {
          payload = msg['action_payload'] as Map<String, dynamic>;
        }
      } catch (_) {}
    }

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 6, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.80),
        decoration: BoxDecoration(
          color: isUser ? _userBubble : _aiBubble,
          borderRadius: BorderRadius.only(
            topLeft:     const Radius.circular(16),
            topRight:    const Radius.circular(16),
            bottomLeft:  Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4  : 16),
          ),
          border: isUser
              ? Border.all(color: _teal.withAlpha(60), width: 1)
              : Border.all(color: _textPrimary.withAlpha(15), width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isUser)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 16, height: 16,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [Color(0xFFD4A843), Color(0xFF8B6914)],
                            ),
                          ),
                          child: const Icon(Icons.smart_toy_rounded,
                              color: Colors.white, size: 9),
                        ),
                        const SizedBox(width: 5),
                        const Text('Morgan',
                            style: TextStyle(
                                color: _gold,
                                fontSize: 11,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                    InkWell(
                      onTap: () {
                        if (!TtsVoiceService.isSupported) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Voice playback is not available on mobile yet.'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                          return;
                        }
                        TtsVoiceService.toggleSpeak(content, onStateChange: () {
                          if (mounted) setState(() {});
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              TtsVoiceService.isPlaying && TtsVoiceService.currentlySpeakingText == content
                                  ? Icons.stop_circle_outlined
                                  : Icons.volume_up_outlined,
                              color: _teal,
                              size: 15,
                            ),
                            SizedBox(width: 3),
                            Text(
                              TtsVoiceService.isPlaying && TtsVoiceService.currentlySpeakingText == content
                                  ? 'Stop'
                                  : 'Listen',
                              style: TextStyle(
                                  color: _teal, fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (photoBytes != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    photoBytes,
                    width: 200,
                    height: 200,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            _buildFormattedMessageText(
              content,
              TextStyle(
                fontSize: 18,
                color: _textPrimary,
                height: 1.5,
              ),
            ),
            if (!isUser && msg['valuations'] is List && (msg['valuations'] as List).isNotEmpty)
              ...((msg['valuations'] as List)
                  .whereType<Map>()
                  .map((v) => _buildValueAnswerCard(Map<String, dynamic>.from(v)))),
            if (!isUser && msg['is_signed_out_preview'] == true && !(msg['valuations'] is List && (msg['valuations'] as List).isNotEmpty)) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: ElevatedButton.icon(
                    key: const Key('signed_out_sign_in_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => Navigator.of(context).pushNamed('/login'),
                    icon: const Icon(Icons.login),
                    label: const Text('Sign in free'),
                  ),
                ),
              ),
            ],
            if (payload != null && payload['action'] == 'add_coin')
              _buildConfirmationCard(payload),
            if (payload != null && payload['action'] == 'group_photo_proposal')
              _buildGroupProposalCard(payload),
            if (payload != null && payload['action'] == 'group_photo_success')
              _buildGroupSuccessCard(payload),
            if (!isUser && msg['catalog_cards'] is List && (msg['catalog_cards'] as List).isNotEmpty)
              ...((msg['catalog_cards'] as List)
                  .whereType<Map>()
                  .map((c) => _buildCatalogCitationCard(Map<String, dynamic>.from(c)))),
            if (!isUser &&
                msg['missing_item_report_prompt'] != null &&
                msg['missing_item_report_prompt'] != false)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ActionChip(
                  avatar: Icon(Icons.flag_outlined, size: 16, color: _gold),
                  label: const Text('Report Missing Item'),
                  onPressed: () {
                    final rawPrompt = msg['missing_item_report_prompt'];
                    final q = rawPrompt is Map
                        ? (rawPrompt['query']?.toString().trim() ?? '')
                        : '';
                    final fallback = content.trim();
                    _submitMissingCatalogRequest(
                      q.isNotEmpty
                          ? q
                          : (fallback.length > 200
                              ? fallback.substring(0, 200)
                              : (fallback.isNotEmpty
                                  ? fallback
                                  : 'Missing catalog item')),
                    );
                  },
                ),
              ),
            if (!isUser && msg['show_pricing_cta'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ElevatedButton.icon(
                  key: const Key('morgan_inline_plans_btn'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E3A8A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () {
                    if (widget.onOpenPricing != null) {
                      widget.onOpenPricing!();
                    } else {
                      PublicInfoShell.openPricing(context, returnRoute: 'AI Deepdive');
                    }
                  },
                  icon: const Icon(Icons.workspace_premium_outlined, size: 16),
                  label: const Text(
                    'See Plans & Pricing',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            if (!isUser) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: OutlinedButton.icon(
                  key: const Key('chat_add_wishlist_button'),
                  onPressed: () => _showAddCoinFromChatDialog(context, suggestedText: content),
                  icon: const Icon(Icons.favorite_border, color: Color(0xFF1D4F91)),
                  label: const Text(
                    'Add a Coin to My Wish List',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF1D4F91), width: 1.5),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showAddCoinFromChatDialog(BuildContext context, {String suggestedText = ''}) async {
    final yearMatch = RegExp(r'\b(1[789]\d{2}|20[0-2]\d)\b').firstMatch(suggestedText);
    final nameCtrl = TextEditingController();
    final yearCtrl = TextEditingController(text: yearMatch?.group(1) ?? '');
    final notesCtrl = TextEditingController();
    String selectedMint = '';
    const mintChoices = ['Any', 'P', 'D', 'S', 'W', 'CC', 'O'];

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text(
            'Add a Coin to My Wish List',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Coin Name (e.g. Morgan Silver Dollar)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: yearCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Year (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Mint Mark:', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: mintChoices.map((label) {
                    final value = label == 'Any' ? '' : label;
                    final isSelected = selectedMint == value;
                    return ChoiceChip(
                      label: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      selected: isSelected,
                      onSelected: (_) => setDialogState(() => selectedMint = value),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel', style: TextStyle(fontSize: 18)),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: ElevatedButton.icon(
                onPressed: () async {
                  final coinName = nameCtrl.text.trim();
                  if (coinName.isEmpty) return;
                  final coin = CoinModel(
                    id: 'chat_wish_${DateTime.now().millisecondsSinceEpoch}',
                    year: yearCtrl.text.trim(),
                    mintMark: selectedMint,
                    themeSubject: coinName,
                    programSeries: coinName,
                    personalNotes: notesCtrl.text.trim(),
                  );
                  await WishlistService.addToWishlist(coin);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text('Added "$coinName" to your Wish List!')),
                    );
                  }
                },
                icon: const Icon(Icons.favorite),
                label: const Text('Save to Wish List', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupSuccessCard(Map<String, dynamic> payload) {
    final coinIds = List<String>.from(payload['coin_ids'] ?? []);
    final isSet = payload['is_set'] == true;
    final setId = payload['set_id'];
    final photoUrl = payload['photo_url'];

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withAlpha(120), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: _teal, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSet ? 'Saved as Set (${coinIds.length} coins)' : 'Saved ${coinIds.length} coins separately',
                  style: TextStyle(
                      color: _textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
            ],
          ),
          SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: _isUndoingGroup ? null : () => _undoGroupPhoto(coinIds, isSet ? setId : null, photoUrl),
                icon: const Icon(Icons.undo, size: 14, color: Colors.redAccent),
                label: Text(_isUndoingGroup ? 'Undoing...' : 'Undo All',
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _teal,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  textStyle:
                      const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
                onPressed: () {
                  if (widget.onNavigateToCollection != null) {
                    widget.onNavigateToCollection!();
                  } else if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
                icon: const Icon(Icons.collections_bookmark, size: 14),
                label: const Text('View Binder'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _undoGroupPhoto(List<String> coinIds, String? setId, String? photoUrl) async {
    if (_isUndoingGroup) return;

    final count = coinIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surf,
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
            const SizedBox(width: 8),
            Text('Undo Group Add', style: TextStyle(color: _textPrimary, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Remove these $count coins and the uploaded photo? This action cannot be undone.',
          style: TextStyle(color: _textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: _sub)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove All'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() {
      _isUndoingGroup = true;
      _messages.add({
        'role': 'assistant',
        'content': 'Undoing...',
        'is_loading': true,
      });
    });
    _scrollToBottom();

    try {
      // 1. Ungroup Set (with preservePhotosOnChildren: false to clean up GCS)
      if (setId != null) {
        try {
          await SetGroupingService.ungroupSet(
            parentSetDocId: setId, 
            deleteOwnerPhotos: true,
            preservePhotosOnChildren: false,
          );
        } catch (e) {
          debugPrint('Ungroup set failed or already deleted: $e');
        }
      }

      // 2. Delete individual coin docs
      final userEmail = AuthService.userEmail;
      for (final cid in coinIds) {
        try {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(userEmail)
              .collection('coins')
              .doc(cid)
              .delete();
        } catch (e) {
          debugPrint('Failed to delete child coin $cid: $e');
        }
      }

      // 3. Delete the GCS group photo
      if (photoUrl != null && photoUrl.toString().isNotEmpty) {
        try {
          if (photoUrl.startsWith('gs://') || photoUrl.startsWith('http')) {
            await FirebaseStorage.instance.refFromURL(photoUrl).delete();
          } else {
            // It's a storage path like 'users/email/group_photos/uuid.jpg'
            await FirebaseStorage.instance.ref(photoUrl).delete();
          }
        } on FirebaseException catch (e) {
          if (e.code == 'object-not-found') {
            debugPrint('Group photo already deleted or not found (treated as success).');
          } else {
            debugPrint('FirebaseException deleting group photo: $e');
          }
        } catch (e) {
          debugPrint('Error deleting group photo: $e');
        }
      }

      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m['is_loading'] == true);
        _messages.add({
          'role': 'assistant',
          'content': 'Undo complete. Removed ${coinIds.length} coins and the set.',
        });
      });
      _scrollToBottom();
    } finally {
      if (mounted) {
        setState(() {
          _isUndoingGroup = false;
        });
      }
    }
  }

  String _formatUsdAmount(num? value) {
    if (value == null) return '--';
    return '\$${value.toStringAsFixed(2)}';
  }

  Widget _buildValueAnswerCard(Map<String, dynamic> val) {
    final String status = (val['status'] ?? 'valued').toString();
    final String coinLabel = (val['coin_label'] ?? 'Coin Valuation').toString();
    final Map<String, dynamic>? slab = val['slab_details'] is Map
        ? Map<String, dynamic>.from(val['slab_details'] as Map)
        : null;
    final Map<String, dynamic>? cv = val['collector_value'] is Map
        ? Map<String, dynamic>.from(val['collector_value'] as Map)
        : null;
    final Map<String, dynamic>? mv = val['melt_value'] is Map
        ? Map<String, dynamic>.from(val['melt_value'] as Map)
        : null;
    final bool isUnconfirmed = val['unconfirmed'] == true;
    final String? priceNote = val['price_service_note']?.toString();
    final String? spotNote = val['spot_unavailable_note']?.toString();
    final String? followUp = val['follow_up_question']?.toString();
    final String? fallbackNote = val['model_fallback_disclosure']?.toString();
    final bool isSignedOutPreview = val['is_signed_out_preview'] == true;
    final int? remPreviews = (val['remaining_anonymous_previews'] as num?)?.toInt();
    final List<String> condOptions = (val['condition_options'] is List)
        ? (val['condition_options'] as List).map((e) => e.toString()).toList(growable: false)
        : const <String>[];

    final String svc = slab?['grading_service']?.toString().trim() ?? '';
    final String grd = slab?['grade']?.toString().trim() ?? '';
    final String desig = slab?['designation']?.toString().trim() ?? '';
    final String slabBadge = [svc, grd].where((s) => s.isNotEmpty).join(' ');

    Widget buildCollectorBlock() {
      if (status == 'needs_condition') {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'WHAT CONDITION IS THIS COIN IN?',
              style: TextStyle(
                color: _teal,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              followUp?.isNotEmpty == true
                  ? followUp!
                  : 'Tell me its condition so I can give you an accurate collector value range.',
              style: TextStyle(color: _textPrimary, fontSize: 18, height: 1.4),
            ),
            if (condOptions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: condOptions.map((opt) {
                  return ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: _teal, width: 1.5),
                        foregroundColor: _textPrimary,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () => _send(opt),
                      child: Text(opt),
                    ),
                  );
                }).toList(growable: false),
              ),
            ],
          ],
        );
      }

      if (cv != null) {
        final double low = (cv['low_usd'] as num?)?.toDouble() ?? 0.0;
        final double high = (cv['high_usd'] as num?)?.toDouble() ?? low;
        final String rangeText = (high - low).abs() < 0.005
            ? _formatUsdAmount(low)
            : '${_formatUsdAmount(low)} – ${_formatUsdAmount(high)}';
        final String assumedGrade = (cv['assumed_grade'] ?? '').toString();
        final String sourceLabel = (cv['source_label'] ?? 'Numista Market Price Guide (Retail)').toString();
        final String asOfRaw = (cv['as_of_utc'] ?? '').toString();
        final String asOf = asOfRaw.length >= 10 ? asOfRaw.substring(0, 10) : (asOfRaw.isNotEmpty ? asOfRaw : 'today');
        final String? rangeDisclosure = cv['range_disclosure']?.toString();
        final String? desigNote = cv['designation_note']?.toString();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSignedOutPreview ? 'ROUGH COLLECTOR VALUE RANGE' : 'ESTIMATED COLLECTOR VALUE',
              style: TextStyle(color: _sub, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 0.4),
            ),
            const SizedBox(height: 4),
            Text(
              rangeText,
              style: TextStyle(color: _textPrimary, fontSize: 24, fontWeight: FontWeight.bold),
            ),
            if (rangeDisclosure != null && rangeDisclosure.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                rangeDisclosure,
                style: TextStyle(color: _teal, fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 6),
            Text('Grade used: $assumedGrade', style: TextStyle(color: _textPrimary, fontSize: 18)),
            Text('Source: $sourceLabel', style: TextStyle(color: _sub, fontSize: 18)),
            Text('As of: $asOf', style: TextStyle(color: _sub, fontSize: 18)),
            if (desigNote != null && desigNote.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(desigNote, style: TextStyle(color: _sub, fontSize: 18, fontStyle: FontStyle.italic)),
            ],
          ],
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'COLLECTOR VALUE: UNCONFIRMED',
            style: TextStyle(color: _gold, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            priceNote?.isNotEmpty == true
                ? priceNote!
                : 'I could not confirm a collector guide price right now.',
            style: TextStyle(color: _textPrimary, fontSize: 18, height: 1.4),
          ),
        ],
      );
    }

    Widget? buildMeltBlock() {
      if (mv == null && (spotNote == null || spotNote.isEmpty)) return null;
      if (mv == null) {
        return Text(
          spotNote!,
          style: TextStyle(color: _sub, fontSize: 18),
        );
      }
      final String metal = (mv['metal'] ?? 'Silver').toString();
      final double amt = (mv['amount_usd'] as num?)?.toDouble() ?? 0.0;
      final double oz = (mv['troy_oz'] as num?)?.toDouble() ?? 0.0;
      final double spot = (mv['spot_price_usd'] as num?)?.toDouble() ?? 0.0;
      final String src = (mv['source_label'] ?? 'Live $metal Melt Value').toString();

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${metal.toUpperCase()} MELT FLOOR (${oz.toStringAsFixed(4)} oz)',
            style: TextStyle(color: _sub, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 0.4),
          ),
          const SizedBox(height: 4),
          Text(
            _formatUsdAmount(amt),
            style: TextStyle(color: _teal, fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            '$src • Spot ${_formatUsdAmount(spot)}/oz',
            style: TextStyle(color: _sub, fontSize: 18),
          ),
        ],
      );
    }

    final meltWidget = buildMeltBlock();

    return Container(
      key: const Key('morgan_value_answer_card'),
      margin: const EdgeInsets.only(top: 12, bottom: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: (isUnconfirmed ? _gold : _teal).withAlpha(140), width: 1.5),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool useWide = constraints.maxWidth >= 640 && meltWidget != null && status != 'needs_condition';
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                coinLabel,
                style: TextStyle(color: _textPrimary, fontSize: 22, fontWeight: FontWeight.bold),
              ),
              if (slabBadge.isNotEmpty || desig.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (slabBadge.isNotEmpty)
                      Chip(
                        backgroundColor: _teal.withAlpha(30),
                        label: Text(
                          slabBadge,
                          style: TextStyle(color: _textPrimary, fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                    if (desig.isNotEmpty)
                      Chip(
                        backgroundColor: _gold.withAlpha(30),
                        label: Text(
                          desig,
                          style: TextStyle(color: _textPrimary, fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
                Text(
                  'Read from your slab label',
                  style: TextStyle(color: _sub, fontSize: 18),
                ),
              ],
              const Divider(height: 24),
              if (useWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: buildCollectorBlock()),
                    const SizedBox(width: 20),
                    Expanded(flex: 2, child: meltWidget),
                  ],
                )
              else ...[
                buildCollectorBlock(),
                if (meltWidget != null) ...[
                  const Divider(height: 24),
                  meltWidget,
                ],
              ],
              if (status != 'needs_condition' && followUp != null && followUp.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Next step: $followUp',
                  style: TextStyle(color: _textPrimary, fontSize: 18, fontWeight: FontWeight.w500),
                ),
              ],
              if (fallbackNote != null && fallbackNote.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  fallbackNote,
                  style: TextStyle(color: _sub, fontSize: 18, fontStyle: FontStyle.italic),
                ),
              ],
              if (isSignedOutPreview) ...[
                const Divider(height: 24),
                if (remPreviews != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Free preview ($remPreviews of 3 left today)',
                      style: TextStyle(color: _sub, fontSize: 18),
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: ElevatedButton.icon(
                      key: const Key('value_card_sign_in_free_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      onPressed: () => Navigator.of(context).pushNamed('/login'),
                      icon: const Icon(Icons.login),
                      label: const Text('Sign in free'),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildGroupProposalCard(Map<String, dynamic> payload) {
    final coins = payload['coins'] as List? ?? [];
    if (coins.isEmpty) return const SizedBox.shrink();

    final groupName = payload['suggested_group_name'] ?? 'Coin Set';
    final grouped = payload['appears_grouped'] == true;

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withAlpha(120), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.collections, color: _teal, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  coins.length == 1 ? 'Save to your collection' : 'Identified ${coins.length} coins',
                  style: TextStyle(
                      color: _textPrimary, fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...coins.map((c) {
            final yr = (c['year'] ?? '').toString().trim();
            final mm = (c['mint_mark'] ?? '').toString().trim();
            final denom = (c['denomination'] ?? '').toString().trim();
            final series = (c['program_series'] ?? '').toString().trim();
            final theme = (c['theme_subject'] ?? '').toString().trim();
            final strike = (c['strike_type'] ?? '').toString().trim();
            final privy = (c['privy_mark'] ?? '').toString().trim();
            final design = [series, theme].where((s) => s.isNotEmpty).join(' — ');
            final extras = [
              if (strike.isNotEmpty && strike.toLowerCase() != 'business strike') strike,
              if (privy.isNotEmpty) 'Privy: $privy',
            ].join(', ');
            final title = formatCoinDisplayTitle(
              year: yr,
              mintMark: mm,
              denomination: denom,
              series: series,
            );
            final label = '• $title'
                '${design.isNotEmpty ? ' ($design)' : ''}'
                '${extras.isNotEmpty ? ' [$extras]' : ''}';
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(label, style: TextStyle(color: _sub, fontSize: 18)),
            );
          }),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (grouped && coins.length > 1)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => _showGroupInfoForm(payload, true, groupName),
                    child: Text('Save as "$groupName"'),
                  ),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: ElevatedButton(
                  key: const Key('group_proposal_save_btn'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (grouped && coins.length > 1) ? _surf : _teal,
                    foregroundColor: (grouped && coins.length > 1) ? _teal : Colors.black,
                    side: (grouped && coins.length > 1) ? BorderSide(color: _teal) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  onPressed: () => _showGroupInfoForm(payload, false, null),
                  child: Text(coins.length == 1 ? 'Add to My Collection' : 'Save separately'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showGroupInfoForm(Map<String, dynamic> payload, bool saveAsSet, String? defaultSetName) {
    String price = '';
    String date = '';
    String wherePurchased = '';
    String storage = '';
    bool enterPerCoin = false;

    final List coins = payload['coins'] ?? [];
    final bool anyMissingMintMark = coins.any((c) => c['mint_mark_visible'] == false);
    final visibleMintMarkCoin = coins.cast<Map<String,dynamic>>().firstWhere(
      (c) => c['mint_mark_visible'] == true && (c['mint_mark'] ?? '').toString().isNotEmpty, 
      orElse: () => <String, dynamic>{}
    );
    final String visibleMm = visibleMintMarkCoin.isNotEmpty ? (visibleMintMarkCoin['mint_mark']?.toString() ?? '') : '';
    final String visibleDenom = visibleMintMarkCoin.isNotEmpty ? (visibleMintMarkCoin['denomination']?.toString() ?? 'coin') : '';
    
    String mintMarkQuestion = "Your photo shows the fronts.";
    if (visibleMm.isNotEmpty) {
      String mmName = visibleMm == 'D' ? ' (Denver)' : (visibleMm == 'S' ? ' (San Francisco)' : (visibleMm == 'P' ? ' (Philadelphia)' : (visibleMm == 'W' ? ' (West Point)' : '')));
      mintMarkQuestion += " The $visibleDenom shows a $visibleMm. Are all ${coins.length} coins $visibleMm$mmName?";
    } else {
      mintMarkQuestion += " We couldn't see the mint marks. Are they all the same?";
    }

    List<String> mmOptions = [];
    if (visibleMm.isNotEmpty) mmOptions.add('All $visibleMm');
    mmOptions.add('Let me set each');
    mmOptions.add('Not sure / Skip');
    String bulkMintMarkOption = 'Not sure / Skip';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: _surf,
              title: const Text('Collection Details'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (anyMissingMintMark) ...[
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(mintMarkQuestion, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            DropdownButton<String>(
                              value: bulkMintMarkOption,
                              isExpanded: true,
                              items: mmOptions.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setDialogState(() => bulkMintMarkOption = val);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            decoration: const InputDecoration(labelText: 'Total Price Paid (\$)'),
                            keyboardType: TextInputType.number,
                            onChanged: (val) => price = val,
                          ),
                        ),
                        if (saveAsSet) ...[
                          const SizedBox(width: 8),
                          Column(
                            children: [
                              const Text('Per coin?', style: TextStyle(fontSize: 10)),
                              Switch(
                                value: enterPerCoin,
                                onChanged: (val) => setDialogState(() => enterPerCoin = val),
                                activeThumbColor: _teal,
                              ),
                            ],
                          )
                        ],
                      ],
                    ),
                    TextField(
                      decoration: const InputDecoration(labelText: 'Purchase Date (YYYY-MM-DD)'),
                      onChanged: (val) => date = val,
                    ),
                    TextField(
                      decoration: const InputDecoration(labelText: 'Where Purchased (Optional)'),
                      onChanged: (val) => wherePurchased = val,
                    ),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Storage Location',
                        hintText: 'Where will your family find these?',
                      ),
                      onChanged: (val) => storage = val,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _commitGroupPhoto(payload, saveAsSet, defaultSetName, {}, skip: true);
                  },
                  child: const Text('Skip All'),
                ),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    if (bulkMintMarkOption.startsWith('All ') && visibleMm.isNotEmpty) {
                      for (var c in payload['coins']) {
                        c['mint_mark'] = visibleMm;
                      }
                    }
                    final formDetails = {
                      'price': price,
                      'date': date,
                      'where_purchased': wherePurchased,
                      'storage': storage,
                      'per_coin_price': enterPerCoin,
                    };
                    // M7: Show cost split confirm before saving
                    if (price.isNotEmpty && !enterPerCoin) {
                      _showCostSplitConfirm(payload, saveAsSet, defaultSetName, formDetails);
                    } else {
                      _commitGroupPhoto(payload, saveAsSet, defaultSetName, formDetails, skip: false);
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }
  /// M7: Pre-save cost split confirm + edit dialog
  Future<void> _showCostSplitConfirm(
    Map<String, dynamic> payload,
    bool saveAsSet,
    String? setName,
    Map<String, dynamic> formDetails,
  ) async {
    final price = formDetails['price']?.toString() ?? '';
    if (price.isEmpty) {
      _commitGroupPhoto(payload, saveAsSet, setName, formDetails, skip: false);
      return;
    }

    // Show loading
    setState(() {
      _messages.add({
        'role': 'assistant',
        'content': '📊 Looking up market values for cost split...',
        'is_loading': true,
      });
    });
    _scrollToBottom();

    try {
      final previewResponse = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/preview_cost_split'),
        body: jsonEncode({
          'coins': (payload['coins'] as List).map((c) => {
            'year': c['year']?.toString() ?? '',
            'denomination': c['denomination']?.toString() ?? '',
            'mint_mark': c['mint_mark']?.toString() ?? '',
            'program_series': c['program_series']?.toString() ?? '',
            'variety': c['variety']?.toString() ?? '',
          }).toList(),
          'cost_total': price,
        }),
      );

      if (!mounted) return;
      setState(() => _messages.removeWhere((m) => m['is_loading'] == true));

      if (previewResponse.statusCode != 200) {
        // Preview failed, commit without preview
        _commitGroupPhoto(payload, saveAsSet, setName, formDetails, skip: false);
        return;
      }

      final previewData = jsonDecode(previewResponse.body);
      final splitDetails = List<Map<String, dynamic>>.from(
        (previewData['split_details'] as List?)?.map((e) => Map<String, dynamic>.from(e as Map)) ?? [],
      );
      final splitMethod = previewData['split_method']?.toString() ?? 'even_split';
      final totalCents = previewData['total_cents'] as int? ?? 0;

      if (splitDetails.isEmpty) {
        _commitGroupPhoto(payload, saveAsSet, setName, formDetails, skip: false);
        return;
      }

      // Show confirm + edit dialog
      final controllers = splitDetails.map((d) {
        final costStr = (d['cost'] as String? ?? '\$0.00').replaceAll('\$', '');
        return TextEditingController(text: costStr);
      }).toList();

      if (!mounted) return;
      final result = await showDialog<List<String>?>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          String? errorText;
          return StatefulBuilder(
            builder: (ctx2, setDialogState) {
              return AlertDialog(
                title: Text(splitMethod == 'greysheet_value_weighted'
                    ? '📊 Cost Split by Market Value'
                    : '⚠️ Even Cost Split'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        splitMethod == 'greysheet_value_weighted'
                            ? 'Based on market value. Edit any amount — total must equal $price.'
                            : 'Market values unavailable. Split evenly. Edit if needed — total must equal $price.',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 12),
                      ...List.generate(splitDetails.length, (i) {
                        final d = splitDetails[i];
                        final denom = d['denomination'] ?? '';
                        final pct = d['share_pct'] ?? 0.0;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(denom, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    Text('${pct.toStringAsFixed(1)}% share',
                                        style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 80,
                                child: TextField(
                                  controller: controllers[i],
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    prefixText: '\$ ',
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                    border: OutlineInputBorder(),
                                  ),
                                  style: const TextStyle(fontSize: 13),
                                  onChanged: (_) => setDialogState(() => errorText = null),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      if (errorText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                        ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, null),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      // Validate sum
                      int editedTotal = 0;
                      for (final c in controllers) {
                        final val = double.tryParse(c.text.replaceAll(',', '')) ?? 0;
                        editedTotal += (val * 100).round();
                      }
                      if (editedTotal != totalCents) {
                        setDialogState(() {
                          final diff = (editedTotal - totalCents) / 100.0;
                          errorText = 'Total must equal $price (currently \$${(editedTotal / 100).toStringAsFixed(2)}, '
                              '${diff > 0 ? '+' : ''}\$${diff.toStringAsFixed(2)})';
                        });
                        return;
                      }
                      Navigator.pop(ctx, controllers.map((c) => '\$${c.text}').toList());
                    },
                    child: const Text('Confirm & Save'),
                  ),
                ],
              );
            },
          );
        },
      );

      // Dispose controllers
      for (final c in controllers) {
        c.dispose();
      }

      if (result == null) return; // User cancelled

      _commitGroupPhoto(payload, saveAsSet, setName, formDetails, skip: false, costOverrides: result);
    } catch (e) {
      if (mounted) {
        setState(() => _messages.removeWhere((m) => m['is_loading'] == true));
      }
      // Fallback: commit without preview
      _commitGroupPhoto(payload, saveAsSet, setName, formDetails, skip: false);
    }
  }

  Future<void> _commitGroupPhoto(
    Map<String, dynamic> payload,
    bool saveAsSet,
    String? setName,
    Map<String, dynamic> formDetails, {
    required bool skip,
    List<String>? costOverrides,
  }) async {
    setState(() {
      _messages.add({
        'role': 'assistant',
        'content': 'Saving your coins...',
        'is_loading': true,
      });
    });
    _scrollToBottom();

    try {
      final body = {
        'user_email': AuthService.userEmail,
        'coins': (payload['coins'] as List).map((c) => {
          'year': c['year']?.toString() ?? '',
          'denomination': c['denomination']?.toString() ?? '',
          'mint_mark': c['mint_mark']?.toString() ?? '',
          'program_series': c['program_series']?.toString() ?? '',
          'theme_subject': c['theme_subject']?.toString() ?? '',
          'condition': c['condition']?.toString() ?? '',
          'metal_content': c['metal_content']?.toString() ?? '',
          if (c['grade'] != null) 'grade': c['grade'].toString(),
          if (c['grading_service'] != null) 'grading_service': c['grading_service'].toString(),
          if (c['cert_number'] != null) 'cert_number': c['cert_number'].toString(),
          if (c['designation'] != null) 'designation': c['designation'].toString(),
          if (c['has_cac'] != null) 'has_cac': c['has_cac'],
        }).toList(),
        'set_title': setName,
        'cost_total': formDetails['price'] ?? '',
        'cost_per_coin': formDetails['per_coin_price'] == true,
        'purchase_date': formDetails['date'] ?? '',
        'where_purchased': formDetails['where_purchased'] ?? '',
        'storage_location': formDetails['storage'] ?? '',
        'original_photo_gcs_path': payload['original_photo_gcs_path'] ?? '',
        'original_photo_url': payload['original_photo_url'] ?? '',
      };
      if (costOverrides != null) body['cost_overrides'] = costOverrides;

      final response = await HttpAuthClient.post(
        Uri.parse('$kApiBaseUrl/api/commit_group_photo'),
        body: jsonEncode(body),
      );

      if (!mounted) return;
      setState(() => _messages.removeWhere((m) => m['is_loading'] == true));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final coinIds = List<String>.from(data['coin_ids'] ?? []);
        final photoUrl = data['original_photo_url']?.toString() ?? '';
        final gcsPath = data['original_photo_gcs_path']?.toString() ?? '';
        String? setId;

        if (saveAsSet && coinIds.length >= 2 && setName != null) {
          setId = await SetGroupingService.linkCoinsAsSet(
            coinIds: coinIds,
            setTitle: setName,
            storageLocation: formDetails['storage_location']?.toString(),
          );
          // Attach original photo as owner photo on the set parent doc (L8)
          if (setId.isNotEmpty && photoUrl.isNotEmpty) {
            final userEmail = AuthService.userEmail;
            final docRef = FirebaseFirestore.instance
                .collection('users').doc(userEmail).collection('coins').doc(setId);
            await docRef.update({
              'owner_photos': [
                {
                  'id': DateTime.now().millisecondsSinceEpoch.toRadixString(36),
                  'url': photoUrl,
                  'storage_path': gcsPath,
                  'caption': setName,
                  'added_at': DateTime.now().toIso8601String(),
                }
              ],
            });
          }
        }
        final splitMethod = data['cost_split_method']?.toString() ?? '';
        final splitDetails = List<Map<String, dynamic>>.from(
          (data['cost_split_details'] as List?)?.map((e) => Map<String, dynamic>.from(e as Map)) ?? [],
        );

        // Build Morgan's cost split summary
        String costSummary = '';
        if (splitMethod == 'greysheet_value_weighted' && splitDetails.isNotEmpty) {
          costSummary = '\n\n📊 Cost split by market value:';
          for (final d in splitDetails) {
            final denom = d['denomination'] ?? '';
            final pct = d['share_pct'] ?? 0.0;
            final cost = d['cost'] ?? '\$0.00';
            costSummary += '\n  • $denom: $cost (${pct.toStringAsFixed(1)}%)';
          }
        } else if (splitMethod == 'even_split' && splitDetails.isNotEmpty) {
          costSummary = '\n\n⚠️ Cost split evenly (market values unavailable):';
          for (final d in splitDetails) {
            costSummary += '\n  • ${d['denomination']}: ${d['cost']}';
          }
        }

        setState(() {
          _messages.add({
            'role': 'assistant',
            'content': 'Successfully saved ${coinIds.length} ${coinIds.length == 1 ? 'coin' : 'coins'}!$costSummary',
            'action_payload': {
              'action': 'group_photo_success',
              'coin_ids': coinIds,
              'set_id': setId,
              'is_set': saveAsSet,
              'photo_url': photoUrl,
            },
          });
        });
      } else {
        setState(() {
          _messages.add({
            'role': 'assistant',
            'content': 'Sorry, there was an error saving your coins.',
          });
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m['is_loading'] == true);
        _messages.add({
          'role': 'assistant',
          'content': 'Network error while saving coins.',
        });
      });
    }
  }

  Widget _typingIndicator() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 6, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          color: _aiBubble,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _textPrimary.withAlpha(15)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Morgan is thinking',
                style: TextStyle(color: _sub, fontSize: 13)),
            SizedBox(width: 8),
            SizedBox(
              width: 32, height: 10,
              child: LinearProgressIndicator(
                  color: _teal,
                  backgroundColor: _surf,
                  borderRadius: BorderRadius.circular(4)),
            ),
          ],
        ),
      ),
    );
  }

  // ── Input bar ─────────────────────────────────────────────────────────────
  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: _surf,
        border: Border(top: BorderSide(color: _gold.withAlpha(40))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Tap-friendly Mint Mark Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Text('Mint Marks: ', style: TextStyle(color: _sub, fontSize: 11, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 4),
                  _mintChip('Philadelphia (P)', 'P'),
                  _mintChip('Denver (D)', 'D'),
                  _mintChip('San Francisco (S)', 'S'),
                  _mintChip('Carson City (CC)', 'CC'),
                  _mintChip('New Orleans (O)', 'O'),
                ],
              ),
            ),
            if (_pendingPhotoBytes != null)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _teal.withAlpha(60)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _pendingPhotoBytes!,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _pendingPhotoName ?? 'Photo attached',
                        style: TextStyle(color: _textPrimary, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: _sub, size: 18),
                      onPressed: () {
                        setState(() {
                          _pendingPhotoBytes = null;
                          _pendingPhotoName = null;
                        });
                      },
                    ),
                  ],
                ),
              ),
            Row(children: [
              Semantics(
                identifier: 'morgan_attach_file_btn',
                button: true,
                label: 'Attach coin photo or receipt',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
                  child: IconButton(
                    icon: Icon(Icons.attach_file, color: _textPrimary),
                    tooltip: 'Attach coin photo or invoice',
                    onPressed: _isLoading || _isIdentifyingPhoto ? null : _pickGroupPhoto,
                  ),
                ),
              ),
              if (SttVoiceService.instance.isSupported)
                Semantics(
                  identifier: 'morgan_mic_button',
                  button: true,
                  label: SttVoiceService.instance.isSpeakingLocked
                      ? 'Morgan is speaking — microphone paused'
                      : SttVoiceService.instance.isListening
                          ? 'Stop voice listening'
                          : 'Speak to Morgan',
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 56),
                    child: IconButton(
                      icon: Icon(
                        SttVoiceService.instance.isListening
                            ? Icons.mic_rounded
                            : Icons.mic_none_rounded,
                        color: SttVoiceService.instance.isSpeakingLocked
                            ? _sub
                            : SttVoiceService.instance.isListening
                                ? const Color(0xFFDC2626)
                                : _textPrimary,
                      ),
                      tooltip: SttVoiceService.instance.isSpeakingLocked
                          ? 'Paused while Morgan speaks'
                          : 'Voice input',
                      onPressed: () async {
                        await showMorganConsentModalIfNeeded(context);
                        final stt = SttVoiceService.instance;
                        if (stt.isListening) {
                          stt.stopListening();
                        } else {
                          stt.startListening();
                        }
                      },
                    ),
                  ),
                ),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: _bg,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: _teal.withAlpha(60)),
                  ),
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    spellCheckConfiguration: widget.testSkipFirebase
                        ? const SpellCheckConfiguration.disabled()
                        : const SpellCheckConfiguration(),
                    autocorrect: true,
                    enableSuggestions: true,
                    style: TextStyle(color: _textPrimary, fontSize: 16),
                    decoration: InputDecoration(
                      hintText: SttVoiceService.instance.isPausedForTts
                          ? 'Morgan is speaking…'
                          : 'Ask Morgan or type here…',
                      hintStyle: TextStyle(color: _sub, fontSize: 16),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    onSubmitted: (val) {
                      if (_pendingPhotoBytes != null) {
                        _sendGroupPhoto();
                      } else {
                        _send(val);
                      }
                    },
                    textInputAction: TextInputAction.send,
                    maxLines: null,
                    textCapitalization: TextCapitalization.sentences,
                  ),
                ),
              ),
              SizedBox(width: 8),
              GestureDetector(
                onTap: _isLoading || _isIdentifyingPhoto
                    ? null
                    : () {
                        if (_pendingPhotoBytes != null) {
                          _sendGroupPhoto();
                        } else {
                          _send(_controller.text);
                        }
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 48, height: 48,
                  decoration: BoxDecoration(
                    color: _isLoading || _isIdentifyingPhoto ? _surf : _teal,
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: _isLoading || _isIdentifyingPhoto
                            ? Colors.transparent
                            : _teal.withAlpha(200),
                        width: 1.5),
                  ),
                  child: Icon(
                    _isLoading || _isIdentifyingPhoto ? Icons.hourglass_bottom_rounded : Icons.send_rounded,
                    color: _isLoading || _isIdentifyingPhoto ? _sub : Colors.black87,
                    size: 20,
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _mintChip(String label, String code) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: InkWell(
      onTap: () {
        _controller.text = code;
        _send(code);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _teal.withAlpha(80)),
        ),
        child: Text(label, style: TextStyle(color: _teal, fontSize: 11, fontWeight: FontWeight.bold)),
      ),
    ),
  );

  Widget _pill(String label) => GestureDetector(
    onTap: () => _send(label),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: _surf,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _teal.withAlpha(80)),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 13,
              color: _textPrimary)),
    ),
  );
}
