import 'package:flutter/material.dart';

import '../../api.dart';
import '../../format.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'engine_profile_tab.dart';
import 'engine_sessions.dart';
import 'engine_widgets.dart';
import 'live_engine.dart';
import 'vibration_tab.dart';

/// Engine Intelligence: RPM estimation from sound, spectra, vibration, profiles, comparison,
/// reports and accuracy validation.
class EngineScreen extends StatefulWidget {
  const EngineScreen({super.key});

  @override
  State<EngineScreen> createState() => _EngineScreenState();
}

class _EngineScreenState extends State<EngineScreen> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 7, vsync: this);
  final live = LiveEngine();
  int? bikeId;

  @override
  void dispose() {
    live.dispose();
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('ENGINE INTELLIGENCE'),
          bottom: TabBar(
            controller: tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: RC.red,
            labelColor: Colors.white,
            unselectedLabelColor: RC.muted,
            labelStyle: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, fontSize: 12),
            tabs: const [
              Tab(text: 'EN VIVO'),
              Tab(text: 'ESPECTRO'),
              Tab(text: 'VIBRACIÓN'),
              Tab(text: 'PERFIL MOTOR'),
              Tab(text: 'COMPARAR'),
              Tab(text: 'INFORMES'),
              Tab(text: 'VALIDACIÓN'),
            ],
          ),
        ),
        body: AsyncView<List<Json>>(
          load: Api.engineProfiles,
          builder: (ctx, profiles, reload) {
            if (bikeId != null && !profiles.any((p) => p['bike']['id'] == bikeId)) bikeId = null;
            bikeId ??= profiles.isNotEmpty ? profiles.first['bike']['id'] as int : null;
            final current = profiles.where((p) => p['bike']['id'] == bikeId).firstOrNull;
            void pick(int? id) => setState(() => bikeId = id);
            return TabBarView(controller: tabs, children: [
              LiveTab(live: live, profiles: profiles, current: current, onPick: pick, onOpenProfile: () => tabs.animateTo(3),
                  onSaved: () => tabs.animateTo(5)),
              SpectrumTab(live: live),
              VibrationTab(live: live),
              EngineProfileTab(profiles: profiles, current: current, onPick: pick, onSaved: reload),
              const CompareTab(),
              const ReportsTab(),
              const ValidationTab(),
            ]);
          },
        ),
      );
}

Widget bikePicker(List<Json> profiles, Json? current, void Function(int?) onPick) {
  if (profiles.isEmpty) {
    return const Panel(child: Text('Añade una moto en el Garaje para configurar su motor.', style: TextStyle(color: RC.muted)));
  }
  return DropdownButtonFormField<int>(
    initialValue: current?['bike']['id'] as int?,
    decoration: const InputDecoration(labelText: 'Moto', prefixIcon: Icon(Icons.two_wheeler)),
    items: [
      for (final p in profiles)
        DropdownMenuItem(
          value: p['bike']['id'] as int,
          child: Text('${bikeName(p['bike'] as Json)}${p['profile'] == null ? '  · sin perfil' : ''}'),
        ),
    ],
    onChanged: onPick,
  );
}

