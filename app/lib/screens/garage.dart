import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'catalog.dart';
import 'rides.dart';

Color hexColor(String? s) {
  try {
    return Color(int.parse((s ?? '#E10600').replaceFirst('#', 'FF'), radix: 16));
  } catch (_) {
    return RC.red;
  }
}

class GarageScreen extends StatelessWidget {
  const GarageScreen({super.key});

  Future<void> _add(BuildContext context) async {
    final saved = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => const BikeFormScreen()));
    if (saved != null) AppState.I.changed();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('MI GARAJE')),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: RC.red,
          foregroundColor: Colors.white,
          onPressed: () => _add(context),
          icon: const Icon(Icons.add),
          label: const Text('AÑADIR MOTO', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: AsyncView<List<Json>>(
          load: Api.bikes,
          builder: (ctx, bikes, reload) => bikes.isEmpty
              ? EmptyState(
                  icon: Icons.two_wheeler,
                  title: 'Garaje vacío',
                  message: 'Añade tus motos para organizar tus recorridos y guardar las presiones de tus neumáticos.',
                  action: FilledButton(onPressed: () => _add(ctx), child: const Text('AÑADIR MOTO')),
                )
              : _BikeList(bikes: bikes),
        ),
      );
}

class _BikeList extends StatefulWidget {
  final List<Json> bikes;
  const _BikeList({required this.bikes});

  @override
  State<_BikeList> createState() => _BikeListState();
}

class _BikeListState extends State<_BikeList> {
  late List<Json> bikes = [...widget.bikes];

  @override
  void didUpdateWidget(covariant _BikeList old) {
    super.didUpdateWidget(old);
    bikes = [...widget.bikes];
  }

  Future<void> _reorder(int oldI, int newI) async {
    setState(() {
      bikes.insert(newI, bikes.removeAt(oldI));
    });
    try {
      await Api.reorderBikes([for (final b in bikes) b['id'] as int]);
    } catch (e) {
      if (mounted) toast(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        itemCount: bikes.length,
        onReorderItem: _reorder,
        header: bikes.length > 1
            ? const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('Mantén pulsado y arrastra para reordenar tus motos', style: TextStyle(color: RC.muted, fontSize: 12)),
              )
            : null,
        itemBuilder: (ctx, i) {
          final b = bikes[i];
          return Padding(
            key: ValueKey(b['id']),
            padding: const EdgeInsets.only(bottom: 10),
            child: _BikeCard(bike: b, primary: i == 0),
          );
        },
      );
}

class _BikeCard extends StatelessWidget {
  final Json bike;
  final bool primary;
  const _BikeCard({required this.bike, required this.primary});

  @override
  Widget build(BuildContext context) {
    final color = hexColor(bike['color'] as String?);
    return Material(
      color: RC.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BikeDetailScreen(bikeId: bike['id'] as int))),
        child: Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: RC.line)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            Container(
              height: 86,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [color, color.withValues(alpha: .15)], begin: Alignment.centerLeft, end: Alignment.centerRight),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                const Icon(Icons.two_wheeler, size: 48, color: Colors.white),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if ((bike['nickname'] as String).isNotEmpty)
                      Text(bike['nickname'] as String, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    RaceTitle('${bike['brand']} ${bike['model']}', size: 18),
                    Text([if (bike['year'] != null) '${bike['year']}', if (bike['displacement'] != null) '${bike['displacement']} cc'].join(' · '),
                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ]),
                ),
                if (primary)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                    child: const Text('PRINCIPAL', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900)),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                _s('Salidas', '${bike['rides_count']}'),
                _s('Distancia', fmtDist(bike['total_distance_m'], digits: 0)),
                _s('Vel. máx', fmtSpeed(bike['top_speed'])),
                _s('Incl. máx', fmtLean(bike['top_lean'])),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _s(String l, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.toUpperCase(), style: const TextStyle(fontSize: 9.5, color: RC.muted, fontWeight: FontWeight.w700)),
          FittedBox(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic))),
        ]),
      );
}

