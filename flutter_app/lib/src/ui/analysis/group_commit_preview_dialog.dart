// 0.5.1 任务 02：AI 候选组提交前的“建议组织关系”预览对话框。
//
// 用在**普通分析**的提交前确认（分块分析在 chunked_analysis_dialog 的预览区展示，
// 由用户点“确认生成计划”一次性提交）。本对话框只读展示、不写盘：
//   * 展示 AI 建议的大任务 → 小任务关系（任务用当前候选名称）；
//   * 已有归属会被 AI 调整的，逐项列出“当前组 → 建议组”，默认**保留原归属**，
//     用户可勾选采用 AI 建议（人工归属会标出）；
//   * 取消返回 cancelled：调用方不得提交任何组表变更（任务仍按既有流程处理）；
//   * 不显示系统提示词/协议文本/模型原始输出。
//
// 调用方拿到 [GroupCommitDecision] 后：
//   * 简单模式：`applyAi` 作为 `confirmGroups` 的返回值（true=采用 AI 组表）；
//   * 精确模式：`acceptedTaskIds` 传给 `resolveConfirmedGroups(...)`，再用
//     `resolveCommittedGroups` 回调提交（未勾选的既有归属保持原组）。

import 'package:flutter/material.dart';

import '../../state/analysis/candidate_groups.dart';
import '../../state/analysis/group_preview_presenter.dart';
import '../../state/task_groups.dart';
import '../theme.dart';

/// 打开“提交前确认建议组织关系”的**决策对象**对话框（0.5.1 决策接缝
/// `AppController.groupCommitDecisionHook` 的实现）。
///
/// 返回 null = 不采用 AI 分组（只继承基线组表，任务照常提交）；
/// 否则返回 [TaskGroupCommitDecision]：
///   * adoptAiGroups 恒为 true（新任务/未分组任务按 AI 建议分组）；
///   * acceptedRegroupTaskIds = 用户逐项勾选“调整为 AI 建议”的稳定任务 ID；
///   * regroupExisting = 用户选择“调整全部冲突归属”。
/// 没有候选组时不弹窗，直接返回默认决策。
Future<TaskGroupCommitDecision?> showTaskGroupDecisionDialog(
  BuildContext context,
  TaskGroupCommitPreview preview, {
  Map<String, String> taskNamesById = const <String, String>{},
}) async {
  if (preview.proposals.isEmpty) return const TaskGroupCommitDecision();
  return showDialog<TaskGroupCommitDecision>(
    context: context,
    builder: (_) => _TaskGroupDecisionDialog(
      preview: preview,
      taskNamesById: taskNamesById,
    ),
  );
}

class _TaskGroupDecisionDialog extends StatefulWidget {
  const _TaskGroupDecisionDialog({
    required this.preview,
    required this.taskNamesById,
  });

  final TaskGroupCommitPreview preview;
  final Map<String, String> taskNamesById;

  @override
  State<_TaskGroupDecisionDialog> createState() =>
      _TaskGroupDecisionDialogState();
}

class _TaskGroupDecisionDialogState extends State<_TaskGroupDecisionDialog> {
  final Set<String> _accepted = <String>{};
  bool _regroupAll = false;

