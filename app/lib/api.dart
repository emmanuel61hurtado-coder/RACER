import 'dart:convert';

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
  Json profile = {'name': 'Rider', 'units': 'metric', 'auto_pause': true, 'voice_feedback': false};

  /// Bumped whenever data changes so lists can reload.
  int revision = 0;

  bool get imperial => profile['units'] == 'imperial';

  static String _defaultUrl() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8000';
    return 'http://localhost:8000';
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString('baseUrl') ?? baseUrl;
    try {
      profile = await Api.getProfile();
    } catch (_) {}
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

class Api {
  static Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('${AppState.I.baseUrl}$path').replace(queryParameters: q);

  static Future<dynamic> _send(Future<http.Response> req) async {
    final http.Response r;
    try {
      r = await req.timeout(const Duration(seconds: 20));
    } catch (e) {
      throw ApiException('No se pudo conectar con el servidor (${AppState.I.baseUrl})');
    }
    if (r.statusCode >= 400) {
      String msg = 'Error ${r.statusCode}';
      try {
        final d = jsonDecode(utf8.decode(r.bodyBytes))['detail'];
        msg = d is String ? d : d.toString();
      } catch (_) {}
      throw ApiException(msg);
    }
    if (r.statusCode == 204 || r.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  static const _h = {'Content-Type': 'application/json'};
  static Future<dynamic> get(String p, [Map<String, String>? q]) => _send(http.get(_u(p, q)));
  static Future<dynamic> post(String p, [Object? body]) =>
      _send(http.post(_u(p), headers: _h, body: jsonEncode(body ?? {})));
  static Future<dynamic> put(String p, Object body) => _send(http.put(_u(p), headers: _h, body: jsonEncode(body)));
  static Future<dynamic> patch(String p, Object body) =>
      _send(http.patch(_u(p), headers: _h, body: jsonEncode(body)));
  static Future<dynamic> delete(String p) => _send(http.delete(_u(p)));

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
  static Uri exportUrl(int id, String format) => _u('/api/rides/$id/export', {'format': format});

  // stats
  static Future<Json> stats() async => await get('/api/stats') as Json;
}
