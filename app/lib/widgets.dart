import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import 'api.dart';
import 'format.dart';
import 'theme.dart';

// ------------------------------------------------------------------ basics

class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final IconData? icon;
  final Color accent;
  const StatTile(this.label, this.value, {super.key, this.unit, this.icon, this.accent = RC.red});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: RC.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: RC.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, size: 14, color: accent), const SizedBox(width: 6)],
              Flexible(
                child: Text(label.toUpperCase(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5, color: RC.muted, fontWeight: FontWeight.w700, letterSpacing: .8)),
              ),
            ]),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(value,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
                if (unit != null) ...[
                  const SizedBox(width: 4),
                  Text(unit!, style: const TextStyle(fontSize: 12, color: RC.muted, fontWeight: FontWeight.w700)),
                ],
              ]),
            ),
          ],
        ),
      );
}

/// Two-column grid of tiles.
class TileGrid extends StatelessWidget {
  final List<Widget> children;
  final int columns;
  const TileGrid(this.children, {super.key, this.columns = 2});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (ctx, c) {
        const gap = 10.0;
        final w = (c.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final ch in children) SizedBox(width: w, child: ch)],
        );
      });
}

class SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const SectionHeader(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Row(children: [
          Container(width: 4, height: 16, color: RC.red),
          const SizedBox(width: 8),
          Expanded(child: RaceTitle(title, size: 15)),
          if (trailing != null) trailing!,
        ]),
      );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 56, color: RC.red),
            const SizedBox(height: 14),
            RaceTitle(title, size: 18),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: RC.muted)),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ]),
        ),
      );
}

/// Loads a future and shows spinner / error with retry.
class AsyncView<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function() reload) builder;
  const AsyncView({super.key, required this.load, required this.builder});

  @override
  State<AsyncView<T>> createState() => _AsyncViewState<T>();
}

class _AsyncViewState<T> extends State<AsyncView<T>> {
  late Future<T> _f;
  int _rev = AppState.I.revision;

  @override
  void initState() {
    super.initState();
    _f = widget.load();
    AppState.I.addListener(_onApp);
  }

  void _onApp() {
    if (AppState.I.revision != _rev) {
      _rev = AppState.I.revision;
      reload();
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    AppState.I.removeListener(_onApp);
    super.dispose();
  }

  Future<void> reload() async {
    final f = widget.load();
    setState(() => _f = f);
    try {
      await f;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _f,
        builder: (ctx, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(color: RC.red));
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off,
              title: 'Sin conexión',
              message: snap.error.toString(),
              action: FilledButton(onPressed: reload, child: const Text('REINTENTAR')),
            );
          }
          return widget.builder(ctx, snap.data as T, reload);
        },
      );
}

void toast(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));

Future<bool> confirmDialog(BuildContext context, String title, String message, {String ok = 'ELIMINAR'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: RC.surface,
      title: RaceTitle(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

class ModeBadge extends StatelessWidget {
  final String mode;
  const ModeBadge(this.mode, {super.key});

  @override
  Widget build(BuildContext context) {
    final icon = {'road': Icons.alt_route, 'circuit': Icons.flag, 'track': Icons.sports_score}[mode] ?? Icons.route;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: mode == 'road' ? RC.surface2 : RC.red.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: mode == 'road' ? RC.line : RC.red),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: mode == 'road' ? Colors.white70 : RC.red),
        const SizedBox(width: 4),
        Text(mode.toUpperCase(),
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
      ]),
    );
  }
}

// ------------------------------------------------------------------ lean gauge

class LeanGauge extends StatelessWidget {
  final double lean; // negative = left
  final double maxLeft;
  final double maxRight;
  final double size;
  const LeanGauge({super.key, required this.lean, this.maxLeft = 0, this.maxRight = 0, this.size = 220});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size * .62,
        child: CustomPaint(painter: _LeanPainter(lean, maxLeft, maxRight)),
      );
}

class _LeanPainter extends CustomPainter {
  final double lean, maxL, maxR;
  _LeanPainter(this.lean, this.maxL, this.maxR);

  static const range = 65.0;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * .95);
    final r = size.width * .44;
    final rect = Rect.fromCircle(center: c, radius: r);
    // background arc (from -range to +range around vertical)
    double ang(double deg) => -math.pi / 2 + deg / 180 * math.pi;
    final sweep = range * 2 / 180 * math.pi;
    canvas.drawArc(rect, ang(-range), sweep, false,
        Paint()
          ..color = RC.surface2
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..strokeCap = StrokeCap.round);
    // filled current lean
    final l = lean.clamp(-range, range);
    canvas.drawArc(rect, ang(0), l / 180 * math.pi, false,
        Paint()
          ..shader = const SweepGradient(colors: [RC.yellow, RC.red]).createShader(rect)
          ..color = RC.red
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..strokeCap = StrokeCap.round);
    // ticks
    final tick = Paint()
      ..color = Colors.white38
      ..strokeWidth = 2;
    for (var d = -60; d <= 60; d += 15) {
      final a = ang(d.toDouble());
      final p1 = c + Offset(math.cos(a), math.sin(a)) * (r - 14);
      final p2 = c + Offset(math.cos(a), math.sin(a)) * (r - 22);
      canvas.drawLine(p1, p2, tick);
    }
    // max markers
    void marker(double deg) {
      if (deg == 0) return;
      final a = ang(deg.clamp(-range, range));
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * r, 5, Paint()..color = Colors.white);
    }

    marker(-maxL);
    marker(maxR);
    // needle (the rider)
    final a = ang(l);
    canvas.drawLine(c, c + Offset(math.cos(a), math.sin(a)) * (r - 26),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round);
    canvas.drawCircle(c, 7, Paint()..color = RC.red);
  }

  @override
  bool shouldRepaint(_LeanPainter o) => o.lean != lean || o.maxL != maxL || o.maxR != maxR;
}

