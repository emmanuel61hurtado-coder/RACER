import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'circuits.dart';

/// Points as chart series: x = distance (km), y = value.
List<Offset> seriesBy(List<Json> pts, String key, {double Function(double)? conv}) {
  final out = <Offset>[];
  var d = 0.0;
  for (var i = 0; i < pts.length; i++) {
    if (i > 0) {
      d += const Distance().as(
            LengthUnit.Meter,
            LatLng((pts[i - 1]['lat'] as num).toDouble(), (pts[i - 1]['lon'] as num).toDouble()),
            LatLng((pts[i]['lat'] as num).toDouble(), (pts[i]['lon'] as num).toDouble()),
          ) /
          1000;
    }
    final v = ((pts[i][key] ?? 0) as num).toDouble();
    out.add(Offset(d * (AppState.I.imperial ? .621371 : 1), conv == null ? v : conv(v)));
  }
  return out;
}

class RideDetailScreen extends StatefulWidget {
  final int rideId;
  const RideDetailScreen({super.key, required this.rideId});

  @override
  State<RideDetailScreen> createState() => _RideDetailScreenState();
}

class _RideDetailScreenState extends State<RideDetailScreen> {
  Key _key = UniqueKey();
  Json? _ride;
  TrackColor _colorBy = TrackColor.speed;

