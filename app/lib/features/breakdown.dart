import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../domain/honesty.dart';
import '../domain/models.dart';
import '../state/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'shell.dart';
import 'today.dart' show residualInfo;

class BreakdownScreen extends ConsumerStatefulWidget {
  const BreakdownScreen({super.key});
  @override
  ConsumerState<BreakdownScreen> createState() => _BreakdownScreenState();
}

class _BreakdownScreenState extends ConsumerState<BreakdownScreen> {
  Span _span = Span.month;

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(modelProvider).value ?? const ModelStatus();
    final branches = ref.watch(deviceProvider).value?.branches ?? const Device(id: '', code: '').branches;
    final profile = ref.watch(profileProvider).value ?? const Profile();
    final projected = ref.watch(monthProvider).value?.projectedBill(profile);
    // The average variable rate this household is heading for. Standard rate until there is data.
    final rate = projected == null || projected.kwh <= 0 ? 0.4443 : projected.variableRM / projected.kwh;
    final usage = ref.watch(usageProvider(_span));

    Color color(Slice s) => s.isResidual ? C.residual : C.series[s.index];
    Widget withSlices(Widget Function(Usage, List<Slice>) build) => Loaded(
      value: usage,
      onRetry: () => ref.invalidate(usageProvider(_span)),
      builder: (u) => build(u, honestSlices(u, model, branches)),
    );

    return PageFrame(
      header: Column(
        children: [
          const ScreenHeader('Where It Went'),
          const SizedBox(height: 16),
          Segmented(
            options: {for (final s in Span.values) s: s.label},
            value: _span,
            onChanged: (s) => setState(() => _span = s),
          ),
          const SizedBox(height: 14),
          _ModeCard(model),
          if (model.drift)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: WCard(
                tint: C.caution,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.trending_up, color: C.caution),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Unattributed power rose above threshold — new appliance detected. Re-clip branch CTs to re-commission.',
                        style: T.body,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      cards: [
        WCard(
          child: withSlices(
            (u, slices) => Column(
              children: [
                const SizedBox(height: 6),
                DonutRing(
                  key: ValueKey(_span),
                  parts: [for (final s in slices) (s.kwh, color(s))],
                  child: Column(
                    children: [
                      Text(grouped(u.total, 1), style: T.hero),
                      Text('kWh', style: T.caption),
                      const SizedBox(height: 6),
                      Text('≈ ${rm(u.total * rate)}', style: T.body2),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Energy cost only, before the retail charge and AFA.',
                  style: T.caption,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        WCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Eyebrow(model.mode == OperatingMode.steadyState ? 'By appliance' : 'By circuit'),
              const SizedBox(height: 16),
              withSlices(
                (u, slices) => Column(
                  children: [
                    for (final (i, s) in slices.indexed)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ContributorBar(
                              label: s.label,
                              value: percent(s.kwh, u.total),
                              fraction: u.total <= 0 ? 0 : s.kwh / u.total,
                              color: color(s),
                              info: s.isResidual ? residualInfo : null,
                            ),
                            const SizedBox(height: 6),
                            Text('${kwh(s.kwh)}  ·  ${rm(s.kwh * rate)}', style: T.caption),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _ConfidenceCard(model),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard(this.m);
  final ModelStatus m;
  @override
  Widget build(BuildContext context) {
    final (name, text) = switch (m.mode) {
      OperatingMode.steadyState => (
        'NILM Steady-State · F1 ${m.overallF1.toStringAsFixed(2)}',
        'Disaggregated from the mains sensor alone${m.retiredAt == null ? '' : ' · Branch sensors retired on ${dayMonth(m.retiredAt!)}'}'
            ' · Model\u00A0F1\u00A0${m.overallF1.toStringAsFixed(2)}',
      ),
      OperatingMode.commissioning => (
        'Commissioning',
        'Self-labelling commissioning active — branch sensors are training the on-device model.',
      ),
      OperatingMode.perCircuit => ('Per-Circuit Fallback', 'Per-circuit metering mode active (Gate 2 fallback).'),
    };
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pill(name, color: C.text),
          const SizedBox(height: 10),
          Text(text, style: T.body2),
        ],
      ),
    );
  }
}

class _ConfidenceCard extends StatelessWidget {
  const _ConfidenceCard(this.m);
  final ModelStatus m;
  @override
  Widget build(BuildContext context) => WCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Eyebrow('Model confidence (F1)'),
        const SizedBox(height: 16),
        if (m.mode == OperatingMode.perCircuit)
          Text(
            'The appliance model is off, so there is no score to show. Your circuits are metered directly.',
            style: T.body2,
          )
        else ...[
          for (final a in Appliance.values)
            Padding(padding: const EdgeInsets.only(bottom: 20), child: _score(a, m.f1[a] ?? 0)),
          Text('Classes below 0.85 are reported as residual, not guessed.', style: T.caption),
        ],
      ],
    ),
  );

  Widget _score(Appliance a, double f1) {
    final good = f1 >= f1Target;
    final color = good ? C.optimal : C.caution;
    return ContributorBar(
      label: a.label,
      value: f1 == 0 ? 'Not scored' : f1.toStringAsFixed(2),
      tag: good
          ? 'Optimal'
          : f1 == 0
          ? null
          : 'Reported as Residual',
      tagColor: color,
      fraction: f1,
      color: color,
      notch: f1Target,
    );
  }
}