// ======================================================================= LIVE
class LiveTab extends StatelessWidget {
  final LiveEngine live;
  final List<Json> profiles;
  final Json? current;
  final void Function(int?) onPick;
  final VoidCallback onOpenProfile;
  final VoidCallback onSaved;
  const LiveTab({
    super.key,
    required this.live,
    required this.profiles,
    required this.current,
    required this.onPick,
    required this.onOpenProfile,
    required this.onSaved,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: live,
        builder: (ctx, _) {
          final m = live.last;
          final e = m?['estimate'] as Json?;
          final prof = current?['profile'] as Json?;
          final redline = (prof?['redline_rpm'] as num?)?.toDouble();
          final maxRpm = (((prof?['max_rpm'] ?? prof?['redline_rpm'] ?? 13000) as num).toDouble() * 1.1 / 1000).ceil() * 1000.0;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            const SafetyBanner(),
            const SizedBox(height: 12),
            IgnorePointer(ignoring: live.running, child: bikePicker(profiles, current, onPick)),
            if (current != null && prof == null) ...[
              const SizedBox(height: 10),
              Panel(
                child: Row(children: [
                  const Icon(Icons.info_outline, color: RC.yellow),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Sin perfil técnico del motor solo se muestra el espectro: '
                        'las RPM no se pueden interpretar.', style: TextStyle(fontSize: 12)),
                  ),
                  TextButton(onPressed: onOpenProfile, child: const Text('CONFIGURAR')),
                ]),
              ),
            ],
            const SizedBox(height: 8),
            Center(
              child: RPMGauge(
                rpm: (e?['rpm'] as num?)?.toDouble(),
                maxRpm: maxRpm,
                redline: redline,
                status: e?['status'] as String? ?? (live.running ? 'unavailable' : null),
              ),
            ),
            if (e != null && (e['reasons'] as List).isNotEmpty)
              Center(
                child: Text((e['reasons'] as List).join(' · '),
                    textAlign: TextAlign.center, style: const TextStyle(color: RC.muted, fontSize: 12)),
              ),
            const SizedBox(height: 12),
            TileGrid([
              ConfidenceIndicator((e?['confidence'] as num?)?.toDouble(),
                  calibrated: (e?['calibrated_confidence'] as num?)?.toDouble()),
              SignalQualityIndicator(m?['quality'] as Json?),
              MeterBar(label: 'Estabilidad', icon: Icons.timeline, value: (m?['stability'] as num?)?.toDouble()),
              MeterBar(
                label: 'Frecuencia base',
                icon: Icons.waves,
                value: null,
                text: e?['freq_hz'] == null ? '—' : '${(e!['freq_hz'] as num).toStringAsFixed(1)} Hz',
              ),
            ]),
            const SizedBox(height: 10),
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: live.running ? RC.red : RC.muted, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  RaceTitle(live.running ? 'Capturando' : (live.connecting ? 'Conectando…' : 'Detenido'), size: 13),
                  const Spacer(),
                  Text(fmtDuration(live.elapsed.inSeconds), style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 6),
                Text(
                  [
                    if (e?['firing_hz'] != null) 'Combustión ${(e!['firing_hz'] as num).toStringAsFixed(1)} Hz',
                    if (e?['method'] != null && e!['rpm'] != null) 'Método: ${e['method']}',
                    if (m?['quality']?['rms_dbfs'] != null) 'Nivel ${m!['quality']['rms_dbfs']} dBFS',
                    if (live.vibration.isNotEmpty) 'Vibración: ${live.vibration.length} muestras',
                  ].join('  ·  '),
                  style: const TextStyle(color: RC.muted, fontSize: 12),
                ),
                if ((m?['quality']?['issues'] as List?)?.isNotEmpty ?? false) ...[
                  const SizedBox(height: 6),
                  for (final i in m!['quality']['issues'] as List)
                    Text('• $i', style: const TextStyle(color: RC.yellow, fontSize: 12)),
                ],
                if (live.error != null) ...[
                  const SizedBox(height: 6),
                  Text(live.error!, style: const TextStyle(color: RC.red)),
                ],
              ]),
            ),
            if (live.rpmTrace.where((v) => !v.isNaN).length > 1) ...[
              const SectionHeader('RPM estimadas'),
              Panel(
                padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
                child: LineChart(
                  height: 120,
                  fill: false,
                  series: [
                    ChartSeries([
                      for (var i = 0; i < live.rpmTrace.length; i++)
                        if (!live.rpmTrace[i].isNaN) Offset(i * .25, live.rpmTrace[i])
                    ], RC.red, 'RPM'),
                  ],
                  yLabel: (v) => v.toStringAsFixed(0),
                  xLabel: (v) => '${v.toStringAsFixed(0)} s',
                ),
              ),
            ],
            const SizedBox(height: 18),
            if (!live.running)
              FilledButton.icon(
                onPressed: live.connecting ? null : () => live.start(current?['bike']['id'] as int?),
                icon: const Icon(Icons.mic),
                label: const Text('INICIAR CAPTURA'),
              )
            else
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: RC.surface2),
                onPressed: live.stop,
                icon: const Icon(Icons.stop),
                label: const Text('DETENER'),
              ),
            if (!live.running && live.hasRecording) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _save(context),
                icon: const Icon(Icons.save),
                label: Text('GUARDAR SESIÓN (${live.recordedSeconds.toStringAsFixed(0)} s)'),
              ),
              TextButton(onPressed: live.discard, child: const Text('Descartar grabación', style: TextStyle(color: RC.muted))),
            ],
            const SizedBox(height: 8),
            const Text(
              'El audio se envía a tu servidor solo para analizarlo y no se guarda salvo que lo pidas al guardar la sesión.',
              style: TextStyle(color: RC.muted, fontSize: 11),
              textAlign: TextAlign.center,
            ),
          ]);
        },
      );

  Future<void> _save(BuildContext context) async {
    final res = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RC.surface,
      builder: (_) => SaveSessionSheet(live: live),
    );
    if (res != null && context.mounted) {
      toast(context, 'Sesión guardada: ${statusLabels[res['estimate_status']] ?? ''}');
      live.discard();
      AppState.I.changed();
      onSaved();
    }
  }
}

