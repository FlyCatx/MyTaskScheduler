// 相对工时甘特图：横轴为剩余工作的累计小时数（不是日历时间），顺序来自 C 内核。
// 工时未知的任务及其后续任务不给确定条形；已完成任务单独列出且不占剩余时间。
//
// 主要类型：GanttPanel（依赖图/甘特图与日历/相对工时切换）、GanttChartView。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/calendar.dart';
import '../model/display.dart';
import '../model/session.dart';
import '../state/task_interaction.dart';
import './widgets/bezier_ui.dart';
import 'calendar_gantt.dart';
import 'calendar_settings_dialog.dart';
import 'theme.dart';

/// Hosts the two gantt sub-modes. The sub-mode choice is persisted per conversation
/// (`Conversation.ganttMode`); a conversation that never used the calendar keeps the
/// old relative-hour view.
class GanttPanel extends StatefulWidget {
  final DisplaySnapshot snapshot;
  final TaskInteraction interaction;
  final PlanVersion? version;
  final CalendarSchedule calendar;
  final CalendarActions actions;
  final String initialMode;
  final ValueChanged<String> onModeChanged;

  /// Where the calendar settings dialog gets its "从材料识别" candidates from.
  /// Null in read-only contexts (history versions, tests).
  final CalendarProposalSource? proposalSource;
  final DateTime? clock;

  const GanttPanel({
    super.key,
    required this.snapshot,
    required this.interaction,
    required this.version,
    required this.calendar,
    required this.actions,
    required this.initialMode,
    required this.onModeChanged,
    this.proposalSource,
    this.clock,
  });

  @override
  State<GanttPanel> createState() => _GanttPanelState();
}

class _GanttPanelState extends State<GanttPanel> {
  late String _mode = widget.initialMode == 'calendar' ? 'calendar' : 'relative';

  @override
  void didUpdateWidget(covariant GanttPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMode != widget.initialMode) {
      _mode = widget.initialMode == 'calendar' ? 'calendar' : 'relative';
    }
  }

  void _setMode(String mode) {
    if (mode == _mode) return;
    // The old mode's hover anchor belongs to the other view; drop it before switching.
    widget.interaction.switchView();
    setState(() => _mode = mode);
    widget.onModeChanged(mode);
  }

  void _onModeSelected(String mode) {
    if (mode == _mode) return;
    _setMode(mode);
  }

  @override
  Widget build(BuildContext context) {
    final calendar = _mode == 'calendar';
    // 0.3.0：模式选择器不再单独占一行（图 6 红框的空行）。日历模式下它被并入日历
    // 工具带（CalendarGanttView 的 _toolbar，排在日/周之前）；相对工时模式只在图表
    // 上方保留紧邻的“日历排程／相对工时”切换（0.5.2 任务 04 删除了返回日历与说明）。
    if (calendar) {
      return CalendarGanttView(
        snapshot: widget.snapshot,
        version: widget.version,
        schedule: widget.calendar,
        interaction: widget.interaction,
        actions: widget.actions,
        clock: widget.clock,
        proposalSource: widget.proposalSource,
        onModeSelected: _onModeSelected,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _relativeModeBar(),
        Expanded(
          child: GanttChartView(
            snapshot: widget.snapshot,
            interaction: widget.interaction,
            groups: ganttGroupsFromVersion(widget.version),
          ),
        ),
      ],
    );
  }

  /// 相对工时视图顶部的薄工具行：只保留紧邻的「日历排程／相对工时」模式切换。
  ///
  /// 0.5.2 任务 04：图 4 红框里的「返回日历」按钮与“相对工时不使用日历时间轴…”
  /// 整段说明已删除——两种视图往返只依赖这个模式切换；仅日历有效的操作（日/周、
  /// 可用时间、自动安排、重排全部）本来就不在这个视图出现，模式仍经
  /// [GanttPanel.onModeChanged] 写回 `setGanttMode`。
  Widget _relativeModeBar() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          GanttModeSegments(
            calendar: false,
            height: 30,
            onChanged: _onModeSelected,
          ),
        ],
      ),
    );
  }
}

