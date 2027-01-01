import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../core/protocol.dart' show Signing;

class SignTarget {
  final String id;
  final String name;
  final String? serverId;

  const SignTarget(this.id, this.name, [this.serverId]);
}

class SignResult {
  final String status;
  final String message;

  const SignResult(this.status, this.message);
}

class SignError implements Exception {
  final String kind;
  final String message;

  SignError(this.kind, this.message);

  String get status {
    switch (kind) {
      case 'auth':
      case 'captcha':
      case 'config':
      case 'uncertain':
        return 'needs_action';
      case 'network':
        return 'waiting_network';
      default:
        return 'failed';
    }
  }

  @override
  String toString() => message;
}

abstract class ProviderAdapter {
  Future<List<SignTarget>> targets(
      Map<String, dynamic> c, Future<void> Function() persist);
  Future<SignResult> checkin(
      Map<String, dynamic> c, SignTarget t, Future<void> Function() persist);
}

void requireFields(Map<String, dynamic> c, List<String> fields) {
  for (final f in fields) {
    if ((c[f]?.toString() ?? '').trim().isEmpty) {
      throw SignError('config', '缺少授权字段，请重新导入本人授权');
    }
  }
}

Map<String, dynamic>? _obj(dynamic value) =>
    value is Map ? value.cast<String, dynamic>() : null;

List<Map<String, dynamic>> rows(Map<String, dynamic>? c, String key) {
  final a = c?[key];
  if (a is! List) return const [];
  return a.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
}

List<String> strings(
    Map<String, dynamic> c, String key, List<String> fallback) {
  if (!c.containsKey(key)) return fallback;
  final a = c[key];
  if (a is! List) throw SignError('config', '游戏或角色选项必须是数组');
  return a.map((e) => e.toString()).toList();
}

int _intOf(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

bool _boolOf(Map<String, dynamic> c, String key, [bool def = false]) {
  final v = c[key];
  if (v is bool) return v;
  if (v is String) {
    if (v.toLowerCase() == 'true') return true;
    if (v.toLowerCase() == 'false') return false;
  }
  return def;
}

String _safeCode(String? code) {
  final trimmed = (code ?? '').trim();
  return RegExp(r'^[A-Za-z0-9_-]{1,12}$').hasMatch(trimmed)
      ? trimmed
      : 'unknown';
}

bool _alreadySignedPhrase(String message) =>
    message.contains('已签到') || message.contains('重复');

SignResult result(
  String code, {
  String ok = '0',
  Set<String> already = const {},
  Set<String> auth = const {},
  Set<String> captcha = const {},
}) {
  if (already.contains(code)) return const SignResult('already', '官方响应确认今日已签');
  if (auth.contains(code)) {
    return const SignResult('needs_action', '授权失效，请在官方应用重新登录后导入');
  }
  if (captcha.contains(code)) {
    return const SignResult('needs_action', '请在官方应用完成人机验证');
  }
  if (code == ok) {
    return const SignResult('success', '官方接口已接受签到，请以官方记录为准');
  }
  return SignResult('failed', '官方响应未确认成功（业务码 ${_safeCode(code)}），请在官方应用核对');
}

List<SignTarget> _distinct(List<SignTarget> items) {
  final seen = <String>{};
  return items.where((t) => seen.add(t.id)).toList();
}

String _uuidV4() {
  final rnd = Random.secure();
  final b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((e) => e.toRadixString(16).padLeft(2, '0')).toList();
  return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-${hex.sublist(10, 16).join()}';
}

/// 将任意秒级 Unix 时间戳按北京时间（UTC+8）转为 YYYY-MM-DD。
String? _beijingDateString(int epochSeconds) {
  if (epochSeconds < 1000000000 || epochSeconds > 9999999999) return null;
  final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000,
          isUtc: true)
      .add(const Duration(hours: 8));
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '${dt.year.toString().padLeft(4, '0')}-$m-$d';
}

String _beijingTodayString() {
  final dt = DateTime.now().toUtc().add(const Duration(hours: 8));
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '${dt.year.toString().padLeft(4, '0')}-$m-$d';
}

abstract class Transport {
  Future<Map<String, dynamic>> call(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    String? body,
    Map<String, String>? form,
  });
}

class DioTransport implements Transport {
  static const _hosts = <String>{
    'api-takumi.mihoyo.com',
    'api-takumi-record.mihoyo.com',
    'act-nap-api.mihoyo.com',
    'zonai.skland.com',
    'bbs-api.tajiduo.com',
    'api.kurobbs.com',
    'user.laohu.com',
  };

  final Dio _dio;

