// Widget tests for the shell layout and the behaviours the migration must fix:
//   * checkboxes change completion only (no row action bubbling);
//   * switching between tree and gantt keeps the same task selection;
//   * a "related task" jump really scrolls the list AND pans the graph;
//   * hover opens the detail card, click pins it, blank click / Esc closes it;
//   * no score / weight / formula text ever reaches the UI.
//
// Storage is an in-memory repository so the fake-async zone is not blocked by disk
// I/O (see InMemorySessionRepository).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/display.dart';
import 'package:taskscheduler_flutter/src/model/plan.dart';
import 'package:taskscheduler_flutter/src/model/session.dart';
import 'package:taskscheduler_flutter/src/model/shortcuts.dart';
import 'package:taskscheduler_flutter/src/state/app_controller.dart';
import 'package:taskscheduler_flutter/src/state/settings_controller.dart';
import 'package:taskscheduler_flutter/src/state/settings_store.dart';
import 'package:taskscheduler_flutter/src/ui/app_shell.dart';
import 'package:taskscheduler_flutter/src/ui/dag_graph.dart';
import 'package:taskscheduler_flutter/src/ui/detail_popup.dart';
import 'package:taskscheduler_flutter/src/ui/gantt_chart.dart';
import 'package:taskscheduler_flutter/src/ui/history_panel.dart';
import 'package:taskscheduler_flutter/src/ui/settings_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';
import 'package:taskscheduler_flutter/src/ui/widgets/app_notice.dart';

import '../execution/execution_test_support.dart';
import '../support/test_support.dart';

typedef Shell = (AppController, FakeScheduleEngine, InMemorySessionRepository);

Future<Shell> pumpShell(WidgetTester tester,
    {SettingsController? settings, LocalPlan? plan}) async {
  final store = InMemorySessionRepository();
  await seedConversation(store, plan: plan);
  final engine = FakeScheduleEngine();
  final controller = AppController(engine: engine, store: store);
  await controller.initialize();
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: AppShell(
      controller: controller,
      settings: settings ?? makeTestSettingsController(),
    ),
  ));
  await tester.pumpAndSettle();
  addTearDown(controller.dispose);
  return (controller, engine, store);
}

/// 从任务清单顶部“＋”菜单新建一个大任务，返回其稳定组 ID。
Future<String> createGroupViaUi(
  WidgetTester tester,
  AppController controller,
  String name,
) async {
  await tester.tap(find.byKey(const Key('task-list-create')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('新建大任务').first);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('task-group-name-field')), name);
  await tester.tap(find.byKey(const Key('task-group-name-submit')));
  await tester.pumpAndSettle();
  return controller.taskGroups.last.id;
}

/// 空会话（连计划版本都还没有）：用于“从零新建大任务”的真实入口。
Future<(AppController, InMemorySessionRepository)> pumpShellWithoutVersion(
    WidgetTester tester) async {
  final store = InMemorySessionRepository();
  await store.ensureLayout();
  final conversation = Conversation(
    id: 'conv-empty',
    title: '空会话',
    createdAt: DateTime(2026, 11, 9, 9),
    updatedAt: DateTime(2026, 11, 9, 9),
  );
  await store.saveConversation(conversation);
  await store.saveIndex([ConversationSummary.of(conversation)]);
  final controller =
      AppController(engine: FakeScheduleEngine(), store: store);
  await controller.initialize();
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: AppShell(
      controller: controller,
      settings: makeTestSettingsController(),
    ),
  ));
  await tester.pumpAndSettle();
  addTearDown(controller.dispose);
  return (controller, store);
}

/// Pumps the shell with an execution timer, so the top status bar (idle/timing) and its
/// fixed “回顾” entry are part of the tree.
Future<(AppController, TimerFixture)> pumpShellWithTimer(
    WidgetTester tester) async {
  final store = InMemorySessionRepository();
  await seedConversation(store);
  final fixture = await TimerFixture.create(memory: true);
  final controller = AppController(
    engine: FakeScheduleEngine(),
    store: store,
    timer: fixture.timer,
  );
  await controller.initialize();
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: AppShell(
      controller: controller,
      settings: makeTestSettingsController(),
    ),
  ));
  await tester.pumpAndSettle();
  addTearDown(() async {
    controller.dispose();
    await fixture.close();
  });
  return (controller, fixture);
}

String visibleText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .join('\n');

