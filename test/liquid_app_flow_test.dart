import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/main.dart';
import 'package:hoshiori/ui/glass.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'settings switches prism_ui material without breaking narrow-screen navigation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      SharedPreferences.setMockInitialValues({
        'appearance.theme_mode': 'dark',
        'appearance.text_scale': 1.4,
      });
      final bool supported = ui.ImageFilter.isShaderFilterSupported;
      await tester.pumpWidget(const HoshioriApp());
      await tester.pumpAndSettle();
      expect(
        find.byType(prism.NavigationDock),
        findsNWidgets(supported ? 1 : 0),
      );
      await tester.tap(find.byTooltip('外观主题').hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('外观设置'), findsOneWidget);
      if (supported) {
        expect(find.byType(prism.LiquidGlass), findsWidgets);
      }
      final option = find.widgetWithText(SegmentedButton<GlassStrength>, '简洁');
      await tester.scrollUntilVisible(
        option,
        115,
        scrollable: find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('简洁').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(prism.LiquidGlass), findsNothing);
      expect(find.byType(prism.NavigationDock), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'appearance.glass_strength',
        ),
        'none',
      );
      await tester.tap(find.text('完成').hitTestable());
      await tester.pumpAndSettle();
      for (final label in ['绑定', 'Box', '记录', '首页']) {
        await tester.tap(find.text(label).hitTestable().last);
        await tester.pumpAndSettle();
      }
      expect(find.text('一键签到'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
