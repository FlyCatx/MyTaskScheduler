// Task list panel (middle-left).
//
// Interaction contract:
//   * clicking the row selects the task and pins its detail card;
//   * clicking the checkbox ONLY changes completion — it must not also fire the row
//     action (no event bubbling);
//   * Enter on a focused row opens the detail card (keyboard parity with hover).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/display.dart';
import '../model/task_group.dart';
import '../state/task_interaction.dart';
import './widgets/bezier_menu.dart';
import './widgets/bezier_ui.dart';
import 'task_group_dialog.dart';
import 'theme.dart';

enum TaskFilter { all, ready, blocked, done }

/// 任务清单顶部“新建”菜单的动作（0.5.1 任务 03）。
enum TaskListCreateAction { group, task }

class TaskListView extends StatefulWidget {
  final DisplaySnapshot snapshot;
  final TaskInteraction interaction;
  final bool canEdit;
  final Map<String, String> reviewNotes;
  final void Function(String taskId) onToggle;
  final void Function(String taskId) onConfirmReview;
  final void Function(String taskId) onSelect;

  /// 当前计划版本的分组表（0.5.1）：组行 + 未分组区；空表保持原平铺列表。
  final List<TaskGroup> groups;

  /// 组行动作（新建子任务 / 重命名 / 删除）；null = 本构建未接线，菜单隐藏。
  final void Function(TaskGroup group, TaskGroupAction action)? onGroupAction;

  /// 空计划/顶部“新建”入口：新建大任务（组）。
  final VoidCallback? onCreateGroup;

  /// 空计划/顶部“新建”入口：新建小任务（未分组）。
  final VoidCallback? onCreateTask;

  /// When false, completed tasks are hidden from the list. The chart, detail card and
  /// counts still see every task — hiding a row must not change the plan itself.
  final bool showCompleted;

  /// 执行截止已到点、等待“延长/结束”的任务 id；只在行内加一个紧凑角标，
  /// 不改完成状态、不加宽布局（有角标时 Wrap 自动换行）。
  final Set<String> executionPendingTaskIds;

  final TaskFilter filter;
  final String query;
  final ValueChanged<TaskFilter> onFilter;
  final ValueChanged<String> onQuery;

  const TaskListView({
    super.key,
    required this.snapshot,
    required this.interaction,
    required this.canEdit,
    required this.reviewNotes,
    required this.onToggle,
    required this.onConfirmReview,
    required this.onSelect,
    this.groups = const <TaskGroup>[],
    this.onGroupAction,
    this.onCreateGroup,
    this.onCreateTask,
    this.showCompleted = true,
    this.executionPendingTaskIds = const <String>{},
    this.filter = TaskFilter.all,
    this.query = '',
    this.onFilter = _noopFilter,
    this.onQuery = _noopQuery,
  });

  static void _noopFilter(TaskFilter _) {}
  static void _noopQuery(String _) {}

  @override
  State<TaskListView> createState() => _TaskListViewState();
}

/// 展开状态在本视图内保存：滚动/筛选重建不丢；组被删除后自动清理。
class _TaskListViewState extends State<TaskListView> {
  final Set<String> _collapsedGroups = <String>{};

  DisplaySnapshot get snapshot => widget.snapshot;
  TaskInteraction get interaction => widget.interaction;

  bool get _hasFilter => widget.filter != TaskFilter.all || widget.query.trim().isNotEmpty;

  bool _matches(DisplayTask t) {
    final q = widget.query.trim().toLowerCase();
    if (q.isNotEmpty && !t.name.toLowerCase().contains(q)) return false;
    switch (widget.filter) {
      case TaskFilter.all:
        break;
      case TaskFilter.ready:
        if (!t.isReady) return false;
      case TaskFilter.blocked:
        if (!t.isBlocked) return false;
      case TaskFilter.done:
        if (!t.isDone) return false;
    }
    return widget.showCompleted || !t.isDone;
  }