  void _reload() => setState(() => _key = UniqueKey());

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('SESIÓN'),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.ios_share),
              tooltip: 'Exportar',
              onSelected: _export,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'gpx', child: Text('Exportar GPX')),
                PopupMenuItem(value: 'kml', child: Text('Exportar KML')),
                PopupMenuItem(value: 'csv', child: Text('Exportar CSV')),
              ],
            ),
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? _edit() : v == 'track' ? _saveAsTrack() : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Editar')),
                PopupMenuItem(value: 'track', child: Text('Guardar como pista nueva')),
                PopupMenuItem(value: 'delete', child: Text('Eliminar', style: TextStyle(color: RC.red))),
              ],
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AsyncView<Json>(
              key: _key,
              load: () => Api.ride(widget.rideId),
              builder: (ctx, r, _) {
                _ride = r;
                return _content(r);
              },
            ),
          ),
        ),
      );

  Widget _content(Json r) {
    final pts = (r['points'] as List).cast<Json>();
    final laps = (r['laps'] as List).cast<Json>();
    final finish = r['circuit_id'] == null ? null : _finishOf(r);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      Row(children: [
        Expanded(child: RaceTitle(r['title'] as String, size: 20)),
        ModeBadge(r['mode'] as String),
      ]),
      const SizedBox(height: 4),
      Text(
        [fmtDate(r['started_at'] as String?), bikeName(r, prefix: 'bike_'), if (r['circuit_name'] != null) r['circuit_name']].join(' · '),
        style: const TextStyle(color: RC.muted),
      ),
      if ((r['notes'] as String).isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(r['notes'] as String, style: const TextStyle(fontStyle: FontStyle.italic)),
      ],
      const SizedBox(height: 14),
      SegmentedButton<TrackColor>(
        segments: const [
          ButtonSegment(value: TrackColor.speed, icon: Icon(Icons.speed), label: Text('Velocidad')),
          ButtonSegment(value: TrackColor.lean, icon: Icon(Icons.screen_rotation_alt), label: Text('Inclinación')),
        ],
        selected: {_colorBy},
        onSelectionChanged: (s) => setState(() => _colorBy = s.first),
      ),
      const SizedBox(height: 10),
      Stack(children: [
        RideMap(points: pts, finish: finish, height: 320, colorBy: _colorBy, peaks: true),
        if (pts.isNotEmpty) Positioned(left: 8, right: 8, bottom: 8, child: IgnorePointer(child: _mapValues(r))),
      ]),
      const SizedBox(height: 6),
      _colorBy == TrackColor.speed ? _speedLegend(r) : _leanLegend(r),
      const SectionHeader('Resumen'),
      TileGrid([
        StatTile('Distancia', fmtDist(r['distance_m'], unit: false, digits: 2), unit: distUnit(), icon: Icons.route),
        StatTile('Tiempo en marcha', fmtDuration(r['moving_s']), icon: Icons.timer),
        StatTile('Vel. máxima', fmtSpeed(r['max_speed'], unit: false), unit: speedUnit(), icon: Icons.speed),
        StatTile('Vel. media', fmtSpeed(r['avg_speed'], unit: false), unit: speedUnit(), icon: Icons.av_timer),
        StatTile('Incl. máx izq.', fmtLean(r['max_lean_left']), icon: Icons.rotate_left),
        StatTile('Incl. máx der.', fmtLean(r['max_lean_right']), icon: Icons.rotate_right),
        StatTile('Duración total', fmtDuration(r['duration_s']), icon: Icons.schedule),
        StatTile(
          'Desnivel',
          r['max_alt'] == null ? '—' : '${((r['max_alt'] as num) - (r['min_alt'] as num)).toStringAsFixed(0)}',
          unit: r['max_alt'] == null ? null : 'm',
          icon: Icons.terrain,
        ),
        StatTile('Altitud máx.', fmtAlt(r['max_alt']), icon: Icons.landscape),
        StatTile('Altitud mín.', fmtAlt(r['min_alt']), icon: Icons.south),
      ]),
      const SectionHeader('Aceleración máxima'),
      TileGrid([
        StatTile('Aceleración', fmtG(r['max_accel']), icon: Icons.trending_up),
        StatTile('Frenada', fmtG(r['max_brake']), icon: Icons.trending_down),
        StatTile('Lateral izq.', fmtG(r['max_lat_left']), icon: Icons.west),
        StatTile('Lateral der.', fmtG(r['max_lat_right']), icon: Icons.east),
        StatTile('Vertical', fmtG(r['max_vert']), icon: Icons.height),
      ]),
      const SizedBox(height: 6),
      Text(
        switch (r['acc_source']) {
          'sensor' => 'Medida con el acelerómetro del teléfono.',
          'mixed' => 'Parte medida con el acelerómetro y parte estimada con el GPS.',
          _ => 'Estimada con el GPS. El eje vertical necesita el acelerómetro del teléfono.',
        },
        style: const TextStyle(color: RC.muted, fontSize: 11),
      ),
      if (pts.length > 1) ...[
        const SectionHeader('Velocidad'),
        _chartCard(LineChart(
          series: [ChartSeries(seriesBy(pts, 'speed', conv: speedVal), RC.red, 'Velocidad')],
          yLabel: (v) => v.toStringAsFixed(0),
          xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
        )),
        const SectionHeader('Ángulo de inclinación'),
        _chartCard(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('▲ derecha   ▼ izquierda', style: TextStyle(color: RC.muted, fontSize: 11)),
          const SizedBox(height: 6),
          LineChart(
            series: [ChartSeries(seriesBy(pts, 'lean'), RC.yellow, 'Inclinación')],
            symmetric: true,
            yLabel: (v) => '${v.toStringAsFixed(0)}°',
            xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
          ),
        ])),
        if (pts.any((p) => p['alt'] != null)) ...[
          const SectionHeader('Altitud'),
          _chartCard(LineChart(
            series: [ChartSeries(seriesBy(pts.where((p) => p['alt'] != null).toList(), 'alt'), RC.green, 'Altitud')],
            yLabel: (v) => v.toStringAsFixed(0),
            xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
          )),
        ],
        const SectionHeader('Aceleración (g)'),
        _chartCard(LineChart(
          series: [
            ChartSeries(seriesBy(pts, 'acc_lon'), RC.red, 'Longitudinal'),
            ChartSeries(seriesBy(pts, 'acc_lat'), RC.blue, 'Lateral'),
            if (pts.any((p) => p['acc_vert'] != null)) ChartSeries(seriesBy(pts, 'acc_vert'), RC.yellow, 'Vertical'),
          ],
          symmetric: true,
          fill: false,
          yLabel: (v) => v.toStringAsFixed(1),
          xLabel: (v) => '${v.toStringAsFixed(1)} ${distUnit()}',
        )),
        const SectionHeader('Distribución de inclinación'),
        _leanHistogram(pts),
      ],
      if (laps.isNotEmpty) ...[
        SectionHeader('Vueltas (${laps.length})'),
        _lapsTable(laps, r['best_lap_ms'] as int?),
      ] else if (r['mode'] != 'road' && r['circuit_id'] == null) ...[
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: _edit,
          icon: const Icon(Icons.flag),
          label: const Text('Asignar circuito para calcular vueltas'),
        ),
      ],
    ]);
  }

  LatLng? _finishOf(Json r) => r['circuit_finish_lat'] == null
      ? null
      : LatLng((r['circuit_finish_lat'] as num).toDouble(), (r['circuit_finish_lon'] as num).toDouble());

  Widget _mapValues(Json r) {
    Widget v(String label, String value) => Expanded(
          child: Column(children: [
            Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
            Text(label, style: const TextStyle(fontSize: 9, color: RC.muted, fontWeight: FontWeight.w700)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .78), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        v('V. MÁX', fmtSpeed(r['max_speed'])),
        v('V. MEDIA', fmtSpeed(r['avg_speed'])),
        v('INCL. IZQ', fmtLean(r['max_lean_left'])),
        v('INCL. DER', fmtLean(r['max_lean_right'])),
      ]),
    );
  }

  Widget _leanLegend(Json r) => Row(children: [
        Text('${fmtLean(r['max_lean_left'])} izq.', style: const TextStyle(fontSize: 11, color: RC.muted)),
        const SizedBox(width: 6),
        Expanded(
          child: Container(
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: const LinearGradient(colors: [RC.blue, Color(0xFF6E6E76), RC.red]),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text('der. ${fmtLean(r['max_lean_right'])}', style: const TextStyle(fontSize: 11, color: RC.muted)),
      ]);

  Widget _speedLegend(Json r) => Row(children: [
        Text(fmtSpeed(0), style: const TextStyle(fontSize: 11, color: RC.muted)),
        const SizedBox(width: 6),
        Expanded(
          child: Container(
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: const LinearGradient(colors: [RC.green, RC.yellow, RC.red]),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(fmtSpeed(r['max_speed']), style: const TextStyle(fontSize: 11, color: RC.muted)),
      ]);

  Widget _chartCard(Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(8, 14, 14, 10),
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
        child: child,
      );

  Widget _leanHistogram(List<Json> pts) {
    const buckets = [0, 10, 20, 30, 40, 50];
    final countsL = List.filled(buckets.length, 0), countsR = List.filled(buckets.length, 0);
    for (final p in pts) {
      final l = ((p['lean'] ?? 0) as num).toDouble();
      final idx = buckets.lastIndexWhere((b) => l.abs() >= b);
      if (idx < 0) continue;
      l < 0 ? countsL[idx]++ : countsR[idx]++;
    }
    final total = pts.isEmpty ? 1 : pts.length;
    Widget bar(int c, Color color, bool left) => Expanded(
          child: Align(
            alignment: left ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: (c / total * 2).clamp(0.0, 1.0),
              child: Container(height: 14, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
      child: Column(children: [
        const Row(children: [
          Expanded(child: Text('IZQUIERDA', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, color: RC.muted))),
          SizedBox(width: 64),
          Expanded(child: Text('DERECHA', style: TextStyle(fontSize: 10, color: RC.muted))),
        ]),
        const SizedBox(height: 6),
        for (var i = buckets.length - 1; i >= 0; i--)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              bar(countsL[i], RC.blue, true),
              SizedBox(
                width: 64,
                child: Text(i == buckets.length - 1 ? '${buckets[i]}°+' : '${buckets[i]}–${buckets[i + 1]}°',
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              ),
              bar(countsR[i], RC.red, false),
            ]),
          ),
        const SizedBox(height: 4),
        Text('% del tiempo en cada rango', style: TextStyle(fontSize: 10, color: RC.muted.withValues(alpha: .8))),
      ]),
    );
  }

  Widget _lapsTable(List<Json> laps, int? best) {
    TextStyle h = const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800);
    return Container(
      decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(children: [
            SizedBox(width: 30, child: Text('#', style: h)),
            Expanded(flex: 3, child: Text('TIEMPO', style: h)),
            Expanded(flex: 2, child: Text('GAP', style: h)),
            Expanded(flex: 2, child: Text('V. MÁX', style: h)),
            Expanded(flex: 2, child: Text('INCL.', style: h, textAlign: TextAlign.right)),
          ]),
        ),
        for (final l in laps)
          Container(
            color: l['duration_ms'] == best ? RC.green.withValues(alpha: .12) : null,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              SizedBox(width: 30, child: Text('${l['number']}', style: const TextStyle(fontWeight: FontWeight.w800))),
              Expanded(
                flex: 3,
                child: Text(fmtLap(l['duration_ms']),
                    style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                        color: l['duration_ms'] == best ? RC.green : Colors.white)),
              ),
              Expanded(
                flex: 2,
                child: Text(l['duration_ms'] == best ? 'BEST' : fmtDelta((l['duration_ms'] as int) - best!),
                    style: TextStyle(fontSize: 12, color: l['duration_ms'] == best ? RC.green : RC.muted)),
              ),
              Expanded(flex: 2, child: Text(fmtSpeed(l['max_speed']), style: const TextStyle(fontSize: 12))),
              Expanded(
                flex: 2,
                child: Text('${fmtLean(l['max_lean_left'])}/${fmtLean(l['max_lean_right'])}',
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 12)),
              ),
            ]),
          ),
        const SizedBox(height: 6),
      ]),
    );
  }

  Future<void> _export(String fmt) async {
    final url = Api.exportUrl(widget.rideId, fmt);
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
      toast(context, 'No se pudo abrir $url');
    }
  }

  Future<void> _edit() async {
    final r = _ride;
    if (r == null) return;
    final res = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _EditRide(ride: r)));
    if (res == true) {
      _reload();
      AppState.I.changed();
    }
  }

  /// New circuit whose finish line starts where the ride started (it can be moved on the map).
  Future<void> _saveAsTrack() async {
    final pts = (_ride?['points'] as List?)?.cast<Json>() ?? [];
    if (pts.isEmpty) return toast(context, 'Este recorrido no tiene puntos GPS');
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CircuitFormScreen(template: {
          'name': _ride!['title'],
          'lat': pts.first['lat'],
          'lon': pts.first['lon'],
          'exact': true,
        }),
      ),
    );
    if (ok == true) {
      AppState.I.changed();
      if (mounted) toast(context, 'Pista guardada');
    }
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, 'Eliminar sesión', 'Se borrarán el recorrido, sus puntos GPS y vueltas. No se puede deshacer.')) {
      return;
    }
    await Api.deleteRide(widget.rideId);
    AppState.I.changed();
    if (mounted) Navigator.pop(context);
  }
}

