import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/models.dart';
import '../domain/tariff.dart';
import 'config.dart';
import 'repository.dart';

class SupabaseRepository implements WattPodRepository {
  SupabaseRepository(this._db);

  final SupabaseClient _db;
  final _readings = StreamController<Reading>.broadcast();
  final _actions = StreamController<List<ActionLog>>.broadcast();
  final _model = StreamController<ModelStatus>.broadcast();
  RealtimeChannel? _channel;
  Timer? _catchUp;
  Device? _device;
  Reading? _last;
  DateTime? _warningSince;
  Duration _serverAhead = Duration.zero;
  DateTime? _clockChecked;

  @override
  DateTime now() => DateTime.now().add(_serverAhead);

  /// Measures how far the server's clock is from this device's, to within the time one request takes.
  Future<void> _checkClock() async {
    try {
      final sent = DateTime.now();
      final server = DateTime.parse(await _db.rpc('server_time') as String);
      final back = DateTime.now();
      _serverAhead = server.difference(sent.add(back.difference(sent) ~/ 2));
      _clockChecked = back;
    } catch (_) {
      // Offline. The next tick tries again.
    }
  }

  String get _uid => _db.auth.currentUser!.id;

  @override
  bool get isDemo => false;
  @override
  String get accountLabel => _db.auth.currentUser?.email ?? '';

  static const _deviceColumns = 'id,device_code,name,operating_mode,branch_labels';

  @override
  Future<Device?> device() => _guard(() async {
    final r = await _db.from('devices').select(_deviceColumns).order('created_at').limit(1).maybeSingle();
    if (r == null) return null;
    final b = r['branch_labels'] as Map<String, dynamic>;
    _device = Device(
      id: r['id'] as String,
      code: r['device_code'] as String,
      name: r['name'] as String,
      mode: _modes[r['operating_mode']]!,
      branches: [
        for (final k in ['b1', 'b2', 'b3']) '${b[k]}',
      ],
    );
    _listen(_device!.id);
    return _device;
  });

  Future<String> _deviceId() async {
    final d = _device ?? await device();
    if (d == null) throw const AppError('Pair a pod in Settings first.');
    return d.id;
  }

