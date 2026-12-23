import 'package:flutter_test/flutter_test.dart';
import 'package:wattpod/domain/honesty.dart';
import 'package:wattpod/domain/models.dart';
import 'package:wattpod/domain/tariff.dart';

const usage = Usage(
  total: 100,
  byAppliance: {Appliance.airConditioner: 50, Appliance.waterHeater: 20, Appliance.kitchen: 15, Appliance.lighting: 10},
  residual: 5,
  byBranch: [50, 35, 10],
  branchResidual: 5,
);
const branches = ['AC', 'Kitchen', 'Lights'];

ModelStatus model(double lighting, [OperatingMode mode = OperatingMode.steadyState]) => ModelStatus(
  mode: mode,
  f1: {
    Appliance.airConditioner: 0.93,
    Appliance.waterHeater: 0.9,
    Appliance.kitchen: 0.85,
    Appliance.lighting: lighting,
  },
);

void main() {
  test('a class below 0.85 is moved into the residual', () {
    final s = honestSlices(usage, model(0.84), branches);
    expect(s.map((e) => e.label), ['Air-Conditioner', 'Water Heater', 'Kitchen', residualLabel]);
    expect(s.last.kwh, 15);
    expect(s.last.isResidual, isTrue);
  });

  test('exactly 0.85 is trusted', () => expect(honestSlices(usage, model(0.85), branches).length, 5));

  test('an unknown score is not trusted', () {
    final s = honestSlices(usage, const ModelStatus(mode: OperatingMode.steadyState), branches);
    expect(s.single.kwh, 100);
  });

  test('energy is never lost or invented', () {
    for (final m in [
      model(0.5),
      model(0.9),
      model(0.9, OperatingMode.perCircuit),
      model(0, OperatingMode.commissioning),
    ]) {
      expect(honestSlices(usage, m, branches).fold(0.0, (a, s) => a + s.kwh), closeTo(100, 1e-9));
    }
  });

  test('without a trusted model, circuits are shown', () {
    expect(honestSlices(usage, model(0.9, OperatingMode.perCircuit), branches).map((e) => e.label), [
      'AC',
      'Kitchen',
      'Lights',
      residualLabel,
    ]);
  });

  test('month summary projects both tariff modes', () {
    const m = MonthSummary(kwh: 280.86, peakKwh: 80.86, offPeakKwh: 200, daysElapsed: 15, daysInCycle: 30);
    expect(m.projectedBill(const Profile()).totalRM, 249.57);
    expect(m.projectedBill(const Profile(tariff: TariffMode.tou)).kwh, closeTo(561.72, 1e-9));
    const none = MonthSummary(kwh: 0, daysElapsed: 0, daysInCycle: 30);
    expect(none.projectedBill(const Profile()).totalRM, 0);
  });
}
