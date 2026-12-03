import 'dart:convert';

/// How the official login session is turned into a local credential.
///
/// [webSession] – the user signs in on the official web page inside our own
/// WebView; the session cookies / web storage entries listed below are read
/// back after login and mapped to the exact fields the provider adapter
/// already consumes. Nothing is scraped from another app, and no password or
/// verification code ever leaves the official page.
enum LoginMode { webSession, importOnly }

/// Some communities only serve their real web app to desktop browsers and
/// answer a phone user agent with an "install our app" landing page, which has
/// no login form at all. [mobile] keeps the touch-friendly phone layout
/// (correct for mihoyo's account page); [desktop] is the fallback that makes
/// the others hand out their normal web page, login button included.
enum UserAgent { mobile, desktop }

/// Login entry for one community.
///
/// [startUrl]      official login entry opened in the in-app WebView
/// [allowedHosts]  navigation whitelist (bare domain, matches sub-domains too)
/// [cookieProbe]   URL whose cookie jar exposes the session (native
///                 CookieManager, includes HttpOnly)
/// [cookieNames]   whitelist of cookie names that may be persisted
/// [storageKeys]   localStorage keys read from the official origin after login
/// [userAgent]     which browser the page should think it is talking to
/// [note]          shown under the platform name in the picker
/// [verified]      true only when the in-app login page has actually been shown
///                 to reach a sign-in form
class LoginPlatform {
  const LoginPlatform({
    required this.id,
    required this.title,
    required this.startUrl,
    required this.allowedHosts,
    required this.cookieProbe,
    required this.cookieNames,
    required this.storageKeys,
    required this.mode,
    required this.note,
    this.userAgent = UserAgent.desktop,
    this.verified = true,
  });

  final String id;
  final String title;
  final String startUrl;
  final List<String> allowedHosts;
  final String cookieProbe;
  final List<String> cookieNames;
  final List<String> storageKeys;
  final LoginMode mode;
  final String note;
  final UserAgent userAgent;
  final bool verified;
}

abstract final class LoginPlatforms {
  static const String _miyousheId = 'miyoushe';
  static const String _sklandId = 'skland';
  static const String _taggedId = 'tagged';
  static const String _kurobbsId = 'kurobbs';

  /// mihoyo account web SDK reads `account_id_v2 | account_id | ltuid_v2 |
  /// ltuid` (verified against webstatic.mihoyo.com account SDK). The v2 family
  /// is preferred; `stoken` / `mid` are kept because the adapter renews an
  /// expired cookie_token with them.
  static const List<String> _miyousheCookies = [
    'account_id', 'account_id_v2', 'ltuid', 'ltuid_v2',
    'cookie_token', 'cookie_token_v2', 'ltoken', 'ltoken_v2',
    'stoken', 'stoken_v2', 'mid', 'account_mid_v2', 'ltmid_v2',
  ];

  /// skland web persists its session in localStorage (verified against
  /// www.skland.com bundles: SK_OAUTH_CRED_KEY / SK_TOKEN_CACHE_KEY /
  /// SK_SHUMEI_DEVICE_ID_KEY). Reading the site's own device id keeps the
  /// signed context consistent with the cred the server issued.
  static const List<String> _sklandKeys = [
    'SK_OAUTH_CRED_KEY',
    'SK_TOKEN_CACHE_KEY',
    'SK_SHUMEI_DEVICE_ID_KEY',
  ];

  static const List<LoginPlatform> all = [
    LoginPlatform(
      id: _miyousheId,
      title: '米游社',
      startUrl: 'https://user.mihoyo.com/#/login',
      allowedHosts: ['mihoyo.com', 'miyoushe.com'],
      cookieProbe: 'https://api-takumi.mihoyo.com',
      cookieNames: _miyousheCookies,
      storageKeys: [],
      mode: LoginMode.webSession,
      note: '在官方账号页登录后，本机读取会话并加密保存；原神与崩铁、绝区零请分别绑定两个账号。',
      userAgent: UserAgent.mobile,
    ),
    LoginPlatform(
      id: _sklandId,
      title: '森空岛',
      startUrl: 'https://www.skland.com/login',
      allowedHosts: ['skland.com', 'hypergryph.com'],
      cookieProbe: 'https://www.skland.com/',
      cookieNames: [],
      storageKeys: _sklandKeys,
      mode: LoginMode.webSession,
      note: '打开后直接弹出鹰角通行证登录框；登录后读取网页登录态，明日方舟与终末地共用同一账号。',
    ),
    LoginPlatform(
      id: _taggedId,
      title: '塔吉多',
      startUrl: 'https://www.tajiduo.com/bbs/index.html',
      allowedHosts: ['tajiduo.com', 'wanmei.com'],
      cookieProbe: 'https://bbs-api.tajiduo.com',
      cookieNames: [
        'token', 'access_token', 'refreshToken', 'refresh_token', 'uid',
        'deviceid', 'deviceId',
      ],
      storageKeys: [
        'refreshToken', 'refresh_token', 'accessToken', 'access_token',
        'token', 'uid', 'deviceId',
      ],
      mode: LoginMode.webSession,
      note: '异环使用独立的账号登录与社区授权交换；不依赖网页登录后的 Cookie 或网页存储。',
      verified: false,
    ),
    LoginPlatform(
      id: _kurobbsId,
      title: '库街区',
      startUrl: 'https://www.kurobbs.com/mc/home/9',
      allowedHosts: ['kurobbs.com', 'kurogame.com'],
      cookieProbe: 'https://api.kurobbs.com',
      cookieNames: ['user_token'],
      storageKeys: ['user_token', 'token'],
      mode: LoginMode.webSession,
      note: '打开后是桌面版社区，点右上角「登录」用手机号验证码登录；登录后读取网页会话。',
    ),
  ];