// ------------------------------------------------------------------ line chart

class ChartSeries {
  final List<Offset> points; // x, y
  final Color color;
  final String label;
  const ChartSeries(this.points, this.color, this.label);
}

class LineChart extends StatelessWidget {
  final List<ChartSeries> series;
  final double height;
  final String Function(double) yLabel;
  final String Function(double) xLabel;
  final bool symmetric; // y axis centered on zero (lean)
  final bool fill;
  const LineChart({
    super.key,
    required this.series,
    this.height = 170,
    required this.yLabel,
    required this.xLabel,
    this.symmetric = false,
    this.fill = true,
  });

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _ChartPainter(series, yLabel, xLabel, symmetric, fill)),
        ),
        if (series.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 14, children: [
              for (final s in series)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 12, height: 3, color: s.color),
                  const SizedBox(width: 5),
                  Text(s.label, style: const TextStyle(fontSize: 11, color: RC.muted)),
                ]),
            ]),
          ),
      ]);
}

class _ChartPainter extends CustomPainter {
  final List<ChartSeries> series;
  final String Function(double) yLabel, xLabel;
  final bool symmetric, fill;
  _ChartPainter(this.series, this.yLabel, this.xLabel, this.symmetric, this.fill);

  void _text(Canvas c, String s, Offset at, {TextAlign align = TextAlign.left}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: const TextStyle(color: RC.muted, fontSize: 10)),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = align == TextAlign.right ? at.dx - tp.width : (align == TextAlign.center ? at.dx - tp.width / 2 : at.dx);
    tp.paint(c, Offset(dx, at.dy));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final all = series.expand((s) => s.points).toList();
    if (all.length < 2) return;
    const left = 36.0, bottom = 18.0, top = 6.0;
    final w = size.width - left - 4, h = size.height - bottom - top;
    var minX = all.map((p) => p.dx).reduce(math.min), maxX = all.map((p) => p.dx).reduce(math.max);
    var minY = all.map((p) => p.dy).reduce(math.min), maxY = all.map((p) => p.dy).reduce(math.max);
    if (symmetric) {
      final m = math.max(minY.abs(), maxY.abs()).clamp(10, 90).toDouble();
      minY = -m;
      maxY = m;
    } else {
      minY = math.min(0, minY);
      maxY = maxY <= minY ? minY + 1 : maxY * 1.08;
    }
    if (maxX <= minX) maxX = minX + 1;
    Offset map(Offset p) => Offset(left + (p.dx - minX) / (maxX - minX) * w, top + h - (p.dy - minY) / (maxY - minY) * h);

