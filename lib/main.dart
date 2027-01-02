import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'core/update_service.dart';
import 'data/game_catalog.dart';
import 'data/models.dart';
import 'data/sign_engine.dart';
import 'login/login_platforms.dart';
import 'ui/glass.dart';
import 'ui/screens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HoshioriApp());
}

// ---------------------------------------------------------------------------
// 外观配置
// ---------------------------------------------------------------------------

enum AppThemeMode { system, light, dark }

/// 应用外观状态：不可变对象，方便设置对话框实时预览与整体保存。
class AppearanceState {
  const AppearanceState({
    this.themeMode = AppThemeMode.system,
    this.pureBlack = false,
    this.seedColor = defaultSeedColor,
    this.colorStyle = 'neutral',
    this.glassStrength = GlassStrength.standard,
    this.textScale = 1.0,
  });

  static const int defaultSeedColor = 0xFF1C1C1E;
  static const List<String> colorStyles = <String>[
    'neutral',
    'soft',
    'tinted',
    'vivid',
  ];
  static const double minTextScale = 0.85;
  static const double maxTextScale = 1.4;

  static const String _kThemeCatalogVersion = 'appearance.theme_catalog_version';
  static const String _kThemeMode = 'appearance.theme_mode';
  static const String _kPureBlack = 'appearance.pure_black';
  static const String _kSeedColor = 'appearance.seed_color';
  static const String _kColorStyle = 'appearance.color_style';
  static const String _kGlassStrength = 'appearance.glass_strength';
  static const String _kTextScale = 'appearance.text_scale';

  final AppThemeMode themeMode;
  final bool pureBlack;
  final int seedColor;
  final String colorStyle;
  final GlassStrength glassStrength;
  final double textScale;

  AppearanceState copyWith({
    AppThemeMode? themeMode,
    bool? pureBlack,
    int? seedColor,
    String? colorStyle,
    GlassStrength? glassStrength,
    double? textScale,
  }) {
    return AppearanceState(
      themeMode: themeMode ?? this.themeMode,
      pureBlack: pureBlack ?? this.pureBlack,
      seedColor: seedColor ?? this.seedColor,
      colorStyle: colorStyle ?? this.colorStyle,
      glassStrength: glassStrength ?? this.glassStrength,
      textScale: textScale ?? this.textScale,
    );
  }

  /// 传递给 Material [ColorScheme.fromSeed] 的有效种子色。
  Color get effectiveSeed {
    final Color base = Color(seedColor);
    switch (colorStyle) {
      case 'neutral':
      case 'monochrome':
        return const Color(0xFF1C1C1E);
      case 'tinted':
        return Color.lerp(base, const Color(0xFF8A8F98), 0.22) ?? base;
      case 'soft':
        return Color.lerp(base, const Color(0xFFFFF6EC), 0.30) ?? base;
      default:
        return base;
    }
  }

  static Future<AppearanceState> load() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String rawMode = prefs.getString(_kThemeMode) ?? '';
      final AppThemeMode mode = AppThemeMode.values.firstWhere(
        (AppThemeMode value) => value.name == rawMode,
        orElse: () => AppThemeMode.system,
      );
      final String rawGlass = prefs.getString(_kGlassStrength) ?? '';
      final GlassStrength strength = GlassStrength.values.firstWhere(
        (GlassStrength value) => value.name == rawGlass,
        orElse: () => GlassStrength.standard,
      );
      final String rawStyle = prefs.getString(_kColorStyle) ?? '';
      final int catalogVersion = prefs.getInt(_kThemeCatalogVersion) ?? 0;
      final int storedSeed = prefs.getInt(_kSeedColor) ?? defaultSeedColor;
      final bool wasOldBlue = catalogVersion < 1 &&
          (rawStyle.isEmpty || rawStyle == 'vivid') &&
          storedSeed == 0xFF5B8DEF;
      final String style = wasOldBlue
          ? 'neutral'
          : (colorStyles.contains(rawStyle)
              ? rawStyle
              : (rawStyle == 'monochrome' ? 'neutral' : 'neutral'));
      final int seed = wasOldBlue ? defaultSeedColor : storedSeed;
      final double scale = (prefs.getDouble(_kTextScale) ?? 1.0).clamp(
        minTextScale,
        maxTextScale,
      );
      return AppearanceState(
        themeMode: mode,
        pureBlack: prefs.getBool(_kPureBlack) ?? false,
        seedColor: seed,
        colorStyle: style,
        glassStrength: strength,
        textScale: scale,
      );
    } catch (_) {
      return const AppearanceState();
    }
  }

  Future<void> save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kThemeCatalogVersion, 1);
      await prefs.setString(_kThemeMode, themeMode.name);
      await prefs.setBool(_kPureBlack, pureBlack);
      await prefs.setInt(_kSeedColor, seedColor);
      await prefs.setString(_kColorStyle, colorStyle);
      await prefs.setString(_kGlassStrength, glassStrength.name);
      await prefs.setDouble(_kTextScale, textScale);
    } catch (_) {
      // 偏好持久化尽力而为，内存中状态仍立即生效。
    }
  }
}

