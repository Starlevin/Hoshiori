import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../core/protocol.dart' show Signing;
import '../data/game_catalog.dart';
import '../data/models.dart';
import '../data/sign_engine.dart';
import '../providers/providers.dart';

/// 递归清洗敏感键名，确保任何凭据字段都不会进入 AI 可读的 Box 输出。
abstract final class BoxSanitizer {
  static const Set<String> _blockedKeys = <String>{
    'cookie',
    'cookies',
    'token',
    'stoken',
    'stoken_v2',
    'ltoken',
    'ltoken_v2',
    'cookie_token',
    'cookie_token_v2',
    'cred',
    'signtoken',
    'sign_token',
    'refreshtoken',
    'refresh_token',
    'accesstoken',
    'access_token',
    '_accesstoken',
    'authorization',
    'password',
    'passwd',
    'pwd',
    'smscode',
    'sms_code',
    'captcha',
    'otp',
    'did',
    'deviceid',
    'device_id',
    'devcode',
    'distinct_id',
    'stuid',
    'mid',
  };

  static bool isBlockedKey(String key) =>
      _blockedKeys.contains(key.trim().toLowerCase());

  static dynamic sanitize(dynamic value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      value.forEach((k, v) {
        final key = k.toString();
        if (!isBlockedKey(key)) {
          out[key] = sanitize(v);
        }
      });
      return out;
    }
    if (value is List) {
      return value.map(sanitize).toList();
    }
    return value;
  }
}

/// 单个游戏角色 / 干员 / 代理人 / 共鸣者条目。
class BoxCharacter {
  const BoxCharacter({
    required this.id,
    required this.name,
    this.rarity,
    this.level,
    this.rank,
    this.element,
    this.profession,
    this.extra = const <String, dynamic>{},
  });

  final String id;
  final String name;

  /// 星级 / 稀有度（例如 4 / 5 / 6）。
  final int? rarity;

  /// 等级（例如 90、精二 60 等）。
  final int? level;

  /// 命座 / 星魂 / 潜能 / 影画 / 共鸣链等突破阶数。
  final int? rank;

  /// 元素 / 属性（可选）。
  final String? element;

  /// 武器 / 职业 / 命途（可选）。
  final String? profession;

  /// 平台额外公开字段（已清洗敏感键）。
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        if (rarity != null) 'rarity': rarity,
        if (level != null) 'level': level,
        if (rank != null) 'rank': rank,
        if (element != null && element!.isNotEmpty) 'element': element,
        if (profession != null && profession!.isNotEmpty)
          'profession': profession,
        if (extra.isNotEmpty)
          'extra': BoxSanitizer.sanitize(extra) as Map<String, dynamic>,
      };

  factory BoxCharacter.fromJson(Map<String, dynamic> json) => BoxCharacter(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        rarity: (json['rarity'] as num?)?.toInt(),
        level: (json['level'] as num?)?.toInt(),
        rank: (json['rank'] as num?)?.toInt(),
        element: json['element']?.toString(),
        profession: json['profession']?.toString(),
        extra: json['extra'] is Map
            ? (BoxSanitizer.sanitize(json['extra']) as Map)
                .cast<String, dynamic>()
            : const <String, dynamic>{},
      );
}

/// 单个游戏绑定角色的 Box 概要与角色清单。
class GameBoxEntry {
  const GameBoxEntry({
    required this.accountId,
    required this.accountNickname,
    required this.provider,
    required this.gameId,
    required this.gameTitle,
    required this.roleUid,
    required this.roleName,
    this.region = '',
    this.level,
    this.todayCheckinStatus = 'unknown',
    this.todayCheckinMessage = '',
    this.source = 'local',
    this.characters = const <BoxCharacter>[],
    this.note = '',
  });

  final String accountId;
  final String accountNickname;
  final String provider;
  final String gameId;
  final String gameTitle;
  final String roleUid;
  final String roleName;
  final String region;
  final int? level;
  final String todayCheckinStatus;
  final String todayCheckinMessage;

