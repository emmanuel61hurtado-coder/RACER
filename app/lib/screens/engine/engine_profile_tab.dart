import 'package:flutter/material.dart';

import '../../api.dart';
import '../../format.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'engine_screen.dart';
import 'engine_widgets.dart';

/// Technical engine configuration per bike, its acoustic reference and analysis history.
class EngineProfileTab extends StatelessWidget {
  final List<Json> profiles;
  final Json? current;
  final void Function(int?) onPick;
  final Future<void> Function() onSaved;
  const EngineProfileTab({super.key, required this.profiles, required this.current, required this.onPick, required this.onSaved});

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        bikePicker(profiles, current, onPick),
        if (current != null)
          AsyncView<(Json, Json)>(
            key: ValueKey(current!['bike']['id']),
            load: () async => (await Api.engineProfile(current!['bike']['id'] as int), await Api.enginePresets()),
            builder: (ctx, d, reload) => _ProfileBody(
              bike: current!['bike'] as Json,
              data: d.$1,
              presets: d.$2,
              onSaved: () async {
                await reload();
                await onSaved();
              },
            ),
          ),
      ]);
}

class _ProfileBody extends StatefulWidget {
  final Json bike;
  final Json data;
  final Json presets;
  final Future<void> Function() onSaved;
  const _ProfileBody({required this.bike, required this.data, required this.presets, required this.onSaved});

