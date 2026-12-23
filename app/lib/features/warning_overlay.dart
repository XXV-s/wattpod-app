import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../domain/models.dart';
import '../state/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';

/// Shows the warning over the whole app, once someone is signed in and has consented.
class WarningLayer extends ConsumerWidget {
  const WarningLayer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sessionProvider) == null || !(ref.watch(profileProvider).value?.consented ?? false)) {
      return const SizedBox.shrink();
    }
    return const Material(type: MaterialType.transparency, child: WarningOverlay());
  }
}

/// The 60-second vacancy warning. It sits above everything for as long as the
/// pod reports WARNING, and only goes away when the pod itself says so.
class WarningOverlay extends ConsumerStatefulWidget {
  const WarningOverlay({super.key});
  @override
  ConsumerState<WarningOverlay> createState() => _WarningOverlayState();
}

class _WarningOverlayState extends ConsumerState<WarningOverlay> {
  DateTime? _allowed; // The warning the person chose to let run.
  bool _busy = false;
  String? _problem;

  Future<void> _keepOn() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    CommandOutcome? outcome;
    String? error;
    try {
      outcome = await ref.read(repoProvider).send(PodCommand.cancelWarning);
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (outcome == null || outcome == CommandOutcome.noReply || outcome == CommandOutcome.failed) {
        _problem = '${error ?? 'The pod has not confirmed.'} Press the button on the pod to keep it on.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = ref.watch(readingProvider).value;
    if (r == null || r.state != ControlState.warning || r.warningSince == null || !ref.watch(onlineProvider)) {
      return const SizedBox.shrink();
    }
    final rules = ref.watch(rulesProvider).value ?? const Rules();
    // Both times come from the pod's readings, so a wrong phone clock cannot skew the countdown.
    final left = (rules.graceSec - r.at.difference(r.warningSince!).inSeconds).clamp(0, rules.graceSec);

    if (_allowed == r.warningSince) {
      return Align(
        alignment: Alignment.topCenter,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Material(
                color: const Color(0xFF431D22),
                borderRadius: BorderRadius.circular(22),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(child: Text('Air-Conditioner turning off in $left s', style: T.label)),
                      TextButton(onPressed: _busy ? null : _keepOn, child: const Text('Keep On')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        const ModalBarrier(color: Color(0xB3000000), dismissible: false),
        Align(
          alignment: Alignment.bottomCenter,
          child: TweenAnimationBuilder(
            tween: Tween<double>(begin: 1, end: 0),
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
            curve: Curves.easeOutBack,
            builder: (_, v, child) => Transform.translate(offset: Offset(0, 24 + 220 * v), child: child),
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 560),
                width: double.infinity,
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  gradient: RadialGradient(
                    center: Alignment.topCenter,
                    radius: 1.2,
                    colors: [Color(0xFF6B2A30), Color(0xFF2A171B)],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    // The last 24 px sit below the screen, so the spring never lifts the sheet off the edge.
                    padding: const EdgeInsets.fromLTRB(24, 32, 24, 44),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ProgressRing(
                          fraction: left / rules.graceSec,
                          color: C.alert,
                          size: 150,
                          stroke: 8,
                          child: Text('$left s', style: T.hero),
                        ),
                        const SizedBox(height: 24),
                        // Breaks evenly on a phone instead of leaving one word behind.
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 480 ? 250 : 480),
                          child: Text('Air-Conditioner turning off soon', style: T.title, textAlign: TextAlign.center),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Room empty ${rules.timeoutMin} min  ·  Phone away',
                          style: T.body,
                          textAlign: TextAlign.center,
                        ),
                        if (_problem != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text(
                              _problem!,
                              style: T.body.copyWith(color: C.caution),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        const SizedBox(height: 26),
                        PrimaryButton('Keep On (Cancel)', onPressed: _keepOn, busy: _busy),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: () => setState(() => _allowed = r.warningSince),
                          child: Text('Allow Auto-Off', style: T.body),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
