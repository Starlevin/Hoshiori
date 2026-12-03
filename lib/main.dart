import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/sign_engine.dart';
import 'login/login_platforms.dart';
import 'ui/glass.dart';
import 'ui/screens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HoshioriApp());
}

// ---------------------------------------------------------------------------
// Appearance
// ---------------------------------------------------------------------------

enum AppThemeMode { system, light, dark }

/// Everything the user can tune about the look of the app. Immutable so the
/// settings dialog can work on a copy and push whole snapshots to the root.
class AppearanceState {
  const AppearanceState({
    this.themeMode = AppThemeMode.system,
    this.pureBlack = false,
    this.seedColor = defaultSeedColor,
    this.colorStyle = 'vivid',
    this.glassStrength = GlassStrength.standard,
    this.textScale = 1.0,
  });

  static const int defaultSeedColor = 0xFF5B8DEF;
  static const List<String> colorStyles = <String>[
    'vivid',
    'tinted',
    'soft',
    'monochrome',
  ];
  static const double minTextScale = 0.85;
  static const double maxTextScale = 1.4;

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

  /// Seed actually handed to [ColorScheme.fromSeed]; [colorStyle] shifts it
  /// towards grey or a pastel tint before the scheme is generated.
  Color get effectiveSeed {
    final Color base = Color(seedColor);
    switch (colorStyle) {
      case 'monochrome':
        return const Color(0xFF5F6368);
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
      final String style = colorStyles.contains(rawStyle) ? rawStyle : 'vivid';
      final double scale = (prefs.getDouble(_kTextScale) ?? 1.0).clamp(
        minTextScale,
        maxTextScale,
      );
      return AppearanceState(
        themeMode: mode,
        pureBlack: prefs.getBool(_kPureBlack) ?? false,
        seedColor: prefs.getInt(_kSeedColor) ?? defaultSeedColor,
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
      await prefs.setString(_kThemeMode, themeMode.name);
      await prefs.setBool(_kPureBlack, pureBlack);
      await prefs.setInt(_kSeedColor, seedColor);
      await prefs.setString(_kColorStyle, colorStyle);
      await prefs.setString(_kGlassStrength, glassStrength.name);
      await prefs.setDouble(_kTextScale, textScale);
    } catch (_) {
      // Persisting appearance is best effort; the in-memory state still applies.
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
  ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: appearance.effectiveSeed,
    brightness: brightness,
  );

  final bool pureBlack = appearance.pureBlack && brightness == Brightness.dark;
  if (pureBlack) {
    scheme = scheme.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF0B0B0B),
      surfaceContainer: const Color(0xFF111111),
      surfaceContainerHigh: const Color(0xFF181818),
      surfaceContainerHighest: const Color(0xFF202020),
      onSurface: Colors.white,
    );
  }

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: pureBlack ? Colors.black : scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: scheme.onSurface,
    ),
  );
}

