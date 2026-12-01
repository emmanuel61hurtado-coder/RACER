import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api.dart';
import '../../format.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'engine_profile_tab.dart';
import 'engine_screen.dart';
import 'engine_widgets.dart';

// ======================================================================= COMPARE
class CompareTab extends StatefulWidget {
  const CompareTab({super.key});

  @override
  State<CompareTab> createState() => _CompareTabState();
}

class _CompareTabState extends State<CompareTab> {
  final selected = <int>{};

  @override
  Widget build(BuildContext context) => AsyncView<List<Json>>(
        load: Api.engineSessions,
        builder: (ctx, sessions, reload) => sessions.length < 2
            ? const EmptyState(
                icon: Icons.compare_arrows,
                title: 'Faltan sesiones',
                message: 'Guarda al menos dos sesiones de análisis para compararlas.',
              )
            : ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
                const Text('Selecciona las sesiones a comparar (la primera es la referencia).',
                    style: TextStyle(color: RC.muted, fontSize: 12)),
                const SizedBox(height: 8),
                for (final s in sessions)
                  CheckboxListTile(
                    value: selected.contains(s['id']),
                    activeColor: RC.red,
                    contentPadding: EdgeInsets.zero,
                    title: Text(sessionTitle(s), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    subtitle: Text(bikeName(s, prefix: 'bike_'), style: const TextStyle(color: RC.muted, fontSize: 12)),
                    secondary: StatusChip(s['estimate_status'] as String?),
                    onChanged: (v) => setState(() => v == true ? selected.add(s['id'] as int) : selected.remove(s['id'])),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: selected.length < 2
                      ? null
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => EngineCompareScreen(ids: selected.toList())),
                          ),
                  icon: const Icon(Icons.compare_arrows),
                  label: Text('COMPARAR (${selected.length})'),
                ),
              ]),
      );
}

class EngineCompareScreen extends StatelessWidget {
  final List<int> ids;
  const EngineCompareScreen({super.key, required this.ids});

  Color _c(int i) => RC.series[i % RC.series.length];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('COMPARAR SESIONES')),
        body: AsyncView<Json>(
          load: () => Api.compareEngineSessions(ids),
          builder: (ctx, d, _) {
            final rows = (d['sessions'] as List).cast<Json>();
            final deltas = (d['deltas'] as List).cast<Json>();
            String v(dynamic x, [String unit = '']) => x == null ? '—' : '$x$unit';
            TableRow tr(String label, String Function(Json) f) => TableRow(children: [
                  Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Text(label, style: const TextStyle(color: RC.muted, fontSize: 12))),
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Text(f(r), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                ]);
            return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < rows.length; i++)
                  Chip(avatar: CircleAvatar(backgroundColor: _c(i), radius: 6), label: Text(rows[i]['label'] as String, style: const TextStyle(fontSize: 12))),
              ]),
              const SectionHeader('Datos'),
              Panel(
                child: Table(columnWidths: const {0: FlexColumnWidth(1.5)}, children: [
                  tr('Estado', (r) => statusLabels[r['status']] ?? '—'),
                  tr('RPM', (r) => r['rpm'] == null ? '—' : '${(r['rpm'] as num).round()}'),
                  tr('Frecuencia (Hz)', (r) => v(r['freq_hz'])),
                  tr('Calidad', (r) => r['quality'] == null ? '—' : '${((r['quality'] as num) * 100).round()} %'),
                  tr('Ventanas válidas', (r) => r['valid_rate'] == null ? '—' : '${((r['valid_rate'] as num) * 100).round()} %'),
                  tr('Centroide (Hz)', (r) => v(r['centroid_hz'])),
                  tr('Vibración RMS', (r) => v(r['vibration_rms'])),
                  tr('Vibr. dominante (Hz)', (r) => v(r['vibration_dominant_hz'])),
                  tr('Referencia', (r) => r['reference_rpm'] == null ? '—' : '${(r['reference_rpm'] as num).round()}'),
                  tr('Teléfono', (r) => (r['phone_model'] as String?)?.isNotEmpty == true ? r['phone_model'] as String : '—'),
                ]),
              ),
              const SectionHeader('Diferencias frente a la primera'),
              for (final dl in deltas)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Sesión ${dl['id']} vs ${dl['vs']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          'RPM ${v(dl['rpm_pct'], ' %')}',
                          'frecuencia ${v(dl['freq_hz'], ' Hz')}',
                          'calidad ${v(dl['quality'])}',
                          'centroide ${v(dl['centroid_hz_pct'], ' %')}',
                          'vibración ${v(dl['vibration_rms_pct'], ' %')}',
                          'forma armónica ${v(dl['harmonic_shape_db_rms'], ' dB')} (similitud ${v(dl['harmonic_similarity'])})',
                        ].join(' · '),
                        style: const TextStyle(color: RC.muted, fontSize: 12),
                      ),
                    ]),
                  ),
                ),
              const SectionHeader('Espectros'),
              Panel(
                padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
                child: SpectrumChart(points: const [], overlays: [
                  for (var i = 0; i < rows.length; i++) (curve((d['spectra'] as List)[i]['points']), _c(i)),
                ]),
              ),
              const SectionHeader('RPM en el tiempo'),
              Panel(
                padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
                child: LineChart(
                  fill: false,
                  series: [
                    for (var i = 0; i < rows.length; i++)
                      ChartSeries([
                        for (final p in (d['rpm_series'] as List)[i]['points'] as List)
                          Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())
                      ], _c(i), rows[i]['label'] as String),
                  ],
                  yLabel: (y) => y.toStringAsFixed(0),
                  xLabel: (x) => '${x.toStringAsFixed(0)} s',
                ),
              ),
              const SectionHeader('Patrón armónico'),
              for (var i = 0; i < rows.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(rows[i]['label'] as String, style: TextStyle(color: _c(i), fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      HarmonicBars(profile: (((d['harmonics'] as List)[i]['profile'] as List?) ?? const []).cast<Json>()),
                    ]),
                  ),
                ),
              for (final n in d['notes'] as List)
                Text('• $n', style: const TextStyle(color: RC.yellow, fontSize: 12)),
            ]);
          },
        ),
      );
}

