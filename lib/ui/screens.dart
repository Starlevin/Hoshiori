import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/box_service.dart';
import '../core/scheduler.dart';
import '../core/update_service.dart';
import '../data/game_catalog.dart';
import '../data/models.dart';
import '../data/sign_engine.dart';
import '../login/login_platforms.dart';
import 'glass.dart';

/// 四个本地页面的共享控制器：负责账号、签到、定时计划、历史汇总与脱敏 Box 服务。
class HomeController extends ChangeNotifier {
  HomeController({
    LocalSignEngine? engine,
    SecureStore? credentials,
    BoxFetcher? boxFetcher,
    BoxStore? boxStore,
    UpdateService? updateService,
  })  : _engine = engine,
        _credentials = credentials ?? engine?.credentials ?? SecureStore(),
        _boxFetcher = boxFetcher ?? BoxFetcher(),
        _boxStore = boxStore ?? BoxStore(),
        updateService = updateService ?? UpdateService() {
    boxServer = BoxLocalServer(snapshotProvider: () => boxSnapshot);
  }

  static const String _kDailyEnabled = 'schedule.daily_enabled';
  static const String _kDailyHour = 'schedule.daily_hour';
  static const String _kDailyMinute = 'schedule.daily_minute';
  static const String _kAutoSyncBox = 'box.auto_sync';

  final SecureStore _credentials;
  final BoxFetcher _boxFetcher;
  final BoxStore _boxStore;
  final UpdateService updateService;
  late final BoxLocalServer boxServer;

  bool _removingAccount = false;
  bool _disposed = false;

  LocalSignEngine? _engine;
  SignRepository? _repository;

  List<Account> accounts = const <Account>[];
  List<CheckRecord> todayRecords = const <CheckRecord>[];
  List<HistoryDay> historyDays = const <HistoryDay>[];
  bool running = false;
  GlassStrength glassStrength = GlassStrength.standard;

  bool dailyEnabled = false;
  int dailyHour = 8;
  int dailyMinute = 10;

  PlayerBoxSnapshot? boxSnapshot;
  bool boxLoading = false;
  bool autoSyncBox = true;
  String? boxError;
  ({String jsonPath, String mdPath})? lastExportPaths;

  String appVersion = UpdaterBridge.fallbackVersion;
  bool autoCheckUpdate = true;
  bool checkingUpdate = false;
  UpdateCheckResult? latestUpdate;

  /// 最近一次面向用户的错误提示，下次成功加载时清除。
  String? lastError;

  /// 「重新登录」菜单回调，由宿主界面打开对应平台登录页。
  void Function(Account account)? requestRelogin;

  SignRepository? get repository => _repository;

