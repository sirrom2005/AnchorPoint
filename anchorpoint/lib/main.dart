import 'package:flutter/material.dart';

import 'MeshRadarDashboardScreen.dart';

void main() {
  runApp(const AnchorPointApp());
}

class AnchorPointApp extends StatelessWidget {
  const AnchorPointApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AnchorPoint Mesh Network',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0E14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFF3344),
          secondary: Color(0xFF00E676),
          surface: Color(0xFF121820),
        ),
      ),
      home: const MeshRadarDashboardScreen(),
    );
  }
}