import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../api.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'engine_widgets.dart';
import 'live_engine.dart';

/// Accelerometer / gyroscope capture and analysis. Vibration supports the audio analysis;
/// it is never shown as a direct RPM measurement.
class VibrationTab extends StatefulWidget {
  final LiveEngine live;
  const VibrationTab({super.key, required this.live});

  @override
  State<VibrationTab> createState() => _VibrationTabState();
}

class _VibrationTabState extends State<VibrationTab> {
  final List<Json> samples = [];
  StreamSubscription? _acc, _gyr;
  Json? _g;
  Timer? _timer;
  int seconds = 10;
  bool capturing = false;
  bool analyzing = false;
  Json? result;
  String? error;
  int? _t0;

  @override
  void dispose() {
    _stopSensors();
    super.dispose();
  }

  void _stopSensors() {
    _acc?.cancel();
    _gyr?.cancel();
    _timer?.cancel();
    _acc = _gyr = null;
  }

  void _capture() {
    setState(() {
      samples.clear();
      result = null;
      error = null;
      capturing = true;
    });
    _t0 = DateTime.now().millisecondsSinceEpoch;
    try {
      _gyr = gyroscopeEventStream(samplingPeriod: SensorInterval.fastestInterval)
          .listen((e) => _g = {'gx': e.x, 'gy': e.y, 'gz': e.z}, onError: (_) {}, cancelOnError: true);
      _acc = accelerometerEventStream(samplingPeriod: SensorInterval.fastestInterval).listen((e) {
        samples.add({'t': DateTime.now().millisecondsSinceEpoch - _t0!, 'ax': e.x, 'ay': e.y, 'az': e.z, ...?_g});
        if (samples.length % 20 == 0 && mounted) setState(() {});
      }, onError: (e) {
        if (mounted) setState(() => error = 'Acelerómetro no disponible en este dispositivo');
      }, cancelOnError: true);
    } catch (_) {
      error = 'Acelerómetro no disponible en este dispositivo';
    }
    _timer = Timer(Duration(seconds: seconds), _finish);
  }

  Future<void> _finish() async {
    _stopSensors();
    setState(() {
      capturing = false;
      analyzing = samples.length >= 32;
      if (samples.length < 32) error ??= 'No se recibieron suficientes muestras del sensor (${samples.length})';
    });
    if (samples.length < 32) return;
    try {
      final r = await Api.analyzeVibration(samples);
      if (mounted) setState(() => result = r);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => analyzing = false);
    }
  }

  List<double> _col(String k, List<Json> s) => [for (final x in s) ((x[k] ?? 0) as num).toDouble()];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.live,
        builder: (ctx, _) {
          final liveVib = widget.live.running ? widget.live.vibration : const <Json>[];
          final src = capturing ? samples : liveVib;
          final tail = src.length > 400 ? src.sublist(src.length - 400) : src;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            const Panel(
              child: Text(
                'Coloca el teléfono firme sobre la moto (depósito o asiento) con el motor en marcha y la moto detenida. '
                'La vibración ayuda a validar patrones del motor, pero no mide las RPM directamente: el sensor del '
                'teléfono muestrea a pocas centenas de Hz.',
                style: TextStyle(fontSize: 12, color: RC.muted),
              ),
            ),
            const SectionHeader('Aceleración en tres ejes'),
            Panel(
              child: VibrationChart(
                t: [for (final s in tail) ((s['t'] as num).toDouble()) / 1000],
                axes: {'ax': _col('ax', tail), 'ay': _col('ay', tail), 'az': _col('az', tail)},
              ),
            ),
            const SizedBox(height: 6),
            Text(
              capturing
                  ? 'Capturando… ${samples.length} muestras'
                  : (widget.live.running ? 'Mostrando la vibración de la captura en vivo' : 'Sensor en reposo'),
              style: const TextStyle(color: RC.muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Row(children: [
              const Text('Duración'),
              Expanded(
                child: Slider(
                  value: seconds.toDouble(),
                  min: 5,
                  max: 30,
                  divisions: 5,
                  label: '$seconds s',
                  activeColor: RC.red,
                  onChanged: capturing ? null : (v) => setState(() => seconds = v.round()),
                ),
              ),
              Text('$seconds s'),
            ]),
            FilledButton.icon(
              onPressed: capturing || analyzing || widget.live.running ? null : _capture,
              icon: analyzing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.vibration),
              label: Text(capturing ? 'CAPTURANDO…' : 'CAPTURAR Y ANALIZAR'),
            ),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: RC.red))),
            if (result != null) VibrationResult(result: result!),
            const SectionHeader('Historial de vibraciones'),
            AsyncView<List<Json>>(
              load: Api.engineSessions,
              builder: (ctx, sessions, _) {
                final withVib = sessions.where((s) => s['has_vibration'] == true).toList();
                if (withVib.isEmpty) {
                  return const Text('Las sesiones guardadas con vibración aparecerán aquí.', style: TextStyle(color: RC.muted));
                }
                return Column(children: [
                  for (final s in withVib)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.vibration, color: RC.red),
                          title: Text((s['label'] as String).isEmpty ? 'Sesión ${s['id']}' : s['label'] as String),
                          subtitle: Text('${s['created_at']}'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: const Text('VIBRACIÓN')),
                                body: AsyncView<Json>(
                                  load: () => Api.engineSession(s['id'] as int),
                                  builder: (ctx, full, _) => ListView(
                                    padding: const EdgeInsets.all(16),
                                    children: [VibrationResult(result: full['vibration'] as Json)],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]);
              },
            ),
          ]);
        },
      );
}

