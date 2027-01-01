import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/core/box_service.dart';
import 'package:hoshiori/data/models.dart';
import 'package:hoshiori/data/sign_engine.dart';
import 'package:hoshiori/providers/providers.dart';

class _FakeTransport implements Transport {
  _FakeTransport(this.handler);

  final Future<Map<String, dynamic>> Function(
    String method,
    String url,
    Map<String, String> headers,
    Map<String, String> query,
    String? body,
    Map<String, String>? form,
  ) handler;

  final List<(String method, String url)> calls = [];

  @override
  Future<Map<String, dynamic>> call(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    String? body,
    Map<String, String>? form,
  }) async {
    calls.add((method, url));
    return handler(method, url, headers, query, body, form);
  }
}

class _InMemoryStore extends SecureStore {
  final Map<String, Map<String, dynamic>> data = {};

  @override
  Future<void> save(String id, Map<String, dynamic> c) async {
    data[id] = jsonDecode(jsonEncode(c)) as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> read(String id) async {
    final value = data[id];
    if (value == null) throw SignError('auth', 'missing');
    return jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  }

  @override
  Future<void> delete(String id) async {
    data.remove(id);
  }
}

class _FakeRepo extends SignRepository {
  _FakeRepo(this._accounts, this._records);

  final List<Account> _accounts;
  final List<CheckRecord> _records;

  @override
  Future<List<Account>> accounts() async => _accounts;

  @override
  Future<List<CheckRecord>> records(String day) async => _records;
}

void main() {
  test('SklandAdapter refreshes signToken and extracts legacy JSON dId',
      () async {
    final http = _FakeTransport((method, url, headers, query, body, form) async {
      if (url.endsWith('/auth/refresh')) {
        expect(headers['dId'], 'legacy-did-123');
        return {
          'code': 0,
          'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5,
          'data': {'token': 'fresh-sign-token'},
        };
      }
      if (url.endsWith('/game/player/binding')) {
        return {
          'code': 0,
          'data': {
            'list': [
              {
                'appCode': 'arknights',
                'bindingList': [
                  {'uid': '10001', 'channelMasterId': '1', 'nickName': '博士'},
                ],
              },
            ],
          },
        };
      }
      throw StateError('Unexpected url: $url');
    });

    final adapter = SklandAdapter(http);
    var persisted = 0;
    final cred = <String, dynamic>{
      'cred': 'cred-value',
      'signToken': 'old-token',
      'dId': '{"id":"legacy-did-123"}',
      'games': ['arknights'],
      'communityCheckin': false,
    };

    final targets = await adapter.targets(cred, () async {
      persisted++;
    });

    expect(cred['dId'], 'legacy-did-123');
    expect(cred['signToken'], 'fresh-sign-token');
    expect(persisted, greaterThanOrEqualTo(1));
    expect(targets.single.id, 'arknights|10001|1');
    expect(http.calls.first.$2, contains('/auth/refresh'));
  });

  test('SklandAdapter arknights pre-check returns already without POST',
      () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final http = _FakeTransport((method, url, headers, query, body, form) async {
      if (url.endsWith('/auth/refresh')) {
        return {
          'code': 0,
          'timestamp': nowSec,
          'data': {'token': 'fresh-token'},
        };
      }
      if (method == 'GET' && url.endsWith('/game/attendance')) {
        return {
          'code': 0,
          'data': {
            'currentTs': nowSec,
            'records': [
              {'ts': nowSec},
            ],
          },
        };
      }
      fail('Should not submit POST when calendar confirms already signed: $method $url');
    });

    final adapter = SklandAdapter(http);
    final cred = <String, dynamic>{
      'cred': 'cred-value',
      'signToken': 'old-token',
      'dId': 'did-1',
    };
    final res = await adapter.checkin(
      cred,
      const SignTarget('arknights|10001|1', '明日方舟 · 博士'),
      () async {},
    );

    expect(res.status, 'already');
  });

  test('TaggedAdapter does not treat business 402 as auth error', () async {
    final http = _FakeTransport((method, url, headers, query, body, form) async {
      if (url.endsWith('/usercenter/api/v2/getGameRoles')) {
        return {'code': 402};
      }
      throw StateError('Unexpected url: $url');
    });

    final adapter = TaggedAdapter(http);
    final cred = <String, dynamic>{
      '_accessToken': 'token',
      'uid': '1',
      'deviceId': 'dev',
      'gameIds': ['1289'],
      'communityCheckin': false,
    };

    expect(
      () => adapter.targets(cred, () async {}),
      throwsA(
        isA<SignError>().having((e) => e.kind, 'kind', 'protocol'),
      ),
    );
  });

  test('MiyousheAdapter stops without retry when post-sign verify throws',
      () async {
    var postCount = 0;
    var infoCount = 0;
    final http = _FakeTransport((method, url, headers, query, body, form) async {
      if (url.endsWith('/event/luna/info')) {
        infoCount++;
        if (infoCount == 1) {
          return {'retcode': 0, 'data': {'is_sign': false}};
        }
        throw SignError('network', 'timeout');
      }
      if (url.endsWith('/event/luna/sign')) {
        postCount++;
        return {'retcode': 0, 'data': {'success': 0}};
      }
      throw StateError('Unexpected url: $url');
    });

    final adapter = MiyousheAdapter(http);
    final cred = <String, dynamic>{'cookie': 'account_id=1; cookie_token=2'};
    final res = await adapter.checkin(
      cred,
      const SignTarget('genshin|123456|cn_gf01', '原神 · 旅行者'),
      () async {},
    );

    expect(postCount, 1);
    expect(res.status, 'needs_action');
    expect(res.message, contains('未重新提交'));
  });