// ======================================================================= REPORTS
class ReportsTab extends StatelessWidget {
  const ReportsTab({super.key});

  @override
  Widget build(BuildContext context) => AsyncView<List<Json>>(
        load: Api.engineSessions,
        builder: (ctx, sessions, reload) => sessions.isEmpty
            ? const EmptyState(
                icon: Icons.description,
                title: 'Sin informes',
                message: 'Cada sesión de análisis guardada genera un informe técnico.',
              )
            : RefreshIndicator(
                color: RC.red,
                onRefresh: reload,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  itemCount: sessions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final s = sessions[i];
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.description, color: RC.red),
                        title: Text(sessionTitle(s), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text([
                          bikeName(s, prefix: 'bike_'),
                          if ((s['condition'] as String).isNotEmpty) s['condition'],
                          if (s['has_audio'] == true) 'audio guardado',
                          if (s['reference_rpm'] != null) 'ref. ${(s['reference_rpm'] as num).round()} rpm',
                        ].join(' · ')),
                        trailing: StatusChip(s['estimate_status'] as String?),
                        onTap: () async {
                          await Navigator.push(ctx, MaterialPageRoute(builder: (_) => EngineReportScreen(sessionId: s['id'] as int)));
                          reload();
                        },
                      ),
                    );
                  },
                ),
              ),
      );
}

class EngineReportScreen extends StatefulWidget {
  final int sessionId;
  const EngineReportScreen({super.key, required this.sessionId});

  @override
  State<EngineReportScreen> createState() => _EngineReportScreenState();
}

class _EngineReportScreenState extends State<EngineReportScreen> {
  Key _k = UniqueKey();

  Future<void> _open(Uri u) async {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication) && mounted) toast(context, 'No se pudo abrir');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('INFORME TÉCNICO'),
          actions: [
            IconButton(tooltip: 'Informe imprimible', icon: const Icon(Icons.print), onPressed: () => _open(Api.engineReportHtml(widget.sessionId))),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'ref') return _editReference();
                if (v == 'audio') return _open(Api.engineAudioUrl(widget.sessionId));
                if (v == 'del_audio') {
                  if (!await confirmDialog(context, 'Eliminar audio', 'Se borrará la grabación; los resultados del análisis se conservan.')) return;
                  await Api.deleteEngineAudio(widget.sessionId);
                  setState(() => _k = UniqueKey());
                }
                if (v == 'delete' && mounted) {
                  if (!await confirmDialog(context, 'Eliminar sesión', 'Se borrarán el análisis, sus estimaciones y el audio. No se puede deshacer.')) return;
                  await Api.deleteEngineSession(widget.sessionId);
                  AppState.I.changed();
                  if (mounted) Navigator.pop(context);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'ref', child: Text('RPM de referencia')),
                PopupMenuItem(value: 'audio', child: Text('Descargar audio')),
                PopupMenuItem(value: 'del_audio', child: Text('Eliminar audio')),
                PopupMenuItem(value: 'delete', child: Text('Eliminar sesión', style: TextStyle(color: RC.red))),
              ],
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AsyncView<(Json, Json)>(
              key: _k,
              load: () async => (await Api.engineReport(widget.sessionId), await Api.engineSession(widget.sessionId)),
              builder: (ctx, d, _) => _ReportBody(report: d.$1, session: d.$2),
            ),
          ),
        ),
      );

  Future<void> _editReference() async {
    final ctrl = TextEditingController();
    final src = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RC.surface,
        title: const RaceTitle('RPM de referencia'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Valor medido con un instrumento independiente durante esta grabación.', style: TextStyle(color: RC.muted)),
          const SizedBox(height: 10),
          TextField(controller: ctrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'RPM')),
          const SizedBox(height: 10),
          TextField(controller: src, decoration: const InputDecoration(labelText: 'Instrumento')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('GUARDAR')),
        ],
      ),
    );
    final v = double.tryParse(ctrl.text.replaceAll(',', '.'));
    if (ok == true && v != null) {
      try {
        await Api.patchEngineSession(widget.sessionId, {'reference_rpm': v, 'reference_source': src.text.trim()});
        setState(() => _k = UniqueKey());
      } catch (e) {
        if (mounted) toast(context, e.toString());
      }
    }
  }
}

