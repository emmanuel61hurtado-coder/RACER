import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';

enum _Mode { login, register, verify, forgot, reset }

const _notSent = 'El servidor aún no tiene configurado el correo, así que el código NO se envió: '
    'quedó guardado en la carpeta backend/data/outbox del servidor.';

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
  final code = TextEditingController();
  final server = TextEditingController(text: AppState.I.baseUrl);
  _Mode mode = _Mode.login;
  bool busy = false;
  bool showPass = false;
  bool showServer = false;
  String? error;
  String? info;

  void _go(_Mode m, {String? message}) => setState(() {
        mode = m;
        error = null;
        info = message;
        code.clear();
        if (m == _Mode.reset) password.clear();
      });

  /// [validate] is false for actions that do not use the form fields (resending a code).
  Future<void> _run(Future<void> Function() action, {bool validate = true}) async {
    if (validate && !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (server.text.trim() != AppState.I.baseUrl) await AppState.I.setBaseUrl(server.text);
      await action();
    } on ApiException catch (e) {
      if (e.message == 'email_not_verified') {
        _go(_Mode.verify, message: 'Tu correo aún no está verificado. Introduce el código que te enviamos o pide uno nuevo.');
      } else {
        setState(() => error = e.message);
      }
    } catch (e) {
      setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _submit() => _run(() async {
        final e = email.text.trim();
        switch (mode) {
          case _Mode.login:
            await AppState.I.setSession(await Api.login(e, password.text));
          case _Mode.register:
            final r = await Api.register(name.text.trim(), e, password.text);
            if (r['token'] != null) {
              await AppState.I.setSession(r);
            } else if (r['delivery'] == 'failed') {
              _go(_Mode.verify, message: 'Cuenta creada, pero no se pudo enviar el correo: ${r['detail']}. Pulsa "Reenviar código".');
            } else if (r['delivery'] == 'outbox') {
              _go(_Mode.verify, message: _notSent);
            } else {
              _go(_Mode.verify, message: 'Te enviamos un código de 6 dígitos a $e. Revisa también la carpeta de spam.');
            }
          case _Mode.verify:
            await AppState.I.setSession(await Api.verifyEmail(e, code.text.trim()));
          case _Mode.forgot:
            final r = await Api.forgotPassword(e);
            _go(_Mode.reset,
                message: r['delivery'] == 'outbox' ? _notSent : '${r['detail']}. Introduce el código y tu nueva contraseña.');
          case _Mode.reset:
            await AppState.I.setSession(await Api.resetPassword(e, code.text.trim(), password.text));
        }
      });

  Future<void> _resend() => _run(() async {
        final r = mode == _Mode.reset
            ? await Api.forgotPassword(email.text.trim())
            : await Api.resendCode(email.text.trim());
        setState(() => info = r['delivery'] == 'outbox' ? _notSent : 'Código reenviado a ${email.text.trim()}.');
      }, validate: false);

  String get _title => switch (mode) {
        _Mode.login => 'Iniciar sesión',
        _Mode.register => 'Crear cuenta',
        _Mode.verify => 'Verifica tu correo',
        _Mode.forgot => 'Recuperar contraseña',
        _Mode.reset => 'Nueva contraseña',
      };

  String get _button => switch (mode) {
        _Mode.login => 'ENTRAR',
        _Mode.register => 'CREAR CUENTA',
        _Mode.verify => 'VERIFICAR',
        _Mode.forgot => 'ENVIAR CÓDIGO',
        _Mode.reset => 'CAMBIAR CONTRASEÑA',
      };

  bool get _needsPassword => mode == _Mode.login || mode == _Mode.register || mode == _Mode.reset;
  bool get _needsCode => mode == _Mode.verify || mode == _Mode.reset;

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
                    RaceTitle(_title, size: 20),
                    const SizedBox(height: 16),
                    if (info != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: RC.green.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: RC.green.withValues(alpha: .6)),
                        ),
                        child: Text(info!, style: const TextStyle(fontSize: 13)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (mode == _Mode.register) ...[
                      TextFormField(
                        controller: name,
                        decoration: const InputDecoration(labelText: 'Nombre', prefixIcon: Icon(Icons.person)),
                        validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: email,
                      enabled: mode != _Mode.verify && mode != _Mode.reset,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Correo electrónico', prefixIcon: Icon(Icons.mail)),
                      validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'Correo no válido',
                    ),
                    if (_needsCode) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: code,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 10),
                        decoration: const InputDecoration(labelText: 'Código de 6 dígitos', counterText: ''),
                        validator: (v) => RegExp(r'^\d{6}$').hasMatch((v ?? '').trim()) ? null : 'Introduce los 6 dígitos',
                      ),
                    ],
                    if (_needsPassword) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: password,
                        obscureText: !showPass,
                        autofillHints: [mode == _Mode.login ? AutofillHints.password : AutofillHints.newPassword],
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: mode == _Mode.reset ? 'Contraseña nueva' : 'Contraseña',
                          prefixIcon: const Icon(Icons.lock),
                          suffixIcon: IconButton(
                            icon: Icon(showPass ? Icons.visibility_off : Icons.visibility),
                            onPressed: () => setState(() => showPass = !showPass),
                          ),
                        ),
                        validator: (v) => (v ?? '').length < 8 ? 'Mínimo 8 caracteres' : null,
                      ),
                    ],
                    if (mode == _Mode.login)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => _go(_Mode.forgot),
                          child: const Text('¿Olvidaste tu contraseña?', style: TextStyle(color: RC.muted)),
                        ),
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
                          : Text(_button),
                    ),
                    const SizedBox(height: 8),
                    if (_needsCode)
                      TextButton(onPressed: busy ? null : _resend, child: const Text('Reenviar código')),
                    if (mode == _Mode.login)
                      TextButton(onPressed: () => _go(_Mode.register), child: const Text('¿No tienes cuenta? Regístrate'))
                    else
                      TextButton(onPressed: () => _go(_Mode.login), child: const Text('Volver a iniciar sesión')),
                    TextButton.icon(
                      onPressed: () => setState(() => showServer = !showServer),
                      icon: const Icon(Icons.dns, size: 16, color: RC.muted),
                      label: const Text('Servidor', style: TextStyle(color: RC.muted)),
                    ),
                    if (showServer)
                      TextField(controller: server, decoration: const InputDecoration(labelText: 'URL del backend FastAPI')),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
