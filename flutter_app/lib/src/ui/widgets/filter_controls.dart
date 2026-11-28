// 统一筛选工具行控件（0.5.1 任务 06）。
//
// 同一工具行内的搜索框与下拉选择框必须宽、高、边框、圆角、内边距、字体基线和图标
// 对齐都一致。选择框由 `widgets/bezier_menu.dart` 的 [BezierMenuSelect] 提供，搜索框
// 由这里的 [TsFilterSearchField] 提供；两者都只读取 [TsFilterControls] 的共享规格，
// 不再由各页面分别写 168/132/176 这类固定数字。
import 'package:flutter/material.dart';

import 'bezier_ui.dart';
import '../theme/buttons.dart';
import '../theme/values.dart';

/// 同一筛选工具行的自适应布局：搜索框 + 两个选择框（+ 可选尾部控件）。
///
/// * 充分宽度：三个控件用 [TsFilterControls.basisWidth] 同宽同高排成一行；
/// * 中等宽度：三个控件**共同收缩**（等宽，不低于 [TsFilterControls.minWidth]）；
/// * 更窄：保持基准宽度并整组换行，避免把文字压到不可读。
///
/// [controls] 按给定的控件宽度构建 3 个控件；[trailing] 是同一行尾部的附属控件
/// （如“仅当前会话”），不参与等宽计算。
class TsFilterRow extends StatelessWidget {
  const TsFilterRow({
    super.key,
    required this.controls,
    this.trailing = const <Widget>[],
    this.gap = TsFilterControls.gap,
    this.runSpacing = 6,
  });

  /// 用传入的控件宽度构建 3 个筛选控件（搜索、两个选择）。
  final List<Widget> Function(double controlWidth) controls;

  /// 同一行尾部的附属控件（复选框等）。
  final List<Widget> trailing;

  /// 控件间距。
  final double gap;

  /// 换行时行间距。
  final double runSpacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final available = constraints.maxWidth;
      final trailingCount = trailing.length;
      // 3 个控件之间 2 个间距 + 每个尾部控件前 1 个间距。
      final gaps = gap * (2 + trailingCount);
      // 尾部控件的粗略占位；只影响收缩时机，不影响最终对齐。
      final trailingEstimate = trailingCount == 0 ? 0.0 : 120.0;
      const basis = TsFilterControls.basisWidth;
      const minimum = TsFilterControls.minWidth;
      final basisTotal = basis * 3 + gaps + trailingEstimate;
      final minTotal = minimum * 3 + gaps + trailingEstimate;

      if (available.isFinite && available < minTotal) {
        return Wrap(
          spacing: gap,
          runSpacing: runSpacing,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[...controls(basis), ...trailing],
        );
      }

      final width =
          (available.isFinite && available < basisTotal)
              ? ((available - gaps - trailingEstimate) / 3)
                  .clamp(minimum, basis)
                  .toDouble()
              : basis;
      final children = <Widget>[];
      for (final child in controls(width)) {
        if (children.isNotEmpty) children.add(SizedBox(width: gap));
        children.add(child);
      }
      for (final child in trailing) {
        children.add(SizedBox(width: gap));
        children.add(child);
      }
      return Row(children: children);
    });
  }
}

/// 与 [BezierMenuSelect] 同尺寸的筛选搜索框。
///
/// * 宽度用 [width]（同一工具行传同一个值）；不传时撑满可用宽度；
/// * 高度取 [TsFilterControls.heightFor]（与选择框一起随文字缩放放大）；
/// * 外框由本控件绘制（与选择框同一圆角/边框/填充），搜索图标与文字在行内垂直
///   居中，不使用 `InputDecoration` 的图标内边距，避免文字比选择框偏低；
/// * 有输入时显示固定尺寸的清除按钮，控件高度不变；焦点态用主题 accent 描边。
class TsFilterSearchField extends StatefulWidget {
  const TsFilterSearchField({
    super.key,
    this.fieldKey,
    required this.controller,
    this.hintText = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.width,
    this.enabled = true,
    this.prefixIcon = Icons.search,
    this.clearable = true,
    this.focusNode,
  });

  /// 应用在外层控件上的 key（保留既有 `Key('schedule-search')` 等测试入口；
  /// `tester.enterText` 会定位其内部的 EditableText）。
  final Key? fieldKey;
  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final double? width;
  final bool enabled;
  final IconData prefixIcon;

  /// 有输入时显示清除按钮；按钮尺寸固定，不改变控件高度。
  final bool clearable;
  final FocusNode? focusNode;

  @override
  State<TsFilterSearchField> createState() => _TsFilterSearchFieldState();
}

class _TsFilterSearchFieldState extends State<TsFilterSearchField> {
  FocusNode? _ownedFocus;
  bool _focused = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _ownedFocus?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted || _focused == _focusNode.hasFocus) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final height = TsFilterControls.heightFor(context);
    final radius = TsFilterControls.radius;
    final hasText = widget.controller.text.isNotEmpty;
    final borderColor =
        _focused && enabled ? TsColors.accent : TsColors.border;
    return SizedBox(
      width: widget.width,
      height: height,
      child: Container(
        key: widget.fieldKey,
        padding: const EdgeInsets.symmetric(
          horizontal: TsFilterControls.paddingH,
        ),
        decoration: bezierDecoration(
          color: enabled ? TsColors.surface : TsColors.surfaceAlt,
          radius: radius,
          border: Border.all(
            color: borderColor,
            width: _focused && enabled ? 1.2 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              widget.prefixIcon,
              size: TsFilterControls.iconSize,
              color: TsColors.textFaint,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focusNode,
                enabled: enabled,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                style: const TextStyle(fontSize: TsFilterControls.fontSize),
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration.collapsed(
                  hintText: widget.hintText,
                  hintStyle: TextStyle(
                    fontSize: TsFilterControls.fontSize,
                    color: TsColors.textFaint,
                  ),
                ),
              ),
            ),
            if (widget.clearable && hasText && enabled)
              IconButton(
                key: const Key('filter-search-clear'),
                tooltip: '清空搜索',
                style: TsButtons.icon(size: 22),
                onPressed: () {
                  widget.controller.clear();
                  widget.onChanged?.call('');
                  _focusNode.requestFocus();
                },
                icon: const Icon(Icons.clear, size: 14),
              ),
          ],
        ),
      ),
    );
  }
}
