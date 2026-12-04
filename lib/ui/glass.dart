import 'package:flutter/material.dart';
import 'package:liquiglass/liquiglass.dart' as liquiglass;

/// The three levels of the original Android build. They change the tint and
/// border of a surface only; they never add a backdrop blur.
enum GlassStrength { none, standard, ultra }

extension GlassStrengthStyle on GlassStrength {
  /// How far the surface is pulled towards the primary colour. These are the
  /// same restrained values the Android `GlassCard` uses (0 / .035 / .085).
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
        return scheme.primary.withOpacity(0.4);
      case GlassStrength.standard:
        return scheme.outlineVariant;
      case GlassStrength.none:
        return scheme.outlineVariant.withOpacity(0.65);
    }
  }
}

/// Flat Material surface: one tinted fill, one hairline border, no blur,
/// shader or glow. Keeping every card this quiet is what makes the few
/// floating layers in the app read as layers at all.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.strength = GlassStrength.standard,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 20,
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

    return Material(
      color: strength.surfaceColor(scheme),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: strength.borderColor(scheme)),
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
    // A chip sits on a card that is already tinted, so it carries its own
    // colour at low opacity instead of stacking another surface on top.
    final double opacity = strength == GlassStrength.none ? 0.12 : 0.10;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withOpacity(opacity),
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

/// The single strong action on the home page: a filled primary surface with a
/// title, a caption and an arrow, matching the Android build. It is a solid
/// fill rather than a translucent card so it keeps its emphasis in every theme.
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
    final Color background = active
        ? scheme.primary
        : scheme.surfaceContainerHighest;
    final Color foreground = active
        ? scheme.onPrimary
        : scheme.onSurfaceVariant;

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
                          color: foreground.withOpacity(0.8),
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

/// Flat window background. The Android build deliberately avoids a full-window
/// offscreen layer, gradients and animation; pure black stays truly black.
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
    final Color background = useBlack
        ? Colors.black
        : theme.scaffoldBackgroundColor;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: background),
        child,
      ],
    );
  }
}

/// Height of the Material navigation bar itself, before the bottom safe area.
/// The shell uses it to reserve the matching scroll inset while the bar floats
/// over the content.
const double liquidGlassNavigationHeight = 80;

/// Whether an interface layer may paint a live refraction surface.
///
/// Standard and enhanced use live refraction. It needs a non-black
/// backdrop to refract, must stay a solid readable bar under high contrast, and
/// only Impeller on Android/iOS can run the shader. Everything else keeps the
/// plain, calibrated bar. [shaderSupported] is injectable for tests; production
/// callers leave it null.
bool useLiquidGlassNavigation({
  required GlassStrength strength,
  required bool pureBlackActive,
  required bool highContrast,
  bool? shaderSupported,
}) {
  if (strength == GlassStrength.none) {
    return false;
  }
  if (pureBlackActive) {
    return false;
  }
  if (highContrast) {
    return false;
  }
  return shaderSupported ?? liquiglass.LiquidGlass.isSupported;
}

/// The bottom navigation bar with an optional liquid-glass backdrop.
///
/// The [NavigationBar] stays a real [NavigationBar] in both modes, so position,
/// labels, hit targets, indicator and safe area are unchanged. With [glass] the
/// bar paints transparent over a [liquiglass.GlassSurface] that refracts the
/// scrolling content behind it; without it the bar is the same solid surface
/// the app has always used. The caller decides when [glass] is allowed via
/// [useLiquidGlassNavigation].
class LiquidGlassNavigationBar extends StatelessWidget {
  const LiquidGlassNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.glass = false,
    this.dark = false,
    this.tint,
    this.strength = GlassStrength.standard,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;
  final bool glass;
  final bool dark;
  final Color? tint;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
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
      radius: 18,
      strength: strength,
      tint: tint,
      child: bar,
    );
  }
}

/// Shared renderer for the layers that actually sit over content. Static list
/// cards keep their opaque material; a screen does not allocate a shader per row.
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
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final bool enhanced = strength == GlassStrength.ultra;
    final BorderRadius border = BorderRadius.circular(radius);
    final Color glint = Colors.white.withValues(
      alpha: dark ? (enhanced ? 0.40 : 0.26) : (enhanced ? 0.86 : 0.66),
    );
    return liquiglass.GlassSurface(
      radius: radius,
      dark: dark,
      tint: tint,
      // Lower tint leaves more of the moving content visible in enhanced mode.
      tintAmount: enhanced ? (dark ? 42 : 38) : (dark ? 64 : 59),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: border,
                  border: Border.all(color: glint, width: 0.75),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
