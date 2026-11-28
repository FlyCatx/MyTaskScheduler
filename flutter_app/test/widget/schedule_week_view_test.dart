// 日程周视图（任务 11）布局/交互专项测试。
//
// 覆盖：七列按当地日期、全天独立行、定时事件真实起止位置、重叠事件各自可选、
// 跨日按真实边界裁剪、点击空档预填、任务层只读叠加（关闭只隐藏）、空态文案、
// 左侧月历导航与点日期定位。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/schedule_event.dart';
import 'package:taskscheduler_flutter/src/state/ics/ics_timezones.dart';
import 'package:taskscheduler_flutter/src/state/schedule/schedule_expander.dart';
import 'package:taskscheduler_flutter/src/ui/schedule/schedule_week_view.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

DateTime _utc(String date, int minute) {
  final key = dateKeyToUtc(date)!;
  final wall = DateTime.utc(
    key.year,
    key.month,
    key.day + minute ~/ 1440,
    (minute % 1440) ~/ 60,
    minute % 60,
  );
  final resolved = IcsTimeZoneResolver().resolveWall('Asia/Shanghai', wall);
  return resolved.utc!;
}

ScheduleOccurrence _timed({
  required String key,
  required String date,
  required int start,
  required int end,
  String title = '日程',
  String? category,
  bool blocks = true,
}) {
  return ScheduleOccurrence(
    eventId: key.split('@').first,
    occurrenceKey: key,
    originalDate: date,
    title: title,
    category: category,
    timezoneId: 'Asia/Shanghai',
    allDay: false,
    blocksScheduling: blocks,
    reminder: ScheduleReminderKind.none,
    startUtc: _utc(date, start),
    endUtc: _utc(date, end),
  );
}

ScheduleOccurrence _allDay({
  required String key,
  required String startDate,
  required String endDateExclusive,
  String title = '全天日程',
}) {
  return ScheduleOccurrence(
    eventId: key.split('@').first,
    occurrenceKey: key,
    originalDate: startDate,
    title: title,
    timezoneId: 'Asia/Shanghai',
    allDay: true,
    blocksScheduling: false,
    reminder: ScheduleReminderKind.none,
    startDate: startDate,
    endDateExclusive: endDateExclusive,
  );
}

