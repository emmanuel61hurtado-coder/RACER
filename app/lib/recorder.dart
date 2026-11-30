import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'api.dart';

const _dist = Distance();

double metersBetween(LatLng a, LatLng b) => _dist.as(LengthUnit.Meter, a, b);

class Sample {
  final int t;
  final LatLng pos;
  final double? alt;
  final double speed; // km/h
  final double? lean;
  final double? accuracy;
  Sample(this.t, this.pos, this.alt, this.speed, this.lean, this.accuracy);

  Json toJson() => {
        't': t,
        'lat': pos.latitude,
        'lon': pos.longitude,
        'alt': alt,
        'speed': speed,
        'lean': lean,
        'accuracy': accuracy,
      };
}

/// Live recording session. Uploads points to the API in batches.
class Recorder extends ChangeNotifier {
  final String mode;
  final int? bikeId;
  final Json? circuit;
  final bool simulate;
  final bool autoPause;

  Recorder({required this.mode, this.bikeId, this.circuit, required this.simulate, required this.autoPause});

  int? rideId;
  String? error;
  bool running = false;
  bool paused = false; // manual pause
  bool autoPaused = false;

  final List<Sample> track = [];
  final List<Sample> _pending = [];
  double distance = 0, maxSpeed = 0, speed = 0, lean = 0, maxLeanL = 0, maxLeanR = 0;
  double? gpsAccuracy;
  Duration moving = Duration.zero;
  bool sensorLean = false;

  // laps
  final List<int> lapTimes = [];
  int? _lapStartT;
  bool _inGate = false;
  double _gateBest = double.infinity;
  int? _gateBestT;
  int? lastLapDelta; // ms vs best before this lap

  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<AccelerometerEvent>? _accSub;
  Timer? _ticker, _uploader, _sim;
  DateTime? _lastTick;
  int _slowSince = 0;
  double _leanFiltered = 0;
  double? _leanZero;

  int? get bestLap => lapTimes.isEmpty ? null : lapTimes.reduce(math.min);
  int? get lastLap => lapTimes.isEmpty ? null : lapTimes.last;
  int get currentLapMs => _lapStartT == null || track.isEmpty ? 0 : track.last.t - _lapStartT!;
  bool get isPaused => paused || autoPaused;
  bool get hasCircuit => circuit != null && mode != 'road';
  LatLng? get finish =>
      circuit == null ? null : LatLng((circuit!['finish_lat'] as num).toDouble(), (circuit!['finish_lon'] as num).toDouble());

