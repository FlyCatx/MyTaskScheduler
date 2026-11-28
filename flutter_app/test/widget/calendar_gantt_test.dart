// Calendar Gantt widget behaviour (0.06).
//
// Covers: real dates on the axis, day/week scale, the 日历排程 / 相对工时 sub-switch, a
// body drag that keeps the duration, an edge drag that changes it, Esc cancelling a drag,
// conflict marking for an allowed-but-visible overlap, and the "no availability" guidance.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/calendar.dart';
import 'package:taskscheduler_flutter/src/model/display.dart';
import 'package:taskscheduler_flutter/src/model/plan.dart';
import 'package:taskscheduler_flutter/src/model/session.dart';
import 'package:taskscheduler_flutter/src/model/task_group.dart';
import 'package:taskscheduler_flutter/src/state/calendar_planner.dart';
import 'package:taskscheduler_flutter/src/state/task_interaction.dart';
import 'package:taskscheduler_flutter/src/ui/calendar_gantt.dart';
import 'package:taskscheduler_flutter/src/ui/gantt_chart.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

import '../support/test_support.dart';

const int _offset = 480;

DateTime at(String wall) {
  final parts = wall.split(' ');
  final date = parts[0].split('-').map(int.parse).toList();
  final time =
      parts.length > 1 ? parts[1].split(':').map(int.parse).toList() : [0, 0];
  return DateTime.utc(date[0], date[1], date[2], time[0], time[1])
      .subtract(const Duration(minutes: _offset));
}

CalendarSettings settings({bool available = true}) => CalendarSettings(
      timezoneOffsetMinutes: _offset,
      planningStartDate: '2026-11-18',
      planningDays: 7,
      weekly: available
          ? WeeklyAvailability({
              for (var d = 1; d <= 7; d++) d: const [WallClockRange(480, 1080)],
            })
          : WeeklyAvailability.empty,
    );

class Recorded {
  final List<CalendarEditOutcome> commits = <CalendarEditOutcome>[];
  int autoRuns = 0;
  int readyCalls = 0;
}

CalendarActions actions(Recorded record, {bool canEdit = true}) => CalendarActions(
      canEdit: canEdit,
      commit: (outcome) async {
        record.commits.add(outcome);
        return true;
      },
      autoSchedule: ({required bool keepManual}) async {
        record.autoRuns++;
        return null;
      },
      applySettings: (settings, {required bool reschedule}) async => true,
      ensureReady: () async {
        record.readyCalls++;
        return null;
      },
    );

