import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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
      expect(
        resolveAttachmentUrl('/uploads/a.png', '$baseUrl/'),
        '$baseUrl/uploads/a.png',
      );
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
      expect(
        parseAttachmentUrls('["/api/file/a.jpg","/api/file/b.jpg"]'),
        <String>['/api/file/a.jpg', '/api/file/b.jpg'],
      );
      expect(parseAttachmentUrls('not-json'), isNull);
      expect(parseAttachmentUrls(''), isNull);
      expect(parseAttachmentUrls(null), isNull);
    });
  });

  group('Web 选图 data URI（绕开 dart:io File）', () {
    final Uint8List bytes = Uint8List.fromList(<int>[137, 80, 78, 71, 1, 2, 3]);
    final String dataUri = 'data:image/png;base64,${base64Encode(bytes)}';

    test('识别为 data URI，但不算远程地址，也不拼接 baseUrl', () {
      expect(isDataAttachmentUrl(dataUri), isTrue);
      expect(isRemoteAttachmentUrl(dataUri), isFalse);
      expect(resolveAttachmentUrl(dataUri, baseUrl), dataUri);
    });

    test('MIME、扩展名与字节解码正确', () {
      expect(dataAttachmentMime(dataUri), 'image/png');
      expect(dataAttachmentExtension(dataUri), '.png');
      expect(dataAttachmentExtension('data:image/webp;base64,AAAA'), '.webp');
      expect(dataAttachmentExtension('data:image/jpeg;base64,AAAA'), '.jpg');
      expect(decodeDataAttachmentBytes(dataUri), bytes);
    });

    test('resolveImageProvider 返回 MemoryImage 而非 FileImage', () {
      final ImageProvider provider = resolveImageProvider(dataUri, baseUrl);
      expect(provider, isA<MemoryImage>());
      expect((provider as MemoryImage).bytes, bytes);
    });
  });
}