class _ReportBody extends StatelessWidget {
  final Json report;
  final Json session;
  const _ReportBody({required this.report, required this.session});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final rpm = r['rpm'] as Json?;
    final m = r['measurements'] as Json;
    final w = m['ventanas'] as Json;
    final ref = r['reference_comparison'] as Json?;
    final a = session['analysis'] as Json;
    final prof = session['profile'] as Json? ?? {};
    final maxRpm = ((((prof['max_rpm'] ?? prof['redline_rpm'] ?? 13000) as num).toDouble() * 1.1) / 1000).ceil() * 1000.0;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      RaceTitle((r['session']['label'] as String?)?.isNotEmpty == true ? r['session']['label'] as String : 'Sesión ${session['id']}', size: 20),
      Text('${fmtDate(session['created_at'] as String?)} · ${bikeName(session, prefix: 'bike_')} · ${session['algorithm_version']}',
          style: const TextStyle(color: RC.muted)),
      const SizedBox(height: 10),
      Center(
        child: RPMGauge(
          rpm: (rpm?['rpm'] as num?)?.toDouble(),
          maxRpm: maxRpm,
          redline: (prof['redline_rpm'] as num?)?.toDouble(),
          status: session['estimate_status'] as String?,
          size: 230,
        ),
      ),
      Panel(child: Text('${r['summary']['texto']}')),
      const SectionHeader('Mediciones'),
      TileGrid([
        StatTile('Frecuencia', rpm?['frecuencia_hz'] == null ? '—' : '${rpm!['frecuencia_hz']}', unit: 'Hz', icon: Icons.waves),
        StatTile('Rango intercuartil', rpm?['rango_intercuartil'] == null ? '—' : '${rpm!['rango_intercuartil'][0]}–${rpm['rango_intercuartil'][1]}',
            unit: 'rpm', icon: Icons.straighten),
        StatTile('Ventanas válidas', '${w['valid_windows']}/${w['windows']}', icon: Icons.check_circle),
        StatTile('Calidad media', '${(((m['calidad_media'] ?? 0) as num) * 100).round()}', unit: '%', icon: Icons.graphic_eq),
        StatTile('Duración', '${m['duracion_s']}', unit: 's', icon: Icons.timer),
        StatTile('Centroide', '${m['centroide_espectral_hz']}', unit: 'Hz', icon: Icons.center_focus_strong),
      ]),
      if (rpm != null) ...[
        const SizedBox(height: 8),
        Text('Método: ${rpm['metodo']} · confianza ${rpm['confianza']}', style: const TextStyle(color: RC.muted, fontSize: 12)),
      ],
      if (ref != null) ...[
        const SectionHeader('Frente a la referencia'),
        TileGrid([
          StatTile('Referencia', '${(ref['referencia'] as num).round()}', unit: 'rpm', icon: Icons.speed),
          StatTile('Error', ref['error_pct'] == null ? '—' : '${ref['error_pct']}', unit: '%', icon: Icons.error_outline,
              accent: ref['error_pct'] != null && (ref['error_pct'] as num).abs() <= 5 ? RC.green : RC.yellow),
        ]),
      ],
      const SectionHeader('Espectro medio'),
      Panel(
        padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
        child: SpectrumChart(points: curve(a['spectrum']), baseHz: (session['estimate_freq_hz'] as num?)?.toDouble()),
      ),
      if ((r['charts']['rpm_series'] as List).length > 1) ...[
        const SectionHeader('RPM estimadas en el tiempo'),
        Panel(
          padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
          child: LineChart(
            fill: false,
            series: [
              ChartSeries([
                for (final p in r['charts']['rpm_series'] as List) Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())
              ], RC.red, 'RPM'),
            ],
            yLabel: (y) => y.toStringAsFixed(0),
            xLabel: (x) => '${x.toStringAsFixed(0)} s',
          ),
        ),
      ],
      if (a['spectrogram'] != null) ...[
        const SectionHeader('Espectrograma'),
        Panel(
          child: SpectrogramViewer(
            rows: [for (final row in a['spectrogram']['values'] as List) (row as List).cast<int>()],
            fmax: ((a['spectrogram']['freqs'] as List).last as num).toDouble(),
            timeLabel: '${session['duration_s']} s →',
          ),
        ),
      ],
      const SectionHeader('Calidad de señal'),
      for (final i in (r['quality']['problemas'] as List)) Text('• $i', style: const TextStyle(color: RC.yellow, fontSize: 12)),
      if ((r['quality']['problemas'] as List).isEmpty) const Text('Sin problemas detectados', style: TextStyle(color: RC.muted)),
      const SectionHeader('Anomalías'),
      for (final an in r['anomalies'] as List) Text('• ${an['detail']}', style: const TextStyle(fontSize: 12)),
      if ((r['anomalies'] as List).isEmpty) const Text('Ninguna', style: TextStyle(color: RC.muted)),
      if (r['vibration'] != null) ...[
        const SectionHeader('Vibración'),
        Panel(
          child: Text(
            'Muestreo ${r['vibration']['frecuencia_muestreo_hz']} Hz · dominantes '
            '${(r['vibration']['dominantes'] as List).map((d) => '${d['freq_hz']} Hz').join(', ')}'
            '${r['vibration']['sincronizacion']?['lag_s'] != null ? ' · desfase con el audio ${r['vibration']['sincronizacion']['lag_s']} s' : ''}',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
      const SectionHeader('Precisión validada'),
      Text(
        r['validated_accuracy'] == null
            ? 'Sin validar todavía con suficientes grabaciones con RPM de referencia.'
            : 'MAE ${r['validated_accuracy']['mae_rpm']} rpm · MAPE ${r['validated_accuracy']['mape_pct']} % '
                '(n=${r['validated_accuracy']['n']})',
        style: const TextStyle(color: RC.muted),
      ),
      const SectionHeader('Limitaciones'),
      for (final l in r['limitations'] as List) Text('• $l', style: const TextStyle(color: RC.muted, fontSize: 12)),
    ]);
  }
}

