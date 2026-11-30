import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  final server = TextEditingController(text: AppState.I.baseUrl);
  bool register = false;
  bool busy = false;
  bool showPass = false;
  bool showServer = false;
  String? error;

  Future<void> _submit() async {
    if (!form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (server.text.trim() != AppState.I.baseUrl) await AppState.I.setBaseUrl(server.text);
      final s = register
          ? await Api.register(name.text.trim(), email.text.trim(), password.text)
          : await Api.login(email.text.trim(), password.text);
      await AppState.I.setSession(s);
    } catch (e) {
      setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: form,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(color: RC.red, borderRadius: BorderRadius.circular(6)),
                        child: const Text('R',
                            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
                      ),
                      const SizedBox(width: 10),
                      const RaceTitle('RACER', size: 34),
                    ]),
                    const SizedBox(height: 8),
                    const Center(child: Text('Telemetría para tu moto', style: TextStyle(color: RC.muted))),
                    const SizedBox(height: 32),
                    RaceTitle(register ? 'Crear cuenta' : 'Iniciar sesión', size: 20),
                    const SizedBox(height: 16),
                    if (register) ...[
                      TextFormField(
                        controller: name,
                        decoration: const InputDecoration(labelText: 'Nombre', prefixIcon: Icon(Icons.person)),
                        validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Correo electrónico', prefixIcon: Icon(Icons.mail)),
                      validator: (v) => (v ?? '').contains('@') ? null : 'Correo no válido',
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: password,
                      obscureText: !showPass,
                      autofillHints: [register ? AutofillHints.newPassword : AutofillHints.password],
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Contraseña',
                        prefixIcon: const Icon(Icons.lock),
                        suffixIcon: IconButton(
                          icon: Icon(showPass ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => showPass = !showPass),
                        ),
                      ),
                      validator: (v) => (v ?? '').length < 8 ? 'Mínimo 8 caracteres' : null,
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: RC.red.withValues(alpha: .15),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: RC.red),
                        ),
                        child: Text(error!),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: busy ? null : _submit,
                      child: busy
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(register ? 'CREAR CUENTA' : 'ENTRAR'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => setState(() {
                        register = !register;
                        error = null;
                      }),
                      child: Text(register ? '¿Ya tienes cuenta? Inicia sesión' : '¿No tienes cuenta? Regístrate'),
                    ),
                    TextButton.icon(
                      onPressed: () => setState(() => showServer = !showServer),
                      icon: const Icon(Icons.dns, size: 16, color: RC.muted),
                      label: const Text('Servidor', style: TextStyle(color: RC.muted)),
                    ),
                    if (showServer)
                      TextField(
                        controller: server,
                        decoration: const InputDecoration(labelText: 'URL del backend FastAPI'),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