  DioTransport()
      : _dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 20),
          followRedirects: false,
          responseType: ResponseType.bytes,
          validateStatus: (_) => true,
        )) {
    final adapter = _dio.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () {
        final client = HttpClient();
        client.findProxy = (_) => 'DIRECT';
        return client;
      };
    }
  }

  @override
  Future<Map<String, dynamic>> call(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    String? body,
    Map<String, String>? form,
  }) async {
    final parsed = Uri.parse(url);
    if (parsed.scheme != 'https' ||
        !_hosts.contains(parsed.host) ||
        parsed.port != 443 ||
        parsed.userInfo.isNotEmpty) {
      throw SignError('protocol', '已拒绝非官方 HTTPS 地址');
    }
    final endpoint = query.isEmpty
        ? parsed
        : parsed.replace(
            queryParameters: {...parsed.queryParameters, ...query});
    final dynamic payload = form ?? (body ?? '');
    Response<dynamic> reply;
    try {
      reply = await _dio
          .request<dynamic>(
            endpoint.toString(),
            data: method == 'GET' ? null : payload,
            options: Options(
              method: method,
              headers: headers,
              contentType: method == 'GET'
                  ? null
                  : (form != null
                      ? Headers.formUrlEncodedContentType
                      : 'application/json; charset=utf-8'),
            ),
          )
          .timeout(const Duration(seconds: 30));
    } on DioException {
      throw SignError(
          method == 'POST' ? 'uncertain' : 'network',
          method == 'POST'
              ? '提交时连接中断，结果不确定；请先在官方应用核对'
              : '联网失败，等待网络恢复后重试');
    } on TimeoutException {
      throw SignError(
          method == 'POST' ? 'uncertain' : 'network',
          method == 'POST'
              ? '提交时连接中断，结果不确定；请先在官方应用核对'
              : '联网失败，等待网络恢复后重试');
    } on SocketException {
      throw SignError(
          method == 'POST' ? 'uncertain' : 'network',
          method == 'POST'
              ? '提交时连接中断，结果不确定；请先在官方应用核对'
              : '联网失败，等待网络恢复后重试');
    }
    final status = reply.statusCode ?? 0;
    if (status >= 300 && status <= 399) {
      throw SignError('protocol', '社区发生跳转，已停止请求保护凭据');
    }
    if (status == 401) throw SignError('auth', '授权失效，请重新导入');
    if (status == 403 || status == 412) {
      throw SignError('captcha', '需要在官方应用完成人机验证');
    }
    if (status == 429) throw SignError('rate_limit', '请求受限，请稍后核对');
    if (status >= 500 && status <= 599) {
      throw SignError(
          method == 'POST' ? 'uncertain' : 'network',
          method == 'POST'
              ? '提交结果未确认，请先在官方应用核对'
              : '社区暂不可用，等待网络恢复后重试');
    }
    if (status < 200 || status > 299) {
      throw SignError('protocol', '社区接口状态异常（HTTP $status）');
    }
    final raw = reply.data;
    if (raw == null) throw SignError('protocol', '社区返回空响应');
    final bytes = raw is List<int> ? raw : utf8.encode(raw.toString());
    if (bytes.length > 2 * 1024 * 1024) throw SignError('protocol', '社区响应过大');
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw SignError('protocol', '社区响应格式异常');
    }
    if (decoded is! Map<String, dynamic>) {
      throw SignError('protocol', '社区响应格式异常');
    }
    return decoded;
  }
}

class _MysGame {
  final String name;
  final String biz;
  final String act;
  final String base;
  final String path;
  final String signgame;

  const _MysGame(
      this.name, this.biz, this.act, this.base, this.path, this.signgame);
}

class MiyousheAdapter implements ProviderAdapter {
  final Transport http;

  MiyousheAdapter(this.http);

  static const _base = 'https://api-takumi.mihoyo.com';

  static final Map<String, _MysGame> _games = <String, _MysGame>{
    'genshin': const _MysGame(
        '原神', 'hk4e_cn', 'e202311201442471', _base, '/event/luna', 'hk4e'),
    'honkai_sr': const _MysGame(
        '星穹铁道', 'hkrpg_cn', 'e202304121516551', _base, '/event/luna', ''),
    'zzz': const _MysGame('绝区零', 'nap_cn', 'e202406242138391',
        'https://act-nap-api.mihoyo.com', '/event/luna/zzz', 'zzz'),
    'honkai3': const _MysGame(
        '崩坏3', 'bh3_cn', 'e202306201626331', _base, '/event/luna', ''),
  };