// ======================================================================= VALIDATION
class ValidationTab extends StatefulWidget {
  const ValidationTab({super.key});

  @override
  State<ValidationTab> createState() => _ValidationTabState();
}

class _ValidationTabState extends State<ValidationTab> {
  bool running = false;
  Key _k = UniqueKey();

  @override
  Widget build(BuildContext context) => AsyncView<Json>(
        key: _k,
        load: Api.validation,
        builder: (ctx, v, _) {
          final latest = v['latest'] as Json?;
          final metrics = latest?['metrics'] as Json?;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            const Panel(
              child: Text(
                'La precisión solo se puede medir comparando con RPM obtenidas por un instrumento independiente '
                '(tacómetro óptico o inductivo). Graba sesiones con distintos motores, escapes, teléfonos y entornos, '
                'anota la RPM de referencia y ejecuta la validación.',
                style: TextStyle(fontSize: 12, color: RC.muted),
              ),
            ),
            const SizedBox(height: 12),
            TileGrid([
              StatTile('Sesiones con referencia', '${v['dataset_sessions']}', icon: Icons.dataset),
              StatTile('Algoritmo', '${v['algorithm_version']}', icon: Icons.memory),
            ]),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: running
                  ? null
                  : () async {
                      setState(() => running = true);
                      try {
                        await Api.runValidation();
                      } catch (e) {
                        if (context.mounted) toast(context, e.toString());
                      }
                      setState(() {
                        running = false;
                        _k = UniqueKey();
                      });
                    },
              icon: const Icon(Icons.science),
              label: const Text('EJECUTAR VALIDACIÓN'),
            ),
            if (metrics != null) ...[
              const SectionHeader('Resultado'),
              Panel(child: Text('${metrics['statement']}', style: const TextStyle(fontSize: 12))),
              const SizedBox(height: 10),
              if (metrics['dataset']['enough_data'] == true)
                _MetricsGrid(m: metrics['overall'] as Json)
              else
                Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Ver datos provisionales (no concluyentes)', style: TextStyle(color: RC.muted, fontSize: 13)),
                    children: [Opacity(opacity: .6, child: _MetricsGrid(m: metrics['overall'] as Json))],
                  ),
                ),
              Text('Ejecutada ${fmtDate(latest!['created_at'] as String?)} · ${latest['algorithm_version']}',
                  style: const TextStyle(color: RC.muted, fontSize: 11)),
              for (final g in (metrics['groups'] as Json).entries) ...[
                SectionHeader({
                      'architecture': 'Por arquitectura',
                      'displacement': 'Por cilindrada',
                      'exhaust': 'Por escape',
                      'condition': 'Por condición acústica',
                      'phone': 'Por teléfono',
                    }[g.key] ??
                    g.key),
                Panel(
                  child: Column(children: [
                    const Row(children: [
                      Expanded(flex: 3, child: Text('GRUPO', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
                      Expanded(child: Text('N', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
                      Expanded(child: Text('MAE', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
                      Expanded(child: Text('MAPE', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
                      Expanded(child: Text('VÁLIDAS', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
                    ]),
                    for (final e in (g.value as Json).entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          Expanded(flex: 3, child: Text(e.key, style: const TextStyle(fontSize: 12))),
                          Expanded(child: Text('${e.value['n']}', style: const TextStyle(fontSize: 12))),
                          Expanded(child: Text(e.value['mae_rpm'] == null ? '—' : '${e.value['mae_rpm']}', style: const TextStyle(fontSize: 12))),
                          Expanded(child: Text(e.value['mape_pct'] == null ? '—' : '${e.value['mape_pct']} %', style: const TextStyle(fontSize: 12))),
                          Expanded(
                            child: Text(e.value['valid_rate'] == null ? '—' : '${((e.value['valid_rate'] as num) * 100).round()} %',
                                style: const TextStyle(fontSize: 12)),
                          ),
                        ]),
                      ),
                  ]),
                ),
              ],
              const SectionHeader('Calibración de la confianza'),
              Panel(
                child: Column(children: [
                  for (final b in (latest['calibration']['bins'] as List))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        SizedBox(width: 90, child: Text('${b['lo']}–${b['hi']}', style: const TextStyle(fontSize: 12))),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: (b['accuracy'] as num?)?.toDouble() ?? 0,
                            color: RC.green,
                            backgroundColor: RC.surface2,
                            minHeight: 6,
                          ),
                        ),
                        SizedBox(
                          width: 90,
                          child: Text(b['accuracy'] == null ? 'n=${b['n']}' : '${((b['accuracy'] as num) * 100).round()} % (n=${b['n']})',
                              textAlign: TextAlign.right, style: const TextStyle(fontSize: 11)),
                        ),
                      ]),
                    ),
                  const SizedBox(height: 4),
                  const Text('Porcentaje de estimaciones con error ≤ 5 % para cada nivel de confianza.',
                      style: TextStyle(color: RC.muted, fontSize: 11)),
                ]),
              ),
            ],
          ]);
        },
      );
}