  String _name(String taskId) =>
      displayTaskNameOrMissing(taskId, widget.taskNamesById);

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final conflicts = conflictsFromCommitPreview(preview);
    final rows = buildTaskGroupPreviewRows(
      proposals: preview.proposals,
      modelIdToStableId: preview.modelIdToStableId,
      taskNamesById: widget.taskNamesById,
    );
    return AlertDialog(
      key: const Key('group-decision-dialog'),
      title: const Text('确认 AI 建议的任务分组',
          style: TextStyle(fontSize: 14.5)),
      content: SizedBox(
        width: 620,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI 按项目内容建议了以下大任务与所属小任务。确认后随本次计划版本'
                  '一起提交；不采用 AI 分组不会修改现有分组，任务本身仍照常提交。',
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: TsColors.textSecondary),
                ),
                const SizedBox(height: 8),
                Text('建议的大任务',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: TsColors.textFaint)),
                const SizedBox(height: 4),
                if (rows.isEmpty)
                  Text('本次响应没有可提交的分组建议。',
                      style: TextStyle(
                          fontSize: 12, color: TsColors.textSecondary)),
                for (var i = 0; i < rows.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      rows[i].groupName,
                      key: Key('group-decision-group-$i'),
                      style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (rows[i].members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text('无有效成员，不会提交',
                          key: Key('group-decision-empty-$i'),
                          style: TextStyle(
                              fontSize: 12, color: TsColors.textFaint)),
                    ),
                  for (var j = 0; j < rows[i].members.length; j++)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text(
                        '· ${rows[i].members[j].text}',
                        key: Key('group-decision-member-$i-$j'),
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: rows[i].members[j].resolved
                              ? TsColors.textPrimary
                              : TsColors.textSecondary,
                        ),
                      ),
                    ),
                ],
                if (conflicts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('拟调整的既有归属',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: TsColors.textFaint)),
                  const SizedBox(height: 2),
                  Text(
                    '这些任务已有归属；默认保留原组。勾选后改为采用本次 AI 建议，'
                    '提交时记为人工确认的调整（任务 ID/排程不变）。',
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: TsColors.textSecondary),
                  ),
                  for (final conflict in conflicts)
                    CheckboxListTile(
                      key: Key('group-decision-conflict-${conflict.taskId}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _accepted.contains(conflict.taskId),
                      onChanged: (value) => setState(() {
                        _regroupAll = false;
                        if (value == true) {
                          _accepted.add(conflict.taskId);
                        } else {
                          _accepted.remove(conflict.taskId);
                        }
                      }),
                      title: Text(
                        '${_name(conflict.taskId)}：'
                        '${conflict.currentGroupName} → ${conflict.proposedGroupName}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      subtitle: Text(
                        conflict.userOwned ? '当前为人工归属' : '当前为此前 AI 归属',
                        style:
                            TextStyle(fontSize: 11, color: TsColors.textFaint),
                      ),
                    ),
                  if (conflicts.length > 1)
                    CheckboxListTile(
                      key: const Key('group-decision-regroup-all'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _regroupAll,
                      onChanged: (value) => setState(() {
                        _regroupAll = value == true;
                        if (_regroupAll) _accepted.clear();
                      }),
                      title: const Text('调整全部冲突归属', style: TextStyle(fontSize: 12.5)),
                    ),
                ],
                if (preview.unmappedModelIds.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '有 ${preview.unmappedModelIds.length} 个候选任务引用无法对应到'
                      '有效任务，将保持未分组。',
                      key: const Key('group-decision-unmapped'),
                      style: TextStyle(
                          fontSize: 11.5, color: TsColors.textSecondary),
                    ),
                  ),
                if (preview.skippedProposals.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '已跳过 ${preview.skippedProposals.length} 个空的候选组（无有效成员）。',
                      key: const Key('group-decision-skipped'),
                      style:
                          TextStyle(fontSize: 11.5, color: TsColors.textFaint),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('group-decision-cancel'),
          style: TsButtons.outline(),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('不采用 AI 分组'),
        ),
        FilledButton(
          key: const Key('group-decision-confirm'),
          style: TsButtons.solid(),
          onPressed: () => Navigator.of(context).pop(TaskGroupCommitDecision(
            adoptAiGroups: true,
            regroupExisting: _regroupAll,
            acceptedRegroupTaskIds: Set<String>.unmodifiable(_accepted),
          )),
          child: const Text('采用 AI 建议'),
        ),
      ],
    );
  }
}