/// A real pointer drag produces many move events; a single `tester.drag` can be
/// consumed entirely by the touch slop and then delivers no `onPanUpdate` at all, which
/// would make these tests pass vacuously.
Future<void> dragInSteps(
  WidgetTester tester,
  Offset start,
  Offset total, {
  int steps = 6,
}) async {
  final gesture = await tester.startGesture(start);
  await tester.pump();
  final step = total / steps.toDouble();
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(step);
    await tester.pump();
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

/// 分组甘特测试数据：三组 + 空组 + 未分组；覆盖未排、完成、跨组依赖、多片段、未知工时。
///
/// * grp-1（第一阶段）：g1-a（定时两段跨日）、g1-b（依赖 a）、done-f（已完成）；
/// * grp-2（第二阶段）：g2-c（依赖 g1-a，跨组依赖，与 a 时间重叠）、g2-u（未知工时未排）；
/// * grp-unsched：g2-d（待确认），全部未排；
/// * grp-empty：空组；
/// * ungrouped-e：不属于任何组，进入“未分组”伪组。
LocalPlan groupedPlan() => const LocalPlan(
      summary: '分组甘特样例',
      tasks: <TaskRecord>[
        TaskRecord(
          id: 'g1-a',
          name: '整理实验要求',
          estimatedHours: 0.5,
          executionSignature: 'sig-a',
        ),
        TaskRecord(
          id: 'g1-b',
          name: '实现 ListInit',
          dependsOn: <String>['g1-a'],
          estimatedHours: 2,
          executionSignature: 'sig-b',
        ),
        TaskRecord(
          id: 'done-f',
          name: '已完成的历史任务',
          estimatedHours: 1,
          executionSignature: 'sig-f',
          completion: Completion.done,
        ),
        TaskRecord(
          id: 'g2-c',
          name: '编写实验报告',
          dependsOn: <String>['g1-a'],
          estimatedHours: 1,
          executionSignature: 'sig-c',
        ),
        TaskRecord(
          id: 'g2-u',
          name: '未知工时的任务',
          executionSignature: 'sig-u',
        ),
        TaskRecord(
          id: 'g2-d',
          name: '待补充材料',
          estimatedHours: 1,
          preconditions: <Precondition>[
            Precondition(description: '等待材料', status: 'unknown'),
          ],
          executionSignature: 'sig-d',
        ),
        TaskRecord(
          id: 'ungrouped-e',
          name: '临时任务',
          estimatedHours: 1,
          executionSignature: 'sig-e',
        ),
      ],
    );

PlanVersion groupedVersion() {
  final plan = groupedPlan();
  return PlanVersion(
    id: 'ver-groups',
    conversationId: 'conv-groups',
    createdAt: at('2026-11-17 07:00'),
    summary: plan.summary,
    tasks: plan.tasks,
    groups: const <TaskGroup>[
      TaskGroup(
        id: 'grp-1',
        name: '第一阶段',
        order: 0,
        taskIds: <String>['g1-a', 'g1-b', 'done-f'],
      ),
      TaskGroup(
        id: 'grp-2',
        name: '第二阶段',
        order: 1,
        taskIds: <String>['g2-c', 'g2-u'],
      ),
      TaskGroup(
        id: 'grp-unsched',
        name: '全部未排',
        order: 2,
        taskIds: <String>['g2-d'],
      ),
      TaskGroup(id: 'grp-empty', name: '空组', order: 3, taskIds: <String>[]),
    ],
    calendar: CalendarSchedule(
      settings: settings(),
      segments: <ScheduleSegment>[
        ScheduleSegment(
          id: 's-g1a-1',
          taskId: 'g1-a',
          start: at('2026-11-18 08:00'),
          end: at('2026-11-18 08:30'),
        ),
        ScheduleSegment(
          id: 's-g1a-2',
          taskId: 'g1-a',
          start: at('2026-11-19 08:00'),
          end: at('2026-11-19 09:00'),
        ),
        // 与 s-g1a-1 重叠：用于折叠前后冲突输出对照。
        ScheduleSegment(
          id: 's-g2c-1',
          taskId: 'g2-c',
          start: at('2026-11-18 08:15'),
          end: at('2026-11-18 08:45'),
        ),
        ScheduleSegment(
          id: 's-ung-e',
          taskId: 'ungrouped-e',
          start: at('2026-11-18 20:00'),
          end: at('2026-11-18 21:00'),
        ),
      ],
    ),
  );
}

DisplaySnapshot groupedSnapshot() =>
    FakeScheduleEngine.buildSnapshotFor(groupedPlan());

void main() {
  final plan = samplePlan();
  final snapshot = FakeScheduleEngine.buildSnapshotFor(plan);
  final version = PlanVersion(
    id: 'ver-calendar',
    conversationId: 'conv-1',
    createdAt: at('2026-11-18 07:00'),
    summary: plan.summary,
    tasks: plan.tasks,
    calendar: CalendarSchedule(
      settings: settings(),
      segments: [
        ScheduleSegment(
          id: 's1',
          taskId: 'task-a',
          start: at('2026-11-18 08:00'),
          end: at('2026-11-18 08:30'),
        ),
        // task-b is estimated at 2h and split 1h + 1h across two days.
        ScheduleSegment(
          id: 's2',
          taskId: 'task-b',
          start: at('2026-11-18 14:00'),
          end: at('2026-11-18 15:00'),
        ),
        ScheduleSegment(
          id: 's3',
          taskId: 'task-b',
          start: at('2026-11-19 08:00'),
          end: at('2026-11-19 09:00'),
        ),
      ],
    ),
  );

  Future<void> pumpCalendar(
    WidgetTester tester, {
    required CalendarSchedule schedule,
    required CalendarActions calendarActions,
    PlanVersion? versionOverride,
    DisplaySnapshot? snapshotOverride,
    TaskInteraction? interaction,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 700,
          child: CalendarGanttView(
            snapshot: snapshotOverride ?? snapshot,
            version: versionOverride ?? version,
            schedule: schedule,
            interaction: interaction ?? TaskInteraction(),
            actions: calendarActions,
            clock: at('2026-11-17 23:00'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('the axis shows real dates and hours', (tester) async {
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded()),
    );
    expect(find.textContaining('11月18日'), findsWidgets);
    expect(find.textContaining('周三'), findsWidgets);
    // Hour ticks are real clock hours, not cumulative work hours.
    expect(find.text('08:00'), findsWidgets);
    expect(find.text('小时').evaluate().length, 0,
        reason: 'the calendar axis must not show a relative-hour label');
  });

  testWidgets('a task with two segments renders both of them', (tester) async {
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded()),
    );
    // task-b is split across two days: one bar per segment.
    expect(find.byKey(const Key('calendar-segment-s2')), findsOneWidget);
    expect(find.byKey(const Key('calendar-segment-s3')), findsOneWidget);
    // A 1h bar cannot fit "14:00–15:00", so it shows the start time only.
    expect(find.text('14:00'), findsWidgets);
    // Per-task summary: 2h placed of an estimated 2h => fully scheduled.
    expect(find.textContaining('已安排 2 小时'), findsWidgets);
  });

  testWidgets('dragging a segment body keeps its duration', (tester) async {
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(record),
    );
    final bar = find.byKey(const Key('calendar-segment-s2'));
    expect(bar, findsOneWidget);
    await dragInSteps(tester, tester.getCenter(bar), const Offset(60, 0));

    expect(record.commits, hasLength(1));
    final outcome = record.commits.single;
    expect(outcome.ok, isTrue);
    final moved = outcome.schedule!.segmentById('s2')!;
    expect(moved.minutes, 60, reason: 'a body drag must not change the duration');
    expect(moved.start.isAfter(at('2026-11-18 14:00')), isTrue);
    // The estimate is untouched because the duration is untouched.
    expect(outcome.tasks!.firstWhere((t) => t.id == 'task-b').estimatedHours, 2);
  });

  testWidgets('dragging blank timeline pans; dragging a bar still edits it',
      (tester) async {
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(record),
    );
    final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right);
    expect(horizontal, findsOneWidget);
    final scroll = tester.state<ScrollableState>(horizontal);
    scroll.position.jumpTo(400);
    await tester.pump();
    final before = scroll.position.pixels;

    // 时间轴右半段没有任务条：按住空白向左拖 → 内容左移、offset 增大。
    final body = tester.getRect(horizontal);
    final blank = Offset(body.right - 60, body.top + 90);
    final gesture =
        await tester.startGesture(blank, kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(-16, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, closeTo(before + 80, 3),
        reason: '空白拖动应平移时间轴（向右拖时 offset 减小）');

    // 任务条上的手势仍归任务编辑，不触发背景平移。
    final afterPan = scroll.position.pixels;
    await dragInSteps(tester, tester.getCenter(find.byKey(const Key('calendar-segment-s2'))),
        const Offset(40, 0));
    expect(record.commits, hasLength(1));
    expect(scroll.position.pixels, closeTo(afterPan, 0.5),
        reason: '从任务条开始的手势不能同时平移画布');
  });

  testWidgets('周模式下的空白时间轴同样可以平移', (tester) async {
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded()),
    );
    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();

    final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right);
    final scroll = tester.state<ScrollableState>(horizontal);
    scroll.position.jumpTo(300);
    await tester.pump();
    final before = scroll.position.pixels;
    final body = tester.getRect(horizontal);
    final gesture = await tester.startGesture(
        Offset(body.right - 80, body.top + 90),
        kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, closeTo(before + 100, 3));
  });

  testWidgets('edge auto-scroll follows the real pointer without double delta',
      (tester) async {
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(record),
    );
    final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right);
    final scroll = tester.state<ScrollableState>(horizontal);
    await tester.pump();

    final bar = find.byKey(const Key('calendar-segment-s2'));
    final start = tester.getCenter(bar);
    final gesture = await tester.startGesture(start);
    await tester.pump();
    for (var i = 0; i < 18; i++) {
      await gesture.moveBy(const Offset(50, 0));
      await tester.pump();
    }
    final beforeOffset = scroll.position.pixels;

    String preview() =>
        tester.widget<Text>(find.textContaining('→').first).data!;
    int startMinutes(String text) {
      final m = RegExp(r'(\d{2}):(\d{2}) →').firstMatch(text)!;
      return int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
    }

    final beforeMinutes = startMinutes(preview());
    // Five 40 ms auto-scroll ticks: 60 px of scroll = 60 / 0.8 = 75 minutes.
    await tester.pump(const Duration(milliseconds: 200));
    final afterOffset = scroll.position.pixels;
    final afterMinutes = startMinutes(preview());
    expect(afterOffset, greaterThan(beforeOffset), reason: '边缘应持续滚动');
    final expected = (afterOffset - beforeOffset) / 0.8;
    expect(afterMinutes - beforeMinutes, closeTo(expected, 6),
        reason: '只按真实滚动量移动，不能把鼠标位置再伪造一次（双倍位移）');

    // Move the same pointer to the left edge: direction must reverse immediately.
    final leftEdge = Offset(220, tester.getCenter(bar).dy);
    await gesture.moveTo(leftEdge);
    await tester.pump(const Duration(milliseconds: 200));
    expect(scroll.position.pixels, lessThan(afterOffset),
        reason: '移到左侧后应反向滚动，不能沿用旧方向');

    await gesture.up();
    await tester.pumpAndSettle();
    final stopped = scroll.position.pixels;
    await tester.pump(const Duration(milliseconds: 300));
    expect(scroll.position.pixels, closeTo(stopped, 0.5),
        reason: '释放后不能残留自动滚动计时器');
  });

  testWidgets('dragging the right edge changes the duration and the estimate',
      (tester) async {
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(record),
    );
    final rect = tester.getRect(find.byKey(const Key('calendar-segment-s2')));
    // Grab the right edge from *inside* the segment (its 7px edge zone).
    await dragInSteps(
      tester,
      Offset(rect.right - 3, rect.center.dy),
      const Offset(64, 0),
    );

    expect(record.commits, hasLength(1));
    final outcome = record.commits.single;
    final resized = outcome.schedule!.segmentById('s2')!;
    expect(resized.minutes, greaterThan(60),
        reason: 'dragging the right edge must extend the segment');
    expect(resized.start, at('2026-11-18 14:00'),
        reason: 'the left edge stays put when resizing the right one');
    // task-b was fully scheduled (2h of a 2h estimate), so the estimate follows the sum
    // of *all* its segments (135 + 60 = 195), not just the edited one.
    final updated = outcome.tasks!.firstWhere((t) => t.id == 'task-b');
    expect((updated.estimatedHours! * 60).round(),
        outcome.schedule!.minutesForTask('task-b'));
  });

  testWidgets('Esc cancels a drag without committing anything', (tester) async {
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(record),
    );
    final gesture = await tester
        .startGesture(tester.getCenter(find.byKey(const Key('calendar-segment-s2'))));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    // The live preview bar is shown while dragging.
    expect(find.textContaining('松手保存'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(record.commits, isEmpty);
    expect(find.textContaining('松手保存'), findsNothing);
  });

  testWidgets('an overlapping drag is allowed, saved, and marked as a conflict',
      (tester) async {
    // task-a and task-b overlapping on purpose: allowed to exist, must be visible.
    final schedule = version.calendar.copyWith(segments: [
      ...version.calendar.segments,
      ScheduleSegment(
        id: 's4',
        taskId: 'task-a',
        start: at('2026-11-18 14:30'),
        end: at('2026-11-18 15:30'),
      ),
    ]);
    await pumpCalendar(
      tester,
      schedule: schedule,
      calendarActions: actions(Recorded()),
    );
    expect(find.textContaining('冲突'), findsWidgets);
    expect(find.textContaining('重叠'), findsWidgets);
    // The save path is never blocked by a conflict.
    expect(find.textContaining('允许保存'), findsWidgets);
  });

  testWidgets('without availability the view asks for it instead of inventing time',
      (tester) async {
    await pumpCalendar(
      tester,
      schedule: CalendarSchedule(settings: settings(available: false)),
      calendarActions: actions(Recorded()),
    );
    expect(find.textContaining('还没有设置可用时间'), findsOneWidget);
    expect(find.textContaining('不会假设你每天 24 小时'), findsOneWidget);
    expect(find.textContaining('未排期'), findsWidgets);
  });

  testWidgets('read-only history disables the calendar editing affordances',
      (tester) async {
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded(), canEdit: false),
    );
    expect(find.text('历史版本只读'), findsOneWidget);
  });

  testWidgets('the auto-schedule explanation strip is not drawn', (tester) async {
    // 0.09：删除了“已根据可用时间自动安排…N 个任务未排期”的说明条；
    // 没有冲突也没有排程说明时，这条横幅不再出现（冲突仍由下方的冲突条呈现）。
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded()),
    );
    expect(find.textContaining('已根据可用时间自动安排'), findsNothing);
    expect(find.textContaining('个任务未排期'), findsNothing);
    // 轴标题只保留功能名，不再带括号说明。
    expect(find.textContaining('真实日期时间'), findsNothing);
    expect(find.text('任务 · 已安排/预计'), findsOneWidget);
  });

  testWidgets('the gantt sub-switch keeps 相对工时 as the old default', (tester) async {
    final modes = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 700,
          child: GanttPanel(
            snapshot: snapshot,
            interaction: TaskInteraction(),
            version: version,
            calendar: version.calendar,
            actions: actions(Recorded()),
            initialMode: 'relative',
            onModeChanged: modes.add,
            clock: at('2026-11-17 23:00'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(GanttChartView), findsOneWidget,
        reason: 'a conversation that never used the calendar keeps 相对工时');
    expect(find.byType(CalendarGanttView), findsNothing);

    await tester.tap(find.text('日历排程'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarGanttView), findsOneWidget);
    expect(find.byType(GanttChartView), findsNothing);
    expect(modes, ['calendar']);

    await tester.tap(find.text('相对工时'));
    await tester.pumpAndSettle();
    expect(find.byType(GanttChartView), findsOneWidget);
    expect(modes, ['calendar', 'relative']);

    // 0.09：相对工时视图顶部的两条说明条与轴标题的括号行已删除。
    expect(find.textContaining('时间轴是相对累计工时'), findsNothing);
    expect(find.textContaining('预计工时未知，时间轴上不给'), findsNothing);
    expect(find.text('任务 · 相对累计工时'), findsOneWidget);
    expect(find.textContaining('单人串行，不是日历排程'), findsNothing);
  });

  testWidgets('day/week scale and the today button stay available', (tester) async {
    await pumpCalendar(
      tester,
      schedule: version.calendar,
      calendarActions: actions(Recorded()),
    );
    expect(find.byKey(const Key('calendar-scale')), findsOneWidget);
    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();
    // Week scale still shows real dates.
    expect(find.textContaining('11月18日'), findsWidgets);
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------- 0.3.0 新增

  Future<void> resizeTo(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  /// 用生产里的 [GanttPanel] 打开展示（模式选择器由它注入日历工具带）。
  Future<List<String>> pumpPanel(
    WidgetTester tester, {
    String initialMode = 'calendar',
    Size size = const Size(1200, 700),
    CalendarSchedule? schedule,
    bool canEdit = true,
    double textScale = 1.0,
  }) async {
    await resizeTo(tester, size);
    final modes = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: GanttPanel(
          snapshot: snapshot,
          interaction: TaskInteraction(),
          version: version,
          calendar: schedule ?? version.calendar,
          actions: actions(Recorded(), canEdit: canEdit),
          initialMode: initialMode,
          onModeChanged: modes.add,
          clock: at('2026-11-17 23:00'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return modes;
  }

  Finder horizontalScrollable() => find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.right);

  ScrollPosition horizontalPosition(WidgetTester tester) =>
      tester.state<ScrollableState>(horizontalScrollable()).position;

  Future<void> scrollTo(WidgetTester tester, double target) async {
    horizontalPosition(tester).jumpTo(target);
    await tester.pumpAndSettle();
  }

  String zoomPercent(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('calendar-zoom-percent'))).data!;

  /// 表头文字左边缘（只考虑落在 [nearX] 附近 220 px 内的同一条标签）。
  double? headerLabelNear(WidgetTester tester, String label, double nearX) {
    for (final element in find.text(label).evaluate()) {
      final box = element.renderObject as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final left = box.localToGlobal(Offset.zero).dx;
      if ((left - nearX).abs() < 220) return left;
    }
    return null;
  }

  /// 唯一表头标签的左边缘（不要求当前滚动位置可见）。
  double labelLeft(WidgetTester tester, String label) {
    final elements = find.text(label).evaluate().toList(growable: false);
    expect(elements, hasLength(1), reason: '表头应只有一个“$label”');
    final box = elements.single.renderObject as RenderBox?;
    expect(box, isNotNull);
    return box!.localToGlobal(Offset.zero).dx;
  }

  testWidgets('模式选择并入日历工具带：与日/周/今天同一行，没有独立空行', (tester) async {
    await pumpPanel(tester);
    expect(find.byKey(const Key('gantt-submode')), findsOneWidget);
    expect(find.byKey(const Key('calendar-scale')), findsOneWidget);
    // 模式选择（日历排程/相对工时）与日/周、今天在同一条工具带里。
    final modeY = tester.getCenter(find.text('日历排程')).dy;
    for (final label in <String>['周', '今天', '可用时间', '自动安排', '重排全部']) {
      expect((tester.getCenter(find.text(label)).dy - modeY).abs(),
          lessThanOrEqualTo(1.0),
          reason: '“$label”必须与模式选择同处一条工具带（宽度足够时同处一行）');
    }
    // 视图顶部就是工具带：父级不再单独保留一行“日历视图 …”的空行。
    final viewTop = tester.getTopLeft(find.byType(CalendarGanttView)).dy;
    final modeTop = tester.getTopLeft(find.byKey(const Key('gantt-submode'))).dy;
    expect(modeTop - viewTop, lessThanOrEqualTo(1.0),
        reason: '工具带之后不能再有下面那样的独立模式行（0.3.0 去掉了红框空行）');
    expect(tester.takeException(), isNull);
  });

  testWidgets('相对工时只保留模式切换（无返回日历/说明），切回仍写回 setGanttMode',
      (tester) async {
    final modes = await pumpPanel(tester, initialMode: 'relative');
    expect(find.byType(GanttChartView), findsOneWidget);
    // 0.5.2 任务 04：图 4 红框的“返回日历”按钮与整段说明已删除，只留模式切换。
    expect(find.byKey(const Key('gantt-back-to-calendar')), findsNothing);
    expect(find.text('返回日历'), findsNothing);
    expect(find.textContaining('相对工时不使用日历时间轴'), findsNothing);
    expect(find.text('日历排程'), findsOneWidget);
    expect(find.text('相对工时'), findsOneWidget);
    // 仅对日历有效的操作在相对工时视图里不出现。
    expect(find.text('自动安排'), findsNothing);
    expect(find.text('重排全部'), findsNothing);
    expect(find.text('可用时间'), findsNothing);
    expect(find.text('周'), findsNothing);

    // 仍然用紧邻的“日历排程／相对工时”切换往返，并经 onModeChanged 写回。
    await tester.tap(find.text('日历排程'));
    await tester.pumpAndSettle();
    expect(modes, <String>['calendar'], reason: '模式切换必须经 onModeChanged 写回');
    expect(find.byType(CalendarGanttView), findsOneWidget);
    // 日历模式下选择器已在工具带里，日/周等操作也回来了。
    expect(find.text('日历排程'), findsOneWidget);
    expect(find.text('自动安排'), findsOneWidget);

    await tester.tap(find.text('相对工时'));
    await tester.pumpAndSettle();
    expect(modes, <String>['calendar', 'relative']);
    expect(find.byType(GanttChartView), findsOneWidget);
  });

  testWidgets('相对工时视图没有底部“没有可立即执行的任务”橙色提示，图表吃满高度',
      (tester) async {
    final note = '没有可立即执行的任务：所有剩余任务均受阻/待确认，'
        '或依赖受阻/待确认的前置任务';
    final withNote = CalendarSchedule(
      settings: version.calendar.settings,
      segments: version.calendar.segments,
      autoGenerated: version.calendar.autoGenerated,
      note: note,
    );
    await pumpPanel(tester,
        initialMode: 'relative', schedule: withNote, size: const Size(1200, 700));
    // 第二处红框：提示文案、橙色容器与其边距/高度都不在相对工时视图。
    expect(find.textContaining('没有可立即执行的任务'), findsNothing);
    expect(find.textContaining('所有剩余任务均受阻'), findsNothing);
    // 图表占满模式条之外的可用高度（没有被隐藏的提示条吃掉空间）。
    final chart = tester.getRect(find.byType(GanttChartView));
    final panel = tester.getRect(find.byType(GanttPanel));
    expect(panel.bottom - chart.bottom, lessThanOrEqualTo(2),
        reason: '图表底部直接贴住面板底部，不存在提示条容器');
    expect(chart.height, greaterThan(600));
    // 模式切换仍可用：切到日历后，排程说明属于日历视图（不在本项删除范围）。
    await tester.tap(find.text('日历排程'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarGanttView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄窗只整组换行、不溢出，工具仍然可达', (tester) async {
    await pumpPanel(tester, size: const Size(560, 620));
    expect(tester.takeException(), isNull);
    for (final key in <Key>[
      const Key('gantt-submode'),
      const Key('calendar-scale'),
      const Key('calendar-zoom-in'),
      const Key('calendar-zoom-out'),
    ]) {
      expect(find.byKey(key), findsOneWidget);
    }
    expect(find.text('自动安排'), findsOneWidget);
    // 换行后工具带更高；关键是控件彼此不重叠、都仍在视口内。
    final rects = <Rect>[
      tester.getRect(find.byKey(const Key('gantt-submode'))),
      tester.getRect(find.byKey(const Key('calendar-scale'))),
      tester.getRect(find.text('今天')),
      tester.getRect(find.text('可用时间')),
      tester.getRect(find.text('自动安排')),
      tester.getRect(find.text('重排全部')),
    ];
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse,
            reason: '窄窗下工具带控件不得互相覆盖（$i vs $j）');
      }
    }
  });

  testWidgets('右下角缩放条：百分比、上下限禁用、锚点时刻不跳', (tester) async {
    await pumpPanel(tester);
    expect(zoomPercent(tester), '100%');
    // 缩放条浮在图表视口右下角：不压住底部水平滚动条，也不在左侧任务名列上。
    final percentRect = tester.getRect(find.byKey(const Key('calendar-zoom-percent')));
    final viewRect = tester.getRect(find.byType(CalendarGanttView));
    expect(percentRect.right, lessThan(viewRect.right));
    expect(percentRect.bottom, lessThan(viewRect.bottom));
    expect(percentRect.left, greaterThan(viewRect.left + 300));

    await scrollTo(tester, 600);
    final position = horizontalPosition(tester);
    final viewport = position.viewportDimension;
    final beforeOffset = position.pixels;
    final centerMinutes = (beforeOffset + viewport / 2) / 0.8; // 日视图 48 px/小时
    await tester.tap(find.byKey(const Key('calendar-zoom-in')));
    await tester.pumpAndSettle();
    expect(zoomPercent(tester), '125%');
    expect(position.pixels,
        closeTo(centerMinutes * (0.8 * 1.25) - viewport / 2, 2.0),
        reason: '缩放后视口中心代表的时刻必须保持不变（用日历自己的滚动控制器换算）');

    await tester.tap(find.byKey(const Key('calendar-zoom-out')));
    await tester.pumpAndSettle();
    expect(zoomPercent(tester), '100%');

    // 一直放大到上限：按钮禁用，百分比停在 400%。
    for (var i = 0; i < 12; i++) {
      final button = tester.widget<InkWell>(find.descendant(
        of: find.byKey(const Key('calendar-zoom-in')),
        matching: find.byType(InkWell),
      ));
      if (button.onTap == null) break;
      await tester.tap(find.byKey(const Key('calendar-zoom-in')));
      await tester.pumpAndSettle();
    }
    expect(zoomPercent(tester), '400%');
    expect(
      tester
          .widget<InkWell>(find.descendant(
            of: find.byKey(const Key('calendar-zoom-in')),
            matching: find.byType(InkWell),
          ))
          .onTap,
      isNull,
      reason: '到上限必须禁用放大',
    );
    // 下限同理（400% → 50% 需要 8 次 −25%…这里只验证能到下限并禁用）。
    for (var i = 0; i < 20; i++) {
      final button = tester.widget<InkWell>(find.descendant(
        of: find.byKey(const Key('calendar-zoom-out')),
        matching: find.byType(InkWell),
      ));
      if (button.onTap == null) break;
      await tester.tap(find.byKey(const Key('calendar-zoom-out')));
      await tester.pumpAndSettle();
    }
    expect(zoomPercent(tester), '50%');
    expect(
      tester
          .widget<InkWell>(find.descendant(
            of: find.byKey(const Key('calendar-zoom-out')),
            matching: find.byType(InkWell),
          ))
          .onTap,
      isNull,
      reason: '到下限必须禁用缩小',
    );
  });

  testWidgets('缩放后同一时刻的表头与任务块仍然对齐（日/周两种刻度）', (tester) async {
    await pumpPanel(tester);
    await scrollTo(tester, 300);

    double dayAlignmentDelta() {
      final seg = tester.getTopLeft(find.byKey(const Key('calendar-segment-s1'))).dx;
      final tick = headerLabelNear(tester, '08:00', seg);
      expect(tick, isNotNull, reason: '日视图应能看到 08:00 时刻刻度');
      // 表头小时文字左侧有 4 px 内边距，任务块从精确时刻开始。
      return tick! - seg;
    }

    for (var i = 0; i < 2; i++) {
      final delta = dayAlignmentDelta();
      expect(delta, inInclusiveRange(2.5, 6.0),
          reason: '表头 08:00 与 08:00 开始的任务块必须对在同一时刻（第 $i 次）');
      if (i == 0) {
        await tester.tap(find.byKey(const Key('calendar-zoom-in')));
      } else {
        await tester.tap(find.byKey(const Key('calendar-zoom-out')));
      }
      await tester.pumpAndSettle();
    }

    // 周视图：用两天表头实测“每天宽度”，再验证同一时刻的偏移比例不变。
    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();
    await scrollTo(tester, 200);
    final day0 = labelLeft(tester, '11月18日 周三');
    final day1 = labelLeft(tester, '11月19日 周四');
    final dayWidth = day1 - day0;
    expect(dayWidth, greaterThan(100));
    // s3 = 2026-11-19 08:00 → 距范围起点 32 小时（1 天 + 8 小时）。
    final s3 = tester.getTopLeft(find.byKey(const Key('calendar-segment-s3'))).dx;
    final expected = day0 + dayWidth + dayWidth / 24 * 8 - 5;
    expect(s3, closeTo(expected, 2.5),
        reason: '周视图表头日期与任务块必须用同一套每小时宽度');

    await tester.tap(find.byKey(const Key('calendar-zoom-in')));
    await tester.pumpAndSettle();
    final day0b = labelLeft(tester, '11月18日 周三');
    final day1b = labelLeft(tester, '11月19日 周四');
    final dayWidthB = day1b - day0b;
    final s3b = tester.getTopLeft(find.byKey(const Key('calendar-segment-s3'))).dx;
    expect(s3b, closeTo(day0b + dayWidthB + dayWidthB / 24 * 8 - 5, 2.5),
        reason: '缩放后表头与任务块仍对齐');
  });

  testWidgets('只读历史版本仍可缩放，编辑禁用逻辑不变', (tester) async {
    await pumpPanel(tester, canEdit: false);
    expect(find.text('历史版本只读'), findsOneWidget);
    expect(zoomPercent(tester), '100%');
    await tester.tap(find.byKey(const Key('calendar-zoom-in')));
    await tester.pumpAndSettle();
    expect(zoomPercent(tester), '125%');
    expect(tester.takeException(), isNull);
    // 日历工具带里的编辑动作仍禁用（仅有日历有效的动作按原条件显示）。
    final auto = tester.widget<FilledButton>(find.ancestor(
      of: find.text('自动安排'),
      matching: find.byType(FilledButton),
    ));
    expect(auto.onPressed, isNull);
  });

  // ---------------------------------------------------------------- 分组行

  int conflictRowCount(WidgetTester tester) =>
      find
          .byWidgetPredicate((widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>)
                  .value
                  .startsWith('calendar-conflict-row-'))
          .evaluate()
          .length;

  testWidgets('唯一可见行顺序：无分组时保持旧顺序；分组时组行+缩进子行', (tester) async {
    // 无分组：旧计划行为不变（已排 → 未排期说明 → 已完成说明）。
    final legacySnapshot = FakeScheduleEngine.buildSnapshotFor(samplePlan());
    final legacyRows = buildGanttRows(
      snapshot: legacySnapshot,
      isExpanded: (_) => true,
    );
    expect(legacyRows.map((r) => r.kind),
        isNot(contains(GanttRowKind.group)));
    expect(legacyRows.map((r) => r.caption), contains('未排期'));

    // 有分组：初始收起 → 4 个组行（3 个真实组 + 未分组伪组），子任务不出现。
    final gv = groupedVersion();
    final snapshot = groupedSnapshot();
    final collapsedRows = buildGanttRows(
      snapshot: snapshot,
      groups: ganttGroupsFromVersion(gv),
      isExpanded: (_) => false,
    );
    expect(collapsedRows.where((r) => r.isGroup), hasLength(5));
    expect(collapsedRows.where((r) => r.isTask), isEmpty);
    expect(
      collapsedRows.map((r) => r.group?.id).toList(),
      <String>[
        'grp-1',
        'grp-2',
        'grp-unsched',
        'grp-empty',
        kGanttUngroupedGroupId,
      ],
    );

    // 展开 grp-1：组内子行按计划建议/显示顺序排列（与任务清单一致），全部缩进一级；
    // 旧的“已排/未排/已完成”语义由每个子行自己的状态文案表达。
    final expandedRows = buildGanttRows(
      snapshot: snapshot,
      groups: ganttGroupsFromVersion(gv),
      isExpanded: (id) => id == 'grp-1',
    );
    final expectedOrder = <String>[
      for (final id in snapshot.order)
        if (const <String>{'g1-a', 'g1-b', 'done-f'}.contains(id)) id,
    ];
    final childTasks = expandedRows
        .where((r) => r.isTask && r.depth == 1)
        .toList(growable: false);
    expect(childTasks.map((r) => r.task!.id).toList(), expectedOrder,
        reason: '组内子任务顺序必须是计划建议/显示顺序，不是 taskIds 存储顺序');
    expect(childTasks.every((r) => r.depth == 1), isTrue);
    expect(
      expandedRows
          .firstWhere((r) => r.isTask && r.task!.id == 'done-f')
          .task!
          .isDone,
      isTrue,
    );
    // 组内不再插入额外的分节说明行（顺序与任务清单一致）。
    final groupStart = expandedRows.indexWhere((r) => r.group?.id == 'grp-1');
    final nextGroup = expandedRows.indexWhere((r) => r.isGroup && r.group?.id == 'grp-2');
    expect(
      expandedRows
          .sublist(groupStart + 1, nextGroup)
          .where((r) => r.isCaption),
      isEmpty,
    );

    // 悬空引用忽略；重复成员只归第一个组（不画两次）。
    final withDangling = buildGanttRows(
      snapshot: snapshot,
      groups: <GanttGroupView>[
        const GanttGroupView(
            id: 'grp-x', name: 'X', taskIds: <String>['g1-a', 'not-exist']),
        const GanttGroupView(
            id: 'grp-y', name: 'Y', taskIds: <String>['g1-a', 'g2-c']),
      ],
      isExpanded: (_) => true,
    );
    final g1aRows =
        withDangling.where((r) => r.isTask && r.task!.id == 'g1-a');
    expect(g1aRows, hasLength(1));
    expect(withDangling.any((r) => r.task?.id == 'not-exist'), isFalse);
  });

  testWidgets('日历视图：初始组摘要/空组/未分组入口；展开子行且两侧行高一致', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: gv.calendar,
      calendarActions: actions(record),
      versionOverride: gv,
      snapshotOverride: groupedSnapshot(),
    );

    // 初始收起：只看到组摘要与未分组入口。
    expect(find.byKey(const Key('calendar-group-toggle-grp-1')), findsOneWidget);
    expect(find.byKey(const Key('calendar-group-toggle-grp-2')), findsOneWidget);
    expect(find.byKey(const Key('calendar-group-toggle-grp-empty')),
        findsOneWidget);
    expect(find.byKey(const Key('calendar-group-toggle-grp-unsched')),
        findsOneWidget);
    expect(find.byKey(const Key('calendar-group-toggle-__ungrouped__')),
        findsOneWidget);
    expect(find.text('整理实验要求'), findsNothing);
    expect(find.text('实现 ListInit'), findsNothing);
    expect(find.textContaining('完成 1/3'), findsWidgets);
    expect(find.text('暂无任务'), findsWidgets);
    // 全部未排的组显示“未排期”；含未知工时的组明确提示，不伪造总量。
    expect(find.textContaining('未排期'), findsWidgets);
    expect(find.textContaining('工时待确认'), findsWidgets);
    // 未分组默认展开：旧任务可见可编辑。
    expect(find.text('临时任务'), findsOneWidget);

    // 组条：grp-1/grp-2 有排程；空组与全未排组没有组条。
    expect(find.byKey(const Key('calendar-group-bar-grp-1')), findsOneWidget);
    expect(find.byKey(const Key('calendar-group-bar-grp-2')), findsOneWidget);
    expect(find.byKey(const Key('calendar-group-bar-grp-empty')), findsNothing);
    expect(find.byKey(const Key('calendar-group-bar-grp-unsched')), findsNothing);

    // 展开：子行出现，左右两侧行高一致（同一可见行顺序）。
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    expect(find.text('整理实验要求'), findsOneWidget);
    expect(find.text('实现 ListInit'), findsOneWidget);
    final labelHeight = tester
        .getSize(find.byKey(const Key('calendar-group-toggle-grp-1')))
        .height;
    final canvasHeight = tester
        .getSize(find.byKey(const Key('calendar-group-row-grp-1')))
        .height;
    expect(labelHeight, closeTo(canvasHeight, 0.5));
    // 展开后仍是同一批段，没有重复占用。
    expect(
      find.byKey(const Key('calendar-segment-s-g1a-1')),
      findsOneWidget,
    );

    // 再次收起：子行消失，摘要仍在。
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    expect(find.text('整理实验要求'), findsNothing);
    expect(find.byKey(const Key('calendar-group-bar-grp-1')), findsOneWidget);
  });

  testWidgets('组条覆盖最早至最晚片段（跨日多段），并显示完成数/总数', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    await pumpCalendar(
      tester,
      schedule: gv.calendar,
      calendarActions: actions(Recorded()),
      versionOverride: gv,
      snapshotOverride: groupedSnapshot(),
    );
    final bar = find.byKey(const Key('calendar-group-bar-grp-1'));
    expect(bar, findsOneWidget);
    final barRect = tester.getRect(bar);
    // 展开后直接比较段的实际几何：组条左缘=最早段左缘，右缘=最晚段右缘。
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    final firstSegment = tester
        .getRect(find.byKey(const Key('calendar-segment-s-g1a-1')));
    final lastSegment = tester
        .getRect(find.byKey(const Key('calendar-segment-s-g1a-2')));
    expect(barRect.left, closeTo(firstSegment.left, 2.0));
    expect(barRect.right, closeTo(lastSegment.right, 2.0));
    // 跨日多段：宽度明显大于一天。
    expect(barRect.width, greaterThan(24 * 40));
    expect(find.textContaining('1/3'), findsWidgets);
  });

  testWidgets('折叠前后业务输入与冲突输出不变；隐藏冲突任务仍可定位', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    final interaction = TaskInteraction();
    addTearDown(interaction.dispose);
    await pumpCalendar(
      tester,
      schedule: gv.calendar,
      calendarActions: actions(Recorded()),
      versionOverride: gv,
      snapshotOverride: groupedSnapshot(),
      interaction: interaction,
    );
    // 初始全部收起。
    final collapsedCount = conflictRowCount(tester);
    expect(collapsedCount, greaterThan(0), reason: '样例必须含一处重叠冲突');
    final collapsedHeader = find.textContaining('冲突 $collapsedCount 处');
    expect(collapsedHeader, findsOneWidget);

    // 展开两个真实组 + 未分组：冲突数/条目不得变化（业务输入来自完整任务集合）。
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-2')));
    await tester.pumpAndSettle();
    expect(conflictRowCount(tester), collapsedCount);
    expect(find.textContaining('冲突 $collapsedCount 处'), findsOneWidget);

    // 隐藏冲突任务所在组：冲突输出仍不变。
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-2')));
    await tester.pumpAndSettle();
    expect(find.text('编写实验报告'), findsNothing);
    expect(conflictRowCount(tester), collapsedCount);

    // 定位被收起的子任务：先展开所属组再定位，保留任务选择，不误跳其他任务。
    interaction.selectAndReveal('g2-c', view: 'calendar');
    await tester.pumpAndSettle();
    expect(find.text('编写实验报告'), findsOneWidget);
    expect(interaction.selectedTaskId, 'g2-c');
    expect(interaction.detailTaskId, 'g2-c');
  });

  testWidgets('组条不接收叶子的拖动/开始/结束/完成', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    final record = Recorded();
    await pumpCalendar(
      tester,
      schedule: gv.calendar,
      calendarActions: actions(record),
      versionOverride: gv,
      snapshotOverride: groupedSnapshot(),
    );
    final bar = find.byKey(const Key('calendar-group-bar-grp-1'));
    await dragInSteps(tester, tester.getCenter(bar), const Offset(80, 0));
    expect(record.commits, isEmpty, reason: '组条不是可编辑片段，拖动不得提交排程');
    expect(find.byKey(const Key('calendar-segment-s-g1a-1')), findsNothing,
        reason: '组收起时子片段不可单独拖动');
    // 点击组条只展开/收起，不选中叶子任务。
    await tester.tap(bar);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('calendar-segment-s-g1a-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('相对工时视图：同样的组摘要行与汇总条，展开/定位行为一致', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    final interaction = TaskInteraction();
    addTearDown(interaction.dispose);
    final snapshot = groupedSnapshot();
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 700,
          child: GanttChartView(
            snapshot: snapshot,
            interaction: interaction,
            groups: ganttGroupsFromVersion(gv),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 同一份行顺序：初始收起组摘要 + 未分组展开。
    expect(find.byKey(const Key('gantt-group-toggle-grp-1')), findsOneWidget);
    expect(find.byKey(const Key('gantt-group-toggle-grp-empty')),
        findsOneWidget);
    expect(find.byKey(const Key('gantt-group-toggle-grp-unsched')),
        findsOneWidget);
    expect(find.byKey(const Key('gantt-group-toggle-__ungrouped__')),
        findsOneWidget);
    expect(find.text('整理实验要求'), findsNothing);
    expect(find.text('临时任务'), findsOneWidget);
    expect(find.text('暂无任务'), findsWidgets);
    expect(find.textContaining('未排期'), findsWidgets);
    // grp-1 相对汇总条：g1-a(0–0.5h) + g1-b(0.5–2.5h) = 0–2.5h。
    final bar = find.byKey(const ValueKey('gantt-group-bar-grp-1'));
    expect(bar, findsOneWidget);
    expect(find.textContaining('1/3'), findsWidgets);

    // 展开后子任务出现，左右行仍然同序。
    await tester.tap(find.byKey(const Key('gantt-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    expect(find.text('整理实验要求'), findsOneWidget);
    expect(find.text('实现 ListInit'), findsOneWidget);

    // 定位折叠中的子任务：先展开组再定位。
    await tester.tap(find.byKey(const Key('gantt-group-toggle-grp-1')));
    await tester.pumpAndSettle();
    expect(find.text('整理实验要求'), findsNothing);
    interaction.selectAndReveal('g1-b', view: 'gantt');
    await tester.pumpAndSettle();
    expect(find.text('实现 ListInit'), findsOneWidget);
    expect(interaction.selectedTaskId, 'g1-b');
    // 相对工时坐标：组条宽度 = 2.5h * 每小时像素，非负且有进度填充。
    final barRect = tester.getRect(bar);
    expect(barRect.width, greaterThan(24));
  });

  testWidgets('长组名换行 + 缩放后左右行仍对齐，不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gv = groupedVersion();
    final longNamed = PlanVersion(
      id: gv.id,
      conversationId: gv.conversationId,
      createdAt: gv.createdAt,
      summary: gv.summary,
      tasks: gv.tasks,
      groups: <TaskGroup>[
        const TaskGroup(
          id: 'grp-long',
          name: '这是一个非常长的大任务名称，需要在两行内换行显示而不撑破左右行',
          order: 0,
          taskIds: <String>['g1-a', 'g1-b'],
        ),
      ],
      calendar: gv.calendar,
    );
    await pumpCalendar(
      tester,
      schedule: longNamed.calendar,
      calendarActions: actions(Recorded()),
      versionOverride: longNamed,
      snapshotOverride: FakeScheduleEngine.buildSnapshotFor(longNamed.plan),
    );
    expect(find.byKey(const Key('calendar-group-toggle-grp-long')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('calendar-group-toggle-grp-long')));
    await tester.pumpAndSettle();
    final labelHeight = tester
        .getSize(find.byKey(const Key('calendar-group-toggle-grp-long')))
        .height;
    final rowHeight = tester
        .getSize(find.byKey(const Key('calendar-group-row-grp-long')))
        .height;
    expect(labelHeight, closeTo(rowHeight, 0.5),
        reason: '长组名换行后左右行高必须一致');
    // 缩放后仍一致。
    await tester.tap(find.byKey(const Key('calendar-zoom-in')));
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(find.byKey(const Key('calendar-group-toggle-grp-long')))
          .height,
      closeTo(
        tester
            .getSize(find.byKey(const Key('calendar-group-row-grp-long')))
            .height,
        0.5,
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
