// 任务分组的纯逻辑层（0.5.1 任务 01）。
//
// 本文件不持有 I/O、不依赖 UI：所有“读取容错 / 写入校验 / 组内成员变更 /
// AI 候选组映射”都在这里完成，AppController 只负责把它们放进正式版本保存路径。
//
// 核心约定（详见 docs/0_5_1/GROUP_CONTRACT.md）：
//   * 组 ID 稳定且唯一；组名允许同名（展示标签），空名非法；
//   * 一个小任务最多属于一个组；未分组任务不出现在任何组的成员列表里；
//   * 空组合法；成员引用悬空（任务不存在）时读路径丢弃该成员（任务回到未分组），
//     写路径直接拒绝并给出原因，绝不把无效数据挂到同名组；
//   * AI 候选组（[TaskGroupProposal]）用模型候选 ID 表达成员，提交时通过
//     `modelIdToStableId` 映射成稳定任务 ID；映射不到/已分组的成员按契约处理；
//   * 归属来源 `user` / `ai` 持久化在 PlanVersion.groupAssignmentSources：
//     人工编辑过的归属为 user，AI 直接提议的为 ai，修订时据此保留人工选择。

import '../model/plan.dart' show IdGenerator;
import '../model/session.dart' show PlanVersion;
import '../model/task_group.dart';

/// 归属来源：用户亲手编辑。
const String kGroupSourceUser = 'user';

/// 归属来源：AI 提议（未经用户改写）。
const String kGroupSourceAi = 'ai';

/// 生成新的稳定组 ID（与任务 ID 同一生成器，前缀不同）。
String newTaskGroupId() => IdGenerator.next('grp');

/// 写入校验结果。
class TaskGroupValidation {
  const TaskGroupValidation({
    required this.ok,
    required this.normalized,
    this.error,
  });

  final bool ok;

  /// 规范化后的组表（即使 [ok] 为 false 也可用于“读路径”兜底展示）。
  final List<TaskGroup> normalized;

  /// 第一条可读错误（首个问题）；[ok] 为 true 时 null。
  final String? error;
}

/// 读取容错 + 规范化（不抛异常；用于反序列化/展示/继承）。
///
/// 规则（顺序执行，结果确定）：
/// 1. 丢弃空 ID / trim 后空名称的组（其成员按未分组处理）；
/// 2. 重复组 ID 只保留第一个；
/// 3. 成员去重、丢弃不属于 [liveTaskIds] 的悬空引用；
/// 4. 若同一任务出现在多个组，保留组顺序靠前的那个（其余组里移除该成员）；
/// 5. 组顺序 = 输入顺序，`order` 重写为 0..n-1（空组保留）。
List<TaskGroup> normalizeGroups(
  List<TaskGroup> groups, {
  required Iterable<String> liveTaskIds,
}) {
  final live = liveTaskIds.toSet();
  final seenIds = <String>{};
  final assigned = <String>{};
  final out = <TaskGroup>[];
  for (final group in groups) {
    final id = group.id.trim();
    final name = group.name.trim();
    if (id.isEmpty || name.isEmpty) continue;
    if (!seenIds.add(id)) continue;
    final members = <String>[];
    for (final raw in group.taskIds) {
      final taskId = raw.trim();
      if (taskId.isEmpty || !live.contains(taskId)) continue;
      if (!assigned.add(taskId)) continue;
      if (members.contains(taskId)) continue;
      members.add(taskId);
    }
    out.add(TaskGroup(
      id: id,
      name: name,
      order: out.length,
      taskIds: List<String>.unmodifiable(members),
    ));
  }
  return List<TaskGroup>.unmodifiable(out);
}