void main() {
  setUpAll(IcsTimeZoneResolver.ensureDatabase);
  setUp(() => TsColors.apply(Brightness.light));
  tearDown(() => TsColors.apply(Brightness.light));

  Widget host({
    required List<ScheduleOccurrence> occurrences,
    DateTime? month,
    DateTime? weekStart,
    bool showTaskLayer = false,
    List<ScheduleTaskTime> taskTimes = const <ScheduleTaskTime>[],
    bool showEmpty = false,
    String emptyMessage = '本周暂无日程',
    ValueChanged<DateTime>? onSelectDate,
    void Function(DateTime, int)? onSelectSlot,
    ValueChanged<ScheduleOccurrence>? onSelectOccurrence,
    ValueChanged<bool>? onToggleTaskLayer,
    List<ScheduleOccurrence>? monthOccurrences,
  }) {
    final start = weekStart ?? DateTime(2026, 11, 9);
    return MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 1060,
          height: 720,
          child: ScheduleWeekView(
            weekStart: start,
            timezoneId: 'Asia/Shanghai',
            occurrences: occurrences,
            monthAnchor: month ?? DateTime(2026, 11),
            monthOccurrences: monthOccurrences ?? occurrences,
            selectedDate: DateTime(2026, 11, 9),
            today: DateTime(2026, 11, 9),
            taskTimes: taskTimes,
            showTaskLayer: showTaskLayer,
            onToggleTaskLayer: onToggleTaskLayer ?? (_) {},
            onSelectDate: onSelectDate ?? (_) {},
            onMonthChanged: (_) {},
            onSelectSlot: onSelectSlot ?? (_, __) {},
            onSelectOccurrence: onSelectOccurrence ?? (_) {},
            emptyMessage: emptyMessage,
            showEmptyMessage: showEmpty,
          ),
        ),
      ),
    );
  }

  testWidgets('定时事件画在正确日列；重叠事件各自可选且并排', (tester) async {
    await tester.pumpWidget(host(occurrences: <ScheduleOccurrence>[
      _timed(
        key: scheduleOccurrenceKey('ev-a', '2026-11-09'),
        date: '2026-11-09',
        start: 14 * 60,
        end: 15 * 60,
        title: '需求评审',
      ),
      _timed(
        key: scheduleOccurrenceKey('ev-b', '2026-11-09'),
        date: '2026-11-09',
        start: 14 * 60 + 30,
        end: 15 * 60 + 30,
        title: '设计讨论',
      ),
    ]));
    await tester.pump();

    final first =
        find.byKey(const Key('schedule-event-ev-a@2026-11-09'));
    final second =
        find.byKey(const Key('schedule-event-ev-b@2026-11-09'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    // 两个重叠事件并排：左边缘不同，且都在周一列（第一列）附近。
    final firstRect = tester.getRect(first);
    final secondRect = tester.getRect(second);
    expect(firstRect.left, isNot(equals(secondRect.left)));
    expect(firstRect.top, isNot(equals(secondRect.top)));
    // 点击各自的事件块应回传对应实例。
    ScheduleOccurrence? tapped;
    await tester.pumpWidget(host(
      occurrences: <ScheduleOccurrence>[
        _timed(
          key: scheduleOccurrenceKey('ev-a', '2026-11-09'),
          date: '2026-11-09',
          start: 14 * 60,
          end: 15 * 60,
          title: '需求评审',
        ),
        _timed(
          key: scheduleOccurrenceKey('ev-b', '2026-11-09'),
          date: '2026-11-09',
          start: 14 * 60 + 30,
          end: 15 * 60 + 30,
          title: '设计讨论',
        ),
      ],
      onSelectOccurrence: (occurrence) => tapped = occurrence,
    ));
    await tester.tap(find.byKey(const Key('schedule-event-ev-b@2026-11-09')));
    await tester.pump();
    expect(tapped?.occurrenceKey, 'ev-b@2026-11-09');
  });

  testWidgets('跨日定时事件在两天列各画一段并带续标记', (tester) async {
    await tester.pumpWidget(host(occurrences: <ScheduleOccurrence>[
      _timed(
        key: scheduleOccurrenceKey('ev-night', '2026-11-09'),
        date: '2026-11-09',
        start: 23 * 60,
        end: 24 * 60 + 60,
        title: '跨夜值班',
      ),
    ]));
    await tester.pump();
    expect(
      find.byKey(const Key('schedule-event-ev-night@2026-11-09')),
      findsNWidgets(2),
    );
  });

  testWidgets('全天日程进入独立全天行，多天按真实日期跨度铺开', (tester) async {
    await tester.pumpWidget(host(occurrences: <ScheduleOccurrence>[
      _allDay(
        key: scheduleOccurrenceKey('ev-holiday', '2026-11-10'),
        startDate: '2026-11-10',
        endDateExclusive: '2026-11-13',
        title: '出差',
      ),
    ]));
    await tester.pump();
    final bar = find.byKey(const Key('schedule-allday-ev-holiday@2026-11-10'));
    expect(bar, findsOneWidget);
    final rect = tester.getRect(bar);
    // 横跨周二到周四三列，宽度应明显大于一列。
    expect(rect.width, greaterThan(150));
    // 全天日程不进入定时时间轴。
    expect(
      find.byKey(const Key('schedule-event-ev-holiday@2026-11-10')),
      findsNothing,
    );
  });

  testWidgets('任务层只读：关闭只隐藏，打开出现，且不生成日程块', (tester) async {
    final occurrences = <ScheduleOccurrence>[
      _timed(
        key: scheduleOccurrenceKey('ev-a', '2026-11-09'),
        date: '2026-11-09',
        start: 10 * 60,
        end: 11 * 60,
      ),
    ];
    final taskTimes = <ScheduleTaskTime>[
      ScheduleTaskTime(
        taskId: 'task-1',
        title: '写方案',
        startUtc: _utc('2026-11-09', 9 * 60),
        endUtc: _utc('2026-11-09', 12 * 60),
      ),
    ];
    bool? toggled;
    await tester.pumpWidget(host(
      occurrences: occurrences,
      taskTimes: taskTimes,
      showTaskLayer: false,
      onToggleTaskLayer: (value) => toggled = value,
    ));
    await tester.pump();
    expect(
      find.byKey(const Key('schedule-task-layer-task-1-0')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('schedule-task-layer-toggle')));
    await tester.pump();
    expect(toggled, isTrue);

    await tester.pumpWidget(host(
      occurrences: occurrences,
      taskTimes: taskTimes,
      showTaskLayer: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-task-layer-task-1-0')), findsOneWidget);
    // 只读叠加不会多出日程事件块。
    expect(find.byKey(const Key('schedule-event-ev-a@2026-11-09')), findsOneWidget);
  });

  testWidgets('空态在时间轴顶部用纯文字提示，点击空档仍可预填', (tester) async {
    DateTime? slotDate;
    int? slotMinute;
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
      emptyMessage: '没有符合条件的日程',
      onSelectSlot: (date, minute) {
        slotDate = date;
        slotMinute = minute;
      },
    ));
    await tester.pump();
    final empty = find.byKey(const Key('schedule-week-empty'));
    expect(empty, findsOneWidget);
    expect(find.text('没有符合条件的日程'), findsOneWidget);

    final column = find.byKey(const Key('schedule-day-column-0'));
    final columnRect = tester.getRect(column);
    final emptyRect = tester.getRect(empty);
    // 0.5.1 任务 09：空态放在时间轴顶部、纯文字（不加卡片填充/描边），
    // 避免看起来像 13:00 的一条事件。
    expect(emptyRect.top - columnRect.top, lessThan(80));
    expect(tester.widget<Text>(empty).style?.color, TsColors.textFaint);
    expect(
      find.ancestor(of: empty, matching: find.byType(Container)).evaluate().where(
          (e) => (e.widget as Container).decoration != null),
      isEmpty,
      reason: '空态不再套事件样式的卡片',
    );

    // IgnorePointer：点在这段说明文字上仍穿透到空档，预填时间可用。
    await tester.tapAt(emptyRect.center);
    await tester.pump();
    expect(slotDate, isNotNull);
    expect(slotMinute, isNotNull);
    final firstMinute = slotMinute!;
    expect(firstMinute % 30, 0, reason: '空档按 30 分钟吸附');

    // 同一空态下再点另一列的稍晚时段：预填日期与分钟都随之变化（不是固定 13:00）。
    final secondColumn =
        tester.getRect(find.byKey(const Key('schedule-day-column-2')));
    await tester.tapAt(
        Offset(secondColumn.center.dx, secondColumn.top + 200));
    await tester.pump();
    expect(slotDate?.day, 11, reason: '第 3 列 = 11 月 11 日');
    expect(slotMinute, isNot(firstMinute));
    expect(slotMinute! % 30, 0);
  });

  testWidgets('首末整点标签完整落在时间轴内（不被裁切）', (tester) async {
    await tester.pumpWidget(host(occurrences: const <ScheduleOccurrence>[]));
    await tester.pump();
    final column =
        tester.getRect(find.byKey(const Key('schedule-day-column-0')));
    final first = tester.getRect(find.byKey(const Key('schedule-hour-label-8')));
    final last =
        tester.getRect(find.byKey(const Key('schedule-hour-label-18')));
    expect(first.top, greaterThanOrEqualTo(column.top - 1),
        reason: '首个整点标签贴顶但不越界');
    expect(last.bottom, lessThanOrEqualTo(column.bottom + 1),
        reason: '末个整点标签上移一行，底部不被裁切');
  });

  testWidgets('点击空档回传日期与分钟；点日期标题区域回到对应周', (tester) async {
    DateTime? slotDate;
    int? slotMinute;
    DateTime? selectedDate;
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      onSelectSlot: (date, minute) {
        slotDate = date;
        slotMinute = minute;
      },
      onSelectDate: (date) => selectedDate = date,
    ));
    await tester.pump();
    // 第 4 列（周四）= 11 月 12 日。
    final column = find.byKey(const Key('schedule-day-column-3'));
    final rect = tester.getRect(column);
    await tester.tapAt(Offset(rect.center.dx, rect.top + 120));
    await tester.pump();
    expect(slotDate?.month, 11);
    expect(slotDate?.day, 12);
    expect(slotMinute, isNotNull);
    expect(slotMinute! % 30, 0, reason: '空档时间按 30 分钟吸附');

    // 左侧月历翻到 12 月后点 12 月 2 日：回传该日期（调用方据此切周）。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      month: DateTime(2026, 12),
      onSelectDate: (date) => selectedDate = date,
    ));
    await tester.pump();
    await tester.tap(find.byKey(const Key('schedule-mini-day-2026-12-02')));
    await tester.pump();
    expect(selectedDate?.month, 12);
    expect(selectedDate?.day, 2);
  });

  testWidgets('紧凑月历显示月份、可翻月并给有日程的日期画点', (tester) async {
    final monthChanged = <DateTime>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 1060,
            height: 720,
            child: Builder(builder: (context) {
              return ScheduleWeekView(
                weekStart: DateTime(2026, 11, 9),
                timezoneId: 'Asia/Shanghai',
                occurrences: const <ScheduleOccurrence>[],
                monthAnchor: DateTime(2026, 11),
                monthOccurrences: <ScheduleOccurrence>[
                  _timed(
                    key: scheduleOccurrenceKey('ev-dot', '2026-11-18'),
                    date: '2026-11-18',
                    start: 9 * 60,
                    end: 10 * 60,
                  ),
                ],
                selectedDate: DateTime(2026, 11, 9),
                today: DateTime(2026, 11, 9),
                taskTimes: const <ScheduleTaskTime>[],
                showTaskLayer: false,
                onToggleTaskLayer: (_) {},
                onSelectDate: (_) {},
                onMonthChanged: monthChanged.add,
                onSelectSlot: (_, __) {},
                onSelectOccurrence: (_) {},
                emptyMessage: '本周暂无日程',
              );
            }),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('schedule-month-label')), findsOneWidget);
    expect(find.text('2026年11月'), findsOneWidget);
    await tester.tap(find.byKey(const Key('schedule-month-next')));
    await tester.pump();
    expect(monthChanged.single.month, 12);
  });

  // ---------------------------------------------------------- 空状态（任务10）

  ScheduleTaskTime taskBlock({int dayOffset = 0, int start = 9 * 60, int end = 10 * 60}) {
    final base = DateTime(2026, 11, 9 + dayOffset);
    final date = '${base.year}-'
        '${base.month.toString().padLeft(2, '0')}-'
        '${base.day.toString().padLeft(2, '0')}';
    return ScheduleTaskTime(
      taskId: 'task-v-$dayOffset-$start',
      title: '任务时段',
      startUtc: _utc(date, start),
      endUtc: _utc(date, end),
    );
  }

  testWidgets('四种可见组合：仅任务/仅日程(含全天跨日)/两者有/两者空', (tester) async {
    // 1) 仅任务时段：任务层开 → 不显示空提示，任务块可见。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      taskTimes: <ScheduleTaskTime>[taskBlock()],
      showTaskLayer: true,
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);
    expect(find.text('任务时段'), findsWidgets);

    // 2) 仅任务时段但任务层关 → 显示空提示（任务块不可见）。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      taskTimes: <ScheduleTaskTime>[taskBlock()],
      showTaskLayer: false,
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsOneWidget);

    // 3) 仅日程：定时、跨日、全天都算“可见日程”。
    for (final occurrences in <List<ScheduleOccurrence>>[
      <ScheduleOccurrence>[
        _timed(
          key: scheduleOccurrenceKey('ev-only-timed', '2026-11-10'),
          date: '2026-11-10',
          start: 10 * 60,
          end: 11 * 60,
        ),
      ],
      <ScheduleOccurrence>[
        _timed(
          key: scheduleOccurrenceKey('ev-only-cross', '2026-11-10'),
          date: '2026-11-10',
          start: 23 * 60,
          end: 24 * 60 + 60,
        ),
      ],
      <ScheduleOccurrence>[
        _allDay(
          key: scheduleOccurrenceKey('ev-only-allday', '2026-11-10'),
          startDate: '2026-11-10',
          endDateExclusive: '2026-11-11',
        ),
      ],
    ]) {
      await tester.pumpWidget(host(
        occurrences: occurrences,
        showEmpty: true,
      ));
      await tester.pump();
      expect(find.byKey(const Key('schedule-week-empty')), findsNothing,
          reason: '任一可见日程（含跨日/全天）存在时必须移除空提示');
    }

    // 4) 两者都有 → 不显示空提示。
    await tester.pumpWidget(host(
      occurrences: <ScheduleOccurrence>[
        _allDay(
          key: scheduleOccurrenceKey('ev-both', '2026-11-10'),
          startDate: '2026-11-10',
          endDateExclusive: '2026-11-11',
        ),
      ],
      taskTimes: <ScheduleTaskTime>[taskBlock()],
      showTaskLayer: true,
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);

    // 5) 两者皆空 → 显示空提示；调用方 showEmpty=false 时不显示。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsOneWidget);
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: false,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);
  });

  testWidgets('只有任务时段的周：连续开关“显示任务时段”立即增减空提示', (tester) async {
    var showLayer = true;
    late StateSetter rebuild;
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) {
        rebuild = setState;
        return host(
          occurrences: const <ScheduleOccurrence>[],
          taskTimes: <ScheduleTaskTime>[taskBlock()],
          showTaskLayer: showLayer,
          showEmpty: true,
          onToggleTaskLayer: (value) => setState(() => showLayer = value),
        );
      },
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);

    // 关：空提示出现（任务块隐藏后当前可见数据为空）。
    rebuild(() => showLayer = false);
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsOneWidget);

    // 再开：提示立即消失，任务块回来。
    rebuild(() => showLayer = true);
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);
    expect(find.text('任务时段'), findsWidgets);
  });

  testWidgets('切换周/改筛选（换可见数据）/增删日程立即重算，文案随范围变化', (tester) async {
    // 空周：提示“本周暂无日程”。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
      emptyMessage: '本周暂无日程',
    ));
    await tester.pump();
    expect(find.text('本周暂无日程'), findsOneWidget);

    // 新增日程（当前周）：提示立即消失。
    await tester.pumpWidget(host(
      occurrences: <ScheduleOccurrence>[
        _timed(
          key: scheduleOccurrenceKey('ev-added', '2026-11-10'),
          date: '2026-11-10',
          start: 10 * 60,
          end: 11 * 60,
        ),
      ],
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);

    // 删除后回到空周：提示回来。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsOneWidget);

    // 切到另一周且筛选到 0 条：文案切换为“没有符合条件的日程”。
    await tester.pumpWidget(host(
      weekStart: DateTime(2026, 11, 16),
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
      emptyMessage: '没有符合条件的日程',
    ));
    await tester.pump();
    expect(find.text('没有符合条件的日程'), findsOneWidget);
    expect(find.text('本周暂无日程'), findsNothing);

    // 切回有可见日程的周：提示消失。
    await tester.pumpWidget(host(
      weekStart: DateTime(2026, 11, 16),
      occurrences: <ScheduleOccurrence>[
        _allDay(
          key: scheduleOccurrenceKey('ev-next-week', '2026-11-18'),
          startDate: '2026-11-18',
          endDateExclusive: '2026-11-19',
        ),
      ],
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);
  });

  testWidgets('空提示不遮挡时间刻度/空档点击/任务标题，且只在真空时出现', (tester) async {
    DateTime? slotDate;
    int? slotMinute;
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      showEmpty: true,
      onSelectSlot: (date, minute) {
        slotDate = date;
        slotMinute = minute;
      },
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsOneWidget);
    // 时间刻度仍完整可见；提示位于时间轴区域，不盖住左侧刻度栏。
    expect(find.text('08:00'), findsWidgets);
    final emptyRect = tester.getRect(find.byKey(const Key('schedule-week-empty')));
    final gridRect = tester.getRect(find.byKey(const Key('schedule-day-column-0')));
    expect(emptyRect.left, greaterThanOrEqualTo(gridRect.left));
    // 提示不拦截点击：点空档仍能预填。
    final column = find.byKey(const Key('schedule-day-column-2'));
    final rect = tester.getRect(column);
    await tester.tapAt(Offset(rect.center.dx, rect.top + 100));
    await tester.pump();
    expect(slotDate, isNotNull);
    expect(slotMinute, isNotNull);

    // 有可见任务时段时提示必须消失，任务标题不被叠字。
    await tester.pumpWidget(host(
      occurrences: const <ScheduleOccurrence>[],
      taskTimes: <ScheduleTaskTime>[taskBlock()],
      showTaskLayer: true,
      showEmpty: true,
    ));
    await tester.pump();
    expect(find.byKey(const Key('schedule-week-empty')), findsNothing);
    expect(find.text('任务时段'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
