import 'package:flutter/material.dart';

import '../models/inventory_models.dart';
import '../screens/cyclic_inventory_screen.dart';
import '../services/guest_seed_service.dart';
import '../services/inventory_service.dart';

/// Calm, non-blocking in-app reminder banner for Collection Checkup (§2.7).
///
/// Renders ONLY when an opted-in user has a due checkup (not snoozed).
/// Completely silent in Demo mode (zero API/Firestore calls).
class CheckupReminderBanner extends StatefulWidget {
  const CheckupReminderBanner({super.key});

  @override
  State<CheckupReminderBanner> createState() => _CheckupReminderBannerState();
}

class _CheckupReminderBannerState extends State<CheckupReminderBanner> {
  bool _visible = false;
  bool _dismissed = false;
  String _label = 'Collection Checkup';
  int _skippedCount = 0;

  @override
  void initState() {
    super.initState();
    _checkDue();
  }

  Future<void> _checkDue() async {
    if (GuestSeedService.isBrowseDemoMode) return;
    try {
      final data = await InventoryService.fetchConfig();
      if (data['entitled'] != true) return;
      final cfg = InventoryConfig.fromJson(
        (data['config'] as Map<String, dynamic>?) ?? const {},
      );
      if (!cfg.enabled) return;
      final now = DateTime.now().toUtc();
      if (cfg.snoozedUntil != null && cfg.snoozedUntil!.isAfter(now)) return;
      if (cfg.nextDueAt != null && cfg.nextDueAt!.isAfter(now)) return;
      if (!mounted) return;
      setState(() {
        _label = cfg.scheduleLabel;
        _skippedCount = (data['skipped_overdue_count'] as num?)?.toInt() ?? 0;
        _visible = true;
      });
    } catch (_) {
      // Never nag or surface errors on Home Dashboard
    }
  }

  Future<void> _snooze7Days() async {
    setState(() => _dismissed = true);
    try {
      final cyc = await InventoryService.generateCycle();
      await InventoryService.snoozeCycle(cyc.cycleId, days: 7);
    } catch (_) {}
  }

  Future<void> _skipCycle() async {
    setState(() => _dismissed = true);
    try {
      final cyc = await InventoryService.generateCycle();
      await InventoryService.skipCycle(cycleId: cyc.cycleId, scope: 'cycle');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible || _dismissed || GuestSeedService.isBrowseDemoMode) {
      return const SizedBox.shrink();
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      color: const Color(0xFFEFF6FF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF1D4F91), width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Time for your $_label',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0B1A2E),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _skippedCount > 0
                  ? 'A small, easy checkup is ready (including $_skippedCount skipped/overdue item(s)).'
                  : 'A small, organized portion of your collection is ready to verify whenever you have a few minutes.',
              style: const TextStyle(fontSize: 15, color: Color(0xFF0B1A2E)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CyclicInventoryScreen()),
                    );
                  },
                  child: const Text('Start Checkup'),
                ),
                OutlinedButton(
                  onPressed: _snooze7Days,
                  child: const Text('Snooze 7 Days'),
                ),
                TextButton(
                  onPressed: _skipCycle,
                  child: const Text('Skip This Cycle'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