/// 写入前严格校验（不做“悄悄修复”）；失败返回第一条原因。
TaskGroupValidation validateGroups(
  List<TaskGroup> groups, {
  required Iterable<String> liveTaskIds,
  int maxNameLength = kMaxTaskGroupNameLength,
  int maxGroups = 500,
}) {
  final live = liveTaskIds.toSet();
  final normalized = normalizeGroups(groups, liveTaskIds: live);
  if (groups.length > maxGroups) {
    return TaskGroupValidation(
      ok: false,
      normalized: normalized,
      error: '分组数量超过上限（$maxGroups）',
    );
  }
  final ids = <String>{};
  final memberToGroup = <String, String>{};
  for (final group in groups) {
    final id = group.id.trim();
    final name = group.name.trim();
    if (id.isEmpty) {
      return TaskGroupValidation(
          ok: false, normalized: normalized, error: '分组 ID 不能为空');
    }
    if (!ids.add(id)) {
      return TaskGroupValidation(
          ok: false, normalized: normalized, error: '分组 ID 重复：$id');
    }
    if (name.isEmpty) {
      return TaskGroupValidation(
          ok: false, normalized: normalized, error: '分组名称不能为空');
    }
    if (name.length > maxNameLength) {
      return TaskGroupValidation(
        ok: false,
        normalized: normalized,
        error: '分组名称不能超过 $maxNameLength 个字',
      );
    }
    final seen = <String>{};
    for (final raw in group.taskIds) {
      final taskId = raw.trim();
      if (taskId.isEmpty) {
        return TaskGroupValidation(
            ok: false, normalized: normalized, error: '成员任务 ID 不能为空');
      }
      if (!seen.add(taskId)) {
        return TaskGroupValidation(
          ok: false,
          normalized: normalized,
          error: '分组「$name」内成员任务重复：$taskId',
        );
      }
      if (!live.contains(taskId)) {
        return TaskGroupValidation(
          ok: false,
          normalized: normalized,
          error: '分组「$name」引用了不存在的任务：$taskId',
        );
      }
      final existing = memberToGroup[taskId];
      if (existing != null) {
        return TaskGroupValidation(
          ok: false,
          normalized: normalized,
          error: '任务 $taskId 同时属于多个分组（$existing / $id）',
        );
      }
      memberToGroup[taskId] = id;
    }
  }
  return TaskGroupValidation(ok: true, normalized: normalized);
}

/// 任务 → 所属组 ID；未分组返回 null。
String? taskGroupIdOf(List<TaskGroup> groups, String taskId) {
  for (final group in groups) {
    if (group.taskIds.contains(taskId)) return group.id;
  }
  return null;
}

/// 把 [taskId] 移入 [groupId]（null = 移出分组），返回规范化后的组表。
List<TaskGroup> assignTaskToGroup(
  List<TaskGroup> groups, {
  required String taskId,
  required String? groupId,
  required Iterable<String> liveTaskIds,
}) {
  final live = liveTaskIds.toSet();
  if (!live.contains(taskId)) {
    throw ArgumentError.value(taskId, 'taskId', '任务不存在，不能归组');
  }
  final stripped = <TaskGroup>[
    for (final group in groups)
      group.copyWith(
        taskIds: group.taskIds.where((id) => id != taskId).toList(growable: false),
      ),
  ];
  if (groupId == null) {
    return normalizeGroups(stripped, liveTaskIds: live);
  }
  var found = false;
  final next = <TaskGroup>[
    for (final group in stripped)
      if (group.id == groupId)
        () {
          found = true;
          return group.copyWith(taskIds: <String>[...group.taskIds, taskId]);
        }()
      else
        group,
  ];
  if (!found) throw ArgumentError.value(groupId, 'groupId', '分组不存在');
  return normalizeGroups(next, liveTaskIds: live);
}

/// 新建组并追加到末尾；[id] 通常省略（由 [newTaskGroupId] 生成）。
List<TaskGroup> createTaskGroupIn(
  List<TaskGroup> groups, {
  required String name,
  List<String> taskIds = const <String>[],
  required Iterable<String> liveTaskIds,
  String? id,
}) {
  final live = liveTaskIds.toSet();
  var next = List<TaskGroup>.from(groups);
  final newId = (id ?? newTaskGroupId()).trim();
  if (newId.isEmpty) throw ArgumentError.value(id, 'id', '分组 ID 不能为空');
  if (next.any((g) => g.id == newId)) {
    throw ArgumentError.value(id, 'id', '分组 ID 已存在');
  }
  // 同一任务先移出原组，保证“一个任务最多一个组”。
  for (final taskId in taskIds) {
    next = <TaskGroup>[
      for (final group in next)
        group.copyWith(
          taskIds:
              group.taskIds.where((t) => t != taskId).toList(growable: false),
        ),
    ];
  }
  next.add(TaskGroup(
    id: newId,
    name: name.trim(),
    order: next.length,
    taskIds: taskIds.where((t) => live.contains(t)).toList(growable: false),
  ));
  return normalizeGroups(next, liveTaskIds: live);
}

