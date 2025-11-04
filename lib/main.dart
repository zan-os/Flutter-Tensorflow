import 'package:flutter/material.dart';
import 'package:test_flutter_app/screen/realtime_analyze_screen.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
      ),
      home: RealtimeAnalyzeScreen(),
    );
  }
}
