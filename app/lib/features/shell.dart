import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../state/location.dart';
import '../state/providers.dart';
import '../widgets/common.dart';
import 'breakdown.dart';
import 'control.dart';
import 'pairing.dart';
import 'settings.dart';
import 'today.dart';

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    ref.watch(locationProvider); // Keeps Home/Away current while the app is open.
    final device = ref.watch(deviceProvider);
    final unpaired = device.hasValue && device.value == null;
    void go(int i) => setState(() => _tab = i);
    // Each tab settles into place instead of snapping in.
    final page = TweenAnimationBuilder(
      key: ValueKey(_tab),
      tween: Tween<double>(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: child),
      ),
      child: switch (_tab) {
        3 => const SettingsScreen(),
        _ when unpaired => const PairingScreen(),
        0 => const TodayScreen(),
        1 => const BreakdownScreen(),
        _ => const ControlScreen(),
      },
    );
    if (MediaQuery.sizeOf(context).width >= wideAt) {
      return Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch, // a short page still starts at the top
          children: [
            SideRail(index: _tab, onTap: go),
            Expanded(child: page),
          ],
        ),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: page),
          // Content fades out before it reaches the bar, so no half-hidden text shows around it.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 112 + MediaQuery.paddingOf(context).bottom,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x000E1117), C.canvas],
                    stops: [0, 0.6],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
            child: Center(
              child: PillNav(index: _tab, onTap: go),
            ),
          ),
        ],
      ),
    );
  }
}

const _items = [
  (Icons.home_outlined, 'Today'),
  (Icons.donut_large_outlined, 'Breakdown'),
  (Icons.tune, 'Control'),
  (Icons.shield_outlined, 'Settings'),
];

/// Wide windows have room beside the content, so nothing needs to float over it.
class SideRail extends StatelessWidget {
  const SideRail({super.key, required this.index, required this.onTap});
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => SafeArea(
    right: false,
    child: SizedBox(
      width: 208,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 28, 0, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 28),
              child: Text('WattPod', style: T.title),
            ),
            for (final (i, (icon, label)) in _items.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Tappable(
                  selected: i == index,
                  onTap: () => onTap(i),
                  child: Ink(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    decoration: BoxDecoration(
                      color: i == index ? C.elevated : null,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      children: [
                        Icon(icon, size: 20, color: i == index ? C.sky : C.text2),
                        const SizedBox(width: 12),
                        Text(label, style: T.label.copyWith(color: i == index ? C.text : C.text2)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class PillNav extends StatelessWidget {
  const PillNav({super.key, required this.index, required this.onTap});
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 440),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            color: C.navGlass,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: C.hairline),
          ),
          child: Row(
            children: [
              for (final (i, (icon, label)) in _items.indexed)
                Expanded(
                  child: Tappable(
                    selected: i == index,
                    onTap: () => onTap(i),
                    child: SizedBox.expand(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(icon, size: 22, color: i == index ? C.sky : C.text2),
                          const SizedBox(height: 3),
                          Text(label, style: T.caption.copyWith(fontSize: 11, color: i == index ? C.sky : C.text2)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Title row shared by every tab.
class ScreenHeader extends ConsumerWidget {
  const ScreenHeader(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    children: [
      Expanded(
        child: Semantics(headingLevel: 1, child: Text(title, style: T.title)),
      ),
      if (ref.watch(repoProvider).isDemo)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: C.caution, borderRadius: BorderRadius.circular(999)),
          child: Text(
            'DEMO',
            style: T.eyebrow.copyWith(color: C.canvas),
            semanticsLabel: 'Demo mode, simulated data',
          ),
        ),
    ],
  );
}
