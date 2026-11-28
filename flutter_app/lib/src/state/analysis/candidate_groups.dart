// 0.5.1 任务 02：AI 候选大任务组 —— 候选解析 / 冲突检查 / 用户确认后的最终组表。
//
// 本文件是**纯 Dart 逻辑**（无 IO、不依赖控制器实例），供两条分析链路共用：
//   * 普通分析：`outcome.plan['groups']`（C 端写回的候选组）→ 预览 → 用户确认；
//   * 分块分析：`DraftPlanPreview.toPlanJson()['groups']`（候选任务 ID）→ 同一套
//     预览/确认逻辑。
//
// 关键口径（与 docs/0_5_1/GROUP_CONTRACT.md 一致）：
//   * 候选组/候选任务引用都是**本次响应内**的临时 ID，提交前用
//     `reconciled.modelIdToStableId` 映射成稳定任务 ID；映射不到的成员进未分组；
//   * 候选组一律生成新的稳定组 ID（`grp-…`），**同名不合并**；
//   * 默认保留既有归属（人工与旧 AI 都保留），只有用户在预览里明确勾选的
//     “采用 AI 建议”任务才移动归属，并由提交门把来源记为 user；
//   * 不按标题/依赖层/顺序猜测归属；空名/无有效成员的候选组跳过不提交。

import '../../model/task_group.dart';
import '../task_groups.dart';

/// 候选组里一项“拟调整的既有归属”。
class CandidateGroupConflict {
  const CandidateGroupConflict({
    required this.taskId,
    required this.taskModelId,
    required this.currentGroupId,
    required this.currentGroupName,
    required this.proposedGroupName,
    required this.userOwned,
    required this.sameGroupName,
  });

  /// 稳定任务 ID（不改 ID 只改归属）。
  final String taskId;

  /// 候选响应里的临时任务 ID（用于回溯模型提议）。
  final String taskModelId;

  final String currentGroupId;
  final String currentGroupName;
  final String proposedGroupName;

  /// 当前归属是否记为人工（`groupAssignmentSources` 缺失按人工处理）。
  final bool userOwned;

  /// AI 建议的组名与现有组名相同——仅用于提示，**不据此合并组**。
  final bool sameGroupName;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'taskId': taskId,
        'taskModelId': taskModelId,
        'currentGroupId': currentGroupId,
        'currentGroupName': currentGroupName,
        'proposedGroupName': proposedGroupName,
        'userOwned': userOwned,
        'sameGroupName': sameGroupName,
      };
}

/// 一组候选组的预览结果。
class CandidateGroupPreview {
  const CandidateGroupPreview({
    required this.proposals,
    required this.proposedGroups,
    required this.baseGroups,
    required this.conflicts,
    required this.unmappedModelIds,
    required this.skippedProposals,
    required this.newTaskModelIds,
  });

  /// 规范化后的候选组（成员是候选任务 ID；无法映射的成员已移除）。
  final List<TaskGroupProposal> proposals;

  /// 如果用户“全部采用 AI 建议”，提交的稳定组表（组 ID 均新生成）。
  final List<TaskGroup> proposedGroups;

  /// 若用户“保留原归属”，提交的组表（只继承基线；AI 只给新任务分组）。
  final List<TaskGroup> baseGroups;

  final List<CandidateGroupConflict> conflicts;

  /// 候选引用无法映射到稳定任务（按未分组处理）。
  final List<String> unmappedModelIds;

  /// 被跳过的候选组（空名/无有效成员；不会提交）。
  final List<String> skippedProposals;

  /// 属于“新任务/未分组”的候选成员（不会产生归属冲突）。
  final List<String> newTaskModelIds;

  bool get hasGroups => proposals.isNotEmpty;

  bool get hasConflicts => conflicts.isNotEmpty;

  /// 有候选组或冲突时需要用户确认；两者都没有保持既有直接提交行为。
  bool get requiresConfirmation => hasGroups || hasConflicts;

  bool get userOwnedConflict => conflicts.any((c) => c.userOwned);
}

