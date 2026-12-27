import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../features/ledger/data/attachment_backfill.dart';
import '../features/settings/providers/sync_settings_providers.dart';
import '../providers/app_providers.dart';
import 'adapters/offline_adapter.dart';
import 'sync_adapter.dart';

/// 原生端冷启动自动静默同步引导器。
///
/// 原生端为 Local-First（SQLCipher 本地库为权威），过去只在首页下拉刷新或
/// 设置页手动点「立即同步」时才触发同步。这带来两个隐患：
/// - `bootstrapData` 补推进 pending_ops 的分类 / 修复 op，若用户没手动同步
///   就一直积压在本地，网页端拉不到、依旧全「未分类」；
/// - 用户在 A 设备记的账，B 设备打开后不手动刷新就看不到。
///
/// 本引导器只做「静默补一轮」：冷启动延迟 2 秒、应用回到前台且距上次超过
/// 15 秒时，各自动跑一次完整 merge（先 push 本地积压、再 pull 云端变更）。
/// 同步失败静默吞掉，不阻塞、不弹窗；未启用云同步（OfflineAdapter）直接跳过。
/// Web 端由 [CloudFirstBootstrapper] 管理，本引导器不生效。
class NativeAutoSyncBootstrapper extends ConsumerStatefulWidget {
  const NativeAutoSyncBootstrapper({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<NativeAutoSyncBootstrapper> createState() =>
      _NativeAutoSyncBootstrapperState();
}

class _NativeAutoSyncBootstrapperState
    extends ConsumerState<NativeAutoSyncBootstrapper>
    with WidgetsBindingObserver {
  Timer? _bootTimer;
  DateTime? _lastRun;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb) {
      // 等 bootstrapData 补推入队 + 同步配置加载后，静默补一轮。
      _bootTimer = Timer(const Duration(seconds: 2), () {
        unawaited(_sync());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !kIsWeb) {
      final DateTime? last = _lastRun;
      if (last == null ||
          DateTime.now().difference(last) >= const Duration(seconds: 15)) {
        unawaited(_sync());
      }
    }
  }

  Future<void> _sync() async {
    if (_syncing || !mounted) return;
    _syncing = true;
    try {
      // 等凭据就绪再判定 adapter，避免设置未加载时被误判为 OfflineAdapter。
      await ref.read(syncSettingsProvider.future);
      if (!mounted) return;
      if (ref.read(syncAdapterProvider) is OfflineAdapter) return;
      // 历史流水里存的是旧安装容器的本机绝对路径 /var/mobile/...，Web 端与
      // 换机后无法读取。启动静默同步前，先按文件名匹配当前容器内仍存在的原图，
      // 补传到云端 R2 并改写流水地址为 /api/file/<key>（幂等），使同轮 push
      // 一并推上云；本机已无文件的历史图片无法恢复，保留原路径。
      final AppDatabase db = ref.read(appDatabaseProvider);
      final SyncAdapter adapter = ref.read(syncAdapterProvider);
      await backfillLocalAttachments(db, adapter);
      await ref.read(syncControllerProvider.notifier).syncNow();
      _lastRun = DateTime.now();
    } catch (_) {
      // 离线 / 网络异常 / 服务不可用：静默保留队列，下次启动或前台恢复重试。
    } finally {
      _syncing = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
