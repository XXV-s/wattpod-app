import 'dart:typed_data';

import '../domain/models.dart';

/// Everything the screens need. Demo Mode and live Supabase both implement it,
/// so every screen works the same with or without a backend.
abstract class WattPodRepository {
  bool get isDemo;

  /// Shown on the settings screen: the signed-in address, or a demo label.
  String get accountLabel;

  /// The time on the clock that stamps the readings. The phone's own clock may be wrong.
  DateTime now();

  /// One reading a second while the pod is online.
  Stream<Reading> readings();
  Stream<List<ActionLog>> actions();
  Stream<ModelStatus> model();

  Future<Profile> profile();
  Future<void> saveProfile(Profile p);

  /// Null until a pod is paired.
  Future<Device?> device();

  /// Pairs a pod and returns its key, which is shown once and never again.
  Future<String> pairDevice(String code);

  /// Makes a new key for the paired pod. The old one stops working.
  Future<String> replacePodKey();

  Future<Rules> rules();
  Future<void> saveRules(Rules r);

  Future<List<(DateTime, double)>> lastHour();
  Future<MonthSummary> month();
  Future<Usage> usage(Span span);

  /// Completes when the pod confirms the command, or gives up waiting.
  Future<CommandOutcome> send(PodCommand c);

  Future<List<TrialDay>> trialDays();
  Future<void> saveTrialDay(TrialDay d);

  Future<Uint8List> export({required bool csv});
  Future<void> deleteAccount();
  Future<void> signOut();
  void dispose();
}

/// An error whose message is written for the person using the app.
class AppError implements Exception {
  const AppError(this.message);
  final String message;
  @override
  String toString() => message;
}
