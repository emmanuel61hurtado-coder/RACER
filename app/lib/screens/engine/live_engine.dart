import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../api.dart';

/// Capture logic for Engine Intelligence (no UI here).
///
/// Audio: microphone PCM16 mono 16 kHz with the OS echo cancellation, noise suppression and
/// automatic gain turned OFF (they would distort the engine harmonics). Chunks are streamed to
/// the backend over a WebSocket, which answers with one analysis per 250 ms.
/// Vibration: accelerometer + gyroscope at the fastest rate the phone allows.
/// Nothing is uploaded for storage unless the user saves the session.
class LiveEngine extends ChangeNotifier {
  static const sampleRate = 16000;
  static const maxSeconds = 120;

  final AudioRecorder _rec = AudioRecorder();
  WebSocketChannel? _ws;
  StreamSubscription<Uint8List>? _audioSub;
  StreamSubscription? _wsSub, _accSub, _gyrSub;

  int? bikeId;
  bool running = false;
  bool connecting = false;
  String? error;
  DateTime? startedAt;

  Json? last; // latest analysis message
  Json? model; // engine model sent by the server
  final List<List<int>> spectrogram = []; // rolling rows for the live spectrogram
  final List<double> rpmTrace = [];
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  int _pcmBytes = 0;

  final List<Json> vibration = [];
  Json? _gyroLast;
  int? _t0;

  Duration get elapsed => startedAt == null ? Duration.zero : DateTime.now().difference(startedAt!);
  double get recordedSeconds => _pcmBytes / 2 / sampleRate;
  bool get hasRecording => _pcmBytes > sampleRate * 2; // more than 1 s

  Future<void> start(int? bike, {bool withVibration = true}) async {
    if (running || connecting) return;
    error = null;
    connecting = true;
    bikeId = bike;
    notifyListeners();
    try {
      if (!await _rec.hasPermission()) {
        throw Exception('Permiso de micrófono denegado. Actívalo en los ajustes del sistema.');
      }
      _clear();
      _ws = WebSocketChannel.connect(Api.liveSocket(bike, sampleRate));
      await _ws!.ready;
      _wsSub = _ws!.stream.listen(_onMessage, onError: (e) => _fail('Conexión perdida: $e'), onDone: () {
        if (running) _fail('El servidor cerró la conexión');
      });
      final stream = await _rec.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      ));
      _audioSub = stream.listen((chunk) {
        _ws?.sink.add(chunk);
        if (_pcmBytes < maxSeconds * sampleRate * 2) {
          _pcm.add(chunk);
          _pcmBytes += chunk.length;
        }
      });
      if (withVibration) _startVibration();
      startedAt = DateTime.now();
      running = true;
    } catch (e) {
      await _teardown();
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  void _startVibration() {
    _t0 = DateTime.now().millisecondsSinceEpoch;
    try {
      _gyrSub = gyroscopeEventStream(samplingPeriod: SensorInterval.fastestInterval)
          .listen((e) => _gyroLast = {'gx': e.x, 'gy': e.y, 'gz': e.z}, onError: (_) {}, cancelOnError: true);
      _accSub = accelerometerEventStream(samplingPeriod: SensorInterval.fastestInterval).listen((e) {
        if (vibration.length >= 120000) return;
        vibration.add({
          't': DateTime.now().millisecondsSinceEpoch - _t0!,
          'ax': e.x,
          'ay': e.y,
          'az': e.z,
          ...?_gyroLast,
        });
      }, onError: (_) {}, cancelOnError: true);
    } catch (_) {}
  }

  void _onMessage(dynamic raw) {
    final m = jsonDecode(raw as String) as Json;
    if (m['type'] == 'ready') {
      model = m['model'] as Json?;
    } else if (m['type'] == 'analysis') {
      last = m;
      final spec = (m['spectrum'] as List).map((p) => (p[1] as num).toDouble()).toList();
      if (spec.isNotEmpty) {
        final top = spec.reduce((a, b) => a > b ? a : b);
        spectrogram.add([for (final v in spec) (((v - (top - 70)) / 70).clamp(0.0, 1.0) * 255).round()]);
        if (spectrogram.length > 120) spectrogram.removeAt(0);
      }
      final rpm = (m['estimate']?['rpm'] as num?)?.toDouble();
      rpmTrace.add(rpm ?? double.nan);
      if (rpmTrace.length > 240) rpmTrace.removeAt(0);
    }
    notifyListeners();
  }

  void _fail(String msg) {
    error = msg;
    stop();
  }

  Future<void> stop() async {
    await _teardown();
    running = false;
    notifyListeners();
  }

  Future<void> _teardown() async {
    await _audioSub?.cancel();
    _audioSub = null;
    try {
      if (await _rec.isRecording()) await _rec.stop();
    } catch (_) {}
    await _accSub?.cancel();
    await _gyrSub?.cancel();
    _accSub = _gyrSub = null;
    await _wsSub?.cancel();
    _wsSub = null;
    await _ws?.sink.close();
    _ws = null;
  }

  void _clear() {
    last = null;
    spectrogram.clear();
    rpmTrace.clear();
    vibration.clear();
    _pcm.clear();
    _pcmBytes = 0;
  }

  /// Uploads the captured audio (and vibration) as an analysis session.
  Future<Json> save({
    required String label,
    String condition = '',
    String phoneModel = '',
    String micPosition = '',
    double? referenceRpm,
    String referenceSource = '',
    bool storeAudio = false,
  }) {
    final pcm = _pcm.toBytes();
    return Api.createEngineSession({
      if (bikeId != null) 'bike_id': '$bikeId',
      'label': label,
      'condition': condition,
      'phone_model': phoneModel,
      'mic_position': micPosition,
      if (referenceRpm != null) 'reference_rpm': '$referenceRpm',
      'reference_source': referenceSource,
      'store_audio': '$storeAudio',
      if (vibration.length >= 32) 'vibration_json': jsonEncode(vibration),
    }, wavFromPcm16(pcm, sampleRate));
  }

  void discard() {
    _clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _teardown();
    _rec.dispose();
    super.dispose();
  }
}

Uint8List wavFromPcm16(Uint8List pcm, int sampleRate) {
  final b = BytesBuilder();
  final h = ByteData(44);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, sampleRate, Endian.little);
  h.setUint32(28, sampleRate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  str(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  b.add(h.buffer.asUint8List());
  b.add(pcm);
  return b.toBytes();
}
