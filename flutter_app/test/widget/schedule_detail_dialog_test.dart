// 日程详情弹窗（任务 11.4）专项：时间/地点/分类/会话/任务/提醒的按需展示，
// 关联任务按稳定 ID 解析；任务删除/会话失效不画误跳；编辑回调与关闭行为。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/schedule_event.dart';
import 'package:taskscheduler_flutter/src/state/ics/ics_timezones.dart';
import 'package:taskscheduler_flutter/src/state/schedule/schedule_expander.dart';
import 'package:taskscheduler_flutter/src/ui/schedule/schedule_detail_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/schedule/schedule_editor_dialog.dart'
    show ScheduleConversationOption, ScheduleTaskOption;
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
  return IcsTimeZoneResolver().resolveWall('Asia/Shanghai', wall).utc!;
}

ScheduleEvent _event({
  String title = '需求评审',
  String? location = '会议室 A',
  ScheduleCategory? category = ScheduleCategory.work,
  String? linkedConversationId,
  String? linkedTaskId,
  ScheduleReminderKind reminder = ScheduleReminderKind.minutes5,
}) =>
    ScheduleEvent(
      id: 'ev-1',
      revision: 1,
      title: title,
      timezoneId: 'Asia/Shanghai',
      startDate: '2026-11-09',
      startMinute: 10 * 60,
      endMinute: 11 * 60,
      location: location,
      category: category,
      linkedConversationId: linkedConversationId,
      linkedTaskId: linkedTaskId,
      reminder: reminder,
      createdAtUtc: DateTime.utc(2026, 11, 1),
      updatedAtUtc: DateTime.utc(2026, 11, 1),
    );

ScheduleOccurrence _occurrence(ScheduleEvent event) => ScheduleOccurrence(
      eventId: event.id,
      occurrenceKey: scheduleOccurrenceKey(event.id, '2026-11-09'),
      originalDate: '2026-11-09',
      title: event.title,
      category: event.category?.wireName,
      timezoneId: event.timezoneId,
      allDay: false,
      blocksScheduling: true,
      reminder: event.reminder,
      linkedConversationId: event.linkedConversationId,
      startUtc: _utc('2026-11-09', 10 * 60),
      endUtc: _utc('2026-11-09', 11 * 60),
    );

