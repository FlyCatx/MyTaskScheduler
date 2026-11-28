// 任务分组模型（0.5.1 任务 01 数据契约基线）。
//
// 设计口径（改动前先读）：
//   * **组是版本内的元数据，不是假任务**：分组只表达“哪个真实任务属于哪个大任务”，
//     不参与依赖图、不写执行签名、不进入排程输入。任务 ID、依赖、完成状态、手动
//     排程、执行记录、工时账本都不因为归组/换组而改变。
//   * **稳定组 ID**：`grp-…` 由 [newTaskGroupId] 生成，跨版本保留；组名只是展示
//     标签，允许同名（用 ID 区分），因此重命名/同名不会合并或覆盖组。
//   * **成员关系唯一**：一个小任务最多属于一个组；`TaskGroup.taskIds` 内的重复与
//     跨组重复由 state/task_groups.dart 的 normalize/validate 统一处理。
//   * **空组合法**：允许存在没有任何成员的组（界面显示「暂无任务」）；未分组任务
//     不写入任何组的成员列表，也不生成“未分组”的伪组。
//   * **旧数据缺失 = 空分组**：旧版本没有 `groups` 键时读成空列表，不做标题/依赖
//     层/同名猜测。
//
// JSON 键（camelCase）：`id` / `name` / `order` / `taskIds`。`groups` 数组本身的
// 顺序即权威展示顺序；`order` 由 normalize 重排为 0..n-1 后落盘，便于稳定 diff。

/// 组名长度上限（防止单行展示被撑坏；超长写入被拒绝，不静默截断）。
const int kMaxTaskGroupNameLength = 60;

/// 一个任务集合内的分组表条目。
class TaskGroup {
  const TaskGroup({
    required this.id,
    required this.name,
    this.order = 0,
    this.taskIds = const <String>[],
  });

  /// 稳定组 ID（`grp-…`）；同一份计划内唯一。
  final String id;

  /// 展示名称（trim 后非空；同名允许，用 [id] 区分）。
  final String name;

  /// 组在组表里的顺序（0 起；normalize 后连续）。
  final int order;

  /// 成员任务 ID（真实小任务；重复/悬空引用由 normalize 清理）。
  final List<String> taskIds;

  bool get isEmpty => taskIds.isEmpty;

  TaskGroup copyWith({
    String? id,
    String? name,
    int? order,
    List<String>? taskIds,
  }) =>
      TaskGroup(
        id: id ?? this.id,
        name: name ?? this.name,
        order: order ?? this.order,
        taskIds: taskIds ?? this.taskIds,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'order': order,
        'taskIds': taskIds,
      };

  /// 容错解析：缺 ID 或结构损坏返回 null（调用方汇总后按“空分组/跳过”处理，
  /// 绝不按名称猜测归属）。任务 ID 列表中的空串/非字符串被忽略。
  static TaskGroup? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = (j['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) return null;
    final rawName = j['name'];
    final name = rawName is String ? rawName.trim() : '';
    final rawMembers = j['taskIds'];
    final members = <String>[];
    if (rawMembers is List) {
      for (final item in rawMembers) {
        if (item is! String) continue;
        final id = item.trim();
        if (id.isEmpty || members.contains(id)) continue;
        members.add(id);
      }
    }
    return TaskGroup(
      id: id,
      name: name,
      order: (j['order'] as num?)?.toInt() ?? 0,
      taskIds: List<String>.unmodifiable(members),
    );
  }

  /// 解析一组组表 JSON；非列表返回空表（旧数据/损坏数据都不阻止加载）。
  static List<TaskGroup> listFromJson(Object? raw) {
    if (raw is! List) return const <TaskGroup>[];
    final groups = <TaskGroup>[];
    for (final item in raw) {
      final group = TaskGroup.fromJson(item);
      if (group != null) groups.add(group);
    }
    return List<TaskGroup>.unmodifiable(groups);
  }

  @override
  bool operator ==(Object other) =>
      other is TaskGroup &&
      other.id == id &&
      other.name == name &&
      other.order == order &&
      _sameIds(other.taskIds, taskIds);

  @override
  int get hashCode => Object.hash(id, name, order, Object.hashAll(taskIds));

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() => 'TaskGroup($id, "$name", order=$order, '
      'tasks=${taskIds.length})';
}
