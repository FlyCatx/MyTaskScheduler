// 0.5.1 任务 01：分组数据契约与版本兼容测试。
//
// 覆盖：旧数据缺组、JSON 新旧格式、normalize/validate（重复 ID/名称、悬空引用、
// 一个任务多组、空组）、CRUD 纯逻辑、AI 候选组映射、AppController 一次性提交、
// 版本切换、写入失败与 JSON 往返（备份/恢复同一序列化路径）。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/plan.dart';
import 'package:taskscheduler_flutter/src/model/session.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/model/version_diff.dart';
import 'package:taskscheduler_flutter/src/state/app_controller.dart';
import 'package:taskscheduler_flutter/src/state/signature.dart';
import 'package:taskscheduler_flutter/src/state/task_groups.dart';

import 'support/test_support.dart';

/// 写失败一次的内存仓库（验证“失败不留半套、原版本不动”）。
class _FlakyRepository extends InMemorySessionRepository {
  bool failNextSave = false;

  @override
  Future<void> saveConversation(Conversation conversation) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('模拟写盘失败');
    }
    return super.saveConversation(conversation);
  }
}

TaskGroup makeGroup(
  String id,
  String name, {
  int order = 0,
  List<String> members = const <String>[],
}) =>
    TaskGroup(id: id, name: name, order: order, taskIds: members);

