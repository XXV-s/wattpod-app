import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../domain/models.dart';
import '../domain/tariff.dart';
import '../state/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'shell.dart';

const residualInfo =
    'Power WattPod cannot confidently match to an appliance. It is shown here instead of being guessed.';

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});
  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  final _hero = GlobalKey(), _bill = GlobalKey();

  void _show(GlobalKey k) => Scrollable.ensureVisible(
    k.currentContext!,
    duration: const Duration(milliseconds: 500),
    curve: Curves.easeOutCubic,
    alignment: 0.05,
  );

  @override
  Widget build(BuildContext context) => PageFrame(
    header: Column(
      children: [
        const _TodayHeader(),
        const SizedBox(height: 18),
        _Vitals(onHero: () => _show(_hero), onBill: () => _show(_bill)),
      ],
    ),
    cards: [
      _Hero(key: _hero),
      WCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Eyebrow('Last 60 minutes'),
            const SizedBox(height: 10),
            SplineChart(points: ref.watch(hourProvider)),
          ],
        ),
      ),
      _MonthCard(key: _bill),
      const _CircuitsCard(),
    ],
  );
}

class _TodayHeader extends ConsumerWidget {
  const _TodayHeader();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider);
    final last = ref.watch(readingProvider).value?.at;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ScreenHeader('Today'),
        const SizedBox(height: 6),
        Row(
          children: [
            LiveDot(online: online),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                online
                    ? 'Live  ·  ${dayMonth(DateTime.now())}'
                    : last == null
                    ? 'Waiting for the pod'
                    : 'Pod offline  ·  last seen ${when(last, DateTime.now())}',
                style: T.caption,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Vitals extends ConsumerWidget {
  const _Vitals({required this.onHero, required this.onBill});
  final VoidCallback onHero, onBill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = ref.watch(readingProvider).value;
    final p = ref.watch(profileProvider).value ?? const Profile();
    final bill = ref.watch(monthProvider).value?.projectedBill(p);
    final gap = bill?.kwhTo600;
    final gapColor = gap == null
        ? C.text2
        : !bill!.retailWaived
        ? C.alert
        : gap < 60
        ? C.caution
        : C.optimal;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Vital('Live', r == null ? '–' : watts(r.main), Icons.bolt, C.sky, (r?.main ?? 0) / 4000, onHero),
        _Vital(
          'Bill',
          bill == null ? '–' : 'RM ${bill.totalRM.round()}',
          Icons.receipt_long_outlined,
          C.sky,
          (bill?.totalRM ?? 0) / 400,
          onBill,
        ),
        _Vital(
          gap == null
              ? 'Cliff'
              : bill!.retailWaived
              ? 'Below cliff'
              : 'Over cliff',
          gap == null
              ? '–'
              : bill!.retailWaived
              ? '${gap.round()} kWh'
              : '${gap.abs().round()} kWh',
          Icons.stairs_outlined,
          gapColor,
          (bill?.kwh ?? 0) / retailCliffKwh,
          onBill,
        ),
        _Vital(
          p.geofence == Geofence.away
              ? 'Away'
              : p.geofence == Geofence.home
              ? 'Home'
              : 'Unknown',
          r == null
              ? '–'
              : r.present
              ? 'Occupied'
              : 'Vacant',
          r?.present ?? true ? Icons.person_outline : Icons.person_off_outlined,
          r?.present ?? true ? C.optimal : C.text2,
          r?.present ?? true ? 1 : 0,
          onHero,
        ),
      ],
    );
  }
}

