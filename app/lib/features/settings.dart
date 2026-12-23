import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/config.dart';
import '../data/demo_repository.dart';
import '../data/save_file.dart';
import '../domain/models.dart';
import '../domain/tariff.dart';
import '../state/location.dart';
import '../state/providers.dart';
import '../widgets/common.dart';
import 'auth_consent.dart';
import 'pairing.dart';
import 'shell.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paired = ref.watch(deviceProvider).value != null;
    return PageFrame(
      header: const ScreenHeader('Privacy & Settings'),
      cards: [
        const _TariffCard(),
        const _GeofenceCard(),
        const _DemoCard(),
        if (paired) const _TrialCard(),
        const _PrivacyCard(),
        const _AccountCard(),
      ],
    );
  }
}

class _TariffCard extends ConsumerWidget {
  const _TariffCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(profileProvider).value ?? const Profile();
    void save(Profile next) => attempt(context, () => ref.read(profileProvider.notifier).save(next));
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Tariff & billing'),
          const SizedBox(height: 14),
          Segmented(
            options: const {TariffMode.standard: 'Standard', TariffMode.tou: 'Time-of-Use'},
            value: p.tariff,
            onChanged: (t) => save(p.copyWith(tariff: t)),
          ),
          const SizedBox(height: 10),
          Text(
            p.tariff == TariffMode.standard
                ? '44.43 sen per kWh, up to 1,500 kWh a month.'
                : 'Peak 45.92 sen on weekdays 14:00–22:00, otherwise 41.83 sen. Needs a ToU-enrolled smart meter.',
            style: T.caption,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: Text('Billing starts on day', style: T.label)),
              DropdownButton(
                value: p.billingDay,
                underline: const SizedBox.shrink(),
                dropdownColor: C.elevated,
                menuMaxHeight: 320,
                items: [
                  for (var d = 1; d <= 28; d++)
                    DropdownMenuItem(
                      value: d,
                      child: Text('$d', style: T.label),
                    ),
                ],
                onChanged: (d) => save(p.copyWith(billingDay: d)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _NumberField(
            label: 'Fuel adjustment (AFA), sen per kWh',
            helper: 'From your TNB bill this month. Use a minus sign for a rebate.',
            value: p.afaSen,
            min: -20,
            max: 20,
            onSaved: (v) => save(p.copyWith(afaSen: v)),
          ),
        ],
      ),
    );
  }
}

/// Saves when the person presses enter or leaves the field.
class _NumberField extends StatefulWidget {
  const _NumberField({
    required this.label,
    this.helper,
    required this.value,
    required this.min,
    required this.max,
    required this.onSaved,
  });
  final String label;
  final String? helper;
  final double value, min, max;
  final ValueChanged<double> onSaved;
  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(text: widget.value.toStringAsFixed(2));
  String? _error;

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _text.text = widget.value.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final v = double.tryParse(_text.text.trim());
    final ok = v != null && v >= widget.min && v <= widget.max;
    setState(() => _error = ok ? null : 'Enter a number from ${widget.min.round()} to ${widget.max.round()}');
    if (ok && v != widget.value) widget.onSaved(v);
  }

  @override
  Widget build(BuildContext context) => Focus(
    onFocusChange: (has) => has ? null : _done(),
    child: TextField(
      controller: _text,
      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
      decoration: InputDecoration(labelText: widget.label, helperText: widget.helper, errorText: _error),
      onSubmitted: (_) => _done(),
    ),
  );
}

class _GeofenceCard extends ConsumerStatefulWidget {
  const _GeofenceCard();
  @override
  ConsumerState<_GeofenceCard> createState() => _GeofenceCardState();
}

class _GeofenceCardState extends ConsumerState<_GeofenceCard> {
  bool _busy = false;
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(profileProvider).value ?? const Profile();
    final manual = ref.watch(manualGeofenceProvider);
    Future<bool> save(Profile next) => attempt(context, () => ref.read(profileProvider.notifier).save(next));
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Eyebrow('Home location')),
              Pill(
                switch (p.geofence) {
                  Geofence.home => 'Home',
                  Geofence.away => 'Away',
                  Geofence.unknown => 'Unknown',
                },
                icon: Icons.place_outlined,
                color: p.geofence == Geofence.home ? C.optimal : C.text2,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            p.lat == null
                ? 'Set your home so Auto-Off only acts when your phone is away.'
                : 'Home is set at ${p.lat!.toStringAsFixed(4)}, ${p.lng!.toStringAsFixed(4)}. Only this point and Home or Away are stored, never where you go.',
            style: T.body2,
          ),
          const SizedBox(height: 14),
          QuietButton(
            p.lat == null ? 'Use my current location as home' : 'Move home to my current location',
            busy: _busy,
            onPressed: () async {
              setState(() => _busy = true);
              await attempt(context, () async {
                final pos = await currentPosition();
                await ref
                    .read(profileProvider.notifier)
                    .save(p.copyWith(lat: pos.latitude, lng: pos.longitude, geofence: Geofence.home));
              }, success: 'Home location saved');
              if (mounted) setState(() => _busy = false);
            },
          ),
          const SizedBox(height: 16),
          Text('Radius ${(_drag ?? p.radiusM).round()} m', style: T.label),
          Slider(
            value: _drag ?? p.radiusM.clamp(50, 1000).toDouble(),
            min: 50,
            max: 1000,
            divisions: 19,
            label: '${(_drag ?? p.radiusM).round()} m',
            semanticFormatterCallback: (v) => 'Home radius ${v.round()} metres',
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) async {
              await save(p.copyWith(radiusM: v.round()));
              if (mounted) setState(() => _drag = null);
            },
          ),
          if (canTrackLocation)
            SwitchRow(
              title: 'Set Home or Away by hand',
              subtitle: 'For bench testing. Turns off automatic location.',
              value: manual,
              onChanged: (v) async {
                await ref.read(manualGeofenceProvider.notifier).set(v);
                if (v) await stopBackgroundLocation();
              },
            )
          else
            Text('In a browser, Home and Away are set by hand. The phone app follows your location.', style: T.caption),
          if (manual)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Segmented(
                options: const {Geofence.home: 'Home', Geofence.away: 'Away'},
                value: p.geofence,
                onChanged: (g) => save(p.copyWith(geofence: g)),
              ),
            ),
        ],
      ),
    );
  }
}

