import 'package:flutter/material.dart';
import '../services/batch_valuation_service.dart';

/// DEC-013 Item 3: Plain-English, high-contrast confirmation dialog shown
/// before starting or resuming a batch AI valuation run.
///
/// Designed for older users: plain everyday words (no HTTP codes, API terms,
/// or technical jargon), AAA contrast (#0B1A2E on #FFFFFF), >=20px title,
/// >=16px body text, and >=52px tall action buttons.
class BatchValuationConfirmDialog extends StatelessWidget {
  final BatchValuationPreview preview;

  const BatchValuationConfirmDialog({
    super.key,
    required this.preview,
  });

  static const Color _bgColor = Color(0xFFFFFFFF);
  static const Color _textColor = Color(0xFF0B1A2E);
  static const Color _mutedColor = Color(0xFF334155);
  static const Color _primaryColor = Color(0xFF1D4F91);
  static const Color _borderColor = Color(0xFFCBD5E1);
  static const Color _infoBg = Color(0xFFF1F5F9);

  String _itemsWord(int count) => count == 1 ? 'item' : 'items';

  String _minutesLabel(int mins) {
    if (mins <= 1) return 'about 1 minute';
    if (mins < 60) return 'about $mins minutes';
    final hrs = mins ~/ 60;
    final rem = mins % 60;
    final hrWord = hrs == 1 ? 'hour' : 'hours';
    if (rem == 0) return 'about $hrs $hrWord';
    return 'about $hrs $hrWord and $rem minutes';
  }

  @override
  Widget build(BuildContext context) {
    final total = preview.totalEligible;
    final fitsToday = preview.fitsToday;
    final remainingLater = preview.remainingForLater;
    final isUnlimited = preview.isUnlimited;
    final dailyLimit = preview.dailyLimit;
    final remainingToday = preview.remainingToday ?? 0;

    final bool nothingToDo = total <= 0;
    final bool noAllowanceLeft = !nothingToDo && !isUnlimited && remainingToday <= 0;
    final bool multiDay = !nothingToDo && !noAllowanceLeft && !isUnlimited && total > remainingToday;
    final bool spendBlocked = preview.spendBlocked;

    late final String title;
    late final String body;
    late final String primaryLabel;
    late final bool canStart;

    final band = (preview.usdLow != null && preview.usdHigh != null)
        ? 'Estimated AI cost for this run is about '
            '\$${preview.usdLow!.toStringAsFixed(2)} to '
            '\$${preview.usdHigh!.toStringAsFixed(2)} at Neon rates.'
        : '';

    if (spendBlocked && !nothingToDo) {
      title = 'This Run Needs Approval';
      body = '${preview.spendBlockMessage ?? 'This estimate would pass the daily AI spend cap. A founder override is required before this run can start.'}'
          '${band.isEmpty ? '' : '\n\n$band'}';
      primaryLabel = 'Got It';
      canStart = false;
    } else if (nothingToDo) {
      title = 'All Items Already Estimated';
      body =
          'Every coin and bill in your collection already has an estimated value. '
          'Nothing new needs to be priced right now.';
      primaryLabel = 'OK';
      canStart = false;
    } else if (noAllowanceLeft) {
      title = "Today's Estimates Are Used Up";
      body =
          'You have already used all ${dailyLimit ?? 250} of your daily estimates today. '
          'You still have $total ${_itemsWord(total)} waiting.\n\n'
          'Come back tomorrow and tap Continue to pick up right where you left off — '
          'nothing is lost and your waiting items stay untouched.';
      primaryLabel = 'Got It';
      canStart = false;
    } else if (multiDay) {
      title = 'Estimate Your Collection Over Multiple Days';
      body =
          'We found $total ${_itemsWord(total)} without an estimated value.\n\n'
          "Your daily allowance covers $fitsToday ${_itemsWord(fitsToday)} today "
          '(${_minutesLabel(preview.estimatedMinutesToday)}).\n\n'
          "When today's allowance is reached, estimating will pause automatically. "
          'Your remaining $remainingLater ${_itemsWord(remainingLater)} will stay untouched '
          'and ready to continue tomorrow.'
          '${band.isEmpty ? '' : '\n\n$band'}';
      primaryLabel = 'Estimate $fitsToday Today';
      canStart = true;
    } else {
      title = 'Estimate $total ${_itemsWord(total)}?';
      final allowanceNote = isUnlimited
          ? 'Your plan includes unlimited daily estimates, so all $total ${_itemsWord(total)} '
              'will be priced in this run (${_minutesLabel(preview.estimatedMinutesToday)}).'
          : "All $total ${_itemsWord(total)} fit in today's allowance "
              '($remainingToday left today, ${_minutesLabel(preview.estimatedMinutesToday)}).';
      body =
          'We found $total ${_itemsWord(total)} in your collection without an estimated value.\n\n'
          '$allowanceNote Already-priced items will be skipped.'
          '${band.isEmpty ? '' : '\n\n$band'}';
      primaryLabel = 'Start Estimating';
      canStart = true;
    }

    return Dialog(
      backgroundColor: _bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _primaryColor, width: 1.5),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stackButtons = constraints.maxWidth < 400;

              final primaryButton = ElevatedButton(
                key: const Key('batch_valuation_confirm_primary_btn'),
                onPressed: () => Navigator.of(context).pop(canStart),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primaryColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(140, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  primaryLabel,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );

              final cancelButton = OutlinedButton(
                key: const Key('batch_valuation_confirm_cancel_btn'),
                onPressed: () => Navigator.of(context).pop(false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _textColor,
                  side: const BorderSide(color: _textColor, width: 1.5),
                  minimumSize: const Size(140, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        canStart
                            ? Icons.auto_awesome
                            : (nothingToDo ? Icons.check_circle_outline : Icons.schedule),
                        color: _primaryColor,
                        size: 28,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          key: const Key('batch_valuation_confirm_title'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: _textColor,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            body,
                            key: const Key('batch_valuation_confirm_body'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              color: _textColor,
                              height: 1.45,
                            ),
                          ),
                          if (canStart) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: _infoBg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _borderColor),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _summaryRow('Items needing an estimate', '$total'),
                                  const SizedBox(height: 6),
                                  _summaryRow(
                                    'Estimated today',
                                    isUnlimited
                                        ? '$fitsToday (Unlimited plan)'
                                        : '$fitsToday of ${dailyLimit ?? fitsToday}',
                                  ),
                                  if (remainingLater > 0) ...[
                                    const SizedBox(height: 6),
                                    _summaryRow('Saved for tomorrow', '$remainingLater'),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!canStart)
                    SizedBox(width: double.infinity, child: primaryButton)
                  else if (stackButtons) ...[
                    SizedBox(width: double.infinity, child: primaryButton),
                    const SizedBox(height: 12),
                    SizedBox(width: double.infinity, child: cancelButton),
                  ] else
                    Row(
                      children: [
                        Expanded(child: cancelButton),
                        const SizedBox(width: 12),
                        Expanded(child: primaryButton),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: _mutedColor,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: _textColor,
          ),
        ),
      ],
    );
  }
}