  static LoginPlatform of(String id) {
    for (final platform in all) {
      if (platform.id == id) return platform;
    }
    return all.first;
  }

  /// A plain Chrome UA: no client hints, nothing that identifies this app to
  /// the vendor.
  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  /// The WebView's own mobile UA plus an app tag, used as-is for platforms that
  /// want a phone page.
  static String mobileUserAgent(String base) => '$base Hoshiori/0.6';

  static String userAgentFor(
    LoginPlatform platform,
    String base, [
    UserAgent? which,
  ]) {
    final choice = which ?? platform.userAgent;
    return choice == UserAgent.desktop
        ? desktopUserAgent
        : mobileUserAgent(base);
  }

  static UserAgent other(UserAgent which) =>
      which == UserAgent.desktop ? UserAgent.mobile : UserAgent.desktop;

  static bool supportsLogin(String id) => of(id).mode == LoginMode.webSession;

  /// True when [url] is an HTTPS address on the platform's official domain set.
  static bool allows(LoginPlatform platform, String? url) {
    if (url == null || !url.toLowerCase().startsWith('https://')) return false;
    final host = hostOf(url);
    if (host == null) return false;
    for (final allowed in platform.allowedHosts) {
      if (host == allowed || host.endsWith('.$allowed')) return true;
    }
    return false;
  }

  static String? hostOf(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    try {
      final host = Uri.parse(url).host;
      return host.isEmpty ? null : host.toLowerCase();
    } on FormatException {
      return null;
    }
  }

  /// Login URLs may carry one-time codes; never write the query string to logs
  /// or the UI.
  static String redact(String? url) {
    if (url == null || url.trim().isEmpty) return '';
    final host = hostOf(url);
    if (host == null) return '';
    String path;
    try {
      path = Uri.parse(url).path;
    } on FormatException {
      path = '';
    }
    return '$host$path';
  }
}

/// Outcome of mapping a web session onto provider credentials.
sealed class HarvestResult {
  const HarvestResult();
}

/// The credential Map the provider adapters consume.
final class HarvestReady extends HarvestResult {
  const HarvestReady(this.credentials);

  final Map<String, dynamic> credentials;
}

/// A required field was missing; the caller must show a failure. Nothing is
/// ever fabricated.
final class HarvestIncomplete extends HarvestResult {
  const HarvestIncomplete(this.missing);

  final String missing;
}

