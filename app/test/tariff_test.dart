import 'package:flutter_test/flutter_test.dart';
import 'package:wattpod/domain/tariff.dart';

DateTime myt(int y, int m, int d, int h, [int min = 0, int s = 0]) =>
    DateTime.utc(y, m, d, h, min, s).subtract(const Duration(hours: 8));

void main() {
  group('Stage 4 reference bills', () {
    test('A: 561.72 kWh', () => expect(standardBill(561.72).totalRM, 249.57));
    test('B: 620.00 kWh', () {
      final b = standardBill(620);
      expect(b.variableRM, 275.47);
      expect(b.retailRM, 10);
      expect(b.totalRM, 285.47);
    });
    test('C: 1,600.00 kWh', () {
      final b = standardBill(1600);
      expect(b.variableRM, 870.88);
      expect(b.totalRM, 880.88);
    });
  });

  test('retail charge starts just above 600.0 kWh', () {
    expect(standardBill(600).retailRM, 0);
    expect(standardBill(600).totalRM, 266.58);
    expect(standardBill(600).retailWaived, isTrue);
    expect(standardBill(600.1).retailRM, 10);
    expect(standardBill(600.1).kwhTo600, -0.1);
  });

  test('the higher rate covers every unit once above 1,500 kWh', () {
    expect(standardBill(1500).variableRM, 666.45);
    expect(standardBill(1500.1).variableRM, 816.50);
  });

  test('zero use costs nothing and AFA is added or refunded', () {
    expect(standardBill(0).totalRM, 0);
    expect(standardBill(500, afaSen: 1.5).afaRM, 7.5);
    expect(standardBill(500, afaSen: -2).totalRM, 212.15);
  });

  test('the total is rounded once, as in PRD 3.3', () {
    expect(standardBill(1, afaSen: 0.37).totalRM, 0.45); // 0.4443 + 0.0037; the rounded parts would give 0.44
  });

  test('just over the line, the display rounds to zero but the charge applies', () {
    final b = standardBill(600.04);
    expect(b.kwhTo600, 0);
    expect(b.retailWaived, isFalse);
  });

  test('ToU bill uses each band and the combined total for thresholds', () {
    final b = touBill(peakKwh: 200, offPeakKwh: 300);
    expect(b.variableRM, 217.33); // 200 x 0.4592 + 300 x 0.4183
    expect(b.retailRM, 0);
    expect(touBill(peakKwh: 301, offPeakKwh: 300).retailRM, 10);
    expect(touBill(peakKwh: 1000, offPeakKwh: 600).variableRM, 870.18); // 0.5592, 0.5183
  });

  group('ToU band in Malaysia time', () {
    // 23 Dec 2026 is a Wednesday, 26 Dec 2026 a Saturday.
    test('weekday edges', () {
      expect(bandAt(TariffMode.tou, myt(2026, 12, 23, 13, 59, 59)), Band.offPeak);
      expect(bandAt(TariffMode.tou, myt(2026, 12, 23, 14)), Band.peak);
      expect(bandAt(TariffMode.tou, myt(2026, 12, 23, 21, 59, 59)), Band.peak);
      expect(bandAt(TariffMode.tou, myt(2026, 12, 23, 22)), Band.offPeak);
    });
    test('Saturday afternoon is off-peak', () => expect(bandAt(TariffMode.tou, myt(2026, 12, 26, 15)), Band.offPeak));
    test(
      'early Monday in Malaysia is still Sunday in UTC',
      () => expect(bandAt(TariffMode.tou, myt(2026, 12, 21, 7)), Band.offPeak),
    );
    test('standard has no bands', () => expect(bandAt(TariffMode.standard, myt(2026, 12, 23, 15)), Band.standard));
  });

  test('badge rates are comparable across bands', () {
    expect(variableSen(Band.standard, 100), closeTo(44.43, 1e-9));
    expect(variableSen(Band.peak, 100), closeTo(45.92, 1e-9));
    expect(variableSen(Band.offPeak, 100), closeTo(41.83, 1e-9));
    expect(variableSen(Band.standard, 1600), closeTo(54.43, 1e-9));
  });

  test('month-end projection', () {
    expect(projectMonthEnd(280.86, 15, 30), closeTo(561.72, 1e-9));
    expect(projectMonthEnd(10, 0, 30), 0);
  });
}