ThemeMode _materialThemeMode(AppThemeMode mode) {
  switch (mode) {
    case AppThemeMode.light:
      return ThemeMode.light;
    case AppThemeMode.dark:
      return ThemeMode.dark;
    case AppThemeMode.system:
      return ThemeMode.system;
  }
}

ThemeData _buildTheme(AppearanceState appearance, Brightness brightness) {
  final bool dark = brightness == Brightness.dark;
  final bool pureBlack = appearance.pureBlack && dark;
  final bool neutral =
      appearance.colorStyle == 'neutral' || appearance.colorStyle == 'monochrome';

  final Color pageBg = pureBlack
      ? Colors.black
      : (dark ? const Color(0xFF0E0E10) : const Color(0xFFF4F5F7));
  final Color cardBg = pureBlack
      ? const Color(0xFF121214)
      : (dark ? const Color(0xFF1C1C1E) : Colors.white);

  ColorScheme scheme;
  if (neutral) {
    scheme = dark
        ? ColorScheme.dark(
            primary: const Color(0xFFF2F2F4),
            onPrimary: const Color(0xFF141416),
            primaryContainer: const Color(0xFF2C2C2E),
            onPrimaryContainer: const Color(0xFFF5F5F7),
            secondary: const Color(0xFFD1D1D6),
            onSecondary: const Color(0xFF141416),
            surface: pageBg,
            onSurface: const Color(0xFFF5F5F7),
            onSurfaceVariant: const Color(0xFF8E8E93),
            surfaceContainerLowest: cardBg,
            surfaceContainerLow: const Color(0xFF161618),
            surfaceContainer: cardBg,
            surfaceContainerHigh: const Color(0xFF242426),
            surfaceContainerHighest: const Color(0xFF2C2C2E),
            outline: const Color(0xFF48484A),
            outlineVariant: const Color(0xFF2C2C2E),
            error: const Color(0xFFFF6961),
            onError: Colors.black,
          )
        : ColorScheme.light(
            primary: const Color(0xFF1C1C1E),
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFFEEEEF0),
            onPrimaryContainer: const Color(0xFF141416),
            secondary: const Color(0xFF3A3A3C),
            onSecondary: Colors.white,
            surface: pageBg,
            onSurface: const Color(0xFF141416),
            onSurfaceVariant: const Color(0xFF6E6E73),
            surfaceContainerLowest: cardBg,
            surfaceContainerLow: const Color(0xFFF7F7F9),
            surfaceContainer: cardBg,
            surfaceContainerHigh: const Color(0xFFEEEEF1),
            surfaceContainerHighest: const Color(0xFFE5E5EA),
            outline: const Color(0xFFC7C7CC),
            outlineVariant: const Color(0xFFE6E6EB),
            error: const Color(0xFFD70015),
            onError: Colors.white,
          );
  } else {
    scheme = ColorScheme.fromSeed(
      seedColor: appearance.effectiveSeed,
      brightness: brightness,
    );
    scheme = scheme.copyWith(
      surface: pageBg,
      surfaceContainerLowest: cardBg,
      surfaceContainer: cardBg,
      surfaceContainerHigh: dark ? const Color(0xFF242426) : const Color(0xFFEEEEF1),
      surfaceContainerHighest: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
      outlineVariant: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE6E6EB),
    );
  }

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: pageBg,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: scheme.onSurface,
    ),
    dividerColor: scheme.outlineVariant,
  );
}

// ---------------------------------------------------------------------------
// 应用根组件
// ---------------------------------------------------------------------------

