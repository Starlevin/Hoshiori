import 'dart:ui' show FragmentProgram;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/ui/glass.dart';
import 'package:liquiglass/liquiglass.dart';

void main() {
  test('glass respects material setting, contrast, and GPU support', () {
    bool enabled(
      GlassStrength strength, {
      bool black = false,
      bool contrast = false,
      bool gpu = true,
    }) => useLiquidGlassNavigation(
      strength: strength,
      pureBlackActive: black,
      highContrast: contrast,
      shaderSupported: gpu,
    );
    expect(enabled(GlassStrength.ultra), isTrue);
    expect(enabled(GlassStrength.standard), isTrue);
    expect(enabled(GlassStrength.standard, gpu: false), isFalse);
    expect(enabled(GlassStrength.none), isFalse);
    expect(enabled(GlassStrength.ultra, black: true), isFalse);
    expect(enabled(GlassStrength.ultra, contrast: true), isFalse);
    expect(enabled(GlassStrength.ultra, gpu: false), isFalse);
  });

  testWidgets('ordinary navigation is solid and remains tappable', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: LiquidGlassNavigationBar(
            selectedIndex: 0,
            onDestinationSelected: (value) => selected = value,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home), label: '首页'),
              NavigationDestination(icon: Icon(Icons.link), label: '绑定'),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(GlassSurface), findsNothing);
    await tester.tap(find.text('绑定'));
    expect(selected, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the packaged fragment shader compiles and can be loaded', (
    tester,
  ) async {
    final program = await tester.runAsync(
      () => FragmentProgram.fromAsset(
        'packages/liquiglass/shaders/liquid_glass.frag',
      ),
    );
    expect(program, isNotNull);
  });
}
