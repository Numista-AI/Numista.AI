import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../constants.dart';
import '../models/coin_model.dart';
import '../models/inventory_models.dart';
import 'guest_seed_service.dart';
import 'http_auth_client.dart';
import 'inventory_selector.dart';

/// Client service for Plan B Cyclic Inventory v1.2 (`/api/v1/inventory/*` + `/api/morgan/confirm`).
///
/// Demo Mode Invariant (§5.2):
/// When `GuestSeedService.isBrowseDemoMode` is true, EVERY mutating/network method
/// throws [DemoModeBlockedException] BEFORE making any Firestore, GCS, OCR, or HTTP call.
class InventoryService {
  static const String _baseUrl = kApiBaseUrl;

  static void _guardDemoMode() {
    if (GuestSeedService.isBrowseDemoMode) {
      throw const DemoModeBlockedException();
    }
  }

  /// Builds an in-memory read-only Sample Count Sheet strictly from
  /// `GuestSeedService.cachedDemoSnapshot` — ZERO network/Firestore calls.
  static InventoryCycle buildDemoSampleCycle() {
    final demoDocs = GuestSeedService.cachedDemoSnapshot.docs;
    final coins = demoDocs.map((d) {
      final map = d.data();
      return CoinModel(
        id: d.id,
        year: (map['Year'] ?? map['year'] ?? '').toString(),
        mintMark: (map['Mint Mark'] ?? map['mint_mark'] ?? '').toString(),
        denomination: (map['Denomination'] ?? map['denomination'] ?? '').toString(),
        programSeries: (map['Program/Series'] ?? map['program_series'] ?? '').toString(),
        variety: (map['Variety'] ?? map['variety'] ?? '').toString(),
        condition: (map['Condition'] ?? map['condition'] ?? 'Ungraded').toString(),
        storageLocation: (map['Storage Location'] ?? map['storage_location'] ?? '').toString(),
        certificationNumber: (map['Certification Number'] ?? '').toString(),
        aiEstimatedValue: (map['AI Estimated Value'] ?? '').toString(),
        cpgRetail: (map['cpg_retail'] as num?)?.toDouble() ?? 0.0,
      );
    }).toList();

    return InventorySelector.generateCycle(
      coins: coins,
      config: const InventoryConfig(
        enabled: true,
        scheduleType: 'quarterly_25',
        highValueThresholdUsd: 500.0,
      ),
      cycleId: 'demo_sample_preview',
    );
  }

  /// Builds sample in-memory Morgan walkthrough cards for Demo preview only.
  static List<InventoryScanProposal> buildDemoSampleMorganProposals(
    InventoryCycle sampleCycle,
  ) {
    if (sampleCycle.items.isEmpty) return const [];
    final first = sampleCycle.items.first;
    return [
      InventoryScanProposal(
        proposalId: 'demo_prop_1',
        coinId: first.coinId,
        titleSnapshot: first.titleSnapshot,
        statusRead: 'found',
        conditionChanged: false,
        handwrittenNote: 'Spot on reverse — review lighting',
        confidence: 0.94,
        confidenceLabel: 'High',
        needsConfirmation: false,
        proposedActionType: 'update_personal_notes',
      ),
    ];
  }

  static Future<Map<String, dynamic>> fetchConfig({http.Client? client}) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.get(
      Uri.parse('$_baseUrl/api/v1/inventory/config'),
      client: client,
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not load Collection Checkup settings (${resp.statusCode})');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> updateConfig(
    InventoryConfig config, {
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.put(
      Uri.parse('$_baseUrl/api/v1/inventory/config'),
      client: client,
      body: jsonEncode(config.toJson()),
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not save Collection Checkup settings (${resp.statusCode})');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static Future<InventoryCycle> generateCycle({
    bool forceNewYear = false,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/v1/inventory/cycles/generate'),
      client: client,
      body: jsonEncode({'force_new_year': forceNewYear}),
    );
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception('Could not start Collection Checkup (${resp.statusCode})');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return InventoryCycle.fromJson(data['cycle'] as Map<String, dynamic>);
  }

  static Future<Map<String, dynamic>> skipCycle({
    required String cycleId,
    required String scope, // item | group | cycle
    String? targetId,
    String? reason,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/v1/inventory/cycles/$cycleId/skip'),
      client: client,
      body: jsonEncode({
        'scope': scope,
        'target_id': ?targetId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      }),
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not skip item/checkup (${resp.statusCode})');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static Future<String> snoozeCycle(
    String cycleId, {
    int days = 7,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/v1/inventory/cycles/$cycleId/snooze'),
      client: client,
      body: jsonEncode({'days': days}),
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not snooze checkup (${resp.statusCode})');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (data['snoozed_until'] ?? '').toString();
  }

  static Future<Map<String, dynamic>> uploadScan({
    required String cycleId,
    required Uint8List bytes,
    required String filename,
    String mimeType = 'image/jpeg',
    int? pageNumberHint,
  }) async {
    _guardDemoMode();
    final uri = Uri.parse('$_baseUrl/api/v1/inventory/cycles/$cycleId/scan-upload');
    final parts = mimeType.split('/');
    final streamed = await HttpAuthClient.multipartPost(
      uri,
      fields: {
        if (pageNumberHint != null) 'page_number_hint': pageNumberHint.toString(),
      },
      files: [
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
          contentType: parts.length == 2 ? MediaType(parts[0], parts[1]) : null,
        ),
      ],
    );
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode != 200) {
      throw Exception('Scan upload failed (${streamed.statusCode})');
    }
    return jsonDecode(body) as Map<String, dynamic>;
  }

  static Future<String> getScanSignedUrl({
    required String cycleId,
    required String scanId,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/v1/inventory/cycles/$cycleId/scans/$scanId/signed-url'),
      client: client,
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not open scan link (${resp.statusCode})');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (data['signed_url'] ?? '').toString();
  }

  static Future<void> deleteScan({
    required String cycleId,
    required String scanId,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.delete(
      Uri.parse('$_baseUrl/api/v1/inventory/cycles/$cycleId/scans/$scanId'),
      client: client,
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not delete scan (${resp.statusCode})');
    }
  }

  static Future<Map<String, dynamic>> confirmMorganProposal({
    required String proposalId,
    Map<String, dynamic>? overrideChanges,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/morgan/confirm'),
      client: client,
      body: jsonEncode({
        'proposal_id': proposalId,
        'override_changes': ?overrideChanges,
      }),
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not confirm change (${resp.statusCode})');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static Future<void> sendTestReminder({
    String? scheduleLabel,
    http.Client? client,
  }) async {
    _guardDemoMode();
    final resp = await HttpAuthClient.post(
      Uri.parse('$_baseUrl/api/v1/inventory/reminders/test-send'),
      client: client,
      body: jsonEncode({
        'schedule_label': ?scheduleLabel,
      }),
    );
    if (resp.statusCode != 200) {
      throw Exception('Could not send test reminder (${resp.statusCode})');
    }
  }
}