  Map<String, String> _headers(Map<String, dynamic> c, _MysGame g) {
    requireFields(c, ['cookie']);
    final h = <String, String>{
      'Cookie': c['cookie'].toString(),
      'DS': Signing.mys(Signing.now(), Signing.nonce(6).toLowerCase()),
      'x-rpc-client_type': '5',
      'x-rpc-app_version': '2.109.0',
      'x-rpc-channel': 'miyousheluodi',
      'x-rpc-device_id': (c['deviceId']?.toString() ??
          '00000000-0000-0000-0000-000000000000'),
      'Origin': 'https://act.mihoyo.com',
      'Referer': 'https://act.mihoyo.com/',
      'User-Agent': 'Mozilla/5.0 (Linux; Android 12) miHoYoBBS/2.109.0',
    };
    if (g.signgame.trim().isNotEmpty) h['x-rpc-signgame'] = g.signgame;
    return h;
  }

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> c,
    _MysGame g,
    String m,
    String url,
    Future<void> Function() persist, {
    Map<String, String> query = const {},
    String? body,
  }) async {
    var r = await http.call(m, url,
        headers: _headers(c, g), query: query, body: body);
    if ((r['retcode']?.toString() ?? '') == '-100') {
      final parts = <String, String>{};
      for (final raw in (c['cookie']?.toString() ?? '').split(';')) {
        final idx = raw.indexOf('=');
        if (idx > 0) {
          parts[raw.substring(0, idx).trim()] = raw.substring(idx + 1).trim();
        }
      }
      final st = (c['stoken']?.toString() ?? parts['stoken'] ?? '').trim();
      final uid = (c['stuid']?.toString() ??
              parts['stuid'] ??
              parts['account_id'] ??
              '')
          .trim();
      final mid = (c['mid']?.toString() ??
              parts['mid'] ??
              parts['account_mid_v2'] ??
              '')
          .trim();
      if (st.isEmpty || uid.isEmpty || (st.startsWith('v2_') && mid.isEmpty)) {
        throw SignError('auth', 'Cookie 已失效，缺少续期授权');
      }
      final cookie =
          'stuid=$uid; stoken=$st${st.startsWith('v2_') ? '; mid=$mid' : ''}';
      final renewal = await http.call(
        'GET',
        '$_base/auth/api/getCookieAccountInfoBySToken',
        headers: {'Cookie': cookie},
      );
      final token = _obj(renewal['data'])?['cookie_token']?.toString() ?? '';
      if ((renewal['retcode']?.toString() ?? '') != '0' ||
          token.trim().isEmpty) {
        throw SignError('auth', 'Cookie 续期失败，请重新登录');
      }
      parts['cookie_token'] = token;
      c['cookie'] = parts.entries.map((e) => '${e.key}=${e.value}').join('; ');
      await persist();
      r = await http.call(m, url,
          headers: _headers(c, g), query: query, body: body);
    }
    return r;
  }

  void _check(Map<String, dynamic> r) {
    final code = r['retcode']?.toString() ?? '';
    switch (code) {
      case '0':
        return;
      case '-100':
        throw SignError('auth', '米游社授权失效');
      case '1034':
        throw SignError('captcha', '请在米游社完成人机验证');
      default:
        throw SignError(
            'protocol', '米游社接口未确认成功（业务码 ${_safeCode(code)}），未重新提交');
    }
  }

  @override
  Future<List<SignTarget>> targets(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    final items = <SignTarget>[];
    for (final gid
        in strings(c, 'games', const ['genshin', 'honkai_sr', 'zzz'])) {
      final g = _games[gid];
      if (g == null) continue;
      final r = await _request(
        c,
        g,
        'GET',
        '$_base/binding/api/getUserGameRolesByCookie',
        persist,
        query: {'game_biz': g.biz},
      );
      _check(r);
      for (final role in rows(_obj(r['data']), 'list')) {
        final uid = role['game_uid']?.toString() ?? '';
        final region = role['region']?.toString() ?? '';
        if (uid.trim().isNotEmpty && region.trim().isNotEmpty) {
          final nick = role['nickname']?.toString() ?? uid;
          items.add(SignTarget('$gid|$uid|$region', '${g.name} · $nick'));
        }
      }
    }
    return items.isEmpty
        ? [const SignTarget('no-roles', '米游社绑定角色')]
        : _distinct(items);
  }

  @override
  Future<SignResult> checkin(Map<String, dynamic> c, SignTarget t,
      Future<void> Function() persist) async {
    final p = t.id.split('|');
    final g = _games[p[0]];
    if (p.length != 3 || g == null) {
      return const SignResult('needs_action', '未发现有效角色，请在官方应用绑定');
    }
    final query = <String, String>{
      'lang': 'zh-cn',
      'act_id': g.act,
      'region': p[2],
      'uid': p[1],
    };
    var r = await _request(
        c, g, 'GET', '${g.base}${g.path}/info', persist,
        query: query);
    _check(r);
    final isSign = _obj(r['data'])?['is_sign'];
    if (isSign is! bool) {
      throw SignError('protocol', '米游社状态响应缺少签到状态，已停止提交');
    }
    if (isSign) return const SignResult('already', '状态接口确认今日已签');
    final body = jsonEncode(<String, dynamic>{
      'act_id': g.act,
      'region': p[2],
      'uid': p[1],
    });
    r = await _request(c, g, 'POST', '${g.base}${g.path}/sign', persist,
        body: body);
    if (_intOf(_obj(r['data'])?['success']) == 1) {
      return const SignResult('needs_action', '请在米游社完成人机验证');
    }
    final outcome = result(
      r['retcode']?.toString() ?? '',
      already: {'-5003'},
      auth: {'-100'},
      captcha: {'1034'},
    );
    if (outcome.status != 'success') return outcome;
    // POST 已被官方接受，仅做一次有界复核；复核异常不得触发重试提交。
    Map<String, dynamic> verify;
    try {
      verify = await _request(
          c, g, 'GET', '${g.base}${g.path}/info', persist,
          query: query);
    } catch (_) {
      return const SignResult(
          'needs_action', '提交已接受，但后续官方状态查询未完成；请先核对，未重新提交');
    }
    final confirmed = (verify['retcode']?.toString() ?? '') == '0' &&
        _obj(verify['data'])?['is_sign'] == true;
    return confirmed
        ? const SignResult('success', '签到成功，官方状态已确认')
        : const SignResult('needs_action', '提交后状态未确认，请在官方应用核对后再操作');
  }
}