  @override
  void dispose() {
    _disposed = true;
    unawaited(boxServer.stop());
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load(SignRepository repo, {String? operationError}) async {
    _repository = repo;
    try {
      final List<Account> loadedAccounts = await repo.accounts();
      final List<CheckRecord> loadedRecords =
          await repo.records(SignRepository.day());
      List<HistoryDay> loadedHistory = const <HistoryDay>[];
      try {
        loadedHistory = await repo.history();
      } catch (_) {
        loadedHistory = const <HistoryDay>[];
      }
      accounts = List<Account>.unmodifiable(loadedAccounts);
      todayRecords = List<CheckRecord>.unmodifiable(loadedRecords);
      historyDays = List<HistoryDay>.unmodifiable(loadedHistory);
      lastError = operationError;
    } catch (_) {
      lastError = operationError ?? '无法读取本地数据，请稍后重试';
    }
    notifyListeners();
  }

  Future<void> loadSchedulePreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      dailyEnabled = prefs.getBool(_kDailyEnabled) ?? false;
      dailyHour = (prefs.getInt(_kDailyHour) ?? 8).clamp(0, 23);
      dailyMinute = (prefs.getInt(_kDailyMinute) ?? 10).clamp(0, 59);
      notifyListeners();
      if (dailyEnabled) {
        await SignScheduler.scheduleDaily(hour: dailyHour, minute: dailyMinute);
      }
    } catch (_) {
      // 在单元测试或无原生通道环境下安全忽略 WorkManager 注册。
    }
  }

  Future<bool> updateDailyPlan({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    final safeHour = hour.clamp(0, 23);
    final safeMinute = minute.clamp(0, 59);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kDailyEnabled, enabled);
      await prefs.setInt(_kDailyHour, safeHour);
      await prefs.setInt(_kDailyMinute, safeMinute);
      if (enabled) {
        await SignScheduler.scheduleDaily(hour: safeHour, minute: safeMinute);
      } else {
        await SignScheduler.cancel();
      }
      dailyEnabled = enabled;
      dailyHour = safeHour;
      dailyMinute = safeMinute;
      lastError = null;
      notifyListeners();
      return true;
    } catch (_) {
      lastError = '未能更新自动签到计划，请稍后重试';
      notifyListeners();
      return false;
    }
  }

  Future<void> initUpdates() async {
    appVersion = await updateService.currentVersion();
    autoCheckUpdate = await updateService.isAutoCheckEnabled();
    notifyListeners();
    if (autoCheckUpdate) {
      await checkForUpdates(automatic: true);
    }
  }

  Future<void> setAutoCheckUpdate(bool enabled) async {
    autoCheckUpdate = enabled;
    notifyListeners();
    await updateService.setAutoCheckEnabled(enabled);
  }

  Future<UpdateCheckResult> checkForUpdates({bool automatic = false}) async {
    if (checkingUpdate) {
      return latestUpdate ??
          UpdateCheckResult(
            status: UpdateStatus.upToDate,
            currentVersion: appVersion,
          );
    }
    checkingUpdate = true;
    notifyListeners();
    try {
      final result = await updateService.check(automatic: automatic);
      appVersion = result.currentVersion;
      latestUpdate = result;
      return result;
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  Future<void> loadBoxPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      autoSyncBox = prefs.getBool(_kAutoSyncBox) ?? true;
      notifyListeners();
    } catch (_) {
      // 读取失败时保持默认开启。
    }
  }

  Future<void> setAutoSyncBox(bool enabled) async {
    autoSyncBox = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kAutoSyncBox, enabled);
    } catch (_) {
      // 偏好保存失败不阻断使用。
    }
  }

  Future<void> loadCachedBox() async {
    try {
      final cached = await _boxStore.load();
      if (cached != null && boxSnapshot == null) {
        boxSnapshot = cached;
        notifyListeners();
      }
    } catch (_) {
      // 缓存读取失败不阻断应用启动。
    }
  }

  Future<void> syncBox({bool silent = false}) async {
    if (_disposed) return;
    final repo = _repository;
    if (repo == null || boxLoading) return;
    boxLoading = true;
    if (!silent) boxError = null;
    _notify();
    try {
      final snapshot = await _boxFetcher.fetchAll(
        repository: repo,
        credentials: _credentials,
      );
      if (_disposed) return;
      boxSnapshot = snapshot;
      boxError = null;
      try {
        lastExportPaths = await _boxStore.save(snapshot);
      } catch (_) {
        // 文件保存失败仍保留内存快照供复制和局域网读取。
      }
    } catch (_) {
      if (!silent && !_disposed) {
        boxError = '同步失败，请稍后重试';
      }
    } finally {
      boxLoading = false;
      _notify();
    }
  }

  Future<String?> toggleBoxServer({
    required bool enable,
    bool lanVisible = true,
  }) async {
    try {
      if (enable) {
        await boxServer.start(lanVisible: lanVisible);
      } else {
        await boxServer.stop();
      }
      notifyListeners();
      return null;
    } catch (_) {
      return '无法启动本地读取服务，请检查端口是否被占用';
    }
  }

  Future<void> checkinAll({List<String>? ids}) async {
    final SignRepository? repo = _repository;
    if (repo == null || running || _removingAccount) return;
    running = true;
    lastError = null;
    notifyListeners();
    String? error;
    try {
      final LocalSignEngine engine =
          _engine ??= LocalSignEngine(repo, _credentials);
      await engine.run(ids: ids);
    } catch (_) {
      error = '一键签到失败，请检查账号授权后重试';
    } finally {
      running = false;
      await load(repo, operationError: error);
      if (autoSyncBox && !_disposed) {
        unawaited(syncBox(silent: true));
      }
    }
  }

  Future<String> verifyAccount(Account account) async {
    final SignRepository? repo = _repository;
    if (repo == null) return '本地数据库尚未就绪';
    final LocalSignEngine engine =
        _engine ??= LocalSignEngine(repo, _credentials);
    final msg = await engine.verify(account.id);
    await load(repo);
    return msg;
  }

  Future<void> toggleAccountEnabled(Account account) async {
    final SignRepository? repo = _repository;
    if (repo == null) return;
    await repo.enabled(account.id, !account.enabled);
    await load(repo);
  }

  Future<bool> removeAccount(Account account) async {
    final SignRepository? repo = _repository;
    if (repo == null || running || _removingAccount) {
      lastError = '正在处理本地任务，请稍后再删除账号';
      notifyListeners();
      return false;
    }
    _removingAccount = true;
    try {
      await LocalSignEngine.removeAccount(repo, _credentials, account.id);
      accounts = List<Account>.unmodifiable(
        accounts.where((item) => item.id != account.id),
      );
      todayRecords = List<CheckRecord>.unmodifiable(
        todayRecords.where((item) => item.accountId != account.id),
      );
      await load(repo);
      return true;
    } catch (_) {
      await load(repo, operationError: '未能完成删除，请稍后重试');
      return false;
    } finally {
      _removingAccount = false;
    }
  }

  Map<String, int> summary() {
    final Map<String, int> counts = <String, int>{};
    for (final CheckRecord record in todayRecords) {
      counts.update(record.status, (int value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }
}

/// 将底层状态值映射为面向用户的简体中文标签。
String statusLabel(String status) {
  switch (status) {
    case 'success':
      return '已签到';
    case 'already':
      return '已签到';
    case 'pending':
      return '待确认';
    case 'failed':
      return '失败';
    case 'needs_action':
      return '需处理';
    case 'waiting_network':
      return '待重试';
    case 'running':
      return '进行中';
    default:
      return status;
  }
}

Color statusColor(BuildContext context, String status) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  switch (status) {
    case 'success':
      return const Color(0xFF43A047);
    case 'already':
      return const Color(0xFF00897B);
    case 'pending':
      return const Color(0xFFF9A825);
    case 'needs_action':
      return const Color(0xFFEF6C00);
    case 'failed':
      return scheme.error;
    case 'waiting_network':
      return const Color(0xFF1E88E5);
    case 'running':
      return scheme.primary;
    default:
      return scheme.onSurfaceVariant;
  }
}

String providerLabel(String provider) {
  for (final LoginPlatform platform in LoginPlatforms.all) {
    if (platform.id == provider) return platform.title;
  }
  return provider.isEmpty ? '未知平台' : provider;
}

String authLabel(String state) {
  switch (state) {
    case 'valid':
      return '授权有效';
    case 'pending':
      return '待确认';
    case 'needs_action':
      return '需处理';
    case 'unknown':
      return '未验证';
    default:
      return state.isEmpty ? '未验证' : state;
  }
}

Color authColor(BuildContext context, String state) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  switch (state) {
    case 'valid':
      return const Color(0xFF2E7D32);
    case 'pending':
      return const Color(0xFFF9A825);
    case 'needs_action':
      return scheme.error;
    default:
      return scheme.onSurfaceVariant;
  }
}

