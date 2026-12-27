import 'package:path/path.dart' as p;

import '../../../shared/widgets/attachment_viewer.dart';

/// 一条需要从本机补传到云端 R2 的历史附件。
class LocalAttachmentUpload {
  const LocalAttachmentUpload({
    required this.index,
    required this.localPath,
    required this.remoteKey,
  });

  final int index;
  final String localPath;
  final String remoteKey;
}

/// 是否为「本机私有路径」附件（与远程 URL 互补）。
bool isLocalAttachmentPath(String url) =>
    url.isNotEmpty && !isRemoteAttachmentUrl(url);

/// 按文件名匹配：把 [urls] 中本机路径且能在 [localByName]
/// （basename → 当前容器内的绝对路径）找到同名文件的项，生成补传计划。
///
/// - 已是远程地址（`/api/file/<key>` 或 `http(s)`）跳过，避免重复上传；
/// - `remoteKey` 采用 `${recordId}_$index$ext`，与记一笔新上传的键规范一致，
///   保证幂等（重复补传覆盖同一对象、URL 不变）。
List<LocalAttachmentUpload> planAttachmentBackfill(
  String recordId,
  List<String> urls,
  Map<String, String> localByName,
) {
  final List<LocalAttachmentUpload> plan = <LocalAttachmentUpload>[];
  for (int i = 0; i < urls.length; i++) {
    final String url = urls[i];
    if (!isLocalAttachmentPath(url)) continue;
    final String? localPath = localByName[p.basename(url)];
    if (localPath == null) continue;
    final String ext = p.extension(localPath).toLowerCase();
    plan.add(
      LocalAttachmentUpload(
        index: i,
        localPath: localPath,
        remoteKey: '${recordId}_$i${ext.isEmpty ? '.jpg' : ext}',
      ),
    );
  }
  return plan;
}

/// 用成功上传得到的 [remoteUrls]（index → `/api/file/<key>`）替换 [urls]
/// 中对应的本机路径，其余（远程地址、本机已无文件的路径）保持原样。
List<String> applyAttachmentBackfill(
  List<String> urls,
  Map<int, String> remoteUrls,
) {
  return <String>[
    for (int i = 0; i < urls.length; i++) remoteUrls[i] ?? urls[i],
  ];
}
