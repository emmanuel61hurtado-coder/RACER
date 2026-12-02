import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:racer/screens/catalog.dart';

void main() {
  testWidgets('a registry reference shows its factory code, years and source', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BikeSpecs({
            'code': 'RM33',
            'displacement': 689,
            'years': {'EU': [2020, 2025], 'US': [2021, null]},
            'specs': {'Potencia': '55 kW'},
            'source': 'RDW',
            'url': 'https://opendata.rdw.nl',
            'date': '2026-12-02',
          }),
        ),
      ),
    ));
    for (final s in ['RM33', '689 cc', '2020–2025', 'desde 2021', '55 kW', 'Fuente: RDW (registro de Países Bajos) · 2026-12-02']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });
}