/// 由“基线组表 vs 拟提交组表”直接计算归属调整（提交门确认回调里用）。
///
/// 提交门把候选组解析成稳定 ID 后调用本函数，可在写盘前列出“哪些任务的归属会
/// 变化”，无需再访问模型候选 ID；[sources] 为基线 `groupAssignmentSources`
/// （缺失按 user）。
List<CandidateGroupConflict> conflictsBetweenGroupTables({
  required List<TaskGroup> baseGroups,
  required List<TaskGroup> proposedGroups,
  Map<String, String> sources = const <String, String>{},
}) {
  final baseMembership = <String, String>{};
  final baseNames = <String, String>{};
  for (final group in baseGroups) {
    baseNames[group.id] = group.name;
    for (final taskId in group.taskIds) {
      baseMembership[taskId] = group.id;
    }
  }
  final proposedNames = <String, String>{
    for (final group in proposedGroups) group.id: group.name,
  };
  final conflicts = <CandidateGroupConflict>[];
  for (final group in proposedGroups) {
    for (final taskId in group.taskIds) {
      final current = baseMembership[taskId];
      if (current == null || current == group.id) continue;
      final currentName = baseNames[current] ?? '';
      conflicts.add(CandidateGroupConflict(
        taskId: taskId,
        taskModelId: '',
        currentGroupId: current,
        currentGroupName: currentName,
        proposedGroupName: proposedNames[group.id] ?? group.name,
        userOwned: (sources[taskId] ?? kGroupSourceUser) == kGroupSourceUser,
        sameGroupName: currentName == (proposedNames[group.id] ?? group.name),
      ));
    }
  }
  return List<CandidateGroupConflict>.unmodifiable(conflicts);
}

/// 从提交门预览（`TaskGroupCommitPreview`）计算“AI 拟调整的既有归属”。
///
/// 提交门已把候选任务映射成稳定 ID；本函数只做只读对比，供 02 的决策对话框
/// 列出逐项可接受的调整（不猜测、不按标题合并）。
List<CandidateGroupConflict> conflictsFromCommitPreview(
    TaskGroupCommitPreview preview) {
  final baseMembership = <String, String>{};
  final baseNames = <String, String>{};
  for (final group in preview.baseGroups) {
    baseNames[group.id] = group.name;
    for (final taskId in group.taskIds) {
      baseMembership[taskId] = group.id;
    }
  }
  final conflicts = <CandidateGroupConflict>[];
  final seen = <String>{};
  for (final proposal in preview.proposals) {
    for (final modelId in proposal.modelTaskIds) {
      final stableId = preview.modelIdToStableId[modelId];
      if (stableId == null) continue;
      final currentGroupId = baseMembership[stableId];
      if (currentGroupId == null) continue;
      if (!seen.add(stableId)) continue;
      final currentName = baseNames[currentGroupId] ?? '';
      conflicts.add(CandidateGroupConflict(
        taskId: stableId,
        taskModelId: modelId,
        currentGroupId: currentGroupId,
        currentGroupName: currentName,
        proposedGroupName: proposal.name.trim(),
        userOwned:
            (preview.sources[stableId] ?? kGroupSourceUser) == kGroupSourceUser,
        sameGroupName: currentName == proposal.name.trim(),
      ));
    }
  }
  return List<CandidateGroupConflict>.unmodifiable(conflicts);
}

/// 提交门预览里的候选组（成员映射为稳定任务 ID，展示/校验用）。
List<({String name, List<String> taskIds})> commitPreviewGroups(
    TaskGroupCommitPreview preview) {
  final out = <({String name, List<String> taskIds})>[];
  for (final proposal in preview.proposals) {
    final ids = <String>[];
    for (final modelId in proposal.modelTaskIds) {
      final stableId = preview.modelIdToStableId[modelId];
      if (stableId != null && !ids.contains(stableId)) ids.add(stableId);
    }
    out.add((name: proposal.name.trim(), taskIds: ids));
  }
  return List<({String name, List<String> taskIds})>.unmodifiable(out);
}

