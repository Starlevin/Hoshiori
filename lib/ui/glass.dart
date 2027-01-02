import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as prism_icons;
import 'package:prism_ui/prism_ui.dart' as prism;

/// 与原 Android 版本对应的三档界面材质强度。
enum GlassStrength { none, standard, ultra }

extension GlassStrengthStyle on GlassStrength {
  /// 表面向主题主色偏移的比例（与原 Android `GlassCard` 一致：0 / .035 / .085）。
  double get tintAmount {
    switch (this) {
      case GlassStrength.ultra:
        return 0.085;
      case GlassStrength.standard:
        return 0.035;
      case GlassStrength.none:
        return 0.0;
    }
  }

  Color surfaceColor(ColorScheme scheme) =>
      Color.lerp(scheme.surface, scheme.primary, tintAmount) ?? scheme.surface;

  Color borderColor(ColorScheme scheme) {
    switch (this) {
      case GlassStrength.ultra:
        return scheme.primary.withValues(alpha: 0.4);
      case GlassStrength.standard:
        return scheme.outlineVariant;
      case GlassStrength.none:
        return scheme.outlineVariant.withValues(alpha: 0.65);
    }
  }
}

/// 将应用主题风格名映射为 `prism_ui` 的 HCT [prism.ColorStyle]。
prism.ColorStyle prismColorStyleOf(String style) {
  switch (style) {
    case 'vivid':
      return prism.ColorStyle.vivid;
    case 'tinted':
      return prism.ColorStyle.tinted;
    case 'neutral':
    case 'monochrome':
      return prism.ColorStyle.monochrome;
    case 'soft':
    default:
      return prism.ColorStyle.soft;
  }
}

/// 构造 `prism_ui` 主题数据，供液态玻璃着色器与 [prism.NavigationDock] 使用。
prism.ThemeData buildPrismThemeData({
  required Color seedColor,
  required Brightness brightness,
  required String colorStyle,
  required bool pureBlack,
}) {
  final prism.ColorScheme base = prism.ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: brightness,
    style: prismColorStyleOf(colorStyle),
  );
  final bool useBlack = pureBlack && brightness == Brightness.dark;
  return prism.ThemeData(
    colorScheme: base,
    brightness: brightness,
    scaffoldBackgroundColor: useBlack ? Colors.black : base.surface,
  );
}

/// 根部包装器：同步 `prism_ui` 主题、液态玻璃品质与单次捕获图集宿主 [prism.LiquidGlassHost]。
class HoshioriPrismRoot extends StatelessWidget {
  const HoshioriPrismRoot({
    super.key,
    required this.seedColor,
    required this.brightness,
    required this.colorStyle,
    required this.pureBlack,
    required this.strength,
    required this.glassEnabled,
    required this.child,
  });

  final Color seedColor;
  final Brightness brightness;
  final String colorStyle;
  final bool pureBlack;
  final GlassStrength strength;
  final bool glassEnabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final prism.ThemeData prismTheme = buildPrismThemeData(
      seedColor: seedColor,
      brightness: brightness,
      colorStyle: colorStyle,
      pureBlack: pureBlack,
    );
    final prism.LiquidGlassQuality quality = strength == GlassStrength.ultra
        ? prism.LiquidGlassQuality.ultra
        : prism.LiquidGlassQuality.standard;

    return prism.Theme(
      data: prismTheme,
      child: prism.LiquidGlassScope(
        enabled: glassEnabled,
        quality: quality,
        child: prism.LiquidGlassHost(
          enabled: glassEnabled,
          child: child,
        ),
      ),
    );
  }
}

