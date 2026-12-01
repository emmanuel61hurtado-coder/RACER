import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:racer/screens/login.dart';
import 'package:racer/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Reenviar código works with the code (and new password) fields empty', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add(req.url.path);
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({'detail': 'email_not_verified'}), 403);
      }
      return http.Response(jsonEncode({'ok': true, 'detail': 'ok', 'delivery': 'smtp'}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: const LoginScreen()));
      Finder field(String label) => find.widgetWithText(TextFormField, label);

      // an unverified account lands on the verification step
      await tester.enterText(field('Correo electrónico'), 'piloto@racer.test');
      await tester.enterText(field('Contraseña'), 'secreto123');
      await tester.tap(find.text('ENTRAR'));
      await tester.pumpAndSettle();
      expect(find.text('VERIFICA TU CORREO'), findsOneWidget);

      await tester.tap(find.text('Reenviar código'));
      await tester.pumpAndSettle();
      expect(calls.last, '/api/auth/resend');
      expect(find.text('Código reenviado a piloto@racer.test.'), findsOneWidget);

      // same button in the password recovery step
      await tester.tap(find.text('Volver a iniciar sesión'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('¿Olvidaste tu contraseña?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ENVIAR CÓDIGO'));
      await tester.pumpAndSettle();
      calls.clear();
      await tester.tap(find.text('Reenviar código'));
      await tester.pumpAndSettle();
      expect(calls, ['/api/auth/forgot']);
    }, () => client);
  });
}
