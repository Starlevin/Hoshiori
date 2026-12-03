import 'dart:ui';

import 'package:flutter/material.dart';

enum GlassStrength { none, standard, ultra }

extension _GlassStrengthX on GlassStrength {
  double get blurSigma => this == GlassStrength.ultra ? 24.0 : 14.0;
  double get surfaceAlpha => this == GlassStrength.ultra ? 0.52 : 0.66;
}

class _GlassBorderPainter extends CustomPainter {
  const _GlassBorderPainter({required this.borderRadius});

  final double borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final RRect rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular((borderRadius - 0.5).clamp(0.0, double.infinity)),
    );

    final Paint borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0x59FFFFFF), Color(0x14FFFFFF)],
      ).createShader(rect);
    canvas.drawRRect(rrect, borderPaint);

    final double inset = borderRadius.clamp(0.0, size.width / 2);
    if (size.width > inset * 2 + 4) {
      final Rect highlightRect =
          Rect.fromLTRB(inset, 1.0, size.width - inset, 2.0);
      final Paint highlightPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(
          colors: <Color>[
            Color(0x00FFFFFF),
            Color(0x66FFFFFF),
            Color(0x00FFFFFF),
          ],
        ).createShader(highlightRect);
      canvas.drawLine(
        Offset(inset, 1.5),
        Offset(size.width - inset, 1.5),
        highlightPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_GlassBorderPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius;
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.strength = GlassStrength.standard,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 24,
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

    if (strength == GlassStrength.none) {
      return Material(
        color: scheme.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(padding: padding, child: child),
        ),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: strength.blurSigma,
          sigmaY: strength.blurSigma,
        ),
        child: CustomPaint(
          foregroundPainter: _GlassBorderPainter(borderRadius: borderRadius),
          child: Container(
            color: scheme.surface.withOpacity(strength.surfaceAlpha),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: Padding(padding: padding, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassDockItem {
  const GlassDockItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

class GlassDock extends StatelessWidget {
  const GlassDock({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
    this.strength = GlassStrength.standard,
  });

  final List<GlassDockItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    const BorderRadius radius = BorderRadius.all(Radius.circular(28));

    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < items.length; i++)
            Expanded(
              child: _DockEntry(
                item: items[i],
                selected: i == currentIndex,
                scheme: scheme,
                onTap: () => onTap(i),
              ),
            ),
        ],
      ),
    );

    final Widget bar;
    if (strength == GlassStrength.none) {
      bar = Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: radius,
        ),
        child: row,
      );
    } else {
      bar = BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: strength.blurSigma,
          sigmaY: strength.blurSigma,
        ),
        child: CustomPaint(
          foregroundPainter: const _GlassBorderPainter(borderRadius: 28),
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surface.withOpacity(strength.surfaceAlpha),
              borderRadius: radius,
            ),
            child: row,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: strength == GlassStrength.none
              ? const <BoxShadow>[]
              : <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withOpacity(
                      scheme.brightness == Brightness.dark ? 0.30 : 0.14,
                    ),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: ClipRRect(borderRadius: radius, child: bar),
      ),
    );
  }
}

class _DockEntry extends StatelessWidget {
  const _DockEntry({
    required this.item,
    required this.selected,
    required this.scheme,
    required this.onTap,
  });

  final GlassDockItem item;
  final bool selected;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color foreground =
        selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    final BorderRadius radius = BorderRadius.circular(20);

    return Semantics(
      label: item.label,
      button: true,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: radius,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              child: ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(item.icon, size: 22, color: foreground),
                        const SizedBox(height: 2),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: foreground,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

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
    final ColorScheme scheme = theme.colorScheme;
    final bool useBlack = pureBlack && theme.brightness == Brightness.dark;
    final Color background =
        useBlack ? Colors.black : theme.scaffoldBackgroundColor;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: background),
        if (!useBlack)
          Positioned(
            top: -120,
            left: -80,
            child: _GradientBlob(size: 340, color: scheme.primary),
          ),
        if (!useBlack)
          Positioned(
            bottom: -100,
            right: -60,
            child: _GradientBlob(size: 300, color: scheme.tertiary),
          ),
        child,
      ],
    );
  }
}

class _GradientBlob extends StatelessWidget {
  const _GradientBlob({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[
              color.withOpacity(0.18),
              color.withOpacity(0.0),
            ],
          ),
        ),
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
    const BorderRadius radius = BorderRadius.all(Radius.circular(999));
    final Color accent = color ?? scheme.primary;

    // Chips are usually inside an already blurred card. A second filter
    // adds raster work without improving the appearance of small labels.
    final double opacity = switch (strength) {
      GlassStrength.none => 1.0,
      GlassStrength.standard => 0.76,
      GlassStrength.ultra => 0.64,
    };
    final Color base = scheme.surfaceContainerHigh.withOpacity(opacity);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color == null
            ? base
            : Color.alphaBlend(accent.withOpacity(0.12), base),
        borderRadius: radius,
        border: Border.all(color: scheme.outlineVariant.withOpacity(0.68)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (color != null) ...[
              DecoratedBox(
                decoration:
                    BoxDecoration(color: accent, shape: BoxShape.circle),
                child: const SizedBox(width: 6, height: 6),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              text,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
