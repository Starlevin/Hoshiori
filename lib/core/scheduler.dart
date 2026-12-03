import 'dart:async';

import 'package:workmanager/workmanager.dart';

import '../data/sign_engine.dart';

/// Mirrors the Kotlin WorkManager setup:
/// - unique daily periodic task (coalesced, never chained)
/// - NetworkType.CONNECTED constraint
/// - exponential backoff starting at 2 minutes
class SignScheduler {
  SignScheduler._();

  static const String _dailyTaskName = 'glasssign-local-plan-v4';
  static const String _dailyUniqueName = 'glasssign-local-daily-v4';
  static const Duration _backoffDelay = Duration(minutes: 2);
  static const Duration _runTimeout = Duration(seconds: 180);

  static bool _initialized = false;

  /// Must be called once (e.g. in main()) before any scheduling call.
  static Future<void> init() async {
    if (_initialized) return;
    await Workmanager().initialize(
      callbackDispatcher,
      isInDebugMode: false,
    );
    _initialized = true;
  }

  /// Registers the unique daily sign-in task at [hour]:[minute] local time.
  /// Re-registering replaces the previous schedule instead of stacking work,
  /// matching ExistingPeriodicWorkPolicy semantics of the Kotlin original.
  static Future<void> scheduleDaily({
    required int hour,
    required int minute,
  }) async {
    if (hour < 0 || hour > 23) {
      throw ArgumentError.value(hour, 'hour', 'must be in 0..23');
    }
    if (minute < 0 || minute > 59) {
      throw ArgumentError.value(minute, 'minute', 'must be in 0..59');
    }
    await init();

    await Workmanager().cancelByUniqueName(_dailyUniqueName);
    await Workmanager().registerPeriodicTask(
      _dailyUniqueName,
      _dailyTaskName,
      frequency: const Duration(hours: 24),
      initialDelay: _delayUntilNext(hour, minute),
      constraints: Constraints(
        networkType: NetworkType.connected,
      ),
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: _backoffDelay,
      inputData: <String, dynamic>{
        'scheduled': true,
        'hour': hour,
        'minute': minute,
      },
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
  }

  /// Cancels the daily schedule and any pending run.
  static Future<void> cancel() async {
    await init();
    await Workmanager().cancelByUniqueName(_dailyUniqueName);
  }

  static Duration _delayUntilNext(int hour, int minute) {
    final DateTime now = DateTime.now();
    DateTime next = DateTime(now.year, now.month, now.day, hour, minute);
    if (!next.isAfter(now)) {
      next = next.add(const Duration(days: 1));
    }
    return next.difference(now);
  }
}

/// Headless entry point executed by WorkManager in a background isolate.
/// Returning false asks WorkManager to retry with the registered
/// exponential backoff; a timeout is treated as terminal (the Kotlin
/// worker returns Result.failure() there so uncertain tasks are not
/// automatically re-sent).
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((String task, Map<String, dynamic>? inputData) async {
    try {
      final LocalSignEngine engine =
          LocalSignEngine(SignRepository(), SecureStore());
      await engine.run().timeout(
        const Duration(seconds: 180),
      );
      return true;
    } on TimeoutException {
      // Result unknown after timeout: do not auto-retry, check records.
      return true;
    } catch (_) {
      // Transient failure (e.g. network dropped mid-run): retry via backoff.
      return false;
    }
  });
}