  /// `official_detail`（官方只读详情接口）或 `official_roles`（仅角色概要）或 `local`（离线回退）。
  final String source;
  final List<BoxCharacter> characters;
  final String note;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'account_nickname': accountNickname,
        'provider': provider,
        'game_id': gameId,
        'game_title': gameTitle,
        'role_uid': roleUid,
        'role_name': roleName,
        if (region.isNotEmpty) 'region': region,
        if (level != null) 'level': level,
        'today_checkin_status': todayCheckinStatus,
        if (todayCheckinMessage.isNotEmpty)
          'today_checkin_message': todayCheckinMessage,
        'source': source,
        'character_count': characters.length,
        'characters': characters.map((e) => e.toJson()).toList(),
        if (note.isNotEmpty) 'note': note,
      };

  factory GameBoxEntry.fromJson(Map<String, dynamic> json) => GameBoxEntry(
        accountId: json['account_id']?.toString() ?? '',
        accountNickname: json['account_nickname']?.toString() ?? '',
        provider: json['provider']?.toString() ?? '',
        gameId: json['game_id']?.toString() ?? '',
        gameTitle: json['game_title']?.toString() ?? '',
        roleUid: json['role_uid']?.toString() ?? '',
        roleName: json['role_name']?.toString() ?? '',
        region: json['region']?.toString() ?? '',
        level: (json['level'] as num?)?.toInt(),
        todayCheckinStatus:
            json['today_checkin_status']?.toString() ?? 'unknown',
        todayCheckinMessage: json['today_checkin_message']?.toString() ?? '',
        source: json['source']?.toString() ?? 'local',
        characters: (json['characters'] as List?)
                ?.whereType<Map>()
                .map((e) => BoxCharacter.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const <BoxCharacter>[],
        note: json['note']?.toString() ?? '',
      );
}

/// 导出的完整脱敏 Box 快照，供 AI 助手（JSON / Markdown / MCP）读取。
class PlayerBoxSnapshot {
  const PlayerBoxSnapshot({
    required this.exportedAt,
    required this.day,
    required this.entries,
    this.schemaVersion = 1,
    this.appVersion = '1.0.0',
  });

  final int schemaVersion;
  final String appVersion;
  final String exportedAt;
  final String day;
  final List<GameBoxEntry> entries;

  int get totalCharacters =>
      entries.fold<int>(0, (sum, entry) => sum + entry.characters.length);

  List<GameBoxEntry> filteredEntries({
    Set<String>? gameIds,
    String? accountId,
  }) {
    return entries.where((entry) {
      if (gameIds != null &&
          gameIds.isNotEmpty &&
          !gameIds.contains(entry.gameId)) {
        return false;
      }
      if (accountId != null &&
          accountId.isNotEmpty &&
          entry.accountId != accountId) {
        return false;
      }
      return true;
    }).toList();
  }

  Map<String, dynamic> toJson({Set<String>? gameIds, String? accountId}) {
    final selected = filteredEntries(gameIds: gameIds, accountId: accountId);
    final total =
        selected.fold<int>(0, (sum, entry) => sum + entry.characters.length);
    return <String, dynamic>{
      'schema_version': schemaVersion,
      'app': 'Hoshiori',
      'app_version': appVersion,
      'exported_at': exportedAt,
      'day': day,
      'privacy': '不含登录凭据',
      'game_count': selected.length,
      'total_characters': total,
      'games': selected.map((e) => e.toJson()).toList(),
    };
  }

  String toPrettyJson({Set<String>? gameIds, String? accountId}) =>
      const JsonEncoder.withIndent('  ').convert(
        toJson(gameIds: gameIds, accountId: accountId),
      );