/// 打开“提交前确认建议组织关系”对话框（普通分析提交接缝
/// `AppController.groupCommitPreviewHook` 的实现）。
///
/// [preview] 来自 `commitAnalysisResult` 的 `TaskGroupCommitPreview`：组表与成员
/// 已是**稳定任务 ID**；[taskNamesById] 提供任务名（缺失时显示任务 ID）。
/// 返回 true = 采用 AI 建议组表；false = 保留原归属（任务本身仍会提交）。
/// 没有实际组表变化时不弹窗，直接返回 true（保持既有直接提交体验）。
Future<bool> showTaskGroupCommitDecision(
  BuildContext context,
  TaskGroupCommitPreview preview, {
  Map<String, String> taskNamesById = const <String, String>{},
}) async {
  if (groupTablesEquivalent(preview.groups, preview.baseGroups)) return true;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => TaskGroupCommitDecisionDialog(
      preview: preview,
      taskNamesById: taskNamesById,
    ),
  );
  return accepted ?? false;
}

/// 组表确认对话框：只展示建议的大任务/成员与拟调整的既有归属，不写盘。
class TaskGroupCommitDecisionDialog extends StatelessWidget {
  const TaskGroupCommitDecisionDialog({
    super.key,
    required this.preview,
    this.taskNamesById = const <String, String>{},
  });

  final TaskGroupCommitPreview preview;
  final Map<String, String> taskNamesById;

  String _name(String taskId) =>
      displayTaskNameOrMissing(taskId, taskNamesById);

  /// 旧 bool 路径的组行：优先用候选组（能按 ID 映射到本轮任务名）；否则按
  /// 稳定组表 + 名称表渲染。任何情况下都不回退显示内部 ID。
  List<TaskGroupPreviewRow> _rows() {
    if (preview.proposals.isNotEmpty) {
      return buildTaskGroupPreviewRows(
        proposals: preview.proposals,
        modelIdToStableId: preview.modelIdToStableId,
        taskNamesById: taskNamesById,
      );
    }
    return <TaskGroupPreviewRow>[
      for (final group in preview.groups)
        TaskGroupPreviewRow(
          groupName: group.name,
          members: <TaskGroupPreviewMember>[
            for (final id in group.taskIds)
              TaskGroupPreviewMember(
                text: _name(id),
                resolved: (taskNamesById[id] ?? '').trim().isNotEmpty,
                stableTaskId: id,
              ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = conflictsBetweenGroupTables(
      baseGroups: preview.baseGroups,
      proposedGroups: preview.groups,
      sources: preview.sources,
    );
    final rows = _rows();
    return AlertDialog(
      key: const Key('group-commit-decision'),
      title: const Text('确认 AI 建议的任务分组',
          style: TextStyle(fontSize: 14.5)),
      content: SizedBox(
        width: 620,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI 按项目内容建议了以下大任务与所属小任务。采用后它们会随本次'
                  '计划版本一起提交；保留原归属不会修改现有分组，任务本身仍照常提交。',
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: TsColors.textSecondary),
                ),
                const SizedBox(height: 8),
                Text('建议的大任务',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: TsColors.textFaint)),
                const SizedBox(height: 4),
                if (rows.isEmpty)
                  Text('本次响应没有可提交的分组建议。',
                      style: TextStyle(
                          fontSize: 12, color: TsColors.textSecondary)),
                for (var i = 0; i < rows.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      rows[i].groupName,
                      key: Key('group-commit-group-$i'),
                      style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (rows[i].members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text('无有效成员，不会提交',
                          style: TextStyle(
                              fontSize: 12, color: TsColors.textFaint)),
                    ),
                  for (var j = 0; j < rows[i].members.length; j++)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text(
                        '· ${rows[i].members[j].text}',
                        key: Key('group-commit-member-$i-$j'),
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: rows[i].members[j].resolved
                              ? TsColors.textPrimary
                              : TsColors.textSecondary,
                        ),
                      ),
                    ),
                ],
                if (conflicts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('AI 建议的归属调整',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: TsColors.textFaint)),
                  const SizedBox(height: 2),
                  Text(
                    '下列任务当前已有归属。本次提交默认保留原归属、不移动它们；'
                    '选择“采用 AI 建议”时只把 AI 新提出的大任务用于新任务/未分组任务。'
                    '如需逐项调整，可在任务清单中手动改组（不改变任务 ID 与排程）。',
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: TsColors.textSecondary),
                  ),
                  for (final conflict in conflicts)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        '${_name(conflict.taskId)}：当前「${conflict.currentGroupName}」，'
                        'AI 建议「${conflict.proposedGroupName}」'
                        '${conflict.userOwned ? '（人工归属）' : '（此前 AI 归属）'}',
                        key: Key('group-commit-conflict-${conflict.taskId}'),
                        style: const TextStyle(fontSize: 12.5, height: 1.4),
                      ),
                    ),
                ],
                if (preview.unmappedModelIds.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '有 ${preview.unmappedModelIds.length} 个候选任务引用无法对应到'
                    '有效任务，将保持未分组。',
                    key: const Key('group-commit-unmapped'),
                    style: TextStyle(
                        fontSize: 11.5, color: TsColors.textSecondary),
                  ),
                ],
                if (preview.skippedProposals.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '已跳过 ${preview.skippedProposals.length} 个空的候选组（无有效成员）。',
                    key: const Key('group-commit-skipped'),
                    style:
                        TextStyle(fontSize: 11.5, color: TsColors.textFaint),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('group-commit-keep'),
          style: TsButtons.outline(),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('保留原归属'),
        ),
        FilledButton(
          key: const Key('group-commit-apply'),
          style: TsButtons.solid(),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('采用 AI 建议'),
        ),
      ],
    );
  }
}


