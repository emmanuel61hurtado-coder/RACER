import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'circuits.dart';

const _groups = {
  'motogp': 'MotoGP 2026',
  'colombia': 'Colombia',
  'motogp_historic': 'Históricos',
  'motogp_future': 'Futuros',
};

/// Race tracks of the catalog. Adding one opens the form so the rider places the finish line.
class CircuitCatalogScreen extends StatefulWidget {
  const CircuitCatalogScreen({super.key});

  @override
  State<CircuitCatalogScreen> createState() => _CircuitCatalogScreenState();
}

class _CircuitCatalogScreenState extends State<CircuitCatalogScreen> {
  String group = 'motogp', q = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('CATÁLOGO DE PISTAS')),
        body: AsyncView<List<Json>>(
          load: Api.catalogCircuits,
          builder: (ctx, all, _) {
            final list = [
              for (final c in all)
                if ((q.isNotEmpty || c['group'] == group) && '${c['name']} ${c['location']}'.toLowerCase().contains(q)) c
            ];
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar pista, ciudad o país'),
                onChanged: (v) => setState(() => q = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final g in _groups.entries)
                  ChoiceChip(label: Text(g.value, style: const TextStyle(color: RC.text)), selected: q.isEmpty && group == g.key, onSelected: (_) => setState(() => group = g.key)),
              ]),
              const SizedBox(height: 10),
              for (final c in list) _tile(ctx, c),
              const SizedBox(height: 12),
              const Text(
                'Fuentes: MotoGP.com (calendario 2026), Wikipedia (CC BY-SA) y © colaboradores de OpenStreetMap (ODbL). '
                'La posición indica dónde está la pista; la línea de meta la colocas tú en el mapa.',
                style: TextStyle(color: RC.muted, fontSize: 11),
              ),
            ]);
          },
        ),
      );

  Widget _tile(BuildContext ctx, Json c) {
    final bits = [
      if (c['length_m'] != null) fmtDist(c['length_m'], digits: 3),
      if (c['corners_left'] != null && c['corners_right'] != null)
        '${int.parse('${c['corners_left']}') + int.parse('${c['corners_right']}')} curvas (${c['corners_left']} izq. / ${c['corners_right']} der.)',
      if (c['straight_m'] != null) 'recta ${c['straight_m']} m',
      if (c['width_m'] != null) 'ancho ${c['width_m']} m',
      if (c['kind'] != null) '${c['kind']}',
    ];
    final historic = c['group'] == 'motogp_historic' && c['length_m'] != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          leading: const Icon(Icons.sports_score, color: RC.red),
          title: Text(c['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text([
            '${c['location']}',
            if (bits.isNotEmpty) bits.join(' · '),
            if (historic) 'Longitud según Wikipedia; puede ser de otro trazado',
          ].join('\n')),
          trailing: c['lat'] == null
              ? const Text('sin ubicación', style: TextStyle(color: RC.muted, fontSize: 11))
              : IconButton(
                  tooltip: 'Añadir a mis pistas',
                  icon: const Icon(Icons.add_circle, color: RC.red),
                  onPressed: () async {
                    final ok = await Navigator.push<bool>(ctx, MaterialPageRoute(builder: (_) => CircuitFormScreen(template: c)));
                    if (ok == true) {
                      AppState.I.changed();
                      if (ctx.mounted) toast(ctx, '${c['name']} añadida a tus pistas');
                    }
                  },
                ),
          onTap: () => launchUrl(Uri.parse(c['url'] as String), mode: LaunchMode.externalApplication),
        ),
      ),
    );
  }
}

const _regions = {'EU': 'Europa', 'US': 'EE. UU.', 'CO': 'Colombia'};

String _years(List v) => v[1] == null ? 'desde ${v[0]}' : (v[0] == v[1] ? '${v[0]}' : '${v[0]}–${v[1]}');

/// Brands -> models -> specifications. Pops the chosen model (full Json).
class BikeCatalogScreen extends StatefulWidget {
  const BikeCatalogScreen({super.key});

  @override
  State<BikeCatalogScreen> createState() => _BikeCatalogScreenState();
}

