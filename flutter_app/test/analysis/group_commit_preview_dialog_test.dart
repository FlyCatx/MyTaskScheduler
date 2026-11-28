// 0.5.1 任务 02：AI 候选组提交前预览对话框的交互测试。
//
// 覆盖：默认“保留原归属”确认、取消不提交、逐项“采用 AI 建议”勾选、
// 冲突项展示旧组→建议组、界面不泄露系统提示词/协议文本。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/analysis/candidate_groups.dart';
import 'package:taskscheduler_flutter/src/state/analysis/group_preview_presenter.dart';
import 'package:taskscheduler_flutter/src/state/task_groups.dart';
import 'package:taskscheduler_flutter/src/ui/analysis/group_commit_preview_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

CandidateGroupPreview _preview() => const CandidateGroupPreview(
      proposals: <TaskGroupProposal>[
        TaskGroupProposal(name: '写作阶段', modelTaskIds: <String>['T1']),
        TaskGroupProposal(name: '发布阶段', modelTaskIds: <String>['T2']),
      ],
      proposedGroups: <TaskGroup>[
        TaskGroup(id: 'grp-new-1', name: '写作阶段', taskIds: <String>['s1']),
        TaskGroup(id: 'grp-new-2', name: '发布阶段', taskIds: <String>['s2']),
      ],
      baseGroups: <TaskGroup>[
        TaskGroup(id: 'grp-old', name: '旧组', taskIds: <String>['s1']),
      ],
      conflicts: <CandidateGroupConflict>[
        CandidateGroupConflict(
          taskId: 's1',
          taskModelId: 'T1',
          currentGroupId: 'grp-old',
          currentGroupName: '旧组',
          proposedGroupName: '写作阶段',
          userOwned: true,
          sameGroupName: false,
        ),
      ],
      unmappedModelIds: <String>['T9'],
      skippedProposals: <String>['空组（无有效成员）'],
      newTaskModelIds: <String>['T2'],
    );