class HoshioriApp extends StatefulWidget {
  const HoshioriApp({super.key});

  @override
  State<HoshioriApp> createState() => _HoshioriAppState();
}

class _HoshioriAppState extends State<HoshioriApp> {
  final SignRepository _repository = SignRepository();
  final HomeController _controller = HomeController();

  AppearanceState _appearance = const AppearanceState();

  @override
  void initState() {
    super.initState();
    _restoreAppearance();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await _controller.load(_repository);
    unawaited(_controller.loadSchedulePreferences());
    await _controller.loadCachedBox();
    await _controller.loadBoxPreferences();
    if (_controller.autoSyncBox) {
      unawaited(_controller.syncBox(silent: true));
    }
    unawaited(_controller.initUpdates());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _restoreAppearance() async {
    final AppearanceState loaded = await AppearanceState.load();
    if (!mounted) return;
    setState(() {
      _appearance = loaded;
      _controller.glassStrength = loaded.glassStrength;
    });
  }

  void _updateAppearance(AppearanceState next) {
    setState(() => _appearance = next);
    _controller.glassStrength = next.glassStrength;
    unawaited(next.save());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '星栞',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(_appearance, Brightness.light),
      darkTheme: _buildTheme(_appearance, Brightness.dark),
      themeMode: _materialThemeMode(_appearance.themeMode),
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData media = MediaQuery.of(context);
        final Brightness brightness = switch (_appearance.themeMode) {
          AppThemeMode.light => Brightness.light,
          AppThemeMode.dark => Brightness.dark,
          AppThemeMode.system => media.platformBrightness,
        };
        final bool pureBlackActive =
            _appearance.pureBlack && brightness == Brightness.dark;
        final bool glassEnabled = useLiquidGlassNavigation(
          strength: _appearance.glassStrength,
          pureBlackActive: pureBlackActive,
          highContrast: media.highContrast,
        );
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(_appearance.textScale),
          ),
          child: HoshioriPrismRoot(
            seedColor: Color(_appearance.seedColor),
            brightness: brightness,
            colorStyle: _appearance.colorStyle,
            pureBlack: _appearance.pureBlack,
            strength: _appearance.glassStrength,
            glassEnabled: glassEnabled,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: _RootShell(
        controller: _controller,
        repository: _repository,
        appearance: _appearance,
        onAppearanceChanged: _updateAppearance,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 根布局：四页 + prism_ui 液态玻璃 NavigationDock + 外观设置
// ---------------------------------------------------------------------------

class _RootShell extends StatefulWidget {
  const _RootShell({
    required this.controller,
    required this.repository,
    required this.appearance,
    required this.onAppearanceChanged,
  });

  final HomeController controller;
  final SignRepository repository;
  final AppearanceState appearance;
  final ValueChanged<AppearanceState> onAppearanceChanged;

  @override
  State<_RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<_RootShell> {
  int _index = 0;
  bool _loginBusy = false;

  @override
  void initState() {
    super.initState();
    widget.controller.requestRelogin = _reloginAccount;
  }

  @override
  void didUpdateWidget(covariant _RootShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.requestRelogin = null;
      widget.controller.requestRelogin = _reloginAccount;
    }
  }

  static const List<prism.NavigationDestination> _dockDestinations =
      <prism.NavigationDestination>[
    prism.NavigationDestination(glyph: HoshioriGlyphs.home, label: '首页'),
    prism.NavigationDestination(glyph: HoshioriGlyphs.accounts, label: '绑定'),
    prism.NavigationDestination(glyph: HoshioriGlyphs.box, label: 'Box'),
    prism.NavigationDestination(glyph: HoshioriGlyphs.records, label: '记录'),
  ];

  static const List<NavigationDestination> _fallbackDestinations =
      <NavigationDestination>[
    NavigationDestination(icon: Icon(Icons.home_rounded), label: '首页'),
    NavigationDestination(icon: Icon(Icons.link_rounded), label: '绑定'),
    NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Box'),
    NavigationDestination(icon: Icon(Icons.history_rounded), label: '记录'),
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool pureBlackActive =
        widget.appearance.pureBlack && theme.brightness == Brightness.dark;
    final bool glassNav = useLiquidGlassNavigation(
      strength: widget.appearance.glassStrength,
      pureBlackActive: pureBlackActive,
      highContrast: MediaQuery.highContrastOf(context),
    );
    final double dockInset = glassNav ? liquidGlassDockInset(context) : 0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: glassNav,
      body: GlassBackground(
        pureBlack: widget.appearance.pureBlack,
        child: IndexedStack(
          index: _index,
          children: <Widget>[
            HomeScreen(
              controller: widget.controller,
              onAppearance: _openSettings,
              onNavigate: (int index) => setState(() => _index = index),
              dockInset: dockInset,
            ),
            AccountsScreen(
              controller: widget.controller,
              onAddLogin: _openPlatformPicker,
              onAppearance: _openSettings,
              dockInset: dockInset,
            ),
            BoxScreen(
              controller: widget.controller,
              onAppearance: _openSettings,
              dockInset: dockInset,
            ),
            RecordsScreen(
              controller: widget.controller,
              onAppearance: _openSettings,
              dockInset: dockInset,
            ),
          ],
        ),
      ),
      bottomNavigationBar: LiquidGlassNavigationBar(
        glass: glassNav,
        strength: widget.appearance.glassStrength,
        selectedIndex: _index,
        onDestinationSelected: (int index) => setState(() => _index = index),
        dockDestinations: _dockDestinations,
        destinations: _fallbackDestinations,
      ),
    );
  }

  void _openSettings() {
    showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _SettingsDialog(
          initial: widget.appearance,
          controller: widget.controller,
          onChanged: widget.onAppearanceChanged,
        );
      },
    );
  }

  Future<void> _openPlatformPicker() async {
    if (_loginBusy) return;
    final LoginPlatform? platform = await showModalBottomSheet<LoginPlatform>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheetContext) {
        final TextTheme text = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  '选择登录平台',
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final LoginPlatform platform in LoginPlatforms.all)
                ListTile(
                  enabled: LoginPlatforms.supportsLogin(platform.id),
                  leading: const CircleAvatar(
                    child: Icon(Icons.language_rounded, size: 20),
                  ),
                  title: Text(platform.title),
                  subtitle: Text(
                    platform.verified
                        ? platform.note
                        : '${platform.note}（尚未验证）',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(sheetContext).pop(platform),
                ),
            ],
          ),
        );
      },
    );
    if (platform == null || !mounted) return;
    await _openLogin(platform);
  }

  Future<void> _reloginAccount(Account account) async {
    if (_loginBusy) return;
    final platform = LoginPlatforms.of(account.provider);
    final Map<String, dynamic>? credentials = await Navigator.of(context)
        .push<Map<String, dynamic>>(
          MaterialPageRoute<Map<String, dynamic>>(
            fullscreenDialog: true,
            builder: (BuildContext routeContext) =>
                LoginPage(platform: platform, clearSession: true),
          ),
        );
    if (credentials == null || !mounted) return;
    setState(() => _loginBusy = true);
    try {
      final store = SecureStore();
      await store.save(
        account.id,
        GameCatalog.scope(account.provider, account.gameIds, credentials),
      );
      final msg = await widget.controller.verifyAccount(account);
      if (!mounted) return;
      showHoshioriToast(
        context,
        '已重新登录 ${account.nickname} · ${conciseAuthMessage(msg)}',
        isError: isAuthFailureMessage(msg),
      );
      if (widget.controller.autoSyncBox) {
        unawaited(widget.controller.syncBox(silent: true));
      }
    } catch (_) {
      if (!mounted) return;
      showHoshioriToast(context, '重新登录失败，请重试', isError: true);
    } finally {
      if (mounted) setState(() => _loginBusy = false);
    }
  }

  Future<void> _openLogin(LoginPlatform platform) async {
    final Map<String, dynamic>? credentials = await Navigator.of(context)
        .push<Map<String, dynamic>>(
          MaterialPageRoute<Map<String, dynamic>>(
            fullscreenDialog: true,
            builder: (BuildContext routeContext) =>
                LoginPage(platform: platform, clearSession: true),
          ),
        );
    if (credentials == null || !mounted) return;
    await _persistSession(platform, credentials);
  }

  static String _miyousheAccountId(Map<String, dynamic> credentials) {
    final String stuid = credentials['stuid']?.toString().trim() ?? '';
    if (stuid.isNotEmpty) return stuid;
    final String cookie = credentials['cookie']?.toString() ?? '';
    final Map<String, String> jar = CookieJar.parse(cookie, const <String>[
      'account_id_v2',
      'account_id',
      'ltuid_v2',
      'ltuid',
    ]);
    return CookieJar.pick(jar, const <String>[
      'account_id_v2',
      'account_id',
      'ltuid_v2',
      'ltuid',
    ]);
  }

  static String _credentialIdentity(
    String provider,
    Map<String, dynamic> credentials,
  ) {
    switch (provider) {
      case 'miyoushe':
        return _miyousheAccountId(credentials);
      case 'skland':
        return credentials['cred']?.toString().trim() ?? '';
      case 'kurobbs':
        return credentials['token']?.toString().trim() ?? '';
      case 'tagged':
        return credentials['uid']?.toString().trim() ?? '';
      default:
        return '';
    }
  }

  Future<bool> _isDuplicateAccount(
    LoginPlatform platform,
    Map<String, dynamic> credentials,
  ) async {
    final String identity = _credentialIdentity(platform.id, credentials);
    if (identity.isEmpty) return false;
    final SecureStore store = SecureStore();
    for (final Account account in widget.controller.accounts) {
      if (account.provider != platform.id) continue;
      try {
        final Map<String, dynamic> existing =
            GameCatalog.scope(account.provider, account.gameIds, await store.read(account.id));
        final String other = _credentialIdentity(platform.id, existing);
        if (other.isNotEmpty && other == identity) return true;
      } catch (_) {
        // 已有账号凭据读取失败时跳过比对。
      }
    }
    return false;
  }

  Future<void> _persistSession(
    LoginPlatform platform,
    Map<String, dynamic> credentials,
  ) async {
    setState(() => _loginBusy = true);
    try {
      if (await _isDuplicateAccount(platform, credentials)) {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (BuildContext dialogContext) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text('这个账号已经绑定过了'),
              content: const Text('如需添加第二个号，请点登录页右上角“换号”后登录。'),
              actions: <Widget>[
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('知道了'),
                ),
              ],
            );
          },
        );
        return;
      }

      final List<Account> sameProvider = widget.controller.accounts
          .where((Account account) => account.provider == platform.id)
          .toList();
      String nickname;
      if (platform.id == 'miyoushe') {
        final String uid = _miyousheAccountId(credentials);
        final String suffix = uid.length > 6
            ? uid.substring(uid.length - 6)
            : uid;
        nickname = suffix.isEmpty ? platform.title : '${platform.title} · $suffix';
      } else {
        nickname = sameProvider.isEmpty
            ? platform.title
            : '${platform.title} ${sameProvider.length + 1}';
      }
      final Set<String> usedNames = widget.controller.accounts
          .map((Account account) => account.nickname)
          .toSet();
      if (usedNames.contains(nickname)) {
        int seq = 2;
        while (usedNames.contains('$nickname $seq')) {
          seq++;
        }
        nickname = '$nickname $seq';
      }

      final defaultGames = GameCatalog.idsFor(platform.id);
      final newId = await LocalSignEngine.addAccount(
        widget.repository,
        SecureStore(),
        platform.id,
        nickname,
        credentials,
        gameIds: defaultGames,
      );
      final engine = LocalSignEngine(widget.repository, SecureStore());
      final verifyMsg = await engine.verify(newId);
      await widget.controller.load(widget.repository);
      if (!mounted) return;
      showHoshioriToast(
        context,
        '已添加 $nickname · ${conciseAuthMessage(verifyMsg)}',
        isError: isAuthFailureMessage(verifyMsg),
      );
      if (widget.controller.autoSyncBox) {
        unawaited(widget.controller.syncBox(silent: true));
      }
    } catch (_) {
      if (!mounted) return;
      showHoshioriToast(context, '保存登录失败，请稍后重试', isError: true);
    } finally {
      if (mounted) setState(() => _loginBusy = false);
    }
  }
}