class SklandAdapter implements ProviderAdapter {
  final Transport http;

  SklandAdapter(this.http);

  static const _base = 'https://zonai.skland.com/api/v1';

  /// 使用长期 `cred` 刷新短期 `signToken` 并校准服务器时间偏移，修复跨天签到失效问题。
  Future<void> renew(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    requireFields(c, ['cred', 'signToken', 'dId']);
    final cachedDid = c['dId'].toString().trim();
    if (cachedDid.startsWith('{')) {
      String extracted = '';
      try {
        final decoded = jsonDecode(cachedDid);
        if (decoded is Map) {
          extracted = (decoded['id']?.toString() ?? '').trim();
        }
      } catch (_) {
        extracted = '';
      }
      if (extracted.isEmpty) {
        throw SignError('config', '旧版森空岛设备缓存无效，请重新授权；原记录保留');
      }
      c['dId'] = extracted;
    }
    final response = await _call(c, '/auth/refresh', isGet: true);
    final code = response['code']?.toString() ?? '';
    if (code != '0') {
      throw SignError(
          'auth', '森空岛授权续期被拒绝（业务码 ${_safeCode(code)}），请重新登录；原账号与记录保留');
    }
    final token = (_obj(response['data'])?['token']?.toString() ?? '').trim();
    if (token.isEmpty) {
      throw SignError('protocol', '森空岛续期响应缺少签名令牌，已停止后续请求');
    }
    c['signToken'] = token;
    final serverTs = _intOf(response['timestamp']);
    if (serverTs >= 1000000000 && serverTs <= 9999999999) {
      c['timeOffsetSeconds'] =
          serverTs - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    }
    await persist();
  }

  Future<Map<String, dynamic>> _call(
    Map<String, dynamic> c,
    String path, {
    Map<String, dynamic>? body,
    bool endfield = false,
    Map<String, String> extra = const {},
    bool isGet = false,
    Map<String, String> query = const {},
  }) async {
    requireFields(c, ['cred', 'signToken', 'dId']);
    final time = (DateTime.now().millisecondsSinceEpoch ~/ 1000 +
            _intOf(c['timeOffsetSeconds']))
        .toString();
    final ctx = <String, String>{
      'platform': endfield ? '3' : '1',
      'timestamp': time,
      'dId': c['dId'].toString(),
      'vName': endfield ? '1.0.0' : '1.5.1',
    };
    // 签名上下文键顺序与转义必须固定。
    final context =
        '{${ctx.entries.map((e) => '${jsonEncode(e.key)}:${jsonEncode(e.value)}').join(',')}}';
    final text = body == null ? '' : jsonEncode(body);
    String signedData;
    if (isGet && query.isNotEmpty) {
      final qs = Uri(queryParameters: query).query;
      signedData = '/api/v1$path$qs';
    } else {
      signedData = '/api/v1$path$text';
    }
    final headers = <String, String>{
      ...ctx,
      'cred': c['cred'].toString(),
      'sign': Signing.skland(
          signedData, '', time, context, c['signToken'].toString()),
      'User-Agent':
          'Skland/1.5.1 (com.hypergryph.skland; build:100501001; Android 34; ) Okhttp/4.11.0',
      'X-Requested-With': 'com.hypergryph.skland',
      ...extra,
    };
    return http.call(
      isGet ? 'GET' : 'POST',
      '$_base$path',
      headers: headers,
      query: isGet ? query : const {},
      body: isGet ? null : text,
    );
  }

