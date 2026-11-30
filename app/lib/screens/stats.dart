import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';

class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ESTADÍSTICAS')),
        body: AsyncView<(Json, List<Json>)>(
          load: () async => (await Api.stats(), await Api.bikes()),
          builder: (ctx, d, reload) {
            final (s, bikes) = d;
            final byMode = (s['by_mode'] as List).cast<Json>();
            final monthly = (s['monthly'] as List).cast<Json>().reversed.toList();
            final laps = (s['best_laps'] as List).cast<Json>();
            return RefreshIndicator(
              color: RC.red,
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
                TileGrid([
                  StatTile('Salidas', '${s['rides']}', icon: Icons.flag),
                  StatTile('Distancia total', fmtDist(s['distance_m'], unit: false, digits: 0), unit: distUnit(), icon: Icons.route),
                  StatTile('Tiempo en moto', fmtDuration(s['moving_s']), icon: Icons.timer),
                  StatTile('Velocidad máx', fmtSpeed(s['top_speed'], unit: false), unit: speedUnit(), icon: Icons.speed),
                  StatTile('Incl. máx izq.', fmtLean(s['top_lean_left']), icon: Icons.rotate_left),
                  StatTile('Incl. máx der.', fmtLean(s['top_lean_right']), icon: Icons.rotate_right),
                ]),
                const SectionHeader('Por modo'),
                for (final m in ['road', 'circuit', 'track'])
                  _modeRow(m, byMode.where((x) => x['mode'] == m).firstOrNull, (s['distance_m'] as num).toDouble()),
                if (monthly.isNotEmpty) ...[
                  const SectionHeader('Distancia por mes'),
                  _monthly(monthly),
                ],
                if (laps.isNotEmpty) ...[
                  const SectionHeader('Récords en circuito'),
                  for (final l in laps)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.emoji_events, color: RC.yellow),
                          title: Text(l['circuit_name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                          trailing: Text(fmtLap(l['best_lap_ms']),
                              style: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: RC.green, fontSize: 16)),
                        ),
                      ),
                    ),
                ],
                if (bikes.isNotEmpty) ...[
                  const SectionHeader('Por moto'),
                  for (final b in bikes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.two_wheeler, color: RC.red),
                          title: Text(bikeName(b), style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('${b['rides_count']} salidas · ${fmtDuration(b['total_moving_s'])} · '
                              '${fmtSpeed(b['top_speed'])} · ${fmtLean(b['top_lean'])}'),
                          trailing: Text(fmtDist(b['total_distance_m'], digits: 0), style: const TextStyle(fontWeight: FontWeight.w900)),
                        ),
                      ),
                    ),
                ],
              ]),
            );
          },
        ),
      );

  Widget _modeRow(String m, Json? d, double total) {
    final dist = ((d?['distance_m'] ?? 0) as num).toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ModeBadge(m),
            const SizedBox(width: 10),
            Text('${d?['rides'] ?? 0} salidas', style: const TextStyle(color: RC.muted)),
            const Spacer(),
            Text(fmtDist(dist), style: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : dist / total,
              minHeight: 6,
              color: m == 'road' ? Colors.white70 : RC.red,
              backgroundColor: RC.surface2,
            ),
          ),
          const SizedBox(height: 6),
          Text('Tiempo ${fmtDuration(d?['moving_s'] ?? 0)} · vel. máx ${fmtSpeed(d?['top_speed'] ?? 0)}',
              style: const TextStyle(color: RC.muted, fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _monthly(List<Json> months) {
    final maxD = months.map((m) => (m['distance_m'] as num).toDouble()).fold<double>(1, (a, b) => a > b ? a : b);
    return Container(
      height: 180,
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 8),
      decoration: BoxDecoration(color: RC.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: RC.line)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final m in months)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(fmtDist(m['distance_m'], unit: false, digits: 0), style: const TextStyle(fontSize: 9, color: RC.muted)),
                const SizedBox(height: 3),
                Flexible(
                  child: FractionallySizedBox(
                    heightFactor: ((m['distance_m'] as num) / maxD).clamp(0.02, 1.0).toDouble(),
                    child: Container(
                      decoration: const BoxDecoration(
                        color: RC.red,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(fmtMonth(m['month'] as String), style: const TextStyle(fontSize: 9, color: RC.muted)),
              ]),
            ),
          ),
      ]),
    );
  }
}
