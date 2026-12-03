// Acceptance tests written by the coordinator (Muse) against the
// Doubao(qwen4-max)-generated data layer. Fixtures are the original
// Kotlin project's test resources, copied verbatim.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hoshiori/data/game_catalog.dart';
import 'package:hoshiori/data/models.dart';

Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('GameCatalog', () {
    test('has exactly 9 games in Kotlin order', () {
      expect(GameCatalog.all.map((g) => g.id).toList(), [
        'genshin',
        'honkai_sr',
        'zzz',
        'honkai3',
        'arknights',
        'endfield',
        'nte',
        'wuwa',
        'pgr',
      ]);
    });
    test('provider mapping and protocol ids', () {
      expect(GameCatalog.find('nte')!.provider, 'tagged');
      expect(GameCatalog.find('nte')!.protocolId, '1289');
      expect(GameCatalog.find('wuwa')!.protocolId, '3');
      expect(GameCatalog.find('pgr')!.protocolId, '2');
      expect(GameCatalog.find('genshin')!.provider, 'miyoushe');
      expect(GameCatalog.find('endfield')!.provider, 'skland');
      expect(GameCatalog.idsFor('miyoushe'),
          ['genshin', 'honkai_sr', 'zzz', 'honkai3']);
    });
    test('gameForTarget resolves kurobbs target', () {
      expect(GameCatalog.gameForTarget('kurobbs', 'game|3|123'), 'wuwa');
      expect(GameCatalog.gameForTarget('kurobbs', 'game|2|123'), 'pgr');
    });
  });

  group('Models parsing', () {
    test('parseOverview reads accounts/records/summary', () {
      final o = parseOverview({
        'date': '2026-12-03',
        'server_time': '2026-12-03 08:00:00',
        'version': '0.6.0',
        'run_time': '08:10',
        'accounts': [
          {
            'id': 'a1',
            'provider': 'miyoushe',
            'nickname': '测试',
            'enabled': true,
            'created_at': '2026-12-01',
            'auth_state': 'ok',
          }
        ],
        'records': [
          {
            'account_id': 'a1',
            'target_id': 'genshin',
            'target_name': '原神',
            'status': 'success',
            'attempts': 1,
          }
        ],
        'summary': {'success': 1},
        'engine': {
          'running': false,
          'last': {'finished_at': '2026-12-03 08:11:00', 'trigger': 'manual'}
        },
      });
      expect(o.accounts.single.nickname, '测试');
      expect(o.accounts.single.gameIds, isEmpty);
      expect(o.records.single.status, 'success');
      expect(o.summary['success'], 1);
      expect(o.lastTrigger, 'manual');
    });
    test('Account gameId expands to gameIds', () {
      final a = Account(
        id: 'x',
        provider: 'skland',
        nickname: 'n',
        enabled: true,
        createdAt: '',
        gameId: 'arknights',
      );
      expect(a.gameIds, ['arknights']);
    });
    test('CheckRecord defaults: blank target name and failed status', () {
      final r = parseRecord({'account_id': 'a'});
      expect(r.targetName, '签到任务');
      expect(r.status, 'failed');
      expect(r.attempts, 1);
    });
  });

  group('Provider fixtures (shape sanity)', () {
    test('miyoushe sign-already fixture has retcode -5003 (already signed)', () {
      final j = fixture('miyoushe_sign_already.json');
      expect(j['retcode'], -5003);
    });
    test('skland already fixture parses as JSON object', () {
      final j = fixture('skland_already.json');
      expect(j, isA<Map<String, dynamic>>());
    });
    test('kuro role list fixture is an object', () {
      final j = fixture('kuro_role_list.json');
      expect(j, isA<Map<String, dynamic>>());
    });
  });
}