  /// 生成简洁干净的角色清单，适合直接粘贴给任何 AI 对话框。
  String toMarkdown({Set<String>? gameIds, String? accountId}) {
    final selected = filteredEntries(gameIds: gameIds, accountId: accountId);
    final buf = StringBuffer();
    buf.writeln('# 角色 Box');
    buf.writeln('更新时间：$exportedAt');
    buf.writeln();

    if (selected.isEmpty) {
      buf.writeln('暂无角色数据。');
      return buf.toString();
    }

    final gameCount = selected.map((e) => e.gameId).toSet().length;
    final charCount =
        selected.fold<int>(0, (sum, e) => sum + e.characters.length);
    buf.writeln('共 $gameCount 个游戏 · $charCount 名角色');
    buf.writeln();

    for (final entry in selected) {
      final title = StringBuffer(entry.gameTitle);
      if (entry.roleName.isNotEmpty) {
        title.write(' · ${entry.roleName}');
      }
      if (entry.roleUid.isNotEmpty) {
        title.write('（UID ${entry.roleUid}）');
      }
      buf.writeln('## $title');
      final meta = <String>[
        if (entry.region.isNotEmpty) entry.region,
        if (entry.level != null) '等级 ${entry.level}',
        '今日${_checkinLabel(entry.todayCheckinStatus)}',
      ];
      buf.writeln(meta.join(' · '));
      if (entry.accountNickname.isNotEmpty) {
        buf.writeln('账号：${entry.accountNickname}');
      }
      if (entry.characters.isEmpty) {
        buf.writeln('- 暂未读取到角色列表');
      } else {
        buf.writeln('角色：${entry.characters.length} 名');
        final sorted = List<BoxCharacter>.from(entry.characters)
          ..sort((a, b) {
            final r = (b.rarity ?? 0).compareTo(a.rarity ?? 0);
            if (r != 0) return r;
            return (b.level ?? 0).compareTo(a.level ?? 0);
          });
        for (final c in sorted) {
          final tags = <String>[
            if (c.rarity != null) '${c.rarity}★',
            if (c.level != null) '等级 ${c.level}',
            if (c.rank != null) '阶 ${c.rank}',
            if (c.element != null && c.element!.isNotEmpty) c.element!,
            if (c.profession != null && c.profession!.isNotEmpty) c.profession!,
          ];
          buf.writeln(
            '- ${c.name}${tags.isEmpty ? '' : '（${tags.join(' · ')}）'}',
          );
        }
      }
      buf.writeln();
    }
    return buf.toString();
  }

  static String _checkinLabel(String status) {
    switch (status) {
      case 'success':
      case 'already':
        return '已签到';
      case 'needs_action':
      case 'pending':
        return '待确认/需处理';
      case 'failed':
        return '失败';
      case 'waiting_network':
        return '待重试';
      default:
        return '未记录';
    }
  }

  factory PlayerBoxSnapshot.fromJson(Map<String, dynamic> json) =>
      PlayerBoxSnapshot(
        schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
        appVersion: json['app_version']?.toString() ?? '1.0.0',
        exportedAt: json['exported_at']?.toString() ?? '',
        day: json['day']?.toString() ?? '',
        entries: (json['games'] as List?)
                ?.whereType<Map>()
                .map((e) => GameBoxEntry.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const <GameBoxEntry>[],
      );
}

/// 从官方只读接口拉取脱敏 Box；任何单游戏风控/异常均安全降级。
class BoxFetcher {
  BoxFetcher({Transport? transport}) : _http = transport ?? DioTransport();

  final Transport _http;

  Future<PlayerBoxSnapshot> fetchAll({
    required SignRepository repository,
    required SecureStore credentials,
  }) async {
    final day = SignRepository.day();
    final accounts = await repository.accounts();
    final records = await repository.records(day);
    final entries = <GameBoxEntry>[];

    for (final account in accounts) {
      if (account.bindingPending || account.authState == 'pending') continue;
      Map<String, dynamic> cred;
      try {
        cred = GameCatalog.scope(
          account.provider,
          account.gameIds,
          await credentials.read(account.id),
        );
      } catch (_) {
        entries.add(_localFallbackEntry(account, records, '本地授权不可用，未联网拉取'));
        continue;
      }

      Future<void> persist() => credentials.save(account.id, cred);

      try {
        switch (account.provider) {
          case 'skland':
            entries.addAll(
              await _fetchSkland(account, cred, persist, records),
            );
            break;
          case 'miyoushe':
            entries.addAll(
              await _fetchMiyoushe(account, cred, persist, records),
            );
            break;
          case 'kurobbs':
            entries.addAll(
              await _fetchKuro(account, cred, persist, records),
            );
            break;
          default:
            entries.addAll(
              await _fetchGeneric(account, cred, persist, records),
            );
            break;
        }
      } catch (_) {
        entries.add(_localFallbackEntry(account, records, '官方只读接口暂不可用，已导出本地记录'));
      }
    }

    return PlayerBoxSnapshot(
      exportedAt: SignRepository.now(),
      day: day,
      entries: entries,
    );
  }

