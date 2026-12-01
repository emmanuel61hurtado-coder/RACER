import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../theme.dart';

const statusLabels = {
  'valid': 'VÁLIDA',
  'uncertain': 'INCIERTA',
  'conflict': 'DESACUERDO',
  'unavailable': 'NO DISPONIBLE',
};

Color statusColor(String? s) => switch (s) {
      'valid' => RC.green,
      'uncertain' => RC.yellow,
      'conflict' => const Color(0xFFFF8A00),
      _ => RC.muted,
    };

class StatusChip extends StatelessWidget {
  final String? status;
  const StatusChip(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c),
      ),
      child: Text(statusLabels[status] ?? '—',
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: c)),
    );
  }
}

// ------------------------------------------------------------------ RPM gauge
class RPMGauge extends StatelessWidget {
  final double? rpm;
  final double maxRpm;
  final double? redline;
  final String? status;
  final double size;
  const RPMGauge({super.key, required this.rpm, this.maxRpm = 14000, this.redline, this.status, this.size = 260});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size * .82,
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(child: CustomPaint(painter: _GaugePainter(rpm, maxRpm, redline, statusColor(status)))),
          Positioned(
            top: size * .36,
            child: Column(children: [
              Text(rpm == null ? '—' : rpm!.round().toString(),
                  style: TextStyle(
                      fontSize: size * .19,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                      color: rpm == null ? RC.muted : Colors.white)),
              const Text('RPM', style: TextStyle(color: RC.muted, fontWeight: FontWeight.w800, letterSpacing: 2)),
              const SizedBox(height: 6),
              StatusChip(status),
            ]),
          ),
        ]),
      );
}

class _GaugePainter extends CustomPainter {
  final double? rpm;
  final double maxRpm;
  final double? redline;
  final Color accent;
  _GaugePainter(this.rpm, this.maxRpm, this.redline, this.accent);

  static const start = math.pi * .75;
  static const sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.width / 2);
    final r = size.width * .44;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawArc(rect, start, sweep, false,
        Paint()
          ..color = RC.surface2
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round);
    final red = redline ?? maxRpm * .85;
    canvas.drawArc(rect, start + sweep * (red / maxRpm), sweep * (1 - red / maxRpm), false,
        Paint()
          ..color = RC.red.withValues(alpha: .45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12);
    if (rpm != null) {
      final f = (rpm! / maxRpm).clamp(0.0, 1.0);
      canvas.drawArc(rect, start, sweep * f, false,
          Paint()
            ..shader = SweepGradient(
              startAngle: start,
              endAngle: start + sweep,
              colors: const [RC.yellow, RC.red],
              transform: const GradientRotation(0),
            ).createShader(rect)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 12
            ..strokeCap = StrokeCap.round);
    }
    // ticks every 1000 rpm, labels every 2000
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var v = 0; v <= maxRpm; v += 1000) {
      final a = start + sweep * v / maxRpm;
      final dir = Offset(math.cos(a), math.sin(a));
      final major = v % 2000 == 0;
      canvas.drawLine(c + dir * (r - 10), c + dir * (r - (major ? 22 : 16)),
          Paint()
            ..color = v >= red ? RC.red : Colors.white54
            ..strokeWidth = major ? 2.5 : 1.5);
      if (major) {
        tp.text = TextSpan(text: '${v ~/ 1000}', style: const TextStyle(color: RC.muted, fontSize: 11, fontWeight: FontWeight.w700));
        tp.layout();
        tp.paint(canvas, c + dir * (r - 34) - Offset(tp.width / 2, tp.height / 2));
      }
    }
    if (rpm != null) {
      final a = start + sweep * (rpm! / maxRpm).clamp(0.0, 1.0);
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * (r * .55), c + dir * (r - 8),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_GaugePainter o) => o.rpm != rpm || o.maxRpm != maxRpm || o.accent != accent;
}

// ------------------------------------------------------------------ indicators
class MeterBar extends StatelessWidget {
  final String label;
  final double? value; // 0..1
  final String? text;
  final IconData icon;
  const MeterBar({super.key, required this.label, required this.value, this.text, required this.icon});

  Color get _color {
    final v = value ?? 0;
    return v >= .6 ? RC.green : (v >= .35 ? RC.yellow : RC.red);
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RC.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 14, color: value == null ? RC.muted : _color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(label.toUpperCase(),
                  style: const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w700, letterSpacing: .8)),
            ),
            Text(text ?? (value == null ? '—' : '${(value! * 100).round()}%'),
                style: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: value ?? 0,
              minHeight: 5,
              color: _color,
              backgroundColor: RC.surface2,
            ),
          ),
        ]),
      );
}

