import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/main.dart';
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
          {'appearance.text_scale': scenario.scale});
      await tester.pumpWidget(const HoshioriApp());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final tabHit = find.ancestor(
        of: find.text('绑定').hitTestable(),
        matching: find.byType(NavigationDestination),
      );
      expect(tester.getSize(tabHit).height, greaterThanOrEqualTo(48));
      final binding = find.text('绑定').hitTestable();
      final accounts = find.text('账号').hitTestable();
      expect(binding.evaluate().length + accounts.evaluate().length,
          greaterThanOrEqualTo(1));
      await tester
          .tap((binding.evaluate().isNotEmpty ? binding : accounts).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('记录').hitTestable().last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('首页').hitTestable().last);
      await tester.pumpAndSettle();
      expect(find.text('一键签到'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