  GameBoxEntry _localFallbackEntry(
    Account account,
    List<CheckRecord> records,
    String note,
  ) {
    final matched = records.where((r) => r.accountId == account.id).toList();
    final status = matched.isEmpty ? 'unknown' : matched.first.status;
    final msg = matched.isEmpty ? '' : matched.first.message;
    final title = account.gameIds.isNotEmpty
        ? (GameCatalog.find(account.gameIds.first)?.title ?? account.provider)
        : account.provider;
    return GameBoxEntry(
      accountId: account.id,
      accountNickname: account.nickname,
      provider: account.provider,
      gameId: account.gameIds.isNotEmpty ? account.gameIds.first : '',
      gameTitle: title,
      roleUid: '',
      roleName: account.nickname,
      todayCheckinStatus: status,
      todayCheckinMessage: msg,
      source: 'local',
      note: note,
    );
  }

  CheckRecord? _findRecord(
    List<CheckRecord> records,
    String accountId,
    String needle,
  ) {
    for (final r in records) {
      if (r.accountId == accountId && r.targetId.contains(needle)) {
        return r;
      }
    }
    return null;
  }

  Future<List<GameBoxEntry>> _fetchSkland(
    Account account,
    Map<String, dynamic> cred,
    Future<void> Function() persist,
    List<CheckRecord> records,
  ) async {
    final adapter = SklandAdapter(_http);
    final binding = await adapter.fetchBinding(cred, persist);
    if ((binding['code']?.toString() ?? '') != '0') {
      return [_localFallbackEntry(account, records, '森空岛角色列表读取未完成')];
    }
    final data = binding['data'];
    final list = data is Map ? (data['list'] as List?) ?? const [] : const [];
    final out = <GameBoxEntry>[];

    for (final rawGame in list.whereType<Map>()) {
      final appCode = rawGame['appCode']?.toString() ?? '';
      if (appCode != 'arknights' && appCode != 'endfield') continue;
      final bindings = (rawGame['bindingList'] as List?) ?? const [];
      for (final rawBind in bindings.whereType<Map>()) {
        if (appCode == 'arknights') {
          final uid = rawBind['uid']?.toString() ?? '';
          final nick = rawBind['nickName']?.toString() ?? uid;
          final rec = _findRecord(records, account.id, 'arknights|$uid');
          final chars = <BoxCharacter>[];
          String source = 'official_roles';
          String note = '';
          int? level;
          try {
            final info = await adapter.fetchArknightsInfo(cred, uid, persist);
            if ((info['code']?.toString() ?? '') == '0' && info['data'] is Map) {
              final d = (info['data'] as Map).cast<String, dynamic>();
              final status = d['status'];
              if (status is Map) {
                level = (status['level'] as num?)?.toInt();
              }
              final infoMap = d['charInfoMap'] is Map
                  ? (d['charInfoMap'] as Map).cast<String, dynamic>()
                  : const <String, dynamic>{};
              final rawChars = (d['chars'] as List?) ?? const [];
              for (final item in rawChars.whereType<Map>()) {
                final charId = item['charId']?.toString() ?? '';
                final meta = infoMap[charId] is Map
                    ? (infoMap[charId] as Map).cast<String, dynamic>()
                    : const <String, dynamic>{};
                final name = meta['name']?.toString() ?? charId;
                final rarityRaw = (meta['rarity'] as num?)?.toInt();
                chars.add(BoxCharacter(
                  id: charId,
                  name: name,
                  // 明日方舟底层 rarity 从 0 起算（5 表示六星干员）。
                  rarity: rarityRaw != null ? rarityRaw + 1 : null,
                  level: (item['level'] as num?)?.toInt(),
                  rank: (item['potentialRank'] as num?)?.toInt(),
                  profession: meta['profession']?.toString(),
                  extra: <String, dynamic>{
                    if (item['evolvePhase'] != null)
                      'evolvePhase': item['evolvePhase'],
                    if (item['mainSkillLvl'] != null)
                      'mainSkillLvl': item['mainSkillLvl'],
                  },
                ));
              }
              source = 'official_detail';
            } else {
              note = '干员详情未开放或需重新验证，仅导出角色概要';
            }
          } catch (_) {
            note = '干员详情拉取失败，已降级为角色概要';
          }
          out.add(GameBoxEntry(
            accountId: account.id,
            accountNickname: account.nickname,
            provider: 'skland',
            gameId: 'arknights',
            gameTitle: '明日方舟',
            roleUid: uid,
            roleName: nick,
            region: rawBind['channelName']?.toString() ?? '',
            level: level,
            todayCheckinStatus: rec?.status ?? 'unknown',
            todayCheckinMessage: rec?.message ?? '',
            source: source,
            characters: chars,
            note: note,
          ));
        } else {
          final roles = (rawBind['roles'] as List?)?.whereType<Map>().toList() ??
              (rawBind['defaultRole'] is Map
                  ? [(rawBind['defaultRole'] as Map)]
                  : const []);
          for (final role in roles) {
            final rid = role['roleId']?.toString() ?? '';
            final nick = role['nickname']?.toString() ?? rid;
            final server = role['serverId']?.toString() ?? '';
            final rec = _findRecord(records, account.id, 'endfield|$rid');
            out.add(GameBoxEntry(
              accountId: account.id,
              accountNickname: account.nickname,
              provider: 'skland',
              gameId: 'endfield',
              gameTitle: '终末地',
              roleUid: rid,
              roleName: nick,
              region: server,
              todayCheckinStatus: rec?.status ?? 'unknown',
              todayCheckinMessage: rec?.message ?? '',
              source: 'official_roles',
              note: '终末地暂导出已绑定角色概要与签到状态',
            ));
          }
        }
      }
    }
    return out.isEmpty
        ? [_localFallbackEntry(account, records, '未读取到森空岛绑定角色')]
        : out;
  }