/// 将底层验证结果收成简短人话提示。
String conciseAuthMessage(String raw) {
  final String s = raw.trim();
  if (s.isEmpty) return '授权有效';
  if (s.contains('授权失效') ||
      s.contains('重新登录') ||
      s.contains('授权缺失') ||
      s.contains('缺少授权') ||
      s.contains('Cookie 已失效')) {
    return '授权失效，请重新登录';
  }
  if (s.contains('未发现角色') ||
      s.contains('未读到') ||
      s.contains('没有返回') ||
      s.contains('未发现有效角色')) {
    return '未读到角色';
  }
  if (s.contains('可读取角色')) return '授权有效';
  if (s.contains('账号已删除')) return '账号已删除';
  if (s.contains('待确认') || s.contains('待处理')) return '请先确认角色';
  if (s.contains('网络') || s.contains('超时')) return '网络不稳定，请稍后重试';
  return s.length > 24 ? '${s.substring(0, 24)}…' : s;
}

bool isAuthFailureMessage(String raw) {
  final String s = raw.trim();
  return s.contains('失效') ||
      s.contains('失败') ||
      s.contains('未发现') ||
      s.contains('未读到') ||
      s.contains('没有返回') ||
      s.contains('删除') ||
      s.contains('未确认');
}

List<String> gameTitlesOf(Account account) {
  final List<String> titles = <String>[];
  for (final String id in account.gameIds) {
    final GameChoice? game = GameCatalog.find(id);
    titles.add(game?.title ?? id);
  }
  return titles;
}