  Future<void> start() async {
    try {
      final r = await Api.startRide({'mode': mode, 'bike_id': bikeId, 'circuit_id': circuit?['id']});
      rideId = r['id'] as int;
    } catch (e) {
      error = e.toString();
      notifyListeners();
      return;
    }
    running = true;
    _lastTick = DateTime.now();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => _tick());
    _uploader = Timer.periodic(const Duration(seconds: 4), (_) => _flush());
    if (simulate) {
      _startSim();
    } else {
      await _startGps();
      _startLeanSensor();
    }
    notifyListeners();
  }

  void _tick() {
    final now = DateTime.now();
    if (!isPaused && _lastTick != null) moving += now.difference(_lastTick!);
    _lastTick = now;
    notifyListeners();
  }

  // ---------------------------------------------------------- sources
  Future<void> _startGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        error = 'Activa el GPS del dispositivo';
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        error = 'Permiso de ubicación denegado';
        notifyListeners();
        return;
      }
      _gpsSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.bestForNavigation, distanceFilter: 0),
      ).listen((p) {
        error = null;
        gpsAccuracy = p.accuracy;
        final v = p.speed >= 0 ? p.speed * 3.6 : null;
        _onSample(Sample(
          p.timestamp.millisecondsSinceEpoch,
          LatLng(p.latitude, p.longitude),
          p.altitude,
          v ?? _derivedSpeed(p),
          sensorLean ? lean : null,
          p.accuracy,
        ));
      }, onError: (e) {
        error = 'GPS: $e';
        notifyListeners();
      });
    } catch (e) {
      error = 'GPS no disponible: $e';
      notifyListeners();
    }
  }

  double _derivedSpeed(Position p) {
    if (track.isEmpty) return 0;
    final last = track.last;
    final dt = (p.timestamp.millisecondsSinceEpoch - last.t) / 1000;
    if (dt <= 0) return last.speed;
    return metersBetween(last.pos, LatLng(p.latitude, p.longitude)) / dt * 3.6;
  }

  /// Phone mounted upright (portrait) on the bike: lean = roll from gravity.
  void _startLeanSensor() {
    try {
      _accSub = accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval).listen((e) {
        final roll = math.atan2(e.x, e.y) * 180 / math.pi;
        _leanZero ??= roll; // calibrate at start
        _leanFiltered = _leanFiltered * .85 + (roll - _leanZero!) * .15;
        sensorLean = true;
        lean = -_leanFiltered.clamp(-65.0, 65.0).toDouble();
      }, onError: (_) => sensorLean = false, cancelOnError: true);
    } catch (_) {
      sensorLean = false;
    }
  }

  void recalibrate() => _leanZero = null;

  // Simulated rider on a closed loop around the circuit's finish line (or a default spot).
  void _startSim() {
    final origin = finish ?? const LatLng(4.6097, -74.0817);
    final loop = _buildLoop(origin, mode == 'road' ? 1800 : 380);
    var idx = 0.0;
    var t = DateTime.now().millisecondsSinceEpoch;
    var v = 40.0;
    final rnd = math.Random();
    _sim = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (paused) return;
      final i = idx.floor() % loop.length;
      final target = loop[i].$2;
      v += (target - v) * .12;
      // advance along the loop by v * dt
      var remaining = v / 3.6 * .25;
      while (remaining > 0) {
        final a = loop[idx.floor() % loop.length].$1, b = loop[(idx.floor() + 1) % loop.length].$1;
        final seg = metersBetween(a, b);
        final frac = idx - idx.floor();
        final left = seg * (1 - frac);
        if (remaining < left) {
          idx += remaining / seg;
          remaining = 0;
        } else {
          remaining -= left;
          idx = idx.floor() + 1.0;
        }
      }
      final j = idx.floor() % loop.length;
      final a = loop[j].$1, b = loop[(j + 1) % loop.length].$1;
      final f = idx - idx.floor();
      final pos = LatLng(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f);
      lean = loop[j].$3 * math.pow(v / loop[j].$2, 2).clamp(0, 1.2) + (rnd.nextDouble() - .5);
      t += 250;
      _onSample(Sample(t, pos, 120 + rnd.nextDouble(), v, lean, 3));
    });
  }

  /// Returns (point, target speed km/h, lean deg) along a closed track-like curve.
  static List<(LatLng, double, double)> _buildLoop(LatLng start, double scale) {
    const n = 360;
    final raw = <Offset>[];
    for (var i = 0; i < n; i++) {
      final th = -math.pi / 2 + 2 * math.pi * i / n;
      final r = 1 + .28 * math.sin(2 * th) + .12 * math.cos(3 * th + .6) + .06 * math.sin(5 * th);
      raw.add(Offset(r * math.cos(th) * 1.5, r * math.sin(th)));
    }
    final s0 = raw.first;
    final mPerDegLat = 111320.0, mPerDegLon = 111320.0 * math.cos(start.latitude * math.pi / 180);
    final pts = [
      for (final p in raw)
        LatLng(start.latitude + (p.dy - s0.dy) * scale / mPerDegLat, start.longitude + (p.dx - s0.dx) * scale / mPerDegLon)
    ];
    final out = <(LatLng, double, double)>[];
    for (var i = 0; i < n; i++) {
      final a = pts[(i - 3 + n) % n], b = pts[i], c = pts[(i + 3) % n];
      final h1 = _bearing(a, b), h2 = _bearing(b, c);
      final dh = ((h2 - h1 + 540) % 360) - 180;
      final ds = metersBetween(a, b) + metersBetween(b, c);
      final kappa = (dh * math.pi / 180) / (ds == 0 ? 1 : ds); // 1/m, signed
      // speed limited by max lean of 55°
      final vMax = kappa.abs() < 1e-5 ? 260.0 : math.sqrt(9.81 * math.tan(55 * math.pi / 180) / kappa.abs()) * 3.6;
      final v = vMax.clamp(55.0, _topSpeedFor(scale)).toDouble();
      final leanDeg = math.atan(math.pow(v / 3.6, 2) * kappa / 9.81) * 180 / math.pi;
      out.add((b, v, leanDeg.clamp(-60, 60).toDouble()));
    }
    // smooth target speeds (braking / accelerating zones)
    for (var pass = 0; pass < 6; pass++) {
      for (var i = 0; i < n; i++) {
        final s = (out[(i - 1 + n) % n].$2 + out[i].$2 * 2 + out[(i + 1) % n].$2) / 4;
        out[i] = (out[i].$1, s, out[i].$3);
      }
    }
    return out;
  }

  static double _topSpeedFor(double scale) => scale > 1000 ? 140 : 240;

  static double _bearing(LatLng a, LatLng b) {
    final p1 = a.latitudeInRad, p2 = b.latitudeInRad, dl = b.longitudeInRad - a.longitudeInRad;
    final x = math.sin(dl) * math.cos(p2), y = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
    return (math.atan2(x, y) * 180 / math.pi) % 360;
  }

  // ---------------------------------------------------------- processing
  void _onSample(Sample s) {
    if (!running || paused) return;
    speed = s.speed;
    // auto pause: stopped for more than 5 s
    if (autoPause) {
      if (s.speed < 3) {
        _slowSince = _slowSince == 0 ? s.t : _slowSince;
        if (s.t - _slowSince > 5000) autoPaused = true;
      } else {
        _slowSince = 0;
        autoPaused = false;
      }
      if (autoPaused) {
        notifyListeners();
        return;
      }
    }
    if (track.isNotEmpty && s.speed >= 3) distance += metersBetween(track.last.pos, s.pos);
    maxSpeed = math.max(maxSpeed, s.speed);
    final l = s.lean ?? (simulate ? lean : 0);
    if (l < 0) maxLeanL = math.max(maxLeanL, -l);
    if (l > 0) maxLeanR = math.max(maxLeanR, l);
    track.add(s);
    _pending.add(s);
    if (hasCircuit) _checkLap(s);
    notifyListeners();
  }

  void _checkLap(Sample s) {
    final f = finish!;
    final radius = ((circuit!['gate_radius_m'] ?? 30) as num).toDouble();
    final d = metersBetween(s.pos, f);
    if (d <= radius) {
      _inGate = true;
      if (d < _gateBest) {
        _gateBest = d;
        _gateBestT = s.t;
      }
    } else if (_inGate) {
      _inGate = false;
      final cross = _gateBestT!;
      _gateBest = double.infinity;
      if (_lapStartT == null) {
        _lapStartT = cross;
      } else if (cross - _lapStartT! >= 20000) {
        final lap = cross - _lapStartT!;
        final prevBest = bestLap;
        lastLapDelta = prevBest == null ? null : lap - prevBest;
        lapTimes.add(lap);
        _lapStartT = cross;
      }
    }
  }

  Future<void> _flush() async {
    if (rideId == null || _pending.isEmpty) return;
    final batch = List<Sample>.from(_pending);
    _pending.clear();
    try {
      await Api.addPoints(rideId!, [for (final s in batch) s.toJson()]);
    } catch (e) {
      _pending.insertAll(0, batch); // retry next time
    }
  }

  void togglePause() {
    paused = !paused;
    if (!paused) {
      autoPaused = false;
      _slowSince = 0;
    }
    notifyListeners();
  }

  void _stopSources() {
    _gpsSub?.cancel();
    _accSub?.cancel();
    _ticker?.cancel();
    _uploader?.cancel();
    _sim?.cancel();
    running = false;
  }

  /// Uploads the rest and asks the API to analyze. Returns the finished ride.
  Future<Json?> stop() async {
    _stopSources();
    if (rideId == null) return null;
    await _flush();
    if (_pending.isNotEmpty) await _flush();
    return Api.finishRide(rideId!);
  }

  Future<void> discard() async {
    _stopSources();
    if (rideId != null) {
      try {
        await Api.deleteRide(rideId!);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _stopSources();
    super.dispose();
  }
}
