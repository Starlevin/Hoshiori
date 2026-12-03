import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart' as crypto;

typedef JsonObject = Map<String, dynamic>;

class SignTarget {
  final String id;
  final String name;
  final String? serverId;

  const SignTarget(this.id, this.name, [this.serverId]);

  @override
  bool operator ==(Object other) =>
      other is SignTarget &&
      other.id == id &&
      other.name == name &&
      other.serverId == serverId;

  @override
  int get hashCode => Object.hash(id, name, serverId);

  @override
  String toString() => 'SignTarget(id=$id, name=$name, serverId=$serverId)';
}

class SignResult {
  final String status;
  final String message;

  const SignResult(this.status, this.message);

  @override
  bool operator ==(Object other) =>
      other is SignResult && other.status == status && other.message == message;

  @override
  int get hashCode => Object.hash(status, message);

  @override
  String toString() => 'SignResult(status=$status, message=$message)';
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

abstract interface class ProviderAdapter {
  List<SignTarget> targets(JsonObject c, void Function() persist);
  SignResult checkin(JsonObject c, SignTarget t, void Function() persist);
}

String _optString(JsonObject c, String key) {
  final value = c[key];
  if (value == null) return '';
  return value.toString();
}

void required(JsonObject c, List<String> fields) {
  if (fields.any((field) => _optString(c, field).trim().isEmpty)) {
    throw SignError('config', '缺少授权字段，请重新导入本人授权');
  }
}

extension JsonObjectExtensions on JsonObject {
  List<JsonObject> rows(String key) {
    final array = this[key];
    if (array is! List) return const [];
    return array.whereType<JsonObject>().toList();
  }

  List<String> strings(String key, List<String> fallback) {
    if (!containsKey(key)) return fallback;
    final array = this[key];
    if (array is! List) {
      throw SignError('config', '游戏或角色选项必须是数组');
    }
    return List<String>.generate(array.length, (i) {
      final value = array[i];
      if (value is String) return value;
      throw FormatException('Value at index $i is not a string');
    });
  }
}

SignResult result(
  String code, [
  String ok = '0',
  Set<String> already = const {},
  Set<String> auth = const {},
  Set<String> captcha = const {},
]) {
  if (already.contains(code)) return const SignResult('already', '官方响应确认今日已签');
  if (auth.contains(code))
    return const SignResult('needs_action', '授权失效，请在官方应用重新登录后导入');
  if (captcha.contains(code))
    return const SignResult('needs_action', '请在官方应用完成人机验证');
  if (code == ok) return const SignResult('success', '官方接口已接受签到，请以官方记录为准');
  return const SignResult('failed', '官方响应未确认成功，请在官方应用核对');
}

final class Signing {
  Signing._();

  static final Random _random = Random.secure();

  static String md5(String s) => crypto.md5.convert(utf8.encode(s)).toString();

  static String mys(String t, String r) =>
      '$t,$r,' + md5('salt=d9200c846b10886e8c874fc33c8f308b&t=$t&r=$r');

  static String tagged(String t, String r) =>
      '$t,$r,' + md5('$t${r}1.2.5pUds3dfMkl');

  static String skland(
      String path, String body, String time, String context, String token) {
    final mac = crypto.Hmac(crypto.sha256, utf8.encode(token));
    final hex =
        mac.convert(utf8.encode(path + body + time + context)).toString();
    return md5(hex);
  }

  static String nonce(int n) {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List<String>.generate(n, (_) => chars[_random.nextInt(chars.length)])
        .join();
  }

  static String now() =>
      (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
}

abstract interface class Transport {
  Future<JsonObject> call(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    String? body,
    Map<String, String>? form,
  });
}

class OfficialTransport implements Transport {
  static const Set<String> _hosts = {
    'api-takumi.mihoyo.com',
    'act-nap-api.mihoyo.com',
    'zonai.skland.com',
    'bbs-api.tajiduo.com',
    'api.kurobbs.com',
    'user.laohu.com',
  };

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);

  @override
  Future<JsonObject> call(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    String? body,
    Map<String, String>? form,
  }) async {
    final parsed = Uri.parse(url);
    final hasCredentials =
        parsed.userInfo.split(':').any((part) => part.isNotEmpty);
    if (parsed.scheme != 'https' ||
        !_hosts.contains(parsed.host) ||
        parsed.port != 443 ||
        hasCredentials) {
      throw SignError('protocol', '已拒绝非官方 HTTPS 地址');
    }
    var endpoint = parsed;
    if (query.isNotEmpty) {
      final params = <String, List<String>>{};
      parsed.queryParametersAll
          .forEach((k, v) => params[k] = List<String>.of(v));
      query.forEach((k, v) => params.putIfAbsent(k, () => <String>[]).add(v));
      endpoint = parsed.replace(queryParameters: params);
    }
    List<int>? payload;
    String? contentType;
    if (method != 'GET') {
      if (form != null) {
        payload = utf8.encode(form.entries
            .map((e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
            .join('&'));
        contentType = 'application/x-www-form-urlencoded';
      } else {
        payload = utf8.encode(body ?? '');
        contentType = 'application/json; charset=utf-8';
      }
    }
    try {
      return await _perform(method, endpoint, headers, payload, contentType)
          .timeout(const Duration(seconds: 30));
    } on SignError {
      rethrow;
    } on IOException {
      throw _connectionError(method);
    } on TimeoutException {
      throw _connectionError(method);
    }
  }

  Future<JsonObject> _perform(
    String method,
    Uri endpoint,
    Map<String, String> headers,
    List<int>? payload,
    String? contentType,
  ) async {
    final request = await _client.openUrl(method, endpoint);
    request.followRedirects = false;
    headers.forEach((k, v) => request.headers.set(k, v));
    if (payload != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, contentType!);
      request.contentLength = payload.length;
      request.add(payload);
    }
    final reply = await request.close();
    final code = reply.statusCode;
    if (code >= 300 && code <= 399) {
      await reply.drain<void>();
      throw SignError('protocol', '社区发生跳转，已停止请求保护凭据');
    }
    if (code == 401) {
      await reply.drain<void>();
      throw SignError('auth', '授权失效，请重新导入');
    }
    if (code == 403 || code == 412) {
      await reply.drain<void>();
      throw SignError('captcha', '需要在官方应用完成人机验证');
    }
    if (code == 429) {
      await reply.drain<void>();
      throw SignError('rate_limit', '请求受限，请稍后核对');
    }
    if (code >= 500 && code <= 599) {
      await reply.drain<void>();
      throw SignError(
        method == 'POST' ? 'uncertain' : 'network',
        method == 'POST' ? '提交结果未确认，请先在官方应用核对' : '社区暂不可用，等待网络恢复后重试',
      );
    }
    if (code < 200 || code > 299) {
      await reply.drain<void>();
      throw SignError('protocol', '社区接口状态异常');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in reply.timeout(const Duration(seconds: 20))) {
      bytes.add(chunk);
      if (bytes.length > 2 * 1024 * 1024) {
        throw SignError('protocol', '社区响应过大');
      }
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is JsonObject) return decoded;
      throw SignError('protocol', '社区响应格式异常');
    } on SignError {
      rethrow;
    } catch (_) {
      throw SignError('protocol', '社区响应格式异常');
    }
  }

  SignError _connectionError(String method) => SignError(
        method == 'POST' ? 'uncertain' : 'network',
        method == 'POST' ? '提交时连接中断，结果不确定；请先在官方应用核对' : '联网失败，等待网络恢复后重试',
      );
}
