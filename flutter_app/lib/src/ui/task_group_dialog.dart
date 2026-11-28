// 大任务（任务组）管理对话框与组行操作菜单（0.5.1 任务 03）。
//
// 设计约定：
//   * 本文件只负责“用户看得见、可操作”的对话框/菜单，不直接访问 AppController；
//     新建/重命名/删除都通过回调交给接线方（正式计划/版本保存入口）。
//   * 回调返回 `null` 表示成功，返回字符串表示失败原因——失败时对话框保持打开、
//     展示原因、允许重试；成功才关闭并返回结果，因此不会留下半套界面状态。
//   * 连续点击由 `_submitting/_busy` 节流，保证不会重复建组/重复删除。
//   * 名称非空、不超过契约上限；组名允许同名（契约用稳定组 ID 区分），
//     长名称在界面上省略+tooltip，不破坏布局。

import 'package:flutter/material.dart';

import '../model/task_group.dart' show kMaxTaskGroupNameLength;
import './widgets/bezier_menu.dart';
import './widgets/bezier_ui.dart';
import 'theme.dart';

/// 删除大任务时用户的选择。
enum TaskGroupDeleteChoice {
  /// 只解除成员关系，保留全部小任务（进入未分组）。
  keepTasks,

  /// 连同组内小任务一起删除（沿用既有依赖/执行记录保护）。
  deleteTasks,

  /// 取消，不做任何修改。
  cancel,
}

/// 组行动作（组行右侧“⋯”菜单）。
enum TaskGroupAction {
  /// 在组内新建小任务。
  createChild,

  /// 重命名大任务。
  rename,

  /// 删除大任务。
  delete,
}

/// 新建 / 重命名大任务的对话框。
///
/// [onSubmit] 收到去掉首尾空格的名称；返回 `null` 表示保存成功，返回字符串表示
/// 失败原因（例如控制器拒绝、写入失败），对话框会保持打开并就地显示。
class TaskGroupNameDialog extends StatefulWidget {
  const TaskGroupNameDialog({
    super.key,
    required this.title,
    required this.confirmLabel,
    required this.onSubmit,
    this.initialName = '',
    this.nameHint = '例如：上线准备',
  });

  final String title;
  final String confirmLabel;
  final Future<String?> Function(String name) onSubmit;
  final String initialName;
  final String nameHint;

  @override
  State<TaskGroupNameDialog> createState() => _TaskGroupNameDialogState();
}

