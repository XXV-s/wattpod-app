import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../domain/models.dart';
import '../domain/tariff.dart';
import '../state/providers.dart';
import '../widgets/common.dart';
import 'shell.dart';

class ControlScreen extends ConsumerWidget {
  const ControlScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      const PageFrame(header: ScreenHeader('Automation & Control'), cards: [_Loads(), _RulesList(), _Timeline()]);
}

class _Loads extends StatelessWidget {
  const _Loads();
  @override
  Widget build(BuildContext context) => const Column(
    children: [
      LoadCard(Load.airConditioner, 'Air-Conditioner', 'Branch 1 · infrared remote'),
      SizedBox(height: 14),
      LoadCard(Load.waterHeater, 'Water Heater', 'Branch 2 · switches the whole kitchen circuit'),
    ],
  );
}

class LoadCard extends ConsumerStatefulWidget {
  const LoadCard(this.load, this.name, this.how, {super.key});
  final Load load;
  final String name, how;
  @override
  ConsumerState<LoadCard> createState() => _LoadCardState();
}

class _LoadCardState extends ConsumerState<LoadCard> {
  bool? _wanted; // Set while a command is on its way.
  String? _problem;

  Future<void> _send(PodCommand c, {bool? wanted}) async {
    setState(() {
      _wanted = wanted;
      _problem = null;
    });
    String? problem;
    try {
      problem = switch (await ref.read(repoProvider).send(c)) {
        CommandOutcome.failed => 'The pod could not confirm this. Check the appliance.',
        CommandOutcome.noReply => 'The pod has not replied. Nothing may have changed.',
        _ => null,
      };
    } catch (e) {
      problem = '$e';
    }
    if (!mounted) return;
    setState(() {
      _wanted = null;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = ref.watch(readingProvider).value;
    final online = ref.watch(onlineProvider);
    final ac = widget.load == Load.airConditioner;
    final on = _wanted ?? (r?.isOn(widget.load) ?? false);
    final fault = r?.faultLoads.contains(widget.load) ?? false;
    final (tag, color) = r == null || !online
        ? ('Pod offline', C.text2)
        : _wanted != null
        ? (_wanted! ? 'Turning on…' : 'Turning off…', C.sky)
        : fault
        ? ('FAULT — Safe State', C.alert)
        : on
        ? ('On', C.text)
        : r.watts(widget.load) < 20
        ? ('Verified OFF < 20 W', C.optimal)
        : ('Off, still drawing ${watts(r.watts(widget.load))}', C.caution);

    return WCard(
      tint: fault ? C.alert : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Row(
              children: [
                Icon(ac ? Icons.ac_unit : Icons.water_drop_outlined, color: on ? C.sky : C.text2),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.name, style: T.label),
                      Text(widget.how, style: T.caption),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                PillSwitch(
                  value: on,
                  onChanged: r == null || !online || _wanted != null
                      ? null
                      : (v) => _send(
                          ac ? (v ? PodCommand.acOn : PodCommand.acOff) : (v ? PodCommand.b2On : PodCommand.b2Off),
                          wanted: v,
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 14,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(r == null ? '–' : watts(r.watts(widget.load)), style: T.metric),
              Pill(tag, color: color),
            ],
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_problem!, style: T.body.copyWith(color: C.caution)),
            ),
          if (fault)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: QuietButton(
                'Reset after checking',
                onPressed: _wanted != null ? null : () => _send(PodCommand.reset),
              ),
            ),
        ],
      ),
    );
  }
}