class _EditRide extends StatefulWidget {
  final Json ride;
  const _EditRide({required this.ride});

  @override
  State<_EditRide> createState() => _EditRideState();
}

class _EditRideState extends State<_EditRide> {
  late final title = TextEditingController(text: widget.ride['title'] as String);
  late final notes = TextEditingController(text: widget.ride['notes'] as String);
  late String mode = widget.ride['mode'] as String;
  late int? bikeId = widget.ride['bike_id'] as int?;
  late int? circuitId = widget.ride['circuit_id'] as int?;
  bool saving = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('EDITAR SESIÓN')),
        body: AsyncView<(List<Json>, List<Json>)>(
          load: () async => (await Api.bikes(), await Api.circuits()),
          builder: (ctx, d, _) => ListView(padding: const EdgeInsets.all(16), children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Título')),
            const SizedBox(height: 12),
            TextField(controller: notes, maxLines: 4, decoration: const InputDecoration(labelText: 'Notas')),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: mode,
              decoration: const InputDecoration(labelText: 'Modo'),
              items: [for (final m in modeLabels.keys) DropdownMenuItem(value: m, child: Text(modeLabels[m]!))],
              onChanged: (v) => setState(() => mode = v!),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: bikeId,
              decoration: const InputDecoration(labelText: 'Moto'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Sin moto')),
                for (final b in d.$1) DropdownMenuItem(value: b['id'] as int, child: Text(bikeName(b))),
              ],
              onChanged: (v) => setState(() => bikeId = v),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: circuitId,
              decoration: const InputDecoration(labelText: 'Circuito'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Sin circuito')),
                for (final c in d.$2) DropdownMenuItem(value: c['id'] as int, child: Text(c['name'] as String)),
              ],
              onChanged: (v) => setState(() => circuitId = v),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setState(() => saving = true);
                      try {
                        await Api.updateRide(widget.ride['id'] as int, {
                          'title': title.text,
                          'notes': notes.text,
                          'mode': mode,
                          'bike_id': bikeId,
                          'circuit_id': circuitId,
                        });
                        if (context.mounted) Navigator.pop(context, true);
                      } catch (e) {
                        setState(() => saving = false);
                        if (context.mounted) toast(context, e.toString());
                      }
                    },
              child: const Text('GUARDAR'),
            ),
          ]),
        ),
      );
}
