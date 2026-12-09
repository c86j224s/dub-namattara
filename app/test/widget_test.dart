import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dub_namattara_app/app_shell.dart';
import 'package:dub_namattara_app/core/model_catalog.dart';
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

  testWidgets('Project Hub modal shows per-project connected role counts and filters', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 9);
    final mockProjects = [
      Project(
        id: 'p-alpha',
        slug: 'alpha',
        name: 'Alpha Workspace',
        description: 'Primary app',
        rootPath: '/tmp/alpha',
        activeRoles: 2,
        activeSessions: 3,
        connectedRoleSlugs: const ['backend', 'frontend'],
        humanUnread: 1,
        createdAt: now,
        updatedAt: now,
      ),
      Project(
        id: 'p-beta',
        slug: 'beta',
        name: 'Beta Service',
        description: 'Background service',
        activeRoles: 1,
        activeSessions: 1,
        connectedRoleSlugs: const ['qa'],
        tmuxRunning: true,
        tmuxActiveWindows: 1,
        createdAt: now,
        updatedAt: now,
      ),
      Project(
        id: 'p-gamma',
        slug: 'gamma',
        name: 'Gamma Idle',
        description: 'Dormant project',
        createdAt: now,
        updatedAt: now,
      ),
    ];

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectsProvider.overrideWith((ref) async => mockProjects),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          tmuxStatusProvider.overrideWith((ref) async => null),
          dagProvider.overrideWith((ref) async => DAGData(nodes: [], edges: [], links: [])),
          blackboardProvider.overrideWith((ref) async => <BlackboardPost>[]),
          humanInboxProvider.overrideWith((ref) async => <Mention>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alpha Workspace (alpha)'), findsOneWidget);
    expect(find.text('+1 active'), findsOneWidget);

    await tester.tap(find.text('Alpha Workspace (alpha)'));
    await tester.pumpAndSettle();

    expect(find.text('Project Hub'), findsOneWidget);
    expect(find.text('2 roles connected · 3 sess'), findsOneWidget);
    expect(find.text('1 role connected'), findsOneWidget);
    expect(find.text('0 connected'), findsOneWidget);
    expect(find.text('@backend'), findsOneWidget);
    expect(find.text('@qa'), findsOneWidget);
    expect(find.text('Stop & Disconnect'), findsOneWidget);
    expect(find.text('Gamma Idle'), findsOneWidget);

    await tester.tap(find.text('Connected only (2)'));
    await tester.pumpAndSettle();

    expect(find.text('Gamma Idle'), findsNothing);
    expect(find.text('Alpha Workspace'), findsOneWidget);
    expect(find.text('Beta Service'), findsOneWidget);
  });

  test('Model catalog exposes curated presets and agent effort options', () {
    final claudeIds = modelPresetIdsForAgent('claude');
    expect(claudeIds, containsAll(['opus', 'sonnet', 'haiku', 'fable', 'claude-opus-5-5', 'claude-sonnet-5-5']));

    final codexIds = modelPresetIdsForAgent('codex');
    expect(
      codexIds,
      containsAll([
        'gpt-6.2-astra',
        'gpt-6-astra',
        'gpt-6.2-sol',
        'gpt-6.1-sol',
        'gpt-6-sol',
        'gpt-5.6-sol',
        'gpt-6.1-terra',
        'gpt-5.6-terra',
        'gpt-6-luna',
        'gpt-5.6-luna',
        'gpt-reserve',
        'codex-auto-review',
      ]),
    );

    final agyIds = modelPresetIdsForAgent('antigravity');
    expect(agyIds, containsAll(['gemini-4-neon-high', 'gemini-pro-orchestrator-neon', 'claude-opus-5-5-high']));

    final grokIds = modelPresetIdsForAgent('grok-build');
    expect(grokIds, containsAll(['grok-4.6', 'grok-4.5']));

    expect(effortOptionsForAgent('codex'), contains('ultra'));
    expect(effortOptionsForAgent('claude'), isNot(contains('ultra')));
  });
}
