import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:native_geofence/native_geofence.dart' as geo;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/config.dart';
import '../data/repository.dart';
import '../domain/models.dart';
import 'providers.dart';

/// Phones can follow Home/Away by themselves. Browsers cannot do it reliably, so it is set by hand there.
bool get canTrackLocation => !kIsWeb;

const _zoneId = 'home';

/// True when Home/Away is set by hand, for bench testing and on the web.
final manualGeofenceProvider = NotifierProvider<ManualGeofence, bool>(ManualGeofence.new);

class ManualGeofence extends Notifier<bool> {
  static const _key = 'geofence_manual';
  @override
  bool build() => !canTrackLocation || (ref.read(prefsProvider).getBool(_key) ?? false);

  Future<void> set(bool manual) async {
    await ref.read(prefsProvider).setBool(_key, manual);
    state = manual;
  }
}

/// While the app is open, compares the phone's position with the home pin.
/// When it is closed, the phone's own geofencing calls [homeZoneCrossed].
final locationProvider = Provider<void>((ref) {
  final repo = ref.watch(repoProvider);
  final home = ref.watch(profileProvider.select((p) => (p.value?.lat, p.value?.lng, p.value?.radiusM)));
  final (lat, lng, radius) = home;
  if (repo.isDemo || ref.watch(manualGeofenceProvider) || lat == null || lng == null || radius == null) return;

  StreamSubscription<Position>? sub;
  var live = true;
  ref.onDispose(() {
    live = false;
    sub?.cancel();
  });

  Future<void> start() async {
    final allowed = await Geolocator.checkPermission();
    if (!live || allowed == LocationPermission.denied || allowed == LocationPermission.deniedForever) return;
    sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(distanceFilter: 25)).listen((pos) {
      final p = ref.read(profileProvider).value;
      if (p == null) return;
      final d = Geolocator.distanceBetween(lat, lng, pos.latitude, pos.longitude);
      // Poor accuracy near the edge must not flip the status, so only act when it is clear.
      final next = d + pos.accuracy < radius
          ? Geofence.home
          : d - pos.accuracy > radius
          ? Geofence.away
          : p.geofence;
      if (next != p.geofence) {
        ref
            .read(profileProvider.notifier)
            .save(p.copyWith(geofence: next))
            .catchError((Object e) => debugPrint('geofence: $e'));
      }
    }, onError: (Object e) => debugPrint('location: $e'));
    if (allowed == LocationPermission.always) await _watchInBackground(lat, lng, radius.toDouble());
  }

  unawaited(start());
});

Future<void> _watchInBackground(double lat, double lng, double radius) async {
  try {
    await geo.NativeGeofenceManager.instance.initialize();
    await geo.NativeGeofenceManager.instance.createGeofence(
      geo.Geofence(
        id: _zoneId,
        location: geo.Location(latitude: lat, longitude: lng),
        radiusMeters: radius,
        triggers: {geo.GeofenceEvent.enter, geo.GeofenceEvent.exit},
        iosSettings: const geo.IosGeofenceSettings(initialTrigger: true),
        androidSettings: const geo.AndroidGeofenceSettings(initialTriggers: {geo.GeofenceEvent.enter}),
      ),
      homeZoneCrossed,
    );
  } catch (e) {
    debugPrint('background geofence: $e');
  }
}

Future<void> stopBackgroundLocation() async {
  if (!canTrackLocation) return;
  try {
    await geo.NativeGeofenceManager.instance.initialize();
    await geo.NativeGeofenceManager.instance.removeGeofenceById(_zoneId);
  } catch (e) {
    debugPrint('background geofence: $e');
  }
}

/// Runs without the app being open, so it opens its own connection.
@pragma('vm:entry-point')
Future<void> homeZoneCrossed(geo.GeofenceCallbackParams params) async {
  if (!Config.hasBackend) return;
  try {
    await Supabase.initialize(url: Config.supabaseUrl, publishableKey: Config.supabaseKey);
    final db = Supabase.instance.client;
    final user = db.auth.currentUser;
    if (user == null) return;
    final away = params.event == geo.GeofenceEvent.exit;
    await db
        .from('profiles')
        .update({'geofence_status': away ? 'AWAY' : 'HOME'})
        .eq('id', user.id)
        .timeout(const Duration(seconds: 25));
  } catch (e) {
    debugPrint('background geofence: $e');
  }
}

/// Asks for permission and returns where the phone is now.
Future<Position> currentPosition() async {
  if (!await Geolocator.isLocationServiceEnabled()) throw const AppError('Turn on location services first.');
  var p = await Geolocator.checkPermission();
  if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
  if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
    throw const AppError('Location permission is off. You can allow it in your phone settings.');
  }
  // A second request is how phones offer "Allow all the time".
  if (canTrackLocation && p == LocationPermission.whileInUse) await Geolocator.requestPermission();
  return Geolocator.getCurrentPosition(locationSettings: const LocationSettings(timeLimit: Duration(seconds: 20)));
}