  void _listen(String id) {
    if (_channel != null) return;
    final mine = PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'device_id', value: id);
    _channel = _db.channel('pod-$id')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'telemetry_1s',
        filter: mine,
        callback: (p) => _take(p.newRecord),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'action_logs',
        filter: mine,
        callback: (_) => _refreshActions(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'nilm_model_status',
        filter: mine,
        callback: (_) => _refreshModel(),
      )
      ..subscribe();
    _checkClock().then((_) => _latest(id));
    // If the live connection drops, keep the screen honest by asking directly.
    var missed = true;
    _catchUp = Timer.periodic(const Duration(seconds: 5), (_) async {
      final stale = _last == null || now().difference(_last!.at).inSeconds.abs() > 4;
      final checked = _clockChecked;
      // The device's clock can also be changed while the app is open.
      if (stale || checked == null || DateTime.now().difference(checked).inSeconds.abs() > 60) await _checkClock();
      if (stale) await _latest(id);
      // Anything else that changed while the connection was down was missed too. Ask once more after it is back.
      if (stale || missed) await Future.wait([_refreshActions(), _refreshModel()]);
      missed = stale;
    });
  }

  Future<void> _latest(String id) async {
    try {
      final r = await _db
          .from('telemetry_1s')
          .select()
          .eq('device_id', id)
          .order('recorded_at', ascending: false)
          .limit(1)
          .maybeSingle();
      if (r != null) await _take(r);
    } catch (_) {
      // Offline. The next tick tries again, and the header already shows the pod as offline.
    }
  }

  Future<void> _take(Map<String, dynamic> r) async {
    final at = DateTime.parse(r['recorded_at'] as String);
    if (_last != null && !at.isAfter(_last!.at)) return;
    final state = _states[r['control_state']]!;
    if (state != ControlState.warning) {
      _warningSince = null;
    } else if (_warningSince == null) {
      // The app may have been opened part-way through, so look up when it really began.
      _warningSince = at;
      if (_last == null) _warningSince = await _warningStart(r['device_id'] as String) ?? at;
    }
    double n(String k) => (r[k] as num?)?.toDouble() ?? 0;
    final faults = r['fault_flags'] as Map<String, dynamic>? ?? const {};
    _last = Reading(
      at: at,
      b1: n('b1_w'),
      b2: n('b2_w'),
      b3: n('b3_w'),
      main: n('main_w'),
      residual: n('residual_w'),
      present: r['present'] as bool,
      state: state,
      acOn: r['relay_on'] as bool,
      b2On: r['relay_b2_on'] as bool?,
      faults: {
        for (final e in faults.entries)
          if (e.value == true) e.key,
      },
      faultLoads: {
        for (final b in r['fault_loads'] as List<dynamic>? ?? const [])
          b == 'b2' ? Load.waterHeater : Load.airConditioner,
      },
      warningSince: _warningSince,
    );
    if (!_readings.isClosed) _readings.add(_last!);
  }

  Future<DateTime?> _warningStart(String id) async {
    try {
      final before = await _db
          .from('telemetry_1s')
          .select('recorded_at')
          .eq('device_id', id)
          .neq('control_state', 'WARNING')
          .order('recorded_at', ascending: false)
          .limit(1)
          .maybeSingle();
      return before == null ? null : DateTime.parse(before['recorded_at'] as String);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshActions() async {
    try {
      final v = await _fetchActions();
      if (!_actions.isClosed) _actions.add(v);
    } catch (_) {}
  }

  Future<void> _refreshModel() async {
    try {
      final v = await _fetchModel();
      if (!_model.isClosed) _model.add(v);
    } catch (_) {}
  }

  Future<List<ActionLog>> _fetchActions() async {
    final id = await _deviceId();
    final rows = await _db
        .from('action_logs')
        .select()
        .eq('device_id', id)
        .order('occurred_at', ascending: false)
        .limit(50);
    return [
      for (final r in rows)
        ActionLog(
          at: DateTime.parse(r['occurred_at'] as String),
          kind: _kinds[r['category']]!,
          title: r['title'] as String,
          detail: r['detail'] as String? ?? '',
        ),
    ];
  }

  Future<ModelStatus> _fetchModel() async {
    final id = await _deviceId();
    final d = await _db.from('devices').select('operating_mode').eq('id', id).single();
    final r = await _db.from('nilm_model_status').select().eq('device_id', id).single();
    double n(String k) => (r[k] as num?)?.toDouble() ?? 0;
    final retired = r['retired_at'] as String?;
    return ModelStatus(
      mode: _modes[d['operating_mode']]!,
      overallF1: n('overall_f1'),
      drift: r['drift_detected'] as bool,
      retiredAt: retired == null ? null : DateTime.parse(retired),
      f1: {
        Appliance.airConditioner: n('f1_ac'),
        Appliance.waterHeater: n('f1_water_heater'),
        Appliance.kitchen: n('f1_kitchen'),
        Appliance.lighting: n('f1_lighting'),
      },
    );
  }

  @override
  Stream<Reading> readings() async* {
    await device();
    if (_last != null) yield _last!;
    yield* _readings.stream;
  }

  @override
  Stream<List<ActionLog>> actions() async* {
    if (await device() == null) {
      yield const [];
      return;
    }
    yield await _guard(_fetchActions);
    yield* _actions.stream;
  }

  @override
  Stream<ModelStatus> model() async* {
    if (await device() == null) {
      yield const ModelStatus();
      return;
    }
    yield await _guard(_fetchModel);
    yield* _model.stream;
  }

  @override
  Future<Profile> profile() => _guard(() async {
    final r = await _db.from('profiles').select().eq('id', _uid).single();
    final consentAt = r['pdpa_consent_at'] as String?;
    return Profile(
      tariff: r['tariff_mode'] == 'TOU' ? TariffMode.tou : TariffMode.standard,
      billingDay: r['billing_cycle_day'] as int,
      afaSen: (r['afa_sen_per_kwh'] as num).toDouble(),
      lat: (r['geofence_lat'] as num?)?.toDouble(),
      lng: (r['geofence_lng'] as num?)?.toDouble(),
      radiusM: r['geofence_radius_m'] as int,
      geofence: Geofence.values.byName((r['geofence_status'] as String).toLowerCase()),
      consented: r['pdpa_consent_accepted'] as bool,
      consentedAt: consentAt == null ? null : DateTime.parse(consentAt),
    );
  });

  @override
  Future<void> saveProfile(Profile p) => _guard(
    () => _db
        .from('profiles')
        .update({
          'tariff_mode': p.tariff == TariffMode.tou ? 'TOU' : 'STANDARD',
          'billing_cycle_day': p.billingDay,
          'afa_sen_per_kwh': p.afaSen,
          'geofence_lat': p.lat,
          'geofence_lng': p.lng,
          'geofence_radius_m': p.radiusM,
          'geofence_status': p.geofence.name.toUpperCase(),
          'pdpa_consent_accepted': p.consented,
          'pdpa_consent_at': p.consentedAt?.toUtc().toIso8601String(),
        })
        .eq('id', _uid),
  );

  @override
  Future<String> pairDevice(String code) => _guard(() async {
    final r = await _db.rpc('register_device', params: {'p_device_code': code}) as List<dynamic>;
    return (r.single as Map<String, dynamic>)['device_key'] as String;
  });

  @override
  Future<String> replacePodKey() =>
      _guard(() async => await _db.rpc('replace_device_key', params: {'p_device': await _deviceId()}) as String);

  @override
  Future<Rules> rules() => _guard(() async {
    final r = await _db.from('automation_rules').select().eq('device_id', await _deviceId()).single();
    return Rules(
      vacancy: r['vacancy_auto_off_enabled'] as bool,
      timeoutMin: r['vacancy_timeout_min'] as int,
      graceSec: r['warning_grace_sec'] as int,
      peakAdvisory: r['peak_advisory_enabled'] as bool,
      standby: r['standby_hunter_enabled'] as bool,
      standbyW: (r['standby_threshold_w'] as num).toDouble(),
    );
  });

  @override
  Future<void> saveRules(Rules r) => _guard(
    () async => _db
        .from('automation_rules')
        .update({
          'vacancy_auto_off_enabled': r.vacancy,
          'vacancy_timeout_min': r.timeoutMin,
          'warning_grace_sec': r.graceSec,
          'peak_advisory_enabled': r.peakAdvisory,
          'standby_hunter_enabled': r.standby,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('device_id', await _deviceId()),
  );

  @override
  Future<List<(DateTime, double)>> lastHour() => _guard(() async {
    final rows = await _db.rpc('last_hour', params: {'p_device': await _deviceId()}) as List<dynamic>;
    return [
      for (final r in rows.cast<Map<String, dynamic>>())
        (DateTime.parse(r['at'] as String), (r['w'] as num).toDouble()),
    ];
  });

  @override
  Future<MonthSummary> month() => _guard(() async {
    final r =
        ((await _db.rpc('month_summary', params: {'p_device': await _deviceId()}) as List<dynamic>).single)
            as Map<String, dynamic>;
    double n(String k) => (r[k] as num).toDouble();
    return MonthSummary(
      kwh: n('kwh'),
      peakKwh: n('peak_kwh'),
      offPeakKwh: n('off_peak_kwh'),
      daysElapsed: n('days_elapsed'),
      daysInCycle: r['days_in_cycle'] as int,
    );
  });

  @override
  Future<Usage> usage(Span span) => _guard(() async {
    final my = malaysiaTime(DateTime.now());
    final midnight = DateTime.utc(my.year, my.month, my.day).subtract(const Duration(hours: 8));
    final DateTime from;
    switch (span) {
      case Span.day:
        from = midnight;
      case Span.week:
        from = midnight.subtract(const Duration(days: 6));
      case Span.month:
        final p = await profile();
        final m = my.day >= p.billingDay ? my.month : my.month - 1;
        from = DateTime.utc(my.year, m, p.billingDay).subtract(const Duration(hours: 8));
      case Span.year:
        from = DateTime.utc(my.year, my.month - 13, my.day);
    }
    final r =
        ((await _db.rpc(
              'usage_breakdown',
              params: {'p_device': await _deviceId(), 'p_from': from.toIso8601String()},
            ) as List<dynamic>).single)
            as Map<String, dynamic>;
    double n(String k) => (r[k] as num).toDouble();
    return Usage(
      total: n('total'),
      byAppliance: {
        Appliance.airConditioner: n('ac'),
        Appliance.waterHeater: n('water_heater'),
        Appliance.kitchen: n('kitchen'),
        Appliance.lighting: n('lighting'),
      },
      residual: n('residual'),
      byBranch: [n('b1'), n('b2'), n('b3')],
      branchResidual: n('branch_residual'),
    );
  });

  @override
  Future<CommandOutcome> send(PodCommand c) => _guard(() async {
    final (command, payload) = switch (c) {
      PodCommand.acOn => ('IR_AC_ON', const <String, String>{}),
      PodCommand.acOff => ('IR_AC_OFF', const <String, String>{}),
      PodCommand.b2On => ('RELAY_ON', const {'branch': 'b2'}),
      PodCommand.b2Off => ('RELAY_OFF', const {'branch': 'b2'}),
      PodCommand.cancelWarning => ('CANCEL_WARNING', const <String, String>{}),
      PodCommand.reset => ('RESET_RELAY', const <String, String>{}),
    };
    final row = await _db
        .from('device_commands')
        .insert({'device_id': await _deviceId(), 'command': command, 'payload': payload})
        .select('id')
        .single();
    // The server drops a command the pod has not collected within 10 seconds, so it cannot fire after this gives up.
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final r = await _db.from('device_commands').select('status').eq('id', row['id'] as String).single();
      switch (r['status']) {
        case 'VERIFIED':
          return CommandOutcome.verifiedOff;
        case 'ACKED':
          return CommandOutcome.done;
        case 'FAILED':
          return CommandOutcome.failed;
      }
    }
    return CommandOutcome.noReply;
  });

  @override
  Future<List<TrialDay>> trialDays() => _guard(() async {
    final rows = await _db
        .from('trial_days')
        .select()
        .eq('device_id', await _deviceId())
        .order('trial_date', ascending: false);
    return [
      for (final r in rows)
        TrialDay(
          date: DateTime.parse(r['trial_date'] as String),
          automationOn: r['arm'] == 'AUTOMATION_ON',
          kwh: (r['total_kwh'] as num).toDouble(),
          cdh: (r['cooling_degree_hours'] as num?)?.toDouble(),
        ),
    ];
  });

  @override
  Future<void> saveTrialDay(TrialDay d) => _guard(
    () async => _db.from('trial_days').upsert({
      'device_id': await _deviceId(),
      'trial_date': d.date.toIso8601String().substring(0, 10),
      'arm': d.automationOn ? 'AUTOMATION_ON' : 'AUTOMATION_OFF',
      'total_kwh': d.kwh,
      'cooling_degree_hours': d.cdh,
    }, onConflict: 'device_id,trial_date'),
  );

  Future<http.Response> _function(String method, String path) async {
    final req = http.Request(method, Uri.parse('${Config.supabaseUrl}/functions/v1/$path'))
      ..headers['Authorization'] = 'Bearer ${_db.auth.currentSession!.accessToken}'
      ..headers['apikey'] = Config.supabaseKey;
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 60)));
    if (res.statusCode != 200) {
      final body = jsonDecode(res.body);
      throw AppError(body is Map ? 'The server said: ${body['error']}' : 'The server could not do that. Try again.');
    }
    return res;
  }

  @override
  Future<Uint8List> export({required bool csv}) =>
      _guard(() async => (await _function('GET', 'export-user-data?format=${csv ? 'csv' : 'json'}')).bodyBytes);

  @override
  Future<void> deleteAccount() => _guard(() async {
    await _function('DELETE', 'delete-account');
    // The login no longer exists on the server, so only the copy on this phone is cleared.
    await _db.auth.signOut(scope: SignOutScope.local);
  });

  @override
  Future<void> signOut() => _guard(() => _db.auth.signOut());

  @override
  void dispose() {
    _catchUp?.cancel();
    if (_channel != null) _db.removeChannel(_channel!);
    _readings.close();
    _actions.close();
    _model.close();
  }

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on AppError {
      rethrow;
    } on PostgrestException catch (e) {
      throw AppError(
        e.code == '23505'
            ? 'That pod is already paired to an account.'
            : e.code == '23514'
            ? 'That value is not allowed.'
            : 'The server could not do that. Try again.',
      );
    } on AuthException catch (e) {
      throw AppError(e.message);
    } catch (_) {
      throw const AppError('Could not reach the server. Check your connection.');
    }
  }
}

const _states = {
  'IDLE': ControlState.idle,
  'WARNING': ControlState.warning,
  'SWITCHED_OFF': ControlState.switchedOff,
  'FAULT_SAFE_STATE': ControlState.fault,
};
const _modes = {
  'COMMISSIONING': OperatingMode.commissioning,
  'NILM_STEADY_STATE': OperatingMode.steadyState,
  'PER_CIRCUIT_FALLBACK': OperatingMode.perCircuit,
};
const _kinds = {
  'AUTO_OFF': LogKind.autoOff,
  'USER_OVERRIDE': LogKind.userOverride,
  'MANUAL_CONTROL': LogKind.manual,
  'STANDBY_ALERT': LogKind.standby,
  'DRIFT_ALERT': LogKind.drift,
  'FAULT': LogKind.fault,
};