void main() {
  setUpAll(IcsTimeZoneResolver.ensureDatabase);
  setUp(() => TsColors.apply(Brightness.light));
  tearDown(() => TsColors.apply(Brightness.light));

  Future<void> open(
    WidgetTester tester, {
    required ScheduleEvent event,
    required Future<ScheduleTaskOption?> Function()? resolveLinkedTask,
    VoidCallback? onEdit,
    Future<void> Function()? onDelete,
    Future<void> Function(String)? onOpenConversation,
    Future<void> Function(ScheduleTaskOption)? onOpenTask,
    double textScale = 1.0,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const Key('open-detail'),
              onPressed: () => showScheduleDetailDialog(
                context,
                occurrence: _occurrence(event),
                event: event,
                displayTimezoneId: 'Asia/Shanghai',
                conversations: const <ScheduleConversationOption>[
                  ScheduleConversationOption(id: 'conv-1', title: 'App 2.0 上线'),
                ],
                resolveLinkedTask: resolveLinkedTask,
                onEdit: onEdit ?? () {},
                onDelete: onDelete,
                onOpenConversation: onOpenConversation,
                onOpenTask: onOpenTask,
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const Key('open-detail')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('展示存在的时间/地点/分类/会话/提醒字段', (tester) async {
    final event = _event(linkedConversationId: 'conv-1');
    await open(tester, event: event, resolveLinkedTask: null);
    expect(find.byKey(const Key('schedule-detail-dialog')), findsOneWidget);
    expect(find.text('需求评审'), findsOneWidget);
    expect(find.text('11月9日 周一 10:00-11:00'), findsOneWidget);
    expect(find.text('会议室 A'), findsOneWidget);
    expect(find.text('工作'), findsOneWidget);
    expect(find.text('App 2.0 上线'), findsOneWidget);
    expect(find.text('提前 5 分钟'), findsOneWidget);
    // 无关联任务：不画空跳转入口。
    expect(find.byKey(const Key('schedule-detail-open-task')), findsNothing);
  });

  testWidgets('关联任务按稳定 ID 解析：改名后仍显示新名并可打开', (tester) async {
    final event = _event(
      linkedConversationId: 'conv-1',
      linkedTaskId: 'task-1',
    );
    ScheduleTaskOption? opened;
    await open(
      tester,
      event: event,
      resolveLinkedTask: () async =>
          const ScheduleTaskOption(id: 'task-1', title: '整理需求清单与验收标准'),
      onOpenTask: (task) async => opened = task,
    );
    await tester.pumpAndSettle();
    expect(find.text('整理需求清单与验收标准'), findsOneWidget);
    await tester.tap(find.byKey(const Key('schedule-detail-open-task')));
    await tester.pumpAndSettle();
    expect(opened?.id, 'task-1');
  });

  testWidgets('任务被删除：明确说明且没有跳转入口，不按同名误跳', (tester) async {
    final event = _event(
      linkedConversationId: 'conv-1',
      linkedTaskId: 'task-gone',
    );
    await open(
      tester,
      event: event,
      resolveLinkedTask: () async => null,
      onOpenTask: (_) async {},
    );
    await tester.pumpAndSettle();
    expect(find.text('关联任务已不存在'), findsOneWidget);
    expect(find.byKey(const Key('schedule-detail-open-task')), findsNothing);
  });

  testWidgets('编辑日程回调在关闭详情后触发', (tester) async {
    var edited = false;
    final event = _event();
    await open(tester, event: event, resolveLinkedTask: null, onEdit: () {
      edited = true;
    });
    await tester.tap(find.byKey(const Key('schedule-detail-edit')));
    await tester.pumpAndSettle();
    expect(edited, isTrue);
    expect(find.byKey(const Key('schedule-detail-dialog')), findsNothing);
  });

  testWidgets('删除与编辑日程同组右下：同规格、删除紧邻左侧、焦点顺序一致', (tester) async {
    final event = _event();
    var deleted = 0;
    var edited = 0;
    await open(
      tester,
      event: event,
      resolveLinkedTask: null,
      onDelete: () async => deleted++,
      onEdit: () => edited++,
    );

    final deleteFinder = find.byKey(const Key('schedule-detail-delete'));
    final editFinder = find.byKey(const Key('schedule-detail-edit'));
    expect(deleteFinder, findsOneWidget);
    expect(editFinder, findsOneWidget);

    final deleteButton = tester.widget<OutlinedButton>(deleteFinder);
    final editButton = tester.widget<OutlinedButton>(editFinder);
    // 同一按钮组件与视觉规格：描边、圆角、字号、内边距、最小高度一致。
    expect(deleteButton.style!.side!.resolve(<WidgetState>{}),
        editButton.style!.side!.resolve(<WidgetState>{}));
    expect(deleteButton.style!.padding!.resolve(<WidgetState>{}),
        editButton.style!.padding!.resolve(<WidgetState>{}));
    expect(deleteButton.style!.minimumSize!.resolve(<WidgetState>{}),
        editButton.style!.minimumSize!.resolve(<WidgetState>{}));
    expect(deleteButton.style!.textStyle!.resolve(<WidgetState>{})!.fontSize,
        editButton.style!.textStyle!.resolve(<WidgetState>{})!.fontSize);

    final deleteRect = tester.getRect(deleteFinder);
    final editRect = tester.getRect(editFinder);
    // 右下角同组：删除紧邻编辑左侧，间距为底栏常规间距；实际高度一致。
    expect(deleteRect.right, lessThan(editRect.left));
    expect(editRect.left - deleteRect.right, closeTo(8, 0.5));
    expect(deleteRect.height, closeTo(editRect.height, 0.5));
    expect(deleteRect.center.dy, closeTo(editRect.center.dy, 0.5));
    expect(deleteRect.width, lessThan(editRect.width),
        reason: '宽度随文案自然变化，不强行等宽');
    final dialogRect = tester.getRect(find.byKey(const Key('schedule-detail-dialog')));
    expect(editRect.right, lessThanOrEqualTo(dialogRect.right));
    expect(deleteRect.left, greaterThan(dialogRect.center.dx),
        reason: '操作组整体位于详情卡右下角，而不是一左一右');

    // 键盘焦点顺序 = 视觉顺序：Tab 依次经过“删除”→“编辑日程”。
    final sequence = <Key>[];
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final button = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<OutlinedButton>();
      final key = button?.key;
      if (key != null) sequence.add(key);
    }
    final deleteIndex = sequence.indexOf(deleteFinder.evaluate().single.widget.key!);
    final editIndex = sequence.indexOf(editFinder.evaluate().single.widget.key!);
    expect(deleteIndex, isNot(-1), reason: 'Tab 应能到达删除');
    expect(editIndex, isNot(-1), reason: 'Tab 应能到达编辑日程');
    expect(editIndex, deleteIndex + 1,
        reason: '焦点顺序必须与视觉顺序一致：删除紧接编辑');

    // 复用原有回调：点击删除先关闭详情再触发删除（重复日程处理由列表层保持）。
    await tester.tap(deleteFinder);
    await tester.pumpAndSettle();
    expect(deleted, 1);
    expect(edited, 0);
    expect(find.byKey(const Key('schedule-detail-dialog')), findsNothing);
  });

  testWidgets('未提供删除回调时只显示右下编辑按钮；编辑仍复用原回调', (tester) async {
    final event = _event();
    var edited = 0;
    await open(
      tester,
      event: event,
      resolveLinkedTask: null,
      onEdit: () => edited++,
    );
    expect(find.byKey(const Key('schedule-detail-delete')), findsNothing);
    final editRect = tester.getRect(find.byKey(const Key('schedule-detail-edit')));
    final dialogRect = tester.getRect(find.byKey(const Key('schedule-detail-dialog')));
    expect(editRect.right, lessThanOrEqualTo(dialogRect.right));
    expect(editRect.left, greaterThan(dialogRect.center.dx));
    await tester.tap(find.byKey(const Key('schedule-detail-edit')));
    await tester.pumpAndSettle();
    expect(edited, 1);
  });

  testWidgets('长标题 + 小窗口 + 150% 字号：两按钮完整可点且不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(480, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final event = _event(
      title: '这是一个足够长的日程标题，用来验证详情卡底部操作组在小窗口与放大字号下仍然完整可点',
    );
    var deleted = 0;
    var edited = 0;
    await open(
      tester,
      event: event,
      resolveLinkedTask: null,
      onDelete: () async => deleted++,
      onEdit: () => edited++,
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
    final deleteFinder = find.byKey(const Key('schedule-detail-delete'));
    final editFinder = find.byKey(const Key('schedule-detail-edit'));
    expect(deleteFinder, findsOneWidget);
    expect(editFinder, findsOneWidget);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    for (final finder in <Finder>[deleteFinder, editFinder]) {
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(screen.width));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(screen.height));
    }
    // 两按钮仍然真实可点。
    await tester.tap(editFinder);
    await tester.pumpAndSettle();
    expect(edited, 1);
    expect(deleted, 0);
  });
}