class _RulesList extends ConsumerWidget {
  const _RulesList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(profileProvider).value ?? const Profile();
    final demo = ref.watch(repoProvider).isDemo;
    return Loaded(
      value: ref.watch(rulesProvider),
      onRetry: () => ref.invalidate(rulesProvider),
      builder: (r) {
        void save(Rules next) => attempt(context, () => ref.read(rulesProvider.notifier).save(next));
        final peakNow = bandAt(p.tariff, DateTime.now()) == Band.peak;
        return Column(
          children: [
            WCard(
              child: Column(
                children: [
                  SwitchRow(
                    title: 'Vacancy Auto-Off',
                    subtitle:
                        'Air-conditioner off after ${r.timeoutMin} min with nobody in the room and your phone away. '
                        '${r.graceSec}-second warning before it acts.',
                    value: r.vacancy,
                    onChanged: (v) => save(r.copyWith(vacancy: v)),
                  ),
                  if (demo && r.vacancy)
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text('Adjust timings for the demo', style: T.caption),
                        children: [
                          _Timing(
                            'Empty for',
                            '${r.timeoutMin} min',
                            r.timeoutMin,
                            1,
                            30,
                            (v) => save(r.copyWith(timeoutMin: v)),
                          ),
                          _Timing(
                            'Warning',
                            '${r.graceSec} s',
                            r.graceSec,
                            10,
                            120,
                            (v) => save(r.copyWith(graceSec: v)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            WCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchRow(
                    title: 'Peak-Window Advisory',
                    subtitle:
                        'Reminds you to run the water heater outside 14:00–22:00 on weekdays. '
                        '${p.tariff == TariffMode.tou ? 'Your Time-of-Use tariff is on.' : 'Requires a ToU-enrolled smart meter.'}',
                    value: r.peakAdvisory,
                    onChanged: (v) => save(r.copyWith(peakAdvisory: v)),
                  ),
                  if (r.peakAdvisory && peakNow)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Pill('Peak now. Heat water after 22:00', color: C.caution, icon: Icons.schedule),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            WCard(
              child: SwitchRow(
                title: 'Standby Hunter',
                subtitle: 'Flags any circuit drawing more than ${r.standbyW.round()} W all night, 00:00–06:00.',
                value: r.standby,
                onChanged: (v) => save(r.copyWith(standby: v)),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Timing extends StatefulWidget {
  const _Timing(this.name, this.text, this.value, this.min, this.max, this.onDone);
  final String name, text;
  final int value;
  final double min, max;
  final ValueChanged<int> onDone;
  @override
  State<_Timing> createState() => _TimingState();
}

class _TimingState extends State<_Timing> {
  double? _drag;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 72, child: Text(widget.name, style: T.caption)),
      Expanded(
        child: Slider(
          value: _drag ?? widget.value.toDouble(),
          semanticFormatterCallback: (v) => '${widget.name} ${v.round()}',
          min: widget.min,
          max: widget.max,
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) {
            widget.onDone(v.round());
            setState(() => _drag = null);
          },
        ),
      ),
      SizedBox(
        width: 56,
        child: Text(_drag == null ? widget.text : '${_drag!.round()}', style: T.label, textAlign: TextAlign.end),
      ),
    ],
  );
}

class _Timeline extends ConsumerWidget {
  const _Timeline();

  static const _looks = {
    LogKind.autoOff: (Icons.nightlight_outlined, C.sky),
    LogKind.userOverride: (Icons.pan_tool_outlined, C.optimal),
    LogKind.manual: (Icons.touch_app_outlined, C.text2),
    LogKind.standby: (Icons.search, C.caution),
    LogKind.drift: (Icons.trending_up, C.caution),
    LogKind.fault: (Icons.error_outline, C.alert),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) => WCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Eyebrow('Recent actions'),
        const SizedBox(height: 16),
        Loaded(
          value: ref.watch(actionsProvider),
          onRetry: () => ref.invalidate(actionsProvider),
          builder: (all) {
            if (all.isEmpty) {
              return Text('Nothing yet. Switch-offs, overrides and alerts will be listed here.', style: T.body2);
            }
            final logs = all.take(20).toList();
            return Column(
              children: [
                for (final (i, l) in logs.indexed)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Column(
                          children: [
                            Icon(_looks[l.kind]!.$1, size: 20, color: _looks[l.kind]!.$2),
                            if (i < logs.length - 1)
                              Expanded(
                                child: Container(
                                  width: 1,
                                  margin: const EdgeInsets.symmetric(vertical: 6),
                                  color: C.track,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(bottom: i < logs.length - 1 ? 20 : 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l.title, style: T.label),
                                if (l.detail.isNotEmpty) Text(unbroken(l.detail), style: T.body2),
                                const SizedBox(height: 2),
                                Text(when(l.at, DateTime.now()), style: T.caption),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
