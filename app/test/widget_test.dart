import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dub_namattara_app/app_shell.dart';
import 'package:dub_namattara_app/core/api_client.dart';
import 'package:dub_namattara_app/core/model_catalog.dart';
import 'package:dub_namattara_app/core/models.dart';
import 'package:dub_namattara_app/core/providers.dart';
import 'package:dub_namattara_app/core/theme.dart';
import 'package:dub_namattara_app/features/dag/dag_view.dart';
import 'package:dub_namattara_app/features/knowledge/knowledge_view.dart';
import 'package:dub_namattara_app/features/roles/roles_view.dart';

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
        'gpt-6.3-astra',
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

  testWidgets('DAG view supports horizontal scrolling for wide goal lanes', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 9);
    final goal = DAGNode(
      id: 'g-1',
      projectId: 'p-1',
      kind: 'goal',
      title: 'Long Goal Chain',
      description: '',
      status: 'todo',
      priority: 1,
      ownerRoleId: 'r-1',
      ownerRoleSlug: 'chief',
      claimedBySessionId: '',
      revision: 1,
      updatedAt: now,
    );
    final tasks = [
      for (var i = 1; i <= 6; i++)
        DAGNode(
          id: 't-$i',
          projectId: 'p-1',
          kind: 'task',
          title: 'Step $i',
          description: '',
          status: i == 1 ? 'done' : 'todo',
          priority: 1,
          ownerRoleId: 'r-2',
          ownerRoleSlug: 'backend',
          claimedBySessionId: '',
          revision: 1,
          updatedAt: now,
        ),
    ];
    final edges = [
      for (var i = 1; i <= 6; i++)
        DAGEdge(id: 'e-p-$i', fromNodeId: 'g-1', toNodeId: 't-$i', relation: 'parent_of'),
      for (var i = 2; i <= 6; i++)
        DAGEdge(id: 'e-d-$i', fromNodeId: 't-$i', toNodeId: 't-${i - 1}', relation: 'depends_on'),
    ];

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          dagProvider.overrideWith(
            (ref) async => DAGData(nodes: [goal, ...tasks], edges: edges, links: const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: DagView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollerFinder = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    expect(scrollerFinder, findsOneWidget);

    final scroller = tester.widget<SingleChildScrollView>(scrollerFinder);
    final ctrl = scroller.controller!;
    expect(ctrl.position.maxScrollExtent, greaterThan(400));
    expect(ctrl.offset, equals(0));

    final rightBtn = find.byIcon(Icons.chevron_right);
    expect(rightBtn, findsOneWidget);

    await tester.tap(rightBtn);
    await tester.pumpAndSettle();

    expect(ctrl.offset, greaterThan(0));
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
  });

  testWidgets('DAG Kanban hides tasks from completed goals when Hide Done Goals is active', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 9);
    final nodes = [
      DAGNode(
        id: 'g-active',
        projectId: 'p-1',
        kind: 'goal',
        title: 'Active Goal',
        description: '',
        status: 'ready',
        priority: 1,
        ownerRoleId: 'r-1',
        ownerRoleSlug: 'chief',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 'g-done',
        projectId: 'p-1',
        kind: 'goal',
        title: 'Done Goal',
        description: '',
        status: 'done',
        priority: 1,
        ownerRoleId: 'r-1',
        ownerRoleSlug: 'chief',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-active',
        projectId: 'p-1',
        kind: 'task',
        title: 'Active Task',
        description: '',
        status: 'ready',
        priority: 1,
        ownerRoleId: 'r-2',
        ownerRoleSlug: 'backend',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-done-goal',
        projectId: 'p-1',
        kind: 'task',
        title: 'Completed Goal Task',
        description: '',
        status: 'done',
        priority: 1,
        ownerRoleId: 'r-2',
        ownerRoleSlug: 'backend',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
    ];
    final edges = [
      DAGEdge(id: 'e-1', fromNodeId: 'g-active', toNodeId: 't-active', relation: 'parent_of'),
      DAGEdge(id: 'e-2', fromNodeId: 'g-done', toNodeId: 't-done-goal', relation: 'parent_of'),
    ];

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          dagProvider.overrideWith(
            (ref) async => DAGData(nodes: nodes, edges: edges, links: const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: DagView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Kanban'));
    await tester.pumpAndSettle();

    expect(find.text('Hide Done Goals (1)'), findsOneWidget);
    expect(find.text('Active Task'), findsOneWidget);
    expect(find.text('Completed Goal Task'), findsNothing);

    await tester.tap(find.text('Hide Done Goals (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Completed Goal Task'), findsOneWidget);
  });

  testWidgets('DAG Graph shows edge relation legend and renders depends_on, spawned_from, and handoff cleanly', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 9);
    final nodes = [
      DAGNode(
        id: 'g-1',
        projectId: 'p-1',
        kind: 'goal',
        title: 'Handoff Pipeline',
        description: '',
        status: 'in_progress',
        priority: 1,
        ownerRoleId: 'r-1',
        ownerRoleSlug: 'chief',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-req',
        projectId: 'p-1',
        kind: 'task',
        title: 'Requirements',
        description: '',
        status: 'done',
        priority: 1,
        ownerRoleId: 'r-1',
        ownerRoleSlug: 'chief',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-design',
        projectId: 'p-1',
        kind: 'task',
        title: 'Design Spec',
        description: '',
        status: 'done',
        priority: 1,
        ownerRoleId: 'r-2',
        ownerRoleSlug: 'architect',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-core',
        projectId: 'p-1',
        kind: 'task',
        title: 'Core Impl',
        description: '',
        status: 'in_progress',
        priority: 1,
        ownerRoleId: 'r-3',
        ownerRoleSlug: 'backend',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
      DAGNode(
        id: 't-qa',
        projectId: 'p-1',
        kind: 'task',
        title: 'QA Verification',
        description: '',
        status: 'ready',
        priority: 1,
        ownerRoleId: 'r-4',
        ownerRoleSlug: 'qa',
        claimedBySessionId: '',
        revision: 1,
        updatedAt: now,
      ),
    ];
    final edges = [
      DAGEdge(id: 'e-p1', fromNodeId: 'g-1', toNodeId: 't-req', relation: 'parent_of'),
      DAGEdge(id: 'e-p2', fromNodeId: 'g-1', toNodeId: 't-design', relation: 'parent_of'),
      DAGEdge(id: 'e-p3', fromNodeId: 'g-1', toNodeId: 't-core', relation: 'parent_of'),
      DAGEdge(id: 'e-p4', fromNodeId: 'g-1', toNodeId: 't-qa', relation: 'parent_of'),
      DAGEdge(id: 'e-spawn', fromNodeId: 't-design', toNodeId: 't-req', relation: 'spawned_from'),
      DAGEdge(id: 'e-dep', fromNodeId: 't-core', toNodeId: 't-design', relation: 'depends_on'),
      DAGEdge(id: 'e-hand', fromNodeId: 't-qa', toNodeId: 't-core', relation: 'handoff'),
    ];

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          dagProvider.overrideWith(
            (ref) async => DAGData(nodes: nodes, edges: edges, links: const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: DagView()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('waits'), findsOneWidget);
    expect(find.text('derived'), findsOneWidget);
    expect(find.text('handoff'), findsOneWidget);
    expect(find.text('Requirements'), findsOneWidget);
    expect(find.text('Design Spec'), findsOneWidget);
    expect(find.text('Core Impl'), findsOneWidget);
    expect(find.text('QA Verification'), findsOneWidget);
  });

  testWidgets('DAG Graph dims non-adjacent nodes when hovering a task node', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 11);
    final goal = DAGNode(
      id: 'g-hover',
      projectId: 'p-1',
      kind: 'goal',
      title: 'Hover Test Goal',
      description: '',
      status: 'ready',
      priority: 1,
      ownerRoleId: 'r-1',
      ownerRoleSlug: 'chief',
      claimedBySessionId: '',
      revision: 1,
      updatedAt: now,
    );
    final tasks = [
      for (var i = 1; i <= 4; i++)
        DAGNode(
          id: 'th-$i',
          projectId: 'p-1',
          kind: 'task',
          title: 'Hover Task $i',
          description: '',
          status: i == 1 ? 'done' : 'ready',
          priority: 1,
          ownerRoleId: 'r-2',
          ownerRoleSlug: 'backend',
          claimedBySessionId: '',
          revision: 1,
          updatedAt: now,
        ),
    ];
    final edges = [
      for (var i = 1; i <= 4; i++)
        DAGEdge(id: 'ep-$i', fromNodeId: 'g-hover', toNodeId: 'th-$i', relation: 'parent_of'),
      DAGEdge(id: 'eh-2', fromNodeId: 'th-2', toNodeId: 'th-1', relation: 'depends_on'),
      DAGEdge(id: 'eh-3', fromNodeId: 'th-3', toNodeId: 'th-2', relation: 'handoff'),
      DAGEdge(id: 'eh-4', fromNodeId: 'th-4', toNodeId: 'th-3', relation: 'depends_on'),
    ];

    await tester.binding.setSurfaceSize(const Size(1440, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          dagProvider.overrideWith(
            (ref) async => DAGData(nodes: [goal, ...tasks], edges: edges, links: const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: DagView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double opacityFor(String title) {
      final ancestor = find.ancestor(
        of: find.text(title),
        matching: find.byType(AnimatedOpacity),
      );
      return tester.widget<AnimatedOpacity>(ancestor.first).opacity;
    }

    expect(opacityFor('Hover Task 1'), 1.0);
    expect(opacityFor('Hover Task 2'), 1.0);
    expect(opacityFor('Hover Task 3'), 1.0);
    expect(opacityFor('Hover Task 4'), 1.0);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('Hover Task 2')));
    await tester.pumpAndSettle();

    expect(opacityFor('Hover Task 1'), 1.0);
    expect(opacityFor('Hover Task 2'), 1.0);
    expect(opacityFor('Hover Task 3'), 1.0);
    expect(opacityFor('Hover Task 4'), closeTo(0.22, 0.001));

    await gesture.moveTo(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(opacityFor('Hover Task 4'), 1.0);
  });

  testWidgets('DAG Graph pans horizontally 1:1 by dragging on empty canvas space', (WidgetTester tester) async {
    final now = DateTime(2026, 12, 11);
    final goal = DAGNode(
      id: 'g-pan',
      projectId: 'p-1',
      kind: 'goal',
      title: 'Pan Goal',
      description: '',
      status: 'ready',
      priority: 1,
      ownerRoleId: 'r-1',
      ownerRoleSlug: 'chief',
      claimedBySessionId: '',
      revision: 1,
      updatedAt: now,
    );
    final tasks = [
      for (var i = 1; i <= 6; i++)
        DAGNode(
          id: 'tp-$i',
          projectId: 'p-1',
          kind: 'task',
          title: 'Pan Step $i',
          description: '',
          status: i == 1 ? 'done' : 'ready',
          priority: 1,
          ownerRoleId: 'r-2',
          ownerRoleSlug: 'backend',
          claimedBySessionId: '',
          revision: 1,
          updatedAt: now,
        ),
    ];
    final edges = [
      for (var i = 1; i <= 6; i++)
        DAGEdge(id: 'epp-$i', fromNodeId: 'g-pan', toNodeId: 'tp-$i', relation: 'parent_of'),
      for (var i = 2; i <= 6; i++)
        DAGEdge(id: 'epd-$i', fromNodeId: 'tp-$i', toNodeId: 'tp-${i - 1}', relation: 'depends_on'),
    ];

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          dagProvider.overrideWith(
            (ref) async => DAGData(nodes: [goal, ...tasks], edges: edges, links: const []),
          ),
          workLogsProvider((projectId: 'p-1', nodeId: 'tp-2')).overrideWith((ref) async => <WorkLog>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: DagView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollerFinder = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    final ctrl = tester.widget<SingleChildScrollView>(scrollerFinder).controller!;
    expect(ctrl.offset, equals(0.0));
    expect(ctrl.position.maxScrollExtent, greaterThan(400.0));

    // Empty top margin inside SingleChildScrollView (outside all task cards)
    final emptySpot = tester.getTopLeft(scrollerFinder) + const Offset(80, 12);
    final panGesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    addTearDown(panGesture.removePointer);
    await panGesture.down(emptySpot);
    await tester.pump();
    await panGesture.moveBy(const Offset(-240, 0));
    await tester.pump();

    expect(ctrl.offset, closeTo(240.0, 1.0));

    await panGesture.moveBy(const Offset(100, 0));
    await tester.pump();

    expect(ctrl.offset, closeTo(140.0, 1.0));

    await panGesture.up();
    await tester.pumpAndSettle();

    // Tapping a card still opens the detail drawer cleanly
    await tester.tap(find.text('Pan Step 2'));
    await tester.pump();
    expect(find.text('Edges'), findsOneWidget);
  });

  testWidgets('Knowledge Graph lays out connected and isolated nodes without overlap and supports hover focus and drag reset',
      (WidgetTester tester) async {
    final now = DateTime(2026, 12, 16);
    KnowledgeNode makeNode(String id, String title, {String scope = 'project', String kind = 'spec'}) => KnowledgeNode(
          id: id,
          projectId: 'p-1',
          scope: scope,
          ownerRoleId: 'r-1',
          ownerRoleSlug: 'architect',
          kind: kind,
          title: title,
          content: 'Details for $title',
          tags: const ['arch'],
          status: 'active',
          revision: 1,
          supersedesId: '',
          updatedAt: now,
        );

    final nodes = [
      makeNode('k-1', 'Auth Contract'),
      makeNode('k-2', 'Token Store', kind: 'decision'),
      makeNode('k-3', 'Session Cache', kind: 'fact'),
      makeNode('k-4', 'Redis Adapter', scope: 'role', kind: 'memory'),
      makeNode('k-5', 'Legacy Cookie Note', kind: 'fact'),
      makeNode('k-6', 'Rate Limit Guard', kind: 'convention'),
      makeNode('k-iso-1', 'Standalone Build Note', scope: 'role', kind: 'memory'),
      makeNode('k-iso-2', 'Standalone QA Checklist', kind: 'convention'),
    ];
    final edges = [
      KnowledgeEdge(id: 'ke-1', fromId: 'k-1', toId: 'k-2', relation: 'depends_on', note: ''),
      KnowledgeEdge(id: 'ke-2', fromId: 'k-2', toId: 'k-3', relation: 'relates_to', note: ''),
      KnowledgeEdge(id: 'ke-3', fromId: 'k-2', toId: 'k-4', relation: 'implements', note: ''),
      KnowledgeEdge(id: 'ke-4', fromId: 'k-5', toId: 'k-1', relation: 'supersedes', note: ''),
      KnowledgeEdge(id: 'ke-5', fromId: 'k-3', toId: 'k-6', relation: 'contradicts', note: ''),
    ];

    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          rolesProvider.overrideWith((ref) async => <Role>[]),
          knowledgeProvider.overrideWith(
            (ref) async => KnowledgeGraphData(nodes: nodes, edges: edges, dagLinks: const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: KnowledgeView()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // All nodes render as compact clickable circles, centered in the large viewport, without overlaps
    final viewportCenter = tester.getCenter(find.byType(DotGridBackground));
    final rects = <Rect>[];
    for (final n in nodes) {
      expect(find.text(n.title), findsOneWidget);
      final rect = tester.getRect(find.byKey(ValueKey('kg-node-${n.id}')));
      expect(rect.width, inInclusiveRange(32.0, 60.0));
      expect(rect.height, inInclusiveRange(32.0, 60.0));
      rects.add(rect);
    }
    final avgX = rects.map((r) => r.center.dx).reduce((a, b) => a + b) / rects.length;
    final avgY = rects.map((r) => r.center.dy).reduce((a, b) => a + b) / rects.length;
    expect((avgX - viewportCenter.dx).abs(), lessThan(260.0));
    expect((avgY - viewportCenter.dy).abs(), lessThan(220.0));

    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(
          rects[i].overlaps(rects[j]),
          isFalse,
          reason: 'Node ${nodes[i].id} ${rects[i]} overlapped ${nodes[j].id} ${rects[j]}',
        );
      }
    }

    // Mouse-wheel scroll zooms smoothly in and out around pointer position
    final dBeforeZoom = (tester.getCenter(find.byKey(const ValueKey('kg-node-k-1'))) -
            tester.getCenter(find.byKey(const ValueKey('kg-node-k-iso-1'))))
        .distance;
    final wheelPointer = TestPointer(99, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheelPointer.hover(viewportCenter));
    await tester.sendEventToBinding(wheelPointer.scroll(const Offset(0, -180)));
    await tester.pump();

    final dAfterZoomIn = (tester.getCenter(find.byKey(const ValueKey('kg-node-k-1'))) -
            tester.getCenter(find.byKey(const ValueKey('kg-node-k-iso-1'))))
        .distance;
    expect(dAfterZoomIn, greaterThan(dBeforeZoom * 1.15));

    await tester.sendEventToBinding(wheelPointer.scroll(const Offset(0, 180)));
    await tester.pump();
    final dAfterZoomOut = (tester.getCenter(find.byKey(const ValueKey('kg-node-k-1'))) -
            tester.getCenter(find.byKey(const ValueKey('kg-node-k-iso-1'))))
        .distance;
    expect(dAfterZoomOut, lessThan(dAfterZoomIn * 0.9));
    await tester.sendEventToBinding(wheelPointer.removePointer());

    await tester.tap(find.text('Fit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // Gentle independent ambient floating shifts each node organically without overlaps (over 1.5s)
    final k1BeforeFloat = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    final k3BeforeFloat = tester.getCenter(find.byKey(const ValueKey('kg-node-k-3')));
    await tester.pump(const Duration(milliseconds: 1500));
    final k1AfterFloat = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    final k3AfterFloat = tester.getCenter(find.byKey(const ValueKey('kg-node-k-3')));
    final delta1 = k1AfterFloat - k1BeforeFloat;
    final delta3 = k3AfterFloat - k3BeforeFloat;
    expect(delta1.distance, greaterThan(3.0));
    expect(delta1.distance, lessThan(28.0));
    expect(delta3.distance, greaterThan(3.0));
    expect(delta3.distance, lessThan(28.0));
    expect((delta1 - delta3).distance, greaterThan(2.0));
    for (var i = 0; i < nodes.length; i++) {
      final r1 = tester.getRect(find.byKey(ValueKey('kg-node-${nodes[i].id}')));
      for (var j = i + 1; j < nodes.length; j++) {
        final r2 = tester.getRect(find.byKey(ValueKey('kg-node-${nodes[j].id}')));
        expect(r1.overlaps(r2), isFalse);
      }
    }

    // Even when zoomed out, ambient floating remains clearly visible without overlaps
    await tester.tap(find.byIcon(Icons.remove));
    await tester.tap(find.byIcon(Icons.remove));
    await tester.pump();
    final k1ZoomedOutBefore = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    await tester.pump(const Duration(milliseconds: 1500));
    final k1ZoomedOutAfter = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    expect((k1ZoomedOutAfter - k1ZoomedOutBefore).distance, greaterThan(1.5));
    for (var i = 0; i < nodes.length; i++) {
      final r1 = tester.getRect(find.byKey(ValueKey('kg-node-${nodes[i].id}')));
      for (var j = i + 1; j < nodes.length; j++) {
        final r2 = tester.getRect(find.byKey(ValueKey('kg-node-${nodes[j].id}')));
        expect(r1.overlaps(r2), isFalse);
      }
    }
    await tester.tap(find.text('Fit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    double opacityFor(String id) {
      final ancestor = find.ancestor(
        of: find.byKey(ValueKey('kg-node-$id')),
        matching: find.byType(AnimatedOpacity),
      );
      return tester.widget<AnimatedOpacity>(ancestor.first).opacity;
    }

    // Hovering k-2 keeps its 1-hop neighbors (k-1, k-3, k-4) bright and dims isolated k-iso-1
    final hoverGesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(hoverGesture.removePointer);
    await hoverGesture.addPointer(location: Offset.zero);
    await tester.pump();
    await hoverGesture.moveTo(tester.getCenter(find.byKey(ValueKey('kg-node-k-2'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(opacityFor('k-2'), 1.0);
    expect(opacityFor('k-1'), 1.0);
    expect(opacityFor('k-3'), 1.0);
    expect(opacityFor('k-4'), 1.0);
    expect(opacityFor('k-iso-1'), closeTo(0.22, 0.001));

    await hoverGesture.moveTo(const Offset(4, 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(opacityFor('k-iso-1'), 1.0);

    // Dragging k-1 repositions it and reveals Reset Layout, which restores the auto layout
    final beforeDrag = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    await tester.drag(find.byKey(const ValueKey('kg-node-k-1')), const Offset(90, 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    final afterDrag = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    expect(afterDrag.dx - beforeDrag.dx, greaterThan(40.0));
    expect(find.text('Reset Layout'), findsOneWidget);

    await tester.tap(find.text('Reset Layout'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    final afterReset = tester.getCenter(find.byKey(const ValueKey('kg-node-k-1')));
    expect((afterReset - beforeDrag).distance, lessThan(20.0));
    expect(find.text('Reset Layout'), findsNothing);
  });

  testWidgets('Mobile layout (390x844) renders all 5 views and Project Hub without overflow',
      (WidgetTester tester) async {
    final now = DateTime(2026, 12, 18, 10, 0);
    final mockProjects = [
      Project(
        id: 'p-1',
        slug: 'mobile-alpha',
        name: 'Mobile Alpha Workspace',
        description: 'Responsive Tailnet console test',
        rootPath: '/Users/dev/mobile-alpha',
        autopilot: true,
        activeRoles: 1,
        activeSessions: 1,
        connectedRoleSlugs: const ['backend'],
        humanUnread: 1,
        tmuxRunning: true,
        tmuxActiveWindows: 1,
        createdAt: now,
        updatedAt: now,
      ),
    ];
    final mockRoles = [
      Role(
        id: 'r-human',
        projectId: 'p-1',
        slug: 'human',
        name: 'Human Operator',
        description: 'Product owner',
        scope: RoleScope(),
        isHuman: true,
      ),
      Role(
        id: 'r-be',
        projectId: 'p-1',
        slug: 'backend',
        name: 'Backend Engineer',
        description: 'Go API and SQLite engine',
        scope: RoleScope(paths: const ['server/'], modules: const ['api'], tags: const ['go']),
        launcher: const RoleLauncher(agent: 'codex', model: 'gpt-6.3-astra', effort: 'high'),
        isHuman: false,
        sessions: [
          AgentSession(
            id: 's-1',
            projectId: 'p-1',
            roleId: 'r-be',
            roleSlug: 'backend',
            clientType: 'codex',
            clientLabel: 'tmux-backend',
            model: 'gpt-6.3-astra',
            reasoningEffort: 'high',
            status: 'active',
            attachedAt: now,
            lastSeenAt: now,
          ),
        ],
      ),
    ];
    final mockPosts = [
      BlackboardPost(
        id: 'bp-1',
        authorRoleSlug: 'chief',
        parentPostId: '',
        title: 'Tailnet Mobile Check',
        content: 'Verify narrow viewport responsiveness across all panes.',
        pinned: true,
        tags: const ['ui'],
        createdAt: now,
      ),
    ];
    final mockMentions = [
      Mention(
        id: 'm-1',
        targetRoleSlug: 'human',
        fromRoleSlug: 'backend',
        sourceType: 'direct',
        sourceId: '',
        message: 'Ready for mobile review.',
        status: 'unread',
        createdAt: now,
      ),
    ];
    final mockDag = DAGData(
      nodes: [
        DAGNode(
          id: 'g-1',
          projectId: 'p-1',
          kind: 'goal',
          title: 'Mobile UI Support',
          description: 'Make console usable on phones over Tailnet',
          status: 'in_progress',
          priority: 10,
          ownerRoleId: 'r-be',
          ownerRoleSlug: 'backend',
          claimedBySessionId: '',
          revision: 1,
          updatedAt: now,
        ),
        DAGNode(
          id: 't-1',
          projectId: 'p-1',
          kind: 'task',
          title: 'Responsive Shell Nav',
          description: 'Switch to bottom navigation bar below 760px',
          status: 'in_progress',
          priority: 8,
          ownerRoleId: 'r-be',
          ownerRoleSlug: 'backend',
          claimedBySessionId: '',
          revision: 2,
          updatedAt: now,
        ),
      ],
      edges: [DAGEdge(id: 'de-1', fromNodeId: 't-1', toNodeId: 'g-1', relation: 'spawned_from')],
      links: const [],
    );
    final mockKnowledge = KnowledgeGraphData(
      nodes: [
        KnowledgeNode(
          id: 'k-1',
          projectId: 'p-1',
          scope: 'project',
          ownerRoleId: '',
          ownerRoleSlug: '',
          kind: 'decision',
          title: 'Mobile Breakpoint 760',
          content: 'Switch navigation rail to bottom bar under 760px.',
          tags: const ['ui'],
          status: 'active',
          revision: 1,
          supersedesId: '',
          updatedAt: now,
        ),
        KnowledgeNode(
          id: 'k-2',
          projectId: 'p-1',
          scope: 'role',
          ownerRoleId: 'r-be',
          ownerRoleSlug: 'backend',
          kind: 'fact',
          title: 'Explicit Bind IP',
          content: 'Server defaults to 127.0.0.1:8787 or Tailnet IP.',
          tags: const ['net'],
          status: 'active',
          revision: 1,
          supersedesId: '',
          updatedAt: now,
        ),
      ],
      edges: [
        KnowledgeEdge(
          id: 'ke-1',
          fromId: 'k-1',
          toId: 'k-2',
          relation: 'relates_to',
          note: '',
        ),
      ],
      dagLinks: const [],
    );
    final mockEvents = [
      ActivityEvent(
        id: 'ev-1',
        actorRoleSlug: 'backend',
        clientType: 'codex',
        action: 'session.attached',
        targetType: 'role',
        targetId: 'r-be',
        crossDomain: false,
        summary: '@backend attached on mobile-alpha',
        createdAt: now,
      ),
    ];

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          projectsProvider.overrideWith((ref) async => mockProjects),
          rolesProvider.overrideWith((ref) async => mockRoles),
          tmuxStatusProvider.overrideWith((ref) async => null),
          blackboardProvider.overrideWith((ref) async => mockPosts),
          humanInboxProvider.overrideWith((ref) async => mockMentions),
          humanChatProvider.overrideWith(() => _FakeHumanChatNotifier(mockMentions)),
          dagProvider.overrideWith((ref) async => mockDag),
          knowledgeProvider.overrideWith((ref) async => mockKnowledge),
          activityProvider.overrideWith((ref) async => mockEvents),
          workLogsProvider.overrideWith((ref, key) async => <WorkLog>[]),
          knowledgeHistoryProvider.overrideWith((ref, key) async => <KnowledgeNode>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);

    // Bottom NavigationBar replaces desktop sidebar rail on phone viewport
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('MCP v1'), findsNothing);
    expect(find.text('@human'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('@backend'), 300.0, scrollable: find.byType(Scrollable).last);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('@backend'), findsOneWidget);

    // Tab 1: Blackboard / Chat mobile switcher
    await tester.tap(find.text('Board'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Tailnet Mobile Check'), findsOneWidget);

    await tester.tap(find.textContaining('@human Chat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('Ready for mobile review.'), findsOneWidget);

    // Tab 2: DAG + mobile bottom-sheet detail drawer
    await tester.tap(find.text('DAG'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Responsive Shell Nav'), findsOneWidget);

    await tester.ensureVisible(find.text('Responsive Shell Nav'));
    await tester.pump();
    await tester.tap(find.text('Responsive Shell Nav'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump();

    // Tab 3: Knowledge Graph (keep pump rather than pumpAndSettle due to ambient animation)
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Graph')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Mobile Breakpoint 760'), findsOneWidget);

    // Tab 4: Activity feed
    await tester.tap(find.text('Activity'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('@backend attached on mobile-alpha'), findsOneWidget);

    // Open and close Project Hub dialog on 390px screen
    await tester.tap(find.text('Mobile Alpha Workspace'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Project Hub'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Roles Team Presets and tmux remote control dialogs render cleanly on mobile (390x844)',
      (WidgetTester tester) async {
    final now = DateTime(2026, 12, 21, 8, 20);
    final mockProjects = [
      Project(
        id: 'p-1',
        slug: 'mobile-ops',
        name: 'Mobile Ops',
        description: 'Remote tmux & preset test',
        createdAt: now,
        updatedAt: now,
      ),
    ];
    final mockRoles = [
      Role(
        id: 'r-be',
        projectId: 'p-1',
        slug: 'backend',
        name: 'Backend Engineer',
        description: 'Go server',
        scope: RoleScope(paths: const ['server/']),
        launcher: const RoleLauncher(agent: 'codex', effort: 'high'),
        isHuman: false,
      ),
    ];
    final mockTmux = TmuxProjectStatus(
      tmuxAvailable: true,
      sessionName: 'dub-mobile-ops',
      sessionRunning: true,
      attachCommand: 'tmux attach -t dub-mobile-ops',
      windows: const [
        TmuxWindowStatus(
          roleId: 'r-be',
          roleSlug: 'backend',
          windowName: 'backend',
          agent: 'codex',
          permissionMode: 'unattended',
          workdir: '/tmp/mobile-ops',
          running: true,
          dead: false,
          exitCode: 0,
          paneCommand: 'codex',
          panePid: '1234',
          canResume: false,
          lastSessionId: '',
        ),
      ],
    );
    final mockPresets = [
      TeamPreset(
        id: 'builtin-fullstack',
        name: 'Fullstack Core',
        description: 'Chief + Architect + Backend + Frontend + QA',
        builtin: true,
        createdAt: now,
        updatedAt: now,
        roles: [
          TeamPresetRole(
            slug: 'backend',
            name: 'Backend',
            scope: RoleScope(paths: const ['server/']),
            launcher: const RoleLauncher(agent: 'codex'),
          ),
          TeamPresetRole(
            slug: 'qa',
            name: 'QA',
            scope: RoleScope(),
            launcher: const RoleLauncher(agent: 'claude'),
          ),
        ],
      ),
      TeamPreset(
        id: 'custom-1',
        name: 'My Custom Squad',
        description: 'Custom template',
        builtin: false,
        createdAt: now,
        updatedAt: now,
        roles: [
          TeamPresetRole(
            slug: 'frontend',
            name: 'Frontend',
            scope: RoleScope(paths: const ['app/']),
            launcher: const RoleLauncher(agent: 'codex'),
          ),
        ],
      ),
    ];
    final fakeApi = _FakeTmuxApiClient();

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(fakeApi),
          selectedProjectIdProvider.overrideWith(_FixedProjectNotifier.new),
          projectsProvider.overrideWith((ref) async => mockProjects),
          rolesProvider.overrideWith((ref) async => mockRoles),
          tmuxStatusProvider.overrideWith((ref) async => mockTmux),
          teamPresetsProvider.overrideWith((ref) async => mockPresets),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: RolesView()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);

    // Open Team Presets dialog on 390x844
    await tester.tap(find.text('Presets'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Team Presets'), findsOneWidget);
    expect(find.text('Fullstack Core'), findsOneWidget);
    expect(find.text('My Custom Squad'), findsOneWidget);
    expect(find.text('@backend · codex'), findsOneWidget);
    expect(find.text('@frontend · codex'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);

    // Open tmux remote logs & control dialog on 390x844
    await tester.tap(find.byTooltip('View tmux pane logs'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('Approve (Enter)'), findsOneWidget);
    expect(find.text('Enter'), findsOneWidget);
    expect(find.text('y'), findsOneWidget);
    expect(find.text('Ctrl+C'), findsOneWidget);
    expect(find.text('Send input to tmux pane...'), findsOneWidget);

    await tester.tap(find.text('y'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(fakeApi.lastSentText, 'y');
    expect(fakeApi.lastSentEnter, isTrue);

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });
}

class _FakeTmuxApiClient extends ApiClient {
  String lastSentText = '';
  String lastSentKey = '';
  bool lastSentEnter = false;

  _FakeTmuxApiClient() : super(baseUrl: 'http://127.0.0.1:8787');

  @override
  Future<String> getTmuxLogs(String projectId, String role, {int lines = 120}) async {
    return 'Do you trust this folder?\n> Yes, proceed';
  }

  @override
  Future<String> sendTmuxKeys(
    String projectId,
    String roleSlug, {
    String text = '',
    String key = '',
    bool enter = false,
    int lines = 150,
  }) async {
    lastSentText = text;
    lastSentKey = key;
    lastSentEnter = enter;
    return 'Confirmed: running';
  }
}

class _FixedProjectNotifier extends SelectedProjectNotifier {
  @override
  String? build() => 'p-1';
}

class _FakeHumanChatNotifier extends HumanChatNotifier {
  final List<Mention> initialMentions;
  _FakeHumanChatNotifier(this.initialMentions);

  @override
  HumanChatState build() => HumanChatState(
        projectId: 'p-1',
        channel: 'human',
        mentions: initialMentions,
      );
}