// ---------------------------------------------------------------------------
// App root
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
    _controller.load(_repository);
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
      title: '星栞 Hoshiori',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(_appearance, Brightness.light),
      darkTheme: _buildTheme(_appearance, Brightness.dark),
      themeMode: _materialThemeMode(_appearance.themeMode),
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(_appearance.textScale),
          ),
          child: child ?? const SizedBox.shrink(),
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
// Root shell: three tabs + floating dock + appearance dialog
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
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool pureBlackActive =
        widget.appearance.pureBlack && theme.brightness == Brightness.dark;
    final bool enhanced =
        widget.appearance.glassStrength == GlassStrength.ultra;
    // Refraction only in the enhanced level, never over pure black, never under
    // high contrast, and only where Impeller can run the shader. Otherwise the
    // bar stays exactly as before.
    final bool glassNav =
        enhanced &&
        useLiquidGlassNavigation(
          strength: widget.appearance.glassStrength,
          pureBlackActive: pureBlackActive,
          highContrast: MediaQuery.highContrastOf(context),
        );
    // Only an actually painted glass bar lets the content run underneath; then
    // the scroll views reserve the bar height so their last row stays reachable.
    final double dockInset = glassNav
        ? liquidGlassNavigationHeight + MediaQuery.paddingOf(context).bottom
        : 0;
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
            RecordsScreen(
              controller: widget.controller,
              onAppearance: _openSettings,
              dockInset: dockInset,
            ),
          ],
        ),
      ),
      bottomNavigationBar: enhanced
          ? LiquidGlassNavigationBar(
              glass: glassNav,
              dark: theme.brightness == Brightness.dark,
              selectedIndex: _index,
              onDestinationSelected: (int index) =>
                  setState(() => _index = index),
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  icon: Icon(Icons.home_rounded),
                  label: '首页',
                ),
                NavigationDestination(
                  icon: Icon(Icons.link_rounded),
                  label: '绑定',
                ),
                NavigationDestination(
                  icon: Icon(Icons.history_rounded),
                  label: '记录',
                ),
              ],
            )
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (int index) =>
                  setState(() => _index = index),
              backgroundColor: scheme.surface,
              elevation: 0,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  icon: Icon(Icons.home_rounded),
                  label: '首页',
                ),
                NavigationDestination(
                  icon: Icon(Icons.link_rounded),
                  label: '绑定',
                ),
                NavigationDestination(
                  icon: Icon(Icons.history_rounded),
                  label: '记录',
                ),
              ],
            ),
    );
  }

  void _openSettings() {
    showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _SettingsDialog(
          initial: widget.appearance,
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

  Future<void> _openLogin(LoginPlatform platform) async {
    final Map<String, dynamic>? credentials = await Navigator.of(context)
        .push<Map<String, dynamic>>(
          MaterialPageRoute<Map<String, dynamic>>(
            fullscreenDialog: true,
            builder: (BuildContext routeContext) =>
                LoginPage(platform: platform),
          ),
        );
    if (credentials == null || !mounted) return;
    await _persistSession(platform, credentials);
  }

  Future<void> _persistSession(
    LoginPlatform platform,
    Map<String, dynamic> credentials,
  ) async {
    setState(() => _loginBusy = true);
    final int existing = widget.controller.accounts
        .where((dynamic account) => account.provider == platform.id)
        .length;
    final String nickname = existing == 0
        ? platform.title
        : '${platform.title} ${existing + 1}';
    try {
      await LocalSignEngine.addAccount(
        widget.repository,
        SecureStore(),
        platform.id,
        nickname,
        credentials,
      );
      await widget.controller.load(widget.repository);
      if (!mounted) return;
      _snack('已添加账号：$nickname');
    } catch (_) {
      if (!mounted) return;
      _snack('保存登录失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loginBusy = false);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

// ---------------------------------------------------------------------------
// Appearance dialog
// ---------------------------------------------------------------------------

const List<int> _seedPresets = <int>[
  0xFF5B8DEF,
  0xFF7C4DFF,
  0xFFEC4899,
  0xFFEF5350,
  0xFFFFA726,
  0xFF34C759,
  0xFF00BCD4,
];

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.initial, required this.onChanged});

  final AppearanceState initial;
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

    return AlertDialog(
      title: const Text('外观设置'),
      content: SizedBox(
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
              const _SectionLabel('卡片材质'),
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
                '增强档会加深卡片染色；底栏仅在增强档、非纯黑、非高对比，且设备支持 Impeller 着色器时使用液态折射，否则保持实底。',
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
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => _apply(const AppearanceState()),
          child: const Text('恢复默认'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }
}

String _styleLabel(String style) {
  switch (style) {
    case 'tinted':
      return '柔和染色';
    case 'soft':
      return '淡雅';
    case 'monochrome':
      return '黑白';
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
// In-app login page
// ---------------------------------------------------------------------------

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.platform});

  final LoginPlatform platform;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  InAppWebViewController? _webView;
  bool _busy = false;
  bool _finished = false;
  String? _error;

  LoginPlatform get _platform => widget.platform;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text('${_platform.title} 登录'),
        actions: <Widget>[
          TextButton(
            onPressed: _busy ? null : () => _harvest(manual: true),
            child: const Text('完成'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Container(
            width: double.infinity,
            color: scheme.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: <Widget>[
                Icon(
                  _error == null
                      ? Icons.lock_outline_rounded
                      : Icons.error_outline_rounded,
                  size: 16,
                  color: _error == null
                      ? scheme.onSurfaceVariant
                      : scheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error ?? _platform.note,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: _error == null
                          ? scheme.onSurfaceVariant
                          : scheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_platform.startUrl)),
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
              onLoadStop: (InAppWebViewController controller, WebUri? url) {
                _webView = controller;
                _harvest(manual: false);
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
        // A key may be unreadable on the current origin; skip it.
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