class BikeDetailScreen extends StatefulWidget {
  final int bikeId;
  const BikeDetailScreen({super.key, required this.bikeId});

  @override
  State<BikeDetailScreen> createState() => _BikeDetailScreenState();
}

class _BikeDetailScreenState extends State<BikeDetailScreen> {
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('MOTO')),
        body: AsyncView<Json>(
          key: _key,
          load: () => Api.bike(widget.bikeId),
          builder: (ctx, b, _) => ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
            _BikeCard(bike: b, primary: false),
            const SectionHeader('Neumáticos'),
            TileGrid([
              StatTile('Delantero', (b['front_tyre'] as String).isEmpty ? '—' : b['front_tyre'] as String,
                  unit: b['front_size'] as String, icon: Icons.tire_repair),
              StatTile('Trasero', (b['rear_tyre'] as String).isEmpty ? '—' : b['rear_tyre'] as String,
                  unit: b['rear_size'] as String, icon: Icons.tire_repair),
            ]),
            const SectionHeader('Presiones en frío'),
            TileGrid([
              StatTile('Carretera · del.', fmtPressure(b['road_front_pressure']), icon: Icons.alt_route, accent: RC.yellow),
              StatTile('Carretera · tras.', fmtPressure(b['road_rear_pressure']), icon: Icons.alt_route, accent: RC.yellow),
              StatTile('Pista · del.', fmtPressure(b['track_front_pressure']), icon: Icons.sports_score),
              StatTile('Pista · tras.', fmtPressure(b['track_rear_pressure']), icon: Icons.sports_score),
            ]),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.history),
                  label: const Text('Recorridos'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => RidesScreen(bikeId: widget.bikeId, title: '${b['brand']} ${b['model']}'.toUpperCase())),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.edit),
                  label: const Text('EDITAR'),
                  onPressed: () async {
                    final saved = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => BikeFormScreen(bike: b)));
                    if (saved != null) {
                      setState(() => _key = UniqueKey());
                      AppState.I.changed();
                    }
                  },
                ),
              ),
            ]),
            if (((b['catalog_id'] ?? '') as String).isNotEmpty)
              ExpansionTile(
                title: const Text('Ficha técnica', style: TextStyle(fontWeight: FontWeight.w800)),
                tilePadding: EdgeInsets.zero,
                children: [
                  FutureBuilder<Json>(
                    future: Api.catalogBike(b['catalog_id'] as String),
                    builder: (_, f) => f.hasData
                        ? BikeSpecs(f.data!)
                        : Text(f.hasError ? '${f.error}' : 'Cargando…', style: const TextStyle(color: RC.muted)),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () async {
                if (!await confirmDialog(context, 'Eliminar moto', 'Los recorridos de esta moto se conservarán sin moto asignada.')) return;
                await Api.deleteBike(widget.bikeId);
                AppState.I.changed();
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline, color: RC.red),
              label: const Text('Eliminar moto', style: TextStyle(color: RC.red)),
            ),
          ]),
        ),
      );
}

class BikeFormScreen extends StatefulWidget {
  final Json? bike;
  const BikeFormScreen({super.key, this.bike});

  @override
  State<BikeFormScreen> createState() => _BikeFormScreenState();
}

class _BikeFormScreenState extends State<BikeFormScreen> {
  final form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> c = {
    for (final k in [
      'brand', 'model', 'year', 'nickname', 'displacement', 'front_tyre', 'rear_tyre', 'front_size', 'rear_size',
      'road_front_pressure', 'road_rear_pressure', 'track_front_pressure', 'track_rear_pressure',
    ])
      k: TextEditingController(text: widget.bike?[k]?.toString() ?? ''),
  };
  late String color = (widget.bike?['color'] as String?) ?? '#E10600';
  late String catalogId = (widget.bike?['catalog_id'] as String?) ?? '';
  bool saving = false;

