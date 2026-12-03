import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/data/models.dart';
import 'package:hoshiori/data/sign_engine.dart';
import 'package:hoshiori/ui/glass.dart';
import 'package:hoshiori/ui/screens.dart';

final Account exampleAccount = Account(
  id: 'fixture',
  provider: 'skland',
  nickname: '测试',
  enabled: true,
  createdAt: '',
  gameId: 'arknights',
);

class FakeRepository extends SignRepository {
  final List<String> calls;
  final bool hasPendingRenewal;
  bool deleted = false;

  FakeRepository(this.calls, {this.hasPendingRenewal = false});

  @override
  Future<List<Account>> accounts() async =>
      deleted ? <Account>[] : <Account>[exampleAccount];

  @override
  Future<List<CheckRecord>> records(String day) async => <CheckRecord>[];

  @override
  Future<List<PendingBinding>> pendingBindings() async => hasPendingRenewal
      ? <PendingBinding>[const PendingBinding('pending', 'fixture', false)]
      : <PendingBinding>[];

  @override
  Future<void> delete(String id) async {
    calls.add('database:$id');
    deleted = true;
  }
}

class FakeStore extends SecureStore {
  final List<String> calls;
  final bool fail;

  FakeStore(this.calls, {this.fail = false});

  @override
  Future<void> delete(String id) async {
    calls.add('credentials:$id');
    if (fail) throw StateError('unavailable');
  }
}

class FailingEngine extends LocalSignEngine {
  FailingEngine(super.repository, super.credentials);

  @override
  Future<RunSummary> run({List<String>? ids}) async {
    throw StateError('test network error');
  }
}

void main() {
  test('removing an account clears credentials before deleting rows', () async {
    final calls = <String>[];
    final repo = FakeRepository(calls);
    final controller = HomeController(credentials: FakeStore(calls));
    addTearDown(controller.dispose);
    await controller.load(repo);
    expect(await controller.removeAccount(exampleAccount), isTrue);
    expect(calls, ['credentials:fixture', 'database:fixture']);
    expect(controller.accounts, isEmpty);
    expect(controller.lastError, isNull);
  });

  test('credential failure keeps the account and displays the operation error',
      () async {
    final calls = <String>[];
    final repo = FakeRepository(calls);
    final controller =
        HomeController(credentials: FakeStore(calls, fail: true));
    addTearDown(controller.dispose);
    await controller.load(repo);
    expect(await controller.removeAccount(exampleAccount), isFalse);
    expect(calls, ['credentials:fixture']);
    expect(controller.accounts.single.id, 'fixture');
    expect(controller.lastError, contains('未能完成删除'));
  });

  test('pending renewal does not erase the original credentials', () async {
    final calls = <String>[];
    final repo = FakeRepository(calls, hasPendingRenewal: true);
    final controller = HomeController(credentials: FakeStore(calls));
    addTearDown(controller.dispose);
    await controller.load(repo);
    expect(await controller.removeAccount(exampleAccount), isFalse);
    expect(calls, isEmpty);
  });

  test('refresh after a failed check-in does not discard the error', () async {
    final calls = <String>[];
    final repo = FakeRepository(calls);
    final controller = HomeController(
      engine: FailingEngine(repo, FakeStore(calls)),
    );
    addTearDown(controller.dispose);
    await controller.load(repo);
    await controller.checkinAll();
    expect(controller.running, isFalse);
    expect(controller.lastError, contains('一键签到失败'));
  });

  testWidgets('turning off blur removes all filters on each tab',
      (tester) async {
    final controller = HomeController()..glassStrength = GlassStrength.none;
    addTearDown(controller.dispose);
    for (final page in <Widget>[
      HomeScreen(controller: controller, dockInset: 112),
      AccountsScreen(controller: controller, onAddLogin: () {}, dockInset: 112),
      RecordsScreen(controller: controller, dockInset: 112),
    ]) {
      await tester.pumpWidget(MaterialApp(home: page));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('home does not claim that background sign-in is enabled',
      (tester) async {
    final controller = HomeController();
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: HomeScreen(controller: controller)));
    expect(find.text('自动签到尚未启用，目前可手动签到'), findsOneWidget);
  });

  test('surface strength follows the original tint progression', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    expect(GlassStrength.none.surfaceColor(scheme), scheme.surface);
    expect(GlassStrength.standard.surfaceColor(scheme),
        Color.lerp(scheme.surface, scheme.primary, 0.035));
    expect(GlassStrength.ultra.surfaceColor(scheme),
        Color.lerp(scheme.surface, scheme.primary, 0.085));
  });

  testWidgets(
      'pure black has no background blobs and only applies in dark mode',
      (tester) async {
    final blobs = find.byWidgetPredicate((widget) =>
        widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        (widget.decoration as BoxDecoration).gradient is RadialGradient);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: const GlassBackground(pureBlack: true, child: SizedBox()),
    ));
    expect(blobs, findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == Colors.black,
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.light(),
      home: const GlassBackground(pureBlack: true, child: SizedBox()),
    ));
    await tester.pumpAndSettle();
    expect(blobs, findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == Colors.black,
      ),
      findsNothing,
    );
  });
}
