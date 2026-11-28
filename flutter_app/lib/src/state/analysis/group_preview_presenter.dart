// 0.5.2 任务 03：AI 分组预览的“真实任务名称”解析层。
//
// 背景：提交门预览里只有稳定任务 ID / 候选任务 ID / 组名，没有任务展示标题；
// 而分组预览必须按 ID 关联**本轮待确认计划**里的任务记录再显示标题（新生成、
// 尚未提交的任务也要能找到）。本文件把“组→成员 ID”转换成“组→真实名称行”，
// 并统一处理无法解析的成员：
//   * 绝不显示 task-… / 候选 ID 等内部标识；
//   * 绝不按列表位置猜名字，也不生成替代名称；
//   * 未解析成员显示明确的“缺失名称”提示，交给既有引用处理规则。
// 重名任务按 ID 区分：名称取自按 ID 查表，同名不同 ID 会各自显示（可能同名）。

import '../task_groups.dart';

/// 预览行里一位成员（小任务）的展示信息。
class TaskGroupPreviewMember {
  const TaskGroupPreviewMember({
    required this.text,
    required this.resolved,
    this.stableTaskId,
    this.modelTaskId,
  });

  /// 可直接展示的文本：解析成功=计划里的任务标题；失败=明确的缺失提示。
  final String text;

  /// true = 已按 ID 从本轮待确认计划解析到真实标题。
  final bool resolved;

  /// 稳定任务 ID（仅内部排序/测试用，**不得直接展示**）。
  final String? stableTaskId;

  /// 候选任务 ID（仅内部用，**不得直接展示**）。
  final String? modelTaskId;
}

/// 预览行：一个大任务（建议名称）及其成员（按建议顺序)。
class TaskGroupPreviewRow {
  const TaskGroupPreviewRow({
    required this.groupName,
    required this.members,
  });

  final String groupName;
  final List<TaskGroupPreviewMember> members;

  bool get hasUnresolvedMembers => members.any((m) => !m.resolved);
}

/// 未解析成员的明确提示（不显示内部 ID、不猜名称）。
const String kGroupMemberNameMissing = '（成员任务名称未解析）';

/// 候选成员无法对应到本轮计划任务时的提示。
const String kGroupMemberUnmapped = '（成员任务无法对应到本轮计划）';

/// 从提交门预览读取“稳定任务 ID → 任务标题”。
///
/// `TaskGroupCommitPreview.taskNamesById` 含**本轮待确认计划**的全部任务标题
/// （新生成、尚未提交任务也在内）；缺失时回退 [fallback]（通常是当前已提交
/// 版本名称表），两者都没有的成员在展示时给明确缺失提示，绝不回退内部 ID。
Map<String, String> taskNamesFromCommitPreview(
  TaskGroupCommitPreview preview, {
  Map<String, String> fallback = const <String, String>{},
}) {
  final out = <String, String>{...fallback};
  for (final entry in preview.taskNamesById.entries) {
    final key = entry.key.trim();
    final value = entry.value.trim();
    if (key.isNotEmpty && value.isNotEmpty) out[key] = value;
  }
  return Map<String, String>.unmodifiable(out);
}

/// 建议大任务 + 成员真实名称行（保持 proposals 顺序与组内成员顺序）。
///
/// [taskNamesById]：稳定任务 ID → 本轮待确认计划的展示标题。调用方应为
/// “本轮 reconcile 后的全部任务（含新生成未提交任务）”；仅有已提交版本时，
/// 未命中的成员会显示明确缺失提示，而不是内部 ID。
List<TaskGroupPreviewRow> buildTaskGroupPreviewRows({
  required List<TaskGroupProposal> proposals,
  required Map<String, String> modelIdToStableId,
  required Map<String, String> taskNamesById,
}) {
  final rows = <TaskGroupPreviewRow>[];
  for (final proposal in proposals) {
    final groupName = proposal.name.trim();
    if (groupName.isEmpty) continue;
    final members = <TaskGroupPreviewMember>[];
    for (final modelId in proposal.modelTaskIds) {
      final stableId = modelIdToStableId[modelId];
      if (stableId == null || stableId.trim().isEmpty) {
        members.add(TaskGroupPreviewMember(
          text: kGroupMemberUnmapped,
          resolved: false,
          modelTaskId: modelId,
        ));
        continue;
      }
      final name = (taskNamesById[stableId] ?? '').trim();
      members.add(TaskGroupPreviewMember(
        text: name.isEmpty ? kGroupMemberNameMissing : name,
        resolved: name.isNotEmpty,
        stableTaskId: stableId,
        modelTaskId: modelId,
      ));
    }
    rows.add(TaskGroupPreviewRow(
      groupName: groupName,
      members: List<TaskGroupPreviewMember>.unmodifiable(members),
    ));
  }
  return List<TaskGroupPreviewRow>.unmodifiable(rows);
}

/// 冲突/既有归属展示用名称：解析不到时给明确缺失提示，绝不回退内部 ID。
String displayTaskNameOrMissing(
  String stableTaskId,
  Map<String, String> taskNamesById,
) {
  final name = (taskNamesById[stableTaskId] ?? '').trim();
  return name.isEmpty ? kGroupMemberNameMissing : name;
}

/// 校验一段展示文本里不含内部 ID（测试/防御用；命中说明解析层降级错误）。
bool containsInternalTaskId(String text) {
  final lower = text.toLowerCase();
  if (lower.contains('task-')) return true;
  // 候选 ID 形如 draft-task-N；单独出现 'draft-' 也视为内部标识。
  if (lower.contains('draft-')) return true;
  return false;
}
