import 'package:flutter/material.dart';

import '../data/game_catalog.dart';
import '../data/models.dart';
import '../data/sign_engine.dart';
import '../login/login_platforms.dart';
import 'glass.dart';

/// Shared state for the three local-only screens.
class HomeController extends ChangeNotifier {
  HomeController({LocalSignEngine? engine, SecureStore? credentials})
      : _engine = engine,
        _credentials = credentials ?? engine?.credentials ?? SecureStore();

  final SecureStore _credentials;
  bool _removingAccount = false;

  LocalSignEngine? _engine;
  SignRepository? _repository;

  List<Account> accounts = const <Account>[];
  List<CheckRecord> todayRecords = const <CheckRecord>[];
  bool running = false;
  GlassStrength glassStrength = GlassStrength.standard;

  /// Last user-facing failure, cleared on the next successful load.
  String? lastError;

  /// Hook for the "重新登录" menu entry; the host screen decides how to open
  /// the login flow. When null the entry falls back to a hint.
  void Function(Account account)? requestRelogin;

  SignRepository? get repository => _repository;

  Future<void> load(SignRepository repo, {String? operationError}) async {
    _repository = repo;
    try {
      final List<Account> loadedAccounts = await repo.accounts();
      final List<CheckRecord> loadedRecords =
          await repo.records(SignRepository.day());
      accounts = List<Account>.unmodifiable(loadedAccounts);
      todayRecords = List<CheckRecord>.unmodifiable(loadedRecords);
      lastError = operationError;
    } catch (_) {
      lastError = operationError ?? '无法读取本地数据，请稍后重试';
    }
    notifyListeners();
  }

  Future<void> checkinAll() async {
    final SignRepository? repo = _repository;
    if (repo == null || running || _removingAccount) return;
    running = true;
    lastError = null;
    notifyListeners();
    String? error;
    try {
      final LocalSignEngine engine =
          _engine ??= LocalSignEngine(repo, _credentials);
      await engine.run();
    } catch (_) {
      error = '一键签到失败，请检查账号授权后重试';
    } finally {
      running = false;
      await load(repo, operationError: error);
    }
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
      // Remove a successfully deleted account even if refreshing other rows fails.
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

/// Raw status values are only produced by the local engine; the labels below
/// are the single place the UI turns them into Chinese.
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

List<String> gameTitlesOf(Account account) {
  final List<String> titles = <String>[];
  for (final String id in account.gameIds) {
    final GameChoice? game = GameCatalog.find(id);
    titles.add(game?.title ?? id);
  }
  return titles;
}

// ---------------------------------------------------------------------------
// Home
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final ColorScheme scheme = Theme.of(context).colorScheme;
        final int accounts = controller.accounts.length;
        final int records = controller.todayRecords.length;
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(18, 16, 18, 32 + dockInset),
              children: <Widget>[
                _HomeHeader(onAppearance: onAppearance),
                const SizedBox(height: 14),
                _OverviewCard(controller: controller),
                const SizedBox(height: 14),
                PrimaryGlassButton(
                  text: '一键签到',
                  caption: '检查所有已启用游戏，今日成功项自动跳过',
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
                _DailyPlanCard(controller: controller),
                const SizedBox(height: 14),
                _ShortcutRow(
                  accounts: accounts,
                  records: records,
                  onNavigate: onNavigate,
                ),
                if (accounts == 0) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(
                    '先到绑定页选择游戏，登录并确认角色后即可签到。',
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
                      Text('刷新本地状态'),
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
                '本机执行 · ${SignRepository.day()}',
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
      title = '正在检查签到';
    } else if (accounts == 0) {
      title = '准备开始';
    } else if (ok > 0) {
      title = '已完成 $ok 项签到';
    } else {
      title = '今天，准备就绪';
    }
    final String subtitle =
        accounts == 0 ? '绑定游戏，开启你的每日签到' : '$accounts 条绑定 · 各游戏结果独立保存';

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
            color: scheme.outlineVariant.withOpacity(0.65),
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
  const _DailyPlanCard({required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return GlassCard(
      strength: controller.glassStrength,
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
                  '自动签到尚未启用，目前可手动签到',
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
            text: '${controller.accounts.length} 个账号',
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
    required this.onNavigate,
  });

  final int accounts;
  final int records;
  final ValueChanged<int>? onNavigate;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _ShortcutCard(
            icon: Icons.link_rounded,
            title: '管理绑定',
            subtitle: '$accounts 条账号绑定',
            onTap: onNavigate == null ? null : () => onNavigate!(1),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ShortcutCard(
            icon: Icons.history_rounded,
            title: '执行记录',
            subtitle: '今天 $records 项任务',
            onTap: onNavigate == null ? null : () => onNavigate!(2),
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
      padding: const EdgeInsets.all(15),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 23, color: scheme.primary),
          const SizedBox(height: 13),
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
// Accounts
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
                    subtitle: '点右下角「添加账号」，在官方页面登录后本机保存会话。',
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
    final messenger = ScaffoldMessenger.of(context);
    final bool removed = await controller.removeAccount(account);
    if (!messenger.mounted) return;
    final String message =
        removed ? '已删除 ${account.nickname}' : controller.lastError ?? '未能删除账号';
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _handleMenu(BuildContext context, String value) {
    if (value == 'delete') {
      _confirmDelete(context);
      return;
    }
    final void Function(Account account)? hook = controller.requestRelogin;
    if (hook == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请从登录入口重新授权该账号')),
      );
      return;
    }
    hook(account);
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
                color: scheme.onSurfaceVariant.withOpacity(0.85),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Records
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
                  subtitle: '完成一次签到后，每项任务的检查结果会出现在这里。',
                )
              else
                ...groups,
              const SizedBox(height: 20),
              _HistoryPlaceholder(strength: controller.glassStrength),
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

class _HistoryPlaceholder extends StatelessWidget {
  const _HistoryPlaceholder({required this.strength});

  final GlassStrength strength;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return GlassCard(
      strength: strength,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.history_rounded, color: scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '历史汇总',
                  style:
                      text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '近 90 天的成功与待确认统计将在后续版本接入，目前仅展示今天的记录。',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared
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