class SignalQualityIndicator extends StatelessWidget {
  final Json? quality;
  const SignalQualityIndicator(this.quality, {super.key});

  @override
  Widget build(BuildContext context) => MeterBar(
        label: 'Calidad de señal',
        icon: Icons.graphic_eq,
        value: (quality?['score'] as num?)?.toDouble(),
      );
}

class ConfidenceIndicator extends StatelessWidget {
  final double? confidence;
  final double? calibrated;
  const ConfidenceIndicator(this.confidence, {super.key, this.calibrated});

  @override
  Widget build(BuildContext context) => MeterBar(
        label: calibrated == null ? 'Confianza (sin calibrar)' : 'Confianza calibrada',
        icon: Icons.verified,
        value: calibrated ?? confidence,
      );
}

// ------------------------------------------------------------------ spectrum
class SpectrumChart extends StatelessWidget {
  final List<List<double>> points; // [freq, dB]
  final List<double> peaks;
  final double? baseHz;
  final double height;
  final double fmax;
  final List<(List<List<double>>, Color)> overlays;
  const SpectrumChart({
    super.key,
    required this.points,
    this.peaks = const [],
    this.baseHz,
    this.height = 180,
    this.fmax = 2000,
    this.overlays = const [],
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _SpectrumPainter(points, peaks, baseHz, fmax, overlays)),
      );
}

class _SpectrumPainter extends CustomPainter {
  final List<List<double>> pts;
  final List<double> peaks;
  final double? baseHz;
  final double fmax;
  final List<(List<List<double>>, Color)> overlays;
  _SpectrumPainter(this.pts, this.peaks, this.baseHz, this.fmax, this.overlays);

  void _label(Canvas c, String s, Offset at, {Color color = RC.muted}) {
    final tp = TextPainter(text: TextSpan(text: s, style: TextStyle(color: color, fontSize: 9.5)), textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(c, at);
  }

  @override
  void paint(Canvas canvas, Size size) {
    const left = 30.0, bottom = 16.0;
    final w = size.width - left - 4, h = size.height - bottom - 4;
    final all = [pts, for (final o in overlays) o.$1].expand((e) => e).where((p) => p[0] <= fmax).toList();
    if (all.length < 2) {
      _label(canvas, 'Sin datos', Offset(size.width / 2 - 20, size.height / 2));
      return;
    }
    final ys = all.map((p) => p[1]);
    final ymax = ys.reduce(math.max), ymin = math.max(ys.reduce(math.min), ymax - 80);
    double x(double f) => left + f / fmax * w;
    double y(double v) => 4 + h - ((v - ymin) / (ymax - ymin + 1e-9)).clamp(0.0, 1.0) * h;

    final grid = Paint()..color = RC.line;
    for (var i = 0; i <= 4; i++) {
      final gy = 4 + h * i / 4;
      canvas.drawLine(Offset(left, gy), Offset(left + w, gy), grid);
      _label(canvas, (ymax - (ymax - ymin) * i / 4).toStringAsFixed(0), Offset(0, gy - 6));
    }
    for (var f = 0.0; f <= fmax; f += fmax / 4) {
      _label(canvas, f >= 1000 ? '${(f / 1000).toStringAsFixed(1)}k' : f.toStringAsFixed(0), Offset(x(f) - 8, size.height - 13));
    }
    // harmonic markers of the identified base frequency
    if (baseHz != null && baseHz! > 0) {
      final hp = Paint()
        ..color = RC.yellow.withValues(alpha: .35)
        ..strokeWidth = 1;
      for (var k = 1; baseHz! * k <= fmax; k++) {
        canvas.drawLine(Offset(x(baseHz! * k), 4), Offset(x(baseHz! * k), 4 + h), hp);
        final spacing = x(baseHz!) - x(0);
        final every = (22 / spacing).ceil().clamp(1, 100);
        if (k % every == 0 || k == 1) _label(canvas, 'H$k', Offset(x(baseHz! * k) + 2, 4), color: RC.yellow);
      }
    }
    void line(List<List<double>> p, Color color, {bool fill = false}) {
      final path = Path();
      var first = true;
      for (final q in p) {
        if (q[0] > fmax) break;
        final o = Offset(x(q[0]), y(q[1]));
        first ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
        first = false;
      }
      if (fill) {
        final area = Path.from(path)
          ..lineTo(x(p.lastWhere((q) => q[0] <= fmax)[0]), 4 + h)
          ..lineTo(x(p.first[0]), 4 + h)
          ..close();
        canvas.drawPath(
            area,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color.withValues(alpha: .35), color.withValues(alpha: 0)],
              ).createShader(Rect.fromLTWH(left, 4, w, h)));
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6);
    }

