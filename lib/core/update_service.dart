import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// GitHub Release 更新信息。
class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.apkUrl,
    this.apkName,
    this.apkSize,
    this.apkSha256,
    this.publishedAt = '',
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? apkUrl;
  final String? apkName;
  final int? apkSize;
  final String? apkSha256;
  final String publishedAt;
}

/// 一次更新检查的结果。
enum UpdateStatus { upToDate, available, failed }

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.release,
    this.message = '',
  });

  final UpdateStatus status;
  final String currentVersion;
  final UpdateRelease? release;
  final String message;

  bool get hasUpdate => status == UpdateStatus.available && release != null;
}

/// 语义化版本号解析与比较（如 `v1.0.2` > `1.0.1`）。
abstract final class UpdateVersion {
  static String normalize(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final dash = s.indexOf('-');
    if (dash >= 0) s = s.substring(0, dash);
    return s;
  }

  static List<int>? _parts(String raw) {
    final norm = normalize(raw);
    if (norm.isEmpty) return null;
    final segments = norm.split('.');
    final nums = <int>[];
    for (final seg in segments) {
      final n = int.tryParse(seg);
      if (n == null || n < 0) return null;
      nums.add(n);
    }
    return nums;
  }

  /// 若 [remote] 高于 [current] 返回 `true`。
  static bool isNewer(String remote, String current) {
    final r = _parts(remote);
    final c = _parts(current);
    if (r == null || c == null) return false;
    final maxLen = r.length > c.length ? r.length : c.length;
    for (var i = 0; i < maxLen; i++) {
      final rv = i < r.length ? r[i] : 0;
      final cv = i < c.length ? c[i] : 0;
      if (rv != cv) return rv > cv;
    }
    return false;
  }

  /// 解析 GitHub `/releases/latest` JSON，优先选择 `*-release.apk`，排除 `debug` 包。
  static UpdateRelease? parseLatest(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name']?.toString().trim() ?? '';
    if (tag.isEmpty) return null;
    final version = normalize(tag);
    final name = json['name']?.toString().trim() ?? '';
    final body = json['body']?.toString().trim() ?? '';
    final htmlUrl = json['html_url']?.toString().trim() ??
        'https://github.com/Starlevin/Hoshiori/releases/tag/$tag';
    final publishedAt = json['published_at']?.toString().trim() ?? '';

    String? apkUrl;
    String? apkName;
    int? apkSize;
    String? apkSha256;

    final assets = json['assets'];
    if (assets is List) {
      Map<String, dynamic>? chosen;
      for (final raw in assets.whereType<Map>()) {
        final asset = raw.cast<String, dynamic>();
        final fileName = (asset['name']?.toString() ?? '').toLowerCase();
        if (!fileName.endsWith('.apk') || fileName.contains('debug')) continue;
        if (fileName.contains('release')) {
          chosen = asset;
          break;
        }
        chosen ??= asset;
      }
      if (chosen != null) {
        apkUrl = chosen['browser_download_url']?.toString();
        apkName = chosen['name']?.toString();
        apkSize = (chosen['size'] as num?)?.toInt();
        final digest = chosen['digest']?.toString() ?? '';
        if (digest.toLowerCase().startsWith('sha256:')) {
          apkSha256 = digest.substring(7).trim().toLowerCase();
        }
      }
    }

    return UpdateRelease(
      version: version,
      tagName: tag,
      title: name.isNotEmpty ? name : 'v$version',
      notes: body,
      htmlUrl: htmlUrl,
      apkUrl: apkUrl,
      apkName: apkName,
      apkSize: apkSize,
      apkSha256: apkSha256,
      publishedAt: publishedAt,
    );
  }
}

/// 原生桥接：读取当前版本、打开系统浏览器、调用 APK 安装器。
class UpdaterBridge {
  static const MethodChannel _channel = MethodChannel('com.glasssign.app/updater');

  static const String fallbackVersion = '1.0.1';

  Future<String> currentVersion() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('getAppVersion');
      final name = res?['versionName']?.toString().trim() ?? '';
      if (name.isNotEmpty) return name;
    } catch (_) {
      // 测试环境或非 Android 平台回退至默认版本号。
    }
    return fallbackVersion;
  }

  Future<bool> openUrl(String url) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String> installApk(String filePath) async {
    try {
      final result = await _channel.invokeMethod<String>('installApk', {'path': filePath});
      return result ?? 'failed';
    } catch (_) {
      return 'failed';
    }
  }
}

