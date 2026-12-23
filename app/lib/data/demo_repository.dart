import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../domain/models.dart';
import '../domain/tariff.dart';
import 'repository.dart';

enum DemoUsage {
  under('Under 600', 488.4),
  near('Near 600', 561.72),
  over('Over 600', 620);

  const DemoUsage(this.label, this.projectedKwh);
  final String label;
  final double projectedKwh;
}

/// A believable Malaysian household that runs entirely inside the app.
/// Nothing here is a measurement, and every export says so.
class DemoRepository implements WattPodRepository {
  DemoRepository({
    bool consented = false,
    this.onConsent,
    Duration tick = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _profile = Profile(consented: consented),
       _now = clock ?? DateTime.now {
    _month = _now();
    _logs.addAll([
      _log(
        const Duration(minutes: 42),
        LogKind.autoOff,
        'Air-Conditioner switched off',
        'Room empty for 15 min and phone away.',
      ),
      _log(
        const Duration(hours: 3),
        LogKind.userOverride,
        'Kept on — you tapped Keep On',
        'The automatic switch-off was cancelled.',
      ),
      _log(
        const Duration(hours: 5),
        LogKind.manual,
        'Water Heater turned off',
        'From the app, in 0.9 s. Verified below 20 W.',
      ),
      ActionLog(
        at: _lastMorning(_now()),
        kind: LogKind.standby,
        title: 'Kitchen Ring never switched off overnight',
        detail: 'Drew at least 31 W all night (00:00–06:00).',
      ),
    ]);
    _logs.sort((a, b) => b.at.compareTo(a.at));
    _emit();
    _timer = Timer.periodic(tick, (_) => _emit());
  }

  final void Function()? onConsent;
  final DateTime Function() _now;
  final _random = Random(7);
  final _readings = StreamController<Reading>.broadcast();
  final _actions = StreamController<List<ActionLog>>.broadcast();
  final _model = StreamController<ModelStatus>.broadcast();
  final _logs = <ActionLog>[];
  final _trials = <TrialDay>[];
  late final Timer _timer;
  late final DateTime _month;
  Reading? _last;
  Profile _profile;
  Rules _rules = const Rules();
  bool _acOn = true, _b2On = true, _present = true;
  final _faultLoads = <Load>{};
  ControlState _state = ControlState.idle;
  DateTime? _warningSince;

  // Controls on the demo card.
  DemoUsage usageScenario = DemoUsage.near;
  OperatingMode mode = OperatingMode.steadyState;
  bool drift = false;
  bool failSwitchOff = false;
  bool sensorFault = false;

  /// The most recent 06:05 in Malaysia, when the overnight check runs.
  static DateTime _lastMorning(DateTime now) {
    final my = malaysiaTime(now);
    final at = DateTime.utc(my.year, my.month, my.day, 6, 5).subtract(const Duration(hours: 8)).toLocal();
    return at.isAfter(now) ? at.subtract(const Duration(days: 1)) : at;
  }

  ActionLog _log(Duration ago, LogKind kind, String title, String detail) =>
      ActionLog(at: _now().subtract(ago), kind: kind, title: title, detail: detail);

  void _addLog(LogKind kind, String title, String detail) {
    _logs.insert(0, _log(Duration.zero, kind, title, detail));
    _actions.add(List.of(_logs));
  }

  /// Starts the 60-second warning, as if the room had been empty for 15 minutes.
  void triggerWarning() {
    _acOn = true;
    _present = false;
    _profile = _profile.copyWith(geofence: Geofence.away);
    _state = ControlState.warning;
    _warningSince = _now();
    _emit();
  }

  void applyDemoSettings() {
    if (!failSwitchOff && _state == ControlState.fault) _state = ControlState.idle;
    _model.add(_status());
    _emit();
  }

  void _emit() {
    if (_state == ControlState.warning && _now().difference(_warningSince!).inSeconds >= _rules.graceSec) {
      _warningSince = null;
      if (failSwitchOff) {
        _fault(Load.airConditioner);
      } else {
        _acOn = false;
        _state = ControlState.switchedOff;
        _addLog(
          LogKind.autoOff,
          'Air-Conditioner switched off',
          'Room empty and phone away. The warning was not cancelled.',
        );
      }
    }
    _last = _sample(_now(), live: true);
    _readings.add(_last!);
  }

  void _fault(Load l) {
    if (_state != ControlState.fault) _faultLoads.clear();
    _faultLoads.add(l);
    _state = ControlState.fault;
    final name = l == Load.airConditioner ? 'Air-Conditioner' : 'Water Heater';
    _addLog(
      LogKind.fault,
      '$name did not respond',
      'Still drawing power after switch-off. The pod is in its safe state.',
    );
  }

  double _wobble(double w, [double f = 0.015]) => w * (1 + (_random.nextDouble() * 2 - 1) * f);

  Reading _sample(DateTime at, {bool live = false}) {
    final s = at.millisecondsSinceEpoch ~/ 1000;
    // The compressor and heater cycle, so the hour has a natural shape.
    final ac = live && !_acOn ? _wobble(3) : _wobble(1490 - (s % 1500 > 1050 ? 540 : 0) + 60 * sin(s / 140));
    final heater = (live && !_b2On) || s % 2400 > 420 ? 0.0 : _wobble(1150);
    final kitchen = live && !_b2On ? 0.0 : _wobble(s % 900 > 700 ? 520 : 380);
    final lights = _wobble(210), other = _wobble(60, 0.2);
    return Reading(
      at: at,
      b1: ac,
      b2: heater + kitchen,
      b3: lights,
      main: ac + heater + kitchen + lights + other,
      residual: other,
      present: _present,
      state: _state,
      acOn: _acOn,
      b2On: _b2On,
      faults: sensorFault ? const {'b3'} : const {},
      faultLoads: _state == ControlState.fault ? Set.of(_faultLoads) : const {},
      warningSince: _warningSince,
    );
  }

  ModelStatus _status() => ModelStatus(
    mode: mode,
    overallF1: 0.89,
    retiredAt: mode == OperatingMode.steadyState ? _month.subtract(const Duration(days: 12)) : null,
    drift: drift,
    f1: const {
      Appliance.airConditioner: 0.94,
      Appliance.waterHeater: 0.91,
      Appliance.kitchen: 0.88,
      Appliance.lighting: 0.81,
    },
  );

  @override
  DateTime now() => _now();

  @override
  bool get isDemo => true;
  @override
  String get accountLabel => 'Demo household (simulated data)';

  Stream<T> _startingWith<T>(T Function() first, Stream<T> rest) async* {
    yield first();
    yield* rest;
  }

  @override
  Stream<Reading> readings() => _startingWith(() => _last!, _readings.stream);
  @override
  Stream<List<ActionLog>> actions() => _startingWith(() => List.of(_logs), _actions.stream);
  @override
  Stream<ModelStatus> model() => _startingWith(_status, _model.stream);

  @override
  Future<Profile> profile() async => _profile;
  @override
  Future<void> saveProfile(Profile p) async {
    if (p.consented && !_profile.consented) onConsent?.call();
    _profile = p;
  }

  @override
  Future<Device?> device() async => Device(id: 'demo', code: 'WATTPOD-DEMO', mode: mode);
  @override
  Future<String> pairDevice(String code) async => throw const AppError('Turn off Demo Mode to pair a real pod.');

  @override
  Future<String> replacePodKey() async => throw const AppError('Demo Mode has no real pod.');

  @override
  Future<Rules> rules() async => _rules;
  @override
  Future<void> saveRules(Rules r) async => _rules = r;

  @override
  Future<List<(DateTime, double)>> lastHour() async {
    final now = _now();
    return [
      for (var s = 3600; s > 0; s -= 10)
        (now.subtract(Duration(seconds: s)), _sample(now.subtract(Duration(seconds: s))).main),
    ];
  }

  @override
  Future<MonthSummary> month() async {
    const elapsed = 18.0, days = 30;
    final kwh = usageScenario.projectedKwh * elapsed / days;
    return MonthSummary(kwh: kwh, peakKwh: kwh * 0.31, offPeakKwh: kwh * 0.69, daysElapsed: elapsed, daysInCycle: days);
  }

  @override
  Future<Usage> usage(Span span) async {
    final month = await this.month();
    final daily = month.kwh / month.daysElapsed;
    final total = switch (span) {
      Span.day => daily * 0.7,
      Span.week => daily * 6.7,
      Span.month => month.kwh,
      Span.year => daily * 382,
    };
    // Shares shift a little between periods, as they would in a real home.
    final ac = 0.52 + span.index * 0.012, heater = 0.15 - span.index * 0.004;
    const kitchen = 0.17, lights = 0.10;
    return Usage(
      total: total,
      byAppliance: {
        Appliance.airConditioner: total * ac,
        Appliance.waterHeater: total * heater,
        Appliance.kitchen: total * kitchen,
        Appliance.lighting: total * lights,
      },
      residual: total * (1 - ac - heater - kitchen - lights),
      byBranch: [total * ac, total * (heater + kitchen), total * lights],
      branchResidual: total * (1 - ac - heater - kitchen - lights),
    );
  }

  @override
  Future<CommandOutcome> send(PodCommand c) async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    switch (c) {
      case PodCommand.cancelWarning:
        if (_state != ControlState.warning) return CommandOutcome.failed;
        _state = ControlState.idle;
        _warningSince = null;
        _present = true;
        _addLog(LogKind.userOverride, 'Kept on — you tapped Keep On', 'The automatic switch-off was cancelled.');
      case PodCommand.reset:
        _state = ControlState.idle;
        failSwitchOff = false;
      case PodCommand.acOff || PodCommand.b2Off:
        final load = c == PodCommand.acOff ? Load.airConditioner : Load.waterHeater;
        if (failSwitchOff) {
          _fault(load);
          _emit();
          return CommandOutcome.failed;
        }
        load == Load.airConditioner ? _acOn = false : _b2On = false;
        if (load == Load.airConditioner && _state == ControlState.warning) _state = ControlState.idle;
        _addLog(
          LogKind.manual,
          '${load == Load.airConditioner ? 'Air-Conditioner' : 'Water Heater'} turned off',
          'From the app. Verified below 20 W.',
        );
        _emit();
        return CommandOutcome.verifiedOff;
      case PodCommand.acOn:
        _acOn = true;
        if (_state == ControlState.switchedOff) _state = ControlState.idle;
        _addLog(LogKind.manual, 'Air-Conditioner turned on', 'From the app.');
      case PodCommand.b2On:
        _b2On = true;
        _addLog(LogKind.manual, 'Water Heater turned on', 'From the app.');
    }
    _emit();
    return CommandOutcome.done;
  }

  @override
  Future<List<TrialDay>> trialDays() async => List.of(_trials);
  @override
  Future<void> saveTrialDay(TrialDay d) async {
    _trials.removeWhere((t) => t.date == d.date);
    _trials.insert(0, d);
  }

  @override
  Future<Uint8List> export({required bool csv}) async {
    final rows = [
      for (final l in _logs)
        {'dataset': 'action_logs', 'time': l.at.toUtc().toIso8601String(), 'title': l.title, 'detail': l.detail},
      for (final t in _trials)
        {
          'dataset': 'trial_days',
          'time': t.date.toIso8601String().substring(0, 10),
          'title': t.automationOn ? 'AUTOMATION_ON' : 'AUTOMATION_OFF',
          'detail': 'kWh ${t.kwh}, CDH ${t.cdh ?? 'not entered'}',
        },
    ];
    const note = 'SIMULATED DATA from WattPod Demo Mode. Not a measurement.';
    if (!csv) return utf8.encode(const JsonEncoder.withIndent('  ').convert({'note': note, 'rows': rows}));
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    return utf8.encode(
      '\uFEFFdataset,time,title,detail\r\n${q('note')},,${q(note)},\r\n${rows.map((r) => r.values.map(q).join(',')).join('\r\n')}\r\n',
    );
  }

  @override
  Future<void> deleteAccount() async => throw const AppError('Demo Mode has no account to delete.');
  @override
  Future<void> signOut() async {}

  @override
  void dispose() {
    _timer.cancel();
    _readings.close();
    _actions.close();
    _model.close();
  }
}
