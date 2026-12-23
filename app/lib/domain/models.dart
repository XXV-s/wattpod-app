import 'tariff.dart';

enum ControlState { idle, warning, switchedOff, fault }

enum OperatingMode { commissioning, steadyState, perCircuit }

enum Geofence { home, away, unknown }

enum Load { airConditioner, waterHeater }

/// The four core classes the on-device model can name. Everything else is residual.
enum Appliance {
  airConditioner('Air-Conditioner'),
  waterHeater('Water Heater'),
  kitchen('Kitchen'),
  lighting('Lighting');

  const Appliance(this.label);
  final String label;
}

class Reading {
  const Reading({
    required this.at,
    required this.b1,
    required this.b2,
    required this.b3,
    required this.main,
    required this.residual,
    this.present = true,
    this.state = ControlState.idle,
    this.acOn = true,
    this.b2On,
    this.faults = const {},
    this.faultLoads = const {},
    this.warningSince,
  });

  final DateTime at;
  final double b1, b2, b3, main, residual;
  final bool present, acOn;

  /// Null when the pod has not reported a second relay.
  final bool? b2On;
  final ControlState state;

  /// Any of `b1`, `b2`, `b3`, `main` whose sensor could not be read.
  final Set<String> faults;

  /// The loads that did not switch off. Only ever set in [ControlState.fault].
  final Set<Load> faultLoads;
  final DateTime? warningSince;

  double watts(Load l) => l == Load.airConditioner ? b1 : b2;
  bool isOn(Load l) => l == Load.airConditioner ? acOn : b2On ?? b2 >= 20;
}

class Profile {
  const Profile({
    this.tariff = TariffMode.standard,
    this.billingDay = 1,
    this.afaSen = 0,
    this.lat,
    this.lng,
    this.radiusM = 150,
    this.geofence = Geofence.home,
    this.consented = false,
    this.consentedAt,
  });
  final TariffMode tariff;
  final int billingDay, radiusM;
  final double afaSen;
  final double? lat, lng;
  final Geofence geofence;
  final bool consented;
  final DateTime? consentedAt;

  Profile copyWith({
    TariffMode? tariff,
    int? billingDay,
    double? afaSen,
    double? lat,
    double? lng,
    int? radiusM,
    Geofence? geofence,
    bool? consented,
    DateTime? consentedAt,
  }) => Profile(
    tariff: tariff ?? this.tariff,
    billingDay: billingDay ?? this.billingDay,
    afaSen: afaSen ?? this.afaSen,
    lat: lat ?? this.lat,
    lng: lng ?? this.lng,
    radiusM: radiusM ?? this.radiusM,
    geofence: geofence ?? this.geofence,
    consented: consented ?? this.consented,
    consentedAt: consentedAt ?? this.consentedAt,
  );
}

class Device {
  const Device({
    required this.id,
    required this.code,
    this.name = 'Home WattPod',
    this.mode = OperatingMode.commissioning,
    this.branches = const ['Air-Conditioner', 'Kitchen Ring', 'Lighting + Sockets'],
  });
  final String id, code, name;
  final OperatingMode mode;
  final List<String> branches;
}

class Rules {
  const Rules({
    this.vacancy = true,
    this.timeoutMin = 15,
    this.graceSec = 60,
    this.peakAdvisory = true,
    this.standby = false,
    this.standbyW = 15,
  });
  final bool vacancy, peakAdvisory, standby;
  final int timeoutMin, graceSec;
  final double standbyW;

  Rules copyWith({bool? vacancy, int? timeoutMin, int? graceSec, bool? peakAdvisory, bool? standby}) => Rules(
    vacancy: vacancy ?? this.vacancy,
    timeoutMin: timeoutMin ?? this.timeoutMin,
    graceSec: graceSec ?? this.graceSec,
    peakAdvisory: peakAdvisory ?? this.peakAdvisory,
    standby: standby ?? this.standby,
    standbyW: standbyW,
  );
}

class ModelStatus {
  const ModelStatus({
    this.f1 = const {},
    this.overallF1 = 0,
    this.retiredAt,
    this.drift = false,
    this.mode = OperatingMode.commissioning,
  });
  final Map<Appliance, double> f1;
  final double overallF1;
  final DateTime? retiredAt;
  final bool drift;
  final OperatingMode mode;
}

class MonthSummary {
  const MonthSummary({
    required this.kwh,
    this.peakKwh = 0,
    this.offPeakKwh = 0,
    required this.daysElapsed,
    required this.daysInCycle,
  });
  final double kwh, peakKwh, offPeakKwh, daysElapsed;
  final int daysInCycle;

  Bill billSoFar(Profile p) => _bill(p, 1);

  Bill projectedBill(Profile p) => _bill(p, kwh <= 0 ? 1 : projectMonthEnd(kwh, daysElapsed, daysInCycle) / kwh);

  /// Under a day of data can swing wildly, so the app labels it as early.
  bool get isEarly => daysElapsed < 1;

  Bill _bill(Profile p, double scale) => p.tariff == TariffMode.standard
      ? standardBill(kwh * scale, afaSen: p.afaSen)
      : touBill(peakKwh: peakKwh * scale, offPeakKwh: offPeakKwh * scale, afaSen: p.afaSen);
}

enum Span {
  day('Day'),
  week('7D'),
  month('Month'),
  year('13M');

  const Span(this.label);
  final String label;
}

/// Measured energy for a period, split two ways. Both splits add up to [total].
class Usage {
  const Usage({
    required this.total,
    required this.byAppliance,
    required this.residual,
    required this.byBranch,
    required this.branchResidual,
  });
  final double total, residual, branchResidual;
  final Map<Appliance, double> byAppliance;
  final List<double> byBranch;
}

enum LogKind { autoOff, userOverride, manual, standby, drift, fault }

class ActionLog {
  const ActionLog({required this.at, required this.kind, required this.title, this.detail = ''});
  final DateTime at;
  final LogKind kind;
  final String title, detail;
}

class TrialDay {
  const TrialDay({required this.date, required this.automationOn, this.kwh = 0, this.cdh});
  final DateTime date;
  final bool automationOn;
  final double kwh;
  final double? cdh;
}

enum PodCommand { acOn, acOff, b2On, b2Off, cancelWarning, reset }

/// How a command ended. [noReply] means the pod never confirmed it.
enum CommandOutcome { done, verifiedOff, failed, noReply }
