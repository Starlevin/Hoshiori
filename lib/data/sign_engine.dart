import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import '../providers/providers.dart';
import 'models.dart';
import 'game_catalog.dart';

class _Mutex {
  Future<void> _last = Future<void>.value();

  Future<T> withLock<T>(Future<T> Function() action) {
    final previous = _last;
    final completer = Completer<void>();
    _last = completer.future;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        completer.complete();
      }
    });
  }
}

T? _firstOrNull<T>(Iterable<T> items) {
  for (final item in items) {
    return item;
  }
  return null;
}

String _uuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class SecureStore {
  SecureStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const Set<String> _forbiddenFields = {
    'password',
    'passwd',
    'pwd',
    'smscode',
    'sms_code',
    'captcha',
    'otp',
  };

  String _key(String id) => 'glasssign_local_$id';

  Future<bool> hasToken(String id) => _storage.containsKey(key: _key(id));

  Future<void> saveToken(String id, String token) =>
      _storage.write(key: _key(id), value: token);

  Future<String?> readToken(String id) async {
    try {
      return await _storage.read(key: _key(id));
    } on PlatformException {
      await clearToken(id);
      return null;
    }
  }

  Future<void> clearToken(String id) => _storage.delete(key: _key(id));

  Future<void> save(String id, Map<String, dynamic> c) async {
    if (jsonEncode(c).length > 65536) {
      throw ArgumentError('授权数据过大');
    }
    _checkFields(c);
    final copy = Map<String, dynamic>.from(c)..remove('_accessToken');
    await saveToken(id, jsonEncode(copy));
  }

  void _checkFields(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        if (_forbiddenFields.contains(entry.key.toString().toLowerCase())) {
          throw ArgumentError('不接受密码或验证码');
        }
        _checkFields(entry.value);
      }
    } else if (value is List) {
      for (final item in value) {
        _checkFields(item);
      }
    }
  }

  Future<Map<String, dynamic>> read(String id) async {
    final raw = await readToken(id);
    if (raw == null) {
      throw SignError('auth', '本机授权缺失或密钥失效，请重新导入');
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      await clearToken(id);
      throw SignError('auth', '本机授权缺失或密钥失效，请重新导入');
    }
  }

  Future<void> delete(String id) => clearToken(id);
}

class PendingBinding {
  const PendingBinding(
    this.accountId,
    this.replacesAccountId,
    this.rolesVerified, [
    this.availableGameIds = const [],
  ]);

  final String accountId;
  final String? replacesAccountId;
  final bool rolesVerified;
  final List<String> availableGameIds;
}

class SignRepository {
  SignRepository();

  Future<Database>? _dbFuture;

  Future<Database> get _db => _dbFuture ??= _open();

  static DateTime _beijingNow() =>
      DateTime.now().toUtc().add(const Duration(hours: 8));

