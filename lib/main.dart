import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, kProfileMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';
import 'core/bootstrap.dart';
import 'core/config/env.dart';
import 'database/app_database.dart';
import 'dev/demo_data_seed.dart';
import 'features/record/providers/recording_settings_provider.dart';
import 'providers/app_providers.dart';

/// 演示数据注入开关。
/// - 原生端 debug / profile 模式（VS Code 点绿三角、flutter run 默认）默认开启：
///   冷启动即注入一整年全模块模拟数据，可直接在模拟器里查看。
/// - release 构建默认关闭，正式包不污染真实账本。
/// - Web 端一律关闭：Web 是云端权威的共享账本（本地仅为离线缓存），
///   若注入演示数据会污染所有共用同一 token/scope 的设备。
/// - 想看空账本时可用 `flutter run --dart-define=DEMO_SEED=false` 显式关闭。
/// 注入器按账户名前缀幂等，重复冷启动不会翻倍。
const bool kSeedDemoData = !kIsWeb &&
    bool.fromEnvironment(
      'DEMO_SEED',
      defaultValue: kDebugMode || kProfileMode,
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 0. 启用 Android 系统 Photo Picker：多选图片的 limit（最多 9 张）才会被
  //    系统相册硬性锁定（选满后其余变灰不可选）。默认的 ACTION_GET_CONTENT
  //    模式会完全忽略 limit，导致可选超 9 张。iOS 端 PHPicker 不受影响，
  //    selectionLimit 一直生效。须在任何 image_picker 调用前设置。
  if (!kIsWeb) {
    final ImagePickerPlatform pickerImpl = ImagePickerPlatform.instance;
    if (pickerImpl is ImagePickerAndroid) {
      pickerImpl.useAndroidPhotoPicker = true;
    }
  }

  // 1. 预加载 SharedPreferences：既是数据库密钥的备份位，也是记账设置页的
  //    持久化底座，必须先于安全存储逻辑完成初始化。
  appPrefs = await SharedPreferences.getInstance();

  // 2. 获取或生成数据库密钥。主位存 iOS Keychain / Android Keystore，
  //    绝不硬编码在代码中，也不随备份文件外泄。部分 Android 模拟器镜像上
  //    Keystore 的 keygen 会永久挂起（写操作不再返回，主线程空转、界面
  //    卡在启动页），因此读写一律加超时兜底，并在 Keystore 不可用时把
  //    密钥落到 SharedPreferences 备份位——保证同一设备每次启动都用
  //    同一把密钥，否则旧的 SQLCipher 数据库将无法打开。
  //
  //    Web 端不启用 SQLCipher（无原生加密库，WASM 后端密码被忽略），
  //    本地离线缓存为明文，跳过安全存储，直接给占位密码即可。
  String dbKey = 'web-unencrypted';
  if (!kIsWeb) {
    String? key = await _readSecureStorage(Env.databaseKeyStorageKey);
    if (key != null &&
        key.isNotEmpty &&
        appPrefs.containsKey(Env.databaseKeyStorageKey)) {
      // 主位已恢复：清掉备份位，避免日后两份密钥混淆。
      await appPrefs.remove(Env.databaseKeyStorageKey);
    }
    key ??= appPrefs.getString(Env.databaseKeyStorageKey);
    if (key == null || key.isEmpty) {
      key = const Uuid().v4();
      final bool backedUp = await _writeSecureStorage(
        Env.databaseKeyStorageKey,
        key,
      );
      if (!backedUp) {
        await appPrefs.setString(Env.databaseKeyStorageKey, key);
      }
    }
    dbKey = key;
  }

  // 3. 打开数据库。
  //    - 原生：SQLCipher 加密的本地持久库（Local-First，本地为权威）
  //    - Web：浏览器本地持久化离线缓存（OPFS/IndexedDB，Cloud-First，云端为权威）
  final AppDatabase database = AppDatabase.open(password: dbKey);

  // 4. 首次启动写入默认账本、账户与分类 / 演示数据注入。
  //    Web 端跳过：若在这里无条件生成默认分类并入队，会与从云端拉回的
  //    数据重复；改由 CloudFirstBootstrapper 在首轮确认「本地缓存为空且
  //    云端也为空」时才初始化一次并推送上云，避免离线误种、重复账本。
  if (!kIsWeb) {
    await bootstrapData(database);
    // 4.5 演示数据注入（原生 debug/profile 默认开启，幂等）。
    if (kSeedDemoData) {
      await seedDemoData(database);
    }
  }

  runApp(
    ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(database),
      ],
      child: const App(),
    ),
  );
}

/// 读取安全存储。Keystore 读异常或挂起时返回 null，由调用方回落
/// SharedPreferences 备份位——绝不让 main() 卡死在启动页。
Future<String?> _readSecureStorage(String key) async {
  try {
    return await const FlutterSecureStorage()
        .read(key: key)
        .timeout(const Duration(seconds: 6));
  } on Exception {
    return null;
  }
}

/// 写入安全存储，返回是否成功。部分 Android 模拟器镜像上 Keystore keygen
/// 会永久挂起（线程卡死不再返回），必须靠超时把启动流程拉回来。
Future<bool> _writeSecureStorage(String key, String value) async {
  try {
    await const FlutterSecureStorage()
        .write(key: key, value: value)
        .timeout(const Duration(seconds: 6));
    return true;
  } on Exception {
    return false;
  }
}
