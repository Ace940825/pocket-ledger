import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
// Flutter 3.10+ 的合成包模式（l10n.yaml + pubspec.yaml `generate: true`），
// 生成文件直接放在 lib/l10n/app_localizations.dart，按 package 名导入即可。
import 'package:pocket_ledger/l10n/app_localizations.dart';

import 'core/config/env.dart';
import 'features/ledger/presentation/screenshot_inbox_bootstrapper.dart';
import 'features/lend/presentation/lend_reminder_bootstrapper.dart';
import 'routing/app_router.dart';
import 'sync/cloud_first_bootstrapper.dart';
import 'sync/native_auto_sync_bootstrapper.dart';
import 'theme/theme.dart';

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(appRouterProvider);

    // 截图收件箱引导器挂在最外层：快捷指令截图 → 识别 → 顶部通知条
    // （Overlay 挂根导航，需在 MaterialApp 外围才能拿到 rootNavigatorKey）。
    // Web 端跳过：这两个引导器依赖 dart:io 交接文件与本地通知插件，均不可用。
    final Widget app = MaterialApp.router(
      title: Env.appName,
      theme: AppThemeData.light,
      darkTheme: AppThemeData.dark,
      themeMode: ThemeMode.system,
      routerConfig: router,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
    );
    // Web 端（离线缓存 + 云端权威）：挂 CloudFirstBootstrapper 负责首轮恢复
    // 云端账本 + 本地写入后台静默推送 + 定时/前台自动同步。
    if (kIsWeb) return CloudFirstBootstrapper(child: app);
    return NativeAutoSyncBootstrapper(
      child: ScreenshotInboxBootstrapper(
        child: LendReminderBootstrapper(child: app),
      ),
    );
  }
}
