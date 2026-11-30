import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'circuits.dart';
import 'garage.dart';
import 'record.dart';
import 'ride_detail.dart';

class HomeScreen extends StatefulWidget {
  final void Function(int tab) onOpenTab;
  const HomeScreen({super.key, required this.onOpenTab});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String mode = 'road';
  int? bikeId;
  int? circuitId;
  bool simulate = false;

  Future<(List<Json>, List<Json>, Json)> _load() async {
    final r = await Future.wait([Api.bikes(), Api.circuits(), Api.stats()]);
    return (r[0] as List<Json>, r[1] as List<Json>, r[2] as Json);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: RC.red, borderRadius: BorderRadius.circular(4)),
              child: const Text('R', style: TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
            ),
            const SizedBox(width: 8),
            const Text('RACER'),
          ]),
        ),
        body: AsyncView<(List<Json>, List<Json>, Json)>(
          load: _load,
          builder: (ctx, data, reload) {
            final (bikes, circuits, stats) = data;
            if (bikeId != null && !bikes.any((b) => b['id'] == bikeId)) bikeId = null;
            bikeId ??= bikes.isNotEmpty ? bikes.first['id'] as int : null;
            if (circuitId != null && !circuits.any((c) => c['id'] == circuitId)) circuitId = null;
            final bike = bikes.where((b) => b['id'] == bikeId).firstOrNull;
            final circuit = circuits.where((c) => c['id'] == circuitId).firstOrNull;
            return RefreshIndicator(
              onRefresh: reload,
              color: RC.red,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                _hero(stats),
                const SectionHeader('¿Dónde ruedas hoy?'),
                _modeSelector(),
                const SizedBox(height: 14),
                _bikePicker(bikes, bike),
                if (mode != 'road') ...[const SizedBox(height: 10), _circuitPicker(circuits, circuit)],
                if (bike != null) ...[const SizedBox(height: 10), _pressureCard(bike)],
                const SizedBox(height: 24),
                Center(child: _goButton(bike, circuit)),
                const SizedBox(height: 10),
                Center(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Switch(value: simulate, activeTrackColor: RC.red, onChanged: (v) => setState(() => simulate = v)),
                    const Text('Modo demo (simular GPS)', style: TextStyle(color: RC.muted)),
                  ]),
                ),
                if (stats['last_ride'] != null) ...[
                  const SectionHeader('Última salida'),
                  _lastRide(stats['last_ride'] as Json),
                ],
              ]),
            );
          },
        ),
      );

  Widget _hero(Json s) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(colors: [RC.redDark, Color(0xFF1A0000)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Hola, ${AppState.I.profile['name'] ?? 'Rider'}', style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 2),
          const RaceTitle('Tu aventura empieza aquí', size: 22),
          const SizedBox(height: 14),
          Row(children: [
            _heroStat(fmtDist(s['distance_m'], unit: false, digits: 0), distUnit()),
            _heroStat('${s['rides']}', 'salidas'),
            _heroStat(fmtSpeed(s['top_speed'], unit: false), speedUnit()),
            _heroStat(fmtLean(_maxNum(s['top_lean_left'], s['top_lean_right'])), 'incl.'),
          ]),
        ]),
      );

  num _maxNum(dynamic a, dynamic b) => ((a ?? 0) as num) > ((b ?? 0) as num) ? a as num : (b ?? 0) as num;

  Widget _heroStat(String v, String l) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(child: Text(v, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic))),
          Text(l.toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.white60, fontWeight: FontWeight.w700)),
        ]),
      );

  Widget _modeSelector() {
    Widget opt(String m, IconData icon, String sub) {
      final sel = mode == m;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => mode = m),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: sel ? RC.red : RC.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: sel ? RC.red : RC.line),
            ),
            child: Column(children: [
              Icon(icon, color: Colors.white),
              const SizedBox(height: 6),
              RaceTitle(modeLabels[m]!, size: 14),
              Text(sub, style: TextStyle(fontSize: 10, color: sel ? Colors.white70 : RC.muted)),
            ]),
          ),
        ),
      );
    }

    return Row(children: [
      opt('road', Icons.alt_route, 'Carretera'),
      const SizedBox(width: 8),
      opt('circuit', Icons.flag, 'Circuito'),
      const SizedBox(width: 8),
      opt('track', Icons.sports_score, 'Track day'),
    ]);
  }

  Widget _pickerTile({required IconData icon, required String label, required String value, required VoidCallback onTap}) =>
      Material(
        color: RC.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: RC.line)),
            child: Row(children: [
              Icon(icon, color: RC.red),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label.toUpperCase(), style: const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w700)),
                  Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: RC.muted),
            ]),
          ),
        ),
      );

  Widget _bikePicker(List<Json> bikes, Json? bike) => _pickerTile(
        icon: Icons.two_wheeler,
        label: 'Moto',
        value: bike == null ? 'Añade tu moto al garaje' : bikeName(bike),
        onTap: () async {
          if (bikes.isEmpty) {
            final saved = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => const BikeFormScreen()));
            if (saved != null) {
              bikeId = saved['id'] as int;
              AppState.I.changed();
            }
            return;
          }
          final id = await _sheet<int>('Elige tu moto', [
            for (final b in bikes) (b['id'] as int, bikeName(b), '${b['rides_count']} salidas · ${fmtDist(b['total_distance_m'])}'),
          ]);
          if (id != null) setState(() => bikeId = id);
        },
      );

  Widget _circuitPicker(List<Json> circuits, Json? c) => _pickerTile(
        icon: Icons.flag,
        label: 'Circuito (cronometraje de vueltas)',
        value: c == null ? 'Sin circuito — solo telemetría' : '${c['name']} · ${c['country']}',
        onTap: () async {
          final id = await _sheet<int>('Elige el circuito', [
            (-1, 'Sin circuito', 'Grabar sin cronometrar vueltas'),
            for (final c in circuits)
              (c['id'] as int, c['name'] as String, '${c['country']} · mejor vuelta ${fmtLap(c['best_lap_ms'])}'),
            (-2, '+ Gestionar circuitos', 'Crear o editar la línea de meta'),
          ]);
          if (id == null) return;
          if (id == -2) {
            if (!mounted) return;
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const CircuitsScreen()));
            AppState.I.changed();
            return;
          }
          setState(() => circuitId = id == -1 ? null : id);
        },
      );

  Widget _pressureCard(Json b) {
    final track = mode != 'road';
    final f = b[track ? 'track_front_pressure' : 'road_front_pressure'];
    final r = b[track ? 'track_rear_pressure' : 'road_rear_pressure'];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RC.line)),
      child: Row(children: [
        const Icon(Icons.tire_repair, color: RC.yellow),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('PRESIÓN EN FRÍO · ${track ? 'PISTA' : 'CARRETERA'}',
                style: const TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('Del. ${fmtPressure(f)}   ·   Tras. ${fmtPressure(r)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (_tyres(b).isNotEmpty) Text(_tyres(b), style: const TextStyle(fontSize: 12, color: RC.muted)),
          ]),
        ),
      ]),
    );
  }

  String _tyres(Json b) {
    String side(String p) => '${b['${p}_tyre']} ${b['${p}_size']}'.trim();
    final parts = [side('front'), side('rear')].where((s) => s.isNotEmpty);
    return parts.join(' / ');
  }

  Widget _goButton(Json? bike, Json? circuit) => GestureDetector(
        onTap: () => _go(bike, circuit),
        child: Container(
          width: 150,
          height: 150,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: RC.red,
            boxShadow: [BoxShadow(color: RC.red.withValues(alpha: .55), blurRadius: 40, spreadRadius: 4)],
            border: Border.all(color: Colors.white24, width: 6),
          ),
          child: const Center(
            child: Text('GO!', style: TextStyle(fontSize: 44, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
          ),
        ),
      );

  Future<void> _go(Json? bike, Json? circuit) async {
    final finished = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => RecordScreen(
          mode: mode,
          bike: bike,
          circuit: mode == 'road' ? null : circuit,
          simulate: simulate,
        ),
      ),
    );
    AppState.I.changed();
    if (finished != null && mounted) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => RideDetailScreen(rideId: finished['id'] as int)));
    }
  }

  Widget _lastRide(Json r) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RideDetailScreen(rideId: r['id'] as int))),
          title: Text(r['title'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
              '${fmtDate(r['started_at'] as String?)}\n${fmtDist(r['distance_m'])} · ${fmtSpeed(r['max_speed'])} máx · ${fmtLean(_maxNum(r['max_lean_left'], r['max_lean_right']))}'),
          isThreeLine: true,
          trailing: ModeBadge(r['mode'] as String),
        ),
      );

  Future<T?> _sheet<T>(String title, List<(T, String, String)> options) => showModalBottomSheet<T>(
        context: context,
        backgroundColor: RC.surface,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
              RaceTitle(title),
              const SizedBox(height: 8),
              for (final o in options)
                ListTile(
                  title: Text(o.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(o.$3, style: const TextStyle(color: RC.muted)),
                  onTap: () => Navigator.pop(ctx, o.$1),
                ),
            ]),
          ),
        ),
      );
}
