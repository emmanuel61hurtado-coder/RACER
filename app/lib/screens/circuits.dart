import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'catalog.dart';

class CircuitsScreen extends StatelessWidget {
  const CircuitsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('CIRCUITOS'), actions: [
          TextButton.icon(
            icon: const Icon(Icons.public),
            label: const Text('Catálogo'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CircuitCatalogScreen())),
          ),
        ]),
        floatingActionButton: FloatingActionButton(
          backgroundColor: RC.red,
          foregroundColor: Colors.white,
          onPressed: () async {
            final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const CircuitFormScreen()));
            if (ok == true) AppState.I.changed();
          },
          child: const Icon(Icons.add),
        ),
        body: AsyncView<List<Json>>(
          load: Api.circuits,
          builder: (ctx, list, _) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final c = list[i];
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.flag, color: RC.red),
                  title: Text(c['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${c['country']}${c['length_m'] != null ? ' · ${fmtDist(c['length_m'], digits: 2)}' : ''}\n'
                    '${c['sessions']} sesiones · mejor vuelta ${fmtLap(c['best_lap_ms'])}',
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.edit, size: 18, color: RC.muted),
                  onTap: () async {
                    final ok = await Navigator.push<bool>(ctx, MaterialPageRoute(builder: (_) => CircuitFormScreen(circuit: c)));
                    if (ok == true) AppState.I.changed();
                  },
                ),
              );
            },
          ),
        ),
      );
}

class CircuitFormScreen extends StatefulWidget {
  final Json? circuit;

  /// Catalog track or recorded ride to start a new circuit from (name, location, length_m, lat, lon).
  final Json? template;
  const CircuitFormScreen({super.key, this.circuit, this.template});

  @override
  State<CircuitFormScreen> createState() => _CircuitFormScreenState();
}

class _CircuitFormScreenState extends State<CircuitFormScreen> {
  late final name = TextEditingController(text: (widget.circuit ?? widget.template)?['name'] as String? ?? '');
  late final country = TextEditingController(text: (widget.circuit?['country'] ?? widget.template?['location']) as String? ?? '');
  late final length = TextEditingController(text: (widget.circuit ?? widget.template)?['length_m']?.toString() ?? '');
  late double radius = ((widget.circuit?['gate_radius_m'] ?? 30) as num).toDouble();
  bool placed = false; // the rider set the finish line
  late LatLng finish = widget.circuit == null
      ? (widget.template == null
          ? const LatLng(4.6097, -74.0817)
          : LatLng((widget.template!['lat'] as num).toDouble(), (widget.template!['lon'] as num).toDouble()))
      : LatLng((widget.circuit!['finish_lat'] as num).toDouble(), (widget.circuit!['finish_lon'] as num).toDouble());

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.circuit == null ? 'NUEVO CIRCUITO' : 'EDITAR CIRCUITO'),
          actions: [
            if (widget.circuit != null)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await confirmDialog(context, 'Eliminar circuito', 'Las sesiones se conservarán sin circuito.')) return;
                  await Api.deleteCircuit(widget.circuit!['id'] as int);
                  if (context.mounted) Navigator.pop(context, true);
                },
              ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nombre *')),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: country, decoration: const InputDecoration(labelText: 'País'))),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(controller: length, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Longitud (m)')),
            ),
          ]),
          const SectionHeader('Línea de meta'),
          const Text('Toca el mapa para colocar la línea de meta. Las vueltas se cronometran cada vez que pasas por ella.',
              style: TextStyle(color: RC.muted, fontSize: 12)),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 320,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: finish,
                  initialZoom: widget.template != null && widget.template!['exact'] != true ? 15 : 16,
                  onTap: (_, p) => setState(() {
                    finish = p;
                    placed = true;
                  }),
                ),
                children: [
                  darkTileLayer(),
                  CircleLayer(circles: [
                    CircleMarker(
                      point: finish,
                      radius: radius,
                      useRadiusInMeter: true,
                      color: RC.red.withValues(alpha: .25),
                      borderColor: RC.red,
                      borderStrokeWidth: 2,
                    ),
                  ]),
                  MarkerLayer(markers: [dotMarker(finish, Colors.black, icon: Icons.sports_score)]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text('${finish.latitude.toStringAsFixed(6)}, ${finish.longitude.toStringAsFixed(6)}',
              style: const TextStyle(color: RC.muted, fontSize: 12)),
          const SizedBox(height: 10),
          Text('Radio de detección: ${radius.toStringAsFixed(0)} m'),
          Slider(value: radius, min: 10, max: 80, divisions: 14, activeColor: RC.red, onChanged: (v) => setState(() => radius = v)),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (name.text.trim().isEmpty) return toast(context, 'El nombre es obligatorio');
              if (widget.template != null && widget.template!['exact'] != true && !placed) {
                return toast(context, 'Toca el mapa para colocar la línea de meta: el catálogo solo indica dónde está la pista');
              }
              try {
                await Api.saveCircuit({
                  'name': name.text.trim(),
                  'country': country.text.trim(),
                  'length_m': double.tryParse(length.text),
                  'finish_lat': finish.latitude,
                  'finish_lon': finish.longitude,
                  'gate_radius_m': radius,
                }, id: widget.circuit?['id'] as int?);
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                if (context.mounted) toast(context, e.toString());
              }
            },
            child: const Text('GUARDAR'),
          ),
        ]),
      );
}
