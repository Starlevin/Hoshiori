import 'dart:convert';

class GameChoice {
  const GameChoice(this.id, this.title, this.provider, [String? protocolId])
      : protocolId = protocolId ?? id;

  final String id;
  final String title;
  final String provider;
  final String protocolId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GameChoice &&
          other.id == id &&
          other.title == title &&
          other.provider == provider &&
          other.protocolId == protocolId;

  @override
  int get hashCode => Object.hash(id, title, provider, protocolId);

  @override
  String toString() =>
      'GameChoice(id: $id, title: $title, provider: $provider, protocolId: $protocolId)';
}

/// A user binds one game; the community remains an internal transport detail.
abstract final class GameCatalog {
  static const List<GameChoice> all = [
    GameChoice('genshin', '原神', 'miyoushe'),
    GameChoice('honkai_sr', '崩坏：星穹铁道', 'miyoushe'),
    GameChoice('zzz', '绝区零', 'miyoushe'),
    GameChoice('honkai3', '崩坏3', 'miyoushe'),
    GameChoice('arknights', '明日方舟', 'skland'),
    GameChoice('endfield', '终末地', 'skland'),
    GameChoice('nte', '异环', 'tagged', '1289'),
    GameChoice('wuwa', '鸣潮', 'kurobbs', '3'),
    GameChoice('pgr', '战双帕弥什', 'kurobbs', '2'),
  ];

  static GameChoice? find(String id) {
    for (final game in all) {
      if (game.id == id) return game;
    }
    return null;
  }

  static GameChoice firstFor(String provider) =>
      all.firstWhere((game) => game.provider == provider);

  static List<String> idsFor(String provider) => all
      .where((game) => game.provider == provider)
      .map((game) => game.id)
      .toList();

  static List<String> inferLegacy(
      String provider, Map<String, dynamic> source) {
    final key = provider == 'tagged' ? 'gameIds' : 'games';
    final raw = source[key];
    if (raw is! List) {
      return idsFor(provider).where((id) => id != 'honkai3').toList();
    }
    final values = raw.map((value) => value?.toString() ?? '').toSet();
    return all
        .where((game) =>
            game.provider == provider && values.contains(game.protocolId))
        .map((game) => game.id)
        .toList();
  }

  static String? gameForTarget(String provider, String target) {
    final parts = target.split('|');
    switch (provider) {
      case 'miyoushe':
      case 'skland':
        final game = find(parts.first);
        return game != null && game.provider == provider ? game.id : null;
      case 'tagged':
      case 'kurobbs':
        if (parts.length >= 3 && parts[0] == 'game') {
          for (final game in all) {
            if (game.provider == provider && game.protocolId == parts[1]) {
              return game.id;
            }
          }
        }
        return null;
      default:
        return null;
    }
  }

  static Map<String, dynamic> scope(
      String provider, Object gameIds, Map<String, dynamic> source) {
    if (gameIds is String) {
      return _scopeSingle(provider, gameIds, source);
    }
    if (gameIds is List) {
      return _scopeMany(provider, gameIds.cast<String>(), source);
    }
    throw ArgumentError.value(
        gameIds, 'gameIds', 'Expected a String or List<String>');
  }

  static Map<String, dynamic> _scopeMany(
      String provider, List<String> gameIds, Map<String, dynamic> source) {
    if (gameIds.isEmpty) return _deepCopy(source);
    final seen = <String>{};
    final selected = <GameChoice>[];
    for (final id in gameIds) {
      if (!seen.add(id)) continue;
      final game = find(id);
      if (game == null) throw ArgumentError('请选择支持的游戏');
      selected.add(game);
    }
    if (!selected.every((game) => game.provider == provider)) {
      throw ArgumentError('游戏与登录平台不匹配');
    }
    final copy = _deepCopy(source);
    copy[provider == 'tagged' ? 'gameIds' : 'games'] =
        selected.map((game) => game.protocolId).toList();
    if (provider == 'tagged') {
      copy['gameId'] = selected.first.protocolId;
    }
    return copy;
  }

  static Map<String, dynamic> _scopeSingle(
      String provider, String gameId, Map<String, dynamic> source) {
    final copy = _deepCopy(source);
    if (gameId.isEmpty) return copy; // Legacy multi-game accounts retain their scope.
    final game = find(gameId);
    if (game == null) throw ArgumentError('请选择支持的游戏');
    if (game.provider != provider) throw ArgumentError('游戏与登录平台不匹配');
    copy[provider == 'tagged' ? 'gameIds' : 'games'] = [game.protocolId];
    if (provider == 'tagged') {
      copy['gameId'] = game.protocolId;
    }
    return copy;
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> source) =>
      jsonDecode(jsonEncode(source)) as Map<String, dynamic>;
}
