import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../database/app_database.dart';
import '../../../database/sync_enqueue.dart';
import '../../../domain/enums.dart';
import '../../../shared/widgets/attachment_viewer.dart';
import '../../../sync/sync_adapter.dart';
import 'attachment_backfill_plan.dart';

/// 扫当前应用私有附件目录 `<appDocs>/attachments/`，建立 basename → 绝对路径索引。
///
/// 历史流水里存的是旧安装容器的绝对路径 `/var/mobile/Containers/Data/
/// Application/<旧UUID>/Documents/attachments/<文件名>`，容器 UUID 会随重装
/// 改变，但**文件名（UUIDv7）不变**，因此可按文件名匹配当前容器内仍存在的原图。
Future<Map<String, String>> _indexLocalAttachments() async {
  try {
    final Directory docs = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(docs.path, 'attachments'));
    if (!await dir.exists()) return <String, String>{};
    final Map<String, String> index = <String, String>{};
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is File) index[p.basename(entity.path)] = entity.path;
    }
    return index;
  } catch (_) {
    return <String, String>{};
  }
}

/// 把本机仍存在的历史附件补传到云端 R2，并把流水 `attachmentUrls` 里的
/// 本机路径改写为 `/api/file/<key>`，随后入队同步，使 Web 端与其他设备可见。
///
/// - 幂等：已是远程地址的跳过；重传覆盖同一 key，URL 不变；
/// - 保守：仅匹配当前容器内确实存在的文件，找不到则保留原路径；
/// - 后台静默：单张失败只保留该张本机路径，不阻断其余，也不抛错崩溃。
/// 返回本次成功补传的附件张数。
Future<int> backfillLocalAttachments(
  AppDatabase db,
  SyncAdapter adapter,
) async {
  try {
    if (!await adapter.isAvailable()) return 0;
    final Map<String, String> localByName = await _indexLocalAttachments();
    if (localByName.isEmpty) return 0;

    final List<Transaction> rows = await (db.select(db.transactions)
          ..where(
            (Transactions t) =>
                t.deleted.equals(false) & t.attachmentUrls.isNotNull(),
          ))
        .get();

    int uploaded = 0;
    final int now = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (final Transaction txn in rows) {
      final List<String>? urls = parseAttachmentUrls(txn.attachmentUrls);
      if (urls == null || urls.isEmpty) continue;
      final List<LocalAttachmentUpload> plan =
          planAttachmentBackfill(txn.id, urls, localByName);
      if (plan.isEmpty) continue;

      final Map<int, String> remoteUrls = <int, String>{};
      for (final LocalAttachmentUpload item in plan) {
        try {
          remoteUrls[item.index] = await adapter.uploadFile(
            item.localPath,
            remoteKey: item.remoteKey,
          );
          uploaded++;
        } catch (_) {
          // 单张上传失败：保留本机路径，继续处理其余附件。
        }
      }
      if (remoteUrls.isEmpty) continue;

      final List<String> finalUrls = applyAttachmentBackfill(urls, remoteUrls);
      await (db.update(db.transactions)
            ..where((Transactions t) => t.id.equals(txn.id)))
          .write(
        TransactionsCompanion(
          attachmentUrls: Value<String>(jsonEncode(finalUrls)),
          dirty: const Value<bool>(true),
          updatedAt: Value<int>(now),
        ),
      );
      await enqueueSyncOp(
        db,
        table: 'transactions',
        recordId: txn.id,
        opType: SyncOpType.update,
        updatedAt: now,
      );
    }
    return uploaded;
  } catch (_) {
    return 0;
  }
}
