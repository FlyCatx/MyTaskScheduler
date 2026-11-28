// 0.5.1 任务 03：大任务（组）管理对话框与组行操作菜单的 widget 测试。
//
// 覆盖：新建/重命名名称校验（空、同名）、连续提交只调用一次、保存失败保持打开可
// 重试、删除组的三种选择（取消/保留小任务/连同删除）与失败恢复、组行动作的键盘
// 操作与只读禁用。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/ui/task_group_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

Future<void> _pumpHost(
  WidgetTester tester,
  Future<void> Function(BuildContext context) onOpen,
) async {
  TsColors.apply(Brightness.light);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            key: const Key('open-dialog'),
            onPressed: () => onOpen(context),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('open-dialog')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('新建大任务：空名称/超长就地报错；组名允许同名（按稳定 ID 区分）', (tester) async {
    var calls = 0;
    String? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupNameDialog(
        context,
        title: '新建大任务',
        confirmLabel: '创建',
        onSubmit: (name) async {
          calls++;
          return null;
        },
      );
    });
    expect(find.byKey(const Key('task-group-name-dialog')), findsOneWidget);

    // 空名称：就地报错，不调用保存。
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(find.text('大任务名称不能为空'), findsOneWidget);
    expect(calls, 0);

    // 超过契约上限（60 字符）：就地报错，不调用保存。
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '组' * 61);
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(find.text('大任务名称不能超过 60 个字符'), findsOneWidget);
    expect(calls, 0);

    // 同名允许：契约用稳定组 ID 区分同名组，提交应成功。
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '上线准备');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(result, '上线准备');
    expect(find.byKey(const Key('task-group-name-dialog')), findsNothing);
  });

  testWidgets('新建大任务：连续点击/回车只提交一次', (tester) async {
    var calls = 0;
    await _pumpHost(tester, (context) async {
      await showTaskGroupNameDialog(
        context,
        title: '新建大任务',
        confirmLabel: '创建',
        onSubmit: (name) async {
          calls++;
          // 模拟一次慢保存：返回前界面应保持“保存中…”且不可再次提交。
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return null;
        },
      );
    });
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '用户组');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pump(); // 进入保存中，尚未完成
    expect(find.text('保存中…'), findsOneWidget);
    // 保存中再次点击/回车不应重复提交。
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.byKey(const Key('task-group-name-dialog')), findsNothing);
  });

  testWidgets('保存失败：对话框保持打开、显示原因、可重试成功', (tester) async {
    var attempt = 0;
    String? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupNameDialog(
        context,
        title: '新建大任务',
        confirmLabel: '创建',
        onSubmit: (name) async {
          attempt++;
          return attempt == 1 ? '写入失败：计划未被修改' : null;
        },
      );
    });
    await tester.enterText(
        find.byKey(const Key('task-group-name-field')), '用户组');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(attempt, 1);
    expect(find.text('写入失败：计划未被修改'), findsOneWidget);
    expect(find.byKey(const Key('task-group-name-dialog')), findsOneWidget);
    expect(result, isNull);

    // 重试：成功后关闭并返回名称。
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(attempt, 2);
    expect(result, '用户组');
    expect(find.byKey(const Key('task-group-name-dialog')), findsNothing);
  });

  testWidgets('重命名大任务：预填当前名称，空名称阻止保存', (tester) async {
    String? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupNameDialog(
        context,
        title: '重命名大任务',
        confirmLabel: '保存',
        initialName: '上线准备',
        onSubmit: (name) async => null,
      );
    });
    final field = tester.widget<TextField>(
        find.byKey(const Key('task-group-name-field')));
    expect(field.controller!.text, '上线准备');
    await tester.enterText(find.byKey(const Key('task-group-name-field')), '  ');
    await tester.tap(find.byKey(const Key('task-group-name-submit')));
    await tester.pumpAndSettle();
    expect(find.text('大任务名称不能为空'), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('删除组：显示影响数量，取消不删除', (tester) async {
    var calls = 0;
    TaskGroupDeleteChoice? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupDeleteDialog(
        context,
        groupName: '上线准备',
        taskCount: 3,
        onDelete: (mode) async {
          calls++;
          return null;
        },
      );
    });
    expect(find.byKey(const Key('task-group-delete-dialog')), findsOneWidget);
    expect(find.text('该大任务下有 3 个小任务。'), findsOneWidget);
    expect(find.text('"上线准备"'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-group-delete-cancel')));
    await tester.pumpAndSettle();
    expect(result, TaskGroupDeleteChoice.cancel);
    expect(calls, 0);
    expect(find.byKey(const Key('task-group-delete-dialog')), findsNothing);
  });

  testWidgets('删除组：保留小任务与连同删除分别返回对应模式', (tester) async {
    TaskGroupDeleteChoice? result;
    Future<void> open() async {
      await _pumpHost(tester, (context) async {
        result = await showTaskGroupDeleteDialog(
          context,
          groupName: '上线准备',
          taskCount: 2,
          onDelete: (mode) async => null,
        );
      });
    }

    await open();
    await tester.tap(find.byKey(const Key('task-group-delete-keep')));
    await tester.pumpAndSettle();
    expect(result, TaskGroupDeleteChoice.keepTasks);

    result = null;
    await open();
    await tester.tap(find.byKey(const Key('task-group-delete-with-tasks')));
    await tester.pumpAndSettle();
    expect(result, TaskGroupDeleteChoice.deleteTasks);
  });

  testWidgets('删除组：写入失败不关窗、显示原因、可重试；空组文案正确', (tester) async {
    var attempt = 0;
    TaskGroupDeleteChoice? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupDeleteDialog(
        context,
        groupName: '空组',
        taskCount: 0,
        onDelete: (mode) async {
          attempt++;
          return attempt == 1 ? '组内任务存在执行记录，已阻止删除' : null;
        },
      );
    });
    expect(find.text('该大任务下暂无小任务。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-group-delete-with-tasks')));
    await tester.pumpAndSettle();
    expect(attempt, 1);
    expect(find.text('组内任务存在执行记录，已阻止删除'), findsOneWidget);
    expect(find.byKey(const Key('task-group-delete-dialog')), findsOneWidget);
    expect(result, isNull);

    // 失败后重试：成功后关闭并返回模式。
    await tester.tap(find.byKey(const Key('task-group-delete-with-tasks')));
    await tester.pumpAndSettle();
    expect(attempt, 2);
    expect(result, TaskGroupDeleteChoice.deleteTasks);
  });

  testWidgets('删除组：保护原因就地展示，“连同删除”禁用但“保留小任务”仍可用',
      (tester) async {
    TaskGroupDeleteChoice? result;
    var calls = 0;
    await _pumpHost(tester, (context) async {
      result = await showTaskGroupDeleteDialog(
        context,
        groupName: '上线准备',
        taskCount: 2,
        blockedReason: '仍有 1 个组外任务依赖这些任务，不能连同小任务删除',
        canDeleteWithTasks: false,
        onDelete: (mode) async {
          calls++;
          return null;
        },
      );
    });
    expect(find.byKey(const Key('task-group-delete-blocked')), findsOneWidget);
    expect(find.textContaining('仍有 1 个组外任务依赖'), findsOneWidget);
    // 连同删除被禁用：点击不会调用 onDelete。
    await tester.tap(find.byKey(const Key('task-group-delete-with-tasks')));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.byKey(const Key('task-group-delete-dialog')), findsOneWidget);
    // 保留小任务仍可执行（只解除关系，受依赖/执行记录保护的是“连同删除”）。
    await tester.tap(find.byKey(const Key('task-group-delete-keep')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(result, TaskGroupDeleteChoice.keepTasks);
    expect(tester.takeException(), isNull);
  });

  testWidgets('组行动作菜单：键盘 ↓ + Enter 可选中，只读时不可打开', (tester) async {
    TaskGroupAction? picked;
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: Center(
          child: TaskGroupActionMenu(onAction: (action) => picked = action),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('task-group-actions-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bezier-menu-panel')), findsOneWidget);
    // 初始高亮“新建子任务”，↓ 移到“重命名”，Enter 选中。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, TaskGroupAction.rename);

    // 只读：点击不弹出菜单。
    picked = null;
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: Center(
          child: TaskGroupActionMenu(
            canEdit: false,
            onAction: (action) => picked = action,
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('task-group-actions-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bezier-menu-panel')), findsNothing);
    expect(picked, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('新建小任务：显示目标组；空名称/非法工时/非法截止就地报错', (tester) async {
    var calls = 0;
    TaskCreateDraft? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskCreateDialog(
        context,
        groupName: '上线准备',
        onSubmit: (draft) async {
          calls++;
          return null;
        },
      );
    });
    expect(find.byKey(const Key('task-create-dialog')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('task-create-group'))).data,
      contains('上线准备'),
    );

    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(find.text('任务名称不能为空'), findsOneWidget);
    expect(calls, 0);

    await tester.enterText(
        find.byKey(const Key('task-create-name')), '写上线公告');
    await tester.enterText(find.byKey(const Key('task-create-hours')), '-1');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(find.text('预计工时必须是正数，或留空表示“待确认”'), findsOneWidget);
    expect(calls, 0);

    await tester.enterText(find.byKey(const Key('task-create-hours')), '2');
    await tester.enterText(
        find.byKey(const Key('task-create-deadline')), '2026-13-40');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(find.text('截止日期必须是有效的 YYYY-MM-DD'), findsOneWidget);
    expect(calls, 0);
    expect(result, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('新建小任务：合法提交返回草稿；失败保持打开可重试；连续点击只提交一次',
      (tester) async {
    var attempt = 0;
    TaskCreateDraft? result;
    await _pumpHost(tester, (context) async {
      result = await showTaskCreateDialog(
        context,
        onSubmit: (draft) async {
          attempt++;
          return attempt == 1 ? '计划写入失败，未创建任务' : null;
        },
      );
    });
    // 未分组入口提示“未分组”。
    expect(
      tester.widget<Text>(find.byKey(const Key('task-create-group'))).data,
      contains('未分组'),
    );
    await tester.enterText(
        find.byKey(const Key('task-create-name')), '  写上线公告  ');
    await tester.enterText(find.byKey(const Key('task-create-hours')), '2');
    await tester.enterText(
        find.byKey(const Key('task-create-deadline')), '2026-12-01');
    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(attempt, 1);
    expect(find.text('计划写入失败，未创建任务'), findsOneWidget);
    expect(find.byKey(const Key('task-create-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('task-create-submit')));
    await tester.pumpAndSettle();
    expect(attempt, 2);
    expect(result, isNotNull);
    expect(result!.name, '写上线公告');
    expect(result!.estimatedHours, 2);
    expect(result!.deadline, '2026-12-01');
    expect(find.byKey(const Key('task-create-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