/// 重命名组（同名允许，用 ID 区分）。
List<TaskGroup> renameTaskGroupIn(
  List<TaskGroup> groups, {
  required String groupId,
  required String name,
  required Iterable<String> liveTaskIds,
}) {
  if (!groups.any((g) => g.id == groupId)) {
    throw ArgumentError.value(groupId, 'groupId', '分组不存在');
  }
  final next = <TaskGroup>[
    for (final group in groups)
      group.id == groupId ? group.copyWith(name: name.trim()) : group,
  ];
  return normalizeGroups(next, liveTaskIds: liveTaskIds);
}

/// 按给定组 ID 顺序重排（缺失的组保持相对位置追加在后面）。
List<TaskGroup> reorderTaskGroupsIn(
  List<TaskGroup> groups, {
  required List<String> orderedIds,
  required Iterable<String> liveTaskIds,
}) {
  final byId = <String, TaskGroup>{for (final g in groups) g.id: g};
  final next = <TaskGroup>[];
  for (final raw in orderedIds) {
    final id = raw.trim();
    final group = byId.remove(id);
    if (group != null) next.add(group);
  }
  next.addAll(groups.where((g) => byId.containsKey(g.id)));
  return normalizeGroups(next, liveTaskIds: liveTaskIds);
}

/// 删除组但保留成员任务：只解除成员关系，任务回到未分组。
List<TaskGroup> removeTaskGroupKeepMembers(
  List<TaskGroup> groups, {
  required String groupId,
  required Iterable<String> liveTaskIds,
}) {
  final next = groups.where((g) => g.id != groupId).toList(growable: false);
  return normalizeGroups(next, liveTaskIds: liveTaskIds);
}

/// 版本继承：任务 02 修订已有计划时，保留用户此前的归属（只过滤已不存在的任务）。
///
/// 只做“投影”，不做同名匹配；返回的组表保持原组 ID / 名称 / 顺序，空组保留。
List<TaskGroup> inheritGroups(
  List<TaskGroup>? baseGroups, {
  required Iterable<String> liveTaskIds,
}) =>
    normalizeGroups(baseGroups ?? const <TaskGroup>[],
        liveTaskIds: liveTaskIds);

// ---------------------------------------------------------------- AI 候选组

/// AI 候选组：成员用模型候选任务 ID 表达（如 T1/T2），提交时映射成稳定任务 ID。
class TaskGroupProposal {
  const TaskGroupProposal({
    required this.name,
    this.modelTaskIds = const <String>[],
  });

  final String name;
  final List<String> modelTaskIds;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'members': modelTaskIds,
      };

  /// 容错解析；没有名称/成员的候选在提交时会被丢弃并上报（不创建空组）。
  static List<TaskGroupProposal> listFromJson(Object? raw) {
    if (raw is! List) return const <TaskGroupProposal>[];
    final out = <TaskGroupProposal>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final j = Map<String, dynamic>.from(item);
      final name = (j['name'] as String?)?.trim() ?? '';
      // 候选协议与持久化协议共用 shape；模型/C 端可能写 snake_case。
      final membersRaw = j['taskIds'] ?? j['task_ids'] ?? j['members'];
      final members = <String>[
        if (membersRaw is List)
          for (final m in membersRaw)
            if (m is String && m.trim().isNotEmpty) m.trim(),
      ];
      if (name.isEmpty) continue;
      out.add(TaskGroupProposal(name: name, modelTaskIds: members));
    }
    return List<TaskGroupProposal>.unmodifiable(out);
  }
}

/// 候选组映射结果。
class TaskGroupMergeResult {
  const TaskGroupMergeResult({
    required this.groups,
    required this.sources,
    this.unmappedModelIds = const <String>[],
    this.skippedProposals = const <String>[],
  });

  final List<TaskGroup> groups;

  /// taskId → `user` / `ai`（只包含当前仍在组内的任务）。
  final Map<String, String> sources;

  /// 候选 ID 无法映射到稳定任务（无效引用 → 任务 02 把其成员按未分组处理）。
  final List<String> unmappedModelIds;

  /// 被跳过的候选组（空名称/无有效成员）。
  final List<String> skippedProposals;
}

