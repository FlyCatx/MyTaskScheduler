// 0.5.1 任务 02：AI 候选组的纯逻辑测试（普通分析与分块分析共用）。
//
// 覆盖：三种成员键兼容、空名/空组、非法引用进未分组、同名不合并、
// 人工归属冲突与“保留原归属/采用 AI 建议”两种确认结果、跨组依赖不受影响。

import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/analysis/candidate_groups.dart';
import 'package:taskscheduler_flutter/src/state/analysis/group_preview_presenter.dart';
import 'package:taskscheduler_flutter/src/state/task_groups.dart';

Map<String, dynamic> _plan(List<Map<String, dynamic>> groups) =>
    <String, dynamic>{'summary': '测试', 'groups': groups};

String? _groupOf(List<TaskGroup> groups, String taskId) {
  for (final group in groups) {
    if (group.taskIds.contains(taskId)) return group.id;
  }
  return null;
}

void main() {
  group('groupProposalsFromPlan', () {
    test('兼容 taskIds / task_ids / members 三种成员键，并去重成员', () {
      final proposals = groupProposalsFromPlan(_plan(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': '准备阶段',
          'taskIds': <String>['T1', 'T1'],
        },
        <String, dynamic>{
          'id': 'G2',
          'name': '实施阶段',
          'task_ids': <String>['T2'],
        },
        <String, dynamic>{
          'id': 'G3',
          'name': '收尾阶段',
          'members': <String>['T3'],
        },
      ]));
      expect(proposals, hasLength(3));
      expect(proposals[0].name, '准备阶段');
      expect(proposals[0].modelTaskIds, <String>['T1']);
      expect(proposals[1].modelTaskIds, <String>['T2']);
      expect(proposals[2].modelTaskIds, <String>['T3']);
    });

    test('空名/非数组/缺成员被安全忽略（不创建空名组）', () {
      final plan = <String, dynamic>{
        'groups': <dynamic>[
          <String, dynamic>{'id': 'G1', 'name': '   ', 'taskIds': <String>['T1']},
          'garbage',
          <String, dynamic>{'id': 'G2', 'name': '只有名字'},
        ],
      };
      expect(groupProposalsFromPlan(plan), hasLength(1));
      expect(groupProposalsFromPlan(<String, dynamic>{'groups': 'x'}), isEmpty);
      expect(groupProposalsFromPlan(<String, dynamic>{}), isEmpty);
    });
  });

  group('inspectCandidateGroups', () {
    List<TaskGroup> base() => <TaskGroup>[
          const TaskGroup(
              id: 'grp-1', name: '旧组', order: 0, taskIds: <String>['s1']),
        ];

    test('人工归属冲突被列出；新任务不产生冲突；未映射成员进未分组', () {
      final preview = inspectCandidateGroups(
        plan: _plan(<Map<String, dynamic>>[
          <String, dynamic>{'name': '旧组', 'taskIds': <String>['T1']},
          <String, dynamic>{'name': '新组', 'taskIds': <String>['T2', 'T9']},
        ]),
        modelIdToStableId: const <String, String>{'T1': 's1', 'T2': 's2'},
        baseGroups: base(),
        liveTaskIds: const <String>['s1', 's2'],
        baseSources: const <String, String>{'s1': 'user'},
      );
      expect(preview.conflicts, hasLength(1));
      final conflict = preview.conflicts.single;
      expect(conflict.taskId, 's1');
      expect(conflict.currentGroupId, 'grp-1');
      expect(conflict.currentGroupName, '旧组');
      expect(conflict.proposedGroupName, '旧组');
      expect(conflict.userOwned, isTrue);
      expect(conflict.sameGroupName, isTrue);
      expect(preview.newTaskModelIds, <String>['T2']);
      expect(preview.unmappedModelIds, contains('T9'));
      expect(preview.hasConflicts, isTrue);
      expect(preview.requiresConfirmation, isTrue);
      // “全部采用 AI 建议”会生成新稳定组 ID，不合并同名组。
      final ids = preview.proposedGroups.map((g) => g.id).toList();
      expect(ids, everyElement(startsWith('grp-')));
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('同名候选组不按标题合并：两个同名的独立组', () {
      final preview = inspectCandidateGroups(
        plan: _plan(<Map<String, dynamic>>[
          <String, dynamic>{'name': '阶段', 'taskIds': <String>['T1']},
          <String, dynamic>{'name': '阶段', 'taskIds': <String>['T2']},
        ]),
        modelIdToStableId: const <String, String>{'T1': 's1', 'T2': 's2'},
        baseGroups: const <TaskGroup>[],
        liveTaskIds: const <String>['s1', 's2'],
      );
      expect(preview.proposedGroups, hasLength(2));
      expect(preview.proposedGroups[0].name, '阶段');
      expect(preview.proposedGroups[1].name, '阶段');
      expect(preview.proposedGroups[0].id,
          isNot(preview.proposedGroups[1].id));
    });

    test('空成员候选组被跳过（不会提交空组）', () {
      final preview = inspectCandidateGroups(
        plan: _plan(<Map<String, dynamic>>[
          <String, dynamic>{'name': '空组', 'taskIds': <String>[]},
        ]),
        modelIdToStableId: const <String, String>{},
        baseGroups: const <TaskGroup>[],
        liveTaskIds: const <String>[],
      );
      expect(preview.skippedProposals, isNotEmpty);
      expect(preview.proposedGroups, isEmpty);
      expect(preview.requiresConfirmation, isFalse);
    });

    test('无候选组时保持直接提交（不要求确认）', () {
      final preview = inspectCandidateGroups(
        plan: <String, dynamic>{'summary': '旧响应'},
        modelIdToStableId: const <String, String>{},
        baseGroups: base(),
        liveTaskIds: const <String>['s1'],
      );
      expect(preview.hasGroups, isFalse);
      expect(preview.requiresConfirmation, isFalse);
      expect(preview.baseGroups.single.taskIds, <String>['s1']);
    });
  });

  group('conflictsBetweenGroupTables', () {
    test('列出拟调整的既有归属并保留人工来源标记', () {
      final conflicts = conflictsBetweenGroupTables(
        baseGroups: const <TaskGroup>[
          TaskGroup(id: 'grp-old', name: '旧组', taskIds: <String>['s1']),
          TaskGroup(id: 'grp-keep', name: '保持组', taskIds: <String>['s3']),
        ],
        proposedGroups: const <TaskGroup>[
          TaskGroup(id: 'grp-new', name: '写作阶段', taskIds: <String>['s1']),
          TaskGroup(id: 'grp-keep', name: '保持组', taskIds: <String>['s3']),
        ],
        sources: const <String, String>{'s1': 'ai', 's3': 'user'},
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single.taskId, 's1');
      expect(conflicts.single.currentGroupName, '旧组');
      expect(conflicts.single.proposedGroupName, '写作阶段');
      expect(conflicts.single.userOwned, isFalse);
    });
  });

  group('conflictsFromCommitPreview（决策接缝用）', () {
    test('用候选任务映射把拟调整的既有归属换算成稳定任务 ID', () {
      const preview = TaskGroupCommitPreview(
        groups: <TaskGroup>[],
        sources: <String, String>{'s1': 'user', 's2': 'ai'},
        baseGroups: <TaskGroup>[
          TaskGroup(id: 'grp-old', name: '旧组', taskIds: <String>['s1']),
          TaskGroup(id: 'grp-old2', name: '旧组二', taskIds: <String>['s2']),
        ],
        proposals: <TaskGroupProposal>[
          TaskGroupProposal(name: '写作阶段', modelTaskIds: <String>['T1']),
          TaskGroupProposal(name: '发布阶段', modelTaskIds: <String>['T2', 'T9']),
        ],
        modelIdToStableId: <String, String>{'T1': 's1', 'T2': 's2'},
      );
      final conflicts = conflictsFromCommitPreview(preview);
      expect(conflicts, hasLength(2));
      expect(conflicts[0].taskId, 's1');
      expect(conflicts[0].proposedGroupName, '写作阶段');
      expect(conflicts[0].userOwned, isTrue);
      expect(conflicts[1].userOwned, isFalse);
      // 未映射成员不会产生冲突（进未分组）。
      expect(conflicts.map((c) => c.taskId), isNot(contains('T9')));

      final groups = commitPreviewGroups(preview);
      expect(groups, hasLength(2));
      expect(groups[0].name, '写作阶段');
      expect(groups[0].taskIds, <String>['s1']);
      expect(groups[1].taskIds, <String>['s2']);
    });
  });

  group('groupTablesEquivalent（无变化时不打扰用户）', () {
    test('相同归属（顺序不同）视为等价；归属变化/组名变化视为不同', () {
      const a = <TaskGroup>[
        TaskGroup(id: 'grp-1', name: '组一', taskIds: <String>['s1']),
        TaskGroup(id: 'grp-2', name: '组二', taskIds: <String>['s2']),
      ];
      const b = <TaskGroup>[
        TaskGroup(id: 'grp-2', name: '组二', taskIds: <String>['s2']),
        TaskGroup(id: 'grp-1', name: '组一', taskIds: <String>['s1']),
      ];
      expect(groupTablesEquivalent(a, b), isTrue);
      expect(
        groupTablesEquivalent(a, const <TaskGroup>[
          TaskGroup(id: 'grp-1', name: '组一', taskIds: <String>['s2']),
        ]),
        isFalse,
      );
      expect(
        groupTablesEquivalent(a, const <TaskGroup>[
          TaskGroup(id: 'grp-1', name: '改名', taskIds: <String>['s1']),
          TaskGroup(id: 'grp-2', name: '组二', taskIds: <String>['s2']),
        ]),
        isFalse,
      );
      expect(groupTablesEquivalent(const <TaskGroup>[], const <TaskGroup>[]),
          isTrue);
    });
  });

  group('group_preview_presenter（真实任务名称解析）', () {
    const mapping = <String, String>{
      'T1': 's1',
      'T2': 's2',
      'T3': 's3',
      'T4': 's4',
      // T5 未映射 → 明确提示，不能显示 ID。
    };
    const names = <String, String>{
      's1': '需求分析与范围定义（这是一个很长的任务名称，用于验证换行与完整显示）',
      's2': '架构评审',
      's3': '前端开发',
      's4': '前端开发', // 同名不同 ID：按 ID 各自归属
    };

    test('按建议顺序解析两组、长名称、同名不同 ID；无内部 ID', () {
      final rows = buildTaskGroupPreviewRows(
        proposals: const <TaskGroupProposal>[
          TaskGroupProposal(
              name: '项目顶层设计与治理', modelTaskIds: <String>['T1', 'T2']),
          TaskGroupProposal(
              name: '协同平台与执行落地',
              modelTaskIds: <String>['T3', 'T4', 'T5']),
        ],
        modelIdToStableId: mapping,
        taskNamesById: names,
      );
      expect(rows, hasLength(2));
      expect(rows[0].groupName, '项目顶层设计与治理');
      expect(rows[0].members.map((m) => m.text), <String>[
        '需求分析与范围定义（这是一个很长的任务名称，用于验证换行与完整显示）',
        '架构评审',
      ]);
      expect(rows[1].members[0].text, '前端开发');
      expect(rows[1].members[1].text, '前端开发');
      expect(rows[1].members[2].resolved, isFalse);
      expect(rows[1].members[2].text, kGroupMemberUnmapped);
      for (final row in rows) {
        expect(containsInternalTaskId(row.groupName), isFalse);
        for (final member in row.members) {
          expect(containsInternalTaskId(member.text), isFalse);
        }
      }
      expect(rows[1].hasUnresolvedMembers, isTrue);
    });

    test('已映射但名称缺失 → 明确缺失提示（不是 ID）', () {
      final rows = buildTaskGroupPreviewRows(
        proposals: const <TaskGroupProposal>[
          TaskGroupProposal(name: '组 A', modelTaskIds: <String>['T2']),
        ],
        modelIdToStableId: mapping,
        taskNamesById: const <String, String>{},
      );
      expect(rows.single.members.single.resolved, isFalse);
      expect(rows.single.members.single.text, kGroupMemberNameMissing);
      expect(containsInternalTaskId(rows.single.members.single.text), isFalse);
    });

    test('旧契约没有 taskNamesById 时用 fallback；展示名不回退内部 ID', () {
      const preview = TaskGroupCommitPreview(
        groups: <TaskGroup>[],
        sources: <String, String>{},
        baseGroups: <TaskGroup>[],
      );
      final merged = taskNamesFromCommitPreview(
        preview,
        fallback: const <String, String>{'s1': '回退名称'},
      );
      expect(merged['s1'], '回退名称');
      expect(displayTaskNameOrMissing('s1', merged), '回退名称');
      expect(displayTaskNameOrMissing('s9', merged), kGroupMemberNameMissing);
      expect(containsInternalTaskId('task-abc'), isTrue);
      expect(containsInternalTaskId('draft-task-1'), isTrue);
      expect(containsInternalTaskId('正常任务名'), isFalse);
    });
  });

  group('resolveConfirmedGroups', () {
    final base = <TaskGroup>[
      const TaskGroup(
          id: 'grp-1', name: '旧组', order: 0, taskIds: <String>['s1']),
    ];
    final plan = _plan(<Map<String, dynamic>>[
      <String, dynamic>{'name': '旧组', 'taskIds': <String>['T1']},
      <String, dynamic>{'name': '新组', 'taskIds': <String>['T2']},
    ]);
    const mapping = <String, String>{'T1': 's1', 'T2': 's2'};

    test('默认保留原归属：已归属任务不被移动，新任务进入新组', () {
      final groups = resolveConfirmedGroups(
        baseGroups: base,
        proposals: groupProposalsFromPlan(plan),
        modelIdToStableId: mapping,
        liveTaskIds: const <String>['s1', 's2'],
        baseSources: const <String, String>{'s1': 'user'},
      );
      expect(_groupOf(groups, 's1'), 'grp-1');
      expect(_groupOf(groups, 's2'), isNotNull);
      expect(_groupOf(groups, 's2'), isNot('grp-1'));
    });

    test('用户确认采用 AI 建议：只移动被勾选任务的归属，旧组 ID 保留', () {
      final groups = resolveConfirmedGroups(
        baseGroups: base,
        proposals: groupProposalsFromPlan(plan),
        modelIdToStableId: mapping,
        liveTaskIds: const <String>['s1', 's2'],
        baseSources: const <String, String>{'s1': 'user'},
        acceptedRegroupTaskIds: const <String>{'s1'},
      );
      expect(_groupOf(groups, 's1'), isNotNull);
      expect(_groupOf(groups, 's1'), isNot('grp-1'));
      // 旧组仍在（允许空组），组 ID/名称不变。
      expect(groups.map((g) => g.id), contains('grp-1'));
      expect(groups.firstWhere((g) => g.id == 'grp-1').name, '旧组');
    });

    test('跨组依赖不受分组影响（依赖在任务字段里，本函数不改）', () {
      final groups = resolveConfirmedGroups(
        baseGroups: const <TaskGroup>[],
        proposals: <TaskGroupProposal>[
          const TaskGroupProposal(name: '组 A', modelTaskIds: <String>['T1']),
          const TaskGroupProposal(name: '组 B', modelTaskIds: <String>['T2']),
        ],
        modelIdToStableId: const <String, String>{'T1': 's1', 'T2': 's2'},
        liveTaskIds: const <String>['s1', 's2'],
      );
      expect(_groupOf(groups, 's1'), isNot(_groupOf(groups, 's2')));
      // 两个组各自独立，不存在跨组依赖被改写的问题（依赖不在组表里）。
      expect(groups, hasLength(2));
      expect(groups.every((g) => g.taskIds.length == 1), isTrue);
    });
  });
}