// ---------------------------------------------------------------------------
// 外观设置对话框
// ---------------------------------------------------------------------------

const List<int> _seedPresets = <int>[
  0xFF1C1C1E,
  0xFF5B8DEF,
  0xFF7C4DFF,
  0xFFEC4899,
  0xFFEF5350,
  0xFFFFA726,
  0xFF34C759,
  0xFF00BCD4,
];

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({
    required this.initial,
    required this.controller,
    required this.onChanged,
  });

  final AppearanceState initial;
  final HomeController controller;
  final ValueChanged<AppearanceState> onChanged;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late AppearanceState _state = widget.initial;

  void _apply(AppearanceState next) {
    setState(() => _state = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    final bool glass = useLiquidGlassNavigation(
      strength: _state.glassStrength,
      pureBlackActive:
          _state.pureBlack && Theme.of(context).brightness == Brightness.dark,
      highContrast: MediaQuery.highContrastOf(context),
    );
    final RoundedRectangleBorder shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(28),
    );

    final Widget content = SizedBox(
      width: 320,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _SectionLabel('深浅色'),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<AppThemeMode>(
                showSelectedIcon: false,
                segments: const <ButtonSegment<AppThemeMode>>[
                  ButtonSegment<AppThemeMode>(
                    value: AppThemeMode.system,
                    label: Text('系统'),
                  ),
                  ButtonSegment<AppThemeMode>(
                    value: AppThemeMode.light,
                    label: Text('浅色'),
                  ),
                  ButtonSegment<AppThemeMode>(
                    value: AppThemeMode.dark,
                    label: Text('深色'),
                  ),
                ],
                selected: <AppThemeMode>{_state.themeMode},
                onSelectionChanged: (Set<AppThemeMode> selection) {
                  _apply(_state.copyWith(themeMode: selection.first));
                },
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('纯黑背景'),
              subtitle: const Text('仅深色模式生效'),
              value: _state.pureBlack,
              onChanged: (bool value) {
                _apply(_state.copyWith(pureBlack: value));
              },
            ),
            const Divider(height: 20),
            const _SectionLabel('主题色'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                for (final int value in _seedPresets)
                  _SeedDot(
                    value: value,
                    selected: _state.seedColor == value,
                    onTap: () => _apply(_state.copyWith(seedColor: value)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const _SectionLabel('色彩风格'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String style in AppearanceState.colorStyles)
                  ChoiceChip(
                    label: Text(_styleLabel(style)),
                    selected: _state.colorStyle == style,
                    onSelected: (bool selected) {
                      if (selected) {
                        _apply(_state.copyWith(colorStyle: style));
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const _SectionLabel('界面材质'),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<GlassStrength>(
                showSelectedIcon: false,
                segments: const <ButtonSegment<GlassStrength>>[
                  ButtonSegment<GlassStrength>(
                    value: GlassStrength.none,
                    label: Text('简洁'),
                  ),
                  ButtonSegment<GlassStrength>(
                    value: GlassStrength.standard,
                    label: Text('标准'),
                  ),
                  ButtonSegment<GlassStrength>(
                    value: GlassStrength.ultra,
                    label: Text('增强'),
                  ),
                ],
                selected: <GlassStrength>{_state.glassStrength},
                onSelectionChanged: (Set<GlassStrength> selection) {
                  _apply(_state.copyWith(glassStrength: selection.first));
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '纯黑、高对比或不支持的设备上会换成实色。',
              style: text.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                const _SectionLabel('文字大小'),
                const Spacer(),
                Text(
                  '${(_state.textScale * 100).round()}%',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            Slider(
              min: AppearanceState.minTextScale,
              max: AppearanceState.maxTextScale,
              divisions: 11,
              label: '${(_state.textScale * 100).round()}%',
              value: _state.textScale,
              onChanged: (double value) {
                _apply(
                  _state.copyWith(
                    textScale: value.clamp(
                      AppearanceState.minTextScale,
                      AppearanceState.maxTextScale,
                    ),
                  ),
                );
              },
            ),
            const Divider(height: 20),
            const _SectionLabel('版本与更新'),
            const SizedBox(height: 4),
            ListenableBuilder(
              listenable: widget.controller,
              builder: (BuildContext ctx, Widget? _) {
                final c = widget.controller;
                final msg = c.latestUpdate?.message ?? '';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('自动检查更新'),
                      subtitle: Text('当前版本 ${c.appVersion}'),
                      value: c.autoCheckUpdate,
                      onChanged: (v) => c.setAutoCheckUpdate(v),
                    ),
                    Row(
                      children: <Widget>[
                        OutlinedButton(
                          onPressed: c.checkingUpdate
                              ? null
                              : () async {
                                  final r = await c.checkForUpdates();
                                  if (!ctx.mounted) return;
                                  showHoshioriToast(
                                    ctx,
                                    r.message.isNotEmpty
                                        ? r.message
                                        : (r.hasUpdate
                                            ? '发现新版本 ${r.release!.tagName}'
                                            : '已是最新版本'),
                                    isError: r.status == UpdateStatus.failed,
                                  );
                                },
                          child: Text(c.checkingUpdate ? '检查中…' : '检查更新'),
                        ),
                        if (msg.isNotEmpty) ...<Widget>[
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              msg,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
    final List<Widget> actions = <Widget>[
      TextButton(
        onPressed: () => _apply(const AppearanceState()),
        child: const Text('恢复默认'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('完成'),
      ),
    ];
    if (!glass) {
      return AlertDialog(
        title: const Text('外观设置'),
        shape: shape,
        content: content,
        actions: actions,
      );
    }
    return Dialog(
      semanticsRole: SemanticsRole.alertDialog,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 376),
      shape: shape,
      child: HoshioriLiquidSurface(
        radius: 28,
        strength: _state.glassStrength,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text('外观设置', style: text.headlineSmall),
              ),
              const SizedBox(height: 12),
              Flexible(child: content),
              const SizedBox(height: 8),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 4,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _styleLabel(String style) {
  switch (style) {
    case 'neutral':
    case 'monochrome':
      return '黑白';
    case 'tinted':
      return '柔和';
    case 'soft':
      return '淡雅';
    default:
      return '鲜明';
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(fontWeight: FontWeight.w600),
    );
  }
}

class _SeedDot extends StatelessWidget {
  const _SeedDot({
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final int value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Color(value),
          border: Border.all(
            color: selected ? scheme.onSurface : Colors.transparent,
            width: 2,
          ),
        ),
        child: selected
            ? const Icon(Icons.check_rounded, size: 20, color: Colors.white)
            : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 应用内官方网页登录页
// ---------------------------------------------------------------------------

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.platform,
    this.clearSession = true,
  });

  final LoginPlatform platform;
  final bool clearSession;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  InAppWebViewController? _webView;
  bool _busy = false;
  bool _finished = false;
  bool _ready = false;
  bool _allowHarvest = false;
  bool _needsStorageClear = false;
  String? _error;

  LoginPlatform get _platform => widget.platform;

  @override
  void initState() {
    super.initState();
    if (widget.clearSession) {
      _needsStorageClear = true;
      unawaited(_prepareFreshSession());
    } else {
      _ready = true;
      _allowHarvest = true;
    }
  }

  Future<void> _prepareFreshSession() async {
    try {
      await CookieManager.instance().deleteAllCookies();
    } catch (_) {
      // 清理失败时仍继续，但不会在清理完成前自动抓取。
    }
    if (!mounted) return;
    setState(() => _ready = true);
  }

  Future<void> _switchAccount() async {
    if (_busy) return;
    setState(() {
      _finished = false;
      _error = null;
      _allowHarvest = false;
      _busy = true;
    });
    try {
      await CookieManager.instance().deleteAllCookies();
      final InAppWebViewController? controller = _webView;
      if (controller != null) {
        try {
          await controller.evaluateJavascript(
            source: 'window.localStorage.clear(); window.sessionStorage.clear();',
          );
        } catch (_) {}
        try {
          await InAppWebViewController.clearAllCache();
        } catch (_) {}
        _needsStorageClear = false;
        if (!mounted) return;
        setState(() {
          _allowHarvest = true;
          _error = null;
          _busy = false;
        });
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri(_platform.startUrl)),
        );
      } else {
        _needsStorageClear = true;
        if (!mounted) return;
        setState(() {
          _ready = false;
          _error = null;
          _busy = false;
        });
        await _prepareFreshSession();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '换号失败，请重试';
        _busy = false;
      });
    }
  }

  Future<void> _clearStorageThenReload(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.evaluateJavascript(
        source: 'window.localStorage.clear(); window.sessionStorage.clear();',
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => _allowHarvest = true);
    await controller.loadUrl(
      urlRequest: URLRequest(url: WebUri(_platform.startUrl)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final bool hasError = _error != null;
    final Color hintBackground = hasError
        ? Color.lerp(scheme.surfaceContainerLow, scheme.error, dark ? 0.18 : 0.10)!
        : scheme.surfaceContainerHigh;
    final Color hintBorder = hasError
        ? scheme.error.withValues(alpha: 0.38)
        : scheme.outlineVariant;

    return Scaffold(
      appBar: AppBar(
        title: Text('${_platform.title} 登录'),
        actions: <Widget>[
          TextButton(
            onPressed: _busy ? null : _switchAccount,
            child: const Text('换号'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _harvest(manual: true),
            child: const Text('完成'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: hintBackground,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: hintBorder, width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    hasError
                        ? Icons.error_outline_rounded
                        : Icons.lock_outline_rounded,
                    size: 16,
                    color: hasError
                        ? (dark
                            ? const Color(0xFFFF8A80)
                            : const Color(0xFFD70015))
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error ?? _platform.note,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: hasError
                            ? (dark
                                ? const Color(0xFFFFB4AB)
                                : const Color(0xFFB3261E))
                            : scheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_busy || !_ready)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: !_ready
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const CircularProgressIndicator(strokeWidth: 2.5),
                        const SizedBox(height: 12),
                        Text(
                          '正在清理登录状态…',
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                : InAppWebView(
                    initialUrlRequest: URLRequest(
                      url: WebUri(_platform.startUrl),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      mediaPlaybackRequiresUserGesture: false,
                      userAgent: _platform.userAgent == UserAgent.desktop
                          ? LoginPlatforms.desktopUserAgent
                          : '',
                    ),
                    onWebViewCreated: (InAppWebViewController controller) {
                      _webView = controller;
                    },
                    onLoadStop: (
                      InAppWebViewController controller,
                      WebUri? url,
                    ) async {
                      _webView = controller;
                      if (_needsStorageClear) {
                        _needsStorageClear = false;
                        await _clearStorageThenReload(controller);
                        return;
                      }
                      if (!_allowHarvest) return;
                      unawaited(_harvest(manual: false));
                    },
                    shouldOverrideUrlLoading:
                        (
                          InAppWebViewController controller,
                          NavigationAction action,
                        ) async {
                          final String? url = action.request.url?.toString();
                          if (url != null && url.startsWith('http://')) {
                            return NavigationActionPolicy.CANCEL;
                          }
                          return NavigationActionPolicy.ALLOW;
                        },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _harvest({required bool manual}) async {
    final InAppWebViewController? controller = _webView;
    if (controller == null || _busy || _finished) return;

    setState(() {
      _busy = true;
      if (manual) _error = null;
    });

    try {
      final Map<String, String> jar = await _readCookies();
      final Map<String, String> storage = await _readStorage(controller);
      final String deviceId = await _deviceId();
      final HarvestResult result = SessionHarvest.build(
        _platform.id,
        jar,
        storage,
        deviceId,
      );

      if (!mounted) return;
      if (result is HarvestReady) {
        _finished = true;
        Navigator.of(context).pop(result.credentials);
        return;
      }
      if (result is HarvestIncomplete) {
        final String missing = result.missing;
        setState(() {
          _error = manual ? missing : null;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = manual ? '读取登录会话失败，请重试' : null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, String>> _readCookies() async {
    try {
      final List<Cookie> cookies = await CookieManager.instance().getCookies(
        url: WebUri(_platform.cookieProbe),
      );
      final String header = cookies
          .map((Cookie cookie) => '${cookie.name}=${cookie.value}')
          .join('; ');
      return CookieJar.parse(header, _platform.cookieNames);
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<Map<String, String>> _readStorage(
    InAppWebViewController controller,
  ) async {
    final Map<String, String> values = <String, String>{};
    for (final String key in _platform.storageKeys) {
      try {
        final dynamic raw = await controller.evaluateJavascript(
          source: 'window.localStorage.getItem(${jsonEncode(key)})',
        );
        if (raw == null || raw.toString() == 'null') continue;
        final String value = SessionHarvest.unwrap(raw.toString());
        if (value.isNotEmpty) values[key] = value;
      } catch (_) {
        // 个别源下可能无权读取某键，安全跳过。
      }
    }
    return values;
  }

  Future<String> _deviceId() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? saved = prefs.getString('web_login_device_id');
      if (saved != null && saved.isNotEmpty) return saved;
      final Random random = Random.secure();
      final String id = List<int>.generate(
        16,
        (_) => random.nextInt(16),
      ).map((int value) => value.toRadixString(16)).join();
      await prefs.setString('web_login_device_id', id);
      return id;
    } catch (_) {
      return '';
    }
  }
}