  static const colors = ['#E10600', '#FF6A00', '#FFD200', '#2EE59D', '#3DA9FC', '#7B61FF', '#FFFFFF', '#5A5A60'];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.bike == null ? 'NUEVA MOTO' : 'EDITAR MOTO')),
        body: Form(
          key: form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.menu_book),
              label: const Text('Elegir del catálogo'),
              onPressed: _pick,
            ),
            const SizedBox(height: 12),
            _row([_f('brand', 'Marca *', required: true), _f('model', 'Modelo *', required: true)]),
            _row([_f('year', 'Año', number: true), _f('displacement', 'Cilindrada (cc)', number: true)]),
            _f('nickname', 'Apodo'),
            const SizedBox(height: 8),
            const Text('COLOR', style: TextStyle(fontSize: 11, color: RC.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, children: [
              for (final hc in colors)
                GestureDetector(
                  onTap: () => setState(() => color = hc),
                  child: CircleAvatar(
                    radius: 16,
                    backgroundColor: color == hc ? Colors.white : Colors.transparent,
                    child: CircleAvatar(radius: 13, backgroundColor: hexColor(hc)),
                  ),
                ),
            ]),
            const SectionHeader('Neumáticos'),
            _row([_f('front_tyre', 'Modelo delantero'), _f('front_size', 'Medida del.')]),
            _row([_f('rear_tyre', 'Modelo trasero'), _f('rear_size', 'Medida tras.')]),
            const SectionHeader('Presiones en frío (bar)'),
            _row([_f('road_front_pressure', 'Carretera del.', decimal: true), _f('road_rear_pressure', 'Carretera tras.', decimal: true)]),
            _row([_f('track_front_pressure', 'Pista del.', decimal: true), _f('track_rear_pressure', 'Pista tras.', decimal: true)]),
            const SizedBox(height: 20),
            FilledButton(onPressed: saving ? null : _save, child: const Text('GUARDAR')),
          ]),
        ),
      );

  Widget _row(List<Widget> ch) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: ch[0]),
        const SizedBox(width: 10),
        Expanded(child: ch[1]),
      ]);

  Widget _f(String k, String label, {bool required = false, bool number = false, bool decimal = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          controller: c[k],
          decoration: InputDecoration(labelText: label),
          keyboardType: number || decimal ? TextInputType.numberWithOptions(decimal: decimal) : TextInputType.text,
          validator: (v) {
            if (required && (v == null || v.trim().isEmpty)) return 'Obligatorio';
            if ((number || decimal) && v != null && v.trim().isNotEmpty && num.tryParse(v.replaceAll(',', '.')) == null) {
              return 'Número no válido';
            }
            return null;
          },
        ),
      );

  Future<void> _pick() async {
    final m = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => const BikeCatalogScreen()));
    if (m == null || !mounted) return;
    setState(() {
      catalogId = m['id'] as String;
      c['brand']!.text = m['brand'] as String;
      c['model']!.text = [m['model'], if (m['code'] != null) m['code']].join(' ');
      c['displacement']!.text = m['displacement']?.toString() ?? '';
    });
  }

  Future<void> _save() async {
    if (!form.currentState!.validate()) return;
    setState(() => saving = true);
    num? n(String k) => c[k]!.text.trim().isEmpty ? null : num.parse(c[k]!.text.replaceAll(',', '.'));
    final body = {
      'brand': c['brand']!.text.trim(),
      'model': c['model']!.text.trim(),
      'year': n('year')?.toInt(),
      'displacement': n('displacement')?.toInt(),
      'nickname': c['nickname']!.text.trim(),
      'front_tyre': c['front_tyre']!.text.trim(),
      'rear_tyre': c['rear_tyre']!.text.trim(),
      'front_size': c['front_size']!.text.trim(),
      'rear_size': c['rear_size']!.text.trim(),
      'road_front_pressure': n('road_front_pressure'),
      'road_rear_pressure': n('road_rear_pressure'),
      'track_front_pressure': n('track_front_pressure'),
      'track_rear_pressure': n('track_rear_pressure'),
      'color': color,
      'catalog_id': catalogId,
    };
    try {
      final saved = await Api.saveBike(body, id: widget.bike?['id'] as int?);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      setState(() => saving = false);
      if (mounted) toast(context, e.toString());
    }
  }
}
