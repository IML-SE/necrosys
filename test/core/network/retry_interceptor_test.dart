import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:croqui_forense_mvp/core/network/api_client.dart';

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options, int callIndex)
  _handler;
  int callCount = 0;
  final List<RequestOptions> capturedOptions = [];

  _FakeHttpClientAdapter(this._handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    callCount++;
    capturedOptions.add(options);
    // Consome o stream como o Dio faz em requisições reais (incluindo FormData).
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    return _handler(options, callCount);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('RetryInterceptor', () {
    test(
      'retenta até 3 vezes em erro transitório 502 com backoff exponencial e resolve no sucesso',
      () async {
        final recordedDelays = <Duration>[];
        final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1/'));
        final adapter = _FakeHttpClientAdapter((options, callIndex) async {
          if (callIndex < 3) {
            return _jsonResponse(502, {'detail': 'Bad Gateway'});
          }
          return _jsonResponse(200, {'ok': true});
        });
        dio.httpClientAdapter = adapter;
        dio.interceptors.add(
          RetryInterceptor(
            dio,
            maxRetries: 3,
            baseDelay: const Duration(milliseconds: 500),
            delayFn: (delay) async => recordedDelays.add(delay),
          ),
        );

        final response = await dio.get<Map<String, dynamic>>('casos');

        expect(response.statusCode, 200);
        expect(response.data?['ok'], isTrue);
        expect(adapter.callCount, 3);
        expect(recordedDelays, [
          const Duration(milliseconds: 500),
          const Duration(milliseconds: 1000),
        ]);
      },
    );

    test(
      'propaga DioException após esgotar as tentativas máximas em SocketException',
      () async {
        final recordedDelays = <Duration>[];
        final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1/'));
        final adapter = _FakeHttpClientAdapter((options, callIndex) async {
          throw const SocketException('Network unreachable');
        });
        dio.httpClientAdapter = adapter;
        dio.interceptors.add(
          RetryInterceptor(
            dio,
            maxRetries: 3,
            baseDelay: const Duration(milliseconds: 500),
            delayFn: (delay) async => recordedDelays.add(delay),
          ),
        );

        await expectLater(
          dio.get<Map<String, dynamic>>('casos'),
          throwsA(isA<DioException>()),
        );

        // 1 tentativa inicial + 3 retries = 4 chamadas totais
        expect(adapter.callCount, 4);
        expect(recordedDelays, [
          const Duration(milliseconds: 500),
          const Duration(milliseconds: 1000),
          const Duration(milliseconds: 2000),
        ]);
      },
    );

    test(
      'não retenta erros 4xx (400/401/422), rotas de auth nem quando disableRetry=true',
      () async {
        for (final statusCode in [400, 401, 422]) {
          final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1/'));
          final adapter = _FakeHttpClientAdapter(
            (options, callIndex) async =>
                _jsonResponse(statusCode, {'detail': 'client error'}),
          );
          dio.httpClientAdapter = adapter;
          dio.interceptors.add(RetryInterceptor(dio, delayFn: (_) async {}));

          await expectLater(
            dio.get<Map<String, dynamic>>('casos'),
            throwsA(isA<DioException>()),
          );
          expect(adapter.callCount, 1, reason: 'status $statusCode');
        }

        // Rota de auth não deve retentar mesmo em 502
        final authDio = Dio(
          BaseOptions(baseUrl: 'https://example.test/api/v1/'),
        );
        final authAdapter = _FakeHttpClientAdapter(
          (options, callIndex) async => _jsonResponse(502, {'detail': 'gw'}),
        );
        authDio.httpClientAdapter = authAdapter;
        authDio.interceptors.add(
          RetryInterceptor(authDio, delayFn: (_) async {}),
        );

        await expectLater(
          authDio.post<Map<String, dynamic>>('croqui/auth/login'),
          throwsA(isA<DioException>()),
        );
        expect(authAdapter.callCount, 1);

        // disableRetry=true não deve retentar mesmo em 503
        final disabledDio = Dio(
          BaseOptions(baseUrl: 'https://example.test/api/v1/'),
        );
        final disabledAdapter = _FakeHttpClientAdapter(
          (options, callIndex) async => _jsonResponse(503, {'detail': 'down'}),
        );
        disabledDio.httpClientAdapter = disabledAdapter;
        disabledDio.interceptors.add(
          RetryInterceptor(disabledDio, delayFn: (_) async {}),
        );

        await expectLater(
          disabledDio.get<Map<String, dynamic>>(
            'casos',
            options: Options(extra: {'disableRetry': true}),
          ),
          throwsA(isA<DioException>()),
        );
        expect(disabledAdapter.callCount, 1);
      },
    );

    test(
      'clona FormData antes de retentar upload multipart para evitar stream já finalizado',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1/'));
        final adapter = _FakeHttpClientAdapter((options, callIndex) async {
          if (callIndex == 1) {
            return _jsonResponse(503, {'detail': 'Service Unavailable'});
          }
          return _jsonResponse(200, {'uploaded': true});
        });
        dio.httpClientAdapter = adapter;
        dio.interceptors.add(RetryInterceptor(dio, delayFn: (_) async {}));

        final formData = FormData.fromMap({
          'uuid': 'b334e75c-9e90-4f38-921c-80e3f4f4df83',
          'arquivo': MultipartFile.fromBytes([
            1,
            2,
            3,
            4,
          ], filename: 'foto.jpg'),
        });

        final response = await dio.post<Map<String, dynamic>>(
          'croqui/sync/evidencia',
          data: formData,
        );

        expect(response.statusCode, 200);
        expect(response.data?['uploaded'], isTrue);
        expect(adapter.callCount, 2);
      },
    );
  });
}
