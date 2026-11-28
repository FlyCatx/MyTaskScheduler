// 按稳定任务 ID 比较两个计划版本，得到字段级差异（历史版本视图使用）。
// 比较只用 TaskRecord.id：名称属于展示数据，同名不同 ID 不视为同一任务。
// 0.5.1 起同时比较分组表：组新增/删除/改名，以及任务的“所属组”变化。
//
// 主要类型：TaskFieldChange、GroupRename、VersionDiff。

import 'plan.dart';
import 'session.dart';
import 'task_group.dart';

class TaskFieldChange {
  final String taskId;
  final String name;
  final Set<String> fields;
  const TaskFieldChange(this.taskId, this.name, this.fields);
}

/// 同 ID 组的名称变化（组顺序变化不单独提示，成员变化由任务“所属组”体现）。
class GroupRename {
  final String groupId;
  final String beforeName;
  final String afterName;
  const GroupRename(this.groupId, this.beforeName, this.afterName);
}

class VersionDiff {
  final PlanVersion? before;
  final PlanVersion after;
  final List<TaskRecord> added;
  final List<TaskRecord> removed;
  final List<TaskFieldChange> changed;

  /// 0.5.1：组表差异（组是展示元数据，不影响任务身份与排程）。
  final List<TaskGroup> groupsAdded;
  final List<TaskGroup> groupsRemoved;
  final List<GroupRename> groupsRenamed;

  final int inheritedCompleted;
  final int needsReview;
  final int stillCompleted;
  final String? unknownIdentityNote;

  const VersionDiff({
    this.before,
    required this.after,
    this.added = const [],
    this.removed = const [],
    this.changed = const [],
    this.groupsAdded = const [],
    this.groupsRemoved = const [],
    this.groupsRenamed = const [],
    this.inheritedCompleted = 0,
    this.needsReview = 0,
    this.stillCompleted = 0,
    this.unknownIdentityNote,
  });

  bool get hasGroupChanges =>
      groupsAdded.isNotEmpty ||
      groupsRemoved.isNotEmpty ||
      groupsRenamed.isNotEmpty;

  bool get hasChanges =>
      added.isNotEmpty ||
      removed.isNotEmpty ||
      changed.isNotEmpty ||
      hasGroupChanges;

  int get changedCount =>
      added.length + removed.length + changed.length + groupsAdded.length +
      groupsRemoved.length + groupsRenamed.length;
}

/// 任务 → 所属组（组顺序先到先得；未分组不在表中）。仅用于差异展示。
Map<String, String> _membershipByTask(List<TaskGroup> groups) {
  final map = <String, String>{};
  for (final group in groups) {
    for (final taskId in group.taskIds) {
      map.putIfAbsent(taskId, () => group.id);
    }
  }
  return map;
}

Map<String, TaskGroup> _groupsById(List<TaskGroup> groups) {
  final map = <String, TaskGroup>{};
  for (final group in groups) {
    map.putIfAbsent(group.id, () => group);
  }
  return map;
}

VersionDiff computeVersionDiff(PlanVersion? before, PlanVersion after) {
  if (before == null) {
    return VersionDiff(
      before: before,
      after: after,
      added: after.tasks,
      groupsAdded: after.groups,
      stillCompleted: after.tasks
          .where((t) => t.completion == Completion.done)
          .length,
    );
  }
  final oldById = {for (final t in before.tasks) t.id: t};
  final newById = {for (final t in after.tasks) t.id: t};
  final beforeMembership = _membershipByTask(before.groups);
  final afterMembership = _membershipByTask(after.groups);
  final added = <TaskRecord>[];
  final removed = <TaskRecord>[];
  final changed = <TaskFieldChange>[];
  for (final t in after.tasks) {
    final old = oldById[t.id];
    if (old == null) {
      added.add(t);
      continue;
    }
    final fields = <String>{};
    if (old.name != t.name) fields.add('名称');
    if (old.estimatedHours != t.estimatedHours) fields.add('预计工时');
    if (old.deadline != t.deadline) fields.add('截止日期');
    final oldDeps = old.dependsOn.toSet();
    final newDeps = t.dependsOn.toSet();
    if (oldDeps.length != newDeps.length ||
        !oldDeps.containsAll(newDeps)) {
      fields.add('前置任务');
    }
    // 组 ID 变化（含移入/移出/换组）；组改名由组级差异单独展示。
    if (beforeMembership[t.id] != afterMembership[t.id]) {
      fields.add('所属组');
    }
    if (fields.isNotEmpty) changed.add(TaskFieldChange(t.id, t.name, fields));
  }
  for (final t in before.tasks) {
    if (!newById.containsKey(t.id)) removed.add(t);
  }
  final oldGroups = _groupsById(before.groups);
  final newGroups = _groupsById(after.groups);
  final groupsAdded = <TaskGroup>[
    for (final group in after.groups)
      if (!oldGroups.containsKey(group.id)) group,
  ];
  final groupsRemoved = <TaskGroup>[
    for (final group in before.groups)
      if (!newGroups.containsKey(group.id)) group,
  ];
  final groupsRenamed = <GroupRename>[
    for (final group in after.groups)
      if (oldGroups.containsKey(group.id) &&
          oldGroups[group.id]!.name != group.name)
        GroupRename(group.id, oldGroups[group.id]!.name, group.name),
  ];
  final inherited = after.tasks.where((t) {
    final old = oldById[t.id];
    return old != null &&
        old.completion == Completion.done &&
        t.completion == Completion.done;
  }).length;
  final review = after.tasks
      .where((t) => t.completion == Completion.needsReview)
      .length;
  final completed = after.tasks
      .where((t) => t.completion == Completion.done)
      .length;
  return VersionDiff(
    before: before,
    after: after,
    added: added,
    removed: removed,
    changed: changed,
    groupsAdded: groupsAdded,
    groupsRemoved: groupsRemoved,
    groupsRenamed: groupsRenamed,
    inheritedCompleted: inherited,
    needsReview: review,
    stillCompleted: completed,
    unknownIdentityNote: before.tasks.any((t) => t.id.trim().isEmpty)
        ? '旧版本中有缺少稳定 ID 的任务，无法可靠判断其身份；差异只对可见 ID 负责。'
        : null,
  );
}
