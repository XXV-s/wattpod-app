import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';

/// Glowing 60-minute line. Drag across it to read an exact time and value.
class SplineChart extends StatefulWidget {
  const SplineChart({super.key, required this.points});
  final List<(DateTime, double)> points;
  @override
  State<SplineChart> createState() => _SplineChartState();
}

class _SplineChartState extends State<SplineChart> {
  double? _x;

  @override
  Widget build(BuildContext context) {
    // Averaging into fixed steps keeps the line calm while live points arrive every second.
    final pts = _smooth(widget.points);
    if (pts.length < 2) {
      return SizedBox(
        height: 150,
        child: Center(child: Text('Waiting for the first readings', style: T.body2)),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final picked = _x == null
            ? null
            : pts[((_x! / box.maxWidth) * (pts.length - 1)).round().clamp(0, pts.length - 1)];
        final high = pts.map((p) => p.$2).reduce(max);
        void scrub(Offset o) => setState(() => _x = o.dx.clamp(0, box.maxWidth));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              picked == null ? 'Peak ${watts(high)}' : '${clock(picked.$1, seconds: true)}  ·  ${watts(picked.$2)}',
              style: T.caption.copyWith(color: picked == null ? C.text2 : C.sky),
            ),
            const SizedBox(height: 8),
            MouseRegion(
              onHover: (e) => scrub(e.localPosition),
              onExit: (_) => setState(() => _x = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (d) => scrub(d.localPosition),
                onHorizontalDragUpdate: (d) => scrub(d.localPosition),
                onHorizontalDragEnd: (_) => setState(() => _x = null),
                onTapDown: (d) => scrub(d.localPosition),
                child: Semantics(
                  label: 'Power over the last 60 minutes, peak ${watts(high)}',
                  child: CustomPaint(size: Size(box.maxWidth, 120), painter: _SplinePainter(pts, picked)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(clock(pts.first.$1), style: T.caption),
                Text('Now', style: T.caption),
              ],
            ),
          ],
        );
      },
    );
  }

  static List<(DateTime, double)> _smooth(List<(DateTime, double)> raw) {
    const step = 30000;
    final sums = <int, (double, int)>{};
    for (final (at, w) in raw) {
      final k = at.millisecondsSinceEpoch ~/ step;
      final (s, n) = sums[k] ?? (0, 0);
      sums[k] = (s + w, n + 1);
    }
    return [for (final e in sums.entries) (DateTime.fromMillisecondsSinceEpoch(e.key * step), e.value.$1 / e.value.$2)];
  }
}

class _SplinePainter extends CustomPainter {
  _SplinePainter(this.pts, this.picked);
  final List<(DateTime, double)> pts;
  final (DateTime, double)? picked;

  @override
  void paint(Canvas canvas, Size s) {
    final top = pts.map((p) => p.$2).reduce(max) * 1.1 + 1;
    Offset at(int i) => Offset(s.width * i / (pts.length - 1), s.height * (1 - pts[i].$2 / top));

    final mean = pts.fold(0.0, (a, p) => a + p.$2) / pts.length;
    final my = s.height * (1 - mean / top);
    final dash = Paint()..color = C.text2.withValues(alpha: 0.35);
    for (var x = 0.0; x < s.width; x += 8) {
      canvas.drawLine(Offset(x, my), Offset(x + 3, my), dash);
    }

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < pts.length; i++) {
      final a = at(i - 1), b = at(i), mid = (a.dx + b.dx) / 2;
      line.cubicTo(mid, a.dy, mid, b.dy, b.dx, b.dy);
    }
    canvas.drawPath(
      Path.from(line)
        ..lineTo(s.width, s.height)
        ..lineTo(0, s.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [C.sky.withValues(alpha: 0.18), C.sky.withValues(alpha: 0)],
        ).createShader(Offset.zero & s),
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = C.sky.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawPath(line, stroke..color = C.sky);

    final i = picked == null ? pts.length - 1 : pts.indexOf(picked!);
    if (picked != null) canvas.drawLine(Offset(at(i).dx, 0), Offset(at(i).dx, s.height), dash);
    canvas.drawCircle(at(i), 4, Paint()..color = C.text);
  }

  @override
  bool shouldRepaint(_SplinePainter o) => o.pts != pts || o.picked != picked;
}

/// Slender ring of coloured arcs with something in the middle.
class DonutRing extends StatelessWidget {
  const DonutRing({super.key, required this.parts, required this.child, this.size = 220});
  final List<(double, Color)> parts;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
    curve: Curves.easeOutCubic,
    builder: (_, t, _) => SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RingPainter(parts, t, 10),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(26),
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        ),
      ),
    ),
  );
}

/// A single glowing arc: the live power ring, the countdown and the vitals.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.fraction,
    required this.color,
    required this.size,
    required this.stroke,
    required this.child,
  });
  final double fraction, size, stroke;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(end: fraction.clamp(0, 1).toDouble()),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
    curve: Curves.easeOutCubic,
    builder: (_, f, _) => SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RingPainter([(f, color), (1 - f, C.track)], 1, stroke, glow: true),
        child: Center(child: child),
      ),
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.parts, this.t, this.stroke, {this.glow = false});
  final List<(double, Color)> parts;
  final double t, stroke;
  final bool glow;

  @override
  void paint(Canvas canvas, Size s) {
    final total = parts.fold(0.0, (a, p) => a + p.$1);
    final rect = (Offset.zero & s).deflate(stroke / 2 + (glow ? 2 : 0));
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, 2 * pi, false, base..color = C.track);
    if (total <= 0) return;
    final gap = glow ? 0.0 : (parts.where((p) => p.$1 > 0).length > 1 ? 0.03 : 0.0);
    var from = -pi / 2;
    for (final (v, color) in parts) {
      final sweep = v / total * 2 * pi * t;
      if (sweep > gap && color != C.track) {
        final p = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = color;
        if (glow) {
          p.strokeCap = StrokeCap.round;
          canvas.drawArc(
            rect,
            from,
            sweep,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke + 2
              ..color = color.withValues(alpha: 0.4)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
          );
        }
        canvas.drawArc(rect, from, sweep - gap, false, p);
      }
      from += sweep;
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) => true;
}

/// Breathing dot beside the header: green when live, grey when the pod is offline.
class LiveDot extends StatefulWidget {
  const LiveDot({super.key, required this.online});
  final bool online;
  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200), lowerBound: 0.4);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _c.value = 1 : _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.online ? C.optimal : C.muted),
    );
    return widget.online ? FadeTransition(opacity: _c, child: dot) : dot;
  }
}
