import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/core/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBridge extends UpdaterBridge {
  _FakeBridge(this.version);

  final String version;

  @override
  Future<String> currentVersion() async => version;
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  test('UpdateVersion compares semantic versions accurately', () {
    expect(UpdateVersion.isNewer('v1.0.2', '1.0.1'), isTrue);
    expect(UpdateVersion.isNewer('1.1.0', '1.0.9'), isTrue);
    expect(UpdateVersion.isNewer('1.0.1+30', '1.0.1'), isFalse);
    expect(UpdateVersion.isNewer('1.0.0', '1.0.1'), isFalse);
    expect(UpdateVersion.isNewer('2.0', '1.9.9'), isTrue);
  });

  test('UpdateVersion.parseLatest prefers release apk and ignores debug apk', () {
    final release = UpdateVersion.parseLatest({
      'tag_name': 'v1.0.2',
      'name': '星栞 1.0.2',
      'body': '修复登录问题',
      'html_url': 'https://github.com/Starlevin/Hoshiori/releases/tag/v1.0.2',
      'assets': [
        {
          'name': 'hoshiori-v1.0.2-debug.apk',
          'browser_download_url': 'https://example.com/debug.apk',
          'size': 150000000,
        },
        {
          'name': 'hoshiori-v1.0.2-release.apk',
          'browser_download_url': 'https://example.com/release.apk',
          'size': 50000000,
          'digest': 'sha256:ABCDEF',
        },
      ],
    });

    expect(release, isNotNull);
    expect(release!.version, '1.0.2');
    expect(release.apkName, 'hoshiori-v1.0.2-release.apk');
    expect(release.apkUrl, 'https://example.com/release.apk');
    expect(release.apkSha256, 'abcdef');
  });

  test('UpdateService detects newer GitHub release and reuses 304 cache', () async {
    SharedPreferences.setMockInitialValues({});
    var calls = 0;
    final dio = Dio(BaseOptions(validateStatus: (code) => code != null && code < 500))
      ..httpClientAdapter = _StubAdapter((options) async {
        calls++;
        if (calls == 1) {
          return ResponseBody.fromString(
            jsonEncode({
              'tag_name': 'v1.0.5',
              'name': '1.0.5',
              'body': '优化启动速度',
              'assets': [
                {
                  'name': 'hoshiori-v1.0.5-release.apk',
                  'browser_download_url': 'https://example.com/v1.0.5.apk',
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
              'etag': ['"etag-1"'],
            },
          );
        }
        expect(options.headers['If-None-Match'], '"etag-1"');
        return ResponseBody.fromString('', 304);
      });

    final service = UpdateService(dio: dio, bridge: _FakeBridge('1.0.1'));
    final first = await service.check();
    expect(first.hasUpdate, isTrue);
    expect(first.release!.tagName, 'v1.0.5');

    final second = await service.check();
    expect(second.hasUpdate, isTrue);
    expect(second.release!.tagName, 'v1.0.5');
  });
}