  static String day() {
    final t = _beijingNow();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}';
  }

  static String now() {
    final t = _beijingNow();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}'
        'T${two(t.hour)}:${two(t.minute)}:${two(t.second)}+08:00';
  }

  Future<Database> _open() async {
    final path = '${await getDatabasesPath()}/hoshiori.db';
    return openDatabase(
      path,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute(
            'CREATE TABLE accounts(id TEXT PRIMARY KEY, created TEXT NOT NULL, data TEXT NOT NULL)');
        await db.execute(
            'CREATE TABLE records(day TEXT NOT NULL, account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, '
            'target TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(day,account,target))');
        await db.execute(
            'CREATE TABLE pending_bindings(account TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE, '
            "replaces_account TEXT UNIQUE REFERENCES accounts(id) ON DELETE RESTRICT, "
            "roles_verified INTEGER NOT NULL DEFAULT 0, available_games TEXT NOT NULL DEFAULT '')");
        await db.execute(
            'CREATE TABLE retired_credentials(account TEXT PRIMARY KEY)');
      },
    );
  }

  Map<String, dynamic> _decode(Object? text) =>
      jsonDecode(text as String) as Map<String, dynamic>;

  Future<Map<String, dynamic>?> _accountData(
      DatabaseExecutor db, String id) async {
    final rows = await db.query('accounts',
        columns: ['data'], where: 'id=?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return _decode(rows.first['data']);
  }

  Future<void> _putAccountData(
      DatabaseExecutor db, String id, Map<String, dynamic> data) async {
    await db.update('accounts', {'data': jsonEncode(data)},
        where: 'id=?', whereArgs: [id]);
  }

  Future<String> add(String provider, String nickname,
      {String? id, String gameId = '', List<String>? gameIds}) async {
    return _add(await _db, provider, nickname,
        id: id, gameId: gameId, gameIds: gameIds);
  }

  Future<String> _add(DatabaseExecutor db, String provider, String nickname,
      {String? id, String gameId = '', List<String>? gameIds}) async {
    if (!const {'miyoushe', 'skland', 'tagged', 'kurobbs'}.contains(provider)) {
      throw ArgumentError('平台尚未支持');
    }
    final ids = gameIds ?? (gameId.isEmpty ? <String>[] : <String>[gameId]);
    for (final g in ids) {
      if (GameCatalog.find(g)?.provider != provider) {
        throw ArgumentError('游戏与平台不匹配');
      }
    }
    final accountId = id ?? _uuid();
    final distinct = ids.toSet().toList();
    final data = <String, dynamic>{
      'provider': provider,
      'nickname': nickname.length <= 40 ? nickname : nickname.substring(0, 40),
      'enabled': true,
      'auth': 'unknown',
      'authMessage': '',
      'verified': '',
      'game': distinct.length == 1 ? distinct.first : '',
      'games': distinct,
    };
    await db.insert(
      'accounts',
      {'id': accountId, 'created': now(), 'data': jsonEncode(data)},
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    return accountId;
  }

  Future<List<Account>> accounts() async => _accounts(await _db);

  Future<List<Account>> _accounts(DatabaseExecutor db) async {
    final pending =
        (await _pendingBindings(db)).map((it) => it.accountId).toSet();
    final rows = await db.query('accounts', orderBy: 'created');
    return rows.map((row) {
      final id = row['id'] as String;
      final d = _decode(row['data']);
      final games = ((d['games'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
      return Account(
        id: id,
        provider: d['provider'] as String,
        nickname: d['nickname'] as String,
        enabled: (d['enabled'] as bool?) ?? false,
        createdAt: row['created'] as String,
        authState: (d['auth'] as String?) ?? 'unknown',
        authMessage: (d['authMessage'] as String?) ?? '',
        lastVerifiedAt: (d['verified'] as String?) ?? '',
        bindingPending: pending.contains(id),
        gameId: (d['game'] as String?) ?? '',
        gameIds: games,
      );
    }).toList();
  }

  Future<void> enabled(String id, bool value) async {
    final db = await _db;
    await db.transaction((txn) => _enabled(txn, id, value));
  }

  Future<void> _enabled(DatabaseExecutor db, String id, bool value) async {
    final d = await _accountData(db, id);
    if (d == null) return;
    if (value) {
      if (d['auth'] == 'pending') return;
      final pending = await db.query('pending_bindings',
          where: 'account=?', whereArgs: [id], limit: 1);
      if (pending.isNotEmpty) return;
    }
    d['enabled'] = value;
    await _putAccountData(db, id, d);
  }

  Future<void> auth(String id, String state, String message) async {
    await _auth(await _db, id, state, message);
  }

  Future<void> _auth(
      DatabaseExecutor db, String id, String state, String message) async {
    final d = await _accountData(db, id);
    if (d == null) return;
    d['auth'] = state;
    d['authMessage'] = message;
    d['verified'] = now();
    await _putAccountData(db, id, d);
  }

  Future<void> delete(String id) async {
    final db = await _db;
    await db.delete('accounts', where: 'id=?', whereArgs: [id]);
  }

  Future<void> createPending(
      String provider, String nickname, String id, String? replaces,
      {String gameId = '', List<String>? gameIds}) async {
    final db = await _db;
    await db.transaction((txn) async {
      if (replaces != null) {
        final all = await _accounts(txn);
        final original = _firstOrNull(all.where((it) => it.id == replaces));
        if (original == null ||
            original.provider != provider ||
            original.authState == 'pending' ||
            original.bindingPending) {
          throw ArgumentError('原账号不存在或尚未完成绑定');
        }
        final pending = await _pendingBindings(txn);
        if (pending.any((it) => it.replacesAccountId == replaces)) {
          throw StateError('请先处理上次待确认授权');
        }
      }
      await _add(txn, provider, nickname,
          id: id, gameId: gameId, gameIds: gameIds);
      await _enabled(txn, id, false);
      await _auth(txn, id, 'pending', '正在读取角色，确认前不会执行签到');
      await txn.insert(
        'pending_bindings',
        {'account': id, 'replaces_account': replaces},
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    });
  }

  Future<List<PendingBinding>> pendingBindings() async =>
      _pendingBindings(await _db);

  Future<List<PendingBinding>> _pendingBindings(DatabaseExecutor db) async {
    final rows = await db.query('pending_bindings', columns: [
      'account',
      'replaces_account',
      'roles_verified',
      'available_games'
    ]);
    return rows.map((row) {
      return PendingBinding(
        row['account'] as String,
        row['replaces_account'] as String?,
        (row['roles_verified'] as int) == 1,
        (row['available_games'] as String)
            .split(',')
            .where((it) => it.isNotEmpty)
            .toList(),
      );
    }).toList();
  }

  Future<PendingBinding?> pendingBinding(String id) async =>
      _pendingBinding(await _db, id);

  Future<PendingBinding?> _pendingBinding(
          DatabaseExecutor db, String id) async =>
      _firstOrNull(
          (await _pendingBindings(db)).where((it) => it.accountId == id));

  Future<void> markPendingRoles(String id, bool verified,
      [List<String> available = const []]) async {
    final db = await _db;
    await db.update(
      'pending_bindings',
      {
        'roles_verified': verified ? 1 : 0,
        'available_games': verified ? available.toSet().join(',') : '',
      },
      where: 'account=?',
      whereArgs: [id],
    );
  }

  Future<void> setGames(String id, List<String> ids) async {
    final db = await _db;
    final a = (await _accounts(db)).firstWhere((it) => it.id == id);
    if (ids.isEmpty ||
        ids.any((it) => GameCatalog.find(it)?.provider != a.provider)) {
      throw ArgumentError('请至少选择一个同账号体系的游戏');
    }
    final distinct = ids.toSet().toList();
    final d = await _accountData(db, id);
    if (d == null) return;
    d['game'] = distinct.length == 1 ? distinct.first : '';
    d['games'] = distinct;
    await _putAccountData(db, id, d);
  }

  Future<void> validatePendingGames(String id, List<String> ids) async {
    final p = await pendingBinding(id);
    if (p == null ||
        !p.rolesVerified ||
        ids.isEmpty ||
        ids.any((it) => !p.availableGameIds.contains(it))) {
      throw StateError('请选择已经读取到角色的游戏');
    }
  }

  Future<void> acknowledgeSigned(
      String day, String account, SignTarget target) async {
    final db = await _db;
    final rows = await db.query('records',
        columns: ['data'],
        where: 'day=? AND account=? AND target=?',
        whereArgs: [day, account, target.id]);
    if (rows.isEmpty) return;
    final d = _decode(rows.first['data']);
    final status = d['status'] as String;
    if (status != 'success' && status != 'already') return;
    d['status'] = 'already';
    d['message'] = '已签到；本机已有当天成功记录，未重复提交';
    d['updated'] = now();
    await db.update('records', {'data': jsonEncode(d)},
        where: 'day=? AND account=? AND target=?',
        whereArgs: [day, account, target.id]);
  }

  /// Keeps the original account id/history and its paused/enabled preference on renewal.
  Future<String> commitPending(String id) async {
    final db = await _db;
    return db.transaction((txn) async {
      final pending = await _pendingBinding(txn, id);
      final all = await _accounts(txn);
      if (pending == null ||
          !pending.rolesVerified ||
          !all.any((it) => it.id == id && it.authState == 'pending')) {
        throw StateError('请先读取并确认角色');
      }
      final destination = pending.replacesAccountId ?? id;
      final source = await _accountData(txn, id);
      final target = await _accountData(txn, destination);
      if (source == null || target == null) {
        throw StateError('请先读取并确认角色');
      }
      target['game'] = source['game'];
      target['games'] = source['games'];
      await _putAccountData(txn, destination, target);
      await _auth(txn, destination, 'valid', '已登录并确认角色；签到结果以官方记录为准');
      // The new session already enumerated roles. Do not unlock uncertain sign submissions.
      await _clearDiscoveryFailure(txn, destination);
      if (pending.replacesAccountId == null) {
        await txn
            .delete('pending_bindings', where: 'account=?', whereArgs: [id]);
        await _enabled(txn, id, true);
      } else {
        await txn.insert('retired_credentials', {'account': id},
            conflictAlgorithm: ConflictAlgorithm.abort);
        await txn.delete('accounts', where: 'id=?', whereArgs: [id]);
      }
      return destination;
    });
  }

  Future<List<String>> retiredCredentials() async {
    final db = await _db;
    final rows = await db.query('retired_credentials', columns: ['account']);
    return rows.map((row) => row['account'] as String).toList();
  }

  Future<void> forgetRetiredCredential(String id) async {
    final db = await _db;
    await db.delete('retired_credentials', where: 'account=?', whereArgs: [id]);
  }

  Future<void> recoverInterrupted() async {
    final db = await _db;
    final rows = await db
        .query('records', columns: ['day', 'account', 'target', 'data']);
    for (final row in rows) {
      final d = _decode(row['data']);
      if (d['status'] != 'running') continue;
      d['status'] = 'needs_action';
      d['message'] = '上次执行中断，结果不确定；请先到官方应用核对';
      await db.update('records', {'data': jsonEncode(d)},
          where: 'day=? AND account=? AND target=?',
          whereArgs: [row['day'], row['account'], row['target']]);
    }
  }

  /// Unique (Beijing date, community account, task type + role) and atomic claim.
  Future<bool> claim(String day, String account, SignTarget target,
      {int? stamp}) async {
    final db = await _db;
    final effectiveStamp = stamp ?? DateTime.now().millisecondsSinceEpoch;
    return db.transaction((txn) async {
      var attempt = 1;
      final rows = await txn.query('records',
          columns: ['data'],
          where: 'day=? AND account=? AND target=?',
          whereArgs: [day, account, target.id]);
      if (rows.isNotEmpty) {
        final d = _decode(rows.first['data']);
        final status = d['status'] as String;
        attempt = (d['attempts'] as int) + 1;
        final oldStamp = (d['stamp'] as int?) ?? 0;
        final cooldown = status == 'waiting_network' ? 120000 : 1800000;
        if (const {'success', 'already', 'needs_action', 'running'}
                .contains(status) ||
            attempt > 3 ||
            effectiveStamp - oldStamp < cooldown) {
          return false;
        }
      }
      final data = <String, dynamic>{
        'name': target.name,
        'status': 'running',
        'message': '本地正在检查',
        'attempts': attempt,
        'updated': now(),
        'stamp': effectiveStamp,
      };
      await txn.insert(
        'records',
        {
          'day': day,
          'account': account,
          'target': target.id,
          'data': jsonEncode(data),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return true;
    });
  }

  Future<void> finish(
      String day, String account, SignTarget target, SignResult r) async {
    final db = await _db;
    final rows = await db.query('records',
        columns: ['data'],
        where: 'day=? AND account=? AND target=?',
        whereArgs: [day, account, target.id]);
    if (rows.isEmpty) return;
    final d = _decode(rows.first['data']);
    d['status'] = r.status;
    d['message'] = r.message;
    d['updated'] = now();
    await db.update('records', {'data': jsonEncode(d)},
        where: 'day=? AND account=? AND target=?',
        whereArgs: [day, account, target.id]);
  }

  Future<void> clearDiscoveryFailure(String id) async {
    await _clearDiscoveryFailure(await _db, id);
  }

  Future<void> _clearDiscoveryFailure(DatabaseExecutor db, String id) async {
    final rows = await db.query('records',
        columns: ['day', 'account', 'target', 'data'],
        where: "account=? AND day=? AND target='discovery'",
        whereArgs: [id, day()]);
    for (final row in rows) {
      final d = _decode(row['data']);
      if (d['status'] == 'running') continue;
      await db.delete('records',
          where: 'day=? AND account=? AND target=?',
          whereArgs: [row['day'], row['account'], row['target']]);
    }
  }

  Future<List<CheckRecord>> records(String day) async {
    final db = await _db;
    final rows = await db.query('records',
        where: 'day=?', whereArgs: [day], orderBy: 'account, target');
    return rows.map((row) {
      final d = _decode(row['data']);
      return CheckRecord(
        accountId: row['account'] as String,
        targetId: row['target'] as String,
        targetName: d['name'] as String,
        status: d['status'] as String,
        message: d['message'] as String,
        attempts: d['attempts'] as int,
        updatedAt: d['updated'] as String,
      );
    }).toList();
  }

  Future<List<HistoryDay>> history() async {
    final db = await _db;
    final rows = await db.query('records',
        columns: ['day', 'data'], orderBy: 'day DESC');
    final totals = <String, List<int>>{};
    for (final row in rows) {
      final day = row['day'] as String;
      final status = _decode(row['data'])['status'] as String;
      final counts = totals.putIfAbsent(day, () => [0, 0, 0]);
      counts[0] += 1;
      if (status == 'success' || status == 'already') counts[1] += 1;
      if (status == 'failed' ||
          status == 'needs_action' ||
          status == 'waiting_network') counts[2] += 1;
    }
    return totals.entries
        .take(90)
        .map((e) => HistoryDay(
            day: e.key,
            total: e.value[0],
            ok: e.value[1],
            attention: e.value[2]))
        .toList();
  }
}

class RunSummary {
  RunSummary(this.attempted, this.skipped, this.waiting,
      {this.retryPending = false, String? day})
      : day = day ?? SignRepository.day();

  final int attempted;
  final int skipped;
  final bool waiting;
  final bool retryPending;
  final String day;
}

class DiscoverOutcome {
  const DiscoverOutcome(this.roles, this.ok, this.message,
      {this.availableGameIds = const []});

  final List<String> roles;
  final bool ok;
  final String message;
  final List<String> availableGameIds;
}

bool _isBoundRole(SignTarget t) =>
    t.id != 'no-roles' &&
    t.id != 'discovery' &&
    !t.id.startsWith('community|') &&
    !t.id.startsWith('island|');

class LocalSignEngine {
  LocalSignEngine(this.repository, this.credentials,
      [Map<String, ProviderAdapter>? adapters])
      : _adapters = adapters ?? officialAdapters();

  final SignRepository repository;
  final SecureStore credentials;
  final Map<String, ProviderAdapter> _adapters;

  static final _Mutex mutex = _Mutex();

  static Future<String> addAccount(
      SignRepository repository,
      SecureStore credentials,
      String provider,
      String nickname,
      Map<String, dynamic> c,
      {String gameId = '',
      List<String>? gameIds}) {
    return mutex.withLock(() async {
      final id = _uuid();
      final Object scopeTarget =
          (gameIds != null && gameIds.isNotEmpty) ? gameIds : gameId;
      await credentials.save(id, GameCatalog.scope(provider, scopeTarget, c));
      try {
        await repository.add(provider, nickname,
            id: id, gameId: gameId, gameIds: gameIds);
      } catch (e) {
        await credentials.delete(id);
        rethrow;
      }
      return id;
    });
  }

  /// Prevent a check-in from reading credentials while the account is removed.
  static Future<void> removeAccount(
      SignRepository repository, SecureStore credentials, String id) {
    return mutex.withLock(() async {
      final pending = await repository.pendingBindings();
      if (pending.any((binding) => binding.replacesAccountId == id)) {
        throw StateError('该账号还有待确认授权');
      }
      // Clear the credential first. If database deletion fails, retrying is safe;
      // a partially deleted account is not left with a usable orphaned token.
      await credentials.delete(id);
      await repository.delete(id);
    });
  }

  SignResult _failure(Object e) => e is SignError
      ? SignResult(e.status, e.message)
      : SignResult('failed', '本地处理失败，请核对授权或官方记录');

  Future<RunSummary> run({List<String>? ids}) {
    return mutex.withLock(() async {
      // 启动签到前先恢复上次被系统强杀而滞留在 running 的任务，避免永久跳过。
      await repository.recoverInterrupted();
      final day = SignRepository.day();
      var attempted = 0;
      var skipped = 0;
      var waiting = false;
      // A scheduled run, manual click or stale queued job must not activate a pending binding.
      final eligible = (await repository.accounts())
          .where((it) =>
              !it.bindingPending &&
              it.authState != 'pending' &&
              (ids == null ? it.enabled : ids.contains(it.id)))
          .toList();
      for (final account in eligible) {
        final discovery = SignTarget('discovery', '授权与角色检查');
        // Discovery itself is claimed: token renewal is serialized and bounded too.
        if (!await repository.claim(day, account.id, discovery)) {
          skipped++;
          continue;
        }
        Map<String, dynamic> c;
        ProviderAdapter adapter;
        List<SignTarget> targets;
        try {
          c = GameCatalog.scope(account.provider, account.gameIds,
              await credentials.read(account.id));
          final resolved = _adapters[account.provider];
          if (resolved == null) throw SignError('config', '平台尚未支持');
          adapter = resolved;
          targets = await adapter.targets(c, () async {
            await credentials.save(account.id, c);
          });
          await credentials.save(account.id, c);
          final bound = targets.any(_isBoundRole);
          await repository.auth(account.id, bound ? 'valid' : 'needs_action',
              bound ? '授权可读取角色；不代表签到成功' : '请在官方应用绑定角色');
          // Remove successful discovery claims; only actual task outcomes appear as success.
          await repository.finish(
              day, account.id, discovery, SignResult('failed', '角色查询完成'));
          await repository.clearDiscoveryFailure(account.id);
        } catch (e) {
          final r = _failure(e);
          await repository.finish(day, account.id, discovery, r);
          await repository.auth(account.id, r.status, r.message);
          waiting = waiting || r.status == 'waiting_network';
          continue;
        }
        final seen = <String>{};
        for (final t in targets.where((t) => seen.add(t.id))) {
          if (!await repository.claim(day, account.id, t)) {
            await repository.acknowledgeSigned(day, account.id, t);
            skipped++;
            continue;
          }
          attempted++;
          SignResult r;
          try {
            r = await adapter.checkin(c, t, () async {
              await credentials.save(account.id, c);
            });
          } catch (e) {
            r = _failure(e);
          }
          await repository.finish(day, account.id, t, r);
          if (r.status == 'needs_action') {
            await repository.auth(account.id, 'needs_action', r.message);
          }
          waiting = waiting || r.status == 'waiting_network';
        }
      }
      final eligibleIds = eligible.map((it) => it.id).toSet();
      final unfinished = (await repository.records(day))
          .where((it) => eligibleIds.contains(it.accountId) && it.attempts < 3)
          .toList();
      return RunSummary(
        attempted,
        skipped,
        waiting || unfinished.any((it) => it.status == 'waiting_network'),
        retryPending: unfinished.any((it) => it.status == 'failed'),
        day: day,
      );
    });
  }

  Future<String> verify(String id) {
    return mutex.withLock(() async {
      final a = _firstOrNull(
          (await repository.accounts()).where((it) => it.id == id));
      if (a == null) return '账号已删除';
      if (a.bindingPending || a.authState == 'pending') {
        return '请先完成角色确认；验证授权不会自动完成绑定';
      }
      try {
        final c = GameCatalog.scope(
            a.provider, a.gameIds, await credentials.read(id));
        final adapter = _adapters[a.provider]!;
        final targets = await adapter.targets(c, () async {
          await credentials.save(id, c);
        });
        await credentials.save(id, c);
        final valid = targets.any(_isBoundRole);
        final message = valid ? '授权可读取角色，尚未验证真实签到' : '授权未发现角色，请到官方应用确认';
        await repository.auth(id, valid ? 'valid' : 'needs_action', message);
        return message;
      } catch (e) {
        final r = _failure(e);
        await repository.auth(id, r.status, r.message);
        return r.message;
      }
    });
  }

  /// Enumerates games using existing authorization, without submitting any check-in.
  Future<DiscoverOutcome> gamesForSelection(String id) {
    return mutex.withLock(() async {
      final a = _firstOrNull(
          (await repository.accounts()).where((it) => it.id == id));
      if (a == null) {
        return const DiscoverOutcome([], false, '账号已删除');
      }
      if (a.bindingPending || a.authState == 'pending') {
        throw StateError('请先确认当前绑定');
      }
      try {
        final c = GameCatalog.scope(a.provider, GameCatalog.idsFor(a.provider),
            await credentials.read(id));
        Future<void> persist() {
          return credentials.save(
              id, GameCatalog.scope(a.provider, a.gameIds, c));
        }

        final adapter = _adapters[a.provider]!;
        final targets = await adapter.targets(c, () => persist());
        await persist();
        final roles = targets.where(_isBoundRole).map((it) => it.name).toList();
        final available = targets
            .map((it) => GameCatalog.gameForTarget(a.provider, it.id))
            .whereType<String>()
            .toSet()
            .toList();
        return DiscoverOutcome(
          roles,
          available.isNotEmpty,
          available.isNotEmpty ? '已读取可绑定游戏；保存前不会改变签到范围' : '未读取到可绑定角色，请检查官方绑定',
          availableGameIds: available,
        );
      } catch (e) {
        final result = _failure(e);
        return DiscoverOutcome(const [], false, result.message);
      }
    });
  }

  /// Read-only role discovery used right after a login. The account stays in state `pending`
  /// until the user confirms the roles, so a captured session alone never counts as a bound account.
  Future<DiscoverOutcome> discover(String id) {
    return mutex.withLock(() async {
      await repository.markPendingRoles(id, false);
      final a = _firstOrNull(
          (await repository.accounts()).where((it) => it.id == id));
      if (a == null) {
        return const DiscoverOutcome([], false, '账号已删除');
      }
      try {
        final c = GameCatalog.scope(
            a.provider, a.gameIds, await credentials.read(id));
        final adapter = _adapters[a.provider]!;
        final targets = await adapter.targets(c, () async {
          await credentials.save(id, c);
        });
        await credentials.save(id, c);
        final roles = targets.where(_isBoundRole).map((it) => it.name).toList();
        final available = targets
            .map((it) => GameCatalog.gameForTarget(a.provider, it.id))
            .whereType<String>()
            .toSet()
            .toList();
        await repository.markPendingRoles(id, roles.isNotEmpty, available);
        final message = roles.isNotEmpty
            ? '已从官方接口读取 ${roles.length} 个角色，请确认'
            : '已登录，但官方接口没有返回已绑定角色';
        await repository.auth(id, 'pending', message);
        return DiscoverOutcome(roles, roles.isNotEmpty, message,
            availableGameIds: available);
      } catch (e) {
        final r = _failure(e);
        await repository.auth(id, r.status, r.message);
        return DiscoverOutcome(const [], false, r.message);
      }
    });
  }
}
