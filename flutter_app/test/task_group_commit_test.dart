// 0.5.1 任务 01：commitAnalysisResult 的分组透传（任务 02 共用入口）。
//
// 覆盖：从 result plan JSON 自动解析候选组；候选任务 ID → 稳定任务 ID；默认保留
// 既有归属；allowRegroupExisting 才移动且记 user；confirmGroups 拒绝时只继承基线；
// resolveCommittedGroups 非法时整单拒绝且不写盘。

import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/ffi/native_gateway.dart';
import 'package:taskscheduler_flutter/src/model/session.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/app_controller.dart';
import 'package:taskscheduler_flutter/src/state/commit_gate.dart';
import 'package:taskscheduler_flutter/src/state/task_groups.dart';

import 'support/test_support.dart';

AnalyzeOutcome _outcome(List<Map<String, dynamic>> tasks,
        {List<Map<String, dynamic>> groups = const []}) =>
    AnalyzeOutcome(
      ok: true,
      plan: <String, dynamic>{
        'tasks': tasks,
        'notes': <dynamic>[],
        if (groups.isNotEmpty) 'groups': groups,
      },
      elapsedMs: 1,
      httpStatus: 200,
    );

final List<Map<String, dynamic>> _twoTasks = <Map<String, dynamic>>[
  <String, dynamic>{'id': 'm1', 'name': '整理实验要求', 'estimatedHours': 0.5},
  <String, dynamic>{'id': 'm2', 'name': '实现 ListInit', 'estimatedHours': 2},
];

class _Fixture {
  _Fixture(this.store, this.controller, this.ticket, this.version);
  final InMemorySessionRepository store;
  final AppController controller;
  final RequestTicket ticket;
  final PlanVersion version;
}

/// Seeds the 0.5.0 sample plan, puts task-a into a user-owned group, then opens a
/// commit ticket against the resulting current version.
Future<_Fixture> _fixture() async {
  final store = InMemorySessionRepository();
  await seedConversation(store);
  final controller = AppController(engine: FakeScheduleEngine(), store: store);
  await controller.initialize();
  await controller.openConversation('conv-seed');
  final v0 = controller.viewVersion!;
  final applied = await controller.applyTaskGroups(
    groups: <TaskGroup>[
      const TaskGroup(id: 'grp-user', name: '用户组', taskIds: <String>['task-a']),
    ],
    expectedRevision: v0.revision,
  );
  expect(applied.ok, isTrue, reason: applied.message);
  final current = controller.viewVersion!;
  final ticket = controller.gate.begin(
    conversationId: 'conv-seed',
    requestId: 'req-groups',
    baseVersionId: current.id,
    baseRevision: current.revision,
    calendarRevision: 0,
  );
  addTearDown(controller.dispose);
  return _Fixture(store, controller, ticket, current);
}