class _DemoCard extends ConsumerStatefulWidget {
  const _DemoCard();
  @override
  ConsumerState<_DemoCard> createState() => _DemoCardState();
}

class _DemoCardState extends ConsumerState<_DemoCard> {
  void _change(DemoRepository d, VoidCallback f) {
    setState(f);
    d.applyDemoSettings();
    ref
      ..invalidate(monthProvider)
      ..invalidate(usageProvider)
      ..invalidate(deviceProvider);
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(repoProvider);
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Viva demo'),
          const SizedBox(height: 14),
          SwitchRow(
            title: 'Mock Telemetry Mode',
            subtitle: 'A simulated household that works with no pod and no internet.',
            value: repo.isDemo,
            onChanged: (v) => ref.read(sessionProvider.notifier).setDemo(v),
          ),
          if (repo is DemoRepository) ...[
            const SizedBox(height: 16),
            PrimaryButton('Trigger 60 s Warning', onPressed: repo.triggerWarning),
            const SizedBox(height: 18),
            Text('Projected use this month', style: T.caption),
            const SizedBox(height: 8),
            Segmented(
              options: {for (final u in DemoUsage.values) u: u.label},
              value: repo.usageScenario,
              onChanged: (u) => _change(repo, () => repo.usageScenario = u),
            ),
            const SizedBox(height: 16),
            Text('Appliance model', style: T.caption),
            const SizedBox(height: 8),
            Segmented(
              options: const {
                OperatingMode.commissioning: 'Learning',
                OperatingMode.steadyState: 'Steady',
                OperatingMode.perCircuit: 'Fallback',
              },
              value: repo.mode,
              onChanged: (m) => _change(repo, () => repo.mode = m),
            ),
            const SizedBox(height: 14),
            SwitchRow(
              title: 'New appliance (drift)',
              value: repo.drift,
              onChanged: (v) => _change(repo, () => repo.drift = v),
            ),
            SwitchRow(
              title: 'Switch-off fails',
              value: repo.failSwitchOff,
              onChanged: (v) => _change(repo, () => repo.failSwitchOff = v),
            ),
            SwitchRow(
              title: 'Lighting sensor fault',
              value: repo.sensorFault,
              onChanged: (v) => _change(repo, () => repo.sensorFault = v),
            ),
          ],
        ],
      ),
    );
  }
}

class _TrialCard extends ConsumerStatefulWidget {
  const _TrialCard();
  @override
  ConsumerState<_TrialCard> createState() => _TrialCardState();
}

class _TrialCardState extends ConsumerState<_TrialCard> {
  final _cdh = TextEditingController();
  bool _on = true, _busy = false;

