import 'dart:convert';

class Account {
  final String id;
  final String provider;
  final String nickname;
  final bool enabled;
  final String createdAt;
  final String authState;
  final String authMessage;
  final String lastVerifiedAt;
  final bool bindingPending;
  final String gameId;
  final List<String> gameIds;

  Account({
    required this.id,
    required this.provider,
    required this.nickname,
    required this.enabled,
    required this.createdAt,
    this.authState = 'unknown',
    this.authMessage = '',
    this.lastVerifiedAt = '',
    this.bindingPending = false,
    this.gameId = '',
    List<String>? gameIds,
  }) : gameIds = gameIds ??
            (gameId.isEmpty ? const <String>[] : <String>[gameId]);

  factory Account.fromJson(Map<String, dynamic> json) {
    final authState = _optString(json, 'auth_state');
    final gameId = _optString(json, 'game_id');
    final rawIds = json['game_ids'];
    List<String>? gameIds;
    if (rawIds is List) {
      gameIds = rawIds.map((e) => e?.toString() ?? '').toList();
    }
    return Account(
      id: _optString(json, 'id'),
      provider: _optString(json, 'provider'),
      nickname: _optString(json, 'nickname'),
      enabled: _optBool(json, 'enabled', true),
      createdAt: _optString(json, 'created_at'),
      authState: authState.trim().isEmpty ? 'unknown' : authState,
      authMessage: _optString(json, 'auth_message'),
      lastVerifiedAt: _optString(json, 'last_verified_at'),
      bindingPending: _optBool(json, 'binding_pending'),
      gameId: gameId,
      gameIds: gameIds,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'provider': provider,
        'nickname': nickname,
        'enabled': enabled,
        'created_at': createdAt,
        'auth_state': authState,
        'auth_message': authMessage,
        'last_verified_at': lastVerifiedAt,
        'binding_pending': bindingPending,
        'game_id': gameId,
        'game_ids': gameIds,
      };
}

/// Result of the read-only authorization probe. Never claims a sign-in happened.
class AuthorizationCheck {
  final String state;
  final String message;
  final List<String> targets;
  final String checkedAt;

  const AuthorizationCheck({
    required this.state,
    required this.message,
    required this.targets,
    required this.checkedAt,
  });

  factory AuthorizationCheck.fromJson(Map<String, dynamic> json) =>
      parseAuthorizationCheck(json);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'state': state,
        'message': message,
        'targets': targets,
        'checked_at': checkedAt,
      };
}

class CheckRecord {
  final String accountId;
  final String targetId;
  final String targetName;
  final String status;
  final String message;
  final int attempts;
  final String updatedAt;

  const CheckRecord({
    required this.accountId,
    required this.targetId,
    required this.targetName,
    required this.status,
    required this.message,
    required this.attempts,
    required this.updatedAt,
  });

  factory CheckRecord.fromJson(Map<String, dynamic> json) => parseRecord(json);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'target_id': targetId,
        'target_name': targetName,
        'status': status,
        'message': message,
        'attempts': attempts,
        'updated_at': updatedAt,
      };
}

class Overview {
  final String date;
  final String serverTime;
  final String version;
  final String runTime;
  final String nextRunAt;
  final List<Account> accounts;
  final List<CheckRecord> records;
  final Map<String, int> summary;
  final bool engineRunning;
  final String? lastFinishedAt;
  final String? lastTrigger;

  const Overview({
    required this.date,
    required this.serverTime,
    required this.version,
    required this.runTime,
    required this.nextRunAt,
    required this.accounts,
    required this.records,
    required this.summary,
    required this.engineRunning,
    this.lastFinishedAt,
    this.lastTrigger,
  });

  factory Overview.fromJson(Map<String, dynamic> json) => parseOverview(json);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'date': date,
        'server_time': serverTime,
        'version': version,
        'run_time': runTime,
        'next_run_at': nextRunAt,
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'records': records.map((r) => r.toJson()).toList(),
        'summary': summary,
        'engine': <String, dynamic>{
          'running': engineRunning,
          if (lastFinishedAt != null || lastTrigger != null)
            'last': <String, dynamic>{
              if (lastFinishedAt != null) 'finished_at': lastFinishedAt,
              if (lastTrigger != null) 'trigger': lastTrigger,
            },
        },
      };
}

class JobSnapshot {
  final String id;
  final String state;
  final String? error;
  final int attempted;
  final int skipped;
  final bool busy;
  final int durationMs;

  const JobSnapshot({
    required this.id,
    required this.state,
    this.error,
    required this.attempted,
    required this.skipped,
    required this.busy,
    required this.durationMs,
  });

  factory JobSnapshot.fromJson(Map<String, dynamic> json) => parseJob(json);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'state': state,
        if (error != null) 'error': error,
        'result': <String, dynamic>{
          'attempted': attempted,
          'skipped': skipped,
          'busy': busy,
          'duration_ms': durationMs,
        },
      };
}

class HistoryDay {
  final String day;
  final int total;
  final int ok;
  final int attention;

  const HistoryDay({
    required this.day,
    required this.total,
    required this.ok,
    required this.attention,
  });

  factory HistoryDay.fromJson(Map<String, dynamic> json) => HistoryDay(
        day: _optString(json, 'day'),
        total: _optInt(json, 'total'),
        ok: _optInt(json, 'ok'),
        attention: _optInt(json, 'attention'),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'day': day,
        'total': total,
        'ok': ok,
        'attention': attention,
      };
}

class DayRecords {
  final String day;
  final List<CheckRecord> records;
  final Map<String, int> summary;

  const DayRecords({
    required this.day,
    required this.records,
    required this.summary,
  });

