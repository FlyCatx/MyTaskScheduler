// The "可用时间与占用时间" editor (0.07).
//
// These tests cover the parts of the 11-image hand-off that live in this dialog:
//   * img 1: one parser for all three editors, canonical text, live weekly total, equal
//     footer buttons, and the two explanatory sentences actually removed;
//   * img 2: model proposals are **unticked by default**, carry evidence/source, can be
//     edited when only a duration was recognised, and are only written on 保存;
//   * img 3: the scrolling area reserves room for the scrollbar, and the exception row
//     has a real gap between its toggle and its delete button.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskscheduler_flutter/src/model/calendar.dart';
import 'package:taskscheduler_flutter/src/model/calendar_proposals.dart';
import 'package:taskscheduler_flutter/src/state/calendar_constraints.dart';
import 'package:taskscheduler_flutter/src/ui/widgets/bezier_ui.dart';
import 'package:taskscheduler_flutter/src/ui/calendar_settings_dialog.dart';
import 'package:taskscheduler_flutter/src/ui/theme.dart';

CalendarSettings _settings() => CalendarSettings(
      timezoneOffsetMinutes: 480,
      planningStartDate: '2026-10-19',
      planningDays: 14,
      weekly: WeeklyAvailability({
        for (var d = 1; d <= 7; d++) d: const [WallClockRange(480, 1440)],
      }),
      exceptions: const [
        CalendarDateException(date: '2026-10-22', closed: true),
      ],
      occupancies: const [
        CalendarOccupancy(
          id: 'occ-1',
          title: '大学物理',
          kind: 'course',
          weekday: 3,
          ranges: [WallClockRange(540, 600)],
        ),
      ],
    );

CalendarProposalSet _proposalSet() => decodeCalendarProposals(
      {
        'schemaVersion': 1,
        'proposals': [
          {
            'kind': 'occupancy',
            'title': '上课',
            'occupancyKind': 'course',
            'weekdays': [2, 4],
            'date': null,
            'closed': false,
            'ranges': [
              {'start': 480, 'end': 600},
            ],
            'evidence': '每周二和周四08-10上课',
            'source': '材料1:第1段',
            'needsTime': false,
            'question': null,
          },
          {
            'kind': 'occupancy',
            'title': '午饭',
            'occupancyKind': 'rest',
            'weekdays': [1, 2, 3, 4, 5],
            'date': null,
            'closed': false,
            'ranges': <Map<String, int>>[],
            'durationMinutes': 30,
            'evidence': '中午吃饭30分钟',
            'source': '材料1:第1段',
            'needsTime': true,
            'question': '「吃饭」只知道 30 分钟，请补充具体起止时间',
          },
        ],
        'notes': <String>[],
      },
      materialSignature: 'sig',
      now: DateTime.utc(2026, 10, 19),
      thinkingEnabled: true,
      thinkingEffort: 'high',
      protocol: 'deepseek-chat',
    ).set!;

