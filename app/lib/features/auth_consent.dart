import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../data/config.dart';
import '../state/providers.dart';
import '../widgets/common.dart';

class _Twilight extends StatelessWidget {
  const _Twilight({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Container(
          height: 420,
          decoration: const BoxDecoration(
            gradient: RadialGradient(center: Alignment.topCenter, radius: 1.1, colors: C.heroCalm, stops: [0, 0.55, 1]),
          ),
        ),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: child),
            ),
          ),
        ),
      ],
    ),
  );
}

class LoadingGate extends ConsumerWidget {
  const LoadingGate({super.key, this.error});
  final Object? error;
  @override
  Widget build(BuildContext context, WidgetRef ref) => _Twilight(
    child: error == null
        ? const Center(child: CircularProgressIndicator())
        : WCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Could not open your account', style: T.title),
                const SizedBox(height: 8),
                Text('$error', style: T.body2),
                const SizedBox(height: 20),
                PrimaryButton('Try again', onPressed: () => ref.invalidate(profileProvider)),
                const SizedBox(height: 10),
                QuietButton('Use the demo', onPressed: () => ref.read(sessionProvider.notifier).setDemo(true)),
              ],
            ),
          ),
  );
}

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});
  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController(), _password = TextEditingController();
  bool _create = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).signIn(_email.text.trim(), _password.text, create: _create);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Twilight(
    child: Column(
      children: [
        Semantics(headingLevel: 1, child: Text('WattPod', style: T.hero)),
        const SizedBox(height: 6),
        Text('Know where your power goes', style: T.body2),
        const SizedBox(height: 32),
        if (Config.hasBackend) ...[
          WCard(
            child: Form(
              key: _form,
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Segmented(
                      options: const {false: 'Sign in', true: 'Create account'},
                      value: _create,
                      onChanged: (v) => setState(() {
                        _create = v;
                        _error = null;
                      }),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _email,
                      decoration: const InputDecoration(labelText: 'Email'),
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      textInputAction: TextInputAction.next,
                      validator: (v) =>
                          RegExp(r'^\S+@\S+\.\S+$').hasMatch(v?.trim() ?? '') ? null : 'Enter your email address',
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      decoration: const InputDecoration(labelText: 'Password'),
                      obscureText: true,
                      autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
                      onFieldSubmitted: (_) => _submit(),
                      validator: (v) => (v?.length ?? 0) >= 8 ? null : 'Use at least 8 characters',
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error!, style: T.body.copyWith(color: C.alert)),
                      ),
                    const SizedBox(height: 20),
                    PrimaryButton(_create ? 'Create account' : 'Sign in', onPressed: _submit, busy: _busy),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Text(
          'Try the app with a simulated household. No account or pod needed.',
          style: T.body2,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        QuietButton('Open the demo', onPressed: () => ref.read(sessionProvider.notifier).setDemo(true)),
      ],
    ),
  );
}

/// The PDPA notice, shown in full at the gate and again from Settings.
class PrivacyNotice extends StatelessWidget {
  const PrivacyNotice({super.key});

  static const _points = [
    (
      Icons.memory,
      'Worked out on the pod',
      'WattPod measures electrical power and performs on-device appliance-level inference (Air-Conditioner, Water Heater, '
          'Kitchen, Lighting). Raw electrical waveforms and raw radar data never leave your home.',
    ),
    (
      Icons.schedule,
      'Kept only as long as needed',
      'One-second readings are deleted after 7 days. 15-minute summaries are deleted after 13 months.',
    ),
    (
      Icons.public,
      'Stored in Singapore',
      'Kept in the ap-southeast-1 region. No third-party analytics, no ad trackers and no data sales.',
    ),
    (
      Icons.person_outline,
      'Someone is responsible',
      'The project Data Protection Officer is Talal Hashem. A breach is reported within 72 hours. '
          'You can export or delete everything from Settings at any time.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (icon, title, text) in _points)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: WCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22, color: C.sky),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: T.label),
                      const SizedBox(height: 4),
                      Text(text, style: T.body2),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class ConsentScreen extends ConsumerStatefulWidget {
  const ConsentScreen({super.key});
  @override
  ConsumerState<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends ConsumerState<ConsentScreen> {
  bool _ticked = false, _busy = false;

  Future<void> _accept() async {
    setState(() => _busy = true);
    final profile = ref.read(profileProvider).requireValue;
    await attempt(
      context,
      () => ref.read(profileProvider.notifier).save(profile.copyWith(consented: true, consentedAt: DateTime.now())),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => _Twilight(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Eyebrow('PDPA 2024 privacy notice'),
        const SizedBox(height: 8),
        Semantics(headingLevel: 1, child: Text('Your power, your data', style: T.title)),
        const SizedBox(height: 16),
        const PrivacyNotice(),
        CheckboxListTile(
          value: _ticked,
          onChanged: (v) => setState(() => _ticked = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          activeColor: C.sky,
          checkColor: C.canvas,
          title: Text('I understand and consent', style: T.label),
        ),
        const SizedBox(height: 12),
        PrimaryButton('Accept & Continue', onPressed: _ticked ? _accept : null, busy: _busy),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => attempt(context, ref.read(sessionProvider.notifier).signOut),
          child: Text('Not now', style: T.body2),
        ),
      ],
    ),
  );
}
