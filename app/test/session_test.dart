import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wattpod/state/providers.dart';

void main() {
  test('closing a household never leaves the screens on it without one', () async {
    SharedPreferences.setMockInitialValues({'demo_mode': true});
    final c = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(await SharedPreferences.getInstance())],
      retry: (_, _) => null,
    );
    addTearDown(c.dispose);
    var refetches = 0;
    c.listen(repoProvider, (_, _) => refetches++);
    final repo = c.read(repoProvider);

    await c.read(sessionProvider.notifier).signOut();
    expect(c.read(sessionProvider), isNull);
    expect(c.read(repoProvider), same(repo)); // the screens are removed on the next frame
    expect(refetches, 0); // and nothing is fetched with a login that has gone

    await c.read(sessionProvider.notifier).setDemo(true);
    expect(c.read(repoProvider), isNot(same(repo)));
    expect(c.read(repoProvider), same(c.read(sessionProvider)));
  });
}