  factory DayRecords.fromJson(Map<String, dynamic> json) =>
      parseDayRecords(json);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'day': day,
        'records': records.map((r) => r.toJson()).toList(),
        'summary': summary,
      };
}

class AppMessage {
  final String text;
  final bool error;
  final int at;

  AppMessage({
    required this.text,
    this.error = false,
    int? at,
  }) : at = at ?? DateTime.now().millisecondsSinceEpoch;

  factory AppMessage.fromJson(Map<String, dynamic> json) => AppMessage(
        text: _optString(json, 'text'),
        error: _optBool(json, 'error'),
        at: _optInt(json, 'at', DateTime.now().millisecondsSinceEpoch),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'text': text,
        'error': error,
        'at': at,
      };
}

class CloudException implements Exception {
  final String message;
  final int statusCode;

  const CloudException(this.message, {this.statusCode = 0});

  factory CloudException.fromJson(Map<String, dynamic> json) => CloudException(
        _optString(json, 'message'),
        statusCode: _optInt(json, 'status_code'),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'message': message,
        'status_code': statusCode,
      };

  @override
  String toString() => 'CloudException(statusCode: $statusCode): $message';
}

Map<String, dynamic>? _obj(Map<String, dynamic>? json, String key) {
  final value = json?[key];
  if (value is Map) return value.cast<String, dynamic>();
  return null;
}

List<Map<String, dynamic>> _objects(Object? array) {
  if (array is! List) return const <Map<String, dynamic>>[];
  return array
      .whereType<Map>()
      .map((e) => e.cast<String, dynamic>())
      .toList();
}

String _optString(Map<String, dynamic>? json, String key,
    [String fallback = '']) {
  final value = json?[key];
  if (value == null) return fallback;
  return value.toString();
}

int _optInt(Map<String, dynamic>? json, String key, [int fallback = 0]) {
  final value = json?[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return num.tryParse(value)?.toInt() ?? fallback;
  return fallback;
}

bool _optBool(Map<String, dynamic>? json, String key, [bool fallback = false]) {
  final value = json?[key];
  if (value is bool) return value;
  if (value is String) {
    if (value.toLowerCase() == 'true') return true;
    if (value.toLowerCase() == 'false') return false;
  }
  return fallback;
}

String? _nonBlank(String value) => value.trim().isEmpty ? null : value;

CheckRecord parseRecord(Map<String, dynamic> json) {
  final targetName = _optString(json, 'target_name');
  return CheckRecord(
    accountId: _optString(json, 'account_id'),
    targetId: _optString(json, 'target_id'),
    targetName: targetName.trim().isEmpty ? '签到任务' : targetName,
    status: _optString(json, 'status', 'failed'),
    message: _optString(json, 'message'),
    attempts: _optInt(json, 'attempts', 1),
    updatedAt: _optString(json, 'updated_at'),
  );
}

List<CheckRecord> parseRecords(Object? array) =>
    _objects(array).map(parseRecord).toList();

Map<String, int> parseSummary(Map<String, dynamic>? json) {
  final result = <String, int>{};
  if (json == null) return result;
  for (final key in json.keys) {
    result[key] = _optInt(json, key);
  }
  return result;
}

Overview parseOverview(Map<String, dynamic> json) {
  final engine = _obj(json, 'engine');
  final last = _obj(engine, 'last');
  return Overview(
    date: _optString(json, 'date'),
    serverTime: _optString(json, 'server_time'),
    version: _optString(json, 'version', '0.3.0'),
    runTime: _optString(json, 'run_time', '08:10'),
    nextRunAt: _optString(json, 'next_run_at'),
    accounts: _objects(json['accounts']).map(Account.fromJson).toList(),
    records: parseRecords(json['records']),
    summary: parseSummary(_obj(json, 'summary')),
    engineRunning: _optBool(engine, 'running'),
    lastFinishedAt: last == null ? null : _nonBlank(_optString(last, 'finished_at')),
    lastTrigger: last == null ? null : _nonBlank(_optString(last, 'trigger')),
  );
}

JobSnapshot parseJob(Map<String, dynamic> json) {
  final result = _obj(json, 'result');
  return JobSnapshot(
    id: _optString(json, 'id'),
    state: _optString(json, 'state', 'queued'),
    error: _nonBlank(_optString(json, 'error')),
    attempted: _optInt(result, 'attempted'),
    skipped: _optInt(result, 'skipped'),
    busy: _optBool(result, 'busy'),
    durationMs: _optInt(result, 'duration_ms'),
  );
}

AuthorizationCheck parseAuthorizationCheck(Map<String, dynamic> json) {
  final names = <String>[];
  final targets = json['targets'];
  if (targets is List) {
    for (final element in targets) {
      names.add(element?.toString() ?? '');
    }
  }
  final state = _optString(json, 'state');
  return AuthorizationCheck(
    state: state.trim().isEmpty ? 'unknown' : state,
    message: _optString(json, 'message'),
    targets: names,
    checkedAt: _optString(json, 'checked_at'),
  );
}

List<HistoryDay> parseHistory(Map<String, dynamic> json) =>
    _objects(json['days']).map(HistoryDay.fromJson).toList();

DayRecords parseDayRecords(Map<String, dynamic> json) => DayRecords(
      day: _optString(json, 'day'),
      records: parseRecords(json['records']),
      summary: parseSummary(_obj(json, 'summary')),
    );

Map<String, dynamic> decodeJsonObject(String source) {
  final decoded = jsonDecode(source);
  if (decoded is Map) return decoded.cast<String, dynamic>();
  throw const FormatException('Expected a JSON object');
}

List<dynamic> decodeJsonArray(String source) {
  final decoded = jsonDecode(source);
  if (decoded is List) return decoded;
  throw const FormatException('Expected a JSON array');
}
