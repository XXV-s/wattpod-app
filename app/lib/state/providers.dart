import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/config.dart';
import '../data/demo_repository.dart';
import '../data/repository.dart';
import '../data/supabase_repository.dart';
import '../domain/models.dart';
import '../domain/tariff.dart';

final prefsProvider = Provider<SharedPreferences>((_) => throw UnimplementedError('set in main'));

/// The open household: demo, live, or null when signed out.
final sessionProvider = NotifierProvider<SessionNotifier, WattPodRepository?>(SessionNotifier.new);

class SessionNotifier extends Notifier<WattPodRepository?> {
  static const _demoKey = 'demo_mode', _demoConsentKey = 'demo_consent';
  WattPodRepository? _open;

  @override
  WattPodRepository? build() {
    ref.onDispose(() => _open?.dispose());
    if (Config.hasBackend) {
      final sub = Supabase.instance.client.auth.onAuthStateChange.listen((e) {
        if (e.event == AuthChangeEvent.signedOut && !(_open?.isDemo ?? true)) _set(null);
      });
      ref.onDispose(sub.cancel);
    }
    return _open = (ref.read(prefsProvider).getBool(_demoKey) ?? false) ? _demo() : _live();
  }

  WattPodRepository _demo() {
    final prefs = ref.read(prefsProvider);
    return DemoRepository(
      consented: prefs.getBool(_demoConsentKey) ?? false,
      onConsent: () => prefs.setBool(_demoConsentKey, true),
    );
  }

  WattPodRepository? _live() => Config.hasBackend && Supabase.instance.client.auth.currentSession != null
      ? SupabaseRepository(Supabase.instance.client)
      : null;

  void _set(WattPodRepository? next) {
    final old = _open;
    state = _open = next;
    old?.dispose();
  }

  Future<void> setDemo(bool on) async {
    await ref.read(prefsProvider).setBool(_demoKey, on);
    _set(on ? _demo() : _live());
  }

  Future<void> signIn(String email, String password, {required bool create}) async {
    final auth = Supabase.instance.client.auth;
    try {
      final res = create
          ? await auth.signUp(email: email, password: password)
          : await auth.signInWithPassword(email: email, password: password);
      if (res.session == null) throw const AppError('Check your email to confirm the account, then sign in.');
    } on AuthRetryableFetchException {
      throw const AppError('Could not reach the server. You can still try the demo.');
    } on AuthException catch (e) {
      throw AppError(e.message);
    }
    await setDemo(false);
  }

  Future<void> signOut() async {
    final repo = _open;
    if (repo == null) return;
    if (repo.isDemo) return setDemo(false);
    await repo.signOut();
    _set(null);
  }

  Future<void> deleteAccount() async {
    await _open!.deleteAccount();
    _set(null);
  }
}

/// Only read below the sign-in gate, where a household is always open.
final repoProvider = NotifierProvider<RepoNotifier, WattPodRepository>(RepoNotifier.new);

/// Signing out clears the session one frame before the screens go, so they keep the last household until then.
class RepoNotifier extends Notifier<WattPodRepository> {
  @override
  WattPodRepository build() => ref.watch(sessionProvider) ?? stateOrNull ?? (throw StateError('no household is open'));
}

final readingProvider = StreamProvider<Reading>((ref) => ref.watch(repoProvider).readings());
final actionsProvider = StreamProvider<List<ActionLog>>((ref) => ref.watch(repoProvider).actions());
final modelProvider = StreamProvider<ModelStatus>((ref) => ref.watch(repoProvider).model());
final deviceProvider = FutureProvider<Device?>((ref) => ref.watch(repoProvider).device());
final trialsProvider = FutureProvider<List<TrialDay>>((ref) => ref.watch(repoProvider).trialDays());

final usageProvider = FutureProvider.family<Usage, Span>((ref, span) {
  _refreshEvery(ref, const Duration(seconds: 60));
  return ref.watch(repoProvider).usage(span);
});

final monthProvider = FutureProvider<MonthSummary>((ref) {
  _refreshEvery(ref, const Duration(seconds: 30));
  return ref.watch(repoProvider).month();
});

void _refreshEvery(Ref ref, Duration d) {
  final t = Timer(d, ref.invalidateSelf);
  ref.onDispose(t.cancel);
}

final profileProvider = AsyncNotifierProvider<ProfileNotifier, Profile>(ProfileNotifier.new);

class ProfileNotifier extends AsyncNotifier<Profile> {
  @override
  Future<Profile> build() => ref.watch(repoProvider).profile();

  Future<void> save(Profile p) async {
    await ref.read(repoProvider).saveProfile(p);
    state = AsyncData(p);
    ref.invalidate(monthProvider);
  }
}

final rulesProvider = AsyncNotifierProvider<RulesNotifier, Rules>(RulesNotifier.new);

class RulesNotifier extends AsyncNotifier<Rules> {
  @override
  Future<Rules> build() => ref.watch(repoProvider).rules();

  Future<void> save(Rules r) async {
    await ref.read(repoProvider).saveRules(r);
    state = AsyncData(r);
  }
}

/// The last 60 minutes: history once, then each live reading added on the end.
final hourProvider = NotifierProvider<HourNotifier, List<(DateTime, double)>>(HourNotifier.new);

class HourNotifier extends Notifier<List<(DateTime, double)>> {
  @override
  List<(DateTime, double)> build() {
    final repo = ref.watch(repoProvider);
    unawaited(
      repo
          .lastHour()
          .then((history) {
            if (!ref.mounted) return;
            final firstLive = state.isEmpty ? null : state.first.$1;
            state = [...history.where((p) => firstLive == null || p.$1.isBefore(firstLive)), ...state];
          })
          .catchError((Object e) => debugPrint('last hour: $e')),
    );
    ref.listen(readingProvider, (_, next) {
      final r = next.value;
      if (r == null || (state.isNotEmpty && !r.at.isAfter(state.last.$1))) return;
      final cutoff = r.at.subtract(const Duration(hours: 1));
      state = [...state.where((p) => p.$1.isAfter(cutoff)), (r.at, r.main)];
    });
    return const [];
  }
}

/// Ticks once a second so "offline" appears even when no reading arrives.
final clockProvider = StreamProvider<DateTime>(
  (_) => Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now()),
);

final onlineProvider = Provider<bool>((ref) {
  ref.watch(clockProvider);
  final r = ref.watch(readingProvider).value;
  return r != null && ref.watch(repoProvider).now().difference(r.at).inSeconds < 10;
});

/// How the household is doing, which sets the colour of the hero and its words.
enum Mood { calm, caution, alert }

final moodProvider = Provider<Mood>((ref) {
  final r = ref.watch(readingProvider).value;
  final m = ref.watch(monthProvider).value;
  final p = ref.watch(profileProvider).value ?? const Profile();
  final projected = m?.projectedBill(p).kwh ?? 0;
  if (r?.state == ControlState.warning || r?.state == ControlState.fault || projected > retailCliffKwh) {
    return Mood.alert;
  }
  if (projected > 540 || bandAt(p.tariff, DateTime.now()) == Band.peak) return Mood.caution;
  return Mood.calm;
});