class GanttChartView extends StatefulWidget {
  final DisplaySnapshot snapshot;
  final TaskInteraction interaction;

  /// 分组描述（由版本组表适配）；为空时保持 0.5.0 的未分组顺序。
  final List<GanttGroupView> groups;

  const GanttChartView({
    super.key,
    required this.snapshot,
    required this.interaction,
    this.groups = const <GanttGroupView>[],
  });

  @override
  State<GanttChartView> createState() => _GanttChartViewState();
}

class _GanttChartViewState extends State<GanttChartView> {
  static const double labelWidth = 214;
  static const double rowHeight = 40;
  static const double groupHeight = 52;
  static const double captionHeight = 26;
  static const double headerHeight = 34;

  final ScrollController _horizontal = ScrollController();
  final ScrollController _vertical = ScrollController();
  final Map<String, GlobalKey> _keys = {};
  final Map<String, GlobalKey> _barKeys = {};
  final List<Timer> _anchorTimers = [];
  double _hOffset = 0;
  double _pxPerHour = 48;

  /// 已展开的真实组 ID；空 = 全部收起（初始显示组摘要）。
  final Set<String> _expandedGroupIds = <String>{};

  /// 未分组伪组默认展开，保证旧任务可见。
  bool _ungroupedExpanded = true;

  bool _groupExpanded(String groupId) => groupId == kGanttUngroupedGroupId
      ? _ungroupedExpanded
      : _expandedGroupIds.contains(groupId);

  void _toggleGroup(GanttGroupView group, {required bool isUngrouped}) {
    setState(() {
      if (isUngrouped) {
        _ungroupedExpanded = !_ungroupedExpanded;
        return;
      }
      if (!_expandedGroupIds.add(group.id)) {
        _expandedGroupIds.remove(group.id);
      }
    });
  }

  /// 任务所属组（真实组或未分组伪组）；无分组返回 null。
  GanttGroupView? _groupOfTask(String taskId) {
    if (widget.groups.isEmpty) return null;
    final claimed = <String>{};
    for (final group in widget.groups) {
      for (final id in group.taskIds) {
        if (!claimed.add(id)) continue;
        if (id == taskId) return group;
      }
    }
    return const GanttGroupView(
      id: kGanttUngroupedGroupId,
      name: '未分组',
      taskIds: <String>[],
    );
  }

  @override
  void initState() {
    super.initState();
    widget.interaction.registerRevealer(_revealAndRefresh);
    _horizontal.addListener(_onHorizontal);
    _vertical.addListener(_refreshDetailAnchor);
  }

