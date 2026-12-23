/// TNB RP4 domestic tariff, effective 1 July 2025 (PRD section 3).
library;

enum TariffMode { standard, tou }

enum Band { standard, peak, offPeak }

const retailCliffKwh = 600.0;
const highUseKwh = 1500.0;
const retailChargeRM = 10.0;

const _capacitySen = 4.55;
const _networkSen = 12.85;
const _energySen = {Band.standard: 27.03, Band.peak: 28.52, Band.offPeak: 24.43};
const _highUseExtraSen = 10.0;

/// Energy, capacity and network together, in sen per kWh. Above 1,500 kWh the
/// higher rate applies to every unit in the month, as PRD Scenario C has it.
double variableSen(Band band, double monthKwh) =>
    _energySen[band]! + _capacitySen + _networkSen + (monthKwh > highUseKwh ? _highUseExtraSen : 0);

class Bill {
  const Bill({
    required this.kwh,
    required this.variableRM,
    required this.retailRM,
    required this.afaRM,
    required this.totalRM,
  });

  /// The total is rounded once, from the exact parts, so it can differ by a sen from the rounded parts added up.
  final double kwh, variableRM, retailRM, afaRM, totalRM;
  bool get retailWaived => retailRM == 0;

  /// Positive below the 600 kWh line, negative above it. Rounded for display: use [retailWaived] to decide which side.
  double get kwhTo600 => _round(retailCliffKwh - kwh, 1);
}

Bill standardBill(double kwh, {double afaSen = 0}) => _bill({Band.standard: kwh}, afaSen);

Bill touBill({required double peakKwh, required double offPeakKwh, double afaSen = 0}) =>
    _bill({Band.peak: peakKwh, Band.offPeak: offPeakKwh}, afaSen);

Bill _bill(Map<Band, double> use, double afaSen) {
  final total = use.values.fold(0.0, (a, b) => a + b);
  final sen = use.entries.fold(0.0, (a, e) => a + e.value * variableSen(e.key, total));
  final retail = total <= retailCliffKwh ? 0.0 : retailChargeRM;
  return Bill(
    kwh: total,
    variableRM: _round(sen / 100, 2),
    retailRM: retail,
    afaRM: _round(total * afaSen / 100, 2),
    totalRM: _round((sen + total * afaSen) / 100 + retail, 2),
  );
}

/// Peak is Monday to Friday, 14:00 to 22:00, always in Malaysia time (UTC+8, no daylight saving).
Band bandAt(TariffMode mode, DateTime at) {
  if (mode == TariffMode.standard) return Band.standard;
  final my = malaysiaTime(at);
  return my.weekday <= DateTime.friday && my.hour >= 14 && my.hour < 22 ? Band.peak : Band.offPeak;
}

/// Wall-clock Malaysia time, whatever time zone the phone is set to.
DateTime malaysiaTime(DateTime at) => at.toUtc().add(const Duration(hours: 8));

double projectMonthEnd(double kwhSoFar, double daysElapsed, int daysInMonth) =>
    daysElapsed <= 0 ? 0 : kwhSoFar / daysElapsed * daysInMonth;

double _round(double v, int places) {
  final f = places == 2 ? 100 : 10;
  // The tiny nudge stops 1.005-style values from rounding down because of binary fractions.
  return (v * f + (v < 0 ? -1e-9 : 1e-9)).round() / f;
}