Future<void> _open(
  WidgetTester tester, {
  CalendarProposalSource? source,
  CalendarSettings? settings,
  Size size = const Size(1100, 900),
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  TsColors.apply(Brightness.light);
  addTearDown(() => TsColors.apply(Brightness.light));
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              final result = await showCalendarSettingsDialog(
                context,
                settings: settings ?? _settings(),
                now: DateTime.utc(2026, 10, 19, 2),
                proposals: source,
              );
              // Kept so a test can read the popped value.
              lastResult = result;
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

CalendarSettingsResult? lastResult;

/// Scrolls a widget inside the dialog's scrolling content into view before tapping it.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => lastResult = null);

  group('图 1：时间输入与按钮', () {
    testWidgets('删除两条指定说明，保留可读时区与合计', (tester) async {
      await _open(tester);
      expect(find.textContaining('每周规则按此偏移的本地墙钟时间解释'), findsNothing);
      expect(find.textContaining('空白的星期表示不可用'), findsNothing);
      // 08：分钟偏移变成可读时区（地区 + 固定偏移），分钟值仍可见可改。
      final readable = tester.widget<Text>(
        find.byKey(const Key('calendar-timezone-readable')),
      );
      expect(readable.data, contains('UTC+08:00'));
      expect(find.byKey(const Key('calendar-offset')), findsOneWidget);
      expect(find.byKey(const Key('calendar-weekly-total')), findsOneWidget);
    });

    testWidgets('三处编辑都接受中文冒号/逗号/长横线并规范化', (tester) async {
      await _open(tester);
      // 每周可用时间
      await tester.enterText(
          find.byKey(const Key('calendar-weekday-1')), '8： 00 — 12：00，14-18');
      // 占用时段
      await tester.enterText(
          find.byKey(const Key('calendar-occupancy-ranges-0')), '8： 00 — 9： 40');
      await tester.pump();
      // 合计随输入即时更新（不依赖其它控件触发 rebuild）
      final total = tester
          .widget<Text>(find.byKey(const Key('calendar-weekly-total')))
          .data!;
      expect(total, contains('分钟'));
      final minutes = int.parse(RegExp(r'合计：(\d+)').firstMatch(total)!.group(1)!);
      // 周一只剩 08:00-12:00 + 14:00-18:00 = 480 分钟，其余六天各 960 分钟。
      expect(minutes, 480 + 960 * 6);

      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      final result = lastResult!.settings;
      expect(WallClockRange.format(result.weekly.forWeekday(1).first),
          '08:00-12:00');
      expect(result.occupancies.first.ranges.first.startMinute, 480);
      expect(result.occupancies.first.ranges.first.endMinute, 580);
    });

    testWidgets('非法时间阻止保存并给出具体原因', (tester) async {
      await _open(tester);
      await tester.enterText(
          find.byKey(const Key('calendar-weekday-2')), '8-12xyz');
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult, isNull, reason: '非法时间不能保存');
      expect(find.textContaining('无法识别的时段'), findsOneWidget);
    });

    testWidgets('底部两个按钮等高、同圆角，文字居中', (tester) async {
      await _open(tester);
      final cancel = tester
          .getRect(find.byKey(const Key('calendar-settings-cancel')));
      final save =
          tester.getRect(find.byKey(const Key('calendar-settings-save')));
      expect(save.height, cancel.height);
      expect(save.height, greaterThanOrEqualTo(32));
      expect(save.top, closeTo(cancel.top, 0.5),
          reason: '同一行的按钮必须上下对齐');

      final cancelButton = tester.widget<TextButton>(
          find.byKey(const Key('calendar-settings-cancel')));
      final saveButton = tester.widget<TextButton>(
          find.byKey(const Key('calendar-settings-save')));
      final cancelShape = cancelButton.style!.shape!.resolve(const <WidgetState>{})
          as BezierRoundedRectangleBorder;
      final saveShape = saveButton.style!.shape!.resolve(const <WidgetState>{})
          as BezierRoundedRectangleBorder;
      expect(cancelShape.radius, saveShape.radius);
    });
  });

  group('08 可用时间：时区与每天独立时段', () {
    testWidgets('可读时区可选；选择地区后提交固定分钟偏移，旧值不被静默改写',
        (tester) async {
      await _open(tester);
      // 打开即显示可读时区；未操作时保存提交的仍是旧偏移。
      expect(
        tester
            .widget<Text>(find.byKey(const Key('calendar-timezone-readable')))
            .data,
        contains('UTC+08:00'),
      );
      await _reveal(tester, find.byKey(const Key('calendar-settings-save')));
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult!.settings.timezoneOffsetMinutes, 480,
          reason: '未选择时区时不能静默改写老数据的固定偏移');

      await _open(tester);
      await tester.tap(find.byKey(const Key('calendar-timezone-pick')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schedule-timezone-picker')), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('schedule-timezone-search')), '伦敦');
      await tester.pumpAndSettle();
      await tester.tap(
          find.byKey(const Key('schedule-timezone-option-Europe/London')));
      await tester.pumpAndSettle();
      // 2026-10-19 伦敦仍在夏令时：按打开时刻换算为 UTC+01:00（不是 0）。
      final readable = tester
          .widget<Text>(find.byKey(const Key('calendar-timezone-readable')))
          .data!;
      expect(readable, contains('伦敦'));
      expect(readable, contains('UTC+01:00'));
      await _reveal(tester, find.byKey(const Key('calendar-settings-save')));
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult!.settings.timezoneId, 'Europe/London');
      expect(lastResult!.settings.timezoneOffsetMinutes, 60);
    });

    testWidgets('七天各自编辑：合计按有效数据计算，清空一天即该天不可用',
        (tester) async {
      await _open(tester);
      for (var d = 1; d <= 7; d++) {
        await tester.enterText(
            find.byKey(Key('calendar-weekday-$d')), '08:00-12:00,14:00-18:00');
      }
      await tester.pump();
      String total() => tester
          .widget<Text>(find.byKey(const Key('calendar-weekly-total')))
          .data!;
      expect(total(), contains('3360 分钟'));
      expect(total(), contains('56.0 小时'));

      // 单独清空周三：只影响该天，合计减 8 小时。
      await _reveal(tester, find.byKey(const Key('calendar-weekday-clear-3')));
      await tester.tap(find.byKey(const Key('calendar-weekday-clear-3')));
      await tester.pump();
      expect(total(), contains('2880 分钟'));
      expect(total(), contains('48.0 小时'));

      // 单独改周一为 4 小时：其它天不受影响。
      await tester.enterText(
          find.byKey(const Key('calendar-weekday-1')), '09:00-13:00');
      await tester.pump();
      expect(total(), contains('2640 分钟'));
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      final weekly = lastResult!.settings.weekly;
      expect(weekly.forWeekday(1), hasLength(1));
      expect(weekly.forWeekday(3), isEmpty);
      expect(weekly.forWeekday(2), hasLength(2));
    });

    testWidgets('非法时段阻止保存并定位到具体星期；重叠时段按既有语义合并',
        (tester) async {
      await _open(tester);
      await tester.enterText(
          find.byKey(const Key('calendar-weekday-3')), '10:00-12:00, 25:00-26:00');
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult, isNull);
      // 错误条明确指出是哪一天；输入框同级出现错误图标（红色下边框）。
      final error = tester
          .widget<Text>(find.byKey(const Key('calendar-settings-error')))
          .data!;
      expect(error, contains('周三'));
      expect(error, contains('每周可用时间有误'));
      expect(find.byIcon(Icons.error_outline), findsWidgets);
      // 改对后错误清除、可以保存；重叠/相接的时段按既有语义合并为一段。
      await tester.enterText(
          find.byKey(const Key('calendar-weekday-3')), '10:00-12:00, 11:00-13:00');
      await tester.pump();
      expect(find.byIcon(Icons.error_outline), findsNothing,
          reason: '编辑该天后错误态立即清除');
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult, isNotNull);
      final merged = lastResult!.settings.weekly.forWeekday(3);
      expect(merged, hasLength(1));
      expect(merged.single.startMinute, 600);
      expect(merged.single.endMinute, 780);
    });

    testWidgets('应用提交并留窗，保存提交后关闭；按钮提示与实际后果一致',
        (tester) async {
      await _open(tester);
      await _reveal(tester, find.byKey(const Key('calendar-settings-apply')));
      await tester.tap(find.byKey(const Key('calendar-settings-apply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('calendar-settings-apply')), findsOneWidget,
          reason: '应用后窗口保持打开，可继续微调');
      expect(find.textContaining('窗口保持打开'), findsWidgets,
          reason: '状态文字如实说明应用后留窗');
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('calendar-settings-apply')), findsNothing,
          reason: '保存并重新安排后窗口关闭');
      expect(lastResult, isNotNull);
    });
  });

  group('0.5.2 任务 05：表单清理与控件等高', () {
    testWidgets('删除固定偏移下方的地区换算/夏令时说明，字段仍可编辑',
        (tester) async {
      await _open(tester);
      // 图 5 红框说明整段消失（含它占用的空白）。
      expect(find.textContaining('选择地区只换算一次'), findsNothing);
      expect(find.textContaining('不随夏令时变化'), findsNothing);
      expect(find.textContaining('排程按此固定偏移计算'), findsNothing);
      // 地区选择器与固定偏移数值仍可编辑。
      expect(find.byKey(const Key('calendar-timezone-pick')), findsOneWidget);
      final offset = tester.widget<TextField>(
          find.byKey(const Key('calendar-offset')));
      expect(offset.enabled, isNot(false));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('calendar-timezone-readable')))
            .data,
        contains('UTC+08:00'),
      );
    });

    testWidgets('占用行名称/类型/星期/日期四个控件外框等高、上下缘对齐、文字居中',
        (tester) async {
      await _open(tester);
      await _reveal(tester, find.byKey(const Key('calendar-add-occupancy')));
      await tester.tap(find.byKey(const Key('calendar-add-occupancy')));
      await tester.pumpAndSettle();
      final keys = <String>[
        'calendar-occupancy-title-1',
        'calendar-occupancy-kind-1',
        'calendar-occupancy-weekday-1',
        'calendar-occupancy-date-1',
      ];
      final rects = <Rect>[
        for (final key in keys) tester.getRect(find.byKey(Key(key))),
      ];
      for (final rect in rects) {
        expect(rect.height, closeTo(38, 0.6),
            reason: '四个控件使用统一可见外框高度');
      }
      for (final rect in rects.skip(1)) {
        expect(rect.top, closeTo(rects.first.top, 0.6),
            reason: '同一行上下缘必须平齐');
        expect(rect.bottom, closeTo(rects.first.bottom, 0.6));
      }
      // 四个控件都有可见外框（不是仅下划线）。
      // 文本字段用 OutlineInputBorder；类型/星期已迁移到共享菜单选择框
      // （0.5.2 任务 02），外框由 _SelectVisual 的 ShapeDecoration 绘制。
      for (final key in keys.take(2)) {
        final widget = tester.widget(find.byKey(Key(key)));
        if (widget is TextField) {
          expect(widget.decoration?.border, isA<OutlineInputBorder>(),
              reason: '$key 必须有可见外框');
        } else {
          final container = tester.widget<Container>(find
              .descendant(
                  of: find.byKey(Key(key)), matching: find.byType(Container))
              .first);
          final decoration = container.decoration! as ShapeDecoration;
          final side =
              (decoration.shape as BezierRoundedRectangleBorder).side;
          expect(side.style, isNot(BorderStyle.none),
              reason: '$key 必须有可见外框');
        }
      }
      // 文字垂直居中：输入框内容区上下对称（由 contentPadding 决定）。
      final titleField = tester.widget<TextField>(
          find.byKey(const Key('calendar-occupancy-title-1')));
      expect(titleField.textAlignVertical, TextAlignVertical.center);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄窗下占用行按既有响应式换行、四控件仍可编辑且不溢出',
        (tester) async {
      await _open(tester, size: const Size(520, 900));
      await _reveal(tester, find.byKey(const Key('calendar-add-occupancy')));
      await tester.tap(find.byKey(const Key('calendar-add-occupancy')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final key in <String>[
        'calendar-occupancy-title-1',
        'calendar-occupancy-kind-1',
        'calendar-occupancy-weekday-1',
        'calendar-occupancy-date-1',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget);
        expect(tester.getSize(find.byKey(Key(key))).height, closeTo(38, 0.6));
      }
    });
  });

  group('图 3：滚动条与操作区', () {
    testWidgets('滚动内容为滚动条留出右侧空间', (tester) async {
      await _open(tester);
      final scroll = tester.widget<SingleChildScrollView>(find
          .descendant(
            of: find.byType(Scrollbar),
            matching: find.byType(SingleChildScrollView),
          )
          .first);
      final padding = scroll.padding! as EdgeInsets;
      expect(padding.right, greaterThanOrEqualTo(16),
          reason: '滚动条不能盖住删除按钮/复选框');
      expect(padding.top, greaterThanOrEqualTo(6),
          reason: '顶部留白避免浮动的输入标签被头部裁掉');
      final scrollbar =
          tester.widget<Scrollbar>(find.byType(Scrollbar).first);
      expect(scrollbar.thumbVisibility, isTrue);
      expect(scrollbar.controller, isNotNull);
    });

    testWidgets('日期例外的“关闭/开放”和删除按钮之间有真实间距', (tester) async {
      await _open(tester);
      final toggles = find.widgetWithText(FilledButton, '关闭');
      final firstToggle = toggles.first;
      final toggleRect = tester.getRect(firstToggle);
      // 同一行的删除图标（tooltip 唯一）。
      final deleteIcon = find.byTooltip('删除这条日期例外').first;
      final deleteRect = tester.getRect(deleteIcon);
      expect(deleteRect.left - toggleRect.right, greaterThanOrEqualTo(6),
          reason: '两个按钮之间要有真实间距，不能贴在一起');
      expect(deleteRect.width, greaterThanOrEqualTo(28),
          reason: '删除按钮需要足够的点击区域');
    });
  });

  group('图 2：模型识别的候选', () {
    testWidgets('新识别候选默认未勾选，并显示依据与来源', (tester) async {
      await _open(
        tester,
        source: CalendarProposalSource(
          cached: _proposalSet(),
          request: ({bool force = false}) async =>
              CalendarProposalOutcome.success(_proposalSet()),
        ),
      );
      // 按候选 ID 定位复选框，逐个断言"默认不勾选"。
      for (final proposal in _proposalSet().proposals) {
        final box = tester.widget<Checkbox>(
          find.byKey(Key('calendar-proposal-check-${proposal.id}')),
        );
        expect(box.value, isFalse,
            reason: '识别成功不等于应用：所有候选默认都不勾选');
      }
      expect(find.textContaining('每周二和周四08-10上课'), findsOneWidget,
          reason: '必须显示原文依据');
      expect(find.textContaining('材料1:第1段'), findsWidgets);
      expect(find.textContaining('本次识别：思考'), findsOneWidget);
    });

    testWidgets('未勾选时不写入数据；勾选后才成为正式占用', (tester) async {
      await _open(
        tester,
        source: CalendarProposalSource(
          cached: _proposalSet(),
          request: ({bool force = false}) async =>
              CalendarProposalOutcome.success(_proposalSet()),
        ),
      );
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult!.settings.occupancies.length, 1,
          reason: '只有原来那条占用');
      expect(lastResult!.appliedProposals, 0);

      // 勾选课程候选后保存 → 周二/周四各一条正式占用。
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final course = _proposalSet()
          .proposals
          .firstWhere((p) => p.title == '上课');
      await _reveal(
          tester, find.byKey(Key('calendar-proposal-check-${course.id}')));
      await tester.tap(find.byKey(Key('calendar-proposal-check-${course.id}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      final occupancies = lastResult!.settings.occupancies;
      expect(occupancies.where((o) => o.title == '上课').length, 2);
      expect(lastResult!.appliedProposals, greaterThan(0));
    });

    testWidgets('只给时长的候选必须先补时段才能勾选', (tester) async {
      await _open(
        tester,
        source: CalendarProposalSource(
          cached: _proposalSet(),
          request: ({bool force = false}) async =>
              CalendarProposalOutcome.success(_proposalSet()),
        ),
      );
      final lunch =
          _proposalSet().proposals.firstWhere((p) => p.title == '午饭');
      expect(
        tester
            .widget<Checkbox>(
                find.byKey(Key('calendar-proposal-check-${lunch.id}')))
            .onChanged,
        isNotNull,
        reason: '可以勾选，但保存时会要求先填时间',
      );
      expect(find.byKey(Key('calendar-proposal-ranges-${lunch.id}')),
          findsOneWidget);
      expect(find.textContaining('只知道 30 分钟'), findsWidgets);

      await _reveal(
          tester, find.byKey(Key('calendar-proposal-check-${lunch.id}')));
      await tester.tap(find.byKey(Key('calendar-proposal-check-${lunch.id}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      expect(lastResult, isNull, reason: '没有具体时段时不能保存');
      expect(find.textContaining('需要先填写具体时段'), findsOneWidget);

      await _reveal(
          tester, find.byKey(Key('calendar-proposal-ranges-${lunch.id}')));
      await tester.enterText(
          find.byKey(Key('calendar-proposal-ranges-${lunch.id}')),
          '12：00-12：30');
      await tester.tap(find.byKey(const Key('calendar-settings-save')));
      await tester.pumpAndSettle();
      final rest = lastResult!.settings.occupancies
          .firstWhere((o) => o.kind == 'rest');
      expect(rest.ranges.single.startMinute, 720);
      expect(rest.ranges.single.endMinute, 750);
    });

    testWidgets('识别失败时显示原因并可重试（不假装成功）', (tester) async {
      var calls = 0;
      await _open(
        tester,
        source: CalendarProposalSource(
          request: ({bool force = false}) async {
            calls++;
            return calls == 1
                ? const CalendarProposalOutcome.failure('网络不可用')
                : CalendarProposalOutcome.success(_proposalSet());
          },
        ),
      );
      expect(calls, 1, reason: '打开弹窗后自动请求一次');
      expect(find.textContaining('网络不可用'), findsOneWidget);
      await _reveal(
          tester, find.byKey(const Key('calendar-proposal-retry')));
      await tester.tap(find.byKey(const Key('calendar-proposal-retry')));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byKey(const Key('calendar-proposal-status')), findsOneWidget);
      expect(find.textContaining('网络不可用'), findsNothing);
    });

    testWidgets('已有缓存时不会再次请求（打开弹窗不重复计费）', (tester) async {
      var calls = 0;
      await _open(
        tester,
        source: CalendarProposalSource(
          cached: _proposalSet(),
          request: ({bool force = false}) async {
            calls++;
            return CalendarProposalOutcome.success(_proposalSet());
          },
        ),
      );
      expect(calls, 0);
      // 只有用户点“重新识别”才会再发一次请求。
      await _reveal(
          tester, find.byKey(const Key('calendar-proposal-retry')));
      await tester.tap(find.byKey(const Key('calendar-proposal-retry')));
      await tester.pumpAndSettle();
      expect(calls, 1);
    });

    testWidgets('没有材料时不再显示整行说明，但仍不给出可点的识别按钮',
        (tester) async {
      await _open(
        tester,
        source: const CalendarProposalSource(
          blockedReason: '还没有可识别的材料：先在输入框粘贴材料，或添加课程表/活动安排文件。',
          request: _neverRequest,
        ),
      );
      // 0.5.2 任务 05：图 6 红框的说明整行删除；识别流程的状态行与校验仍在。
      expect(find.textContaining('还没有可识别的材料'), findsNothing);
      expect(find.byKey(const Key('calendar-proposals')), findsOneWidget);
      expect(find.byKey(const Key('calendar-proposal-status')), findsOneWidget);
      expect(find.text('还没有识别结果'), findsOneWidget);
      expect(find.byKey(const Key('calendar-proposal-retry')), findsNothing);
    });
  });
}

/// A request that cannot be awaited in a fake-async test (never used: blocked).
Future<CalendarProposalOutcome> _neverRequest({bool force = false}) async =>
    throw StateError('不应发起请求');