  /// 对明日方舟执行只读签到日历预检查，避免重复提交。
  Future<SignResult> _attendance(Map<String, dynamic> c, SignTarget t) async {
    final parts = t.id.split('|');
    if (parts.length != 3) {
      return const SignResult('needs_action', '明日方舟角色参数无效');
    }
    final response = await _call(
      c,
      '/game/attendance',
      isGet: true,
      query: {'uid': parts[1], 'gameId': parts[2]},
    );
    final code = response['code']?.toString() ?? '';
    final data = _obj(response['data']);
    final recordsRaw = data?['records'];
    if (code != '0' || data == null || recordsRaw is! List) {
      return SignResult(
          'needs_action', '官方签到日历未返回完整记录（业务码 ${_safeCode(code)}）；未重新提交');
    }
    final today = _beijingDateString(_intOf(data['currentTs']));
    if (today == null || today != _beijingTodayString()) {
      return const SignResult('needs_action', '官方签到日期未确认或与手机日期不一致；未重新提交');
    }
    var malformed = false;
    for (final item in recordsRaw) {
      final map = _obj(item);
      final day = _beijingDateString(_intOf(map?['ts']));
      if (day == today) {
        return const SignResult('already', '只读官方签到日历确认今日已签到');
      }
      if (day == null) malformed = true;
    }
    return malformed
        ? const SignResult('needs_action', '官方签到记录格式未确认；未重新提交')
        : const SignResult('pending', '官方签到日历尚无今日记录');
  }

  /// 只读获取森空岛角色绑定列表原始 JSON（供 Box 服务使用）。
  Future<Map<String, dynamic>> fetchBinding(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    await renew(c, persist);
    return _call(c, '/game/player/binding', isGet: true);
  }

  /// 只读获取明日方舟干员 Box（`GET /game/player/info`）。
  Future<Map<String, dynamic>> fetchArknightsInfo(
    Map<String, dynamic> c,
    String uid,
    Future<void> Function() persist,
  ) async {
    await renew(c, persist);
    return _call(c, '/game/player/info', isGet: true, query: {'uid': uid});
  }

  @override
  Future<List<SignTarget>> targets(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    await renew(c, persist);
    final r = await _call(c, '/game/player/binding', isGet: true);
    final code = r['code']?.toString() ?? '';
    if (code != '0') {
      throw SignError('auth', '森空岛授权失效或角色查询失败（业务码 ${_safeCode(code)}）');
    }
    final selected = strings(c, 'games', const ['arknights', 'endfield']);
    final items = <SignTarget>[];
    for (final game in rows(_obj(r['data']), 'list')) {
      final kind = game['appCode']?.toString() ?? '';
      if (!selected.contains(kind)) continue;
      for (final b in rows(game, 'bindingList')) {
        if (kind == 'endfield') {
          var roles = rows(b, 'roles');
          if (roles.isEmpty) {
            final def = _obj(b['defaultRole']);
            roles = def == null ? const [] : [def];
          }
          for (final role in roles) {
            final id = role['roleId']?.toString() ?? '';
            final server = role['serverId']?.toString() ?? '';
            if (id.trim().isNotEmpty && server.trim().isNotEmpty) {
              items.add(SignTarget(
                  'endfield|$id|$server',
                  '终末地 · ${role['nickname']?.toString() ?? id}',
                  server));
            }
          }
        } else if (kind == 'arknights') {
          final uid = b['uid']?.toString() ?? '';
          final gid = b['channelMasterId']?.toString() ?? '';
          if (uid.trim().isNotEmpty && gid.trim().isNotEmpty) {
            items.add(SignTarget('arknights|$uid|$gid',
                '明日方舟 · ${b['nickName']?.toString() ?? uid}', gid));
          }
        }
      }
      if (_boolOf(c, 'communityCheckin', true)) {
        final gid = kind == 'endfield' ? '3' : (kind == 'arknights' ? '1' : '');
        if (gid.isNotEmpty) items.add(SignTarget('island|$gid', '森空岛 · 社区检票'));
      }
    }
    final unique = _distinct(items);
    return unique.isEmpty
        ? [const SignTarget('no-roles', '森空岛绑定角色')]
        : unique;
  }