    for (final o in overlays) {
      line(o.$1, o.$2);
    }
    if (pts.isNotEmpty) line(pts, RC.red, fill: overlays.isEmpty);
    for (final f in peaks.where((f) => f <= fmax)) {
      canvas.drawCircle(Offset(x(f), 8), 3, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ------------------------------------------------------------------ spectrogram
/// rows: time frames, each a list of intensities 0..255 (low → high frequency).
class SpectrogramViewer extends StatelessWidget {
  final List<List<int>> rows;
  final double fmax;
  final double height;
  final String timeLabel;
  const SpectrogramViewer({super.key, required this.rows, this.fmax = 2000, this.height = 170, this.timeLabel = ''});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: rows.isEmpty
                ? Container(color: RC.surface2, child: const Center(child: Text('Sin datos', style: TextStyle(color: RC.muted))))
                : CustomPaint(painter: _SpecPainter(rows)),
          ),
        ),
        const SizedBox(height: 4),
        Row(children: [
          Text('0 Hz', style: const TextStyle(fontSize: 10, color: RC.muted)),
          const Spacer(),
          Text(timeLabel, style: const TextStyle(fontSize: 10, color: RC.muted)),
          const Spacer(),
          Text('${fmax.toStringAsFixed(0)} Hz ↑', style: const TextStyle(fontSize: 10, color: RC.muted)),
        ]),
      ]);
}

Color heat(int v) {
  final t = v / 255.0;
  if (t < .33) return Color.lerp(const Color(0xFF0A0A0B), const Color(0xFF5A0000), t / .33)!;
  if (t < .66) return Color.lerp(const Color(0xFF5A0000), RC.red, (t - .33) / .33)!;
  return Color.lerp(RC.red, RC.yellow, (t - .66) / .34)!;
}

class _SpecPainter extends CustomPainter {
  final List<List<int>> rows;
  _SpecPainter(this.rows);

  @override
  void paint(Canvas canvas, Size size) {
    final nt = rows.length, nf = rows.first.length;
    final cw = size.width / nt, ch = size.height / nf;
    final p = Paint();
    for (var i = 0; i < nt; i++) {
      for (var j = 0; j < nf; j++) {
        p.color = heat(rows[i][j]);
        canvas.drawRect(Rect.fromLTWH(i * cw, size.height - (j + 1) * ch, cw + .6, ch + .6), p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ------------------------------------------------------------------ vibration
class VibrationChart extends StatelessWidget {
  final List<double> t;
  final Map<String, List<double>> axes;
  final double height;
  const VibrationChart({super.key, required this.t, required this.axes, this.height = 160});

  static const colors = {'ax': RC.red, 'ay': RC.blue, 'az': RC.yellow, 'gx': RC.green, 'gy': Colors.purpleAccent, 'gz': Colors.white};

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _VibPainter(t, axes))),
        const SizedBox(height: 6),
        Wrap(spacing: 12, children: [
          for (final k in axes.keys)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 10, height: 3, color: colors[k]),
              const SizedBox(width: 4),
              Text(k.toUpperCase(), style: const TextStyle(fontSize: 10, color: RC.muted)),
            ]),
        ]),
      ]);
}

class _VibPainter extends CustomPainter {
  final List<double> t;
  final Map<String, List<double>> axes;
  _VibPainter(this.t, this.axes);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = RC.surface2.withValues(alpha: .4));
    if (t.length < 2) return;
    final t0 = t.first, t1 = t.last;
    for (final e in axes.entries) {
      final v = e.value;
      if (v.length != t.length) continue;
      final mean = v.reduce((a, b) => a + b) / v.length;
      final amp = v.map((x) => (x - mean).abs()).fold<double>(1e-6, math.max);
      final path = Path();
      for (var i = 0; i < v.length; i++) {
        final o = Offset((t[i] - t0) / (t1 - t0 + 1e-9) * size.width, size.height / 2 - (v[i] - mean) / amp * size.height * .45);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = VibrationChart.colors[e.key] ?? Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ------------------------------------------------------------------ misc
class SafetyBanner extends StatelessWidget {
  const SafetyBanner({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: RC.yellow.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: RC.yellow.withValues(alpha: .6)),
        ),
        child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.warning_amber_rounded, color: RC.yellow),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Usa el análisis con la moto detenida, en un caballete o banco de pruebas. '
              'No manipules el teléfono mientras conduces. Las estimaciones no son un diagnóstico mecánico.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ]),
      );
}

class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(14)});

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
        child: child,
      );
}

List<List<double>> curve(dynamic raw) =>
    [for (final p in (raw as List? ?? const [])) [(p[0] as num).toDouble(), (p[1] as num).toDouble()]];