class _Vital extends StatelessWidget {
  const _Vital(this.name, this.value, this.icon, this.color, this.fraction, this.onTap);
  final String name, value;
  final IconData icon;
  final Color color;
  final double fraction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Tappable(
      radius: 22,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            ProgressRing(
              fraction: fraction,
              color: color,
              size: 54,
              stroke: 3,
              child: Icon(icon, size: 21, color: color),
            ),
            const SizedBox(height: 6),
            FittedBox(child: Text(value, style: T.label)),
            Text(name, style: T.caption, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}

/// The number leads and its unit follows quietly.
class _Power extends StatelessWidget {
  const _Power(this.w, this.color);
  final double? w;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final [number, ...unit] = (w == null ? '–' : watts(w!)).split(' ');
    return Text.rich(
      TextSpan(
        text: number,
        children: [
          for (final u in unit)
            TextSpan(
              text: ' $u',
              style: T.title.copyWith(color: C.text2),
            ),
        ],
      ),
      style: T.hero.copyWith(color: color),
    );
  }
}

class _Hero extends ConsumerWidget {
  const _Hero({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = ref.watch(readingProvider).value;
    final p = ref.watch(profileProvider).value ?? const Profile();
    final m = ref.watch(monthProvider).value;
    final online = ref.watch(onlineProvider);
    final bill = m?.projectedBill(p);
    final band = bandAt(p.tariff, DateTime.now());
    final bandName = switch (band) {
      Band.standard => 'STANDARD',
      Band.peak => 'PEAK',
      Band.offPeak => 'OFF-PEAK',
    };
    final sen = variableSen(band, bill?.kwh ?? 0).toStringAsFixed(2);
    final (verdict, line) = _words(r, bill, online);
    final color = switch (ref.watch(moodProvider)) {
      Mood.calm => C.sky,
      Mood.caution => C.caution,
      Mood.alert => C.alert,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        children: [
          ProgressRing(
            fraction: online ? (r?.main ?? 0) / 4000 : 0,
            color: color,
            size: 214,
            stroke: 7,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Power(r?.main, online ? C.text : C.text2),
                const SizedBox(height: 2),
                Text(online ? 'right now' : 'last reading', style: T.caption),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Pill('$bandName  ·  $sen sen', color: band == Band.peak ? C.caution : C.text),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              Pill(r?.present ?? true ? 'Room Occupied' : 'Vacant', icon: Icons.sensors),
              Pill(switch (p.geofence) {
                Geofence.home => 'Home',
                Geofence.away => 'Away',
                Geofence.unknown => 'Location unknown',
              }, icon: Icons.place_outlined),
            ],
          ),
          const SizedBox(height: 18),
          Text(verdict, style: T.title, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          // Narrow enough to break into two even lines on a phone.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 270),
            child: Text(line, style: T.body2, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }

  static (String, String) _words(Reading? r, Bill? bill, bool online) {
    if (r == null) return ('Waiting for your pod', 'Readings appear here as soon as the pod sends one.');
    if (!online) return ('Your pod is offline', 'The figures below are from its last reading.');
    if (r.state == ControlState.fault) {
      return ('A switch needs checking', 'The pod could not confirm a load turned off. See Control.');
    }
    if (r.state == ControlState.warning) return ('Switching off soon', 'The room is empty and your phone is away.');
    final share = r.main <= 0 ? 0 : (r.b1 / r.main * 100).round();
    final line = r.b1 > 20
        ? 'The air-conditioner is using $share% of your power right now.'
        : 'The air-conditioner is off.';
    if (bill == null) return ('Reading your home', line);
    if (!bill.retailWaived) return ('Heading over the 600 line', line);
    if (bill.kwhTo600 < 60) return ('Close to the 600 line', line);
    return ('Steady & under cliff', line);
  }
}

class _MonthCard extends ConsumerWidget {
  const _MonthCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(profileProvider).value ?? const Profile();
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('This billing month'),
          const SizedBox(height: 14),
          Loaded(
            value: ref.watch(monthProvider),
            onRetry: () => ref.invalidate(monthProvider),
            builder: (m) => _body(m, p),
          ),
        ],
      ),
    );
  }

  Widget _body(MonthSummary m, Profile p) {
    final now = m.billSoFar(p), end = m.projectedBill(p);
    final gap = end.kwhTo600;
    final over = !end.retailWaived;
    final color = over
        ? C.alert
        : gap < 60
        ? C.caution
        : C.optimal;
    final top = end.kwh > 760 ? end.kwh * 1.08 : 800.0;
    final title = over ? 'Over the 600 kWh line' : 'Below the 600 kWh line';
    final text = over
        ? 'Projected ${grouped(gap.abs(), 1)} kWh over the 600 kWh line — triggers RM 10.00 retail charge.'
        : '${grouped(gap, 1)} kWh below the 600 kWh line. Stay under it and the RM 10.00 monthly retail charge is waived.';
    Widget figure(String name, double k, double cost) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: T.caption),
          const SizedBox(height: 4),
          FittedBox(child: Text(rm(cost), style: T.metric)),
          Text(kwh(k), style: T.body2),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            figure('So far', now.kwh, now.totalRM),
            const SizedBox(width: 16),
            figure(m.isEarly ? 'Early estimate' : 'Projected month-end', end.kwh, end.totalRM),
          ],
        ),
        const SizedBox(height: 22),
        ContributorBar(
          label: 'Projected use',
          value: kwh(end.kwh),
          fraction: end.kwh / top,
          color: color,
          notch: retailCliffKwh / top,
          notchLabel: 'RM 10 cliff',
        ),
        const SizedBox(height: 16),
        Text(title, style: T.title),
        const SizedBox(height: 6),
        Text(unbroken(text), style: T.body2),
        const SizedBox(height: 12),
        Pill(
          over ? 'RM 10.00 triggered' : 'RM 10.00 waived',
          color: color,
          icon: over ? Icons.trending_up : Icons.check,
        ),
        if (m.isEarly)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Based on less than a day of readings, so it will move a lot.', style: T.caption),
          ),
      ],
    );
  }
}

class _CircuitsCard extends ConsumerWidget {
  const _CircuitsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(deviceProvider).value?.branches ?? const Device(id: '', code: '').branches;
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('By circuit, right now'),
          const SizedBox(height: 16),
          Loaded(
            value: ref.watch(readingProvider),
            onRetry: () => ref.invalidate(readingProvider),
            builder: (r) => Column(
              children: [
                for (final (i, w) in [r.b1, r.b2, r.b3].indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: ContributorBar(
                      label: '${names[i]} · B${i + 1}',
                      value: watts(w),
                      tag: w >= 1000
                          ? 'High'
                          : w >= 20
                          ? 'Normal'
                          : 'Off',
                      tagColor: w >= 1000 ? C.caution : C.text2,
                      fraction: r.main <= 0 ? 0 : w / r.main,
                      color: C.series[i],
                      warning: r.faults.contains('b${i + 1}')
                          ? 'This circuit\'s sensor could not be read. The value may be wrong.'
                          : null,
                    ),
                  ),
                ContributorBar(
                  label: 'Residual (unattributed)',
                  value: watts(r.residual),
                  fraction: r.main <= 0 ? 0 : r.residual / r.main,
                  color: C.residual,
                  info: residualInfo,
                  warning: r.faults.contains('main')
                      ? 'The main sensor could not be read. The value may be wrong.'
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
