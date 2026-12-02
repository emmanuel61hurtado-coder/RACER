import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

/// Global app state: backend URL and rider profile.
class AppState extends ChangeNotifier {
  static final AppState I = AppState._();
  AppState._();

  String baseUrl = _defaultUrl();
  String? token;
  Json profile = {'name': 'Rider', 'units': 'metric', 'auto_pause': true, 'voice_feedback': false};

  /// Bumped whenever data changes so lists can reload.
  int revision = 0;

  bool get imperial => profile['units'] == 'imperial';

  /// Set at build time: `--dart-define=RACER_API_URL=https://mi-servidor` (apps) or
  /// `=same-origin` (web served together with the API, as in the Docker deployment).
  static const _buildUrl = String.fromEnvironment('RACER_API_URL');

  static String _defaultUrl() {
    if (_buildUrl == 'same-origin' && kIsWeb) return Uri.base.origin;
    if (_buildUrl.isNotEmpty && _buildUrl != 'same-origin') return _buildUrl;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8000';
    return 'http://localhost:8000';
  }

  bool get loggedIn => token != null;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString('baseUrl') ?? baseUrl;
    token = prefs.getString('token');
    if (token != null) {
      try {
        profile = await Api.getProfile();
      } on UnauthorizedException {
        await logout();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> setSession(Json session) async {
    token = session['token'] as String;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', token!);
    try {
      profile = await Api.getProfile();
    } catch (_) {}
    revision++;
    notifyListeners();
  }

  Future<void> logout() async {
    token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    notifyListeners();
  }

  Future<void> setBaseUrl(String url) async {
    baseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('baseUrl', baseUrl);
    notifyListeners();
  }

  void setProfile(Json p) {
    profile = p;
    notifyListeners();
  }

  void changed() {
    revision++;
    notifyListeners();
  }
}

class UnauthorizedException extends ApiException {
  UnauthorizedException(super.message);
}

class Api {
  static Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('${AppState.I.baseUrl}$path').replace(queryParameters: q);

  static Future<dynamic> _send(Future<http.Response> req, {Duration timeout = const Duration(seconds: 20)}) async {
    final http.Response r;
    try {
      r = await req.timeout(timeout);
    } catch (e) {
      throw ApiException('No se pudo conectar con el servidor (${AppState.I.baseUrl})');
    }
    if (r.statusCode >= 400) {
      String msg = 'Error ${r.statusCode}';
      try {
        final d = jsonDecode(utf8.decode(r.bodyBytes))['detail'];
        msg = d is String ? d : (d is List && d.isNotEmpty ? '${d.first['msg'] ?? d}' : d.toString());
      } catch (_) {}
      if (r.statusCode == 401 && AppState.I.loggedIn) {
        AppState.I.logout();
        throw UnauthorizedException(msg);
      }
      throw ApiException(msg);
    }
    if (r.statusCode == 204 || r.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  static Map<String, String> get _auth =>
      AppState.I.token == null ? {} : {'Authorization': 'Bearer ${AppState.I.token}'};
  static Map<String, String> get _h => {'Content-Type': 'application/json', ..._auth};
  static Future<dynamic> get(String p, [Map<String, String>? q]) => _send(http.get(_u(p, q), headers: _auth));
  static Future<dynamic> post(String p, [Object? body]) =>
      _send(http.post(_u(p), headers: _h, body: jsonEncode(body ?? {})));
  static Future<dynamic> put(String p, Object body) => _send(http.put(_u(p), headers: _h, body: jsonEncode(body)));
  static Future<dynamic> patch(String p, Object body) =>
      _send(http.patch(_u(p), headers: _h, body: jsonEncode(body)));
  static Future<dynamic> delete(String p) => _send(http.delete(_u(p), headers: _auth));

  static Future<dynamic> multipart(String p, Map<String, String> fields, Uint8List file, String filename) {
    final req = http.MultipartRequest('POST', _u(p))
      ..headers.addAll(_auth)
      ..fields.addAll(fields)
      ..files.add(http.MultipartFile.fromBytes('file', file, filename: filename));
    return _send(req.send().then(http.Response.fromStream), timeout: const Duration(seconds: 120));
  }

  // auth
  static Future<Json> login(String email, String password) async =>
      await post('/api/auth/login', {'email': email, 'password': password}) as Json;
  static Future<Json> register(String name, String email, String password) async =>
      await post('/api/auth/register', {'name': name, 'email': email, 'password': password}) as Json;
  static Future<Json> verifyEmail(String email, String code) async =>
      await post('/api/auth/verify', {'email': email, 'code': code}) as Json;
  static Future<Json> resendCode(String email) async => await post('/api/auth/resend', {'email': email}) as Json;
  static Future<Json> forgotPassword(String email) async => await post('/api/auth/forgot', {'email': email}) as Json;
  static Future<Json> resetPassword(String email, String code, String newPassword) async =>
      await post('/api/auth/reset', {'email': email, 'code': code, 'new_password': newPassword}) as Json;

  // profile
  static Future<Json> getProfile() async => await get('/api/profile') as Json;
  static Future<Json> putProfile(Json p) async => await put('/api/profile', p) as Json;

  // bikes
  static Future<List<Json>> bikes() async => (await get('/api/bikes') as List).cast<Json>();
  static Future<Json> bike(int id) async => await get('/api/bikes/$id') as Json;
  static Future<Json> saveBike(Json b, {int? id}) async =>
      (id == null ? await post('/api/bikes', b) : await put('/api/bikes/$id', b)) as Json;
  static Future<void> deleteBike(int id) => delete('/api/bikes/$id');
  static Future<void> reorderBikes(List<int> ids) => post('/api/bikes/reorder', {'ids': ids});

  // catalog
  static Future<List<Json>> catalogCircuits() async => (await get('/api/catalog/circuits') as List).cast<Json>();
  static Future<List<Json>> catalogBrands() async => (await get('/api/catalog/brands') as List).cast<Json>();
  static Future<List<Json>> catalogBikes({String brand = '', String q = '', String region = '', bool recent = false}) async =>
      (await get('/api/catalog/bikes', {
        'brand': brand,
        'q': q,
        'region': region,
        if (recent) 'recent': 'true',
        'limit': brand.isEmpty ? '600' : '6000',
      }) as List)
          .cast<Json>();
  static Future<Json> catalogBike(String id) async => await get('/api/catalog/bikes/$id') as Json;

  // circuits
  static Future<List<Json>> circuits() async => (await get('/api/circuits') as List).cast<Json>();
  static Future<Json> saveCircuit(Json c, {int? id}) async =>
      (id == null ? await post('/api/circuits', c) : await put('/api/circuits/$id', c)) as Json;
  static Future<void> deleteCircuit(int id) => delete('/api/circuits/$id');

  // rides
  static Future<List<Json>> rides({String? mode, int? bikeId, int? circuitId}) async {
    final q = <String, String>{
      if (mode != null) 'mode': mode,
      if (bikeId != null) 'bike_id': '$bikeId',
      if (circuitId != null) 'circuit_id': '$circuitId',
    };
    return (await get('/api/rides', q) as List).cast<Json>();
  }

  static Future<Json> ride(int id) async => await get('/api/rides/$id') as Json;
  static Future<Json> startRide(Json body) async => await post('/api/rides', body) as Json;
  static Future<void> addPoints(int id, List<Json> pts) => post('/api/rides/$id/points', {'points': pts});
  static Future<Json> finishRide(int id) async => await post('/api/rides/$id/finish') as Json;
  static Future<Json> updateRide(int id, Json body) async => await patch('/api/rides/$id', body) as Json;
  static Future<void> deleteRide(int id) => delete('/api/rides/$id');
  static Future<List<Json>> compare(List<int> ids) async =>
      (await get('/api/rides/compare', {'ids': ids.join(',')}) as List).cast<Json>();
  static Uri exportUrl(int id, String format) =>
      _u('/api/rides/$id/export', {'format': format, 'token': AppState.I.token ?? ''});

  // stats
  static Future<Json> stats() async => await get('/api/stats') as Json;

  // engine intelligence
  static Future<Json> enginePresets() async => await get('/api/engine/presets') as Json;
  static Future<List<Json>> engineProfiles() async => (await get('/api/engine/profiles') as List).cast<Json>();
  static Future<Json> engineProfile(int bikeId) async => await get('/api/engine/profiles/$bikeId') as Json;
  static Future<Json> saveEngineProfile(int bikeId, Json p) async =>
      await put('/api/engine/profiles/$bikeId', p) as Json;
  static Future<List<Json>> engineSessions({int? bikeId}) async =>
      (await get('/api/engine/sessions', {if (bikeId != null) 'bike_id': '$bikeId'}) as List).cast<Json>();
  static Future<Json> engineSession(int id) async => await get('/api/engine/sessions/$id') as Json;
  static Future<Json> createEngineSession(Map<String, String> fields, Uint8List wav) async =>
      await multipart('/api/engine/sessions', fields, wav, 'grabacion.wav') as Json;
  static Future<Json> patchEngineSession(int id, Json body) async =>
      await patch('/api/engine/sessions/$id', body) as Json;
  static Future<void> deleteEngineSession(int id) => delete('/api/engine/sessions/$id');
  static Future<void> deleteEngineAudio(int id) => delete('/api/engine/sessions/$id/audio');
  static Future<Json> compareEngineSessions(List<int> ids) async =>
      await get('/api/engine/sessions/compare', {'ids': ids.join(',')}) as Json;
  static Future<Json> engineReport(int id) async => await get('/api/engine/reports/$id') as Json;
  static Uri engineReportHtml(int id) =>
      _u('/api/engine/reports/$id', {'format': 'html', 'token': AppState.I.token ?? ''});
  static Uri engineAudioUrl(int id) => _u('/api/engine/sessions/$id/audio', {'token': AppState.I.token ?? ''});
  static Future<Json> analyzeVibration(List<Json> samples) async =>
      await post('/api/engine/vibration/analyze', {'samples': samples}) as Json;
  static Future<Json> validation() async => await get('/api/engine/validation') as Json;
  static Future<Json> runValidation() async => await post('/api/engine/validation/run') as Json;

  static Uri liveSocket(int? bikeId, int sampleRate) {
    final base = Uri.parse(AppState.I.baseUrl);
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/engine/ws/live',
      queryParameters: {
        'token': AppState.I.token ?? '',
        'sample_rate': '$sampleRate',
        if (bikeId != null) 'bike_id': '$bikeId',
      },
    );
  }
}
