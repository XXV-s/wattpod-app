import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../state/providers.dart';

class WCard extends StatelessWidget {
  const WCard({super.key, required this.child, this.tint});
  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: tint == null ? C.surface : Color.alphaBlend(tint!.withValues(alpha: 0.08), C.surface),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: tint?.withValues(alpha: 0.35) ?? C.hairline),
    ),
    child: child,
  );
}

class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(), style: T.eyebrow, semanticsLabel: text);
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = C.text2, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: C.elevated,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: C.hairline),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 6)],
        Flexible(
          child: Text(
            text,
            style: T.caption.copyWith(color: color),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );
}

/// The high-contrast white pill used for the one main action on a surface.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton(this.text, {super.key, required this.onPressed, this.busy = false});
  final String text;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        backgroundColor: C.text,
        foregroundColor: C.canvas,
        disabledBackgroundColor: C.elevated,
        disabledForegroundColor: C.text2,
        shape: const StadiumBorder(),
        textStyle: T.button,
      ),
      child: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(text),
    ),
  );
}

class QuietButton extends StatelessWidget {
  const QuietButton(this.text, {super.key, required this.onPressed, this.color = C.text, this.busy = false});
  final String text;
  final VoidCallback? onPressed;
  final Color color;
  final bool busy;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: busy ? null : onPressed,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 46),
      foregroundColor: color,
      backgroundColor: C.elevated,
      side: BorderSide(color: color == C.text ? C.hairline : color.withValues(alpha: 0.4)),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      textStyle: T.label,
    ),
    child: busy
        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : Text(text, textAlign: TextAlign.center),
  );
}

/// Pill-shaped choice between a few options.
class Segmented<V> extends StatelessWidget {
  const Segmented({super.key, required this.options, required this.value, required this.onChanged});
  final Map<V, String> options;
  final V value;
  final ValueChanged<V> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: C.elevated, borderRadius: BorderRadius.circular(999)),
    child: Row(
      children: [
        for (final e in options.entries)
          Expanded(
            child: Semantics(
              button: true,
              selected: e.key == value,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onChanged(e.key),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  constraints: const BoxConstraints(minHeight: 40),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  decoration: BoxDecoration(
                    color: e.key == value ? C.text : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    e.value,
                    textAlign: TextAlign.center,
                    style: T.caption.copyWith(
                      color: e.key == value ? C.canvas : C.text2,
                      fontWeight: FontWeight.w600,
                      fontVariations: const [FontVariation('wght', 600)],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.title, this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: subtitle == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: T.label),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(subtitle!, style: T.caption),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        PillSwitch(value: value, onChanged: onChanged),
      ],
    ),
  );
}

class PillSwitch extends StatelessWidget {
  const PillSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Switch(
    value: value,
    onChanged: onChanged,
    activeThumbColor: C.canvas,
    activeTrackColor: C.sky,
    inactiveThumbColor: C.text2,
    inactiveTrackColor: C.track,
    trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

/// Label and value on one row, a glowing bar underneath (PRD section 7.2, item 3).
class ContributorBar extends StatelessWidget {
  const ContributorBar({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    this.tag,
    this.tagColor = C.text2,
    this.color = C.sky,
    this.notch,
    this.notchLabel,
    this.warning,
    this.info,
  });
  final String label, value;
  final double fraction;
  final String? tag, notchLabel, warning, info;
  final Color color, tagColor;

  /// Where to draw the threshold line, 0 to 1.
  final double? notch;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(child: Text(label, style: T.label)),
                if (warning != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Tooltip(
                      message: warning!,
                      triggerMode: TooltipTriggerMode.tap,
                      child: const Icon(Icons.error_outline, size: 18, color: C.alert),
                    ),
                  ),
                if (info != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Tooltip(
                      message: info!,
                      triggerMode: TooltipTriggerMode.tap,
                      showDuration: const Duration(seconds: 6),
                      margin: const EdgeInsets.symmetric(horizontal: 32),
                      child: const Icon(Icons.info_outline, size: 16, color: C.text2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text.rich(
            TextSpan(
              text: value,
              children: [
                if (tag != null)
                  TextSpan(
                    text: '  ·  $tag',
                    style: TextStyle(color: tagColor),
                  ),
              ],
            ),
            style: T.label,
          ),
        ],
      ),
      const SizedBox(height: 10),
      TweenAnimationBuilder(
        tween: Tween<double>(end: fraction.isFinite ? fraction.clamp(0, 1).toDouble() : 0),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (_, f, _) => CustomPaint(size: const Size(double.infinity, 6), painter: _BarPainter(f, color, notch)),
      ),
      if (notchLabel != null && notch != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: MediaQuery.textScalerOf(context).scale(18),
            child: CustomSingleChildLayout(
              delegate: _UnderNotch(notch!),
              child: Text(notchLabel!, style: T.caption, softWrap: false),
            ),
          ),
        ),
    ],
  );
}

/// Centres the label under the notch, but never past either end of the bar.
class _UnderNotch extends SingleChildLayoutDelegate {
  const _UnderNotch(this.notch);
  final double notch;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => c.loosen();
  @override
  Offset getPositionForChild(Size size, Size child) =>
      Offset((size.width * notch - child.width / 2).clamp(0, math.max(0, size.width - child.width)), 0);
  @override
  bool shouldRelayout(_UnderNotch old) => old.notch != notch;
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.f, this.color, this.notch);
  final double f;
  final Color color;
  final double? notch;

  @override
  void paint(Canvas canvas, Size s) {
    final r = Radius.circular(s.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, r), Paint()..color = C.track);
    if (f > 0) {
      final w = (s.width * f).clamp(s.height, s.width);
      final bar = RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, s.height), r);
      canvas.drawRRect(
        bar,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawRRect(bar, Paint()..color = color);
    }
    if (notch != null) {
      final x = s.width * notch!;
      canvas.drawLine(
        Offset(x, -4),
        Offset(x, s.height + 4),
        Paint()
          ..color = C.text
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) => o.f != f || o.color != color || o.notch != notch;
}

