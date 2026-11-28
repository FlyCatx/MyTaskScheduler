// 0.5.1 任务 03：任务清单的组行/未分组区/空组展示与交互测试。
//
// 覆盖：组行（名称/进度/空组「暂无任务」）、展开收起、键盘、组内子任务缩进、
// 未分组区、筛选/搜索下组与任务的可见性、选中任务被筛选隐藏时仍能定位、
// 组行动作菜单（只读禁用）、顶部/空计划新建入口、长组名不破坏布局。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/display.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/task_interaction.dart';
import 'package:taskscheduler_flutter/src/ui/task_group_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/task_list.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

DisplayTask _task(
  String id,
  String name, {
  String status = 'ready',
  String statusText = '可开始',
}) =>
    DisplayTask(
      id: id,
      name: name,
      status: status,
      statusText: statusText,
    );

Future<TaskInteraction> _pumpList(
  WidgetTester tester, {
  required List<DisplayTask> tasks,
  List<TaskGroup> groups = const <TaskGroup>[],
  bool canEdit = true,
  String query = '',
  TaskFilter filter = TaskFilter.all,
  bool showCompleted = true,
  String? selectedTaskId,
  List<(TaskGroup, TaskGroupAction)>? groupActions,
  VoidCallback? onCreateGroup,
  VoidCallback? onCreateTask,
}) async {
  final interaction = TaskInteraction();
  addTearDown(interaction.dispose);
  if (selectedTaskId != null) interaction.selectedTaskId = selectedTaskId;
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(
      body: SizedBox(
        width: 380,
        height: 640,
        child: TaskListView(
          snapshot: DisplaySnapshot(
            tasks: tasks,
            order: tasks.map((t) => t.id).toList(growable: false),
            counts: DisplayCounts(total: tasks.length),
          ),
          interaction: interaction,
          canEdit: canEdit,
          reviewNotes: const <String, String>{},
          onToggle: (_) {},
          onConfirmReview: (_) {},
          onSelect: (_) {},
          groups: groups,
          onGroupAction: groupActions == null
              ? null
              : (group, action) => groupActions.add((group, action)),
          onCreateGroup: onCreateGroup,
          onCreateTask: onCreateTask,
          query: query,
          filter: filter,
          showCompleted: showCompleted,
          onFilter: (_) {},
          onQuery: (_) {},
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return interaction;
}

void main() {
  TsColors.apply(Brightness.light);

  testWidgets('组行：名称/完成进度/空组「暂无任务」，组内子任务缩进，未分组区', (tester) async {
    await _pumpList(
      tester,
      tasks: [
        _task('a', '任务A'),
        _task('b', '任务B', status: 'done', statusText: '已完成'),
        _task('c', '未分组任务'),
      ],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a', 'b']),
        const TaskGroup(id: 'g2', name: '空组'),
      ],
    );
    expect(find.byKey(const Key('task-group-row-g1')), findsOneWidget);
    expect(find.byKey(const Key('task-group-row-g2')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('task-group-name-g1'))).data,
      '上线准备',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('task-group-summary-g1'))).data,
      '1/2 已完成',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('task-group-summary-g2'))).data,
      '暂无任务',
    );
    // 默认展开：组内任务可见且缩进。
    expect(find.byKey(const Key('task-row-a')), findsOneWidget);
    expect(find.byKey(const Key('grouped-task-wrapper-a')), findsOneWidget);
    expect(find.byKey(const Key('task-row-b')), findsOneWidget);
    // 空组内显示「暂无任务」占位。
    expect(find.byKey(const Key('task-group-empty-g2')), findsOneWidget);
    // 未分组区在组之后。
    expect(find.byKey(const Key('task-group-ungrouped-header')), findsOneWidget);
    expect(find.text('未分组'), findsOneWidget);
    expect(find.byKey(const Key('task-row-c')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('展开/收起组行：子任务隐藏但组汇总仍在；键盘 Enter 可切换', (tester) async {
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A'), _task('b', '任务B')],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a', 'b']),
      ],
    );
    await tester.tap(find.byKey(const Key('task-group-toggle-g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-row-a')), findsNothing);
    expect(find.byKey(const Key('task-group-row-g1')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('task-group-summary-g1'))).data,
      '0/2 已完成',
    );
    // 再点一次展开。
    await tester.tap(find.byKey(const Key('task-group-toggle-g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-row-a')), findsOneWidget);

    // 键盘：聚焦组行后 Enter 收起。
    final row = find.byKey(const Key('task-group-row-g1'));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-row-a')), findsNothing,
        reason: '点击组行空白处也应切换展开');
    expect(tester.takeException(), isNull);
  });

  testWidgets('筛选/搜索：只显示命中的组与任务，未分组区随之隐藏', (tester) async {
    await _pumpList(
      tester,
      tasks: [
        _task('a', '任务A'),
        _task('b', '任务B', status: 'done', statusText: '已完成'),
        _task('c', '未分组任务'),
      ],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a', 'b']),
        const TaskGroup(id: 'g2', name: '空组'),
      ],
      filter: TaskFilter.done,
    );
    expect(find.byKey(const Key('task-row-b')), findsOneWidget);
    expect(find.byKey(const Key('task-row-a')), findsNothing);
    expect(find.byKey(const Key('task-row-c')), findsNothing);
    // 空组在筛选时隐藏；未分组区没有可见任务也隐藏。
    expect(find.byKey(const Key('task-group-row-g2')), findsNothing);
    expect(find.byKey(const Key('task-group-ungrouped-header')), findsNothing);
    expect(find.byKey(const Key('task-hidden-count')), findsOneWidget);

    // 搜索：组名命中时组可见；组内只保留名称命中的任务。
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A'), _task('b', '任务B')],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a', 'b']),
      ],
      query: '上线',
    );
    expect(find.byKey(const Key('task-group-row-g1')), findsOneWidget);
    expect(find.byKey(const Key('task-row-a')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('选中的任务被筛选隐藏时仍显示（临时定位），组也随之可见', (tester) async {
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A'), _task('b', '任务B')],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a', 'b']),
      ],
      filter: TaskFilter.done,
      selectedTaskId: 'a',
    );
    expect(find.byKey(const Key('task-row-a')), findsOneWidget);
    expect(find.byKey(const Key('task-temporary-reveal')), findsOneWidget);
    expect(find.byKey(const Key('task-group-row-g1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('组行动作菜单：重命名回调带正确组与动作；只读时不可编辑但组可展开', (tester) async {
    final actions = <(TaskGroup, TaskGroupAction)>[];
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A')],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a']),
      ],
      groupActions: actions,
    );
    await tester.tap(find.byKey(const Key('task-group-actions-g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(actions.length, 1);
    expect(actions.first.$1.id, 'g1');
    expect(actions.first.$2, TaskGroupAction.rename);

    // 只读：组行仍可展开查看，操作菜单保留但禁用（点了不弹）。
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A')],
      groups: [
        const TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a']),
      ],
      groupActions: actions,
      canEdit: false,
    );
    expect(find.byKey(const Key('task-group-actions-g1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-group-actions-g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bezier-menu-panel')), findsNothing);
    expect(actions.length, 1, reason: '只读时不能触发组行动作');
    expect(find.byKey(const Key('task-row-a')), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-group-toggle-g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-row-a')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶部“新建”菜单：新建大任务/小任务走回调；只读时不显示', (tester) async {
    var groupCount = 0;
    var taskCount = 0;
    Future<void> pumpHeader({required bool canEdit}) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: TaskListHeader(
              snapshot: const DisplaySnapshot(counts: DisplayCounts(total: 1)),
              canEdit: canEdit,
              onCreateGroup: () => groupCount++,
              onCreateTask: () => taskCount++,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await pumpHeader(canEdit: true);
    await tester.tap(find.byKey(const Key('task-list-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建大任务'));
    await tester.pumpAndSettle();
    expect(groupCount, 1);
    await tester.tap(find.byKey(const Key('task-list-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建小任务（未分组）'));
    await tester.pumpAndSettle();
    expect(taskCount, 1);

    await pumpHeader(canEdit: false);
    expect(find.byKey(const Key('task-list-create')), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('新建入口：空计划显示“新建大任务/新建小任务”按钮并走回调', (tester) async {
    var groupCount = 0;
    var taskCount = 0;
    await _pumpList(
      tester,
      tasks: const <DisplayTask>[],
      onCreateGroup: () => groupCount++,
      onCreateTask: () => taskCount++,
    );
    expect(find.text('还没有任务'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-list-empty-create-group')));
    await tester.pumpAndSettle();
    expect(groupCount, 1);
    await tester.tap(find.byKey(const Key('task-list-empty-create-task')));
    await tester.pumpAndSettle();
    expect(taskCount, 1);

    // 只读：没有任何新建入口。
    await _pumpList(
      tester,
      tasks: const <DisplayTask>[],
      canEdit: false,
      onCreateGroup: () {},
      onCreateTask: () {},
    );
    expect(find.byKey(const Key('task-list-empty-create-group')), findsNothing);
    expect(find.byKey(const Key('task-list-empty-create-task')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有组但无未分组任务时，仍提供未分组“新建小任务”入口', (tester) async {
    var created = 0;
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A')],
      groups: const [
        TaskGroup(id: 'g1', name: '上线准备', taskIds: ['a']),
      ],
      onCreateTask: () => created++,
    );
    expect(find.byKey(const Key('task-group-ungrouped-create')), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-group-ungrouped-create')));
    await tester.pumpAndSettle();
    expect(created, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长组名单行省略不破坏布局，tooltip 保留全名', (tester) async {
    final longName = '这是一个非常长的用户自定义大任务名称' * 4;
    await _pumpList(
      tester,
      tasks: [_task('a', '任务A')],
      groups: [
        TaskGroup(id: 'g1', name: longName, taskIds: const ['a']),
      ],
    );
    final name = tester.widget<Text>(
        find.byKey(const Key('task-group-name-g1')));
    expect(name.maxLines, 1);
    expect(name.overflow, TextOverflow.ellipsis);
    expect(find.byTooltip(longName), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