  /// 通过筛选的任务；被筛选隐藏但已选中的任务仍保留（定位不能静默失败）。
  bool _visible(DisplayTask t) =>
      _matches(t) || interaction.selectedTaskId == t.id;

  List<DisplayTask> get _orderedTasks {
    final ordered = snapshot.orderedTasks;
    final rest = snapshot.tasks
        .where((t) => !snapshot.order.contains(t.id))
        .toList(growable: false);
    return <DisplayTask>[...ordered, ...rest];
  }

  /// taskId → 所属组（组表里第一个引用为准；悬空引用/重复归组由契约层清理）。
  Map<String, TaskGroup> get _groupByTask {
    final map = <String, TaskGroup>{};
    for (final group in widget.groups) {
      for (final id in group.taskIds) {
        map.putIfAbsent(id, () => group);
      }
    }
    return map;
  }

  bool _temporaryReveal(DisplayTask task) =>
      interaction.selectedTaskId == task.id && !_matches(task);

  Widget _taskRow(DisplayTask task, {bool indented = false}) {
    final row = TaskRow(
      key: ValueKey('task-row-${task.id}'),
      task: task,
      orderIndex: snapshot.orderIndex(task.id),
      selected: interaction.selectedTaskId == task.id,
      canEdit: widget.canEdit,
      reviewNote: widget.reviewNotes[task.id],
      temporaryReveal: _temporaryReveal(task),
      executionPending: widget.executionPendingTaskIds.contains(task.id),
      onTap: () {
        interaction.selectAndReveal(task.id, view: 'list');
        widget.onSelect(task.id);
      },
      onToggle: () => widget.onToggle(task.id),
      onConfirmReview: () => widget.onConfirmReview(task.id),
      interaction: interaction,
    );
    if (!indented) return row;
    // 组内小任务缩进：与组名对齐，层级一眼可辨；长名称仍在 Expanded 内省略。
    return Padding(
      key: ValueKey('grouped-task-wrapper-${task.id}'),
      padding: const EdgeInsets.only(left: 14),
      child: row,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ordered = _orderedTasks;
    final visibleCount = ordered.where(_visible).length;
    final hiddenCount = snapshot.tasks.length - visibleCount;
    final groupByTask = _groupByTask;
    final q = widget.query.trim().toLowerCase();

    final rows = <Widget>[];
    for (final group in widget.groups) {
      final members = ordered
          .where((t) => group.taskIds.contains(t.id))
          .where(_visible)
          .toList(growable: false);
      final hasAnyMember = snapshot.tasks.any((t) => group.taskIds.contains(t.id));
      final groupNameMatches = q.isNotEmpty && group.name.toLowerCase().contains(q);
      final shouldShow = members.isNotEmpty ||
          // 真正空组（组表里没有成员）在常态下显示「暂无任务」；有筛选/搜索时隐藏。
          (!hasAnyMember && !_hasFilter) ||
          (groupNameMatches && _hasFilter);
      if (!shouldShow) continue;
      final allMembers = ordered.where((t) => group.taskIds.contains(t.id));
      final doneCount = allMembers.where((t) => t.isDone).length;
      final totalCount = allMembers.length;
      final expanded = !_collapsedGroups.contains(group.id);
      rows.add(_TaskGroupRow(
        group: group,
        expanded: expanded,
        doneCount: doneCount,
        totalCount: totalCount,
        canEdit: widget.canEdit,
        onToggle: () => setState(() {
          if (!_collapsedGroups.remove(group.id)) {
            _collapsedGroups.add(group.id);
          }
        }),
        onAction: widget.onGroupAction == null
            ? null
            : (action) => widget.onGroupAction!(group, action),
      ));
      if (expanded) {
        for (final task in members) {
          rows.add(_taskRow(task, indented: true));
        }
        if (members.isEmpty) {
          rows.add(Padding(
            key: Key('task-group-empty-${group.id}'),
            padding: const EdgeInsets.fromLTRB(30, 2, 12, 8),
            child: Text(
              '暂无任务',
              style: TextStyle(fontSize: 11, color: TsColors.textFaint),
            ),
          ));
        }
      }
    }

    final ungrouped = ordered
        .where((t) => !groupByTask.containsKey(t.id))
        .where(_visible)
        .toList(growable: false);
    if (widget.groups.isNotEmpty && ungrouped.isNotEmpty) {
      rows.add(_ungroupedHeader(ungrouped.length));
      for (final task in ungrouped) {
        rows.add(_taskRow(task));
      }
    } else {
      for (final task in ungrouped) {
        rows.add(_taskRow(task));
      }
    }
    // 有组但还没有未分组任务时，仍给一个“新建小任务”入口（空计划常用）。
    if (widget.canEdit &&
        widget.onCreateTask != null &&
        ungrouped.isEmpty &&
        widget.groups.isNotEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('task-group-ungrouped-create'),
            style: TsButtons.inline(fontSize: 11.5),
            onPressed: widget.onCreateTask,
            icon: const Icon(Icons.add, size: 14),
            label: const Text('新建小任务（未分组）'),
          ),
        ),
      ));
    }

    final emptyPlan = snapshot.tasks.isEmpty && widget.groups.isEmpty;
    final noRows = rows.isEmpty;
    return Column(
      children: [
        _TaskFilterBar(
          snapshot: snapshot,
          filter: widget.filter,
          query: widget.query,
          onFilter: widget.onFilter,
          onQuery: widget.onQuery,
        ),
        if (hiddenCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('已按筛选隐藏 $hiddenCount 项',
                  key: const Key('task-hidden-count'),
                  style:
                      TextStyle(fontSize: 10.5, color: TsColors.textFaint)),
            ),
          ),
        Expanded(
          child: noRows
              ? _emptyState(emptyPlan)
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) => rows[index],
                ),
        ),
      ],
    );
  }

  Widget _emptyState(bool emptyPlan) {
    final message = emptyPlan ? '还没有任务' : '没有匹配的任务';
    final canCreate = widget.canEdit &&
        (widget.onCreateGroup != null || widget.onCreateTask != null);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(color: TsColors.textFaint)),
            if (emptyPlan && canCreate) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (widget.onCreateGroup != null)
                    FilledButton(
                      key: const Key('task-list-empty-create-group'),
                      style: TsButtons.solid(
                          minimumSize: const Size(0, 32),
                          fontSize: 12),
                      onPressed: widget.onCreateGroup,
                      child: const Text('新建大任务'),
                    ),
                  if (widget.onCreateTask != null)
                    TextButton(
                      key: const Key('task-list-empty-create-task'),
                      style: TsButtons.outline(height: 32),
                      onPressed: widget.onCreateTask,
                      child: const Text('新建小任务'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _ungroupedHeader(int count) {
    return Container(
      key: const Key('task-group-ungrouped-header'),
      margin: const EdgeInsets.fromLTRB(6, 2, 8, 2),
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      decoration: bezierDecoration(color: TsColors.surfaceAlt, radius: 8),
      child: Row(
        children: [
          const SizedBox(width: 2),
          Icon(Icons.inbox_outlined, size: 14, color: TsColors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text('未分组',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: TsColors.textPrimary)),
          ),
          Text('$count 项',
              style: TextStyle(fontSize: 10.5, color: TsColors.textFaint)),
          if (widget.canEdit && widget.onCreateTask != null) ...[
            const SizedBox(width: 4),
            IconButton(
              key: const Key('task-group-ungrouped-create'),
              tooltip: '在未分组新建小任务',
              style: TsButtons.icon(size: 26),
              onPressed: widget.onCreateTask,
              icon: const Icon(Icons.add, size: 16),
            ),
          ] else
            const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// Compact search + status filter above the task rows. Counts are clickable.
class _TaskFilterBar extends StatefulWidget {
  final DisplaySnapshot snapshot;
  final TaskFilter filter;
  final String query;
  final ValueChanged<TaskFilter> onFilter;
  final ValueChanged<String> onQuery;

  const _TaskFilterBar({
    required this.snapshot,
    required this.filter,
    required this.query,
    required this.onFilter,
    required this.onQuery,
  });

  @override
  State<_TaskFilterBar> createState() => _TaskFilterBarState();
}

class _TaskFilterBarState extends State<_TaskFilterBar> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.query);

  @override
  void didUpdateWidget(covariant _TaskFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final counts = widget.snapshot.counts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: TextField(
              key: const Key('task-search'),
              controller: _controller,
              onChanged: widget.onQuery,
              style: const TextStyle(fontSize: 11.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索任务',
                hintStyle:
                    TextStyle(fontSize: 11, color: TsColors.textFaint),
                prefixIcon: Icon(Icons.search,
                    size: 14, color: TsColors.textFaint),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 26, minHeight: 26),
                contentPadding: const EdgeInsets.symmetric(vertical: 5),
                filled: true,
                fillColor: TsColors.surface,
                border: BezierInputBorder(
                    radius: 7,
                    borderSide: BorderSide(color: TsColors.border)),
                enabledBorder: BezierInputBorder(
                    radius: 7,
                    borderSide: BorderSide(color: TsColors.border)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            children: [
              _chip('全部', TaskFilter.all, counts.total),
              _chip('可开始', TaskFilter.ready, counts.ready),
              _chip('受阻', TaskFilter.blocked, counts.blocked),
              _chip('已完成', TaskFilter.done, counts.done),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, TaskFilter value, int count) {
    final active = widget.filter == value;
    return Tooltip(
      message: '筛选$label（$count 项）',
      child: InkWell(
        key: Key('task-filter-${value.name}'),
        customBorder: const BezierRoundedRectangleBorder(radius: 6),
        onTap: () => widget.onFilter(value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: bezierDecoration(
            color: active ? TsColors.accentSoft : TsColors.surfaceAlt,
            radius: 6,
          ),
          child: Text('$label $count',
              style: TextStyle(
                  fontSize: 10.5,
                  color:
                      active ? TsColors.accent : TsColors.textSecondary)),
        ),
      ),
    );
  }
}

/// Header of the task-list pane.
///
/// Rendered by the shell inside a fixed-height row shared with the chart header, so the
/// two panes' bottom rules land on exactly one continuous line.
class TaskListHeader extends StatelessWidget {
  final DisplaySnapshot snapshot;
  final bool canEdit;

  /// 顶部“新建”入口（0.5.1 任务 03）：新建大任务 / 新建未分组小任务。
  /// 两个都为 null 时只显示原有标题/进度；只读时不显示入口。
  final VoidCallback? onCreateGroup;
  final VoidCallback? onCreateTask;

  const TaskListHeader({
    super.key,
    required this.snapshot,
    required this.canEdit,
    this.onCreateGroup,
    this.onCreateTask,
  });

  bool get _hasCreateEntry =>
      canEdit && (onCreateGroup != null || onCreateTask != null);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
      child: Row(
        children: [
          const Text('任务清单',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Text(
            '${snapshot.counts.done}/${snapshot.counts.total} 已完成',
            style: TextStyle(fontSize: 11.5, color: TsColors.textFaint),
          ),
          const Spacer(),
          if (_hasCreateEntry)
            BezierMenuTrigger<TaskListCreateAction>(
              tooltip: '新建',
              menuWidth: 190,
              items: <BezierMenuItem<TaskListCreateAction>>[
                if (onCreateGroup != null)
                  const BezierMenuItem<TaskListCreateAction>(
                    value: TaskListCreateAction.group,
                    label: '新建大任务',
                    icon: Icons.create_new_folder_outlined,
                  ),
                if (onCreateTask != null)
                  const BezierMenuItem<TaskListCreateAction>(
                    value: TaskListCreateAction.task,
                    label: '新建小任务（未分组）',
                    icon: Icons.add_task,
                  ),
              ],
              onSelected: (action) => action == TaskListCreateAction.group
                  ? onCreateGroup!()
                  : onCreateTask!(),
              child: SizedBox(
                key: const Key('task-list-create'),
                width: 26,
                height: 26,
                child: Icon(Icons.add, size: 17, color: TsColors.textSecondary),
              ),
            ),
          if (!canEdit)
            Tooltip(
              message: '分析进行中或正在查看历史版本，任务不可编辑',
              child: Icon(Icons.lock_outline, size: 15, color: TsColors.textFaint),
            ),
        ],
      ),
    );
  }
}

class TaskRow extends StatefulWidget {
  final DisplayTask task;
  final int orderIndex;
  final bool selected;
  final bool canEdit;
  final String? reviewNote;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onConfirmReview;
  final TaskInteraction interaction;
  final bool temporaryReveal;

  /// 执行截止已到点（待处理/二次提醒），行内显示“待处理”角标。
  final bool executionPending;

  const TaskRow({
    super.key,
    required this.task,
    required this.orderIndex,
    required this.selected,
    required this.canEdit,
    required this.reviewNote,
    required this.onTap,
    required this.onToggle,
    required this.onConfirmReview,
    required this.interaction,
    this.temporaryReveal = false,
    this.executionPending = false,
  });

  @override
  State<TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<TaskRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final selected = widget.selected;
    final palette = StatusPalette.of(task.status);

    return FocusableActionDetector(
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
      },
      child: MouseRegion(
        onEnter: (e) {
          final box = context.findRenderObject() as RenderBox?;
          Rect? rect;
          if (box != null && box.hasSize) {
            rect = box.localToGlobal(Offset.zero) & box.size;
          }
          widget.interaction.enterTask(task.id, anchor: rect, view: 'list');
        },
        onExit: (_) => widget.interaction.leaveTask(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final box = context.findRenderObject() as RenderBox?;
            if (box != null && box.hasSize) {
              widget.interaction.setAnchor(
                task.id,
                box.localToGlobal(Offset.zero) & box.size,
                view: 'list',
              );
            }
            widget.onTap();
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: TsColors.border, width: 0.8),
              ),
            ),
            child: Container(
              decoration: selected || _hover
                  ? bezierDecoration(
                      color: selected ? TsColors.accentSoft : TsColors.surfaceAlt,
                      radius: 8,
                    )
                  : null,
              padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
              child: Row(
              // Center (not top): a two-line task name used to leave the checkbox
              // pinned to the top edge, which looked detached from the row.
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Checkbox in its own hit area: toggling completion must never also
                // select/navigate.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.canEdit ? widget.onToggle : null,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 2, right: 6),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: Checkbox(
                        value: task.isDone,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: widget.canEdit ? (_) => widget.onToggle() : null,
                      ),
                    ),
                  ),
                ),
                if (widget.orderIndex > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '${widget.orderIndex}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: TsColors.textFaint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: task.isDone ? TsColors.done : TsColors.textPrimary,
                          decoration:
                              task.isDone ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusChip(
                            status: task.status,
                            label: task.affected
                                ? '${task.statusText}（受影响）'
                                : task.statusText,
                            dense: true,
                          ),
                          Text(
                            task.estimateLabel,
                            style: TextStyle(fontSize: 11, color: palette.foreground),
                          ),
                          if (task.conditions.isNotEmpty)
                            Text(
                              '外部条件 ${task.conditions.length}',
                              style: TextStyle(
                                  fontSize: 11, color: TsColors.textFaint),
                            ),
                          if (task.level > 0)
                            Text(
                              '第 ${task.level + 1} 层',
                              style: TextStyle(
                                  fontSize: 11, color: TsColors.textFaint),
                            ),
                          if (widget.executionPending)
                            Tooltip(
                              message: '计划时段已结束，等待延长或结束任务'
                                  '（等待时间不计入实际耗时）',
                              child: Container(
                                key: Key('task-execution-pending-${task.id}'),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: bezierDecoration(
                                  color: TsColors.pendingSoft,
                                  radius: 4,
                                ),
                                child: Text('待处理',
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: TsColors.pending)),
                              ),
                            ),
                          if (widget.temporaryReveal)
                            Container(
                              key: const Key('task-temporary-reveal'),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: bezierDecoration(
                                color: TsColors.pendingSoft,
                                radius: 4,
                              ),
                              child: Text('因定位临时显示',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: TsColors.pending)),
                            ),
                        ],
                      ),
                      if (widget.reviewNote != null) ...[
                        const SizedBox(height: 6),
                        _ReviewBanner(
                          text: widget.reviewNote!,
                          canEdit: widget.canEdit,
                          onConfirm: widget.onConfirmReview,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 任务清单里的“大任务”组行：展开/收起、组名（长名省略+tooltip）、
/// 空组「暂无任务」、完成进度、以及组行动作菜单（新建子任务/重命名/删除）。
///
/// 组行本身只做汇总与管理：它不接收执行/排程/依赖操作，那些仍定位到真实小任务。
class _TaskGroupRow extends StatefulWidget {
  const _TaskGroupRow({
    required this.group,
    required this.expanded,
    required this.doneCount,
    required this.totalCount,
    required this.canEdit,
    required this.onToggle,
    required this.onAction,
  });

  final TaskGroup group;
  final bool expanded;
  final int doneCount;
  final int totalCount;
  final bool canEdit;
  final VoidCallback onToggle;
  final ValueChanged<TaskGroupAction>? onAction;

  @override
  State<_TaskGroupRow> createState() => _TaskGroupRowState();
}

class _TaskGroupRowState extends State<_TaskGroupRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final empty = widget.totalCount == 0;
    final summary = empty ? '暂无任务' : '${widget.doneCount}/${widget.totalCount} 已完成';
    return FocusableActionDetector(
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onToggle();
          return null;
        }),
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Container(
            key: ValueKey('task-group-row-${group.id}'),
            margin: const EdgeInsets.fromLTRB(4, 2, 6, 2),
            padding: const EdgeInsets.fromLTRB(2, 5, 4, 5),
            decoration: _hover
                ? bezierDecoration(color: TsColors.surfaceAlt, radius: 8)
                : null,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: IconButton(
                    key: Key('task-group-toggle-${group.id}'),
                    tooltip: widget.expanded ? '收起大任务' : '展开大任务',
                    style: TsButtons.icon(size: 24),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onToggle,
                    icon: Icon(
                      widget.expanded
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
                      size: 18,
                      color: TsColors.textSecondary,
                    ),
                  ),
                ),
                Icon(Icons.folder_outlined,
                    size: 14, color: TsColors.textSecondary),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message: group.name,
                    waitDuration: const Duration(milliseconds: 500),
                    child: Text(
                      group.name,
                      key: Key('task-group-name-${group.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: TsColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  summary,
                  key: Key('task-group-summary-${group.id}'),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: empty ? TsColors.textFaint : TsColors.textSecondary,
                  ),
                ),
                if (widget.onAction != null) ...[
                  const SizedBox(width: 2),
                  TaskGroupActionMenu(
                    buttonKey: Key('task-group-actions-${group.id}'),
                    canEdit: widget.canEdit,
                    onAction: widget.onAction!,
                  ),
                ] else
                  const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewBanner extends StatelessWidget {
  final String text;
  final bool canEdit;
  final VoidCallback onConfirm;

  const _ReviewBanner({
    required this.text,
    required this.canEdit,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: bezierDecoration(
        color: TsColors.pendingSoft,
        radius: 6,
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 13, color: TsColors.pending),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 11, color: TsColors.pending)),
          ),
          if (canEdit)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 26),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onConfirm,
              child: const Text('确认已完成', style: TextStyle(fontSize: 11)),
            ),
        ],
      ),
    );
  }
}