class _BikeCatalogScreenState extends State<BikeCatalogScreen> {
  String brand = '', q = '', region = '';
  bool recent = false;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final models = brand.isNotEmpty || q.length >= 2;
    Widget chip(String t, bool on, VoidCallback f) => FilterChip(
        label: Text(t, style: const TextStyle(color: RC.text)), selected: on, onSelected: (_) => setState(f));
    return Scaffold(
      appBar: AppBar(title: Text(brand.isEmpty ? 'CATÁLOGO DE MOTOS' : brand.toUpperCase())),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar referencia o código, p. ej. MT-07 o RM33'),
            onChanged: (v) {
              _wait?.cancel();
              _wait = Timer(const Duration(milliseconds: 350), () => setState(() => q = v.trim()));
            },
          ),
        ),
        if (models)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, children: [
                if (brand.isNotEmpty)
                  InputChip(label: Text(brand, style: const TextStyle(color: RC.text)), onDeleted: () => setState(() => brand = '')),
                chip('Colombia', region == 'CO', () => region = region == 'CO' ? '' : 'CO'),
                chip('Recientes 2026–27', recent, () => recent = !recent),
              ]),
            ),
          ),
        Expanded(
          child: AsyncView<List<Json>>(
            key: ValueKey('$brand|$q|$models|$region|$recent'),
            load: () => models ? Api.catalogBikes(brand: brand, q: q, region: region, recent: recent) : Api.catalogBrands(),
            builder: (ctx, list, _) => list.isEmpty
                ? const Center(child: Text('Sin resultados. Puedes escribir la moto a mano.', style: TextStyle(color: RC.muted)))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                    itemCount: list.length,
                    itemBuilder: (ctx, i) => models ? _model(ctx, list[i]) : _brand(list[i]),
                  ),
          ),
        ),
      ]),
    );
  }

  Widget _brand(Json b) => ListTile(
        title: Text(b['brand'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
        trailing: Text('${b['models']}', style: const TextStyle(color: RC.muted)),
        onTap: () => setState(() => brand = b['brand'] as String),
      );

  Widget _model(BuildContext ctx, Json b) => ListTile(
        title: Text('${b['brand']} ${b['model']}${b['code'] == null ? '' : ' ${b['code']}'}', style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          [
            if (b['displacement'] != null) '${b['displacement']} cc',
            if (b['years'] != null)
              _years(b['years'] as List)
            else if (b['production'] != null)
              '${b['production']}',
            if ((b['regions'] as List).isNotEmpty) [for (final r in b['regions'] as List) _regions[r] ?? r].join(', '),
            if ((b['specs_count'] as int) >= 5) 'Ficha técnica',
          ].join(' · '),
          style: const TextStyle(color: RC.muted, fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right, color: RC.muted),
        onTap: () async {
          final m = await Navigator.push<Json>(ctx, MaterialPageRoute(builder: (_) => _BikeSpecsScreen(id: b['id'] as String)));
          if (m != null && ctx.mounted) Navigator.pop(ctx, m);
        },
      );
}

class _BikeSpecsScreen extends StatelessWidget {
  final String id;
  const _BikeSpecsScreen({required this.id});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('FICHA TÉCNICA')),
        body: AsyncView<Json>(
          load: () => Api.catalogBike(id),
          builder: (ctx, m, _) => ListView(padding: const EdgeInsets.all(16), children: [
            RaceTitle('${m['brand']} ${m['model']}', size: 22),
            const SizedBox(height: 12),
            BikeSpecs(m),
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(ctx, m), child: const Text('USAR ESTA MOTO')),
          ]),
        ),
      );
}

/// Specification table with its source.
class BikeSpecs extends StatelessWidget {
  final Json model;
  const BikeSpecs(this.model, {super.key});

  @override
  Widget build(BuildContext context) {
    final specs = (model['specs'] as Map).cast<String, dynamic>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final e in {
        if (model['code'] != null) 'Código de fábrica': '${model['code']}',
        if (model['displacement'] != null) 'Cilindrada': '${model['displacement']} cc',
        for (final y in ((model['years'] ?? const {}) as Map).entries)
          if (y.value != null)
            (y.key == 'US' ? 'Años de modelo, EE. UU.' : y.key == 'CO' ? 'Modelos en Colombia' : 'Matriculadas en Europa'):
                _years(y.value as List) + (y.key == 'US' && (y.value as List)[0] == 2010 ? ' (o antes)' : ''),
        ...specs,
      }.entries)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: RC.line))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 130, child: Text(e.key, style: const TextStyle(color: RC.muted, fontSize: 12))),
            Expanded(child: Text('${e.value}', style: const TextStyle(fontSize: 13))),
          ]),
        ),
      if (specs.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 10),
          child: Text('No hay ficha técnica abierta para esta referencia.', style: TextStyle(color: RC.muted)),
        ),
      if (model['specs_url'] != null)
        TextButton(
          onPressed: () => launchUrl(Uri.parse(model['specs_url'] as String), mode: LaunchMode.externalApplication),
          child: const Text('Ficha general del modelo: Wikipedia (CC BY-SA 4.0)', style: TextStyle(fontSize: 11)),
        ),
      TextButton(
        onPressed: () => launchUrl(Uri.parse(model['url'] as String), mode: LaunchMode.externalApplication),
        child: Text('Fuente: ${model['source']}${const {'Wikipedia': ' (CC BY-SA 4.0)', 'Wikidata': ' (CC0)', 'RDW': ' (registro de Países Bajos)', 'NHTSA': ' (EE. UU.)', 'datos.gov.co': ' (Risaralda y Boyacá, CC BY-SA 4.0)'}[model['source']] ?? ''}${model['date'] == null ? '' : ' · ${model['date']}'}',
            style: const TextStyle(fontSize: 11)),
      ),
    ]);
  }
}