void main() {
  final live = <String>{'task-a', 'task-b', 'task-c', 'task-d'};

  group('JSON 兼容', () {
    test('旧版本/损坏的 groups 缺失或非法 → 空分组，不丢任务', () {
      final legacy = jsonDecode('''
      {
        "id": "ver-1",
        "conversationId": "conv-1",
        "revision": 0,
        "createdAt": "2026-11-09T10:00:00.000Z",
        "summary": "旧计划",
        "tasks": [
          {"id": "task-a", "name": "整理需求", "executionSignature": "sig-a"},
          {"id": "task-b", "name": "实现", "executionSignature": "sig-b"}
        ]
      }
      ''') as Map<String, dynamic>;
      final version = PlanVersion.fromJson(legacy);
      expect(version.tasks, hasLength(2));
      expect(version.tasks.map((t) => t.id), ['task-a', 'task-b']);
      expect(version.groups, isEmpty);
      expect(version.groupAssignmentSources, isEmpty);
      // LocalPlan 也读成空分组。
      expect(version.plan.groups, isEmpty);
    });

    test('groups 为非列表/条目损坏时容错为空或跳过损坏项', () {
      final broken = jsonDecode('''
      {
        "id": "ver-1", "conversationId": "conv-1", "createdAt": "2026-11-09T10:00:00.000Z",
        "summary": "x", "tasks": [{"id": "task-a", "name": "A"}],
        "groups": "not-a-list",
        "groupAssignmentSources": {"task-a": "weird", "": "ai"}
      }
      ''') as Map<String, dynamic>;
      expect(PlanVersion.fromJson(broken).groups, isEmpty);

      final partial = jsonDecode('''
      {
        "id": "ver-2", "conversationId": "conv-1", "createdAt": "2026-11-09T10:00:00.000Z",
        "summary": "x", "tasks": [{"id": "task-a", "name": "A"}],
        "groups": [{"id": "", "name": "坏组"}, {"id": "grp-1", "name": "好组", "taskIds": ["task-a", 3, ""]}]
      }
      ''') as Map<String, dynamic>;
      final parsed = PlanVersion.fromJson(partial);
      expect(parsed.groups, hasLength(1));
      expect(parsed.groups.single.id, 'grp-1');
      expect(parsed.groups.single.taskIds, ['task-a']);
    });

    test('新 JSON 往返保留稳定组 ID/名称/顺序/成员/归属来源', () {
      final version = PlanVersion(
        id: 'ver-1',
        conversationId: 'conv-1',
        revision: 2,
        createdAt: DateTime.utc(2026, 11, 9, 10),
        summary: '分组示例',
        tasks: const <TaskRecord>[
          TaskRecord(id: 'task-a', name: '整理需求', executionSignature: 'sig-a'),
          TaskRecord(id: 'task-b', name: '实现', executionSignature: 'sig-b'),
        ],
        groups: <TaskGroup>[
          makeGroup('grp-1', '需求与设计', members: ['task-a']),
          makeGroup('grp-2', '开发', order: 1),
        ],
        groupAssignmentSources: const <String, String>{'task-a': 'user'},
      );
      final roundTrip =
          PlanVersion.fromJson(jsonDecode(jsonEncode(version.toJson())));
      expect(roundTrip.groups.map((g) => g.id), ['grp-1', 'grp-2']);
      expect(roundTrip.groups.map((g) => g.name), ['需求与设计', '开发']);
      expect(roundTrip.groups.first.taskIds, ['task-a']);
      expect(roundTrip.groups.last.isEmpty, isTrue, reason: '空组合法');
      expect(roundTrip.groupAssignmentSources['task-a'], 'user');
      expect(roundTrip.tasks.map((t) => t.id), ['task-a', 'task-b']);
      // LocalPlan 导出（诊断导出/C 解析都会忽略多余键）也带分组。
      final localJson = roundTrip.plan.toLocalJson();
      expect((localJson['groups'] as List), hasLength(2));
    });
  });

  group('normalize / validate', () {
    test('悬空引用、重复组 ID、跨组重复成员、空组名与顺序规范化', () {
      final normalized = normalizeGroups(
        <TaskGroup>[
          makeGroup('grp-1', '组一', members: ['task-a', 'task-x', 'task-a']),
          makeGroup('grp-1', '重复 ID', members: ['task-b']),
          makeGroup('', '空 ID', members: ['task-b']),
          makeGroup('grp-2', '   ', members: ['task-b']),
          makeGroup('grp-3', '组三', members: ['task-a', 'task-b']),
          makeGroup('grp-4', '空组'),
        ],
        liveTaskIds: live,
      );
      expect(normalized.map((g) => g.id), ['grp-1', 'grp-3', 'grp-4']);
      expect(normalized[0].taskIds, ['task-a'], reason: '悬空/重复成员被清理');
      expect(normalized[1].taskIds, ['task-b'], reason: '跨组重复成员保留先出现的组');
      expect(normalized[2].isEmpty, isTrue, reason: '空组保留');
      expect(normalized.map((g) => g.order), [0, 1, 2]);
    });

    test('写入校验：重复 ID/空名/超长/悬空/一个任务多组都被拒绝', () {
      String? error(List<TaskGroup> groups) =>
          validateGroups(groups, liveTaskIds: live).error;

      expect(error([makeGroup('grp-1', 'A'), makeGroup('grp-1', 'B')]), contains('重复'));
      expect(error([makeGroup('grp-1', '')]), contains('名称不能为空'));
      expect(error([makeGroup('grp-1', 'x' * 61)]), contains('不能超过'));
      expect(error([makeGroup('grp-1', 'A', members: ['ghost'])]),
          contains('不存在的任务'));
      expect(
        error([
          makeGroup('grp-1', 'A', members: ['task-a']),
          makeGroup('grp-2', 'B', members: ['task-a']),
        ]),
        contains('同时属于多个分组'),
      );
      expect(validateGroups([makeGroup('grp-1', 'A')], liveTaskIds: live).ok,
          isTrue);
    });
  });

  group('CRUD 纯逻辑', () {
    test('建组/归组/移出/换组/重命名/重排/删除组保留任务', () {
      var groups = createTaskGroupIn(
        const <TaskGroup>[],
        name: '大任务 A',
        taskIds: ['task-a'],
        liveTaskIds: live,
        id: 'grp-a',
      );
      expect(groups.single.id, 'grp-a');
      groups = assignTaskToGroup(groups,
          taskId: 'task-b', groupId: 'grp-a', liveTaskIds: live);
      expect(taskGroupIdOf(groups, 'task-b'), 'grp-a');

      groups = createTaskGroupIn(groups,
          name: '大任务 B', liveTaskIds: live, id: 'grp-b');
      groups = assignTaskToGroup(groups,
          taskId: 'task-a', groupId: 'grp-b', liveTaskIds: live);
      expect(taskGroupIdOf(groups, 'task-a'), 'grp-b');
      expect(taskGroupIdOf(groups, 'task-b'), 'grp-a');

      groups = assignTaskToGroup(groups,
          taskId: 'task-a', groupId: null, liveTaskIds: live);
      expect(taskGroupIdOf(groups, 'task-a'), isNull);

      groups = renameTaskGroupIn(groups,
          groupId: 'grp-a', name: '大任务 A（改名）', liveTaskIds: live);
      expect(groups.first.name, '大任务 A（改名）');

      groups = reorderTaskGroupsIn(groups,
          orderedIds: ['grp-b', 'grp-a'], liveTaskIds: live);
      expect(groups.map((g) => g.id), ['grp-b', 'grp-a']);

      groups = removeTaskGroupKeepMembers(groups,
          groupId: 'grp-a', liveTaskIds: live);
      expect(groups.map((g) => g.id), ['grp-b']);
      expect(taskGroupIdOf(groups, 'task-b'), isNull,
          reason: '删除组只解除成员关系，任务仍在（未分组）');
    });
  });

  group('AI 候选组映射', () {
    const mapping = <String, String>{'T1': 'task-a', 'T2': 'task-b'};

    test('新任务进入 ai 组；既有归属默认保留；同名组不合并', () {
      final base = <TaskGroup>[
        makeGroup('grp-old', '前端开发', members: ['task-c']),
      ];
      final merged = mergeProposedGroups(
        baseGroups: base,
        proposals: const <TaskGroupProposal>[
          TaskGroupProposal(name: '前端开发', modelTaskIds: ['T1']),
          TaskGroupProposal(name: '后端开发', modelTaskIds: ['T2', 'T1']),
          TaskGroupProposal(name: '空组', modelTaskIds: ['T9']),
        ],
        modelIdToStableId: mapping,
        liveTaskIds: live,
        baseSources: const <String, String>{'task-c': 'user'},
      );
      // 同名不合并：新组用新 ID；已分组任务（task-c）不在候选里，原归属保留。
      expect(merged.groups.map((g) => g.name),
          ['前端开发', '前端开发', '后端开发']);
      expect(merged.groups[0].id, 'grp-old');
      expect(merged.groups[1].id, isNot('grp-old'));
      expect(merged.groups[1].taskIds, ['task-a']);
      expect(merged.groups[2].taskIds, ['task-b']);
      expect(merged.sources['task-a'], 'ai');
      expect(merged.sources['task-c'], 'user');
      expect(merged.unmappedModelIds, contains('T9'));
      expect(merged.skippedProposals, hasLength(1));
    });

    test('已分组任务默认不被 AI 改归属；用户确认后才改为 user', () {
      final base = <TaskGroup>[
        makeGroup('grp-user', '用户组', members: ['task-a']),
      ];
      final preserve = mergeProposedGroups(
        baseGroups: base,
        proposals: const <TaskGroupProposal>[
          TaskGroupProposal(name: 'AI 组', modelTaskIds: ['T1']),
        ],
        modelIdToStableId: mapping,
        liveTaskIds: live,
        baseSources: const <String, String>{'task-a': 'user'},
      );
      expect(taskGroupIdOf(preserve.groups, 'task-a'), 'grp-user');

      final regroup = mergeProposedGroups(
        baseGroups: base,
        proposals: const <TaskGroupProposal>[
          TaskGroupProposal(name: 'AI 组', modelTaskIds: ['T1']),
        ],
        modelIdToStableId: mapping,
        liveTaskIds: live,
        baseSources: const <String, String>{'task-a': 'user'},
        allowRegroupExisting: true,
      );
      final newGroupId = taskGroupIdOf(regroup.groups, 'task-a');
      expect(newGroupId, isNot('grp-user'));
      expect(regroup.sources['task-a'], 'user',
          reason: '用户确认后的调整按人工来源记录');
    });
  });

  group('AppController 一次性提交与版本兼容', () {
    late _FlakyRepository store;
    late AppController controller;

    setUp(() async {
      store = _FlakyRepository();
      await seedConversation(store);
      controller = AppController(engine: FakeScheduleEngine(), store: store);
      await controller.initialize();
      await controller.openConversation('conv-seed');
    });

    tearDown(() => controller.dispose());

    test('两组+一个未分组任务：一次提交、任务 ID/依赖/签名不变；重启后仍在', () async {
      final version = controller.viewVersion!;
      final ids = version.tasks.map((t) => t.id).toSet();
      final beforeDeps = {
        for (final t in version.tasks) t.id: List<String>.from(t.dependsOn),
      };
      // 真实计划里的签名是提交时计算的确定值；归组不应改变任务内容，
      // 因此重算后的签名必须等于“对同样任务重算一次”的结果。
      final expectedSignatures = {
        for (final t in withComputedSignatures(version.tasks))
          t.id: t.executionSignature,
      };

      final created = await controller.applyTaskGroups(
        groups: <TaskGroup>[
          makeGroup('grp-a', '需求', members: ['task-a']),
          makeGroup('grp-b', '实现', order: 1, members: ['task-b']),
          makeGroup('grp-empty', '空组', order: 2),
        ],
        label: '建立分组',
        expectedRevision: version.revision,
      );
      expect(created.ok, isTrue, reason: created.message);
      expect(controller.taskGroups.map((g) => g.name), ['需求', '实现', '空组']);
      expect(controller.taskGroupIdForTask('task-a'), 'grp-a');
      expect(controller.taskGroupIdForTask('task-b'), 'grp-b');
      expect(controller.taskGroupIdForTask('task-c'), isNull,
          reason: '未分组任务不写入任何组');
      expect(controller.taskGroupIdForTask('task-d'), isNull);

      final after = controller.viewVersion!;
      expect(after.tasks.map((t) => t.id).toSet(), ids, reason: '任务 ID 不变');
      expect(
        {for (final t in after.tasks) t.id: t.dependsOn},
        beforeDeps,
        reason: '依赖不变',
      );
      expect(
        {for (final t in after.tasks) t.id: t.executionSignature},
        expectedSignatures,
        reason: '归组不改变任务内容，签名重算结果与基线一致',
      );
      expect(after.groupAssignmentSources['task-a'], 'user');

      // 重启：从同一仓库重新载入 ⌈版本 JSON 往返⌋ 后归属仍在。
      final reloaded = AppController(engine: FakeScheduleEngine(), store: store);
      await reloaded.initialize();
      await reloaded.openConversation('conv-seed');
      expect(reloaded.taskGroups.map((g) => g.id),
          ['grp-a', 'grp-b', 'grp-empty']);
      expect(reloaded.taskGroupIdForTask('task-b'), 'grp-b');
      reloaded.dispose();
    });

    test('重复点击/并发版本：expectedRevision 过期时拒绝且版本不变', () async {
      final v0 = controller.viewVersion!;
      final first = await controller.applyTaskGroups(
        groups: <TaskGroup>[makeGroup('grp-1', '组一')],
        expectedRevision: v0.revision,
      );
      expect(first.ok, isTrue);
      final v1 = controller.viewVersion!;

      final stale = await controller.applyTaskGroups(
        groups: <TaskGroup>[makeGroup('grp-1', '组一')],
        expectedRevision: v0.revision,
      );
      expect(stale.ok, isFalse);
      expect(stale.message, contains('计划已变化'));
      expect(controller.viewVersion!.revision, v1.revision);
      expect(controller.taskGroups, hasLength(1), reason: '不产生重复组');
    });

    test('写盘失败：返回失败且内存/磁盘保持原版本（不留半套）', () async {
      final v0 = controller.viewVersion!;
      store.failNextSave = true;
      final result = await controller.applyTaskGroups(
        groups: <TaskGroup>[makeGroup('grp-1', '组一', members: ['task-a'])],
        expectedRevision: v0.revision,
      );
      expect(result.ok, isFalse);
      expect(controller.taskGroups, isEmpty);
      expect(controller.viewVersion!.revision, v0.revision);

      final persisted = store.conversations['conv-seed']!.currentVersion!;
      expect(persisted.groups, isEmpty);
    });

    test('版本切换：历史版本读自己的分组；历史版本只读不允许再改', () async {
      // 本地编辑是“就地更新当前版本”；历史版本来自不同 id 的快照。
      // 这里直接构造两个带分组的版本，验证切换/只读语义。
      final conversation = store.conversations['conv-seed']!;
      final base = conversation.currentVersion!;
      final v2 = PlanVersion(
        id: 'ver-2',
        conversationId: base.conversationId,
        revision: 1,
        createdAt: base.createdAt,
        summary: base.summary,
        tasks: base.tasks,
        groups: <TaskGroup>[
          makeGroup('grp-1', '组一', members: ['task-a']),
        ],
      );
      final v3 = PlanVersion(
        id: 'ver-3',
        conversationId: base.conversationId,
        revision: 2,
        createdAt: base.createdAt,
        summary: base.summary,
        tasks: base.tasks,
        groups: <TaskGroup>[
          makeGroup('grp-2', '组二', members: ['task-b']),
        ],
      );
      store.conversations[conversation.id] = conversation.copyWith(
        versions: <PlanVersion>[base, v2, v3],
        currentVersionId: v3.id,
      );
      final reopened = AppController(engine: FakeScheduleEngine(), store: store);
      await reopened.initialize();
      await reopened.openConversation('conv-seed');
      expect(reopened.taskGroups.single.id, 'grp-2');

      await reopened.selectVersion('ver-2');
      expect(reopened.taskGroups.single.id, 'grp-1');
      final rejected = await reopened.applyTaskGroups(
        groups: <TaskGroup>[makeGroup('grp-1', '改名')],
      );
      expect(rejected.ok, isFalse, reason: '历史版本只读');
      reopened.dispose();
    });

    test('分组 JSON 往返（备份/恢复同一序列化路径）保持稳定 ID 与空组', () async {
      final v0 = controller.viewVersion!;
      await controller.applyTaskGroups(
        groups: <TaskGroup>[
          makeGroup('grp-1', '组一', members: ['task-a']),
          makeGroup('grp-2', '空组', order: 1),
        ],
        expectedRevision: v0.revision,
      );
      final conversation = store.conversations['conv-seed']!;
      final backupJson = jsonDecode(jsonEncode(conversation.toJson()));
      final restored = Conversation.fromJson(
          Map<String, dynamic>.from(backupJson as Map));
      final groups = restored.currentVersion!.groups;
      expect(groups.map((g) => g.id), ['grp-1', 'grp-2']);
      expect(groups.first.taskIds, ['task-a']);
      expect(groups.last.isEmpty, isTrue);
      expect(restored.currentVersion!.tasks.map((t) => t.id),
          conversation.currentVersion!.tasks.map((t) => t.id));
    });
  });

  group('删除组（保留 / 连同小任务删除与保护）', () {
    late _FlakyRepository store;
    late AppController controller;

    setUp(() async {
      store = _FlakyRepository();
      await seedConversation(store);
      controller = AppController(engine: FakeScheduleEngine(), store: store);
      await controller.initialize();
      await controller.openConversation('conv-seed');
    });

    tearDown(() => controller.dispose());

    Future<void> seedGroup(String id, String name, List<String> members) async {
      final v = controller.viewVersion!;
      final result = await controller.applyTaskGroups(
        groups: <TaskGroup>[makeGroup(id, name, members: members)],
        expectedRevision: v.revision,
      );
      expect(result.ok, isTrue, reason: result.message);
    }

    test('保留小任务：只删除组，成员回到未分组并上报 keptTaskIds', () async {
      await seedGroup('grp-keep', '临时组', <String>['task-c']);
      final preview = controller.previewDeleteTaskGroup('grp-keep');
      expect(preview.memberTaskIds, <String>['task-c']);
      expect(preview.canDeleteWithTasks, isTrue);

      final result = await controller.deleteTaskGroupKeepTasks('grp-keep');
      expect(result.ok, isTrue, reason: result.message);
      expect(result.keptTaskIds, <String>['task-c']);
      expect(controller.taskGroups, isEmpty);
      expect(controller.taskGroupIdForTask('task-c'), isNull);
      expect(controller.viewVersion!.tasks.map((t) => t.id),
          containsAll(<String>['task-a', 'task-b', 'task-c', 'task-d']));
    });

    test('连同删除：组与成员任务一起删除，其余任务与依赖保持不变', () async {
      await seedGroup('grp-del', '待删组', <String>['task-c']);
      final before = controller.viewVersion!;
      final result = await controller.deleteTaskGroup(
        'grp-del',
        mode: TaskGroupDeleteMode.deleteTasks,
        expectedRevision: before.revision,
      );
      expect(result.ok, isTrue, reason: result.message);
      expect(result.removedTaskIds, <String>['task-c']);
      expect(controller.taskGroups, isEmpty);
      final after = controller.viewVersion!;
      expect(after.tasks.map((t) => t.id), isNot(contains('task-c')));
      expect(after.plan.taskById('task-b')!.dependsOn, <String>['task-a']);
      expect(after.revision, before.revision + 1);
      // 重启后仍是删除后的状态（一次提交已落盘）。
      final reloaded = AppController(engine: FakeScheduleEngine(), store: store);
      await reloaded.initialize();
      await reloaded.openConversation('conv-seed');
      expect(reloaded.viewVersion!.tasks.map((t) => t.id),
          isNot(contains('task-c')));
      reloaded.dispose();
    });

    test('连同删除被组外依赖阻塞：整单失败，任务与组都不变', () async {
      await seedGroup('grp-block', '被依赖组', <String>['task-a']);
      final before = controller.viewVersion!;
      final preview = controller.previewDeleteTaskGroup('grp-block');
      expect(preview.canDeleteWithTasks, isFalse);
      expect(preview.blockingDependentTaskIds, contains('task-b'));
      expect(preview.blockedReason, isNotNull);

      final result = await controller.deleteTaskGroup(
        'grp-block',
        mode: TaskGroupDeleteMode.deleteTasks,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('依赖'));
      expect(controller.viewVersion!.revision, before.revision);
      expect(controller.taskGroups.single.id, 'grp-block');
      expect(controller.viewVersion!.plan.taskById('task-a'), isNotNull);
    });

    test('连同删除会删空计划：拒绝且原计划不变', () async {
      final v = controller.viewVersion!;
      await controller.applyTaskGroups(
        groups: <TaskGroup>[
          makeGroup('grp-all', '全部任务',
              members: v.tasks.map((t) => t.id).toList()),
        ],
        expectedRevision: v.revision,
      );
      final before = controller.viewVersion!;
      final result = await controller.deleteTaskGroup(
        'grp-all',
        mode: TaskGroupDeleteMode.deleteTasks,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('没有任务'));
      expect(controller.viewVersion!.tasks.length, before.tasks.length);
      expect(controller.taskGroups.single.id, 'grp-all');
    });
  });

  group('空计划建组/建任务（任务 03 的后端入口）', () {
    test('空会话先建空组再建小任务：保存并重启后仍可读', () async {
      final store = InMemorySessionRepository();
      final controller = AppController(engine: FakeScheduleEngine(), store: store);
      await controller.initialize();
      await controller.createConversation();
      expect(controller.viewVersion, isNull);

      final created = await controller.createTaskGroup(name: '第一个大任务');
      expect(created.ok, isTrue, reason: created.message);
      expect(controller.taskGroups.single.name, '第一个大任务');
      expect(controller.viewVersion!.tasks, isEmpty);
      expect(controller.display, isNull, reason: '空计划没有 C 快照');

      final task = await controller.createTask(
        name: '第一个小任务',
        groupId: controller.taskGroups.single.id,
      );
      expect(task.ok, isTrue, reason: task.message);
      expect(task.taskId, isNotNull);
      expect(controller.viewVersion!.tasks.single.name, '第一个小任务');
      expect(controller.taskGroupIdForTask(task.taskId!), isNotNull);

      final reloaded = AppController(engine: FakeScheduleEngine(), store: store);
      await reloaded.initialize();
      final conversationId = controller.conversation!.id;
      await reloaded.openConversation(conversationId);
      expect(reloaded.taskGroups.single.name, '第一个大任务');
      expect(reloaded.taskGroupIdForTask(task.taskId!), isNotNull);
      expect(reloaded.viewVersion!.tasks.single.name, '第一个小任务');
      controller.dispose();
      reloaded.dispose();
    });

    test('正常计划组内新建小任务：任务 ID 稳定、可归组、可重启', () async {
      final store = InMemorySessionRepository();
      await seedConversation(store);
      final controller = AppController(engine: FakeScheduleEngine(), store: store);
      await controller.initialize();
      await controller.openConversation('conv-seed');

      final group = await controller.createTaskGroup(name: '新组');
      expect(group.ok, isTrue, reason: group.message);
      final groupId = controller.taskGroups.single.id;
      final created = await controller.createTask(
        name: '组内新任务',
        groupId: groupId,
        estimatedHours: 1.5,
      );
      expect(created.ok, isTrue, reason: created.message);
      expect(controller.viewVersion!.plan.taskById(created.taskId!), isNotNull);
      expect(controller.taskGroupIdForTask(created.taskId!), groupId);

      final reloaded = AppController(engine: FakeScheduleEngine(), store: store);
      await reloaded.initialize();
      await reloaded.openConversation('conv-seed');
      expect(reloaded.taskGroupIdForTask(created.taskId!), groupId);
      controller.dispose();
      reloaded.dispose();
    });

    test('同名组允许：名称相同、ID 不同', () async {
      final store = InMemorySessionRepository();
      await seedConversation(store);
      final controller = AppController(engine: FakeScheduleEngine(), store: store);
      await controller.initialize();
      await controller.openConversation('conv-seed');

      final first = await controller.createTaskGroup(name: '同名组');
      final second = await controller.createTaskGroup(name: '同名组');
      expect(first.ok, isTrue);
      expect(second.ok, isTrue);
      expect(controller.taskGroups.map((g) => g.name), <String>['同名组', '同名组']);
      expect(controller.taskGroups.map((g) => g.id).toSet(), hasLength(2));
      controller.dispose();
    });
  });

  group('版本比较的组变化', () {
    test('组新增/删除/改名与任务所属组变化可识别', () {
      final tasks = <TaskRecord>[
        const TaskRecord(id: 'task-a', name: 'A', executionSignature: 's'),
        const TaskRecord(id: 'task-b', name: 'B', executionSignature: 's'),
      ];
      final before = PlanVersion(
        id: 'ver-1',
        conversationId: 'conv-1',
        createdAt: DateTime.utc(2026, 11, 9),
        summary: '旧',
        tasks: tasks,
        groups: <TaskGroup>[
          makeGroup('grp-old', '旧组', members: <String>['task-a']),
          makeGroup('grp-gone', '将删除的组', order: 1),
        ],
      );
      final after = PlanVersion(
        id: 'ver-2',
        conversationId: 'conv-1',
        createdAt: DateTime.utc(2026, 11, 9),
        summary: '新',
        tasks: tasks,
        groups: <TaskGroup>[
          makeGroup('grp-old', '旧组（改名）', members: <String>['task-a']),
          makeGroup('grp-new', '新组', order: 1, members: <String>['task-b']),
        ],
      );
      final diff = computeVersionDiff(before, after);
      expect(diff.hasGroupChanges, isTrue);
      expect(diff.groupsAdded.single.id, 'grp-new');
      expect(diff.groupsRemoved.single.id, 'grp-gone');
      expect(diff.groupsRenamed.single.groupId, 'grp-old');
      expect(diff.groupsRenamed.single.afterName, '旧组（改名）');
      expect(
        diff.changed.singleWhere((c) => c.taskId == 'task-b').fields,
        contains('所属组'),
      );
      expect(diff.hasChanges, isTrue);
    });
  });
}