class VibrationResult extends StatelessWidget {
  final Json result;
  const VibrationResult({super.key, required this.result});

  @override
  Widget build(BuildContext context) {
    final r = result;
    final stab = r['stability'] as Json? ?? {};
    final per = r['periodicity'] as Json?;
    final series = r['series'] as Json?;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Resultado'),
      TileGrid([
        StatTile('Muestreo', '${r['sample_rate_hz']}', unit: 'Hz', icon: Icons.speed),
        StatTile('Límite observable', '${r['nyquist_hz']}', unit: 'Hz', icon: Icons.vertical_align_top),
        StatTile('Dominante', r['dominant'] is List && (r['dominant'] as List).isNotEmpty ? '${r['dominant'][0]['freq_hz']}' : '—',
            unit: 'Hz', icon: Icons.waves),
        StatTile('Estabilidad', stab['stable'] == null ? '—' : (stab['stable'] == true ? 'Estable' : 'Variable'),
            icon: Icons.timeline),
      ]),
      if (series != null) ...[
        const SectionHeader('Señal registrada'),
        Panel(
          child: VibrationChart(
            t: (series['t'] as List).map((v) => (v as num).toDouble()).toList(),
            axes: {
              for (final k in ['ax', 'ay', 'az']) k: (series[k] as List).map((v) => (v as num).toDouble()).toList(),
            },
          ),
        ),
      ],
      const SectionHeader('Frecuencias vibratorias'),
      Panel(
        padding: const EdgeInsets.fromLTRB(6, 12, 12, 8),
        child: SpectrumChart(
          points: curve(r['spectrum']),
          fmax: (r['nyquist_hz'] as num).toDouble(),
          peaks: [for (final p in (r['dominant'] as List? ?? const [])) (p['freq_hz'] as num).toDouble()],
        ),
      ),
      const SizedBox(height: 10),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const RaceTitle('Patrones', size: 13),
          const SizedBox(height: 6),
          Text(per == null || per['period_s'] == null
              ? 'Sin patrón repetitivo claro'
              : 'Patrón repetitivo cada ${per['period_s']} s (fuerza ${per['strength']})'),
          for (final ax in ['ax', 'ay', 'az'])
            if (r['axes']?[ax] != null)
              Text('${ax.toUpperCase()}: RMS ${r['axes'][ax]['rms']} m/s² · pico ${r['axes'][ax]['peak']}',
                  style: const TextStyle(color: RC.muted, fontSize: 12)),
          if (r['sync'] != null && r['sync']['lag_s'] != null)
            Text('Sincronización con el audio: desfase ${r['sync']['lag_s']} s (correlación ${r['sync']['correlation']})',
                style: const TextStyle(color: RC.muted, fontSize: 12)),
        ]),
      ),
      if ((r['anomalies'] as List? ?? const []).isNotEmpty) ...[
        const SectionHeader('Anomalías'),
        for (final a in r['anomalies'] as List)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Panel(
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, color: RC.yellow),
                const SizedBox(width: 10),
                Expanded(child: Text('${a['detail']}', style: const TextStyle(fontSize: 12))),
              ]),
            ),
          ),
      ],
    ]);
  }
}