/// 把 AI 候选组合并进既有组表。
///
/// [allowRegroupExisting] 对应“用户在修订预览里明确确认了调整”：false 时保留既有
/// 归属（人工/AI 都保留），AI 只给新任务分组；true 时才允许把已有归属改成候选组，
/// 且这些调整按 `user` 记录（因为提交前已让用户确认）。
/// [acceptedRegroupTaskIds] 是“只同意调整这些任务”的逐项选择（稳定任务 ID）：
/// 未列出且已分组的任务仍保留原归属，被列出的任务按 `user` 记录。
/// 未映射/已分组的成员不会被悄悄挂到同名组：候选组只按本次新 ID 创建，与既有组同名
/// 也不合并。
TaskGroupMergeResult mergeProposedGroups({
  required List<TaskGroup> baseGroups,
  required List<TaskGroupProposal> proposals,
  required Map<String, String> modelIdToStableId,
  required Iterable<String> liveTaskIds,
  Map<String, String> baseSources = const <String, String>{},
  bool allowRegroupExisting = false,
  Set<String> acceptedRegroupTaskIds = const <String>{},
}) {
  final live = liveTaskIds.toSet();
  var groups = inheritGroups(baseGroups, liveTaskIds: live);
  final sources = <String, String>{};
  for (final group in groups) {
    for (final taskId in group.taskIds) {
      sources[taskId] = _normalizedSource(baseSources[taskId]) ?? kGroupSourceUser;
    }
  }
  final assigned = <String>{
    for (final group in groups) ...group.taskIds,
  };

  final unmapped = <String>[];
  final skipped = <String>[];
  for (final proposal in proposals) {
    final memberIds = <String>[];
    for (final modelId in proposal.modelTaskIds) {
      final stableId = modelIdToStableId[modelId] ?? modelId;
      if (!live.contains(stableId)) {
        if (!unmapped.contains(modelId)) unmapped.add(modelId);
        continue;
      }
      if (memberIds.contains(stableId)) continue;
      final canRegroup = allowRegroupExisting ||
          acceptedRegroupTaskIds.contains(stableId);
      if (assigned.contains(stableId) && !canRegroup) continue;
      memberIds.add(stableId);
    }
    final name = proposal.name.trim();
    if (name.isEmpty || memberIds.isEmpty) {
      skipped.add(name.isEmpty ? proposal.name : '$name（无有效成员）');
      continue;
    }
    // 已归属且被批准调整的成员从旧组移除；新任务/未分组任务本来就不在任何组里。
    var base = groups;
    for (final taskId in memberIds) {
      base = <TaskGroup>[
        for (final group in base)
          group.copyWith(
            taskIds: group.taskIds
                .where((t) => t != taskId)
                .toList(growable: false),
          ),
      ];
    }
    groups = normalizeGroups(
      <TaskGroup>[
        ...base,
        TaskGroup(
          id: newTaskGroupId(),
          name: name,
          order: base.length,
          taskIds: memberIds,
        ),
      ],
      liveTaskIds: live,
    );
    for (final taskId in memberIds) {
      final wasAssigned = assigned.contains(taskId);
      assigned.add(taskId);
      sources[taskId] = (wasAssigned ||
              allowRegroupExisting ||
              acceptedRegroupTaskIds.contains(taskId))
          ? kGroupSourceUser
          : kGroupSourceAi;
    }
  }
  final finalGroups = normalizeGroups(groups, liveTaskIds: live);
  final finalSources = <String, String>{
    for (final group in finalGroups)
      for (final taskId in group.taskIds)
        taskId: sources[taskId] ?? kGroupSourceUser,
  };
  return TaskGroupMergeResult(
    groups: finalGroups,
    sources: Map<String, String>.unmodifiable(finalSources),
    unmappedModelIds: List<String>.unmodifiable(unmapped),
    skippedProposals: List<String>.unmodifiable(skipped),
  );
}