String _formatTime(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

// ---------------------------------------------------------------------------
// 首页
// ---------------------------------------------------------------------------

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.dockInset = 0,
    this.onAppearance,
    this.onNavigate,
  });

  final HomeController controller;
  final double dockInset;
  final VoidCallback? onAppearance;
  final ValueChanged<int>? onNavigate;

  Future<void> _refresh() async {
    final SignRepository? repository = controller.repository;
    if (repository == null) return;
    await controller.load(repository);
  }

  Future<void> _openScheduleDialog(BuildContext context) async {
    bool enabled = controller.dailyEnabled;
    int hour = controller.dailyHour;
    int minute = controller.dailyMinute;

    final saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocal) {
            return AlertDialog(
              title: const Text('每日自动签到'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用本地定时签到'),
                    subtitle: const Text('通过 Android WorkManager 在联网后执行'),
                    value: enabled,
                    onChanged: (v) => setLocal(() => enabled = v),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.access_time_rounded),
                    title: const Text('计划时间'),
                    subtitle: Text(_formatTime(hour, minute)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    enabled: enabled,
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay(hour: hour, minute: minute),
                      );
                      if (picked != null) {
                        setLocal(() {
                          hour = picked.hour;
                          minute = picked.minute;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '提示：受 Android 省电策略影响，实际触发时间可能会略有延迟；已成功项不会重复提交。',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );

    if (saved == true && context.mounted) {
      final ok = await controller.updateDailyPlan(
        enabled: enabled,
        hour: hour,
        minute: minute,
      );
      if (!context.mounted) return;
      showHoshioriToast(
        context,
        ok
            ? (enabled
                ? '已开启每日 ${_formatTime(hour, minute)} 自动签到'
                : '已关闭自动签到')
            : (controller.lastError ?? '保存失败'),
        isError: !ok,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final ColorScheme scheme = Theme.of(context).colorScheme;
        final int accounts = controller.accounts.length;
        final int records = controller.todayRecords.length;
        final int chars = controller.boxSnapshot?.totalCharacters ?? 0;
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(18, 16, 18, 32 + dockInset),
              children: <Widget>[
                _HomeHeader(onAppearance: onAppearance),
                const SizedBox(height: 14),
                if (controller.latestUpdate?.hasUpdate == true) ...<Widget>[
                  _UpdateBanner(
                    controller: controller,
                    release: controller.latestUpdate!.release!,
                  ),
                  const SizedBox(height: 12),
                ],
                _OverviewCard(controller: controller),
                const SizedBox(height: 14),
                PrimaryGlassButton(
                  text: '一键签到',
                  caption: '已签过的会自动跳过',
                  loading: controller.running,
                  enabled: !controller.running,
                  onClick: () => controller.checkinAll(),
                ),
                const SizedBox(height: 14),
                if (controller.lastError != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    controller.lastError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ],
                _DailyPlanCard(
                  controller: controller,
                  onTap: () => _openScheduleDialog(context),
                ),
                const SizedBox(height: 14),
                _ShortcutRow(
                  accounts: accounts,
                  records: records,
                  boxChars: chars,
                  onNavigate: onNavigate,
                ),
                if (accounts == 0) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(
                    '先在绑定页添加账号。',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 13,
                      height: 20 / 13,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                TextButton(
                  onPressed: controller.running ? null : _refresh,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.refresh_rounded, size: 17),
                      SizedBox(width: 6),
                      Text('刷新'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.controller, required this.release});

  final HomeController controller;
  final UpdateRelease release;

  void _open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) {
        double? progress;
        String? error;
        bool downloading = false;
        return StatefulBuilder(
          builder: (BuildContext dCtx, StateSetter setLocal) {
            return AlertDialog(
              title: Text('发现新版本 ${release.tagName}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (release.notes.isNotEmpty)
                    Flexible(
                      child: SingleChildScrollView(
                        child: Text(
                          release.notes,
                          style: Theme.of(dCtx).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  if (downloading) ...<Widget>[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: progress),
                  ],
                  if (error != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(dCtx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () =>
                      controller.updateService.openReleasePage(release.htmlUrl),
                  child: const Text('浏览器打开'),
                ),
                FilledButton(
                  onPressed: downloading || release.apkUrl == null
                      ? null
                      : () async {
                          setLocal(() {
                            downloading = true;
                            error = null;
                          });
                          try {
                            final path = await controller.updateService
                                .downloadApk(
                              release,
                              onProgress: (p) => setLocal(() => progress = p),
                            );
                            final res =
                                await controller.updateService.installApk(path);
                            if (res == 'permission' && dCtx.mounted) {
                              setLocal(() {
                                downloading = false;
                                error = '请先允许安装未知应用，再点一次安装。';
                              });
                            } else if (res == 'failed' && dCtx.mounted) {
                              setLocal(() {
                                downloading = false;
                                error = '打开安装器失败，可改用浏览器下载。';
                              });
                            } else if (dCtx.mounted) {
                              Navigator.of(dCtx).pop();
                            }
                          } catch (_) {
                            if (dCtx.mounted) {
                              setLocal(() {
                                downloading = false;
                                error = '下载或校验失败。';
                              });
                            }
                          }
                        },
                  child: Text(downloading ? '下载中…' : '下载更新'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassCard(
      strength: controller.glassStrength,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () => _open(context),
      child: Row(
        children: <Widget>[
          Icon(Icons.system_update_rounded, size: 19, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '有新版本 ${release.tagName}',
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({this.onAppearance});

  final VoidCallback? onAppearance;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '星栞',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 25,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                SignRepository.day(),
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (onAppearance != null)
          IconButton(
            onPressed: onAppearance,
            tooltip: '外观主题',
            icon: Icon(
              Icons.palette_outlined,
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Map<String, int> counts = controller.summary();
    final int accounts = controller.accounts.length;
    final int ok = (counts['success'] ?? 0) + (counts['already'] ?? 0);
    final int action = counts['needs_action'] ?? 0;
    final int failed = counts['failed'] ?? 0;

    final String title;
    if (controller.running) {
      title = '正在签到';
    } else if (accounts == 0) {
      title = '还没开始';
    } else if (ok > 0) {
      title = '已完成 $ok 项';
    } else {
      title = '等待签到';
    }
    final String subtitle =
        accounts == 0 ? '还没有绑定账号' : '$accounts 个账号';

    return GlassCard(
      strength: controller.glassStrength,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  ok > 0 ? Icons.check_circle_rounded : Icons.bolt_rounded,
                  size: 24,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Divider(
            height: 1,
            thickness: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.65),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              _SummaryNumber(
                label: '成功 / 已签',
                value: ok,
                color: _mint(context),
              ),
              _SummaryNumber(
                label: '需处理',
                value: action,
                color: _amber(context),
              ),
              _SummaryNumber(
                label: '失败',
                value: failed,
                color: _rose(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryNumber extends StatelessWidget {
  const _SummaryNumber({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '$value',
          style: TextStyle(
            color: color,
            fontSize: 29,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

Color _mint(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF7BE0B3)
        : const Color(0xFF1B7F4B);

Color _amber(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFF5C06B)
        : const Color(0xFF8A5A00);

Color _rose(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFF28B9B)
        : const Color(0xFFB42318);

class _DailyPlanCard extends StatelessWidget {
  const _DailyPlanCard({
    required this.controller,
    required this.onTap,
  });

  final HomeController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String subtitle = controller.dailyEnabled
        ? '已启用 · 每天 ${_formatTime(controller.dailyHour, controller.dailyMinute)} 自动执行'
        : '点击启用本地定时签到';

    return GlassCard(
      strength: controller.glassStrength,
      onTap: onTap,
      child: Row(
        children: <Widget>[
          Icon(Icons.schedule_rounded, size: 21, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '每日计划',
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GlassChip(
            text: controller.dailyEnabled ? '已开启' : '未启用',
            color: controller.dailyEnabled ? _mint(context) : null,
            strength: controller.glassStrength,
          ),
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.accounts,
    required this.records,
    required this.boxChars,
    required this.onNavigate,
  });

  final int accounts;
  final int records;
  final int boxChars;
  final ValueChanged<int>? onNavigate;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _ShortcutCard(
            icon: Icons.link_rounded,
            title: '绑定',
            subtitle: '$accounts 条账号',
            onTap: onNavigate == null ? null : () => onNavigate!(1),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ShortcutCard(
            icon: Icons.inventory_2_outlined,
            title: '角色 Box',
            subtitle: boxChars > 0 ? '$boxChars 名角色' : '查看角色',
            onTap: onNavigate == null ? null : () => onNavigate!(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ShortcutCard(
            icon: Icons.history_rounded,
            title: '记录',
            subtitle: '今日 $records 项',
            onTap: onNavigate == null ? null : () => onNavigate!(3),
          ),
        ),
      ],
    );
  }
}

class _ShortcutCard extends StatelessWidget {
  const _ShortcutCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return GlassCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 22, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record});

  final CheckRecord record;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Color accent = statusColor(context, record.status);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  record.targetName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
                ),
                if (record.message.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    record.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          GlassChip(
            text: statusLabel(record.status),
            color: accent,
            strength: GlassStrength.none,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 账号绑定页
// ---------------------------------------------------------------------------

class AccountsScreen extends StatelessWidget {
  const AccountsScreen({
    super.key,
    required this.controller,
    required this.onAddLogin,
    this.dockInset = 0,
    this.onAppearance,
  });

  final HomeController controller;
  final VoidCallback onAddLogin;
  final double dockInset;
  final VoidCallback? onAppearance;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final List<Account> accounts = controller.accounts;
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('游戏绑定'),
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: <Widget>[
              if (onAppearance != null)
                IconButton(
                  onPressed: onAppearance,
                  tooltip: '外观主题',
                  icon: const Icon(Icons.palette_outlined),
                ),
            ],
          ),
          floatingActionButton: Padding(
            padding: EdgeInsets.only(bottom: dockInset),
            child: FloatingActionButton.extended(
              onPressed: onAddLogin,
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加账号'),
            ),
          ),
          body: accounts.isEmpty
              ? const Center(
                  child: _EmptyHint(
                    icon: Icons.person_add_alt_1_rounded,
                    title: '还没有绑定账号',
                    subtitle: '在官方网页登录后保存到本机。',
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 96 + dockInset),
                  itemCount: accounts.length,
                  separatorBuilder: (BuildContext context, int index) =>
                      const SizedBox(height: 12),
                  itemBuilder: (BuildContext context, int index) {
                    return _AccountCard(
                      controller: controller,
                      account: accounts[index],
                    );
                  },
                ),
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.controller, required this.account});

  final HomeController controller;
  final Account account;

  Future<void> _confirmDelete(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('删除账号'),
          content: Text('删除「${account.nickname}」及其本地授权与记录？此操作不可恢复。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !context.mounted) return;
    final bool removed = await controller.removeAccount(account);
    if (!context.mounted) return;
    final String message =
        removed ? '已删除 ${account.nickname}' : controller.lastError ?? '未能删除账号';
    showHoshioriToast(context, message, isError: !removed);
  }

  Future<void> _handleMenu(BuildContext context, String value) async {
    switch (value) {
      case 'delete':
        await _confirmDelete(context);
        return;
      case 'checkin':
        await controller.checkinAll(ids: <String>[account.id]);
        if (!context.mounted) return;
        showHoshioriToast(context, '已完成签到检查');
        return;
      case 'verify':
        final msg = await controller.verifyAccount(account);
        if (!context.mounted) return;
        showHoshioriToast(
          context,
          conciseAuthMessage(msg),
          isError: isAuthFailureMessage(msg),
        );
        return;
      case 'toggle':
        await controller.toggleAccountEnabled(account);
        return;
      case 'relogin':
        final void Function(Account account)? hook = controller.requestRelogin;
        if (hook == null) {
          if (!context.mounted) return;
          showHoshioriToast(context, '请重新登录', isError: true);
          return;
        }
        hook(account);
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<String> games = gameTitlesOf(account);

    return GlassCard(
      strength: controller.glassStrength,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      account.nickname.isEmpty ? '未命名账号' : account.nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: <Widget>[
                        GlassChip(
                          text: providerLabel(account.provider),
                          strength: GlassStrength.none,
                        ),
                        GlassChip(
                          text: authLabel(account.authState),
                          color: authColor(context, account.authState),
                          strength: GlassStrength.none,
                        ),
                        if (!account.enabled)
                          const GlassChip(
                            text: '已暂停',
                            strength: GlassStrength.none,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: (String value) => _handleMenu(context, value),
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                    value: 'checkin',
                    child: Text('立即签到'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'verify',
                    child: Text('验证授权'),
                  ),
                  PopupMenuItem<String>(
                    value: 'toggle',
                    child: Text(account.enabled ? '暂停自动签到' : '恢复自动签到'),
                  ),
                  if (controller.requestRelogin != null)
                    const PopupMenuItem<String>(
                      value: 'relogin',
                      child: Text('重新登录'),
                    ),
                  const PopupMenuItem<String>(
                    value: 'delete',
                    child: Text('删除'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            games.isEmpty ? '尚未选择游戏' : '游戏：${games.join('、')}',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (account.authMessage.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              account.authMessage,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 角色 Box 页（供 AI 助手读取）
// ---------------------------------------------------------------------------

class BoxScreen extends StatefulWidget {
  const BoxScreen({
    super.key,
    required this.controller,
    this.dockInset = 0,
    this.onAppearance,
  });

  final HomeController controller;
  final double dockInset;
  final VoidCallback? onAppearance;

  @override
  State<BoxScreen> createState() => _BoxScreenState();
}

class _BoxScreenState extends State<BoxScreen> {
  final Set<String> _selectedGames = <String>{};

  HomeController get controller => widget.controller;

  Future<void> _copy(BuildContext context, String message, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showHoshioriToast(context, message);
  }

  static String _formatUpdated(String raw) {
    String value = raw.trim();
    if (value.length >= 16 && value.contains('T')) {
      value = value.replaceFirst('T', ' ');
      return value.substring(0, 16);
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final PlayerBoxSnapshot? snapshot = controller.boxSnapshot;
        final BoxLocalServer server = controller.boxServer;
        final ColorScheme scheme = Theme.of(context).colorScheme;
        final TextTheme text = Theme.of(context).textTheme;

        final List<GameBoxEntry> allEntries =
            snapshot?.entries ?? const <GameBoxEntry>[];
        final Map<String, String> games = <String, String>{};
        for (final entry in allEntries) {
          games.putIfAbsent(
            entry.gameId,
            () => entry.gameTitle.isEmpty ? entry.gameId : entry.gameTitle,
          );
        }
        _selectedGames.removeWhere((String id) => !games.containsKey(id));
        final bool allSelected = _selectedGames.isEmpty;
        final List<GameBoxEntry> visibleEntries = allSelected
            ? allEntries
            : allEntries
                .where((entry) => _selectedGames.contains(entry.gameId))
                .toList();
        final int gameCount = allSelected
            ? games.length
            : _selectedGames.length;
        final int charCount = visibleEntries.fold<int>(
          0,
          (sum, entry) => sum + entry.characters.length,
        );
        final String selectionLabel = allSelected
            ? '全部'
            : <String>[
                for (final id in _selectedGames) games[id] ?? id,
              ].join('、');

        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('角色 Box'),
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: <Widget>[
              if (widget.onAppearance != null)
                IconButton(
                  onPressed: widget.onAppearance,
                  tooltip: '外观主题',
                  icon: const Icon(Icons.palette_outlined),
                ),
            ],
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              32 + widget.dockInset,
            ),
            children: <Widget>[
              GlassCard(
                strength: controller.glassStrength,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.inventory_2_outlined,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '角色 Box',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      snapshot == null
                          ? '点同步读取角色列表，不含登录凭据。'
                          : '$gameCount 个游戏 · $charCount 名角色 · 最近更新 ${_formatUpdated(snapshot.exportedAt)}',
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (games.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          ChoiceChip(
                            label: const Text('全部'),
                            selected: allSelected,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              setState(() => _selectedGames.clear());
                            },
                          ),
                          for (final entry in games.entries)
                            FilterChip(
                              label: Text(entry.value),
                              selected: _selectedGames.contains(entry.key),
                              visualDensity: VisualDensity.compact,
                              onSelected: (bool selected) {
                                setState(() {
                                  if (selected) {
                                    _selectedGames.add(entry.key);
                                  } else {
                                    _selectedGames.remove(entry.key);
                                  }
                                });
                              },
                            ),
                        ],
                      ),
                    ],
                    if (controller.boxError != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        controller.boxError!,
                        style: text.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        FilledButton.icon(
                          onPressed: snapshot == null || visibleEntries.isEmpty
                              ? null
                              : () => _copy(
                                    context,
                                    allSelected
                                        ? '已复制全部角色'
                                        : '已复制 $selectionLabel',
                                    snapshot.toMarkdown(
                                      gameIds: allSelected
                                          ? null
                                          : _selectedGames,
                                    ),
                                  ),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('复制给 AI'),
                        ),
                        OutlinedButton.icon(
                          onPressed: controller.boxLoading
                              ? null
                              : () => controller.syncBox(),
                          icon: controller.boxLoading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded, size: 18),
                          label: Text(
                            controller.boxLoading ? '同步中…' : '同步',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: snapshot == null || visibleEntries.isEmpty
                              ? null
                              : () => _copy(
                                    context,
                                    '已复制 JSON',
                                    snapshot.toPrettyJson(
                                      gameIds: allSelected
                                          ? null
                                          : _selectedGames,
                                    ),
                                  ),
                          icon: const Icon(
                            Icons.data_object_rounded,
                            size: 18,
                          ),
                          label: const Text('复制 JSON'),
                        ),
                      ],
                    ),
                    const Divider(height: 22),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('自动同步'),
                      value: controller.autoSyncBox,
                      onChanged: (bool value) =>
                          controller.setAutoSyncBox(value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (snapshot == null || allEntries.isEmpty)
                const _EmptyHint(
                  icon: Icons.inventory_2_outlined,
                  title: '还没有角色数据',
                  subtitle: '绑定账号后点同步即可查看。',
                )
              else if (visibleEntries.isEmpty)
                const _EmptyHint(
                  icon: Icons.inventory_2_outlined,
                  title: '所选游戏暂无角色数据',
                  subtitle: '点「全部」查看其他游戏。',
                )
              else
                for (final entry in visibleEntries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _GameBoxCard(
                      entry: entry,
                      strength: controller.glassStrength,
                    ),
                  ),
              const SizedBox(height: 4),
              GlassCard(
                strength: controller.glassStrength,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Theme(
                  data: Theme.of(context).copyWith(
                    dividerColor: Colors.transparent,
                  ),
                  child: ExpansionTile(
                    initiallyExpanded: false,
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 12),
                    title: Text(
                      '高级：局域网读取',
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: <Widget>[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('局域网读取'),
                          subtitle: const Text('同一 Wi-Fi 下的设备可读取'),
                          value: server.isRunning,
                          onChanged: (bool enable) async {
                            final err = await controller.toggleBoxServer(
                              enable: enable,
                            );
                            if (err != null && context.mounted) {
                              showHoshioriToast(
                                context,
                                err,
                                isError: true,
                              );
                            }
                          },
                        ),
                      ),
                      if (server.isRunning) ...<Widget>[
                        _EndpointRow(
                          label: '文本',
                          url: server.boxMarkdownUrl,
                          onCopy: () => _copy(
                            context,
                            '已复制文本地址',
                            server.boxMarkdownUrl,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _EndpointRow(
                          label: 'JSON',
                          url: server.boxJsonUrl,
                          onCopy: () => _copy(
                            context,
                            '已复制 JSON 地址',
                            server.boxJsonUrl,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _EndpointRow(
                          label: 'MCP',
                          url: server.mcpUrl,
                          onCopy: () => _copy(
                            context,
                            '已复制 MCP 地址',
                            server.mcpUrl,
                          ),
                        ),
                      ],
                      if (controller.lastExportPaths != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '本地文件：${controller.lastExportPaths!.mdPath}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EndpointRow extends StatelessWidget {
  const _EndpointRow({
    required this.label,
    required this.url,
    required this.onCopy,
  });

  final String label;
  final String url;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label, style: text.labelMedium),
              Text(
                url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onCopy,
          tooltip: '复制地址',
          icon: const Icon(Icons.copy_rounded, size: 18),
        ),
      ],
    );
  }
}

class _GameBoxCard extends StatelessWidget {
  const _GameBoxCard({required this.entry, required this.strength});

  final GameBoxEntry entry;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final preview = entry.characters.take(8).toList();
    return GlassCard(
      strength: strength,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${entry.gameTitle} · ${entry.roleName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              GlassChip(
                text: '${entry.characters.length} 角色',
                strength: GlassStrength.none,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              if (entry.accountNickname.isNotEmpty)
                GlassChip(
                  text: entry.accountNickname,
                  strength: GlassStrength.none,
                ),
              if (entry.roleUid.isNotEmpty)
                GlassChip(
                  text: 'UID ${entry.roleUid}',
                  strength: GlassStrength.none,
                ),
              if (entry.level != null)
                GlassChip(text: 'Lv.${entry.level}', strength: GlassStrength.none),
              GlassChip(
                text: statusLabel(entry.todayCheckinStatus),
                color: statusColor(context, entry.todayCheckinStatus),
                strength: GlassStrength.none,
              ),
            ],
          ),
          if (entry.note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              entry.note,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          if (preview.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final c in preview)
                  GlassChip(
                    text: c.level != null ? '${c.name} Lv.${c.level}' : c.name,
                    strength: GlassStrength.none,
                  ),
                if (entry.characters.length > preview.length)
                  GlassChip(
                    text: '+${entry.characters.length - preview.length}',
                    strength: GlassStrength.none,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 签到记录页
// ---------------------------------------------------------------------------

class RecordsScreen extends StatelessWidget {
  const RecordsScreen({
    super.key,
    required this.controller,
    this.dockInset = 0,
    this.onAppearance,
  });

  final HomeController controller;
  final double dockInset;
  final VoidCallback? onAppearance;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final List<Widget> groups = _buildGroups(context);
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('签到记录'),
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: <Widget>[
              if (onAppearance != null)
                IconButton(
                  onPressed: onAppearance,
                  tooltip: '外观主题',
                  icon: const Icon(Icons.palette_outlined),
                ),
            ],
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(18, 8, 18, 32 + dockInset),
            children: <Widget>[
              _TodaySummary(controller: controller),
              const SizedBox(height: 12),
              if (groups.isEmpty)
                const _EmptyHint(
                  icon: Icons.fact_check_outlined,
                  title: '今天还没有记录',
                  subtitle: '签到后的结果会显示在这里。',
                )
              else
                ...groups,
              const SizedBox(height: 12),
              _HistorySummaryCard(
                days: controller.historyDays,
                strength: controller.glassStrength,
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildGroups(BuildContext context) {
    final Map<String, List<CheckRecord>> grouped =
        <String, List<CheckRecord>>{};
    for (final CheckRecord record in controller.todayRecords) {
      grouped.putIfAbsent(record.accountId, () => <CheckRecord>[]).add(record);
    }
    final Map<String, String> names = <String, String>{
      for (final Account account in controller.accounts)
        account.id: account.nickname,
    };

    final List<Widget> cards = <Widget>[];
    grouped.forEach((String accountId, List<CheckRecord> records) {
      cards.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _AccountRecordsCard(
            controller: controller,
            title: names[accountId] ?? accountId,
            records: records,
          ),
        ),
      );
    });
    return cards;
  }
}

class _TodaySummary extends StatelessWidget {
  const _TodaySummary({required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Map<String, int> counts = controller.summary();
    return GlassCard(
      strength: controller.glassStrength,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '今日汇总',
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              GlassChip(
                text: '成功 ${counts['success'] ?? 0}',
                color: const Color(0xFF43A047),
                strength: controller.glassStrength,
              ),
              GlassChip(
                text: '已签到 ${counts['already'] ?? 0}',
                color: const Color(0xFF00897B),
                strength: controller.glassStrength,
              ),
              GlassChip(
                text:
                    '待确认 ${(counts['pending'] ?? 0) + (counts['needs_action'] ?? 0)}',
                color: const Color(0xFFF9A825),
                strength: controller.glassStrength,
              ),
              GlassChip(
                text: '失败 ${counts['failed'] ?? 0}',
                color: Theme.of(context).colorScheme.error,
                strength: controller.glassStrength,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AccountRecordsCard extends StatelessWidget {
  const _AccountRecordsCard({
    required this.controller,
    required this.title,
    required this.records,
  });

  final HomeController controller;
  final String title;
  final List<CheckRecord> records;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < records.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1, thickness: 0.5));
      rows.add(_RecordRow(record: records[i]));
    }

    return GlassCard(
      strength: controller.glassStrength,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title.isEmpty ? '未知账号' : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${records.length} 项',
                style: text.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ...rows,
        ],
      ),
    );
  }
}

class _HistorySummaryCard extends StatelessWidget {
  const _HistorySummaryCard({required this.days, required this.strength});

  final List<HistoryDay> days;
  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final recent = days.take(7).toList();
    return GlassCard(
      strength: strength,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.history_rounded, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '历史记录',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (recent.isEmpty)
            Text(
              '还没有历史记录。',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            )
          else
            for (final item in recent)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Text(item.day, style: text.bodyMedium)),
                    Text(
                      '成功 ${item.ok} / ${item.total}',
                      style: text.bodySmall?.copyWith(color: _mint(context)),
                    ),
                    if (item.attention > 0) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        '需处理 ${item.attention}',
                        style: text.bodySmall?.copyWith(color: _amber(context)),
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 通用空态
// ---------------------------------------------------------------------------

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 40, color: scheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