  test('BoxSanitizer strips all credential keys recursively', () {
    final cleaned = BoxSanitizer.sanitize({
      'name': '阿米娅',
      'cookie': 'secret',
      'nested': {
        'level': 80,
        'signToken': 'secret2',
        'cred': 'secret3',
        'password': 'pwd',
        'safe': true,
      },
    }) as Map<String, dynamic>;

    expect(cleaned.containsKey('cookie'), isFalse);
    final nested = cleaned['nested'] as Map<String, dynamic>;
    expect(nested['level'], 80);
    expect(nested['safe'], isTrue);
    expect(nested.containsKey('signToken'), isFalse);
    expect(nested.containsKey('cred'), isFalse);
    expect(nested.containsKey('password'), isFalse);
  });

  test('BoxFetcher builds sanitized Arknights Box snapshot', () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final http = _FakeTransport((method, url, headers, query, body, form) async {
      if (url.endsWith('/auth/refresh')) {
        return {
          'code': 0,
          'timestamp': nowSec,
          'data': {'token': 'fresh-token'},
        };
      }
      if (url.endsWith('/game/player/binding')) {
        return {
          'code': 0,
          'data': {
            'list': [
              {
                'appCode': 'arknights',
                'bindingList': [
                  {
                    'uid': '9999',
                    'nickName': '博士测试',
                    'channelName': '官服',
                  },
                ],
              },
            ],
          },
        };
      }
      if (url.endsWith('/game/player/info')) {
        return {
          'code': 0,
          'data': {
            'status': {'level': 120},
            'charInfoMap': {
              'char_002_amiya': {'name': '阿米娅', 'rarity': 4, 'profession': 'CASTER'},
            },
            'chars': [
              {
                'charId': 'char_002_amiya',
                'level': 80,
                'potentialRank': 5,
                'evolvePhase': 2,
              },
            ],
          },
        };
      }
      throw StateError('Unexpected url: $url');
    });

    final store = _InMemoryStore();
    await store.save('acc1', {
      'cred': 'secret-cred',
      'signToken': 'secret-sign',
      'dId': 'did-1',
      'games': ['arknights'],
    });
    final repo = _FakeRepo(
      [
        Account(
          id: 'acc1',
          provider: 'skland',
          nickname: '森空岛',
          enabled: true,
          createdAt: '',
          authState: 'valid',
          gameIds: const ['arknights'],
        ),
      ],
      [
        CheckRecord(
          accountId: 'acc1',
          targetId: 'arknights|9999|1',
          targetName: '明日方舟 · 博士测试',
          status: 'success',
          message: 'ok',
          attempts: 1,
          updatedAt: '',
        ),
      ],
    );

    final snapshot = await BoxFetcher(transport: http).fetchAll(
      repository: repo,
      credentials: store,
    );
    expect(snapshot.totalCharacters, 1);
    final json = snapshot.toPrettyJson();
    expect(json, contains('阿米娅'));
    expect(json, isNot(contains('secret-cred')));
    expect(json, isNot(contains('secret-sign')));
    expect(snapshot.toMarkdown(), contains('阿米娅'));
    expect(snapshot.toMarkdown(), contains('已签到'));
  });

  test('BoxLocalServer enforces token auth and serves JSON, Markdown and MCP',
      () async {
    final snapshot = const PlayerBoxSnapshot(
      exportedAt: '2027-01-01T18:00:00+08:00',
      day: '2027-01-01',
      entries: [
        GameBoxEntry(
          accountId: 'a1',
          accountNickname: '测试账号',
          provider: 'miyoushe',
          gameId: 'genshin',
          gameTitle: '原神',
          roleUid: '100000001',
          roleName: '旅行者',
          todayCheckinStatus: 'already',
          characters: [
            BoxCharacter(id: '10000002', name: '神里绫华', rarity: 5, level: 90),
          ],
        ),
      ],
    );

    final server = BoxLocalServer(snapshotProvider: () => snapshot, port: 0);
    await server.start(lanVisible: false);
    addTearDown(server.stop);

    final client = HttpClient();
    addTearDown(client.close);

    // 无 token 访问应返回 401
    final unauthReq = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.activePort}/box.json'),
    );
    final unauthRes = await unauthReq.close();
    expect(unauthRes.statusCode, HttpStatus.unauthorized);
    await unauthRes.drain<void>();

    // Markdown 读取
    final mdReq = await client.getUrl(Uri.parse(server.boxMarkdownUrl));
    final mdRes = await mdReq.close();
    expect(mdRes.statusCode, HttpStatus.ok);
    final mdBody = await utf8.decoder.bind(mdRes).join();
    expect(mdBody, contains('神里绫华'));

    // MCP tools/call
    final mcpReq = await client.postUrl(Uri.parse(server.mcpUrl));
    mcpReq.headers.contentType = ContentType.json;
    mcpReq.write(jsonEncode({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'get_hoshiori_box',
        'arguments': {'format': 'markdown'},
      },
    }));
    final mcpRes = await mcpReq.close();
    expect(mcpRes.statusCode, HttpStatus.ok);
    final mcpJson =
        jsonDecode(await utf8.decoder.bind(mcpRes).join()) as Map<String, dynamic>;
    expect(mcpJson['result']['content'][0]['text'], contains('神里绫华'));
  });
}