void main() {
  test('候选组从 result plan JSON 自动解析并按稳定任务 ID 落库', () async {
    final f = await _fixture();
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 新组',
          'taskIds': <String>['m2'],
        },
      ]),
      f.controller.conversation!.draftText,
    );
    expect(result.status, PlanCommitStatus.committed,
        reason: result.message);
    final committed = f.controller.viewVersion!;
    // 基线用户组保留；AI 新组用新的稳定组 ID，候选引用 G1 不落库。
    expect(committed.groups.map((g) => g.name), containsAll(<String>['用户组', 'AI 新组']));
    final aiGroup = committed.groups.firstWhere((g) => g.name == 'AI 新组');
    expect(aiGroup.id, isNot('G1'));
    expect(aiGroup.id.startsWith('grp-'), isTrue);
    final taskB = committed.tasks.firstWhere((t) => t.name == '实现 ListInit');
    expect(aiGroup.taskIds, <String>[taskB.id]);
    expect(committed.groupAssignmentSources[taskB.id], 'ai');
    // 持久化同样带组。
    final persisted = f.store.conversations['conv-seed']!.currentVersion!;
    expect(persisted.groups.map((g) => g.name),
        containsAll(<String>['用户组', 'AI 新组']));
  });

  test('默认保留人工归属：AI 提议改组已有人工归属任务时不移动', () async {
    final f = await _fixture();
    // m1 对应 task-a；它已属于用户组，AI 候选组想把它移走。
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 想接管',
          'taskIds': <String>['m1'],
        },
      ]),
      f.controller.conversation!.draftText,
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    final committed = f.controller.viewVersion!;
    final taskA = committed.tasks.firstWhere((t) => t.name == '整理实验要求');
    expect(taskA.id, 'task-a', reason: '稳定任务 ID 不因 AI 组变化');
    expect(taskGroupIdOf(committed.groups, taskA.id), 'grp-user');
    expect(committed.groups.map((g) => g.name), isNot(contains('AI 想接管')),
        reason: '无有效成员的候选组被跳过，不产生空 AI 组');
  });

  test('allowRegroupExisting=true：移动人工归属并记 user（预览确认后）', () async {
    final f = await _fixture();
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': '用户确认的新组',
          'taskIds': <String>['m1'],
        },
      ]),
      f.controller.conversation!.draftText,
      allowRegroupExisting: true,
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    final committed = f.controller.viewVersion!;
    final taskA = committed.tasks.firstWhere((t) => t.name == '整理实验要求');
    expect(taskA.id, 'task-a');
    final newGroup = committed.groups.firstWhere((g) => g.name == '用户确认的新组');
    expect(taskGroupIdOf(committed.groups, taskA.id), newGroup.id);
    expect(committed.groupAssignmentSources[taskA.id], 'user');
  });

  test('decideGroups 逐项接受调整：人工归属任务真正移动到 AI 组并记 user', () async {
    final f = await _fixture();
    TaskGroupCommitPreview? seen;
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 建议组',
          'taskIds': <String>['m1', 'm2'],
        },
      ]),
      f.controller.conversation!.draftText,
      decideGroups: (preview) async {
        seen = preview;
        return const TaskGroupCommitDecision(
          acceptedRegroupTaskIds: <String>{'task-a'},
        );
      },
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    expect(seen!.proposals, isNotEmpty, reason: '预览可拿到候选组');
    expect(seen!.modelIdToStableId['m1'], 'task-a');
    // 0.5.2：预览带本轮待确认计划的真实标题（含新生成/未提交任务，按稳定 ID）。
    expect(seen!.taskNamesById['task-a'], '整理实验要求');
    expect(seen!.taskNamesById['task-b'], '实现 ListInit');
    expect(seen!.taskNamesById.length, greaterThanOrEqualTo(2));
    final committed = f.controller.viewVersion!;
    final taskA = committed.tasks.firstWhere((t) => t.name == '整理实验要求');
    final group = committed.groups.firstWhere((g) => g.name == 'AI 建议组');
    expect(group.taskIds, containsAll(<String>['task-a', 'task-b']));
    expect(committed.groupAssignmentSources['task-a'], 'user',
        reason: '用户同意调整的归属按人工来源记录');
    // 原用户组已空，仍保留（空组合法）。
    expect(committed.groups.map((g) => g.name), contains('用户组'));
    expect(taskA.id, 'task-a', reason: '任务稳定 ID 不变');
  });

  test('decideGroups 返回 null（取消/保留原归属）：只继承基线组表', () async {
    final f = await _fixture();
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 建议组',
          'taskIds': <String>['m1'],
        },
      ]),
      f.controller.conversation!.draftText,
      decideGroups: (_) async => null,
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    final committed = f.controller.viewVersion!;
    expect(committed.groups.map((g) => g.name), <String>['用户组']);
    expect(taskGroupIdOf(committed.groups, 'task-a'), 'grp-user');
    expect(committed.tasks, hasLength(2));
  });

  test('decideGroups adoptAiGroups=true 不调整旧归属：只给新任务分组', () async {
    final f = await _fixture();
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 建议组',
          'taskIds': <String>['m1', 'm2'],
        },
      ]),
      f.controller.conversation!.draftText,
      decideGroups: (_) async => const TaskGroupCommitDecision(),
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    final committed = f.controller.viewVersion!;
    // task-a 保留用户组；task-b 是新任务 → 进 AI 组。
    expect(taskGroupIdOf(committed.groups, 'task-a'), 'grp-user');
    final aiGroup = committed.groups.firstWhere((g) => g.name == 'AI 建议组');
    expect(aiGroup.taskIds, hasLength(1));
    expect(aiGroup.taskIds.single, committed.tasks
        .firstWhere((t) => t.name == '实现 ListInit')
        .id);
  });

  test('confirmGroups 返回 false：任务照常提交，但只继承基线组表', () async {
    final f = await _fixture();
    var called = false;
    TaskGroupCommitPreview? seen;
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 新组',
          'taskIds': <String>['m2'],
        },
      ]),
      f.controller.conversation!.draftText,
      confirmGroups: (preview) async {
        called = true;
        seen = preview;
        expect(preview.groups.map((g) => g.name), contains('AI 新组'));
        expect(preview.baseGroups.map((g) => g.name), <String>['用户组']);
        return false;
      },
    );
    expect(called, isTrue);
    expect(seen, isNotNull);
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    final committed = f.controller.viewVersion!;
    expect(committed.tasks, hasLength(2), reason: '任务照常提交');
    expect(committed.groups.map((g) => g.name), <String>['用户组'],
        reason: '用户不采用 AI 分组时只保留基线组');
  });

  test('resolveCommittedGroups 返回 null（保留原归属）：不建候选组，任务照常提交', () async {
    final f = await _fixture();
    var liveSeen = <String>{};
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks, groups: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'G1',
          'name': 'AI 新组',
          'taskIds': <String>['m2'],
        },
      ]),
      f.controller.conversation!.draftText,
      resolveCommittedGroups: (_, liveTaskIds) {
        liveSeen = liveTaskIds;
        return null;
      },
    );
    expect(result.status, PlanCommitStatus.committed, reason: result.message);
    expect(liveSeen, isNotEmpty, reason: '回调能拿到有效任务 ID 集合');
    final committed = f.controller.viewVersion!;
    expect(committed.groups.map((g) => g.name), <String>['用户组'],
        reason: '保留原归属时不能因自动解析仍建 AI 组');
    expect(committed.tasks, hasLength(2));
  });

  test('resolveCommittedGroups 非法（重复组 ID）：整单拒绝且不写盘', () async {
    final f = await _fixture();
    final before = f.store.conversations['conv-seed']!.versions.length;
    final result = await f.controller.commitAnalysisResult(
      f.ticket,
      _outcome(_twoTasks),
      f.controller.conversation!.draftText,
      resolveCommittedGroups: (_, __) => <TaskGroup>[
        const TaskGroup(id: 'grp-x', name: 'A', taskIds: <String>['task-a']),
        const TaskGroup(id: 'grp-x', name: 'B', taskIds: <String>['task-b']),
      ],
    );
    expect(result.status, PlanCommitStatus.rejected);
    expect(result.message, contains('分组数据无效'));
    expect(f.store.conversations['conv-seed']!.versions.length, before);
    expect(f.store.conversations['conv-seed']!.currentVersion!.groups.single.id,
        'grp-user');
  });
}
