import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../data/config.dart';
import '../state/providers.dart';
import '../widgets/common.dart';
import 'shell.dart';

class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});
  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    final code = _code.text.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9-]{4,40}$').hasMatch(code)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Use the code printed on the pod, such as WATTPOD-G10-001.')));
      return;
    }
    setState(() => _busy = true);
    String? key;
    await attempt(context, () async => key = await ref.read(repoProvider).pairDevice(code));
    if (!mounted) return;
    setState(() => _busy = false);
    if (key == null) return;
    await showPodKey(context, code, key!);
    if (!mounted) return;
    ref
      ..invalidate(deviceProvider)
      ..invalidate(readingProvider)
      ..invalidate(actionsProvider)
      ..invalidate(modelProvider)
      ..invalidate(monthProvider)
      ..invalidate(rulesProvider)
      ..invalidate(hourProvider);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    header: const ScreenHeader('Pair your pod'),
    cards: [
      WCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Enter the code printed on the pod. You will get a key to put in its firmware.', style: T.body2),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Pod code', hintText: 'WATTPOD-G10-001'),
              onSubmitted: (_) => _pair(),
            ),
            const SizedBox(height: 16),
            PrimaryButton('Pair pod', onPressed: _pair, busy: _busy),
          ],
        ),
      ),
      WCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('No pod nearby?', style: T.label),
            const SizedBox(height: 6),
            Text('Demo Mode shows every screen with a simulated household.', style: T.body2),
            const SizedBox(height: 14),
            QuietButton('Open the demo', onPressed: () => ref.read(sessionProvider.notifier).setDemo(true)),
          ],
        ),
      ),
    ],
  );
}

Future<void> showPodKey(BuildContext context, String code, String key) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _KeyDialog(code: code, deviceKey: key),
);

class _KeyDialog extends StatelessWidget {
  const _KeyDialog({required this.code, required this.deviceKey});
  final String code, deviceKey;
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: C.surface,
    title: Text('Pod key', style: T.title),
    content: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Copy this into the firmware for $code. It is shown once. If you lose it, make a new one in Settings.',
            style: T.body2,
          ),
          const SizedBox(height: 14),
          SelectableText(deviceKey, style: T.body.copyWith(color: C.sky)),
          const SizedBox(height: 14),
          Text('Send readings to', style: T.caption),
          SelectableText('${Config.supabaseUrl}/functions/v1/ingest-telemetry', style: T.caption),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Clipboard.setData(ClipboardData(text: deviceKey)),
        child: const Text('Copy key'),
      ),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('I have saved it')),
    ],
  );
}