  Future<List<GameBoxEntry>> _fetchMiyoushe(
    Account account,
    Map<String, dynamic> cred,
    Future<void> Function() persist,
    List<CheckRecord> records,
  ) async {
    final adapter = MiyousheAdapter(_http);
    final targets = await adapter.targets(cred, persist);
    final out = <GameBoxEntry>[];
    final cookie = cred['cookie']?.toString() ?? '';
    final deviceId = cred['deviceId']?.toString() ??
        '00000000-0000-0000-0000-000000000000';

    for (final t in targets) {
      if (t.id == 'no-roles') continue;
      final parts = t.id.split('|');
      if (parts.length != 3) continue;
      final gameId = parts[0];
      final uid = parts[1];
      final region = parts[2];
      final title = GameCatalog.find(gameId)?.title ?? gameId;
      final rec = _findRecord(records, account.id, t.id);
      final chars = <BoxCharacter>[];
      String source = 'official_roles';
      String note = '';

      if (cookie.isNotEmpty) {
        try {
          if (gameId == 'genshin') {
            final body = jsonEncode({'role_id': uid, 'server': region});
            final r = await _http.call(
              'POST',
              'https://api-takumi-record.mihoyo.com/game_record/app/genshin/api/character/list',
              headers: {
                'Cookie': cookie,
                'DS': Signing.mys(Signing.now(), Signing.nonce(6).toLowerCase()),
                'x-rpc-app_version': '2.109.0',
                'x-rpc-client_type': '5',
                'x-rpc-device_id': deviceId,
                'User-Agent': 'Mozilla/5.0 (Linux; Android 12) miHoYoBBS/2.109.0',
              },
              body: body,
            );
            if ((r['retcode']?.toString() ?? '') == '0' && r['data'] is Map) {
              final list = (r['data']['list'] as List?) ?? const [];
              for (final item in list.whereType<Map>()) {
                chars.add(BoxCharacter(
                  id: item['id']?.toString() ?? '',
                  name: item['name']?.toString() ?? '',
                  rarity: (item['rarity'] as num?)?.toInt(),
                  level: (item['level'] as num?)?.toInt(),
                  rank: (item['actived_constellation_num'] as num?)?.toInt(),
                  element: item['element']?.toString(),
                  profession: item['weapon_type']?.toString(),
                ));
              }
              source = 'official_detail';
            } else {
              note = '原神角色详情需要米游社战绩权限或验证（业务码 ${r['retcode']}），已导出概要';
            }
          } else {
            note = '已导出角色概要与签到状态（详细 Box 可在后续按需扩展）';
          }
        } catch (_) {
          note = '米游社角色详情请求受限，已降级为角色概要';
        }
      }

      out.add(GameBoxEntry(
        accountId: account.id,
        accountNickname: account.nickname,
        provider: 'miyoushe',
        gameId: gameId,
        gameTitle: title,
        roleUid: uid,
        roleName: t.name.contains('·') ? t.name.split('·').last.trim() : t.name,
        region: region,
        todayCheckinStatus: rec?.status ?? 'unknown',
        todayCheckinMessage: rec?.message ?? '',
        source: source,
        characters: chars,
        note: note,
      ));
    }
    return out.isEmpty
        ? [_localFallbackEntry(account, records, '未读取到米游社绑定角色')]
        : out;
  }

