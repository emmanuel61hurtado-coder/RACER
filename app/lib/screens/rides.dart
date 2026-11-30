import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'compare.dart';
import 'ride_detail.dart';

class RidesScreen extends StatefulWidget {
  final int? bikeId;
  final String? title;
  const RidesScreen({super.key, this.bikeId, this.title});

  @override
  State<RidesScreen> createState() => _RidesScreenState();
}

class _RidesScreenState extends State<RidesScreen> {
  String? mode;
  final selected = <int>{};
  bool selecting = false;
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(selecting ? '${selected.length} seleccionados' : (widget.title ?? 'RECORRIDOS')),
          actions: [
            if (selecting)
              TextButton(
                onPressed: selected.length >= 2
                    ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => CompareScreen(ids: selected.toList())))
                    : null,
                child: const Text('COMPARAR'),
              ),
            IconButton(
              tooltip: selecting ? 'Cancelar' : 'Comparar recorridos',
              icon: Icon(selecting ? Icons.close : Icons.compare_arrows),
              onPressed: () => setState(() {
                selecting = !selecting;
                selected.clear();
              }),
            ),
          ],
        ),
        body: Column(children: [
          SizedBox(
            height: 50,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
              for (final m in [null, 'road', 'circuit', 'track'])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(m == null ? 'Todos' : modeLabels[m]!),
                    selected: mode == m,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      mode = m;
                      _key = UniqueKey();
                    }),
                  ),
                ),
            ]),
          ),
          Expanded(
            child: AsyncView<List<Json>>(
              key: _key,
              load: () => Api.rides(mode: mode, bikeId: widget.bikeId),
              builder: (ctx, rides, reload) => rides.isEmpty
                  ? const EmptyState(
                      icon: Icons.route,
                      title: 'Sin recorridos',
                      message: 'Pulsa GO! en la pestaña Ride para grabar tu primera salida.',
                    )
                  : RefreshIndicator(
                      color: RC.red,
                      onRefresh: reload,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: rides.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) => _card(rides[i]),
                      ),
                    ),
            ),
          ),
        ]),
      );

  Widget _card(Json r) {
    final id = r['id'] as int;
    final sel = selected.contains(id);
    final lean = [(r['max_lean_left'] ?? 0) as num, (r['max_lean_right'] ?? 0) as num].reduce((a, b) => a > b ? a : b);
    return Material(
      color: sel ? RC.red.withValues(alpha: .15) : RC.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onLongPress: () => setState(() {
          selecting = true;
          selected.add(id);
        }),
        onTap: () {
          if (selecting) {
            setState(() => sel ? selected.remove(id) : selected.add(id));
          } else {
            Navigator.push(context, MaterialPageRoute(builder: (_) => RideDetailScreen(rideId: id)));
          }
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sel ? RC.red : RC.line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (selecting) ...[
                Icon(sel ? Icons.check_circle : Icons.radio_button_unchecked, color: sel ? RC.red : RC.muted, size: 20),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(r['title'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              ModeBadge(r['mode'] as String),
            ]),
            const SizedBox(height: 4),
            Text(
              [fmtDate(r['started_at'] as String?), bikeName(r, prefix: 'bike_'), if (r['circuit_name'] != null) r['circuit_name']]
                  .join(' · '),
              style: const TextStyle(color: RC.muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Row(children: [
              _mini(Icons.route, fmtDist(r['distance_m'])),
              _mini(Icons.timer, fmtDuration(r['moving_s'])),
              _mini(Icons.speed, fmtSpeed(r['max_speed'])),
              _mini(Icons.rotate_right, fmtLean(lean)),
            ]),
            if (r['best_lap_ms'] != null) ...[
              const SizedBox(height: 8),
              Text('🏁 ${r['laps_count']} vueltas · mejor ${fmtLap(r['best_lap_ms'])}',
                  style: const TextStyle(color: RC.green, fontWeight: FontWeight.w700, fontSize: 12)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _mini(IconData i, String v) => Expanded(
        child: Row(children: [
          Icon(i, size: 14, color: RC.red),
          const SizedBox(width: 4),
          Flexible(child: Text(v, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
        ]),
      );
}
