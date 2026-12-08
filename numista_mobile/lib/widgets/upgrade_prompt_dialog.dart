import 'package:flutter/material.dart';

/// Shared plain-English upgrade prompt dialog triggered when a user reaches
/// a vault size, daily AI deep-dive, daily invoice scan, or Morgan Analytics limit.
class UpgradePromptDialog {
  UpgradePromptDialog._();

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String message,
    required VoidCallback onSeePlans,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('upgrade_prompt_dialog'),
        title: Row(
          children: [
            const Icon(Icons.workspace_premium_outlined, color: Color(0xFF1E3A8A)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 15, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Not Now'),
          ),
          ElevatedButton.icon(
            key: const Key('upgrade_prompt_see_plans_btn'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              onSeePlans();
            },
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            label: const Text('See Plans & Upgrade'),
          ),
        ],
      ),
    );
  }
}
