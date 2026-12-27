import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/features/ledger/data/attachment_backfill_plan.dart';

void main() {
  const String oldIosPath =
      '/var/mobile/Containers/Data/Application/C868535C-AD8F-4013-880B-7FE096D31550/Documents/attachments/01a265dc-cb5e-7f7c-ab30-8fa94b011894.png';
  const String currentLocalPath =
      '/data/user/0/com.ace.pocket/app_flutter/attachments/01a265dc-cb5e-7f7c-ab30-8fa94b011894.png';

  test('旧容器绝对路径按文件名匹配当前容器原图，生成幂等上传键', () {
    final List<LocalAttachmentUpload> plan = planAttachmentBackfill(
      'txn-1',
      <String>[oldIosPath],
      <String, String>{
        '01a265dc-cb5e-7f7c-ab30-8fa94b011894.png': currentLocalPath,
      },
    );
    expect(plan.length, 1);
    expect(plan.single.index, 0);
    expect(plan.single.localPath, currentLocalPath);
    expect(plan.single.remoteKey, 'txn-1_0.png');
  });

  test('远程地址与本机已无文件的路径跳过，仅补传命中的那张', () {
    const String remote = '/api/file/txn-1_0.png';
    const String missing =
        '/var/mobile/Containers/Data/Application/BAA9F099-7A30-4D76-9957-F9F387C5425A/Documents/attachments/missing.jpg';
    final List<String> urls = <String>[remote, oldIosPath, missing];
    final List<LocalAttachmentUpload> plan = planAttachmentBackfill(
      'txn-2',
      urls,
      <String, String>{
        '01a265dc-cb5e-7f7c-ab30-8fa94b011894.png': currentLocalPath,
      },
    );
    expect(plan.length, 1);
    expect(plan.single.index, 1);
    expect(plan.single.remoteKey, 'txn-2_1.png');
  });

  test('替换后为远程地址，再跑补传计划为空（幂等）', () {
    final List<String> urls = <String>[oldIosPath, 'https://cdn.example/a.jpg'];
    planAttachmentBackfill(
      'txn-3',
      urls,
      <String, String>{
        '01a265dc-cb5e-7f7c-ab30-8fa94b011894.png': currentLocalPath,
      },
    );
    final List<String> finalUrls =
        applyAttachmentBackfill(urls, <int, String>{0: '/api/file/txn-3_0.png'});
    expect(finalUrls, <String>['/api/file/txn-3_0.png', 'https://cdn.example/a.jpg']);
    expect(
      planAttachmentBackfill('txn-3', finalUrls, <String, String>{
        '01a265dc-cb5e-7f7c-ab30-8fa94b011894.png': currentLocalPath,
      }),
      isEmpty,
    );
  });
}