Future<void> _open(
  WidgetTester tester,
  void Function(GroupCommitDecision?) onResult,
) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            final result = await GroupCommitPreviewDialog.show(
              context,
              preview: _preview(),
              taskNamesByModelId: const <String, String>{
                'T1': '完成初稿',
                'T2': '发布',
              },
              taskNamesByStableId: const <String, String>{'s1': '完成初稿'},
            );
            onResult(result);
          },
          child: const Text('打开预览'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('打开预览'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认保留原归属：确认返回 applyAi=true 且无逐项采用', (tester) async {
    GroupCommitDecision? result;
    await _open(tester, (r) => result = r);

    expect(find.byKey(const Key('group-commit-preview')), findsOneWidget);
    // 标题精确、无绿框整句、无内部 task- ID。
    expect(find.text('确认 AI 建议的任务分组'), findsOneWidget);
    expect(find.textContaining('分组只改变展示与汇总'), findsNothing);
    expect(find.textContaining('task-'), findsNothing);
    // 大任务名称一行，其下逐行显示小任务实际名称。
    expect(find.text('写作阶段'), findsOneWidget);
    expect(find.text('发布阶段'), findsOneWidget);
    expect(find.text('· 完成初稿'), findsOneWidget);
    expect(find.text('· 发布'), findsOneWidget);
    expect(find.textContaining('旧组 → 写作阶段'), findsOneWidget);
    expect(find.textContaining('人工归属'), findsWidgets);
    // 未映射/空组提示存在。
    expect(find.byKey(const Key('group-preview-unmapped')), findsOneWidget);
    expect(find.byKey(const Key('group-preview-skipped')), findsOneWidget);
    // 不泄露系统提示词/协议文本。
    expect(find.textContaining('schema_version'), findsNothing);
    expect(find.textContaining('system'), findsNothing);

    await tester.tap(find.byKey(const Key('group-preview-confirm')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.cancelled, isFalse);
    expect(result!.applyAi, isTrue);
    expect(result!.acceptedTaskIds, isEmpty);
  });

  testWidgets('取消不提交：返回 cancelled', (tester) async {
    GroupCommitDecision? result;
    await _open(tester, (r) => result = r);

    await tester.tap(find.byKey(const Key('group-preview-cancel')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.cancelled, isTrue);
    expect(result!.applyAi, isFalse);
  });

  testWidgets('逐项勾选采用 AI 建议：acceptedTaskIds 精确表达', (tester) async {
    GroupCommitDecision? result;
    await _open(tester, (r) => result = r);

    await tester.tap(find.byKey(const Key('group-preview-conflict-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('group-preview-confirm')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.cancelled, isFalse);
    expect(result!.acceptedTaskIds, <String>{'s1'});
  });

  group('提交接缝对话框（TaskGroupCommitPreview，稳定任务 ID）', () {
    Future<void> openDecision(
      WidgetTester tester,
      TaskGroupCommitPreview preview,
      void Function(bool?) onResult,
    ) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final result = await showTaskGroupCommitDecision(
                  context,
                  preview,
                  taskNamesById: const <String, String>{
                    's1': '完成初稿',
                    's2': '发布',
                  },
                );
                onResult(result);
              },
              child: const Text('打开确认'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
    }

    testWidgets('无组表变化时不弹窗，直接返回 true（保持既有直接提交）', (tester) async {
      bool? result;
      const groups = <TaskGroup>[
        TaskGroup(id: 'grp-1', name: '旧组', taskIds: <String>['s1']),
      ];
      await openDecision(
        tester,
        const TaskGroupCommitPreview(
          groups: groups,
          sources: <String, String>{'s1': 'user'},
          baseGroups: groups,
        ),
        (r) => result = r,
      );
      expect(find.byKey(const Key('group-commit-decision')), findsNothing);
      expect(result, isTrue);
    });

    testWidgets('有变化时展示建议组与拟调整归属；保留返回 false、采用返回 true', (tester) async {
      bool? result;
      await openDecision(
        tester,
        const TaskGroupCommitPreview(
          groups: <TaskGroup>[
            TaskGroup(id: 'grp-new', name: '写作阶段', taskIds: <String>['s1']),
            TaskGroup(id: 'grp-new2', name: '发布阶段', taskIds: <String>['s2']),
          ],
          sources: <String, String>{'s1': 'user', 's2': 'ai'},
          baseGroups: <TaskGroup>[
            TaskGroup(id: 'grp-old', name: '旧组', taskIds: <String>['s1']),
          ],
          unmappedModelIds: <String>['T9'],
          skippedProposals: <String>['空组（无有效成员）'],
        ),
        (r) => result = r,
      );
      expect(find.byKey(const Key('group-commit-decision')), findsOneWidget);
      expect(find.text('确认 AI 建议的任务分组'), findsOneWidget);
      expect(find.textContaining('分组只改变展示与汇总'), findsNothing);
      expect(find.textContaining('task-'), findsNothing);
      expect(find.text('写作阶段'), findsOneWidget);
      expect(find.text('发布阶段'), findsOneWidget);
      expect(find.text('· 完成初稿'), findsOneWidget);
      expect(find.text('· 发布'), findsOneWidget);
      expect(find.textContaining('当前「旧组」'), findsOneWidget);
      expect(find.textContaining('AI 建议「写作阶段」'), findsOneWidget);
      expect(find.textContaining('人工归属'), findsWidgets);
      expect(find.byKey(const Key('group-commit-unmapped')), findsOneWidget);
      expect(find.byKey(const Key('group-commit-skipped')), findsOneWidget);
      // 不泄露提示词/协议文本。
      expect(find.textContaining('schema_version'), findsNothing);

      await tester.tap(find.byKey(const Key('group-commit-keep')));
      await tester.pumpAndSettle();
      expect(result, isFalse);

      // 再打开一次，验证“采用 AI 建议”返回 true。
      result = null;
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('group-commit-decision')), findsOneWidget);
      await tester.tap(find.byKey(const Key('group-commit-apply')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('决策对象对话框（groupCommitDecisionHook）', () {
    Future<void> openRichDecision(
      WidgetTester tester,
      TaskGroupCommitPreview preview,
      void Function(TaskGroupCommitDecision?) onResult, {
      Map<String, String> taskNamesById = const <String, String>{
        's1': '完成初稿',
        's2': '发布',
      },
    }) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final result = await showTaskGroupDecisionDialog(
                  context,
                  preview,
                  taskNamesById: taskNamesById,
                );
                onResult(result);
              },
              child: const Text('打开决策'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开决策'));
      await tester.pumpAndSettle();
    }

    TaskGroupCommitPreview richPreview() => const TaskGroupCommitPreview(
          groups: <TaskGroup>[],
          sources: <String, String>{'s1': 'user', 's2': 'ai'},
          baseGroups: <TaskGroup>[
            TaskGroup(id: 'grp-old', name: '旧组', taskIds: <String>['s1']),
            TaskGroup(id: 'grp-old2', name: '旧组二', taskIds: <String>['s2']),
          ],
          proposals: <TaskGroupProposal>[
            TaskGroupProposal(name: '写作阶段', modelTaskIds: <String>['T1']),
            TaskGroupProposal(name: '发布阶段', modelTaskIds: <String>['T2']),
          ],
          modelIdToStableId: <String, String>{'T1': 's1', 'T2': 's2'},
        );

    testWidgets('无候选组时不弹窗，直接返回默认决策（新任务按建议分组）', (tester) async {
      TaskGroupCommitDecision? result;
      var reported = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showTaskGroupDecisionDialog(
                  context,
                  const TaskGroupCommitPreview(
                    groups: <TaskGroup>[],
                    sources: <String, String>{},
                    baseGroups: <TaskGroup>[],
                  ),
                );
                reported = true;
              },
              child: const Text('打开决策'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开决策'));
      await tester.pumpAndSettle();
      expect(reported, isTrue);
      expect(result, isNotNull);
      expect(result!.adoptAiGroups, isTrue);
      expect(result!.acceptedRegroupTaskIds, isEmpty);
      expect(find.byKey(const Key('group-decision-dialog')), findsNothing);
    });

    testWidgets('默认保留原归属；勾选逐项调整；取消=不采用 AI 分组', (tester) async {
      TaskGroupCommitDecision? result;
      await openRichDecision(tester, richPreview(), (r) => result = r);

      expect(find.byKey(const Key('group-decision-dialog')), findsOneWidget);
      expect(find.text('确认 AI 建议的任务分组'), findsOneWidget);
      expect(find.textContaining('分组只改变展示与汇总'), findsNothing);
      expect(find.textContaining('task-'), findsNothing);
      expect(find.text('写作阶段'), findsOneWidget);
      expect(find.text('· 完成初稿'), findsOneWidget);
      expect(find.text('发布阶段'), findsOneWidget);
      expect(find.text('· 发布'), findsOneWidget);
      expect(find.textContaining('旧组 → 写作阶段'), findsOneWidget);

      // 默认（不勾选）→ 采用 AI 分组但保留既有归属。
      await tester.tap(find.byKey(const Key('group-decision-confirm')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.adoptAiGroups, isTrue);
      expect(result!.regroupExisting, isFalse);
      expect(result!.acceptedRegroupTaskIds, isEmpty);

      // 再打开：勾选 s1 → 逐项调整。
      result = null;
      await tester.tap(find.text('打开决策'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-decision-conflict-s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-decision-confirm')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.acceptedRegroupTaskIds, <String>{'s1'});
      expect(result!.regroupExisting, isFalse);

      // 再打开：勾选“调整全部冲突归属” → regroupExisting。
      result = null;
      await tester.tap(find.text('打开决策'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-decision-regroup-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-decision-confirm')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.regroupExisting, isTrue);
      expect(result!.acceptedRegroupTaskIds, isEmpty);

      // 取消 = null（不采用 AI 分组）。
      result = const TaskGroupCommitDecision();
      await tester.tap(find.text('打开决策'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-decision-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('两组/未落库任务/长名称/同名不同 ID：按 ID 显示真实名称与建议顺序',
        (tester) async {
      TaskGroupCommitDecision? result;
      const preview = TaskGroupCommitPreview(
        groups: <TaskGroup>[],
        sources: <String, String>{},
        baseGroups: <TaskGroup>[],
        proposals: <TaskGroupProposal>[
          TaskGroupProposal(
              name: '项目顶层设计与治理', modelTaskIds: <String>['T1', 'T2']),
          TaskGroupProposal(
              name: '协同平台与执行落地',
              modelTaskIds: <String>['T3', 'T4', 'T5']),
        ],
        modelIdToStableId: <String, String>{
          'T1': 's1',
          'T2': 's2',
          'T3': 's3',
          'T4': 's4',
          // T5 未映射
        },
      );
      await openRichDecision(
        tester,
        preview,
        (r) => result = r,
        taskNamesById: const <String, String>{
          // 本轮 reconcile 后、尚未提交的新任务名称（按稳定 ID 关联）。
          's1': '需求分析与范围定义（这是一个很长的任务名称，用于验证完整显示）',
          's2': '架构评审',
          's3': '前端开发',
          's4': '前端开发', // 同名不同 ID
        },
      );
      expect(find.byKey(const Key('group-decision-dialog')), findsOneWidget);
      expect(find.text('确认 AI 建议的任务分组'), findsOneWidget);
      // 大任务按建议顺序，其下逐行显示真实小任务名称。
      expect(find.text('项目顶层设计与治理'), findsOneWidget);
      expect(find.text('· 需求分析与范围定义（这是一个很长的任务名称，用于验证完整显示）'),
          findsOneWidget);
      expect(find.text('· 架构评审'), findsOneWidget);
      expect(find.text('协同平台与执行落地'), findsOneWidget);
      expect(find.text('· 前端开发'), findsNWidgets(2)); // 同名不同 ID 各自显示
      // 未映射成员给明确缺失提示；全程无内部 ID、无绿框整句。
      expect(find.text('· $kGroupMemberUnmapped'), findsOneWidget);
      expect(find.textContaining('task-'), findsNothing);
      expect(find.textContaining('分组只改变展示与汇总'), findsNothing);
      // 顺序：同组内按 proposals.modelTaskIds 顺序（长名任务在前）。
      final memberTexts = tester
          .widgetList<Text>(find.byKey(const Key('group-decision-member-1-0')))
          .map((t) => t.data)
          .toList();
      expect(memberTexts.single, contains('前端开发'));

      await tester.tap(find.byKey(const Key('group-decision-confirm')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.adoptAiGroups, isTrue);
    });
  });
}
