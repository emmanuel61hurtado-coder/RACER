import 'api.dart';

num _n(dynamic v) => (v ?? 0) as num;

bool get _imp => AppState.I.imperial;

String speedUnit() => _imp ? 'mph' : 'km/h';
String distUnit() => _imp ? 'mi' : 'km';

double speedVal(dynamic kmh) => _n(kmh).toDouble() * (_imp ? 0.621371 : 1);

String fmtSpeed(dynamic kmh, {bool unit = true}) =>
    '${speedVal(kmh).toStringAsFixed(0)}${unit ? ' ${speedUnit()}' : ''}';

String fmtDist(dynamic meters, {bool unit = true, int digits = 1}) {
  final km = _n(meters).toDouble() / 1000 * (_imp ? 0.621371 : 1);
  return '${km.toStringAsFixed(digits)}${unit ? ' ${distUnit()}' : ''}';
}

String fmtDuration(dynamic seconds) {
  final s = _n(seconds).round();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

String fmtLap(dynamic ms) {
  if (ms == null) return '--:--.---';
  final v = _n(ms).round();
  final m = v ~/ 60000, s = (v % 60000) ~/ 1000, mm = v % 1000;
  return '$m:${s.toString().padLeft(2, '0')}.${mm.toString().padLeft(3, '0')}';
}

String fmtDelta(int ms) => '${ms >= 0 ? '+' : '-'}${(ms.abs() / 1000).toStringAsFixed(2)}';

String fmtLean(dynamic deg) => '${_n(deg).toDouble().toStringAsFixed(0)}°';

String fmtG(dynamic g) => g == null ? '—' : '${(g as num).toStringAsFixed(2)} g';

String fmtAlt(dynamic m) => m == null ? '—' : '${(m as num).toStringAsFixed(0)} m';

String fmtPressure(dynamic bar) => bar == null ? '—' : '${(bar as num).toStringAsFixed(2)} bar';

const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

DateTime? parseUtc(String? s) => s == null ? null : DateTime.tryParse('${s.replaceFirst(' ', 'T')}Z')?.toLocal();

String fmtDate(String? s) {
  final d = parseUtc(s);
  if (d == null) return '';
  return '${d.day} ${_months[d.month - 1]} ${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String fmtMonth(String ym) {
  final p = ym.split('-');
  return '${_months[int.parse(p[1]) - 1]} ${p[0].substring(2)}';
}

const modeLabels = {'road': 'Road', 'circuit': 'Circuit', 'track': 'Track'};
const modeLabelsEs = {'road': 'Carretera', 'circuit': 'Circuito', 'track': 'Track day'};

String bikeName(Json? b, {String prefix = ''}) {
  if (b == null) return 'Sin moto';
  final nick = (b['${prefix}nickname'] ?? '') as String;
  final name = '${b['${prefix}brand'] ?? ''} ${b['${prefix}model'] ?? ''}'.trim();
  if (name.isEmpty) return 'Sin moto';
  return nick.isNotEmpty ? '$nick · $name' : name;
}