  Future<List<GameBoxEntry>> _fetchKuro(
    Account account,
    Map<String, dynamic> cred,
    Future<void> Function() persist,
    List<CheckRecord> records,
  ) async {
    final adapter = KuroBBSAdapter(_http);
    final out = <GameBoxEntry>[];
    for (final gid in const ['3', '2']) {
      final gameId = gid == '3' ? 'wuwa' : 'pgr';
      if (account.gameIds.isNotEmpty && !account.gameIds.contains(gameId)) {
        continue;
      }
      final roles = await adapter.fetchRoleDetails(cred, gid, persist);
      for (final role in roles) {
        final roleId = role['roleId']?.toString() ?? '';
        if (roleId.isEmpty) continue;
        final rec = _findRecord(records, account.id, 'game|$gid|$roleId');
        out.add(GameBoxEntry(
          accountId: account.id,
          accountNickname: account.nickname,
          provider: 'kurobbs',
          gameId: gameId,
          gameTitle: gid == '3' ? '鸣潮' : '战双帕弥什',
          roleUid: roleId,
          roleName: role['roleName']?.toString() ?? roleId,
          region: role['serverName']?.toString() ??
              (role['serverId']?.toString() ?? ''),
          level: (role['roleLevel'] as num?)?.toInt(),
          todayCheckinStatus: rec?.status ?? 'unknown',
          todayCheckinMessage: rec?.message ?? '',
          source: 'official_roles',
          note: '库街区当前导出角色概要与今日签到状态',
        ));
      }
    }
    return out.isEmpty
        ? [_localFallbackEntry(account, records, '未读取到库街区绑定角色')]
        : out;
  }

  Future<List<GameBoxEntry>> _fetchGeneric(
    Account account,
    Map<String, dynamic> cred,
    Future<void> Function() persist,
    List<CheckRecord> records,
  ) async {
    final adapter = officialAdapters(_http)[account.provider];
    if (adapter == null) {
      return [_localFallbackEntry(account, records, '暂未接入该平台')];
    }
    final targets = await adapter.targets(cred, persist);
    final out = <GameBoxEntry>[];
    for (final t in targets) {
      if (t.id == 'no-roles' || t.id.startsWith('community|')) continue;
      final gameId =
          GameCatalog.gameForTarget(account.provider, t.id) ??
              (account.gameIds.isNotEmpty ? account.gameIds.first : '');
      final title = GameCatalog.find(gameId)?.title ?? account.provider;
      final rec = _findRecord(records, account.id, t.id);
      final parts = t.id.split('|');
      out.add(GameBoxEntry(
        accountId: account.id,
        accountNickname: account.nickname,
        provider: account.provider,
        gameId: gameId,
        gameTitle: title,
        roleUid: parts.length >= 3 ? parts[2] : '',
        roleName: t.name,
        todayCheckinStatus: rec?.status ?? 'unknown',
        todayCheckinMessage: rec?.message ?? '',
        source: 'official_roles',
      ));
    }
    return out.isEmpty
        ? [_localFallbackEntry(account, records, '未读取到角色概要')]
        : out;
  }
}

/// 将脱敏后的 Box 快照持久化到应用文档目录，便于离线读取与分享给 AI 助手。
class BoxStore {
  static const String jsonFileName = 'hoshiori_box.json';
  static const String markdownFileName = 'hoshiori_box.md';