/// 统一的悬浮圆角提示，浅色/深色自适应，不贴底边。
void showHoshioriToast(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final ThemeData theme = Theme.of(context);
  final ColorScheme scheme = theme.colorScheme;
  final bool dark = theme.brightness == Brightness.dark;
  final Color background = isError
      ? Color.lerp(
          scheme.surfaceContainerHigh,
          scheme.error,
          dark ? 0.18 : 0.10,
        )!
      : scheme.surfaceContainerHigh;
  final Color border = isError
      ? scheme.error.withValues(alpha: 0.38)
      : scheme.outlineVariant;
  final Color iconColor = isError
      ? (dark ? const Color(0xFFFF8A80) : const Color(0xFFD70015))
      : (dark ? const Color(0xFF7BE0B3) : const Color(0xFF1B7F4B));

  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(milliseconds: 2600),
      backgroundColor: background,
      elevation: 0,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: border, width: 0.8),
      ),
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 18,
              color: iconColor,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 列表卡片使用的克制静态表面，避免每行卡片单独分配着色器。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.strength = GlassStrength.standard,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 22,
    this.onTap,
  });

  final Widget child;
  final GlassStrength strength;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final BorderRadius radius = BorderRadius.circular(borderRadius);
    final Color fill = scheme.surfaceContainerLowest;
    final Color border = strength == GlassStrength.ultra
        ? scheme.outline.withValues(alpha: 0.42)
        : scheme.outlineVariant;

    return Material(
      color: fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: border, width: strength == GlassStrength.none ? 0.5 : 0.75),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.text,
    this.color,
    this.strength = GlassStrength.standard,
  });

  final String text;
  final Color? color;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color accent = color ?? scheme.onSurfaceVariant;
    final double opacity = strength == GlassStrength.none ? 0.12 : 0.10;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: opacity),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: accent,
            fontSize: 11,
            height: 1.25,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// 首页主操作按钮：在任何主题下保持高对比度实色填充。
class PrimaryGlassButton extends StatelessWidget {
  const PrimaryGlassButton({
    super.key,
    required this.text,
    required this.caption,
    required this.loading,
    required this.enabled,
    required this.onClick,
  });

  final String text;
  final String caption;
  final bool loading;
  final bool enabled;
  final VoidCallback onClick;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool active = enabled || loading;
    final Color background =
        active ? scheme.primary : scheme.surfaceContainerHighest;
    final Color foreground =
        active ? scheme.onPrimary : scheme.onSurfaceVariant;

    return Material(
      color: background,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: enabled && !loading ? onClick : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 78),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 17),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        loading ? '本地正在检查…' : text,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        loading ? '完成后在记录页查看结果' : caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground.withValues(alpha: 0.8),
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                if (loading)
                  SizedBox(
                    width: 23,
                    height: 23,
                    child: CircularProgressIndicator(
                      color: foreground,
                      strokeWidth: 2,
                    ),
                  )
                else
                  Icon(Icons.arrow_forward_rounded, color: foreground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 窗口背景：深色纯黑模式保持纯黑，无额外渐变或常驻光斑。
class GlassBackground extends StatelessWidget {
  const GlassBackground({
    super.key,
    required this.child,
    this.pureBlack = false,
  });

  final Widget child;
  final bool pureBlack;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool useBlack = pureBlack && theme.brightness == Brightness.dark;
    final Color background =
        useBlack ? Colors.black : theme.scaffoldBackgroundColor;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: background),
        child,
      ],
    );
  }
}

/// 悬浮导航栏的默认基础高度（不含底部安全区）。
const double liquidGlassNavigationHeight = 80;

/// 为 `prism_ui` [prism.NavigationDock] 预留的底部滚动留白。
double liquidGlassDockInset(BuildContext context) {
  return prism.NavigationDock.insetOf(context);
}

/// 判断是否启用实时液态玻璃着色器渲染。
///
/// 在“简洁”模式、深色纯黑、高对比度或平台不支持 Shader Filter 时自动回退为实底。
bool useLiquidGlassNavigation({
  required GlassStrength strength,
  required bool pureBlackActive,
  required bool highContrast,
  bool? shaderSupported,
}) {
  if (strength == GlassStrength.none) return false;
  if (pureBlackActive) return false;
  if (highContrast) return false;
  return shaderSupported ?? ui.ImageFilter.isShaderFilterSupported;
}

/// 基于 `prism_ui` 的液态玻璃导航栏：
/// - 启用 [glass] 且提供 [dockDestinations] 时渲染 FlClash 同款 [prism.NavigationDock]；
/// - 回退模式下渲染实底 Material [NavigationBar]，保持无障碍与低性能设备流畅度。
class LiquidGlassNavigationBar extends StatelessWidget {
  const LiquidGlassNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.dockDestinations,
    this.glass = false,
    this.dark = false,
    this.tint,
    this.strength = GlassStrength.standard,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;
  final List<prism.NavigationDestination>? dockDestinations;
  final bool glass;
  final bool dark;
  final Color? tint;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    if (glass && dockDestinations != null && dockDestinations!.isNotEmpty) {
      return prism.NavigationDock(
        destinations: dockDestinations!,
        selectedIndex: selectedIndex,
        onSelected: onDestinationSelected,
      );
    }