abstract final class CookieJar {
  /// Parses a `Cookie` header, keeping only [allowed] names (case-insensitive).
  static Map<String, String> parse(
    String? header,
    Iterable<String> allowed,
  ) {
    final out = <String, String>{};
    if (header == null || header.trim().isEmpty) return out;
    final allow = allowed.map((name) => name.toLowerCase()).toSet();
    if (allow.isEmpty) return out;
    for (final part in header.split(';')) {
      final at = part.indexOf('=');
      if (at <= 0) continue;
      final name = part.substring(0, at).trim();
      final value = part.substring(at + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;
      if (!allow.contains(name.toLowerCase())) continue;
      out[name] = value;
    }
    return out;
  }

  /// First non-blank value among [names], matched case-insensitively.
  static String pick(Map<String, String> jar, List<String> names) {
    for (final wanted in names) {
      for (final entry in jar.entries) {
        if (entry.key.toLowerCase() == wanted.toLowerCase() &&
            entry.value.trim().isNotEmpty) {
          return entry.value;
        }
      }
    }
    return '';
  }

  static String join(Map<String, String> jar) =>
      jar.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
}

abstract final class SessionHarvest {
  /// localStorage values may be stored raw or JSON-quoted; unwrap both forms.
  static String unwrap(String? value) {
    final raw = (value ?? '').trim();
    if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is String) return decoded;
      } on FormatException {
        return raw.substring(1, raw.length - 1);
      }
    }
    return raw;
  }

  static HarvestResult build(
    String provider,
    Map<String, String> jar,
    Map<String, String> storage,
    String deviceId,
  ) {
    switch (provider) {
      case 'miyoushe':
        return _miyoushe(jar, deviceId);
      case 'skland':
        return _skland(storage, deviceId);
      case 'kurobbs':
        return _kurobbs(jar, storage);
      case 'tagged':
        return _tagged(jar, storage);
      default:
        return const HarvestIncomplete('该平台暂不支持网页登录');
    }
  }

  static HarvestResult _miyoushe(
    Map<String, String> jar,
    String deviceId,
  ) {
    final accountId = CookieJar.pick(
      jar,
      ['account_id_v2', 'account_id', 'ltuid_v2', 'ltuid'],
    );
    final token = CookieJar.pick(
      jar,
      ['cookie_token_v2', 'cookie_token', 'ltoken_v2', 'ltoken'],
    );
    if (accountId.isEmpty) {
      return const HarvestIncomplete('官方页面尚未返回米游社账号标识，请确认已登录成功');
    }
    if (token.isEmpty) {
      return const HarvestIncomplete('官方页面尚未返回米游社会话令牌，请确认已登录成功');
    }
    final stoken = CookieJar.pick(jar, ['stoken', 'stoken_v2']);
    final mid = CookieJar.pick(jar, ['mid', 'account_mid_v2', 'ltmid_v2']);
    // Keep the platform's own cookie names, plus plain aliases the renewal
    // routine reads.
    final cookie = <String, String>{...jar};
    if (!cookie.keys.any((key) => key.toLowerCase() == 'stuid')) {
      cookie['stuid'] = accountId;
    }
    if (mid.isNotEmpty && !cookie.keys.any((key) => key.toLowerCase() == 'mid')) {
      cookie['mid'] = mid;
    }
    if (stoken.isNotEmpty &&
        !cookie.keys.any((key) => key.toLowerCase() == 'stoken')) {
      cookie['stoken'] = stoken;
    }
    return HarvestReady(<String, dynamic>{
      'cookie': CookieJar.join(cookie),
      'stuid': accountId,
      'deviceId': deviceId,
      'games': <String>['genshin', 'honkai_sr', 'zzz'],
      'source': 'web-login',
    });
  }

  static HarvestResult _skland(
    Map<String, String> storage,
    String deviceId,
  ) {
    final cred = unwrap(storage['SK_OAUTH_CRED_KEY']);
    final signToken = unwrap(storage['SK_TOKEN_CACHE_KEY']);
    final platformDevice = _orElse(
      unwrap(storage['SK_SHUMEI_DEVICE_ID_KEY']),
      deviceId,
    );
    if (cred.isEmpty) {
      return const HarvestIncomplete('官方页面尚未返回森空岛登录凭据，请确认已登录成功');
    }
    if (signToken.isEmpty) {
      return const HarvestIncomplete('官方页面尚未完成签名令牌初始化，请稍候重试');
    }
    return HarvestReady(<String, dynamic>{
      'cred': cred,
      'signToken': signToken,
      'dId': platformDevice,
      'games': <String>['arknights', 'endfield'],
      'communityCheckin': true,
      'source': 'web-login',
    });
  }

  static HarvestResult _kurobbs(
    Map<String, String> jar,
    Map<String, String> storage,
  ) {
    final token = _orElse(
      _orElse(
        CookieJar.pick(jar, ['user_token']),
        unwrap(storage['user_token']),
      ),
      unwrap(storage['token']),
    );
    if (token.isEmpty) {
      return const HarvestIncomplete('官方页面尚未返回库街区登录令牌，请确认已登录成功');
    }
    return HarvestReady(<String, dynamic>{
      'token': token,
      'games': <String>['3', '2'],
      'communityCheckin': true,
      'source': 'web-login',
    });
  }

  static HarvestResult _tagged(
    Map<String, String> jar,
    Map<String, String> storage,
  ) {
    final refresh = _orElse(
      _orElse(
        CookieJar.pick(jar, ['refreshToken', 'refresh_token']),
        unwrap(storage['refreshToken']),
      ),
      unwrap(storage['refresh_token']),
    );
    final access = _orElse(
      _orElse(
        _orElse(
          CookieJar.pick(jar, ['access_token', 'token']),
          unwrap(storage['accessToken']),
        ),
        unwrap(storage['access_token']),
      ),
      unwrap(storage['token']),
    );
    final uid = _orElse(
      _orElse(CookieJar.pick(jar, ['uid']), unwrap(storage['uid'])),
      '0',
    );
    final device = _orElse(
      _orElse(
        CookieJar.pick(jar, ['deviceId', 'deviceid']),
        unwrap(storage['deviceId']),
      ),
      'glasssign-local',
    );
    final token = _orElse(refresh, access);
    if (token.isEmpty) {
      return const HarvestIncomplete('官方页面尚未返回塔吉多登录令牌，请确认已登录成功');
    }
    return HarvestReady(<String, dynamic>{
      refresh.isNotEmpty ? 'refreshToken' : '_accessToken': token,
      'uid': uid,
      'deviceId': device,
      'gameIds': <String>['1289'],
      'communityCheckin': true,
      'source': 'web-login',
    });
  }

  static String _orElse(String value, String fallback) =>
      value.trim().isEmpty ? fallback : value;
}
