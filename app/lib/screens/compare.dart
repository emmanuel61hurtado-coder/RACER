import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'ride_detail.dart';

class CompareScreen extends StatelessWidget {
  final List<int> ids;
  const CompareScreen({super.key, required this.ids});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('COMPARAR')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AsyncView<List<Json>>(load: () => Api.compare(ids), builder: (ctx, rides, _) => _content(rides)),
          ),
        ),
      );

  Color _c(int i) => RC.series[i % RC.series.length];

  Widget _content(List<Json> rides) {
    num best(String k, {bool min = false}) {
      final vals = rides.map((r) => r[k]).whereType<num>();
      if (vals.isEmpty) return -1;
      return min ? vals.reduce((a, b) => a < b ? a : b) : vals.reduce((a, b) => a > b ? a : b);
    }

    TableRow row(String label, String Function(Json) f, {String? key, bool lowerIsBetter = false}) {
      final b = key == null ? null : best(key, min: lowerIsBetter);
      return TableRow(children: [
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(label, style: const TextStyle(color: RC.muted, fontSize: 12))),
        for (final r in rides)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(f(r),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: key != null && r[key] == b && rides.length > 1 ? RC.green : Colors.white,
                )),
          ),
      ]);
    }

    final allPts = [
      for (final r in rides)
        for (final p in (r['points'] as List).cast<Json>()) LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble())
    ];

    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (var i = 0; i < rides.length; i++)
          Chip(
            avatar: CircleAvatar(backgroundColor: _c(i), radius: 6),
            label: Text(rides[i]['title'] as String, style: const TextStyle(fontSize: 12)),
          ),
      ]),
      const SizedBox(height: 12),
      if (allPts.length > 1)
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: 260,
            child: FlutterMap(
              options: MapOptions(
                initialCameraFit: CameraFit.bounds(bounds: LatLngBounds.fromPoints(allPts), padding: const EdgeInsets.all(24)),
              ),
              children: [
                darkTileLayer(),
                PolylineLayer(polylines: [
                  for (var i = 0; i < rides.length; i++)
                    Polyline(
                      points: [
                        for (final p in (rides[i]['points'] as List).cast<Json>())
                          LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble())
                      ],
                      color: _c(i),
                      strokeWidth: 3,
                    ),
                ]),
              ],
            ),
          ),
        ),
      const SectionHeader('Datos'),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
        child: Table(
          columnWidths: const {0: FlexColumnWidth(1.4)},
          children: [
            TableRow(children: [
              const SizedBox(),
              for (var i = 0; i < rides.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Align(alignment: Alignment.centerRight, child: CircleAvatar(backgroundColor: _c(i), radius: 6)),
                ),
            ]),
            row('Modo', (r) => modeLabels[r['mode']]!),
            row('Distancia', (r) => fmtDist(r['distance_m']), key: 'distance_m'),
            row('Tiempo', (r) => fmtDuration(r['moving_s'])),
            row('Vel. máx', (r) => fmtSpeed(r['max_speed']), key: 'max_speed'),
            row('Vel. media', (r) => fmtSpeed(r['avg_speed']), key: 'avg_speed'),
            row('Incl. izq.', (r) => fmtLean(r['max_lean_left']), key: 'max_lean_left'),
            row('Incl. der.', (r) => fmtLean(r['max_lean_right']), key: 'max_lean_right'),
            row('Vueltas', (r) => '${r['laps_count']}'),
            row('Mejor vuelta', (r) => fmtLap(r['best_lap_ms']), key: 'best_lap_ms', lowerIsBetter: true),
          ],
        ),
      ),
      const SectionHeader('Velocidad'),
      _card(LineChart(
        series: [
          for (var i = 0; i < rides.length; i++)
            ChartSeries(seriesBy((rides[i]['points'] as List).cast<Json>(), 'speed', conv: speedVal), _c(i), rides[i]['title'] as String),
        ],
        yLabel: (v) => v.toStringAsFixed(0),
        xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
      )),
      const SectionHeader('Inclinación'),
      _card(LineChart(
        symmetric: true,
        series: [
          for (var i = 0; i < rides.length; i++)
            ChartSeries(seriesBy((rides[i]['points'] as List).cast<Json>(), 'lean'), _c(i), rides[i]['title'] as String),
        ],
        yLabel: (v) => '${v.toStringAsFixed(0)}°',
        xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
      )),
      if (rides.any((r) => (r['laps'] as List).isNotEmpty)) ...[
        const SectionHeader('Vueltas'),
        _card(LineChart(
          fill: false,
          series: [
            for (var i = 0; i < rides.length; i++)
              ChartSeries([
                for (final l in (rides[i]['laps'] as List).cast<Json>())
                  Offset((l['number'] as int).toDouble(), (l['duration_ms'] as int) / 1000)
              ], _c(i), rides[i]['title'] as String),
          ],
          yLabel: (v) => fmtLap(v * 1000).split('.').first,
          xLabel: (v) => 'V${v.toStringAsFixed(0)}',
        )),
      ],
    ]);
  }

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(8, 14, 14, 10),
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
        child: child,
      );
}