/// 两组表在“任务归属/组名”上是否等价（顺序不影响）。
///
/// 用于普通分析提交前的快速判断：没有实际变化时**不打扰用户**（保持直接提交）。
/// 空组也算变化（组表本身会随版本记录；但空组没有成员，不会改变任务归属）。
bool groupTablesEquivalent(List<TaskGroup> a, List<TaskGroup> b) {
  if (a.length != b.length) return false;
  final byIdA = <String, TaskGroup>{for (final g in a) g.id: g};
  final byIdB = <String, TaskGroup>{for (final g in b) g.id: g};
  if (byIdA.length != byIdB.length) return false;
  for (final entry in byIdA.entries) {
    final other = byIdB[entry.key];
    if (other == null) return false;
    if (other.name != entry.value.name) return false;
    final idsA = entry.value.taskIds.toSet();
    final idsB = other.taskIds.toSet();
    if (idsA.length != idsB.length || !idsA.containsAll(idsB)) return false;
  }
  return true;
}

/// 从计划 JSON 的 `groups` 读取候选组。
///
/// 兼容三种成员键：`taskIds`（持久化模型）/`task_ids`（C 端 snake 协议）/
/// `members`（提交门提案）。空名候选直接跳过（不创建空名组）。
List<TaskGroupProposal> groupProposalsFromPlan(Map<String, dynamic> plan) {
  final raw = plan['groups'];
  if (raw is! List) return const <TaskGroupProposal>[];
  final out = <TaskGroupProposal>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final name = (item['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) continue;
    final rawMembers =
        item['taskIds'] ?? item['task_ids'] ?? item['members'] ?? const <dynamic>[];
    final members = <String>[
      if (rawMembers is List)
        for (final member in rawMembers)
          if (member is String && member.trim().isNotEmpty) member.trim(),
    ];
    final seen = <String>{};
    final unique = <String>[
      for (final id in members)
        if (seen.add(id)) id,
    ];
    out.add(TaskGroupProposal(name: name, modelTaskIds: unique));
  }
  return List<TaskGroupProposal>.unmodifiable(out);
}

/// 检查候选组相对基线的归属变化，生成预览/冲突数据。
///
/// [baseGroups] 当前版本的组表；[baseSources] 当前版本的
/// `groupAssignmentSources`（缺失按 user）；[liveTaskIds] 本次提交后仍存在的稳定
/// 任务 ID；[modelIdToStableId] 提交门 reconcile 给出的候选→稳定映射。
CandidateGroupPreview inspectCandidateGroups({
  required Map<String, dynamic> plan,
  required Map<String, String> modelIdToStableId,
  required List<TaskGroup> baseGroups,
  required Iterable<String> liveTaskIds,
  Map<String, String> baseSources = const <String, String>{},
}) {
  final live = liveTaskIds.toSet();
  final proposals = <TaskGroupProposal>[];
  final conflicts = <CandidateGroupConflict>[];
  final unmapped = <String>[];
  final newTaskModelIds = <String>[];
  final skipped = <String>[];
  final baseMembership = <String, String>{};
  final baseNames = <String, String>{};
  final inherited = inheritGroups(baseGroups, liveTaskIds: live);
  for (final group in inherited) {
    baseNames[group.id] = group.name;
    for (final taskId in group.taskIds) {
      baseMembership[taskId] = group.id;
    }
  }

  for (final raw in groupProposalsFromPlan(plan)) {
    final validModelIds = <String>[];
    for (final modelId in raw.modelTaskIds) {
      final stableId = modelIdToStableId[modelId];
      if (stableId == null || !live.contains(stableId)) {
        if (!unmapped.contains(modelId)) unmapped.add(modelId);
        continue;
      }
      if (validModelIds.contains(modelId)) continue;
      validModelIds.add(modelId);
      final currentGroupId = baseMembership[stableId];
      if (currentGroupId == null) {
        if (!newTaskModelIds.contains(modelId)) newTaskModelIds.add(modelId);
        continue;
      }
      final currentName = baseNames[currentGroupId] ?? '';
      conflicts.add(CandidateGroupConflict(
        taskId: stableId,
        taskModelId: modelId,
        currentGroupId: currentGroupId,
        currentGroupName: currentName,
        proposedGroupName: raw.name,
        userOwned:
            (baseSources[stableId] ?? kGroupSourceUser) == kGroupSourceUser,
        sameGroupName: currentName == raw.name,
      ));
    }
    if (validModelIds.isNotEmpty) {
      proposals.add(TaskGroupProposal(
        name: raw.name,
        modelTaskIds: List<String>.unmodifiable(validModelIds),
      ));
    } else {
      skipped.add('${raw.name}（无有效成员）');
    }
  }

  // “全部采用 AI 建议”的最终组表：允许移动既有归属（预览不写盘）。
  final applied = mergeProposedGroups(
    baseGroups: baseGroups,
    proposals: proposals,
    modelIdToStableId: modelIdToStableId,
    liveTaskIds: live,
    baseSources: baseSources,
    allowRegroupExisting: true,
  );
  final keep = mergeProposedGroups(
    baseGroups: baseGroups,
    proposals: proposals,
    modelIdToStableId: modelIdToStableId,
    liveTaskIds: live,
    baseSources: baseSources,
    allowRegroupExisting: false,
  );

  return CandidateGroupPreview(
    proposals: List<TaskGroupProposal>.unmodifiable(proposals),
    proposedGroups: applied.groups,
    baseGroups: keep.groups,
    conflicts: List<CandidateGroupConflict>.unmodifiable(conflicts),
    unmappedModelIds: List<String>.unmodifiable(
        <String>{...unmapped, ...applied.unmappedModelIds}),
    skippedProposals: List<String>.unmodifiable(
        <String>{...skipped, ...applied.skippedProposals}),
    newTaskModelIds: List<String>.unmodifiable(newTaskModelIds),
  );
}

/// 用户确认后的最终稳定组表（配合 `resolveCommittedGroups` 回调）。
///
/// [acceptedRegroupTaskIds]：用户明确勾选“采用 AI 建议”的稳定任务 ID。
/// 未勾选的既有归属保持原组；新任务/未分组任务仍按候选组归组。
/// 结果已规范化；提交门还会再 `validateGroups` 一次，非法则整单拒绝。
List<TaskGroup> resolveConfirmedGroups({
  required List<TaskGroup> baseGroups,
  required List<TaskGroupProposal> proposals,
  required Map<String, String> modelIdToStableId,
  required Iterable<String> liveTaskIds,
  Map<String, String> baseSources = const <String, String>{},
  Set<String> acceptedRegroupTaskIds = const <String>{},
}) {
  final live = liveTaskIds.toSet();
  var groups = inheritGroups(baseGroups, liveTaskIds: live);

  // 只把用户确认采用 AI 建议的任务从旧组移出；未确认的保持原归属。
  if (acceptedRegroupTaskIds.isNotEmpty) {
    groups = <TaskGroup>[
      for (final group in groups)
        group.copyWith(
          taskIds: group.taskIds
              .where((id) => !acceptedRegroupTaskIds.contains(id))
              .toList(growable: false),
        ),
    ];
  }

  final grouped = <String>{
    for (final group in groups) ...group.taskIds,
  };
  final filtered = <TaskGroupProposal>[];
  for (final proposal in proposals) {
    final members = <String>[];
    for (final modelId in proposal.modelTaskIds) {
      final stableId = modelIdToStableId[modelId] ?? modelId;
      if (!live.contains(stableId)) continue;
      if (members.contains(stableId)) continue;
      if (grouped.contains(stableId)) continue; // 未确认的旧归属不被移动
      members.add(stableId);
    }
    if (members.isEmpty) continue;
    filtered.add(TaskGroupProposal(
      name: proposal.name,
      modelTaskIds: List<String>.unmodifiable(members),
    ));
  }

  // 此时 filtered 的成员都是新/未分组/已确认移动的任务，不需要再移动旧归属。
  final merge = mergeProposedGroups(
    baseGroups: groups,
    proposals: filtered,
    modelIdToStableId: <String, String>{},
    liveTaskIds: live,
    baseSources: baseSources,
    allowRegroupExisting: false,
  );
  return merge.groups;
}