  Future<Directory> _dir() => getApplicationDocumentsDirectory();

  Future<({String jsonPath, String mdPath})> save(
    PlayerBoxSnapshot snapshot,
  ) async {
    final dir = await _dir();
    final jsonFile = File('${dir.path}${Platform.pathSeparator}$jsonFileName');
    final mdFile =
        File('${dir.path}${Platform.pathSeparator}$markdownFileName');
    await jsonFile.writeAsString(snapshot.toPrettyJson());
    await mdFile.writeAsString(snapshot.toMarkdown());
    return (jsonPath: jsonFile.path, mdPath: mdFile.path);
  }

  Future<PlayerBoxSnapshot?> load() async {
    try {
      final dir = await _dir();
      final jsonFile = File('${dir.path}${Platform.pathSeparator}$jsonFileName');
      if (!await jsonFile.exists()) return null;
      final raw = jsonDecode(await jsonFile.readAsString());
      if (raw is Map) {
        return PlayerBoxSnapshot.fromJson(raw.cast<String, dynamic>());
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// 默认关闭的只读 HTTP + 精简 MCP 服务，供局域网/本机 AI 助手读取脱敏 Box。
///
/// 安全约束：
/// - 默认不启动，仅由用户在界面主动开启；
/// - 每次启动生成随机访问口令 `token`（通过 `?token=...` 或 Bearer 请求头校验）；
/// - 绝不暴露任何授权凭据、密码或写入能力。
class BoxLocalServer {
  BoxLocalServer({required this.snapshotProvider, this.port = 18765});

  final PlayerBoxSnapshot? Function() snapshotProvider;
  final int port;

  HttpServer? _server;
  String _token = '';
  String _boundAddress = '';

  bool get isRunning => _server != null;
  String get token => _token;
  int get activePort => _server?.port ?? port;
  String get address => _boundAddress;

  String get boxJsonUrl =>
      isRunning ? 'http://$_boundAddress:$activePort/box.json?token=$_token' : '';
  String get boxMarkdownUrl =>
      isRunning ? 'http://$_boundAddress:$activePort/box.md?token=$_token' : '';
  String get mcpUrl =>
      isRunning ? 'http://$_boundAddress:$activePort/mcp?token=$_token' : '';

  static String _randomToken() {
    const alphabet =
        'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List<String>.generate(
      16,
      (_) => alphabet[rnd.nextInt(alphabet.length)],
    ).join();
  }

  Future<String> _resolveLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            return addr.address;
          }
        }
      }
    } catch (_) {
      // 忽略网卡枚举失败，回退至回环地址。
    }
    return '127.0.0.1';
  }

  Future<void> start({bool lanVisible = true}) async {
    if (_server != null) return;
    _token = _randomToken();
    final bindAddr =
        lanVisible ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;
    _server = await HttpServer.bind(bindAddr, port);
    _boundAddress = lanVisible ? await _resolveLanIp() : '127.0.0.1';
    unawaited(_serve(_server!));
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _token = '';
    _boundAddress = '';
    if (s != null) {
      await s.close(force: true);
    }
  }

  bool _authorized(HttpRequest req) {
    final queryToken = req.uri.queryParameters['token'] ?? '';
    if (queryToken == _token && _token.isNotEmpty) return true;
    final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (auth == 'Bearer $_token' && _token.isNotEmpty) return true;
    return false;
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      try {
        final res = req.response;
        res.headers.set('X-Content-Type-Options', 'nosniff');
        res.headers.set('Cache-Control', 'no-store');
        final path = req.uri.path;

        if (req.method == 'GET' && path == '/health') {
          await _writeJson(res, HttpStatus.ok, {
            'ok': true,
            'service': 'hoshiori-box',
            'read_only': true,
          });
          continue;
        }

        if (!_authorized(req)) {
          await _writeJson(res, HttpStatus.unauthorized, {
            'error': 'missing or invalid token',
          });
          continue;
        }

        final snapshot = snapshotProvider();
        if (req.method == 'GET' && path == '/box.json') {
          if (snapshot == null) {
            await _writeJson(res, HttpStatus.notFound, {'error': 'box_empty'});
          } else {
            await _writeJson(res, HttpStatus.ok, snapshot.toJson());
          }
          continue;
        }

        if (req.method == 'GET' && path == '/box.md') {
          res.statusCode =
              snapshot == null ? HttpStatus.notFound : HttpStatus.ok;
          res.headers.contentType =
              ContentType('text', 'markdown', charset: 'utf-8');
          res.write(snapshot?.toMarkdown() ?? 'Box 尚未同步，请先在 Hoshiori 内刷新。');
          await res.close();
          continue;
        }

        if (req.method == 'POST' && path == '/mcp') {
          await _handleMcp(req, snapshot);
          continue;
        }

        await _writeJson(res, HttpStatus.notFound, {'error': 'not_found'});
      } catch (_) {
        try {
          req.response.statusCode = HttpStatus.internalServerError;
          await req.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _handleMcp(
    HttpRequest req,
    PlayerBoxSnapshot? snapshot,
  ) async {
    final res = req.response;
    final rawBody = await utf8.decoder.bind(req).join();
    Map<String, dynamic> body;
    try {
      body = (jsonDecode(rawBody) as Map).cast<String, dynamic>();
    } catch (_) {
      await _writeJson(res, HttpStatus.badRequest, {
        'jsonrpc': '2.0',
        'id': null,
        'error': {'code': -32700, 'message': 'Parse error'},
      });
      return;
    }

    final id = body['id'];
    final method = body['method']?.toString() ?? '';
    switch (method) {
      case 'initialize':
        await _writeJson(res, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': '2024-11-05',
            'serverInfo': {'name': 'hoshiori-box', 'version': '1.0.0'},
            'capabilities': {'tools': {}},
          },
        });
        return;
      case 'tools/list':
        await _writeJson(res, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tools': [
              {
                'name': 'get_hoshiori_box',
                'description':
                    '只读获取星栞 Hoshiori 中已同步的游戏角色 Box 与今日签到状态（已脱敏，不含任何凭据）。',
                'inputSchema': {
                  'type': 'object',
                  'properties': {
                    'format': {
                      'type': 'string',
                      'enum': ['markdown', 'json'],
                      'default': 'markdown',
                    }
                  },
                },
              }
            ],
          },
        });
        return;
      case 'tools/call':
        final params = body['params'] is Map
            ? (body['params'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
        final name = params['name']?.toString() ?? '';
        if (name != 'get_hoshiori_box') {
          await _writeJson(res, HttpStatus.ok, {
            'jsonrpc': '2.0',
            'id': id,
            'error': {'code': -32601, 'message': 'Unknown tool: $name'},
          });
          return;
        }
        final args = params['arguments'] is Map
            ? (params['arguments'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
        final format = args['format']?.toString() ?? 'markdown';
        final text = snapshot == null
            ? '当前 Box 为空，请先在 Hoshiori 内点「同步 Box」。'
            : (format == 'json'
                ? snapshot.toPrettyJson()
                : snapshot.toMarkdown());
        await _writeJson(res, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'content': [
              {'type': 'text', 'text': text},
            ],
          },
        });
        return;
      default:
        await _writeJson(res, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Method not found: $method'},
        });
        return;
    }
  }

  Future<void> _writeJson(
    HttpResponse res,
    int status,
    Map<String, dynamic> payload,
  ) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(payload));
    await res.close();
  }
}