  @override
  void dispose() {
    _cdh.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _cdh.text.trim();
    final cdh = double.tryParse(text);
    if (text.isNotEmpty && (cdh == null || cdh < 0)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Cooling degree-hours must be a positive number.')));
      return;
    }
    setState(() => _busy = true);
    final my = malaysiaTime(DateTime.now());
    await attempt(context, () async {
      final repo = ref.read(repoProvider);
      final today = await repo.usage(Span.day);
      await repo.saveTrialDay(
        TrialDay(date: DateTime.utc(my.year, my.month, my.day), automationOn: _on, kwh: today.total, cdh: cdh),
      );
      ref.invalidate(trialsProvider);
    }, success: 'Today saved');
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _export(List<TrialDay> days) => attempt(context, () {
    final demo = ref.read(repoProvider).isDemo;
    final rows = [
      'date,arm,total_kwh,cooling_degree_hours${demo ? ',source' : ''}',
      for (final d in days)
        '${d.date.toIso8601String().substring(0, 10)},${d.automationOn ? 'AUTOMATION_ON' : 'AUTOMATION_OFF'},'
            '${d.kwh.toStringAsFixed(3)},${d.cdh ?? ''}${demo ? ',SIMULATED' : ''}',
    ];
    return saveFile('wattpod-trial', 'csv', utf8.encode('${rows.join('\r\n')}\r\n'));
  });

  @override
  Widget build(BuildContext context) {
    final days = ref.watch(trialsProvider).value ?? const <TrialDay>[];
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Stage 8 trial'),
          const SizedBox(height: 14),
          Text('Mark today', style: T.label),
          const SizedBox(height: 8),
          Segmented(
            options: const {true: 'Automation on', false: 'Automation off'},
            value: _on,
            onChanged: (v) => setState(() => _on = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _cdh,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Cooling degree-hours',
              helperText: 'Optional. Save again tonight to update today\'s kWh.',
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              QuietButton('Save today', onPressed: _save, busy: _busy),
              QuietButton('Export trial CSV', onPressed: days.isEmpty ? null : () => _export(days)),
            ],
          ),
          for (final d in days.take(5))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text('${d.date.day}/${d.date.month}  ·  ${d.automationOn ? 'On' : 'Off'}', style: T.body),
                  ),
                  Text('${kwh(d.kwh)}${d.cdh == null ? '' : '  ·  ${d.cdh} CDH'}', style: T.body2),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PrivacyCard extends ConsumerStatefulWidget {
  const _PrivacyCard();
  @override
  ConsumerState<_PrivacyCard> createState() => _PrivacyCardState();
}

class _PrivacyCardState extends ConsumerState<_PrivacyCard> {
  bool _busy = false;

  Future<void> _export(bool csv) async {
    setState(() => _busy = true);
    await attempt(context, () async {
      final bytes = await ref.read(repoProvider).export(csv: csv);
      final day = DateTime.now().toIso8601String().substring(0, 10);
      await saveFile('wattpod-export-$day', csv ? 'csv' : 'json', bytes);
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: C.surface,
        title: Text('Delete everything?', style: T.title),
        content: Text(
          'This permanently deletes your account, your pod\'s pairing, and every reading, summary and log. It cannot be undone.',
          style: T.body2,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep my account')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Delete everything', style: T.label.copyWith(color: C.alert)),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy = true);
    await attempt(context, () async {
      await ref.read(sessionProvider.notifier).deleteAccount();
      await stopBackgroundLocation();
    }, success: 'Your account and data are deleted');
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final demo = ref.watch(repoProvider).isDemo;
    final p = ref.watch(profileProvider).value;
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('PDPA 2024 privacy centre'),
          const SizedBox(height: 14),
          for (final (k, v) in [
            ('Data Protection Officer', 'Talal Hashem'),
            ('Stored in', 'Singapore\n(ap-southeast-1)'),
            ('Breach policy', 'Reported within 72 hours'),
            ('Readings kept', '7 days'),
            ('Summaries kept', '13 months'),
            if (p?.consentedAt != null) ('You consented', dayMonth(p!.consentedAt!)),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(k, style: T.body2),
                    Text(v, style: T.body, textAlign: TextAlign.end),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              QuietButton(
                'Read the notice',
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  backgroundColor: C.canvas,
                  isScrollControlled: true,
                  useSafeArea: true,
                  showDragHandle: true,
                  constraints: const BoxConstraints(maxWidth: 560),
                  builder: (_) =>
                      const SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 0, 20, 30), child: PrivacyNotice()),
                ),
              ),
              QuietButton('Export CSV', onPressed: () => _export(true), busy: _busy),
              QuietButton('Export JSON', onPressed: () => _export(false), busy: _busy),
              if (!demo) QuietButton('Delete Account & All Data', onPressed: _delete, color: C.alert, busy: _busy),
            ],
          ),
          if (demo)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Demo exports contain simulated data. Sign in to a real account to delete it from here.',
                style: T.caption,
              ),
            ),
        ],
      ),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard();

  Future<void> _replaceKey(BuildContext context, WidgetRef ref, Device device) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: C.surface,
        title: Text('Replace the pod key?', style: T.title),
        content: Text(
          'The old key stops working straight away, and the pod stays offline until its firmware has the new one. '
          'Your history is kept.',
          style: T.body2,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep the old key')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace key')),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    String? key;
    await attempt(context, () async => key = await ref.read(repoProvider).replacePodKey());
    if (key == null || !context.mounted) return;
    await showPodKey(context, device.code, key!);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(repoProvider);
    final device = ref.watch(deviceProvider).value;
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Account'),
          const SizedBox(height: 12),
          Text(repo.accountLabel, style: T.label),
          if (device != null) Text('Pod ${device.code}', style: T.body2),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (!repo.isDemo || Config.hasBackend)
                QuietButton(
                  repo.isDemo ? 'Leave the demo' : 'Sign out',
                  onPressed: () => attempt(context, () async {
                    await stopBackgroundLocation();
                    await ref.read(sessionProvider.notifier).signOut();
                  }),
                ),
              if (device != null && !repo.isDemo)
                QuietButton('Replace pod key', onPressed: () => _replaceKey(context, ref, device)),
              QuietButton(
                'Licences',
                onPressed: () => showLicensePage(context: context, applicationName: 'WattPod'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