  @override
  Future<SignResult> checkin(Map<String, dynamic> c, SignTarget t,
      Future<void> Function() persist) async {
    await renew(c, persist);
    final p = t.id.split('|');
    if (p[0] == 'arknights' && p.length == 3) {
      final state = await _attendance(c, t);
      if (state.status != 'pending') return state;
    }
    Map<String, dynamic> r;
    if (p[0] == 'endfield' && p.length == 3) {
      r = await _call(c, '/game/endfield/attendance',
          endfield: true, extra: {'sk-game-role': '3_${p[1]}_${p[2]}'});
    } else if (p[0] == 'arknights' && p.length == 3) {
      r = await _call(c, '/game/attendance',
          body: <String, dynamic>{'uid': p[1], 'gameId': p[2]});
    } else if (p[0] == 'island' && p.length == 2) {
      r = await _call(c, '/score/checkin',
          body: <String, dynamic>{'gameId': p[1]});
    } else {
      return const SignResult('needs_action', '请在森空岛绑定角色');
    }
    final code = r['code']?.toString() ?? '';
    if (code == '10001') {
      final msg = r['message']?.toString() ?? '';
      return _alreadySignedPhrase(msg)
          ? const SignResult('already', '官方提示今日已签')
          : const SignResult('needs_action', '设备授权需核对，请在官方应用处理');
    }
    return result(code, auth: {'10003'}, captcha: {'10002'});
  }
}

class TaggedAdapter implements ProviderAdapter {
  final Transport http;

  TaggedAdapter(this.http);

  static const _base = 'https://bbs-api.tajiduo.com';

  Map<String, String> _headers(Map<String, dynamic> c, String token) =>
      <String, String>{
        'authorization': token,
        'uid': (c['uid']?.toString() ?? '0'),
        'deviceid': (c['deviceId']?.toString() ?? ''),
        'appversion': '1.2.5',
        'platform': 'android',
        'ds': Signing.tagged(Signing.now(), Signing.nonce(8)),
        'User-Agent': 'okhttp/4.12.0',
      };

  Future<String> _token(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    final cached = c['_accessToken']?.toString() ?? '';
    if (cached.trim().isNotEmpty) return cached;
    requireFields(c, ['refreshToken', 'deviceId']);
    final r = await http.call(
      'POST',
      '$_base/usercenter/api/refreshToken',
      headers: {..._headers(c, c['refreshToken'].toString()), 'debug-uid': '3'},
      form: const {},
    );
    if ((r['code']?.toString() ?? '') != '0') {
      throw SignError('auth', '塔吉多续期失败，请重新登录');
    }
    final d = _obj(r['data']);
    if (d == null) throw SignError('protocol', '令牌响应格式异常');
    requireFields(d, ['accessToken', 'refreshToken']);
    c['refreshToken'] = d['refreshToken'].toString();
    c['uid'] = d['uid']?.toString() ?? (c['uid']?.toString() ?? '');
    c['_accessToken'] = d['accessToken'].toString();
    await persist();
    return d['accessToken'].toString();
  }

  @override
  Future<List<SignTarget>> targets(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    final token = await _token(c, persist);
    final items = <SignTarget>[];
    if (_boolOf(c, 'communityCheckin', true)) {
      items.add(const SignTarget('community|1', '塔吉多 · 社区签到'));
    }
    for (final gid
        in strings(c, 'gameIds', [(c['gameId']?.toString() ?? '1289')])) {
      if (gid.trim().isEmpty || !RegExp(r'^[0-9]+$').hasMatch(gid)) continue;
      final configured = strings(c, 'roleIds', const []);
      List<(String, String)> roles;
      if (configured.isNotEmpty) {
        roles = configured.map((e) => (e, e)).toList();
      } else {
        final r = await http.call(
          'GET',
          '$_base/usercenter/api/v2/getGameRoles',
          headers: _headers(c, token),
          query: {'gameId': gid},
        );
        final code = r['code']?.toString() ?? '';
        if (code != '0') {
          final safe = _safeCode(code);
          // 402 不当作 auth 失效处理（遵循 0.8.0 契约）。
          final kind =
              safe == '401' ? 'auth' : (safe == '403' ? 'captcha' : 'protocol');
          throw SignError(kind, '塔吉多角色查询未完成（$safe），请检查授权或官方绑定状态');
        }
        final d = _obj(r['data']);
        var list = rows(d, 'roles');
        if (list.isEmpty) list = rows(d, 'list');
        roles = list
            .map((e) => (
                  e['roleId']?.toString() ?? '',
                  e['roleName']?.toString() ?? (e['nickname']?.toString() ?? ''),
                ))
            .toList();
      }
      for (final (id, name) in roles) {
        if (id.trim().isNotEmpty) {
          items.add(SignTarget('game|$gid|$id', '异环 · $name'));
        }
      }
    }
    if (!items.any((t) => t.id.startsWith('game|'))) {
      items.add(const SignTarget('no-roles', '塔吉多游戏角色'));
    }
    return _distinct(items);
  }

