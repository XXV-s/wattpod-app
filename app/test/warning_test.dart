import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wattpod/data/demo_repository.dart';
import 'package:wattpod/domain/models.dart';
import 'package:wattpod/main.dart';
import 'package:wattpod/state/providers.dart';
import 'package:wattpod/widgets/common.dart';

void main() {
  test('a failed heater switch-off blames only the heater', () async {
    final d = DemoRepository(consented: true)..failSwitchOff = true;
    addTearDown(d.dispose);
    expect(await d.send(PodCommand.b2Off), CommandOutcome.failed);
    expect((await d.readings().first).faultLoads, {Load.waterHeater});
    await d.send(PodCommand.acOff);
    expect((await d.readings().first).faultLoads, {Load.waterHeater, Load.airConditioner});
    await d.send(PodCommand.reset);
    expect((await d.readings().first).faultLoads, isEmpty);
  });

  testWidgets('the warning covers sheets and pages, not only tabs', (tester) async {
    SharedPreferences.setMockInitialValues({'demo_mode': true, 'demo_consent': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const WattPodApp()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('another page'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final c = ProviderScope.containerOf(tester.element(find.text('another page')));
    (c.read(repoProvider) as DemoRepository).triggerWarning();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Keep On (Cancel)')); // fails if anything covers it
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Keep On (Cancel)'), findsNothing);
    c.read(repoProvider).dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the cliff label stays on one line however far left the notch is', (tester) async {
    for (final notch in [0.0001, 0.19, 0.75, 1.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 320,
              child: ContributorBar(
                label: 'Projected use',
                value: '1',
                fraction: 1,
                color: Colors.white,
                notch: notch,
                notchLabel: 'RM 10 cliff',
              ),
            ),
          ),
        ),
      );
      final label = tester.getRect(find.text('RM 10 cliff')), bar = tester.getRect(find.byType(ContributorBar));
      expect(label.height, lessThan(24), reason: 'notch $notch');
      expect(label.left >= bar.left && label.right <= bar.right, isTrue, reason: 'notch $notch');
    }
  });
}