/// Scrolling page with the mood gradient behind the top 320 px.
/// Phones get one column. Wide windows get two, filled in reading order.
class PageFrame extends ConsumerWidget {
  const PageFrame({super.key, required this.header, required this.cards, this.controller});
  final Widget header;
  final List<Widget> cards;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = switch (ref.watch(moodProvider)) {
      Mood.calm => C.heroCalm,
      Mood.caution => C.heroCaution,
      Mood.alert => C.heroAlert,
    };
    final wide = MediaQuery.sizeOf(context).width >= 900;
    Widget column(Iterable<Widget> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in items.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 14),
            child: c,
          ),
      ],
    );
    return Stack(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          height: 320,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.1,
              colors: colors,
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            controller: controller,
            // Leaves room for the floating navigation bar.
            padding: EdgeInsets.fromLTRB(20, 16, 20, 110 + MediaQuery.paddingOf(context).bottom),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: column([
                  header,
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: column(cards.indexed.where((e) => e.$1.isEven).map((e) => e.$2))),
                        const SizedBox(width: 14),
                        Expanded(child: column(cards.indexed.where((e) => e.$1.isOdd).map((e) => e.$2))),
                      ],
                    )
                  else
                    column(cards),
                ]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shows loading and failure in the same quiet style everywhere.
class Loaded<V> extends StatelessWidget {
  const Loaded({super.key, required this.value, required this.builder, this.onRetry});
  final AsyncValue<V> value;
  final Widget Function(V) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (value.hasValue) return builder(value.requireValue);
    if (value.hasError) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${value.error}', style: T.body2),
          if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
    );
  }
}

/// Runs something that can fail and tells the person if it did. True when it worked.
Future<bool> attempt(BuildContext context, Future<void> Function() f, {String? success}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await f();
    if (success != null) messenger.showSnackBar(SnackBar(content: Text(success)));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}