  @override
  void didUpdateWidget(covariant GanttChartView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interaction != widget.interaction) {
      oldWidget.interaction.unregisterRevealer(_revealAndRefresh);
      widget.interaction.registerRevealer(_revealAndRefresh);
    }
  }

  @override
  void dispose() {
    widget.interaction.unregisterRevealer(_revealAndRefresh);
    _horizontal.removeListener(_onHorizontal);
    _vertical.removeListener(_refreshDetailAnchor);
    for (final t in _anchorTimers) {
      t.cancel();
    }
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  void _onHorizontal() {
    if (!_horizontal.hasClients) return;
    if ((_horizontal.offset - _hOffset).abs() < 0.5) return;
    setState(() => _hOffset = _horizontal.offset);
    _refreshDetailAnchor();
  }

  GlobalKey _keyFor(String id) => _keys.putIfAbsent(id, () => GlobalKey());

  GlobalKey _barKeyFor(String id) =>
      _barKeys.putIfAbsent(id, () => GlobalKey());

  Rect? _globalRect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _refreshDetailAnchor() {
    final id = widget.interaction.detailTaskId;
    if (id == null) return;
    final rect = _globalRect(_barKeys[id] ?? _keyFor(id));
    if (rect != null) {
      widget.interaction.setAnchor(id, rect, view: 'gantt');
    }
  }

  void _revealAndRefresh(String id) {
    _reveal(id);
    _anchorTimers.add(Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      _refreshDetailAnchor();
    }));
  }

  /// Scrolls AND pans so the target row/bar is genuinely visible.
  ///
  /// 定位命中折叠组内的子任务时先展开所属组，等一帧布局完成后再滚动。
  void _reveal(String id) {
    final group = _groupOfTask(id);
    final collapsed = group != null && !_groupExpanded(group.id);
    if (collapsed) {
      setState(() {
        if (group.id == kGanttUngroupedGroupId) {
          _ungroupedExpanded = true;
        } else {
          _expandedGroupIds.add(group.id);
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealNow(id);
      });
      return;
    }
    _revealNow(id);
  }

  void _revealNow(String id) {
    final ctx = _keys[id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: 0.35,
      );
    }
    final task = widget.snapshot.byId(id);
    if (task == null || !_horizontal.hasClients) return;
    if (task.startHours == null) return;
    final target = task.startHours! * _pxPerHour - 60;
    _horizontal.animateTo(
      target.clamp(0.0, _horizontal.position.maxScrollExtent),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  /// 与日历甘特共用同一可见行顺序（唯一来源，左标签/画布同序）。
  List<GanttRow> _rows() => buildGanttRows(
        snapshot: widget.snapshot,
        groups: widget.groups,
        isExpanded: _groupExpanded,
      );

  @override
  Widget build(BuildContext context) {
    final snap = widget.snapshot;
    if (snap.tasks.isEmpty) {
      return const Center(child: Text('还没有任务'));
    }
    final rows = _rows();
    final totalHours = math.max(1.0, snap.totalKnownHours.ceilToDouble());

    return LayoutBuilder(builder: (context, constraints) {
      final available = math.max(200.0, constraints.maxWidth - labelWidth);
      _pxPerHour = ((available - 40) / totalHours).clamp(16.0, 140.0);
      final timelineWidth = math.max(available, totalHours * _pxPerHour + 40);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(timelineWidth, totalHours),
          const Divider(height: 1),
          Expanded(
            child: Scrollbar(
              controller: _vertical,
              child: SingleChildScrollView(
                controller: _vertical,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: labelWidth,
                      child: Column(
                        children: [
                          for (var i = 0; i < rows.length; i++)
                            _labelCell(rows[i]),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        controller: _horizontal,
                        child: SizedBox(
                          width: timelineWidth,
                          child: Column(
                            children: [
                              for (var i = 0; i < rows.length; i++)
                                _barCell(rows[i], timelineWidth),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (snap.unresolvableReason != null)
            _Banner(
              icon: Icons.info_outline,
              text: snap.unresolvableReason!,
              tone: TsColors.pending,
            ),
        ],
      );
    });
  }

  // ------------------------------------------------------------- header

  Widget _header(double timelineWidth, double totalHours) {
    final step = totalHours > 40
        ? 8.0
        : totalHours > 16
            ? 4.0
            : totalHours > 8
                ? 2.0
                : 1.0;
    return SizedBox(
      height: headerHeight,
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('任务 · 相对累计工时',
                    maxLines: 2,
                    style: TextStyle(
                        fontSize: 10.5,
                        height: 1.25,
                        color: TsColors.textFaint)),
              ),
            ),
          ),
          Expanded(
            child: ClipRect(
              child: Stack(
                children: [
                  Positioned(
                    left: -_hOffset,
                    top: 0,
                    bottom: 0,
                    width: timelineWidth,
                    child: Stack(
                      children: [
                        for (var h = 0.0; h <= totalHours + 0.001; h += step)
                          Positioned(
                            left: h * _pxPerHour + 6,
                            top: 10,
                            child: Text(
                              h == 0 ? '0 小时' : '${_fmt(h)} 小时',
                              style: TextStyle(
                                  fontSize: 10.5, color: TsColors.textFaint),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- cells

  Widget _labelCell(GanttRow spec) {
    if (spec.isCaption) {
      return SizedBox(
        height: captionHeight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(4 + spec.depth * 14, 8, 4, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(spec.caption!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11,
                    color: TsColors.textFaint,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      );
    }
    if (spec.isGroup) return _groupLabelCell(spec);
    final task = spec.task!;
    final palette = StatusPalette.of(task.status);
    final selected = widget.interaction.selectedTaskId == task.id;
    return SizedBox(
      key: _keyFor(task.id),
      height: rowHeight,
      child: MouseRegion(
        onEnter: (e) => widget.interaction.enterTask(
          task.id,
          anchor: _globalRect(_keyFor(task.id)),
          view: 'gantt',
        ),
        onExit: (_) => widget.interaction.leaveTask(),
        child: GestureDetector(
          onTap: () => widget.interaction.selectAndReveal(
            task.id,
            anchor: _globalRect(_keyFor(task.id)),
            view: 'gantt',
          ),
          child: Container(
            color: selected ? TsColors.accentSoft : Colors.transparent,
            padding: EdgeInsets.only(
                left: 6 + spec.depth * 14, right: 6),
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration:
                      BoxDecoration(color: palette.foreground, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12)),
                ),
                if (task.isDone)
                  Text('已完成',
                      style:
                          TextStyle(fontSize: 10.5, color: TsColors.textFaint))
                else if (task.estimateKnown)
                  Text(task.estimateLabel,
                      style:
                          TextStyle(fontSize: 10.5, color: TsColors.textFaint)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 组摘要标签（相对工时视图）：展开/收起 + 名称 + 进度。
  Widget _groupLabelCell(GanttRow spec) {
    final group = spec.group!;
    final expanded = _groupExpanded(group.id);
    final progress = _groupProgressText(group);
    return SizedBox(
      key: _keyFor('group:${group.id}'),
      height: groupHeight,
      child: InkWell(
        key: Key('gantt-group-toggle-${group.id}'),
        borderRadius: BorderRadius.circular(6),
        onTap: () => _toggleGroup(group, isUngrouped: spec.isUngrouped),
        child: Container(
          color: spec.isUngrouped
              ? Colors.transparent
              : TsColors.surfaceAlt.withValues(alpha: 0.55),
          padding: const EdgeInsets.fromLTRB(2, 3, 6, 3),
          child: Row(
            children: [
              Icon(expanded ? Icons.expand_more : Icons.chevron_right,
                  size: 16, color: TsColors.textSecondary),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(group.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: TsColors.textPrimary)),
                    if (progress.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(progress,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10, color: TsColors.textFaint)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _groupProgressText(GanttGroupView group) {
    if (group.taskIds.isEmpty) return '暂无任务';
    var completed = 0;
    var scheduled = 0;
    var unknown = false;
    for (final id in group.taskIds) {
      final task = widget.snapshot.byId(id);
      if (task == null) continue;
      if (task.isDone) completed++;
      if (!task.estimateKnown) unknown = true;
      final start = task.startHours;
      final end = task.endHours;
      if (start != null && end != null) scheduled++;
    }
    if (scheduled == 0) return '完成 $completed/${group.taskIds.length} · 未排期';
    return '完成 $completed/${group.taskIds.length} · 已排 $scheduled 段'
        '${unknown ? ' · 工时待确认' : ''}';
  }

  Widget _barCell(GanttRow spec, double timelineWidth) {
    if (spec.isCaption) return const SizedBox(height: captionHeight);
    if (spec.isGroup) return _groupBarCell(spec, timelineWidth);
    final task = spec.task!;
    final palette = StatusPalette.of(task.status);
    final selected = widget.interaction.selectedTaskId == task.id;

    if (task.scheduleState == ScheduleState.scheduled &&
        task.startHours != null &&
        task.endHours != null) {
      final left = task.startHours! * _pxPerHour + 6;
      final width = math.max(6.0, (task.endHours! - task.startHours!) * _pxPerHour);
      return SizedBox(
        height: rowHeight,
        child: MouseRegion(
          onEnter: (e) => widget.interaction.enterTask(
            task.id,
            anchor: _globalRect(_barKeyFor(task.id)),
            view: 'gantt',
          ),
          onExit: (_) => widget.interaction.leaveTask(),
          child: GestureDetector(
            onTap: () => widget.interaction.selectAndReveal(
              task.id,
              anchor: _globalRect(_barKeyFor(task.id)),
              view: 'gantt',
            ),
            child: Stack(
              children: [
                for (var h = 0; h * _pxPerHour < timelineWidth; h++)
                  Positioned(
                    left: h * _pxPerHour + 6,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 0.6, color: TsColors.border),
                  ),
                Positioned(
                  left: left,
                  top: 9,
                  height: rowHeight - 18,
                  width: width,
                  child: KeyedSubtree(
                    key: ValueKey('gantt-bar-${task.id}'),
                    child: Container(
                      key: _barKeyFor(task.id),
                    decoration: bezierDecoration(
                      color: palette.background,
                      radius: 6,
                      border: Border.all(
                        color: selected
                            ? TsColors.accent
                            : palette.foreground.withValues(alpha: 0.35),
                        width: selected ? 1.6 : 1,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.centerLeft,
                    child: width > 76
                        ? Text(
                            '${_fmt(task.startHours!)}–${_fmt(task.endHours!)} h',
                            style: TextStyle(fontSize: 10.5, color: palette.foreground),
                          )
                        : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final note = task.scheduleState == ScheduleState.completed
        ? '已完成（不占剩余时间）'
        : '${task.scheduleNote ?? '未排期'}'
            '${task.estimateKnown ? '（已知时长 ${task.estimateLabel}）' : ''}';
    return SizedBox(
      height: rowHeight,
      child: MouseRegion(
        onEnter: (e) => widget.interaction.enterTask(
          task.id,
          anchor: _globalRect(_barKeyFor(task.id)),
          view: 'gantt',
        ),
        onExit: (_) => widget.interaction.leaveTask(),
        child: GestureDetector(
          onTap: () => widget.interaction.selectAndReveal(
            task.id,
            anchor: _globalRect(_barKeyFor(task.id)),
            view: 'gantt',
          ),
          child: Stack(
            children: [
              Positioned(
                left: 6,
                right: 12,
                top: rowHeight / 2 - 11,
                height: 22,
                child: Container(
                  key: _barKeyFor(task.id),
                  decoration: bezierDecoration(
                    radius: 6,
                    border: Border.all(
                      color: selected ? TsColors.accent : TsColors.border,
                      width: selected ? 1.6 : 1,
                    ),
                    color: task.scheduleState == ScheduleState.completed
                        ? TsColors.doneSoft
                        : Colors.transparent,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    note,
                    style:
                        TextStyle(fontSize: 10.5, color: TsColors.textFaint),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 组条（相对工时坐标）：覆盖已排子任务的最早开始至最晚结束。
  ///
  /// 只读汇总，不接收叶子的拖动/开始/结束/完成；点击只展开/收起。
  Widget _groupBarCell(GanttRow spec, double timelineWidth) {
    final group = spec.group!;
    var completed = 0;
    var unknown = false;
    double? start;
    double? end;
    for (final id in group.taskIds) {
      final task = widget.snapshot.byId(id);
      if (task == null) continue;
      if (task.isDone) completed++;
      if (!task.estimateKnown) unknown = true;
      final s = task.startHours;
      final e = task.endHours;
      if (s != null && e != null && e > s) {
        if (start == null || s < start) start = s;
        if (end == null || e > end) end = e;
      }
    }
    if (start == null || end == null) {
      return SizedBox(
        height: groupHeight,
        child: Stack(
          children: [
            for (var h = 0; h * _pxPerHour < timelineWidth; h++)
              Positioned(
                left: h * _pxPerHour + 6,
                top: 0,
                bottom: 0,
                child: Container(width: 0.6, color: TsColors.border),
              ),
            Positioned(
              left: 10,
              top: groupHeight / 2 - 9,
              child: Text(
                group.taskIds.isEmpty ? '暂无任务' : '未排期',
                style: TextStyle(fontSize: 10.5, color: TsColors.textFaint),
              ),
            ),
          ],
        ),
      );
    }
    final left = start * _pxPerHour + 6;
    final width = math.max(24.0, (end - start) * _pxPerHour);
    return SizedBox(
      height: groupHeight,
      child: Stack(
        children: [
          for (var h = 0; h * _pxPerHour < timelineWidth; h++)
            Positioned(
              left: h * _pxPerHour + 6,
              top: 0,
              bottom: 0,
              child: Container(width: 0.6, color: TsColors.border),
            ),
          Positioned(
            left: left,
            top: (groupHeight - 26) / 2,
            height: 26,
            width: width,
            child: _RelativeGroupBar(
              group: group,
              isUngrouped: spec.isUngrouped,
              completed: completed,
              total: group.taskIds.length,
              startHours: start,
              endHours: end,
              hasUnknownEstimate: unknown,
              onTap: () => _toggleGroup(group, isUngrouped: spec.isUngrouped),
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
}

/// 相对工时视图的组汇总条（只读 + 进度填充）。
class _RelativeGroupBar extends StatefulWidget {
  final GanttGroupView group;
  final bool isUngrouped;
  final int completed;
  final int total;
  final double startHours;
  final double endHours;
  final bool hasUnknownEstimate;
  final VoidCallback onTap;

  const _RelativeGroupBar({
    required this.group,
    required this.isUngrouped,
    required this.completed,
    required this.total,
    required this.startHours,
    required this.endHours,
    required this.hasUnknownEstimate,
    required this.onTap,
  });

  @override
  State<_RelativeGroupBar> createState() => _RelativeGroupBarState();
}

class _RelativeGroupBarState extends State<_RelativeGroupBar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ratio = widget.total <= 0
        ? 0.0
        : (widget.completed / widget.total).clamp(0.0, 1.0);
    String fmt(double v) =>
        v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    final duration = widget.endHours - widget.startHours;
    final label = '${widget.completed}/${widget.total} · ${fmt(duration)} h'
        '${widget.hasUnknownEstimate ? ' · 工时待确认' : ''}';
    return Tooltip(
      message: '${fmt(widget.startHours)}–${fmt(widget.endHours)} h'
          ' · 完成 ${widget.completed}/${widget.total}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          key: ValueKey('gantt-group-bar-${widget.group.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            decoration: bezierDecoration(
              color: _hover ? TsColors.surfaceAlt : TsColors.accentSoft,
              radius: 6,
              border:
                  Border.all(color: TsColors.accent.withValues(alpha: 0.55)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: ratio,
                  heightFactor: 1,
                  child: ColoredBox(
                    color: TsColors.accent.withValues(alpha: 0.22),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: TsColors.textSecondary,
                          ),
                        ),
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

class _Banner extends StatelessWidget {
  final IconData icon;
  final String text;

  /// Status tone. Nullable on purpose: [TsColors] is a runtime palette now, so it can
  /// no longer be a `const` default value.
  final Color? tone;

  const _Banner({
    required this.icon,
    required this.text,
    this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final color = tone ?? TsColors.textSecondary;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(0, 0, 0, 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: bezierDecoration(
        color: TsColors.background,
        radius: 8,
        border: Border.all(color: TsColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 11.5, color: color)),
          ),
        ],
      ),
    );
  }
}
