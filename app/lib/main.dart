import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_shell.dart';
import 'core/theme.dart';

void main() {
  runApp(const ProviderScope(child: DubNamattaraApp()));
}

class DubNamattaraApp extends StatelessWidget {
  const DubNamattaraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'dub-namattara',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: const AppShell(),
    );
  }
}
