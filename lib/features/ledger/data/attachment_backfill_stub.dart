import '../../../database/app_database.dart';
import '../../../sync/sync_adapter.dart';

/// Web 端无本机文件系统可读，历史 iOS 私有路径附件无法补传，直接跳过。
Future<int> backfillLocalAttachments(
  AppDatabase db,
  SyncAdapter adapter,
) async =>
    0;