/// 用户在预览里的选择。
class GroupCommitDecision {
  const GroupCommitDecision({
    required this.cancelled,
    required this.applyAi,
    this.acceptedTaskIds = const <String>{},
  });

  /// true = 用户取消预览，不应提交任何组表变更。
  final bool cancelled;

  /// true = 至少采用了一个 AI 建议组（新任务/未分组任务始终按 AI 建议归组，
  /// 因此有候选组时为 true 即“采用 AI 组表”）。
  final bool applyAi;

  /// 用户明确勾选“采用 AI 建议”的稳定任务 ID（用于逐项冲突处理）。
  final Set<String> acceptedTaskIds;

  static const GroupCommitDecision cancel =
      GroupCommitDecision(cancelled: true, applyAi: false);
}

/// 建议组织关系的确认对话框。
class GroupCommitPreviewDialog extends StatefulWidget {
  const GroupCommitPreviewDialog({
    super.key,
    required this.preview,
    this.taskNamesByModelId = const <String, String>{},
    this.taskNamesByStableId = const <String, String>{},
  });

  final CandidateGroupPreview preview;

  /// 候选任务 ID → 任务名称（展示用；缺失时显示候选 ID）。
  final Map<String, String> taskNamesByModelId;

  /// 稳定任务 ID → 任务名称（冲突项展示用；缺失时显示任务 ID）。
  final Map<String, String> taskNamesByStableId;

  /// 打开对话框；返回 null 表示用户用 Esc/点遮罩关闭（等同取消）。
  static Future<GroupCommitDecision?> show(
    BuildContext context, {
    required CandidateGroupPreview preview,
    Map<String, String> taskNamesByModelId = const <String, String>{},
    Map<String, String> taskNamesByStableId = const <String, String>{},
  }) {
    return showDialog<GroupCommitDecision>(
      context: context,
      builder: (_) => GroupCommitPreviewDialog(
        preview: preview,
        taskNamesByModelId: taskNamesByModelId,
        taskNamesByStableId: taskNamesByStableId,
      ),
    );
  }

  @override
  State<GroupCommitPreviewDialog> createState() =>
      _GroupCommitPreviewDialogState();
}

class _GroupCommitPreviewDialogState extends State<GroupCommitPreviewDialog> {
  /// 默认保留原归属：冲突项默认不勾选“采用 AI 建议”。
  final Set<String> _accepted = <String>{};

  String _taskName(String modelId) {
    final name = (widget.taskNamesByModelId[modelId] ?? '').trim();
    return name.isEmpty ? kGroupMemberNameMissing : name;
  }

