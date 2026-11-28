// 把“提交前确认建议组织关系”接到 AppController 的提交接缝。
//
// 决策接缝（推荐）：`installTaskGroupCommitDecisionHook`
//   controller.groupCommitDecisionHook = (preview) async => TaskGroupCommitDecision?
//   - 返回 null = 不采用 AI 分组（只继承基线组表，任务照常提交）；
//   - 返回决策 = 采用 AI 建议；可逐项/全部同意调整已有归属（记 user）。
// 旧 Bool 接缝 `installTaskGroupCommitPreviewHook` 保留兼容（不删除）。
//
// 由 AppShell.initState 调用一次，AppShell.dispose 时 uninstallAllTaskGroupCommitHooks。
// 语义：候选组为空/无变化时直接返回默认决策（不打扰）；上下文失效/异常返回 null
// （保留原归属，绝不静默采用 AI，也不阻断任务提交）。

import 'package:flutter/widgets.dart';

import '../../state/analysis/group_preview_presenter.dart';
import '../../state/app_controller.dart';
import '../../state/task_groups.dart';
import 'group_commit_preview_dialog.dart';

/// 注册普通/分块分析提交前的“建议组织关系”决策（推荐）。
void installTaskGroupCommitDecisionHook({
  required AppController controller,
  required BuildContext Function() contextProvider,
  Map<String, String> Function()? taskNamesById,
}) {
  controller.groupCommitDecisionHook =
      (TaskGroupCommitPreview preview) async {
    final context = contextProvider();
    if (!context.mounted) return null;
    try {
      return await showTaskGroupDecisionDialog(
        context,
        preview,
        // 本轮待确认计划的任务标题（含新生成未提交任务）来自提交门 preview；
        // 已提交版本名称作为 fallback（旧契约没有该字段时也不显示内部 ID）。
        taskNamesById: taskNamesFromCommitPreview(
          preview,
          fallback: taskNamesById?.call() ?? const <String, String>{},
        ),
      );
    } catch (_) {
      // 无法展示时保留原归属（不静默采用 AI，也不阻断任务提交）。
      return null;
    }
  };
}

/// 注销决策接缝。
void uninstallTaskGroupCommitDecisionHook(AppController controller) {
  controller.groupCommitDecisionHook = null;
}

/// 旧 Bool 接缝（兼容保留）：返回 true=采用候选组，false=保留原归属。
void installTaskGroupCommitPreviewHook({
  required AppController controller,
  required BuildContext Function() contextProvider,
  Map<String, String> Function()? taskNamesById,
}) {
  controller.groupCommitPreviewHook = (TaskGroupCommitPreview preview) async {
    final context = contextProvider();
    if (!context.mounted) return false;
    try {
      return await showTaskGroupCommitDecision(
        context,
        preview,
        taskNamesById: taskNamesFromCommitPreview(
          preview,
          fallback: taskNamesById?.call() ?? const <String, String>{},
        ),
      );
    } catch (_) {
      return false;
    }
  };
}

/// 注销旧 Bool 接缝。
void uninstallTaskGroupCommitPreviewHook(AppController controller) {
  controller.groupCommitPreviewHook = null;
}

/// 同时注销两种接缝（App 退出时用）。
void uninstallAllTaskGroupCommitHooks(AppController controller) {
  uninstallTaskGroupCommitDecisionHook(controller);
  uninstallTaskGroupCommitPreviewHook(controller);
}