    final ColorScheme scheme = Theme.of(context).colorScheme;
    final NavigationBar bar = NavigationBar(
      selectedIndex: selectedIndex,
      onDestinationSelected: onDestinationSelected,
      backgroundColor: glass ? Colors.transparent : scheme.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: destinations,
    );

    if (!glass) {
      return bar;
    }

    return HoshioriLiquidSurface(
      radius: 22,
      strength: strength,
      tint: tint,
      child: bar,
    );
  }
}

/// 浮层玻璃渲染器，底层直接使用 FlClash 同款 `prism_ui` 的 [prism.LiquidGlass]。
class HoshioriLiquidSurface extends StatelessWidget {
  const HoshioriLiquidSurface({
    super.key,
    required this.child,
    required this.radius,
    required this.strength,
    this.tint,
  });

  final Widget child;
  final double radius;
  final GlassStrength strength;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final prism.ColorScheme prismScheme = prism.Theme.of(context).colorScheme;
    final bool enhanced = strength == GlassStrength.ultra;
    final prism.LiquidGlassStyle style = tint != null
        ? prism.LiquidGlassStyle.tinted(prismScheme, tint!)
        : (enhanced
            ? prism.LiquidGlassStyle.regular(prismScheme)
            : prism.LiquidGlassStyle.pill(prismScheme));

    final BorderRadius border = BorderRadius.circular(radius);
    return prism.LiquidGlass(
      style: style,
      borderRadius: border,
      child: child,
    );
  }
}

/// Hoshiori 四枚导航图标（适配 `prism_ui` [prism_icons.Glyph] 矢量规范，24x24 坐标系）。
abstract final class HoshioriGlyphs {
  static const prism_icons.Glyph home =
      prism_icons.Glyph(<prism_icons.GlyphShape>[
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(4, 11.2, 0.8),
      prism_icons.GlyphVertex(12, 4.2, 1.4),
      prism_icons.GlyphVertex(20, 11.2, 0.8),
    ]),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(6.5, 10.5),
      prism_icons.GlyphVertex(6.5, 19.2, 1.6),
      prism_icons.GlyphVertex(17.5, 19.2, 1.6),
      prism_icons.GlyphVertex(17.5, 10.5),
    ]),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(10, 19.2),
      prism_icons.GlyphVertex(10, 14.5, 0.8),
      prism_icons.GlyphVertex(14, 14.5, 0.8),
      prism_icons.GlyphVertex(14, 19.2),
    ], role: prism_icons.GlyphRole.detail),
  ]);

  static const prism_icons.Glyph accounts =
      prism_icons.Glyph(<prism_icons.GlyphShape>[
    prism_icons.GlyphCircle(12, 8.2, 3.6),
    prism_icons.GlyphPath(
      'M 5 19.2 C 5.6 15.6 8.4 13.8 12 13.8 C 15.6 13.8 18.4 15.6 19 19.2',
    ),
  ]);

  static const prism_icons.Glyph box =
      prism_icons.Glyph(<prism_icons.GlyphShape>[
    prism_icons.GlyphBox(4.2, 5.0, 19.8, 19.0, 2.8),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(4.5, 10.2),
      prism_icons.GlyphVertex(19.5, 10.2),
    ], role: prism_icons.GlyphRole.detail),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(9.6, 14.0),
      prism_icons.GlyphVertex(14.4, 14.0),
    ], role: prism_icons.GlyphRole.detail),
  ]);

  static const prism_icons.Glyph records =
      prism_icons.Glyph(<prism_icons.GlyphShape>[
    prism_icons.GlyphBox(5.0, 4.2, 19.0, 19.8, 2.6),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(8.5, 9.0),
      prism_icons.GlyphVertex(15.5, 9.0),
    ], role: prism_icons.GlyphRole.detail),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(8.5, 12.6),
      prism_icons.GlyphVertex(15.5, 12.6),
    ], role: prism_icons.GlyphRole.detail),
    prism_icons.GlyphPolyline(<prism_icons.GlyphVertex>[
      prism_icons.GlyphVertex(8.5, 16.2),
      prism_icons.GlyphVertex(12.8, 16.2),
    ], role: prism_icons.GlyphRole.detail),
  ]);
}
