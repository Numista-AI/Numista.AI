import 'package:cloud_firestore/cloud_firestore.dart';

/// A coin document created by `.add`, addressable for a later `.update`.
abstract class ManualCoinDoc {
  String get id;
  Future<void> update(Map<String, dynamic> data);
}

/// Test seam for the manual-add create. Production still calls Firestore `.add`.
abstract class ManualCoinStore {
  Future<ManualCoinDoc> add(String collectionPath, Map<String, dynamic> data);
}

class FirebaseManualCoinDoc implements ManualCoinDoc {
  FirebaseManualCoinDoc(this.ref);

  final DocumentReference<Map<String, dynamic>> ref;

  @override
  String get id => ref.id;

  @override
  Future<void> update(Map<String, dynamic> data) => ref.update(data);
}
