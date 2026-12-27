import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bootstrap.dart';
import '../database/app_database.dart';
import '../features/settings/providers/sync_settings_providers.dart';
import '../providers/app_providers.dart';
import '../sync/adapters/offline_adapter.dart';
import 'sync_engine.dart';
import 'sync_options.dart';

/// Web 端「离线缓存 + 云端权威」同步引导器。
///
/// Web 端数据库是浏览器本地的一份 SQLite 缓存（见 `connection_web.dart`：
/// OPFS 优先 / IndexedDB 兜底，可断网使用），云端（Cloudflare D1）仍是最终权威。
/// 数据与同步的生命周期由本组件统一管理：
///
/// 1. **冷启动分两路**：
///    - 本地缓存命中（已有账本）→ 界面立即可用（离线可用），随后后台
///      `merge + forceFullPull`：先推离线期间积压的 `pending_ops`，再全量对齐
///      云端缓存（不依赖可能越过历史记录的增量游标，避免某段日期空白）；
///    - 本地为空（首次打开 / 清了站点数据 / 换浏览器）→ 一轮 `pullOnly`
///      全量从云端拉回；仅当云端也确实为空（全新共享账本）才在本机初始化
///      默认账本/分类并推上云。断网且本地空时不写任何种子，避免联网后重复。
/// 2. **运行中后台静默同步**：
///    - 本地写入（pending_ops 变化）→ 800ms 防抖后自动 `merge`，静默上云；
///    - 定时（20 秒）→ 增量 `merge`，捕获其他设备的改动，并兜底重试失败的首轮；
///    - 应用回到前台 → 立即 `merge`。
///    与原生端一致走增量游标（[SyncOptions.forceFullPull] 为 false），
///    只是首轮本地空库时显式全量拉一次。
/// 3. 冲突策略固定 [ConflictPolicy.auto]（LWW 自动收敛）：本地离线较新的改动
///    由引擎的 `localUpdatedAt > record.updatedAt` 判定保留，不会被云端回拉覆盖；
///    两人离线改同一条时后写胜出，不弹字段级冲突窗。
///
/// 仅挂在 Web 端；原生端保持 Local-First（SQLCipher 本地库为权威），不受影响。
class CloudFirstBootstrapper extends ConsumerStatefulWidget {
  const CloudFirstBootstrapper({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CloudFirstBootstrapper> createState() =>
      _CloudFirstBootstrapperState();
}

class _CloudFirstBootstrapperState extends ConsumerState<CloudFirstBootstrapper>
    with WidgetsBindingObserver {
  StreamSubscription<int>? _pendingSub;
  Timer? _pollTimer;
  Timer? _debounce;
  bool _bootstrapped = false;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) {
      unawaited(_boot());
    } else {
      _bootstrapped = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pendingSub?.cancel();
    _pollTimer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _bootstrapped && kIsWeb) {
      unawaited(_sync());
    }
  }

  Future<void> _boot() async {
    try {
      // 等内置同步配置（凭据）就绪；Web 端强制启用，配置齐全即连云端。
      await ref.read(syncSettingsProvider.future);
      if (!mounted) return;

      _bootstrapped = true;

      // 先挂后台同步机制，保证离线缓存里的待传写入无论首轮结果如何都能补传。
      unawaited(_pendingSub?.cancel());
      _pendingSub = ref
          .read(appDatabaseProvider)
          .pendingOpsDao
          .watchCount()
          .listen((int pending) {
        if (pending > 0) _scheduleSync();
      });

      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_sync()),
      );

      await _initialBootstrap();
    } catch (e) {
      debugPrint('[CloudFirst] 启动引导异常：$e');
    }
  }

  /// 首轮：本地有缓存直接可用并后台对账；本地空才全量拉云端，云端也空才初始化。
  Future<void> _initialBootstrap() async {
    if (ref.read(syncAdapterProvider) is OfflineAdapter) return;

    final List<Book> books = await ref.read(booksDaoProvider).watchAll().first;
    if (books.isNotEmpty) {
      // 本地缓存命中：界面立即可用，后台先推离线积压，再做一轮**全量对账**。
      // 不能只依赖增量游标：历史上补推分类 / 刷新云端时间戳等操作会把游标推到
      // 较新时刻，若某些更早的流水此前尚未落入本地缓存，增量拉取会永久跳过它们
      // （表现为网页某段时间区间空白）。云端是最终权威，首轮全量对齐一次即可
      // 保证本地缓存与云端完全一致，之后回到增量同步。
      await _run(
        const SyncOptions(
          direction: SyncDirection.merge,
          forceFullPull: true,
          advanceCursorAfterFull: true,
        ),
      );
      return;
    }

    // 本地为空：全量从云端恢复。
    final SyncState pulled = await _run(
      const SyncOptions(
        direction: SyncDirection.pullOnly,
        forceFullPull: true,
      ),
    );
    if (pulled.status == SyncStatus.failure) {
      // 首轮拉取失败（断网 / 端点不可达）：不写任何本地种子，避免污染云端，
      // 定时轮询会在网络恢复后重拉。
      debugPrint('[CloudFirst] 首轮拉取云端失败：${pulled.error}');
      return;
    }

    // 云端完全为空（全新共享账本）→ 初始化一次默认账本/分类并推送上云。
    final List<Book> afterPull = await ref.read(booksDaoProvider).watchAll().first;
    if (afterPull.isEmpty) {
      await bootstrapData(ref.read(appDatabaseProvider));
      await _sync();
    }
  }

  /// 本地写入防抖触发，避免连续记账时每条都打一次网络请求。
  void _scheduleSync() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(_sync());
    });
  }

  /// 后台增量同步：先推本地待传写入，再按游标拉取云端变更。
  Future<void> _sync() async {
    await _run(const SyncOptions(direction: SyncDirection.merge));
  }

  Future<SyncState> _run(SyncOptions options) async {
    if (_syncing) {
      return const SyncState(status: SyncStatus.running);
    }
    _syncing = true;
    try {
      final SyncEngine engine = await ref.read(syncEngineProvider.future);
      // Web 本地是云端缓存，一律自动 LWW 收敛，不挂字段级冲突。
      final SyncState state = await engine.runWithOptions(
        SyncOptions(
          direction: options.direction,
          scope: options.scope,
          forceFullPull: options.forceFullPull,
          conflictPolicy: ConflictPolicy.auto,
        ),
      );
      if (state.status == SyncStatus.failure) {
        debugPrint('[CloudFirst] 同步失败：${state.error}');
      }
      return state;
    } catch (e) {
      debugPrint('[CloudFirst] 同步异常：$e');
      return SyncState(status: SyncStatus.failure, error: '$e');
    } finally {
      _syncing = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