  @override
  Future<SignResult> checkin(Map<String, dynamic> c, SignTarget t,
      Future<void> Function() persist) async {
    final h = _headers(c, await _token(c, persist));
    final p = t.id.split('|');
    if (p[0] == 'community') {
      final r = await http.call('POST', '$_base/apihub/api/signin',
          headers: h, form: {'communityId': '1'});
      return result(r['code']?.toString() ?? '', auth: {'401'}, captcha: {'403'});
    }
    if (p.length != 3 || p[0] != 'game') {
      return const SignResult('needs_action', '未获取到游戏角色，请重新绑定');
    }
    final s = await http.call('GET', '$_base/apihub/awapi/signin/state',
        headers: h, query: {'gameId': p[1]});
    final sCode = s['code']?.toString() ?? '';
    if (sCode != '0') {
      final safe = _safeCode(sCode);
      if (safe == '401') {
        return const SignResult('needs_action', '授权失效，请重新登录');
      }
      if (safe == '403') {
        return const SignResult('needs_action', '请在官方应用完成人机验证');
      }
      return SignResult('failed', '无法确认今日签到状态（$safe），已停止提交');
    }
    final sData = _obj(s['data']);
    final todaySign = sData?['todaySign'];
    if (todaySign is! bool) {
      return const SignResult('needs_action', '塔吉多状态响应缺少今日标记，已停止提交');
    }
    if (todaySign) return const SignResult('already', '官方状态确认今日已签');
    final r = await http.call(
      'POST',
      '$_base/apihub/awapi/sign',
      headers: h,
      form: {'roleId': p[2], 'gameId': p[1]},
    );
    final outcome =
        result(r['code']?.toString() ?? '', auth: {'401'}, captcha: {'403'});
    if (outcome.status != 'success') return outcome;
    try {
      final verify = await http.call('GET', '$_base/apihub/awapi/signin/state',
          headers: h, query: {'gameId': p[1]});
      final vData = _obj(verify['data']);
      final proven = (verify['code']?.toString() ?? '') == '0' &&
          vData?['todaySign'] == true;
      return proven
          ? const SignResult('success', '签到成功，官方状态已确认')
          : const SignResult('needs_action', '提交已接受，但官方尚未确认本角色今日状态；请先核对');
    } catch (_) {
      return const SignResult('needs_action', '提交已接受，但状态复核未完成；请先核对，未重新提交');
    }
  }
}

class KuroBBSAdapter implements ProviderAdapter {
  final Transport http;

  KuroBBSAdapter(this.http);

  static const _base = 'https://api.kurobbs.com';

  static const _servers = <String, String>{
    '3': '76402e5b20be2c39f095a152090afddc',
    '2': '1000',
  };