class SaveSessionSheet extends StatefulWidget {
  final LiveEngine live;
  const SaveSessionSheet({super.key, required this.live});

  @override
  State<SaveSessionSheet> createState() => _SaveSessionSheetState();
}

class _SaveSessionSheetState extends State<SaveSessionSheet> {
  final label = TextEditingController();
  final phone = TextEditingController();
  final mic = TextEditingController(text: 'A 50 cm de la salida del escape');
  final ref = TextEditingController();
  final refSource = TextEditingController();
  String condition = 'parado';
  bool storeAudio = false;
  bool saving = false;
  String? error;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const RaceTitle('Guardar sesión de análisis'),
            const SizedBox(height: 12),
            TextField(controller: label, decoration: const InputDecoration(labelText: 'Nombre (p. ej. Ralentí en frío)')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: condition,
              decoration: const InputDecoration(labelText: 'Condición'),
              items: const [
                DropdownMenuItem(value: 'parado', child: Text('Moto parada, motor en marcha')),
                DropdownMenuItem(value: 'caballete', child: Text('En caballete')),
                DropdownMenuItem(value: 'banco', child: Text('Banco de pruebas')),
                DropdownMenuItem(value: 'pista', child: Text('Pista (teléfono fijo, sin manipular)')),
              ],
              onChanged: (v) => setState(() => condition = v!),
            ),
            const SizedBox(height: 10),
            TextField(controller: mic, decoration: const InputDecoration(labelText: 'Posición del teléfono')),
            const SizedBox(height: 10),
            TextField(controller: phone, decoration: const InputDecoration(labelText: 'Modelo de teléfono')),
            const SectionHeader('Referencia para validar (opcional)'),
            const Text('Si mediste las RPM con un tacómetro independiente, anótalas: sirven para calcular la precisión real.',
                style: TextStyle(color: RC.muted, fontSize: 12)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: ref,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'RPM de referencia'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: refSource, decoration: const InputDecoration(labelText: 'Instrumento'))),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeTrackColor: RC.red,
              value: storeAudio,
              onChanged: (v) => setState(() => storeAudio = v),
              title: const Text('Conservar el audio', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Si no, solo se guardan los resultados del análisis', style: TextStyle(color: RC.muted)),
            ),
            if (error != null) Text(error!, style: const TextStyle(color: RC.red)),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setState(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        final r = await widget.live.save(
                          label: label.text.trim(),
                          condition: condition,
                          phoneModel: phone.text.trim(),
                          micPosition: mic.text.trim(),
                          referenceRpm: double.tryParse(ref.text.replaceAll(',', '.')),
                          referenceSource: refSource.text.trim(),
                          storeAudio: storeAudio,
                        );
                        if (context.mounted) Navigator.pop(context, r);
                      } catch (e) {
                        setState(() {
                          saving = false;
                          error = e.toString();
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('ANALIZAR Y GUARDAR'),
            ),
          ]),
        ),
      );
}

// ======================================================================= SPECTRUM
class SpectrumTab extends StatefulWidget {
  final LiveEngine live;
  const SpectrumTab({super.key, required this.live});

  @override
  State<SpectrumTab> createState() => _SpectrumTabState();
}

