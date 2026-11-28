// Bottom-left user entry + its popup menu.
//
// Product decision: there is NO login system. A single local account ("admin") exists
// purely as the entry point to the settings dialog. The other two entries are drawn to
// match the reference design but are intentionally inert (light grey, no interaction),
// so the UI does not pretend to have features it does not have.
//
// 0.5.2 任务 02：菜单改用与全应用一致的共享菜单（`showBezierMenu`）：外壳圆角裁剪、
// 中性灰活动行、首/中/尾圆角、禁用项跳过高亮；锚点用按钮矩形，靠近窗口底部时自动
// 向上展开，保持“紧贴按钮上方、无阴影”的既有体验。

import 'package:flutter/material.dart';

import '../app_info.dart';
import './widgets/bezier_menu.dart';
import './widgets/bezier_ui.dart';
import 'theme.dart';

class UserMenuButton extends StatefulWidget {
  final VoidCallback onOpenSettings;

  const UserMenuButton({super.key, required this.onOpenSettings});

  @override
  State<UserMenuButton> createState() => _UserMenuButtonState();
}

class _UserMenuButtonState extends State<UserMenuButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        customBorder: const BezierRoundedRectangleBorder(radius: 12),
        onTap: () => _showMenu(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: bezierDecoration(
            // Theme-aware: a hard-coded light grey turned into a bright block in dark
            // mode. Hover is a slightly stronger tint of the same border colour.
            color: _hover
                ? TsColors.border.withValues(alpha: 0.45)
                : TsColors.surfaceAlt,
            radius: 12,
            border: Border.all(
                color: _hover ? TsColors.border : Colors.transparent),
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: TsColors.border,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.person_outline,
                    size: 16, color: TsColors.textSecondary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  kLocalUserName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: TsColors.textPrimary),
                ),
              ),
              Icon(Icons.expand_less, size: 16, color: TsColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the shared menu anchored to the entry; it flips above the button when there
  /// is not enough room below (the button sits at the window's bottom-left).
  Future<void> _showMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || overlayBox == null) return;
    // Anchor in OVERLAY coordinates: MediaQuery height and the overlay's actual height
    // can disagree (embedded hosts, test surfaces), and using the wrong one pushes the
    // menu off-screen.
    final origin = box.localToGlobal(Offset.zero, ancestor: overlayBox);
    final selected = await showBezierMenu<String>(
      context: context,
      globalPosition: origin,
      anchorRect: origin & box.size,
      width: 208,
      items: const <BezierMenuItem<String>>[
        BezierMenuItem(
          value: 'settings',
          label: '设置',
          icon: Icons.settings_outlined,
        ),
        // 参照原设计保留但不可用：不假装有反馈/登录功能。
        BezierMenuItem(
          value: 'feedback',
          label: '意见反馈',
          icon: Icons.send_outlined,
          enabled: false,
        ),
        BezierMenuItem(
          value: 'logout',
          label: '退出登录',
          icon: Icons.logout,
          enabled: false,
        ),
      ],
    );
    if (selected == 'settings') widget.onOpenSettings();
  }
}