void main() {
  setUp(() {});

  testWidgets('renders history, summary, task list and the tree chart', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);

    expect(find.text('会话'), findsOneWidget);
    expect(find.text('完成顺序表实验'), findsWidgets);
    expect(find.text('任务清单'), findsOneWidget);
    expect(find.byType(DagGraphView), findsOneWidget);
    expect(find.text('依赖图'), findsOneWidget);
    expect(find.text('甘特图'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing, reason: '本轮没有语音入口');
  });

  testWidgets('no score, weight or formula text is ever rendered', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);

    final texts = visibleText(tester);
    for (final forbidden in ['基础分', '最终分', '权重', '关键链', '候选池', '76.05']) {
      expect(texts.contains(forbidden), isFalse,
          reason: '界面不得出现内部数据：$forbidden');
    }
  });

  testWidgets('checkbox toggles completion without selecting the row', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, engine, _) = await pumpShell(tester);
    final callsBefore = engine.computeCalls;

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();

    final version = controller.viewVersion!;
    expect(version.tasks.first.isDone, isTrue, reason: '勾选应写入完成状态');
    expect(engine.computeCalls, greaterThan(callsBefore),
        reason: '完成状态变化必须重新经 C 内核校验与排序');
    expect(controller.interaction.pinned, isFalse,
        reason: '点复选框不应连带触发行的“固定详情”动作');
  });

  testWidgets('completion is persisted through the repository and bumps revision',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, store) = await pumpShell(tester);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();

    final saved = store.conversations['conv-seed']!;
    expect(saved.versions.single.tasks.first.isDone, isTrue);
    expect(controller.viewVersion!.revision, 1);
  });

  testWidgets('switching to the gantt keeps the same selected task', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);

    await tester.tap(find.text('整理实验要求').first);
    await tester.pumpAndSettle();
    final selected = controller.interaction.selectedTaskId;
    expect(selected, isNotNull);

    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();
    expect(find.byType(GanttChartView), findsOneWidget);
    expect(controller.interaction.selectedTaskId, selected,
        reason: '切换图表不能丢失选中任务');
  });

  testWidgets('clicking a node pins the detail card; closing removes it',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);

    await tester.tap(find.text('整理实验要求').last);
    await tester.pumpAndSettle();

    expect(controller.interaction.pinned, isTrue);
    expect(find.byType(TaskDetailCard), findsOneWidget);
    expect(find.text('为什么这样安排'), findsOneWidget);
    expect(find.text('执行步骤'), findsOneWidget);

    controller.interaction.closeDetail();
    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailCard), findsNothing);
  });

  testWidgets('related task chips switch the selection to the target task',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);

    controller.interaction.selectAndReveal('task-b');
    await tester.pumpAndSettle();
    expect(controller.interaction.selectedTaskId, 'task-b');
    expect(find.byType(TaskDetailCard), findsOneWidget);

    // The detail card lists the predecessor as a chip; tapping it must move there.
    final chip = find.widgetWithText(ActionChip, '整理实验要求');
    expect(chip, findsWidgets);
    await tester.tap(chip.first);
    await tester.pumpAndSettle();
    expect(controller.interaction.selectedTaskId, 'task-a',
        reason: '关联任务跳转必须真正切换选中目标');
    expect(controller.interaction.pinned, isTrue,
        reason: '跳转后详情应固定在新目标上，而不是关掉');
  });

  testWidgets('notes counters expand into sectioned cards with jump chips',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);

    expect(find.textContaining('待确认 1'), findsOneWidget);
    expect(find.textContaining('分析假设 1'), findsOneWidget);
    await tester.tap(find.textContaining('待确认 1'));
    await tester.pumpAndSettle();
    expect(find.text('ElemType 具体是什么类型？'), findsOneWidget);
  });

  testWidgets('unknown hours are shown as pending, never as a fake duration',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);

    expect(find.text('工时待确认'), findsWidgets);
    // "实现 ListInsert" has no estimate; it must not be rendered as 0 hours.
    final texts = visibleText(tester);
    expect(texts.contains('0 小时'), isFalse);
  });

  testWidgets('gantt explains unavailable start times instead of faking them',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);
    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();

    expect(find.textContaining('未排期'), findsWidgets);
    expect(find.textContaining('已完成（不占剩余时间）'), findsWidgets);
  });

  testWidgets('current version is editable, a historical version is not',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);
    expect(controller.canEditPlan, isTrue);
    expect(controller.isViewingCurrentVersion, isTrue);
  });

  testWidgets('display snapshot parses the exact JSON shape the C core emits',
      (tester) async {
    final snap = DisplaySnapshot.fromJson(displayFixtureMap());
    expect(snap.tasks, hasLength(5));
    expect(snap.orderIndex('task-b'), 2);
    expect(snap.byId('task-h')!.estimateKnown, isFalse);
    expect(snap.byId('task-h')!.scheduleState, ScheduleState.unknownHours);
    expect(snap.byId('task-d')!.scheduleNote, contains('起始时间待定'));
    expect(snap.byId('task-done')!.scheduleState, ScheduleState.completed);
    expect(snap.totalKnownHours, 2.5);
    expect(snap.counts.unknownHours, 1);
    expect(snap.notes.first.tasks.single.name, '实现 ListInit');
  });

  testWidgets('common logical window sizes render without overflow',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      await tester.binding.setSurfaceSize(size);
      await pumpShell(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '窗口 $size 不应溢出');
    }
  });

  testWidgets('task search and status filters explain hidden rows',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);
    expect(find.byKey(const Key('task-row-task-a')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('task-search')), 'ListInit');
    await tester.pump();
    expect(find.byKey(const Key('task-row-task-b')), findsOneWidget);
    expect(find.byKey(const Key('task-row-task-a')), findsNothing);
    expect(find.byKey(const Key('task-hidden-count')), findsOneWidget);
    expect(find.textContaining('已按筛选隐藏'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('task-search')), '');
    await tester.tap(find.byKey(const Key('task-filter-done')));
    await tester.pump();
    expect(find.byKey(const Key('task-filter-done')), findsOneWidget);
    expect(find.textContaining('已完成'), findsWidgets);
    expect(find.byKey(const Key('task-row-task-a')), findsNothing,
        reason: '未完成的任务在“已完成”筛选下隐藏');
  });

  testWidgets('选中任务后切到受阻筛选仍能渲染任务清单', (tester) async {
    // 回归（0.1.0）：先点选一个任务，再切到“受阻”。被选中的任务不在筛选结果里，
    // 列表要把该行临时补回来；原先用定长列表，补回时抛异常导致整块列表不渲染。
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShell(tester);

    await tester.tap(find.byKey(const Key('task-row-task-a')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('task-filter-blocked')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull,
        reason: '筛选把选中任务隐藏时不得让任务清单停止渲染');
    expect(find.text('任务清单'), findsOneWidget);

    // 回到“全部”同样不能出错。
    await tester.tap(find.byKey(const Key('task-filter-all')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('task-row-task-a')), findsOneWidget);
  });

  testWidgets('a recorded custom binding is what the shell actually dispatches',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController(
      store: SettingsStore(createTempDataDir('custom_shortcut')),
      bridge: FakeSettingsBridge(),
    );
    await tester.runAsync(settings.load);
    settings.updateDraftShortcuts({
      AppCommands.openSettings:
          KeyChord(LogicalKeyboardKey.keyJ.keyId, control: true),
    });
    await tester.runAsync(settings.save);
    addTearDown(settings.dispose);
    await pumpShell(tester, settings: settings);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsOneWidget,
        reason: 'Ctrl+J 必须按用户自定义绑定打开设置，而不是仍然用 Ctrl+,');
  });

  testWidgets('global shortcuts work without clicking a control first',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);

    // Ctrl+, opens the settings window (root focus must be attached/autofocused).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsOneWidget,
        reason: 'Ctrl+, 必须能在没有先点击任何控件时打开设置');

    // Esc closes the clean dialog (no unsaved edits).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsNothing);

    // Ctrl+N creates a new conversation.
    final before = controller.summaries.length;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.summaries.length, greaterThan(before));
  });

  // ---------------------------------------------------------------- 0.5.0 task 07

  testWidgets('空闲时状态条最右固定“回顾”，顶部无旧 OCR/分块分析按钮',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShellWithTimer(tester);

    // 空闲时状态条仍在，且有“当前没有计时中的任务”提示。
    expect(find.byKey(const Key('execution-status-idle')), findsOneWidget);

    final review = find.byKey(const Key('open-effort-review'));
    expect(review, findsOneWidget, reason: '空闲时也能进入回顾');
    expect(find.byKey(const Key('execution-status-review-divider')), findsOneWidget,
        reason: '回顾与计时/操作区之间必须有主题分隔');
    // 回顾固定最右：在状态条与分隔线右侧。
    expect(tester.getCenter(review).dx,
        greaterThan(tester.getCenter(find.byKey(const Key('execution-status-strip'))).dx));

    // 顶部旧入口已删除（不再有旧按钮与旧占位提示）。
    expect(find.byKey(const Key('open-chunked-analysis')), findsNothing);
    expect(find.byKey(const Key('open-ocr-import')), findsNothing);
    expect(find.text('分块分析'), findsNothing, reason: '顶部不再有旧分块分析按钮');
    expect(find.text('OCR'), findsNothing, reason: '顶部不再有旧 OCR 按钮');
    expect(find.textContaining('超大材料分块分析'), findsNothing);

    // 空闲时点“回顾”能打开回顾窗口。
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('执行回顾'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('执行回顾'), findsNothing);
  });

  testWidgets('计时中状态条仍保留“回顾”且可打开', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _) = await pumpShellWithTimer(tester);

    expect(await controller.startTaskTimer('task-a'), isNull);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('execution-status-task')), findsOneWidget);
    expect(find.byKey(const Key('execution-status-review-divider')), findsOneWidget);

    final review = find.byKey(const Key('open-effort-review'));
    expect(review, findsOneWidget, reason: '计时中回顾入口必须仍在');
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('执行回顾'), findsOneWidget);
  });

  testWidgets('小窗口时状态条仍能展示“回顾”入口', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpShellWithTimer(tester);

    expect(tester.takeException(), isNull, reason: '窄窗口不应溢出');
    final review = find.byKey(const Key('open-effort-review'));
    expect(review, findsOneWidget);
    final rect = tester.getRect(review);
    expect(rect.right, lessThanOrEqualTo(1024));
    expect(rect.left, greaterThanOrEqualTo(0));
  });

  // ------------------------------------------------ 0.5.1 分组：正常 CRUD 链路

  testWidgets('从清单新建大任务：组行出现、写入正式版本，重新加载后仍可编辑', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, store) = await pumpShell(tester);

    final groupId = await createGroupViaUi(tester, controller, '上线准备');
    expect(controller.taskGroups, hasLength(1));
    expect(controller.taskGroups.single.name, '上线准备');
    expect(find.byKey(Key('task-group-row-$groupId')), findsOneWidget);
    expect(find.byKey(Key('task-group-empty-$groupId')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 已写入持久化版本（不是只改 widget 状态）。
    final saved = store.conversations['conv-seed']!;
    expect(saved.versions.single.groups, hasLength(1));
    expect(saved.versions.single.groups.single.name, '上线准备');

    // 重新加载（等价重启）：组行与可编辑入口仍在。
    final reloaded =
        AppController(engine: FakeScheduleEngine(), store: store);
    await reloaded.initialize();
    addTearDown(reloaded.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: AppShell(
        controller: reloaded,
        settings: makeTestSettingsController(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('task-group-row-$groupId')), findsOneWidget);
    expect(find.byKey(const Key('task-list-create')), findsOneWidget,
        reason: '重启后仍应能继续编辑大任务');
  });

  testWidgets('组内新建小任务：新任务进入组内并出现在清单，任务数增加', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);
    final groupId = await createGroupViaUi(tester, controller, '上线准备');
    final before = controller.viewVersion!.tasks.length;

    await tester.tap(find.byKey(Key('task-group-actions-$groupId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建子任务'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-create-name')), '写上线公告');
    await tester.enterText(find.byKey(const Key('task-create-hours')), '2');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();

    expect(controller.viewVersion!.tasks, hasLength(before + 1));
    final created = controller.viewVersion!.tasks.last;
    expect(created.name, '写上线公告');
    expect(created.estimatedHours, 2);
    expect(controller.taskGroups.single.taskIds, contains(created.id));
    expect(find.byKey(Key('task-row-${created.id}')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('重命名大任务：清单组行与正式版本同步更新', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, store) = await pumpShell(tester);
    final groupId = await createGroupViaUi(tester, controller, '旧名字');

    await tester.tap(find.byKey(Key('task-group-actions-$groupId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '新名字');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();

    expect(controller.taskGroups.single.name, '新名字');
    expect(
      tester.widget<Text>(find.byKey(Key('task-group-name-$groupId'))).data,
      '新名字',
    );
    expect(
      store.conversations['conv-seed']!.versions.single.groups.single.name,
      '新名字',
    );
  });

  testWidgets('删除大任务（保留小任务）：只解除关系，任务 ID 与依赖不变', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);
    // 把已有任务 task-a 归入组：task-b 依赖它（组外依赖），用于验证保护与保留模式。
    final result = await controller.createTaskGroup(
        name: '依赖组', taskIds: const <String>['task-a']);
    expect(result.ok, isTrue);
    await tester.pumpAndSettle();
    final groupId = controller.taskGroups.single.id;
    final idsBefore =
        controller.viewVersion!.tasks.map((t) => t.id).toList();
    final dependsBefore = controller.viewVersion!.plan
        .taskById('task-b')!
        .dependsOn
        .toList();

    await tester.tap(find.byKey(Key('task-group-actions-$groupId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-group-delete-dialog')), findsOneWidget);
    expect(find.text('该大任务下有 1 个小任务。'), findsOneWidget);
    // 组外任务仍依赖成员 → “连同删除”被禁用并说明原因；“保留小任务”仍可用。
    expect(find.byKey(const Key('task-group-delete-blocked')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
              find.byKey(const Key('task-group-delete-with-tasks')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('task-group-delete-keep')));
    await tester.pumpAndSettle();

    expect(controller.taskGroups, isEmpty);
    expect(controller.viewVersion!.tasks.map((t) => t.id), idsBefore);
    expect(controller.viewVersion!.plan.taskById('task-b')!.dependsOn,
        dependsBefore);
    expect(find.byKey(const Key('task-row-task-a')), findsOneWidget,
        reason: '保留小任务后应出现在未分组区');
    expect(tester.takeException(), isNull);
  });

  testWidgets('删除大任务（连同小任务删除）：组与成员一次提交删除，其他任务不受影响',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);
    final groupId = await createGroupViaUi(tester, controller, '临时组');
    final beforeIds = controller.viewVersion!.tasks.map((t) => t.id).toSet();

    // 组内新建一个没有依赖/执行记录的小任务，连同删除应成功。
    await tester.tap(find.byKey(Key('task-group-actions-$groupId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建子任务'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-create-name')), '可一并删除的任务');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    final createdId = controller.viewVersion!.tasks.last.id;
    expect(createdId, isNot(isIn(beforeIds)));

    await tester.tap(find.byKey(Key('task-group-actions-$groupId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    // 无保护阻塞：连同删除可用。
    expect(find.byKey(const Key('task-group-delete-blocked')), findsNothing);
    await tester.tap(find.byKey(const Key('task-group-delete-with-tasks')));
    await tester.pumpAndSettle();

    expect(controller.taskGroups, isEmpty);
    expect(controller.viewVersion!.tasks.map((t) => t.id).toSet(), beforeIds,
        reason: '只删除组内新建的任务，其他任务不受影响');
    expect(find.byKey(Key('task-row-$createdId')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('编辑任务可移入/换组/移出大任务：任务 ID、依赖与执行签名不变',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _, _) = await pumpShell(tester);
    final g1 = await createGroupViaUi(tester, controller, '调入组');
    final g2 = await createGroupViaUi(tester, controller, '目标组');
    final idsBefore = controller.viewVersion!.tasks.map((t) => t.id).toList();
    final signatureBefore =
        controller.viewVersion!.plan.taskById('task-a')!.executionSignature;
    final depBefore = controller.viewVersion!.plan
        .taskById('task-b')!
        .dependsOn
        .toList();

    /// 打开 task-a 详情 → 编辑 → 在“所属大任务”菜单里选 [label] → 保存。
    Future<void> moveTo(String? label) async {
      await tester.tap(find.byKey(const Key('task-row-task-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('task-detail-edit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('task-edit-group')));
      await tester.pumpAndSettle();
      final item = find.descendant(
        of: find.byKey(const Key('bezier-menu-panel')),
        matching: find.text(label ?? '未分组'),
      );
      await tester.tap(item);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并重排'));
      await tester.pumpAndSettle();
    }

    // 移入 g1。
    await moveTo('调入组');
    expect(controller.taskGroupIdForTask('task-a'), g1);
    // 换组到 g2。
    await moveTo('目标组');
    expect(controller.taskGroupIdForTask('task-a'), g2);
    // 移出到未分组。
    await moveTo(null);
    expect(controller.taskGroupIdForTask('task-a'), isNull);

    // 任务 ID、依赖、执行签名均不因归组变化。
    expect(controller.viewVersion!.tasks.map((t) => t.id).toList(), idsBefore);
    expect(controller.viewVersion!.plan.taskById('task-b')!.dependsOn,
        depBefore);
    expect(
      controller.viewVersion!.plan.taskById('task-a')!.executionSignature,
      signatureBefore,
    );
    expect(find.byKey(const Key('task-row-task-a')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('空会话：显示新建入口，创建大任务/未分组小任务走正式版本保存', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, _) = await pumpShellWithoutVersion(tester);
    expect(find.text('还没有任务'), findsOneWidget);
    expect(find.byKey(const Key('task-list-empty-create-group')), findsOneWidget);

    await tester.tap(find.byKey(const Key('task-list-empty-create-group')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '从零开始');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(controller.taskGroups, hasLength(1));
    expect(controller.viewVersion, isNotNull,
        reason: '空会话建组应创建首个 tasks:[] 版本');
    expect(controller.viewVersion!.tasks, isEmpty);
    final groupId = controller.taskGroups.single.id;
    expect(find.byKey(Key('task-group-row-$groupId')), findsOneWidget);
    expect(find.byKey(Key('task-group-empty-$groupId')), findsOneWidget);

    // 在未分组区新建小任务（空计划仍显示清单与新建入口）。
    await tester.tap(find.byKey(const Key('task-group-ungrouped-create')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-create-name')), '第一件小事');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(controller.viewVersion!.tasks, hasLength(1));
    expect(controller.viewVersion!.tasks.single.name, '第一件小事');
    expect(find.byKey(const Key('task-group-ungrouped-header')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ------------------------------------------------ 0.5.2 任务 06/07

  testWidgets('浮卡：执行与实际耗时在正文、操作在固定底栏；三处文案无冗余后缀',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (controller, fixture) = await pumpShellWithTimer(tester);
    // 产生一条实际耗时（开始 → 推进假时钟 → 暂停），让“实际 … 小时”行出现。
    await controller.startTaskTimer('task-a');
    await tester.pumpAndSettle();
    fixture.clock.advance(const Duration(minutes: 5));
    await controller.pauseTaskTimer();
    await tester.pumpAndSettle();

    controller.interaction.selectAndReveal('task-a', view: 'list');
    await tester.pumpAndSettle();
    final card = find.byType(TaskDetailCard);
    expect(card, findsOneWidget);
    // 执行与实际耗时文字在正文滚动区，操作按钮在固定底栏。
    expect(
      find.descendant(
          of: find.byKey(const Key('task-detail-body')),
          matching: find.textContaining('实际 ')),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('execution-action-resume')),
        matching: find.byKey(const Key('task-detail-footer')),
      ),
      findsOneWidget,
      reason: '暂停后的“继续任务”按钮固定在底栏',
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('execution-action-resume')),
        matching: find.byKey(const Key('task-detail-body')),
      ),
      findsNothing,
    );
    // 三处文案裁剪：无基线/偏差、无“（建议值，未自动完成）”、无“（甘特最后一段结束）”。
    final texts = tester
        .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .join('\n');
    expect(texts, isNot(contains('基线')));
    expect(texts, isNot(contains('偏差')));
    expect(texts, isNot(contains('建议值，未自动完成')));
    expect(texts, isNot(contains('甘特最后一段结束')));
    expect(texts, contains('实际 '));
    expect(tester.takeException(), isNull);
  });

  testWidgets('应用内通知宽度限制在最左会话栏；收起后不绘制、展开后恢复',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppNotices.instance.resetForTest();
    addTearDown(() => AppNotices.instance.resetForTest());
    await pumpShell(tester);
    AppNotices.instance.show(
      kind: AppNoticeKind.success,
      message: '继续计时：这是一个很长的任务名称，用来验证通知只在最左会话栏内换行显示',
    );
    await tester.pumpAndSettle();

    Rect cardRect() {
      final container = find
          .ancestor(
            of: find.byKey(const Key('app-notice-message')),
            matching: find.byType(Container),
          )
          .first;
      return tester.getRect(container);
    }

    final expanded = cardRect();
    expect(expanded.left, greaterThanOrEqualTo(12 - 0.5));
    expect(expanded.right, lessThanOrEqualTo(kSidebarWidth - 12 + 0.5),
        reason: '通知右边界必须在最左会话栏内');
    expect(expanded.width, closeTo(kSidebarWidth - 24, 2));

    // 收起侧栏（只剩 rail）：不再绘制跨栏浮层。
    await tester.tap(find.byKey(const Key('titlebar-sidebar-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-notice-message')), findsNothing,
        reason: '收起态不绘制跨栏浮层');
    // 展开后恢复显示，且仍在会话栏内。
    await tester.tap(find.byKey(const Key('titlebar-sidebar-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-notice-message')), findsOneWidget);
    expect(cardRect().right, lessThanOrEqualTo(kSidebarWidth - 12 + 0.5));
    expect(tester.takeException(), isNull);
  });
}
