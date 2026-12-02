import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../widgets.dart';
import 'circuits.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final name = TextEditingController();
  final nickname = TextEditingController();
  final country = TextEditingController();
  final server = TextEditingController();
  String units = 'metric';
  bool autoPause = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _fill(AppState.I.profile);
    server.text = AppState.I.baseUrl;
    Api.getProfile().then((p) {
      AppState.I.setProfile(p);
      if (mounted) setState(() => _fill(p));
    }).catchError((_) {});
  }

  void _fill(Json p) {
    name.text = (p['name'] ?? '') as String;
    nickname.text = (p['nickname'] ?? '') as String;
    country.text = (p['country'] ?? '') as String;
    units = (p['units'] ?? 'metric') as String;
    autoPause = p['auto_pause'] == true;
  }

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      if (server.text.trim() != AppState.I.baseUrl) await AppState.I.setBaseUrl(server.text);
      final p = await Api.putProfile({
        'name': name.text.trim().isEmpty ? 'Rider' : name.text.trim(),
        'nickname': nickname.text.trim(),
        'country': country.text.trim(),
        'units': units,
        'auto_pause': autoPause,
        'voice_feedback': false,
      });
      AppState.I.setProfile(p);
      AppState.I.changed();
      if (mounted) toast(context, 'Perfil guardado');
    } catch (e) {
      if (mounted) toast(context, e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('PERFIL')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
          Center(
            child: CircleAvatar(
              radius: 42,
              backgroundColor: RC.red,
              child: Text(
                (name.text.isEmpty ? 'R' : name.text[0]).toUpperCase(),
                style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: Colors.white),
              ),
            ),
          ),
          const SectionHeader('Piloto'),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nombre'), onChanged: (_) => setState(() {})),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: nickname, decoration: const InputDecoration(labelText: 'Apodo'))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: country, decoration: const InputDecoration(labelText: 'País'))),
          ]),
          const SectionHeader('Ajustes de grabación'),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'metric', label: Text('km · km/h')),
              ButtonSegment(value: 'imperial', label: Text('mi · mph')),
            ],
            selected: {units},
            onSelectionChanged: (s) => setState(() => units = s.first),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeTrackColor: RC.red,
            title: const Text('Auto-pausa', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Pausa la grabación al detenerte más de 5 segundos', style: TextStyle(color: RC.muted)),
            value: autoPause,
            onChanged: (v) => setState(() => autoPause = v),
          ),
          const Text(
            'Inclinación: monta el teléfono en vertical sobre la moto. Se calibra al pulsar GO! con la moto recta; '
            'en marcha se calcula con el giroscopio y la velocidad. Si no hay sensores, se estima a partir del GPS.',
            style: TextStyle(color: RC.muted, fontSize: 12),
          ),
          const SectionHeader('Circuitos'),
          OutlinedButton.icon(
            icon: const Icon(Icons.flag),
            label: const Text('Gestionar circuitos y líneas de meta'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CircuitsScreen())),
          ),
          const SectionHeader('Servidor'),
          TextField(
            controller: server,
            decoration: const InputDecoration(labelText: 'URL del backend FastAPI', hintText: 'http://192.168.1.10:8000'),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: saving ? null : _save, child: const Text('GUARDAR')),
          const SizedBox(height: 12),
          if (AppState.I.profile['email'] != null)
            Center(child: Text('${AppState.I.profile['email']}', style: const TextStyle(color: RC.muted))),
          TextButton.icon(
            onPressed: () async {
              if (await confirmDialog(context, 'Cerrar sesión', '¿Quieres salir de tu cuenta?', ok: 'SALIR')) {
                await AppState.I.logout();
              }
            },
            icon: const Icon(Icons.logout, color: RC.red),
            label: const Text('Cerrar sesión', style: TextStyle(color: RC.red)),
          ),
        ]),
      );
}