class _MetricsGrid extends StatelessWidget {
  final Json m;
  const _MetricsGrid({required this.m});

  String _v(String k, [String u = '']) => m[k] == null ? '—' : '${m[k]}$u';

  @override
  Widget build(BuildContext context) => TileGrid([
        StatTile('MAE', _v('mae_rpm'), unit: 'rpm', icon: Icons.straighten),
        StatTile('RMSE', _v('rmse_rpm'), unit: 'rpm', icon: Icons.functions),
        StatTile('Error porcentual medio', _v('mape_pct'), unit: '%', icon: Icons.percent),
        StatTile('Estimaciones válidas', m['valid_rate'] == null ? '—' : '${((m['valid_rate'] as num) * 100).round()}', unit: '%',
            icon: Icons.check_circle),
        StatTile('Latencia', _v('latency_ms_mean'), unit: 'ms', icon: Icons.timer),
        StatTile('Estabilidad (CV)', _v('stability_cv_pct'), unit: '%', icon: Icons.timeline),
        StatTile('IC95 del MAE', m['mae_ci95_rpm'] == null ? '—' : '${m['mae_ci95_rpm'][0]}–${m['mae_ci95_rpm'][1]}', unit: 'rpm',
            icon: Icons.analytics),
        StatTile('Dentro de ±5 %', m['within_5pct'] == null ? '—' : '${((m['within_5pct'] as num) * 100).round()}', unit: '%',
            icon: Icons.verified),
      ]);
}
