import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/main.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final scenario in [
    (size: const Size(320, 740), brightness: Brightness.light, scale: 1.0),
    (size: const Size(320, 740), brightness: Brightness.dark, scale: 1.4),
    (size: const Size(390, 844), brightness: Brightness.dark, scale: 1.0),
  ]) {
    testWidgets(
      'opens each primary tab without overflow at ${scenario.size}, text ${scenario.scale}',
      (tester) async {
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
        tester.platformDispatcher.platformBrightnessTestValue =
            scenario.brightness;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        SharedPreferences.setMockInitialValues(
          {'appearance.text_scale': scenario.scale},
        );
        await tester.pumpWidget(const HoshioriApp());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final dock = find.byType(prism.NavigationDock);
        if (dock.evaluate().isNotEmpty) {
          expect(tester.getSize(dock).height, greaterThanOrEqualTo(48));
        } else {
          final tabHit = find.ancestor(
            of: find.text('绑定').hitTestable(),
            matching: find.byType(NavigationDestination),
          );
          expect(tester.getSize(tabHit).height, greaterThanOrEqualTo(48));
        }

        for (final label in ['绑定', 'Box', '记录', '首页']) {
          await tester.tap(find.text(label).hitTestable().last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(find.text('一键签到'), findsOneWidget);
      },
    );
  }
}