class _SpectrumTabState extends State<SpectrumTab> {
  int? sessionId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.live,
        builder: (ctx, _) {
          final m = widget.live.last;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            const SectionHeader('Espectro en vivo (FFT)'),
            Panel(
              padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
              child: SpectrumChart(
                points: m == null ? const [] : curve(m['spectrum']),
                peaks: [for (final p in (m?['peaks'] as List? ?? const [])) (p['freq_hz'] as num).toDouble()],
                baseHz: (m?['estimate']?['freq_hz'] as num?)?.toDouble(),
              ),
            ),
            const SizedBox(height: 6),
            const Text('Líneas amarillas: armónicos (H1, H2…) de la frecuencia base identificada. Puntos: picos relevantes.',
                style: TextStyle(color: RC.muted, fontSize: 11)),
            const SectionHeader('Espectrograma dinámico'),
            Panel(child: SpectrogramViewer(rows: widget.live.spectrogram, timeLabel: 'últimos ${widget.live.spectrogram.length ~/ 4} s →')),
            if (m != null) ...[
              const SectionHeader('Picos detectados'),
              Panel(child: _PeakTable(peaks: (m['peaks'] as List).cast<Json>(), baseHz: (m['estimate']?['freq_hz'] as num?)?.toDouble())),
            ],
            if (m == null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('Inicia la captura en la pestaña EN VIVO para ver el espectro en tiempo real.',
                    style: TextStyle(color: RC.muted), textAlign: TextAlign.center),
              ),
            const SectionHeader('Sesión guardada'),
            AsyncView<List<Json>>(
              load: Api.engineSessions,
              builder: (ctx, sessions, _) => sessions.isEmpty
                  ? const Text('Aún no hay sesiones guardadas.', style: TextStyle(color: RC.muted))
                  : Column(children: [
                      DropdownButtonFormField<int>(
                        initialValue: sessionId,
                        decoration: const InputDecoration(labelText: 'Ver espectro de una sesión'),
                        items: [
                          for (final s in sessions)
                            DropdownMenuItem(value: s['id'] as int, child: Text(sessionTitle(s), overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setState(() => sessionId = v),
                      ),
                      if (sessionId != null)
                        AsyncView<Json>(
                          key: ValueKey(sessionId),
                          load: () => Api.engineSession(sessionId!),
                          builder: (ctx, s, _) => SessionSpectra(session: s),
                        ),
                    ]),
            ),
          ]);
        },
      );
}

class SessionSpectra extends StatelessWidget {
  final Json session;
  const SessionSpectra({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    final a = session['analysis'] as Json;
    final sg = a['spectrogram'] as Json?;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      Panel(
        padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
        child: SpectrumChart(
          points: curve(a['spectrum']),
          fmax: 2000,
          peaks: [for (final p in (a['peaks'] as List? ?? const [])) (p['freq_hz'] as num).toDouble()],
          baseHz: (session['estimate_freq_hz'] as num?)?.toDouble(),
        ),
      ),
      const SizedBox(height: 10),
      if (sg != null)
        Panel(
          child: SpectrogramViewer(
            rows: [for (final r in sg['values'] as List) (r as List).cast<int>()],
            fmax: ((sg['freqs'] as List).last as num).toDouble(),
            timeLabel: '${session['duration_s']} s →',
          ),
        ),
      const SizedBox(height: 10),
      Panel(child: _PeakTable(peaks: (a['peaks'] as List? ?? const []).cast<Json>(), baseHz: (session['estimate_freq_hz'] as num?)?.toDouble())),
    ]);
  }
}

class _PeakTable extends StatelessWidget {
  final List<Json> peaks;
  final double? baseHz;
  const _PeakTable({required this.peaks, this.baseHz});

  String _harm(double f) {
    if (baseHz == null || baseHz! <= 0) return '';
    final k = f / baseHz!;
    final r = k.round();
    return r >= 1 && (k - r).abs() < .06 ? 'H$r' : '';
  }

  @override
  Widget build(BuildContext context) => peaks.isEmpty
      ? const Text('Sin picos destacados', style: TextStyle(color: RC.muted))
      : Column(children: [
          const Row(children: [
            Expanded(child: Text('FRECUENCIA', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
            Expanded(child: Text('NIVEL', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
            Expanded(child: Text('PROMINENCIA', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
            SizedBox(width: 40, child: Text('ARM.', style: TextStyle(fontSize: 10, color: RC.muted, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 6),
          for (final p in peaks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(child: Text('${p['freq_hz']} Hz', style: const TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text('${p['db']} dB')),
                Expanded(child: Text('+${p['prominence_db']} dB')),
                SizedBox(
                  width: 40,
                  child: Text(_harm((p['freq_hz'] as num).toDouble()),
                      style: const TextStyle(color: RC.yellow, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
        ]);
}

String sessionTitle(Json s) {
  final name = (s['label'] as String?)?.isNotEmpty == true ? s['label'] : 'Sesión ${s['id']}';
  final rpm = s['estimate_rpm'] == null ? '—' : '${(s['estimate_rpm'] as num).round()} rpm';
  return '$name · $rpm · ${fmtDate(s['created_at'] as String?)}';
}