  String _stableTaskName(String taskId) =>
      displayTaskNameOrMissing(taskId, widget.taskNamesByStableId);

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final hasNewGroups = preview.proposals.any((p) => p.modelTaskIds.isNotEmpty);
    return AlertDialog(
      key: const Key('group-commit-preview'),
      title: const Text('确认 AI 建议的任务分组',
          style: TextStyle(fontSize: 14.5)),
      content: SizedBox(
        width: 620,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI 按项目内容建议了以下大任务与所属小任务。确认后它们会随计划'
                  '版本一起提交；取消不会修改现有计划。',
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: TsColors.textSecondary),
                ),
                const SizedBox(height: 8),
                Text('建议的大任务',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: TsColors.textFaint)),
                const SizedBox(height: 4),
                if (!hasNewGroups)
                  Text('本次响应没有可提交的分组建议。',
                      style: TextStyle(
                          fontSize: 12, color: TsColors.textSecondary)),
                for (var i = 0; i < preview.proposals.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      preview.proposals[i].name,
                      key: Key('group-preview-group-$i'),
                      style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (preview.proposals[i].modelTaskIds.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text('无有效成员，不会提交',
                          style: TextStyle(
                              fontSize: 12, color: TsColors.textFaint)),
                    ),
                  for (var j = 0;
                      j < preview.proposals[i].modelTaskIds.length;
                      j++)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, top: 2),
                      child: Text(
                        '· ${_taskName(preview.proposals[i].modelTaskIds[j])}',
                        key: Key('group-preview-member-$i-$j'),
                        style: const TextStyle(
                            fontSize: 12.5, height: 1.4),
                      ),
                    ),
                ],
                if (preview.conflicts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('拟调整的既有归属',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: TsColors.textFaint)),
                  const SizedBox(height: 2),
                  Text(
                    '这些任务已有归属（人工或此前 AI 归属）。默认保留原归属；'
                    '勾选后改为采用本次 AI 建议，提交时记为人工确认的调整。',
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: TsColors.textSecondary),
                  ),
                  for (final conflict in preview.conflicts)
                    _conflictRow(conflict),
                ],
                if (preview.unmappedModelIds.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '有 ${preview.unmappedModelIds.length} 个候选任务引用无法对应到'
                    '有效任务，将保持未分组。',
                    key: const Key('group-preview-unmapped'),
                    style: TextStyle(
                        fontSize: 11.5, color: TsColors.textSecondary),
                  ),
                ],
                if (preview.skippedProposals.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '已跳过 ${preview.skippedProposals.length} 个空的候选组（无有效成员）。',
                    key: const Key('group-preview-skipped'),
                    style: TextStyle(
                        fontSize: 11.5, color: TsColors.textFaint),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('group-preview-cancel'),
          style: TsButtons.outline(),
          onPressed: () => Navigator.of(context).pop(GroupCommitDecision.cancel),
          child: const Text('取消并保留原归属'),
        ),
        FilledButton(
          key: const Key('group-preview-confirm'),
          style: TsButtons.solid(),
          onPressed: () => Navigator.of(context).pop(GroupCommitDecision(
            cancelled: false,
            applyAi: true,
            acceptedTaskIds: Set<String>.unmodifiable(_accepted),
          )),
          child: const Text('确认提交'),
        ),
      ],
    );
  }

  Widget _conflictRow(CandidateGroupConflict conflict) {
    final checked = _accepted.contains(conflict.taskId);
    return CheckboxListTile(
      key: Key('group-preview-conflict-${conflict.taskId}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      value: checked,
      onChanged: (value) {
        setState(() {
          if (value == true) {
            _accepted.add(conflict.taskId);
          } else {
            _accepted.remove(conflict.taskId);
          }
        });
      },
      title: Text(
        '${_stableTaskName(conflict.taskId)}：'
        '${conflict.currentGroupName} → ${conflict.proposedGroupName}',
        style: const TextStyle(fontSize: 12.5),
      ),
      subtitle: Text(
        conflict.userOwned
            ? '当前为人工归属；勾选后采用 AI 建议'
            : '当前为此前 AI 归属；勾选后采用本次建议',
        style: TextStyle(fontSize: 11, color: TsColors.textFaint),
      ),
    );
  }
}
