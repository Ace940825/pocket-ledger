import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/shared/widgets/attachment_viewer.dart';

void main() {
  const String baseUrl = 'https://ace0825.dpdns.org';

  group('附件地址识别与解析（详情页点击放大依赖）', () {
    test('云端相对地址 /api/file/<key> 视为远程', () {
      expect(isRemoteAttachmentUrl('/api/file/txn_0.jpg'), isTrue);
      expect(
        resolveAttachmentUrl('/api/file/txn_0.jpg', baseUrl),
        '$baseUrl/api/file/txn_0.jpg',
      );
    });

    test('/uploads/ 相对地址视为远程并正确拼接', () {
      expect(isRemoteAttachmentUrl('/uploads/a.png'), isTrue);
      expect(resolveAttachmentUrl('/uploads/a.png', '$baseUrl/'),
          '$baseUrl/uploads/a.png');
    });

    test('绝对 http(s) 地址原样返回', () {
      const String url = 'https://cdn.example.com/pic.jpg';
      expect(isRemoteAttachmentUrl(url), isTrue);
      expect(resolveAttachmentUrl(url, baseUrl), url);
    });

    test('本机绝对路径视为本地，不做远程拼接', () {
      const String local = '/data/user/0/app/files/attachments/a.jpg';
      expect(isRemoteAttachmentUrl(local), isFalse);
      expect(resolveAttachmentUrl(local, baseUrl), local);
    });

    test('parseAttachmentUrls 正确解码 JSON 列表，脏数据返回 null', () {
      expect(parseAttachmentUrls('["/api/file/a.jpg","/api/file/b.jpg"]'),
          <String>['/api/file/a.jpg', '/api/file/b.jpg']);
      expect(parseAttachmentUrls('not-json'), isNull);
      expect(parseAttachmentUrls(''), isNull);
      expect(parseAttachmentUrls(null), isNull);
    });
  });
}