class _TaskGroupNameDialogState extends State<TaskGroupNameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName);
  final FocusNode _focus = FocusNode(debugLabel: 'task-group-name');
  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    // 打开即聚焦输入框，键盘可直接输入；Enter 提交由 TextField.onSubmitted 处理。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  String? _validate(String raw) {
    final name = raw.trim();
    if (name.isEmpty) return '大任务名称不能为空';
    if (name.length > kMaxTaskGroupNameLength) {
      return '大任务名称不能超过 $kMaxTaskGroupNameLength 个字符';
    }
    // 组名允许同名（契约用稳定组 ID 区分），这里不拦截重名。
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return; // 连续点击/回车不重复提交。
    final error = _validate(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final name = _controller.text.trim();
    setState(() {
      _submitting = true;
      _error = null;
    });
    String? failure;
    try {
      failure = await widget.onSubmit(name);
    } catch (e) {
      failure = '保存失败：$e';
    }
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _submitting = false;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: Dialog(
        key: const Key('task-group-name-dialog'),
        backgroundColor: TsColors.surface,
        shape: const BezierRoundedRectangleBorder(radius: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        key: const Key('task-group-name-title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14, color: TsColors.textPrimary),
                      ),
                    ),
                    TsCloseButton(
                      key: const Key('task-group-name-close'),
                      tooltip: '取消',
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextField(
                    key: const Key('task-group-name-field'),
                    controller: _controller,
                    focusNode: _focus,
                    enabled: !_submitting,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      labelText: '大任务名称',
                      hintText: widget.nameHint,
                      isDense: true,
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Text(
                      _error!,
                      key: const Key('task-group-name-error'),
                      style:
                          TextStyle(fontSize: 11.5, color: TsColors.blocked),
                    ),
                  ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TsDialogActions(
                    padding: EdgeInsets.zero,
                    actions: [
                      TsDialogAction(
                        key: const Key('task-group-name-cancel'),
                        label: '取消',
                        role: TsDialogActionRole.secondary,
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                      TsDialogAction(
                        key: const Key('task-group-name-submit'),
                        label: _submitting ? '保存中…' : widget.confirmLabel,
                        role: TsDialogActionRole.primary,
                        autofocus: false,
                        onPressed: _submitting ? null : _submit,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 删除大任务的确认对话框：列出影响数量，提供“保留小任务 / 连同小任务删除 / 取消”。
///
/// [onDelete] 返回 `null` 表示删除成功；返回字符串表示失败原因。失败时对话框保持
/// 打开并显示原因，用户可重试；不会出现“界面已删、计划未保存”的半套状态。
class TaskGroupDeleteDialog extends StatefulWidget {
  const TaskGroupDeleteDialog({
    super.key,
    required this.groupName,
    required this.taskCount,
    required this.onDelete,
    this.blockedReason,
    this.canDeleteWithTasks = true,
  });

  final String groupName;
  final int taskCount;
  final Future<String?> Function(TaskGroupDeleteChoice mode) onDelete;

  /// 控制器预览给出的保护原因（依赖/执行记录/正在计时/删空计划）。
  /// 有值时就地展示，并禁用“连同小任务删除”（保留小任务仍可用）。
  final String? blockedReason;
  final bool canDeleteWithTasks;

  @override
  State<TaskGroupDeleteDialog> createState() => _TaskGroupDeleteDialogState();
}

class _TaskGroupDeleteDialogState extends State<TaskGroupDeleteDialog> {
  bool _busy = false;
  TaskGroupDeleteChoice? _pending;
  String? _error;

  Future<void> _run(TaskGroupDeleteChoice mode) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _pending = mode;
      _error = null;
    });
    String? failure;
    try {
      failure = await widget.onDelete(mode);
    } catch (e) {
      failure = '删除失败：$e';
    }
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _busy = false;
        _pending = null;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop(mode);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.taskCount;
    final impact = count > 0
        ? '该大任务下有 $count 个小任务。'
        : '该大任务下暂无小任务。';
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        key: const Key('task-group-delete-dialog'),
        backgroundColor: TsColors.surface,
        shape: const BezierRoundedRectangleBorder(radius: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '删除大任务',
                        key: const Key('task-group-delete-title'),
                        style: TextStyle(
                            fontSize: 14, color: TsColors.textPrimary),
                      ),
                    ),
                    TsCloseButton(
                      key: const Key('task-group-delete-close'),
                      tooltip: '取消',
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(
                              TaskGroupDeleteChoice.cancel),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '"${widget.groupName}"',
                        key: const Key('task-group-delete-name'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, color: TsColors.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        impact,
                        key: const Key('task-group-delete-impact'),
                        style: TextStyle(
                            fontSize: 12, color: TsColors.textSecondary),
                      ),
                      if (widget.blockedReason != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          widget.blockedReason!,
                          key: const Key('task-group-delete-blocked'),
                          style: TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: TsColors.blocked),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        '保留小任务：只解除归组，小任务移到“未分组”，任务 ID 与依赖不变。\n'
                        '连同小任务删除：走既有依赖与执行记录保护，失败时不会删除任何一项。',
                        style: TextStyle(
                            fontSize: 11.5,
                            height: 1.45,
                            color: TsColors.textFaint),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Text(
                      _error!,
                      key: const Key('task-group-delete-error'),
                      style:
                          TextStyle(fontSize: 11.5, color: TsColors.blocked),
                    ),
                  ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TsDialogActions(
                    padding: EdgeInsets.zero,
                    actions: [
                      TsDialogAction(
                        key: const Key('task-group-delete-cancel'),
                        label: '取消',
                        role: TsDialogActionRole.secondary,
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context)
                                .pop(TaskGroupDeleteChoice.cancel),
                      ),
                      TsDialogAction(
                        key: const Key('task-group-delete-keep'),
                        label: _busy &&
                                _pending == TaskGroupDeleteChoice.keepTasks
                            ? '处理中…'
                            : '保留小任务',
                        role: TsDialogActionRole.primary,
                        onPressed: _busy
                            ? null
                            : () => _run(TaskGroupDeleteChoice.keepTasks),
                      ),
                TsDialogAction(
                  key: const Key('task-group-delete-with-tasks'),
                  label: _busy &&
                              _pending == TaskGroupDeleteChoice.deleteTasks
                          ? '删除中…'
                          : '连同小任务删除',
                  role: TsDialogActionRole.danger,
                  tooltip: widget.canDeleteWithTasks
                      ? null
                      : (widget.blockedReason ?? '当前不能连同小任务删除'),
                  onPressed: _busy || !widget.canDeleteWithTasks
                      ? null
                      : () => _run(TaskGroupDeleteChoice.deleteTasks),
                ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 组行的“⋯”操作菜单：新建子任务 / 重命名 / 删除。
///
/// 使用统一 [BezierMenuTrigger]：键盘 Enter/Space 打开、↑/↓ 选择、Enter 确认、
/// Esc 关闭；只读时禁用（组仍可展开查看，但不可编辑）。
class TaskGroupActionMenu extends StatelessWidget {
  const TaskGroupActionMenu({
    super.key,
    required this.onAction,
    this.canEdit = true,
    this.buttonKey,
  });

  final ValueChanged<TaskGroupAction> onAction;
  final bool canEdit;

  /// 定制触发按钮的 Key（任务清单里每个组一个，避免重复 Key）。
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      key: buttonKey ?? const Key('task-group-actions-button'),
      width: 28,
      height: 28,
      child: Icon(
        Icons.more_horiz,
        size: 17,
        color: canEdit ? TsColors.textSecondary : TsColors.textFaint,
      ),
    );
    if (!canEdit) {
      // 只读时保留“操作存在但不可用”的外观；用不透明手势吞掉点击，
      // 避免点击这个禁用按钮时穿透到组行、把组意外收起/展开。
      return Tooltip(
        message: '只读状态不可编辑',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: button,
        ),
      );
    }
    return BezierMenuTrigger<TaskGroupAction>(
      enabled: true,
      tooltip: '大任务操作',
      menuWidth: 190,
      items: const <BezierMenuItem<TaskGroupAction>>[
        BezierMenuItem<TaskGroupAction>(
          value: TaskGroupAction.createChild,
          label: '新建子任务',
          icon: Icons.add,
        ),
        BezierMenuItem<TaskGroupAction>(
          value: TaskGroupAction.rename,
          label: '重命名',
          icon: Icons.edit_outlined,
        ),
        BezierMenuItem<TaskGroupAction>(
          value: TaskGroupAction.delete,
          label: '删除',
          icon: Icons.delete_outline,
          danger: true,
          dividerBefore: true,
        ),
      ],
      onSelected: onAction,
      child: button,
    );
  }
}

/// 打开“新建/重命名大任务”对话框；取消返回 null，成功返回最终名称。
Future<String?> showTaskGroupNameDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required Future<String?> Function(String name) onSubmit,
  String initialName = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => TaskGroupNameDialog(
      title: title,
      confirmLabel: confirmLabel,
      onSubmit: onSubmit,
      initialName: initialName,
    ),
  );
}

/// 打开“删除大任务”确认；取消/关闭按 [TaskGroupDeleteChoice.cancel] 处理。
Future<TaskGroupDeleteChoice> showTaskGroupDeleteDialog(
  BuildContext context, {
  required String groupName,
  required int taskCount,
  required Future<String?> Function(TaskGroupDeleteChoice mode) onDelete,
  String? blockedReason,
  bool canDeleteWithTasks = true,
}) async {
  final mode = await showDialog<TaskGroupDeleteChoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TaskGroupDeleteDialog(
      groupName: groupName,
      taskCount: taskCount,
      onDelete: onDelete,
      blockedReason: blockedReason,
      canDeleteWithTasks: canDeleteWithTasks,
    ),
  );
  return mode ?? TaskGroupDeleteChoice.cancel;
}

/// “新建小任务”表单的草稿结果（提交成功后由接线方写入正式版本）。
class TaskCreateDraft {
  const TaskCreateDraft({
    required this.name,
    this.estimatedHours,
    this.deadline,
  });

  final String name;
  final double? estimatedHours;
  final String? deadline;
}

/// 新建小任务对话框（组内新建 / 未分组新建共用）。
///
/// 只收集用户可见字段（名称、预计工时、截止）与目标组（作为只读提示）；真正写入
/// 由 [onSubmit] 走 AppController 的正式版本保存入口。失败返回原因并保持打开可重试。
class TaskCreateDialog extends StatefulWidget {
  const TaskCreateDialog({
    super.key,
    required this.onSubmit,
    this.groupName,
  });

  /// 目标大任务名称；null = 未分组。
  final String? groupName;
  final Future<String?> Function(TaskCreateDraft draft) onSubmit;

  @override
  State<TaskCreateDialog> createState() => _TaskCreateDialogState();
}

class _TaskCreateDialogState extends State<TaskCreateDialog> {
  late final TextEditingController _name = TextEditingController();
  late final TextEditingController _hours = TextEditingController();
  late final TextEditingController _deadline = TextEditingController();
  final FocusNode _nameFocus = FocusNode(debugLabel: 'task-create-name');
  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _hours.dispose();
    _deadline.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '任务名称不能为空');
      return;
    }
    final hoursText = _hours.text.trim();
    double? hours;
    if (hoursText.isNotEmpty) {
      final parsed = double.tryParse(hoursText);
      if (parsed == null || parsed <= 0) {
        setState(() => _error = '预计工时必须是正数，或留空表示“待确认”');
        return;
      }
      hours = parsed;
    }
    final deadlineText = _deadline.text.trim();
    if (deadlineText.isNotEmpty) {
      final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(deadlineText);
      final parsed = match == null ? null : DateTime.tryParse(deadlineText);
      if (parsed == null ||
          parsed.year.toString().padLeft(4, '0') != match!.group(1) ||
          parsed.month.toString().padLeft(2, '0') != match.group(2) ||
          parsed.day.toString().padLeft(2, '0') != match.group(3)) {
        setState(() => _error = '截止日期必须是有效的 YYYY-MM-DD');
        return;
      }
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    String? failure;
    try {
      failure = await widget.onSubmit(TaskCreateDraft(
        name: name,
        estimatedHours: hours,
        deadline: deadlineText.isEmpty ? null : deadlineText,
      ));
    } catch (e) {
      failure = '保存失败：$e';
    }
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _submitting = false;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop(TaskCreateDraft(
      name: name,
      estimatedHours: hours,
      deadline: deadlineText.isEmpty ? null : deadlineText,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.groupName == null
        ? '未分组'
        : '大任务「${widget.groupName}」';
    return PopScope(
      canPop: !_submitting,
      child: Dialog(
        key: const Key('task-create-dialog'),
        backgroundColor: TsColors.surface,
        shape: const BezierRoundedRectangleBorder(radius: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '新建小任务',
                        style: TextStyle(
                            fontSize: 14, color: TsColors.textPrimary),
                      ),
                    ),
                    TsCloseButton(
                      key: const Key('task-create-close'),
                      tooltip: '取消',
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '将创建在：$target',
                    key: const Key('task-create-group'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 11.5, color: TsColors.textFaint),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextField(
                    key: const Key('task-create-name'),
                    controller: _name,
                    focusNode: _nameFocus,
                    enabled: !_submitting,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                        labelText: '任务名称', isDense: true),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('task-create-hours'),
                          controller: _hours,
                          enabled: !_submitting,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            labelText: '预计工时（小时，留空=待确认）',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          key: const Key('task-create-deadline'),
                          controller: _deadline,
                          enabled: !_submitting,
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            labelText: '截止（YYYY-MM-DD，可留空）',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Text(
                      _error!,
                      key: const Key('task-create-error'),
                      style:
                          TextStyle(fontSize: 11.5, color: TsColors.blocked),
                    ),
                  ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TsDialogActions(
                    padding: EdgeInsets.zero,
                    actions: [
                      TsDialogAction(
                        key: const Key('task-create-cancel'),
                        label: '取消',
                        role: TsDialogActionRole.secondary,
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                      TsDialogAction(
                        key: const Key('task-create-submit'),
                        label: _submitting ? '创建中…' : '创建',
                        role: TsDialogActionRole.primary,
                        onPressed: _submitting ? null : _submit,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开“新建小任务”对话框；取消返回 null。
Future<TaskCreateDraft?> showTaskCreateDialog(
  BuildContext context, {
  required Future<String?> Function(TaskCreateDraft draft) onSubmit,
  String? groupName,
}) {
  return showDialog<TaskCreateDraft>(
    context: context,
    builder: (_) => TaskCreateDialog(groupName: groupName, onSubmit: onSubmit),
  );
}
