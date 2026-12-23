import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/theme.dart';
import 'data/config.dart';
import 'features/auth_consent.dart';
import 'features/shell.dart';
import 'features/warning_overlay.dart';
import 'state/providers.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  trackKeyboardUse();
  LicenseRegistry.addLicense(() async* {
    for (final font in ['Fraunces', 'Inter']) {
      yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString('fonts/$font-OFL.txt'));
    }
  });
  // Browsers hide Flutter's text from screen readers until this is on.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  if (Config.hasBackend) {
    await Supabase.initialize(url: Config.supabaseUrl, publishableKey: Config.supabaseKey);
  }
  final prefs = await SharedPreferences.getInstance();
  runApp(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const WattPodApp()));
}

class WattPodApp extends StatelessWidget {
  const WattPodApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'WattPod',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    home: const Gate(),
    // Above the navigator, so no page, sheet, dialog or message can cover the warning.
    builder: (_, page) => Stack(
      children: [
        Positioned.fill(child: page!),
        const Positioned.fill(child: WarningLayer()),
      ],
    ),
  );
}

/// Sign in, then consent, then the app. There is no way past consent without ticking the box.
class Gate extends ConsumerWidget {
  const Gate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sessionProvider) == null) return const AuthScreen();
    final profile = ref.watch(profileProvider);
    if (profile.hasValue) return profile.requireValue.consented ? const Shell() : const ConsentScreen();
    return LoadingGate(error: profile.error);
  }
}
