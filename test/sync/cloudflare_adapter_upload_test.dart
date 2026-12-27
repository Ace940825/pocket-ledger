import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/sync/adapters/cloudflare_adapter.dart';

/// 捕获 multipart 请求体，验证 Web data URI 走字节上传而非本机文件。
class _CapturingHttpClientAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(<String, String>{
        'url': '/api/file/${_fieldValue(options.data, 'key') ?? 'test_0.png'}',
      }),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<Uint8List> _collect(Stream<List<int>> stream) async {
  final BytesBuilder builder = BytesBuilder(copy: false);
  await for (final List<int> chunk in stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

String? _fieldValue(Object? data, String key) {
  if (data is! FormData) return null;
  for (final MapEntry<String, String> entry in data.fields) {
    if (entry.key == key) return entry.value;
  }
  return null;
}

void main() {
  group('CloudflareAdapter.uploadFile Web data URI 字节上传', () {
    test('data:image/png 解码为 multipart 字节，携带正确文件名与 MIME', () async {
      final Uint8List bytes =
          Uint8List.fromList(<int>[137, 80, 78, 71, 13, 10, 26, 10]);
      final String dataUri = 'data:image/png;base64,${base64Encode(bytes)}';

      final Dio dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      final _CapturingHttpClientAdapter capture =
          _CapturingHttpClientAdapter();
      dio.httpClientAdapter = capture;
      final CloudflareAdapter adapter = CloudflareAdapter(
        baseUrl: 'https://example.test',
        token: 'test-token',
        dio: dio,
      );

      final String url =
          await adapter.uploadFile(dataUri, remoteKey: 'txn-1_0.png');
      expect(url, '/api/file/txn-1_0.png');
      expect(capture.requests, hasLength(1));
      expect(capture.requests.single.path, '/api/upload');

      final Object? data = capture.requests.single.data;
      expect(data, isA<FormData>());
      final FormData form = data as FormData;
      expect(_fieldValue(form, 'key'), 'txn-1_0.png');
      expect(form.files, hasLength(1));
      final MultipartFile file = form.files.single.value;
      expect(file.filename, 'txn-1_0.png');
      expect(file.contentType?.subtype, 'png');
      expect(await _collect(file.clone().finalize()), bytes);
    });

    test('无 remoteKey 时按 MIME 生成带扩展名的默认文件名', () async {
      final String dataUri =
          'data:image/webp;base64,${base64Encode(<int>[1, 2, 3])}';

      final Dio dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      final _CapturingHttpClientAdapter capture =
          _CapturingHttpClientAdapter();
      dio.httpClientAdapter = capture;
      final CloudflareAdapter adapter = CloudflareAdapter(
        baseUrl: 'https://example.test',
        token: 'test-token',
        dio: dio,
      );

      await adapter.uploadFile(dataUri);
      final FormData form = capture.requests.single.data as FormData;
      expect(_fieldValue(form, 'key'), isNull);
      expect(form.files.single.value.filename, 'upload.webp');
    });
  });
}