    final grid = Paint()
      ..color = RC.line
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + h * i / 4;
      canvas.drawLine(Offset(left, y), Offset(left + w, y), grid);
      _text(canvas, yLabel(maxY - (maxY - minY) * i / 4), Offset(left - 4, y - 6), align: TextAlign.right);
    }
    for (var i = 0; i <= 4; i++) {
      final x = left + w * i / 4;
      _text(canvas, xLabel(minX + (maxX - minX) * i / 4), Offset(x, top + h + 4),
          align: i == 0 ? TextAlign.left : (i == 4 ? TextAlign.right : TextAlign.center));
    }
    if (symmetric) {
      final y0 = map(Offset(minX, 0)).dy;
      canvas.drawLine(Offset(left, y0), Offset(left + w, y0), Paint()..color = Colors.white24);
    }
    for (final s in series) {
      if (s.points.length < 2) continue;
      final path = Path();
      final stride = math.max(1, s.points.length ~/ 800);
      for (var i = 0; i < s.points.length; i += stride) {
        final p = map(s.points[i]);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      if (fill && series.length == 1) {
        final base = symmetric ? map(Offset(0, 0)).dy : top + h;
        final area = Path.from(path)
          ..lineTo(map(s.points.last).dx, base)
          ..lineTo(map(s.points.first).dx, base)
          ..close();
        canvas.drawPath(
            area,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [s.color.withValues(alpha: .35), s.color.withValues(alpha: 0)],
              ).createShader(Rect.fromLTWH(left, top, w, h)));
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = s.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ------------------------------------------------------------------ map

const mapTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// OpenStreetMap tiles inverted to a dark theme (no API key needed).
TileLayer darkTileLayer() => TileLayer(
      urlTemplate: mapTiles,
      userAgentPackageName: 'com.racer.racer',
      maxNativeZoom: 19,
      tileBuilder: darkModeTileBuilder,
      // fitting the camera right after layout aborted the pending tiles and left the map blank
      tileProvider: NetworkTileProvider(abortObsoleteRequests: false),
    );

enum TrackColor { speed, lean }

double _maxAbs(List<Json> pts, String key) => pts.map((p) => ((p[key] ?? 0) as num).toDouble().abs()).reduce(math.max);

/// Track drawn in segments colored by speed or by lean angle.
List<Polyline> trackPolylines(List<Json> pts, {double width = 4, TrackColor by = TrackColor.speed}) {
  if (pts.length < 2) return [];
  final key = by == TrackColor.speed ? 'speed' : 'lean';
  final top = _maxAbs(pts, key);
  final out = <Polyline>[];
  const chunk = 4;
  for (var i = 0; i < pts.length - 1; i += chunk) {
    final seg = pts.sublist(i, math.min(i + chunk + 1, pts.length));
    final v = ((seg[seg.length ~/ 2][key] ?? 0) as num).toDouble();
    out.add(Polyline(
      points: [for (final p in seg) LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble())],
      color: by == TrackColor.speed ? RC.speedColor(v, top) : RC.leanColor(v, top),
      strokeWidth: width,
    ));
  }
  return out;
}

Marker dotMarker(LatLng p, Color color, {IconData? icon}) => Marker(
      point: p,
      width: 26,
      height: 26,
      child: Container(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
        child: icon == null ? null : Icon(icon, size: 14, color: Colors.white),
      ),
    );

/// Map that frames [fit] once it is laid out (fitting before layout leaves the tiles blank).
class FittedMap extends StatefulWidget {
  final List<LatLng> fit;
  final List<Widget> layers;
  final double height;
  final bool interactive;
  const FittedMap({super.key, required this.fit, required this.layers, this.height = 260, this.interactive = true});

  @override
  State<FittedMap> createState() => _FittedMapState();
}

class _FittedMapState extends State<FittedMap> {
  final controller = MapController();

  void _fit() {
    if (widget.fit.length < 2) return;
    controller.fitCamera(
      CameraFit.bounds(bounds: LatLngBounds.fromPoints(widget.fit), padding: const EdgeInsets.all(28), maxZoom: 18),
    );
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          height: widget.height,
          child: widget.fit.isEmpty
              ? Container(color: RC.surface, child: const Center(child: Text('Sin datos GPS')))
              : FlutterMap(
                  mapController: controller,
                  options: MapOptions(
                    initialCenter: widget.fit.first,
                    initialZoom: 15,
                    backgroundColor: RC.surface,
                    onMapReady: _fit,
                    interactionOptions: InteractionOptions(
                      flags: widget.interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none,
                    ),
                  ),
                  children: [darkTileLayer(), ...widget.layers],
                ),
        ),
      );
}

class RideMap extends StatelessWidget {
  final List<Json> points;
  final LatLng? finish;
  final double height;
  final bool interactive;
  final TrackColor colorBy;
  final bool peaks; // mark where the maximum speed and lean angles happened
  const RideMap({
    super.key,
    required this.points,
    this.finish,
    this.height = 260,
    this.interactive = true,
    this.colorBy = TrackColor.speed,
    this.peaks = false,
  });

  static LatLng _ll(Json p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble());

  List<Marker> _peak(String key, int sign, Color color, IconData icon, String Function(double) label) {
    Json? best;
    var top = 0.0;
    for (final p in points) {
      final v = ((p[key] ?? 0) as num).toDouble() * sign;
      if (v > top) {
        top = v;
        best = p;
      }
    }
    if (best == null) return const [];
    return [
      Marker(
        point: _ll(best),
        width: 84,
        height: 24,
        alignment: Alignment.topCenter,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color, width: 1.5),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 3),
            Text(label(top), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ll = [for (final p in points) _ll(p)];
    return FittedMap(
      fit: ll,
      height: height,
      interactive: interactive,
      layers: [
        PolylineLayer(polylines: trackPolylines(points, by: colorBy)),
        if (ll.isNotEmpty)
          MarkerLayer(markers: [
            dotMarker(ll.first, RC.green, icon: Icons.play_arrow),
            dotMarker(ll.last, RC.red, icon: Icons.stop),
            if (finish != null) dotMarker(finish!, Colors.black, icon: Icons.sports_score),
            if (peaks) ...[
              ..._peak('speed', 1, RC.yellow, Icons.speed, (v) => fmtSpeed(v)),
              ..._peak('lean', -1, RC.blue, Icons.rotate_left, (v) => fmtLean(v)),
              ..._peak('lean', 1, RC.red, Icons.rotate_right, (v) => fmtLean(v)),
            ],
          ]),
      ],
    );
  }
}
