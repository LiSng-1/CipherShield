import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;
import 'package:material_ui/material_ui.dart';

class DsBarItem {
  const DsBarItem({required this.glyph, required this.label});
  final IconData glyph;
  final String label;
}

/// 底部液态玻璃导航（可切换轻量 / 完整档）。
///
/// 默认轻量档（`fullGlass=false`）来自真机 A/B：
/// 保留半透明磨砂底轨、边缘高光、选中胶囊/透镜、图标与标签颜色过渡、
/// native jelly 选中弹簧、按压缩放、玻璃主题在浅色/深色下的自动适配。
/// - `quality: standard`：轻量玻璃 shader，不走 premium 的原生 content-warp/lens 高成本路径；
/// - `backgroundQuality: minimal`：底轨用磨砂 fallback，避免底轨再跑一套重 shader；
/// - `maskingQuality: high`：**必须保留**——关闭 masking 的真机截屏会出现选中图标/文字
///   双绘重影（standard/minimal 档下），这是视觉正确性的底线；
/// - `enableBlend: false`：不做 premium 才生效的混合层；
/// - `interactionBehavior: scaleOnly`：保留按压缩放反馈，去掉高成本的方向高光；
/// - `indicatorJelly` 保持默认 native：保留液态透镜的弹性动效。
///
/// 完整档（`fullGlass=true`，设置 → 外观 → 液态玻璃）恢复 premium：
/// 原生透镜/content-warp、混合层与方向高光，观感更丰富但更耗 GPU。
///
/// 外层 RepaintBoundary 隔离底部栏；首页四个 Tab 各自缓存并独立 RepaintBoundary，
/// 切页只做背景色遮罩淡化，不对整页做 Opacity/缩放/位移。
class DsBottomBar extends StatelessWidget {
  const DsBottomBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.fullGlass = false,
  });

  final List<DsBarItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// 外观 → 液态玻璃：完整档（true）或轻量档（false，默认）。
  /// 完整档恢复 premium 的原生透镜/内容折射与方向高光，观感更丰富但更吃 GPU；
  /// 轻量档为真机 A/B 后的 standardSafe 配置，保留胶囊/弹簧且明显更流畅。
  final bool fullGlass;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: g.GlassTabBar.bottom(
        tabs: <g.GlassTab>[
          for (final DsBarItem it in items)
            g.GlassTab(icon: Icon(it.glyph), label: it.label),
        ],
        selectedIndex: index,
        onTabSelected: onChanged,
        quality: fullGlass ? null : g.GlassQuality.standard,
        backgroundQuality: fullGlass ? null : g.GlassQuality.minimal,
        maskingQuality: g.MaskingQuality.high,
        enableBlend: fullGlass,
        interactionBehavior: fullGlass
            ? g.GlassInteractionBehavior.full
            : g.GlassInteractionBehavior.scaleOnly,
      ),
    );
  }
}

/// bottom dock 占位高度（供列表底部留白，对应 prism NavigationDock.insetOf）。
double dsBottomBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom + 62;