  @override
  State<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends State<_ProfileBody> {
  late final Json? p = widget.data['profile'] as Json?;
  late final c = {
    for (final k in ['cylinders', 'firing_order', 'firing_intervals', 'idle_rpm', 'redline_rpm', 'max_rpm', 'exhaust',
      'exhaust_notes', 'reference_notes'])
      k: TextEditingController(text: p?[k]?.toString() ?? (k == 'cylinders' ? '4' : '')),
  };
  late String architecture = (p?['architecture'] as String?) ?? 'inline_four';
  late int strokes = (p?['strokes'] as int?) ?? 4;
  bool saving = false;

  void _applyPreset(String key) {
    final pr = (widget.presets['presets'] as Json)[key] as Json;
    setState(() {
      c['cylinders']!.text = '${pr['cylinders']}';
      strokes = pr['strokes'] as int;
      architecture = pr['architecture'] as String;
      c['firing_intervals']!.text = pr['firing_intervals'] as String? ?? '';
      c['firing_order']!.text = pr['firing_order'] as String? ?? '';
    });
  }

  Future<void> _save() async {
    setState(() => saving = true);
    int? n(String k) => int.tryParse(c[k]!.text.trim());
    try {
      await Api.saveEngineProfile(widget.bike['id'] as int, {
        'cylinders': n('cylinders') ?? 1,
        'architecture': architecture,
        'strokes': strokes,
        'firing_order': c['firing_order']!.text.trim(),
        'firing_intervals': c['firing_intervals']!.text.trim(),
        'idle_rpm': n('idle_rpm'),
        'redline_rpm': n('redline_rpm'),
        'max_rpm': n('max_rpm'),
        'exhaust': c['exhaust']!.text.trim(),
        'exhaust_notes': c['exhaust_notes']!.text.trim(),
        'reference_notes': c['reference_notes']!.text.trim(),
      });
      if (mounted) toast(context, 'Perfil del motor guardado');
      await widget.onSaved();
    } catch (e) {
      if (mounted) toast(context, e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _f(String k, String label, {bool number = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c[k],
          keyboardType: number ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(labelText: label),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final b = widget.bike;
    final model = widget.data['model'] as Json?;
    final ref = widget.data['acoustic_reference'] as Json?;
    final history = (widget.data['history'] as List).cast<Json>();
    final archs = (widget.presets['architectures'] as Json).cast<String, dynamic>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      Panel(
        child: Row(children: [
          const Icon(Icons.two_wheeler, color: RC.red, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RaceTitle('${b['brand']} ${b['model']}', size: 16),
              Text([if (b['year'] != null) '${b['year']}', if (b['displacement'] != null) '${b['displacement']} cc'].join(' · '),
                  style: const TextStyle(color: RC.muted)),
            ]),
          ),
          if (p == null) const StatusChip('unavailable'),
        ]),
      ),
      const SectionHeader('Configuración técnica'),
      DropdownButtonFormField<String>(
        decoration: const InputDecoration(labelText: 'Aplicar configuración típica'),
        items: const [
          DropdownMenuItem(value: 'four_flatplane', child: Text('4 en línea, cigüeñal plano')),
          DropdownMenuItem(value: 'four_crossplane', child: Text('4 en línea, crossplane')),
          DropdownMenuItem(value: 'v4_90', child: Text('V4 a 90°')),
          DropdownMenuItem(value: 'triple_240', child: Text('Tricilíndrico 240°')),
          DropdownMenuItem(value: 'twin_270', child: Text('Bicilíndrico paralelo 270°')),
          DropdownMenuItem(value: 'twin_180', child: Text('Bicilíndrico paralelo 180°')),
          DropdownMenuItem(value: 'twin_360', child: Text('Bicilíndrico paralelo 360°')),
          DropdownMenuItem(value: 'v_twin_90', child: Text('V2 a 90°')),
          DropdownMenuItem(value: 'v_twin_45', child: Text('V2 a 45°')),
          DropdownMenuItem(value: 'boxer_twin', child: Text('Bóxer')),
          DropdownMenuItem(value: 'single_4t', child: Text('Monocilíndrico 4T')),
          DropdownMenuItem(value: 'single_2t', child: Text('Monocilíndrico 2T')),
          DropdownMenuItem(value: 'six_inline', child: Text('Seis en línea')),
        ],
        onChanged: (v) => v == null ? null : _applyPreset(v),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _f('cylinders', 'Nº de cilindros', number: true)),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SegmentedButton<int>(
              segments: const [ButtonSegment(value: 4, label: Text('4T')), ButtonSegment(value: 2, label: Text('2T'))],
              selected: {strokes},
              onSelectionChanged: (s) => setState(() => strokes = s.first),
            ),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DropdownButtonFormField<String>(
          initialValue: archs.containsKey(architecture) ? architecture : 'other',
          decoration: const InputDecoration(labelText: 'Arquitectura'),
          items: [for (final e in archs.entries) DropdownMenuItem(value: e.key, child: Text('${e.value}'))],
          onChanged: (v) => setState(() => architecture = v!),
        ),
      ),
      _f('firing_order', 'Orden de encendido (si está documentado, p. ej. 1-3-2-4)'),
      _f('firing_intervals', 'Intervalos de encendido en grados (p. ej. 270,180,90,180)'),
      const Text('Los intervalos determinan qué frecuencia del sonido corresponde a las RPM. '
          'Deben ser tantos valores como cilindros y sumar 720° (4T) o 360° (2T).',
          style: TextStyle(color: RC.muted, fontSize: 11)),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _f('idle_rpm', 'Ralentí', number: true)),
        const SizedBox(width: 8),
        Expanded(child: _f('redline_rpm', 'Corte (zona roja)', number: true)),
        const SizedBox(width: 8),
        Expanded(child: _f('max_rpm', 'RPM máx.', number: true)),
      ]),
      _f('exhaust', 'Escape (p. ej. original, Akrapovič completo)'),
      _f('exhaust_notes', 'Características del escape'),
      _f('reference_notes', 'Configuración de referencia / notas'),
      FilledButton(onPressed: saving ? null : _save, child: const Text('GUARDAR PERFIL')),
      if (model != null) ...[
        const SectionHeader('Interpretación de la señal'),
        TileGrid([
          StatTile('Combustiones / vuelta', '${model['events_per_rev']}', icon: Icons.local_fire_department),
          StatTile('Encendido', model['even_firing'] == true ? 'Regular' : 'Irregular', icon: Icons.tune),
          StatTile('Orden acústico base', '${model['base_order']}', unit: '× cigüeñal', icon: Icons.waves),
          StatTile('Rango de búsqueda', '${model['rpm_search_range'][0]}–${model['rpm_search_range'][1]}', unit: 'rpm',
              icon: Icons.straighten),
        ]),
        const SizedBox(height: 6),
        Text(
          model['even_firing'] == true
              ? 'Encendido regular: el sonido se repite en cada combustión, así que la frecuencia base es la de combustión.'
              : 'Encendido irregular: el patrón solo se repite una vez por ciclo; se busca la frecuencia del ciclo y sus armónicos.',
          style: const TextStyle(color: RC.muted, fontSize: 12),
        ),
      ],
      const SectionHeader('Perfil acústico de referencia'),
      if (ref == null)
        const Text('Se creará a partir de la mejor sesión con estimación válida.', style: TextStyle(color: RC.muted))
      else
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sesión ${ref['session_id']} · ${ref['rpm']?.round()} rpm · centroide ${ref['centroid_hz']} Hz',
                style: const TextStyle(color: RC.muted, fontSize: 12)),
            const SizedBox(height: 8),
            HarmonicBars(profile: (ref['harmonic_profile'] as List? ?? const []).cast<Json>()),
          ]),
        ),
      const SectionHeader('Historial de análisis'),
      if (history.isEmpty)
        const Text('Sin análisis todavía.', style: TextStyle(color: RC.muted))
      else
        for (final s in history)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                title: Text(sessionTitle(s), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Calidad ${(((s['quality_score'] ?? 0) as num) * 100).round()} % · ${fmtDate(s['created_at'] as String?)}'),
                trailing: StatusChip(s['estimate_status'] as String?),
              ),
            ),
          ),
    ]);
  }
}

class HarmonicBars extends StatelessWidget {
  final List<Json> profile;
  const HarmonicBars({super.key, required this.profile});

  @override
  Widget build(BuildContext context) => profile.isEmpty
      ? const Text('Sin armónicos', style: TextStyle(color: RC.muted))
      : SizedBox(
          height: 110,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final h in profile)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Flexible(
                      child: FractionallySizedBox(
                        heightFactor: ((((h['rel_db'] as num).toDouble()) + 40) / 40).clamp(0.03, 1.0),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: RC.red,
                            borderRadius: BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text('H${h['h']}', style: const TextStyle(fontSize: 9, color: RC.muted)),
                  ]),
                ),
              ),
          ]),
        );
}