/// GitHub Release 更新检查与下载服务。
class UpdateService {
  UpdateService({
    Dio? dio,
    UpdaterBridge? bridge,
    this.repo = 'Starlevin/Hoshiori',
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'Hoshiori-Android',
              },
              validateStatus: (code) => code != null && code < 500,
            )),
        _bridge = bridge ?? UpdaterBridge();

  static const String _kAutoCheck = 'update.auto_check';
  static const String _kLastCheckMs = 'update.last_check_ms';
  static const String _kCachedEtag = 'update.cached_etag';
  static const String _kCachedBody = 'update.cached_body';
  static const Duration autoCheckInterval = Duration(hours: 6);

  final Dio _dio;
  final UpdaterBridge _bridge;
  final String repo;

  String get latestEndpoint => 'https://api.github.com/repos/$repo/releases/latest';

  Future<String> currentVersion() => _bridge.currentVersion();

  Future<bool> isAutoCheckEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_kAutoCheck) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kAutoCheck, enabled);
    } catch (_) {}
  }

  /// 检查是否有新版本；[automatic] 为 true 时遵守 6 小时限频。
  Future<UpdateCheckResult> check({bool automatic = false}) async {
    final current = await _bridge.currentVersion();
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    if (automatic && prefs != null) {
      final enabled = prefs.getBool(_kAutoCheck) ?? true;
      if (!enabled) {
        return UpdateCheckResult(
          status: UpdateStatus.upToDate,
          currentVersion: current,
        );
      }
      final lastMs = prefs.getInt(_kLastCheckMs) ?? 0;
      final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
      if (lastMs > 0 && elapsed < autoCheckInterval.inMilliseconds) {
        final cached = prefs.getString(_kCachedBody);
        if (cached != null && cached.isNotEmpty) {
          return _evaluateBody(cached, current);
        }
        return UpdateCheckResult(
          status: UpdateStatus.upToDate,
          currentVersion: current,
        );
      }
    }

    final headers = <String, String>{};
    final cachedEtag = prefs?.getString(_kCachedEtag) ?? '';
    if (cachedEtag.isNotEmpty) {
      headers['If-None-Match'] = cachedEtag;
    }

    try {
      final reply = await _dio.get<String>(
        latestEndpoint,
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      final code = reply.statusCode ?? 0;
      if (code == 304) {
        await prefs?.setInt(_kLastCheckMs, DateTime.now().millisecondsSinceEpoch);
        final body = prefs?.getString(_kCachedBody) ?? '';
        if (body.isNotEmpty) return _evaluateBody(body, current);
        return UpdateCheckResult(
          status: UpdateStatus.upToDate,
          currentVersion: current,
          message: '已是最新版本',
        );
      }
      if (code < 200 || code >= 300) {
        return UpdateCheckResult(
          status: UpdateStatus.failed,
          currentVersion: current,
          message: code == 403 ? '请求太频繁，稍后再试' : '暂时连不上 GitHub',
        );
      }
      final body = reply.data ?? '';
      final etag = reply.headers.value('etag') ?? '';
      await prefs?.setInt(_kLastCheckMs, DateTime.now().millisecondsSinceEpoch);
      if (body.isNotEmpty) await prefs?.setString(_kCachedBody, body);
      if (etag.isNotEmpty) await prefs?.setString(_kCachedEtag, etag);
      return _evaluateBody(body, current);
    } catch (_) {
      return UpdateCheckResult(
        status: UpdateStatus.failed,
        currentVersion: current,
        message: '检查失败，请检查网络',
      );
    }
  }

  UpdateCheckResult _evaluateBody(String body, String current) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return UpdateCheckResult(
          status: UpdateStatus.failed,
          currentVersion: current,
          message: '版本信息格式异常',
        );
      }
      final release = UpdateVersion.parseLatest(decoded.cast<String, dynamic>());
      if (release == null) {
        return UpdateCheckResult(
          status: UpdateStatus.upToDate,
          currentVersion: current,
          message: '已是最新版本',
        );
      }
      if (UpdateVersion.isNewer(release.version, current)) {
        return UpdateCheckResult(
          status: UpdateStatus.available,
          currentVersion: current,
          release: release,
          message: '发现新版本 ${release.tagName}',
        );
      }
      return UpdateCheckResult(
        status: UpdateStatus.upToDate,
        currentVersion: current,
        release: release,
        message: '已是最新版本',
      );
    } catch (_) {
      return UpdateCheckResult(
        status: UpdateStatus.failed,
        currentVersion: current,
        message: '解析版本信息失败',
      );
    }
  }

  /// 下载 Release APK 并校验 SHA-256（若发布页提供）。返回本地 APK 路径。
  Future<String> downloadApk(
    UpdateRelease release, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final url = release.apkUrl;
    if (url == null || url.isEmpty) {
      throw StateError('该版本未附带安装包');
    }
    final cacheDir = await getTemporaryDirectory();
    final updatesDir = Directory('${cacheDir.path}${Platform.pathSeparator}updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final fileName = (release.apkName ?? 'hoshiori-${release.version}.apk')
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File('${updatesDir.path}${Platform.pathSeparator}$fileName');
    final part = File('${target.path}.part');
    if (await part.exists()) await part.delete();

    await _dio.download(
      url,
      part.path,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: const Duration(minutes: 5)),
      onReceiveProgress: (received, total) {
        if (onProgress != null && total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      },
    );

    final expected = release.apkSha256?.trim().toLowerCase() ?? '';
    if (expected.isNotEmpty) {
      final digest = await sha256.bind(part.openRead()).first;
      if (digest.toString().toLowerCase() != expected) {
        await part.delete();
        throw StateError('安装包校验未通过');
      }
    }

    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    return target.path;
  }

  Future<String> installApk(String path) => _bridge.installApk(path);
  Future<bool> openReleasePage(String url) => _bridge.openUrl(url);
}
