import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../format.dart';
import '../recorder.dart';
import '../theme.dart';
import '../widgets.dart';

class RecordScreen extends StatefulWidget {
  final String mode;
  final Json? bike;
  final Json? circuit;
  final bool simulate;
  const RecordScreen({super.key, required this.mode, this.bike, this.circuit, required this.simulate});

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  late final Recorder rec;
  final map = MapController();
  bool showMap = true;
  bool stopping = false;
  int countdown = 3;

  @override
  void initState() {
    super.initState();
    rec = Recorder(
      mode: widget.mode,
      bikeId: widget.bike?['id'] as int?,
      circuit: widget.circuit,
      simulate: widget.simulate,
      autoPause: AppState.I.profile['auto_pause'] == true,
    );
    rec.addListener(_follow);
    _countdown();
  }

  Future<void> _countdown() async {
    for (var i = 3; i > 0; i--) {
      if (!mounted) return;
      setState(() => countdown = i);
      await Future.delayed(const Duration(milliseconds: 700));
    }
    if (!mounted) return;
    setState(() => countdown = 0);
    await rec.start();
  }

  void _follow() {
    if (showMap && rec.track.isNotEmpty) {
      try {
        map.move(rec.track.last.pos, map.camera.zoom);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    rec.removeListener(_follow);
    rec.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    final ok = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RC.surface,
        title: const RaceTitle('¿Terminar sesión?'),
        content: Text('${fmtDist(rec.distance)} · ${fmtDuration(rec.moving.inSeconds)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Descartar', style: TextStyle(color: RC.muted))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Seguir')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('GUARDAR')),
        ],
      ),
    );
    if (ok == null || !mounted) return;
    setState(() => stopping = true);
    if (ok == 'discard') {
      await rec.discard();
      if (mounted) Navigator.pop(context);
      return;
    }
    try {
      final ride = await rec.stop();
      if (mounted) Navigator.pop(context, ride);
    } catch (e) {
      if (mounted) {
        setState(() => stopping = false);
        toast(context, 'No se pudo guardar: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && countdown == 0) _stop();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: countdown > 0
                ? Center(
                    child: Text('$countdown',
                        style: const TextStyle(fontSize: 140, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: RC.red)))
                : ListenableBuilder(listenable: rec, builder: (ctx, _) => _body()),
          ),
        ),
      );

