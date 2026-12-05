import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import '../services/auth_service.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  PortfolioSnapshotService
//  ────────────────────────
//  Manages daily portfolio value snapshots stored in Firestore at:
//    users/{email}/portfolio_snapshots/{YYYY-MM-DD}
//
//  Snapshots are taken client-side on the first dashboard load of each day.
//  Using the date string as the doc ID guarantees one snapshot per day and
//  makes the "does today exist?" check a single doc GET (not a query).
// ══════════════════════════════════════════════════════════════════════════════

class PortfolioSnapshot {
  final String date;        // YYYY-MM-DD
  final int totalCoins;
  final double portfolioValue;
  final double meltValue;
  final double acquisitionCost;
  final double faceValue;
  final DateTime snapshotAt;

  const PortfolioSnapshot({
    required this.date,
    required this.totalCoins,
    required this.portfolioValue,
    required this.meltValue,
    required this.acquisitionCost,
    required this.faceValue,
    required this.snapshotAt,
  });

  factory PortfolioSnapshot.fromFirestore(Map<String, dynamic> data) {
    return PortfolioSnapshot(
      date: data['date']?.toString() ?? '',
      totalCoins: (data['totalCoins'] as num?)?.toInt() ?? 0,
      portfolioValue: (data['portfolioValue'] as num?)?.toDouble() ?? 0.0,
      meltValue: (data['meltValue'] as num?)?.toDouble() ?? 0.0,
      acquisitionCost: (data['acquisitionCost'] as num?)?.toDouble() ?? 0.0,
      faceValue: (data['faceValue'] as num?)?.toDouble() ?? 0.0,
      snapshotAt: (data['snapshotAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() => {
    'date': date,
    'totalCoins': totalCoins,
    'portfolioValue': portfolioValue,
    'meltValue': meltValue,
    'acquisitionCost': acquisitionCost,
    'faceValue': faceValue,
    'snapshotAt': FieldValue.serverTimestamp(),
  };
}

class PortfolioSnapshotService {
  static final _dateFormat = DateFormat('yyyy-MM-dd');

  /// Returns the Firestore collection path for the current user's snapshots.
  static String get _snapshotsPath {
    return 'users/${AuthService.userEmail}/portfolio_snapshots';
  }

  /// Pure outlier detector comparing [candidateValue] against [baselineValue].
  /// Returns `'spike'`, `'drop'`, or `null` when clean or below [minBaseline].
  static String? detectSnapshotOutlier({
    required double candidateValue,
    required double? baselineValue,
    double minBaseline = 100.0,
    double spikeMultiplier = 3.0,
    double dropMultiplier = 0.20,
  }) {
    if (baselineValue == null || baselineValue < minBaseline) return null;
    if (candidateValue > baselineValue * spikeMultiplier) return 'spike';
    if (candidateValue < baselineValue * dropMultiplier) return 'drop';
    return null;
  }

  /// Takes a portfolio snapshot for today if one doesn't already exist.
  ///
  /// Fails closed if the outlier baseline lookup fails, and quarantines
  /// detected spikes/drops to `portfolio_snapshots_quarantine` (D9).
  static Future<void> maybeTakeSnapshot({
    required int totalCoins,
    required double portfolioValue,
    required double meltValue,
    required double acquisitionCost,
    required double faceValue,
    FirebaseFirestore? firestore,
    String? overridePath,
    String? overrideQuarantinePath,
  }) async {
    try {
      final db = firestore ?? FirebaseFirestore.instance;
      final snapshotsPath = overridePath ?? _snapshotsPath;
      final quarantinePath = overrideQuarantinePath ?? 'users/${AuthService.userEmail}/portfolio_snapshots_quarantine';
      final today = _dateFormat.format(DateTime.now());
      final docRef = db.collection(snapshotsPath).doc(today);

      final existing = await docRef.get();
      if (existing.exists) return; // already snapped today

      // Fail closed (D9): read recent snapshots outside inner catch; any error aborts without writing.
      final recentSnap = await db
          .collection(snapshotsPath)
          .orderBy('date', descending: true)
          .limit(5)
          .get();

      double? baselineValue;
      String? baselineDate;
      for (final d in recentSnap.docs) {
        final data = d.data();
        final docDate = data['date']?.toString() ?? d.id;
        if (docDate == today || data['is_outlier'] == true) continue;
        baselineValue = (data['portfolioValue'] as num?)?.toDouble() ?? 0.0;
        baselineDate = docDate;
        break;
      }

      final outlierReason = detectSnapshotOutlier(
        candidateValue: portfolioValue,
        baselineValue: baselineValue,
      );
      if (outlierReason != null) {
        await db.collection(quarantinePath).doc(today).set({
          'date': today,
          'totalCoins': totalCoins,
          'portfolioValue': portfolioValue,
          'meltValue': meltValue,
          'acquisitionCost': acquisitionCost,
          'faceValue': faceValue,
          'is_outlier': true,
          'outlier_reason': outlierReason,
          'baseline_date': baselineDate,
          'baseline_value': baselineValue,
          'quarantinedAt': FieldValue.serverTimestamp(),
        });
        return;
      }

      final snapshot = PortfolioSnapshot(
        date: today,
        totalCoins: totalCoins,
        portfolioValue: portfolioValue,
        meltValue: meltValue,
        acquisitionCost: acquisitionCost,
        faceValue: faceValue,
        snapshotAt: DateTime.now(),
      );

      await docRef.set(snapshot.toFirestore());
    } catch (_) {
      // Non-critical or failed closed — do not write unguarded snapshot or block dashboard.
    }
  }

  /// Returns the most recent [days] worth of snapshots, ordered by date (excluding outliers).
  static Future<List<PortfolioSnapshot>> getSnapshots({
    int days = 90,
    FirebaseFirestore? firestore,
    String? overridePath,
  }) async {
    try {
      final db = firestore ?? FirebaseFirestore.instance;
      final query = await db
          .collection(overridePath ?? _snapshotsPath)
          .orderBy('date', descending: true)
          .limit(days)
          .get();

      return query.docs
          .where((doc) => doc.data()['is_outlier'] != true)
          .map((doc) => PortfolioSnapshot.fromFirestore(doc.data()))
          .toList()
          .reversed  // oldest first for the chart X-axis
          .toList();
    } catch (_) {
      return [];
    }
  }
}
