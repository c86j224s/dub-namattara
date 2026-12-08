import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dub_namattara_app/app_shell.dart';
import 'package:dub_namattara_app/core/models.dart';
import 'package:dub_namattara_app/core/providers.dart';
import 'package:dub_namattara_app/core/theme.dart';

void main() {
  testWidgets('AppShell renders 5 navigation views with empty project state', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectsProvider.overrideWith((ref) async => <Project>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('dub-namattara'), findsOneWidget);
    expect(find.text('Roles'), findsOneWidget);
    expect(find.text('Blackboard'), findsOneWidget);
    expect(find.text('DAG'), findsOneWidget);
    expect(find.text('Knowledge'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('No projects yet.'), findsOneWidget);
  });
}