  Widget _body() {
    if (stopping) {
      return const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: RC.red),
          SizedBox(height: 14),
          Text('Analizando tu sesión…'),
        ]),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(children: [
          _topBar(),
          if (rec.error != null)
            Container(
              width: double.infinity,
              color: RC.redDark,
              padding: const EdgeInsets.all(8),
              child: Text(rec.error!, textAlign: TextAlign.center),
            ),
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
              const SizedBox(height: 8),
              _speed(),
              const SizedBox(height: 4),
              Center(child: LeanGauge(lean: rec.lean, maxLeft: rec.maxLeanL, maxRight: rec.maxLeanR, size: 240)),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _leanLabel('IZQ', rec.maxLeanL),
                Text(fmtLean(rec.lean.abs()), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
                _leanLabel('DER', rec.maxLeanR),
              ]),
              if (rec.hasCircuit) ...[const SizedBox(height: 12), _lapPanel()],
              const SizedBox(height: 12),
              TileGrid([
                StatTile('Tiempo', fmtDuration(rec.moving.inSeconds), icon: Icons.timer),
                StatTile('Distancia', fmtDist(rec.distance, unit: false, digits: 2), unit: distUnit(), icon: Icons.route),
                StatTile('Vel. máx', fmtSpeed(rec.maxSpeed, unit: false), unit: speedUnit(), icon: Icons.speed),
                StatTile('Vel. media', fmtSpeed(rec.moving.inSeconds == 0 ? 0 : rec.distance / rec.moving.inSeconds * 3.6, unit: false),
                    unit: speedUnit(), icon: Icons.av_timer),
              ]),
              const SizedBox(height: 12),
              if (showMap) _map(),
              const SizedBox(height: 100),
            ]),
          ),
          _controls(),
        ]),
      ),
    );
  }

  Widget _topBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
        child: Row(children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: rec.isPaused ? RC.yellow : RC.red, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          RaceTitle(
            rec.paused ? 'Pausa' : (rec.autoPaused ? 'Auto-pausa' : (widget.simulate ? 'Demo · REC' : 'REC')),
            size: 14,
            color: rec.isPaused ? RC.yellow : Colors.white,
          ),
          const SizedBox(width: 10),
          ModeBadge(widget.mode),
          const Spacer(),
          if (!widget.simulate)
            Text(rec.gpsAccuracy == null ? 'GPS…' : 'GPS ±${rec.gpsAccuracy!.toStringAsFixed(0)} m',
                style: const TextStyle(color: RC.muted, fontSize: 12)),
          IconButton(
            tooltip: 'Recalibrar inclinación',
            onPressed: rec.sensorLean ? rec.recalibrate : null,
            icon: const Icon(Icons.screen_rotation_alt, size: 20),
          ),
          IconButton(
            tooltip: showMap ? 'Ocultar mapa' : 'Mostrar mapa',
            onPressed: () => setState(() => showMap = !showMap),
            icon: Icon(showMap ? Icons.map : Icons.map_outlined, size: 20),
          ),
        ]),
      );

  Widget _speed() => Column(children: [
        Text(fmtSpeed(rec.speed, unit: false),
            style: const TextStyle(fontSize: 110, height: 1, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
        Text(speedUnit().toUpperCase(), style: const TextStyle(color: RC.muted, fontWeight: FontWeight.w800, letterSpacing: 2)),
      ]);

  Widget _leanLabel(String side, double v) => Column(children: [
        Text('MÁX $side', style: const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w700)),
        Text(fmtLean(v), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
      ]);

  Widget _lapPanel() {
    final delta = rec.lastLapDelta;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RC.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: RC.red.withValues(alpha: .6)),
      ),
      child: Column(children: [
        Row(children: [
          RaceTitle('Vuelta ${rec.lapTimes.length + (rec.currentLapMs > 0 ? 1 : 0)}', size: 13, color: RC.red),
          const Spacer(),
          Text(widget.circuit?['name'] as String? ?? '', style: const TextStyle(color: RC.muted, fontSize: 12)),
        ]),
        const SizedBox(height: 4),
        Text(rec.currentLapMs == 0 ? 'Cruza la meta…' : fmtLap(rec.currentLapMs),
            style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, fontFeatures: [FontFeature.tabularFigures()])),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: _lapStat('Última', fmtLap(rec.lastLap))),
          Expanded(child: _lapStat('Mejor', fmtLap(rec.bestLap), color: RC.green)),
          Expanded(
            child: _lapStat('Delta', delta == null ? '—' : fmtDelta(delta), color: delta == null ? null : (delta <= 0 ? RC.green : RC.red)),
          ),
        ]),
      ]),
    );
  }

  Widget _lapStat(String l, String v, {Color? color}) => Column(children: [
        Text(l.toUpperCase(), style: const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w700)),
        Text(v, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
      ]);

  Widget _map() {
    final pts = [for (final s in rec.track) s.toJson()];
    final center = rec.track.isNotEmpty ? rec.track.last.pos : (rec.finish ?? const LatLng(4.6097, -74.0817));
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 240,
        child: FlutterMap(
          mapController: map,
          options: MapOptions(initialCenter: center, initialZoom: widget.mode == 'road' ? 14 : 16),
          children: [
            darkTileLayer(),
            PolylineLayer(polylines: speedPolylines(pts)),
            MarkerLayer(markers: [
              if (rec.finish != null) dotMarker(rec.finish!, Colors.black, icon: Icons.sports_score),
              if (rec.track.isNotEmpty) dotMarker(rec.track.last.pos, RC.red, icon: Icons.navigation),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _controls() => Container(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 18),
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _roundBtn(rec.paused ? Icons.play_arrow : Icons.pause, rec.paused ? 'REANUDAR' : 'PAUSA', RC.surface2, rec.togglePause),
          _roundBtn(Icons.stop, 'STOP', RC.red, _stop, big: true),
        ]),
      );

  Widget _roundBtn(IconData icon, String label, Color color, VoidCallback onTap, {bool big = false}) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: color,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: rec.running ? onTap : null,
              child: SizedBox(width: big ? 78 : 64, height: big ? 78 : 64, child: Icon(icon, size: big ? 38 : 30)),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
        ],
      );
}