  Map<String, String> _headers(Map<String, dynamic> c, {bool game = false}) {
    requireFields(c, ['token']);
    final h = <String, String>{
      'token': c['token'].toString(),
      'devCode': (c['devCode']?.toString() ?? ''),
      'distinct_id': (c['distinct_id']?.toString() ?? ''),
      'source': game ? 'ios' : 'android',
      'model': '2211133C',
      'version': '1.0.9',
      'User-Agent': game
          ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_3 like Mac OS X) KuroGameBox/2.2.0'
          : 'okhttp/3.10.0',
    };
    if (game) h['Origin'] = 'https://web-static.kurobbs.com';
    return h;
  }

  /// 只读获取库街区指定游戏的角色详情列表（供 Box 服务使用）。
  Future<List<Map<String, dynamic>>> fetchRoleDetails(
    Map<String, dynamic> c,
    String gameId,
    Future<void> Function() persist,
  ) async {
    requireFields(c, ['token']);
    for (final key in ['devCode', 'distinct_id']) {
      if ((c[key]?.toString() ?? '').trim().isEmpty) c[key] = _uuidV4();
    }
    await persist();
    final r = await http.call(
      'POST',
      '$_base/user/role/findRoleList',
      headers: _headers(c),
      form: {'gameId': gameId},
    );
    if ((r['code']?.toString() ?? '') != '200') return const [];
    final data = r['data'];
    if (data is List) {
      return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    final d = _obj(data);
    final list = rows(d, 'list');
    return list.isNotEmpty ? list : rows(d, 'roleList');
  }

  @override
  Future<List<SignTarget>> targets(
      Map<String, dynamic> c, Future<void> Function() persist) async {
    requireFields(c, ['token']);
    for (final key in ['devCode', 'distinct_id']) {
      if ((c[key]?.toString() ?? '').trim().isEmpty) c[key] = _uuidV4();
    }
    await persist();
    if ((c['userId']?.toString() ?? '').trim().isEmpty) {
      final r = await http.call('POST', '$_base/user/mineV2',
          headers: _headers(c), form: const {});
      final code = r['code']?.toString() ?? '';
      if (code != '200') {
        throw SignError('auth', '库街区账号读取失败，请重新授权（业务码 ${_safeCode(code)}）');
      }
      c['userId'] = _obj(_obj(r['data'])?['mine'])?['userId']?.toString() ?? '';
      requireFields(c, ['userId']);
      await persist();
    }
    final items = <SignTarget>[];
    if (_boolOf(c, 'communityCheckin', true)) {
      items.add(const SignTarget('community|2', '库街区 · 社区签到'));
    }
    for (final gid in strings(c, 'games', const ['3', '2'])) {
      if (!_servers.containsKey(gid)) continue;
      final configured = _obj(c['roleIds'])?[gid];
      List<Map<String, dynamic>> roles;
      if (configured is List) {
        roles =
            configured.map((e) => <String, dynamic>{'roleId': e.toString()}).toList();
      } else {
        final r = await http.call('POST', '$_base/user/role/findRoleList',
            headers: _headers(c), form: {'gameId': gid});
        final code = r['code']?.toString() ?? '';
        if (code != '200') {
          throw SignError('protocol', '库街区角色查询失败（业务码 ${_safeCode(code)}）');
        }
        final data = r['data'];
        if (data is List) {
          roles =
              data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
        } else {
          final d = _obj(data);
          roles = rows(d, 'list');
          if (roles.isEmpty) roles = rows(d, 'roleList');
        }
      }
      for (final role in roles) {
        final id = role['roleId']?.toString() ?? '';
        if (id.trim().isNotEmpty) {
          final serverId = role['serverId']?.toString() ?? '';
          final roleName = role['roleName']?.toString() ?? '';
          final display = roleName.trim().isNotEmpty ? roleName : id;
          items.add(SignTarget(
            'game|$gid|$id',
            '${gid == '3' ? '鸣潮' : '战双帕弥什'} · $display',
            serverId.trim().isEmpty ? null : serverId,
          ));
        }
      }
    }
    if (!items.any((t) => t.id.startsWith('game|'))) {
      items.add(const SignTarget('no-roles', '库街区游戏角色'));
    }
    return _distinct(items);
  }

  @override
  Future<SignResult> checkin(Map<String, dynamic> c, SignTarget t,
      Future<void> Function() persist) async {
    final p = t.id.split('|');
    Map<String, dynamic> r;
    if (p[0] == 'community') {
      r = await http.call(
        'POST',
        '$_base/user/signIn',
        headers: {
          ..._headers(c),
          'Cookie': 'user_token=${c['token']}',
          'source': 'ios',
        },
        form: {'gameId': '2'},
      );
    } else if (p.length == 3 && p[0] == 'game' && _servers.containsKey(p[1])) {
      final month = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 8))
          .month
          .toString()
          .padLeft(2, '0');
      r = await http.call(
        'POST',
        '$_base/encourage/signIn/v2',
        headers: _headers(c, game: true),
        form: {
          'gameId': p[1],
          'serverId': t.serverId ?? _servers[p[1]]!,
          'roleId': p[2],
          'userId': c['userId'].toString(),
          'reqMonth': month,
        },
      );
    } else {
      return const SignResult('needs_action', '未发现游戏角色，请在库街区绑定');
    }
    return result(r['code']?.toString() ?? '',
        ok: '200', already: {'1511'}, auth: {'220'});
  }
}

Map<String, ProviderAdapter> officialAdapters([Transport? http]) {
  final transport = http ?? DioTransport();
  return <String, ProviderAdapter>{
    'miyoushe': MiyousheAdapter(transport),
    'skland': SklandAdapter(transport),
    'tagged': TaggedAdapter(transport),
    'kurobbs': KuroBBSAdapter(transport),
  };
}