/// 提交前预览数据（任务 02 普通分析“确认建议组织关系”用；只读）。
///
/// [groups]/[sources] 是 commit 即将写入的最终组表（成员已是稳定任务 ID）；
/// [baseGroups] 用于和旧版本对比；[unmappedModelIds]/[skippedProposals] 供 UI
/// 说明哪些候选被忽略，不写入产品页面的技术细节。
class TaskGroupCommitPreview {
  const TaskGroupCommitPreview({
    required this.groups,
    required this.sources,
    required this.baseGroups,
    this.unmappedModelIds = const <String>[],
    this.skippedProposals = const <String>[],
    this.proposals = const <TaskGroupProposal>[],
    this.modelIdToStableId = const <String, String>{},
    this.taskNamesById = const <String, String>{},
  });

  final List<TaskGroup> groups;
  final Map<String, String> sources;
  final List<TaskGroup> baseGroups;
  final List<String> unmappedModelIds;
  final List<String> skippedProposals;

  /// 本次 AI 候选组（成员为模型候选 ID）；02 的“拟调整项/逐项接受”可用它+映射计算。
  final List<TaskGroupProposal> proposals;

  /// 候选任务 ID → 稳定任务 ID（与 proposals 配合）。
  final Map<String, String> modelIdToStableId;

  /// 0.5.2 追加：稳定任务 ID → 本轮待确认计划的展示标题。
  ///
  /// 含新生成、尚未提交的任务（`controller.taskNamesById` 只有已提交版本，不能替代）。
  /// 缺失 = 未解析：UI 显示“名称缺失”提示，绝不回退显示内部 ID，也不按位置/标题猜身份。
  final Map<String, String> taskNamesById;
}

/// 任务 02 的“建议组织关系”决策（普通/分块共用；null 决策 = 保留原归属）。
///
/// [adoptAiGroups] false 或决策为 null → commit 只继承基线组表（不建候选组）。
/// [regroupExisting] true 表示用户同意把**所有**冲突的既有归属按 AI 建议调整。
/// [acceptedRegroupTaskIds] 是逐项选择：只调整这些稳定任务 ID 的既有归属，
/// 其余已分组任务保留原归属（与 [regroupExisting] 二选一，后者优先）。
class TaskGroupCommitDecision {
  const TaskGroupCommitDecision({
    this.adoptAiGroups = true,
    this.regroupExisting = false,
    this.acceptedRegroupTaskIds = const <String>{},
  });

  /// false = 保留原归属/不采用 AI 分组（任务照常提交）。
  final bool adoptAiGroups;

  /// true = 同意 AI 对所有冲突的既有归属进行调整（记 `user`）。
  final bool regroupExisting;

  /// 逐项同意调整的任务 ID（只移动这些任务）。
  final Set<String> acceptedRegroupTaskIds;
}

/// 只读映射视图：任务 02 在提交前用它把候选组引用换算成稳定 ID、并读取人工归属。
class TaskGroupMapping {
  const TaskGroupMapping({
    required this.modelIdToStableId,
    required this.groupByTaskId,
    required this.groupNames,
    required this.assignmentSources,
  });

  final Map<String, String> modelIdToStableId;

  /// 当前版本里 taskId → groupId（未分组不在表中）。
  final Map<String, String> groupByTaskId;

  final Map<String, String> groupNames;

  final Map<String, String> assignmentSources;

  bool isUserOwned(String taskId) =>
      (assignmentSources[taskId] ?? kGroupSourceUser) == kGroupSourceUser;
}

/// 从版本快照构造映射视图（只读；任务 02 预览/冲突使用）。
TaskGroupMapping buildTaskGroupMapping({
  required PlanVersion version,
  required Map<String, String> modelIdToStableId,
  required Iterable<String> liveTaskIds,
}) {
  final normalized = normalizeGroups(version.groups, liveTaskIds: liveTaskIds);
  final byTask = <String, String>{};
  final names = <String, String>{};
  for (final group in normalized) {
    names[group.id] = group.name;
    for (final taskId in group.taskIds) {
      byTask[taskId] = group.id;
    }
  }
  return TaskGroupMapping(
    modelIdToStableId: Map<String, String>.unmodifiable(modelIdToStableId),
    groupByTaskId: Map<String, String>.unmodifiable(byTask),
    groupNames: Map<String, String>.unmodifiable(names),
    assignmentSources:
        Map<String, String>.unmodifiable(version.groupAssignmentSources),
  );
}

String? _normalizedSource(String? raw) {
  final value = raw?.trim().toLowerCase();
  if (value == kGroupSourceUser || value == kGroupSourceAi) return value;
  return null;
}
