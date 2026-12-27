import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

/// Web 端数据库（离线缓存 + 云端权威 + 后台静默上传）。
///
/// 与原生端（Local-First，SQLCipher 加密库为权威）不同，Web 端：
/// - 用 [WasmDatabase.open] 在浏览器本地落盘一份 SQLite **缓存**：
///   OPFS（SharedWorker / 专用 Worker + 同步访问句柄）优先，IndexedDB 兜底，
///   都不支持时自动退回内存库。因此断网 / 刷新 / 关页后再打开，本地账本仍在，
///   可照常记账与查询，待同步操作留在 `pending_ops` 队列里；
/// - 数据最终权威仍在云端（Cloudflare D1），由 `CloudFirstBootstrapper` 负责：
///   后台防抖静默 push 本地写入 → 定时 / 前台恢复增量 pull 对账。
///   因此清浏览器站点数据、换浏览器、换设备打开都从云端完整恢复，
///   不受本地缓存限制；
/// - Web 端无原生 SQLCipher 库，本地缓存为明文（仅作为可随时重建的缓存，
///   不作为唯一副本），故 [password] 被忽略，仅保留与
///   `connection_native.dart` 一致的函数签名。
///
/// 运行时资产：`web/sqlite3.wasm`（SQLite WASM 二进制）与
/// `web/drift_worker.js`（drift 2.31.0 官方 Worker，负责 OPFS / IndexedDB 持久化）。
QueryExecutor openEncryptedDatabase({
  required String name,
  required String password,
}) {
  final Uri base = Uri.base;
  return LazyDatabase(() async {
    final WasmDatabaseResult result = await WasmDatabase.open(
      databaseName: name,
      sqlite3Uri: base.resolve('sqlite3.wasm'),
      driftWorkerUri: base.resolve('drift_worker.js'),
      // 旧浏览器只有 IndexedDB 缓存时，若升级后支持 OPFS，自动迁移过去。
      moveExistingIndexedDbToOpfs: true,
    );
    return result.resolvedExecutor;
  });
}
