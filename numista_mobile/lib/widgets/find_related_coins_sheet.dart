import 'package:flutter/material.dart';

import '../utils/cert_normalizer.dart';
import '../utils/related_coins_finder.dart';

/// 60+ accessible dialog / bottom sheet listing coins related to a selected coin
/// by NGC submission, Retailer Invoice #, or Purchase Date + Retailer/Website.
class FindRelatedCoinsSheet extends StatelessWidget {
  final String sourceId;
  final String sourceTitle;
  final String sourceSubtitle;
  final List<RelatedCoinMatch> matches;
  final void Function(RelatedCoinMatch match) onOpenCoin;
  final void Function(Set<String> ids, String label)? onFilterToGroup;

  const FindRelatedCoinsSheet({
    super.key,
    required this.sourceId,
    required this.sourceTitle,
    required this.sourceSubtitle,
    required this.matches,
    required this.onOpenCoin,
    this.onFilterToGroup,
  });

  static Future<void> show(
    BuildContext context, {
    required String sourceId,
    required String sourceTitle,
    required String sourceSubtitle,
    required List<RelatedCoinMatch> matches,
    required void Function(RelatedCoinMatch match) onOpenCoin,
    void Function(Set<String> ids, String label)? onFilterToGroup,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    final sheet = FindRelatedCoinsSheet(
      sourceId: sourceId,
      sourceTitle: sourceTitle,
      sourceSubtitle: sourceSubtitle,
      matches: matches,
      onOpenCoin: onOpenCoin,
      onFilterToGroup: onFilterToGroup,
    );

    if (width >= 800) {
      return showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 640,
              maxHeight: MediaQuery.sizeOf(context).height * 0.82,
            ),
            child: sheet,
          ),
        ),
      );
    }

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SafeArea(child: sheet),
      ),
    );
  }

  static String buildCoinTitle(Map<String, dynamic> m) {
    final year = (m['Year'] ?? m['year'] ?? '')
        .toString()
        .trim()
        .replaceAll(RegExp(r'\.0$'), '');
    final mm = (m['Mint Mark'] ?? m['mint_mark'] ?? '').toString().trim();
    final denom = (m['Denomination'] ?? m['denomination'] ?? '').toString().trim();
    final series = (m['Program/Series'] ??
            m['program_series'] ??
            m['CoinName'] ??
            m['Title'] ??
            '')
        .toString()
        .trim();
    final grade = (m['Condition'] ?? m['condition'] ?? '').toString().trim();

    final yrMint = mm.isNotEmpty && year.isNotEmpty ? '$year-$mm' : year;
    final parts = <String>[
      if (yrMint.isNotEmpty) yrMint,
      if (series.isNotEmpty)
        series
      else if (denom.isNotEmpty)
        denom,
      if (grade.isNotEmpty && grade.toLowerCase() != 'ungraded') '· $grade',
    ];
    return parts.isNotEmpty ? parts.join(' ') : 'Collection Coin';
  }

  static String buildCoinSubtitle(Map<String, dynamic> m) {
    final certs = CertNormalizer.extractNormalizedCerts(m);
    final certStr = certs.isNotEmpty ? certs.first.raw : '';
    final svc = (m['Grading Service'] ?? m['grading_service'] ?? m['grader'] ?? '')
        .toString()
        .trim();
    final variety = (m['Variety'] ?? m['variety'] ?? '').toString().trim();
    final parts = <String>[
      if (svc.isNotEmpty && certStr.isNotEmpty)
        '$svc $certStr'
      else if (certStr.isNotEmpty)
        'Cert $certStr',
      if (variety.isNotEmpty) variety,
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textPrimary = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569);
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
    final count = matches.length;

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        key: const Key('find_related_coins_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Related Coins ($count)',
                        key: const Key('find_related_header_title'),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        sourceSubtitle.isNotEmpty
                            ? '$sourceTitle · $sourceSubtitle'
                            : sourceTitle,
                        style: TextStyle(
                          fontSize: 16,
                          color: textSub,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('find_related_close_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close, color: textSub, size: 24),
                  tooltip: 'Close',
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: border),

          // Body
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No other coins in your collection share this NGC submission, '
                'invoice number, or purchase date & dealer.',
                key: const Key('find_related_empty_state'),
                style: TextStyle(fontSize: 18, color: textSub, height: 1.45),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: matches.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: border),
                itemBuilder: (ctx, i) {
                  final match = matches[i];
                  final title = buildCoinTitle(match.data);
                  final sub = buildCoinSubtitle(match.data);
                  return InkWell(
                    key: Key('find_related_row_${match.id}'),
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenCoin(match);
                    },
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 68),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    title,
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: textPrimary,
                                    ),
                                  ),
                                  if (sub.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      sub,
                                      style: TextStyle(
                                        fontSize: 16,
                                        color: textSub,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: match.reasons
                                        .map(
                                          (r) => Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEFF6FF),
                                              border: Border.all(
                                                color: const Color(0xFF1D4F91),
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              r.label,
                                              style: const TextStyle(
                                                color: Color(0xFF1D4F91),
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(Icons.chevron_right, color: textSub, size: 24),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          // Primary CTA button (56px height for 60+ collectors)
          if (matches.isNotEmpty && onFilterToGroup != null) ...[
            Divider(height: 1, color: border),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const Key('find_related_filter_group_btn'),
                  onPressed: () {
                    final groupIds = <String>{
                      sourceId,
                      ...matches.map((m) => m.id),
                    };
                    final label = matches.first.reasons.isNotEmpty
                        ? matches.first.reasons.first.label
                        : 'Related Coins';
                    Navigator.of(context).pop();
                    onFilterToGroup!(groupIds, label);
                  },
                  icon: const Icon(Icons.filter_list, size: 22),
                  label: Text(
                    'Filter Collection to These ${matches.length + 1} Coins',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                    backgroundColor: const Color(0xFF1D4F91),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
