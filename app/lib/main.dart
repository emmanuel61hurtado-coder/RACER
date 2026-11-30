import 'package:flutter/material.dart';

import 'api.dart';
import 'screens/garage.dart';
import 'screens/home.dart';
import 'screens/profile.dart';
import 'screens/rides.dart';
import 'screens/stats.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.I.load();
  runApp(const RacerApp());
}

class RacerApp extends StatelessWidget {
  const RacerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'RACER',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const Shell(),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onOpenTab: (i) => setState(() => _tab = i)),
      const RidesScreen(),
      const GarageScreen(),
      const StatsScreen(),
      const ProfileScreen(),
    ];
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: IndexedStack(index: _tab, children: pages),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.speed), label: 'Ride'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Recorridos'),
          NavigationDestination(icon: Icon(Icons.two_wheeler), label: 'Garaje'),
          NavigationDestination(icon: Icon(Icons.insights), label: 'Estadísticas'),
          NavigationDestination(icon: Icon(Icons.person), label: 'Perfil'),
        ],
      ),
    );
  }
}
